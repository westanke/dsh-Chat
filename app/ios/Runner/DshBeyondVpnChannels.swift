import Flutter
import Foundation
import NetworkExtension

/// iOS 侧「比扬云连接」（BeyondNetwork）主 App 通道。
///
/// 架构边界（动手前务必先读）：
/// - Packet Tunnel Provider 是**独立 App Extension 进程**，主 App 进程拿不到它的
///   `packetFlow`。所以 `start/stop/status` 由主 App 用 `NETunnelProviderManager`
///   控制；`write(packet)` 与 EventChannel 读包必须经 App Group 共享容器做
///   **进程间转发**（见 `BeyondPacketBridge`）。
/// - 该 IPC 是「独立文件队列 + 轮询」的 best-effort 实现：结构完整，但文件 I/O
///   在数据包通路上有延迟、Darwin 通知不携带数据、进程后台挂起都可能影响实时性。
///   **需真机验证**；生产应换成 App Group 内 UNIX 域 socket（Network.framework
///   的 `NWListener(.unix)`）并压测。未把它包装成「能跑」的假实现。
/// - 本机是 Linux，无 Xcode，无法编译/签名。entitlements 要在 Mac + Xcode +
///   开发者账号（开通 NetworkExtension / App Group）后配置并验证。
enum DshBeyondVpnChannels {
  static let methodName = "dsh/beyondvpn"
  static let packetEventName = "dsh/beyondvpn/packets"
  static let providerBundleId = "com.dsh.dshchat.BeyondTunnel"
  static let appGroupId = "group.com.dsh.dshchat.beyond"

  static func register(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "DshBeyondVpn") else { return }
    let messenger = registrar.messenger()

    let handler = BeyondVpnHandler()
    let methodChannel = FlutterMethodChannel(name: methodName, binaryMessenger: messenger)
    handler.methodChannel = methodChannel
    methodChannel.setMethodCallHandler { [weak handler] call, result in
      handler?.handle(call, result: result)
    }

    let packetStream = BeyondPacketStream()
    let eventChannel = FlutterEventChannel(name: packetEventName, binaryMessenger: messenger)
    eventChannel.setStreamHandler(packetStream)

    // publish 保活（与 DshSpeechChannels 同口径），否则 handler/stream 出作用域即释放。
    registrar.publish(handler)
    registrar.publish(packetStream)
  }
}

// MARK: - 配置模型（与 BeyondTunnelProvider.swift 内的同名 struct 必须同步）

/// Dart 侧 start(Map) 的配置。用显式 Codable + from(dict:) 解析，不用 Any 满天飞。
struct BeyondVpnConfig: Codable {
  var networkIp: String
  var mask: String                 // 归一化后的点分掩码
  var routes: [String]             // 归一化后的 "地址/点分掩码"
  var dns: [String]
  var gateway: String?
  var mtu: Int

  static func from(_ dict: [String: Any]) -> BeyondVpnConfig? {
    guard let ip = dict["networkIp"] as? String, !ip.isEmpty,
          let rawMask = dict["mask"] as? String,
          let mask = normalizeMask(rawMask) else { return nil }

    let rawRoutes: [String]
    if let arr = dict["routes"] as? [String] {
      rawRoutes = arr
    } else if let csv = dict["routes"] as? String {
      rawRoutes = csv.split(separator: ",").map(String.init)
    } else {
      rawRoutes = []
    }
    let routes = rawRoutes.compactMap(normalizeRoute)

    let dns = ((dict["dns"] as? [String]) ?? (dict["dns"] as? [Any])?.compactMap { $0 as? String }) ?? []
    let gateway = (dict["gateway"] as? String).flatMap { $0.isEmpty ? nil : $0 }

    let mtu: Int
    if let value = dict["mtu"] as? Int { mtu = value }
    else if let number = dict["mtu"] as? NSNumber { mtu = number.intValue }
    else { mtu = 1500 }

    return BeyondVpnConfig(
      networkIp: ip, mask: mask, routes: routes,
      dns: dns, gateway: gateway, mtu: max(576, min(mtu, 9000))
    )
  }

  /// 传给 extension 的 providerConfiguration：只用 plist 兼容类型。
  func toDict() -> [String: Any] {
    var dict: [String: Any] = [
      "networkIp": networkIp,
      "mask": mask,
      "routes": routes,
      "dns": dns,
      "mtu": mtu,
    ]
    if let gateway = gateway { dict["gateway"] = gateway }
    return dict
  }

  /// mask 同时接受点分掩码与前缀长度（"24" → "255.255.255.0"）。
  static func normalizeMask(_ raw: String) -> String? {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.contains(".") { return isValidIPv4(text) ? text : nil }
    guard let prefix = Int(text), (0...32).contains(prefix) else { return nil }
    var remaining = prefix
    var octets: [UInt32] = []
    for _ in 0..<4 {
      let value: UInt32
      if remaining >= 8 { value = 255; remaining -= 8 }
      else if remaining > 0 { value = (0xFF << (8 - remaining)) & 0xFF; remaining = 0 }
      else { value = 0 }
      octets.append(value)
    }
    return octets.map(String.init).joined(separator: ".")
  }

  /// 路由接受 "a.b.c.d/24"、"a.b.c.d/255.255.255.0" 或纯主机 "a.b.c.d"。
  static func normalizeRoute(_ raw: String) -> String? {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    let parts = text.split(separator: "/", maxSplits: 1).map(String.init)
    let address = parts[0]
    guard isValidIPv4(address) else { return nil }
    let mask = parts.count == 2 ? (normalizeMask(parts[1]) ?? "255.255.255.255") : "255.255.255.255"
    return "\(address)/\(mask)"
  }

  private static func isValidIPv4(_ text: String) -> Bool {
    let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 4 else { return false }
    return parts.allSatisfy { part in
      guard let value = Int(part), (0...255).contains(value) else { return false }
      return true
    }
  }
}

// MARK: - 主 App 侧文件队列（与 extension 侧同名类必须同步目录约定）

/// App Group 容器里的两个目录：
/// - `beyond/from-tun`：extension 写（TUN 读到的包），主 App 读 → EventChannel。
/// - `beyond/to-tun`：主 App 写（Dart 下发的包），extension 读 → packetFlow。
final class BeyondPacketBridge {
  private let fromTunDir: URL?
  private let toTunDir: URL?

  init(appGroup: String) {
    let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    fromTunDir = container?.appendingPathComponent("beyond/from-tun", isDirectory: true)
    toTunDir = container?.appendingPathComponent("beyond/to-tun", isDirectory: true)
    guard let from = fromTunDir, let to = toTunDir else { return }
    try? FileManager.default.createDirectory(at: from, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
  }

  /// 主 App -> extension：一个包落一个独立文件（原子写），避开跨进程部分读/加锁。
  func enqueueToTun(_ packet: Data) -> Bool {
    guard let to = toTunDir, !packet.isEmpty else { return false }
    let url = to.appendingPathComponent("\(UUID().uuidString).pkt")
    return (try? packet.write(to: url, options: .atomic)) != nil
  }

  /// extension -> 主 App：取出并删掉 from-tun 目录里所有包。
  func dequeueFromTun() -> [Data] {
    guard let from = fromTunDir else { return [] }
    let files = (try? FileManager.default.contentsOfDirectory(
      at: from, includingPropertiesForKeys: nil
    )) ?? []
    var packets: [Data] = []
    for url in files where url.pathExtension == "pkt" {
      if let data = try? Data(contentsOf: url) { packets.append(data) }
      try? FileManager.default.removeItem(at: url)
    }
    return packets
  }
}

// MARK: - 方法通道

final class BeyondVpnHandler: NSObject {
  weak var methodChannel: FlutterMethodChannel?
  private var manager: NETunnelProviderManager?
  private let packetBridge = BeyondPacketBridge(appGroup: DshBeyondVpnChannels.appGroupId)

  override init() {
    super.init()
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(vpnStatusChanged(_:)),
      name: .NEVPNStatusDidChange,
      object: nil
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "prepare":
      // iOS 无 VpnService.prepare 的授权 Intent：配置保存在系统偏好时由系统弹窗。
      result(true)

    case "start":
      guard let args = call.arguments as? [String: Any] else { result(false); return }
      start(config: args, result: result)

    case "stop":
      stop(result: result)

    case "status":
      status(result: result)

    case "write":
      let data: Data?
      if let typed = call.arguments as? FlutterStandardTypedData { data = typed.data }
      else if let bytes = call.arguments as? [UInt8] { data = Data(bytes) }
      else { data = nil }
      guard let packet = data, !packet.isEmpty else { result(false); return }
      // 只保证「已投递到 App Group 队列」，不保证 extension 一定取走（见文件头注释）。
      result(packetBridge.enqueueToTun(packet))

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: manager 生命周期

  private func start(config dict: [String: Any], result: @escaping FlutterResult) {
    guard let config = BeyondVpnConfig.from(dict) else { result(false); return }
    let proto = NETunnelProviderProtocol()
    proto.providerBundleIdentifier = DshBeyondVpnChannels.providerBundleId
    proto.serverAddress = config.gateway ?? config.networkIp
    proto.providerConfiguration = config.toDict()

    NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, error in
      guard error == nil else { Self.finish(false, result); return }
      let manager = managers?.first { Self.isOurs($0) } ?? NETunnelProviderManager()
      manager.protocolConfiguration = proto
      manager.localizedDescription = "BeyondNetwork"
      manager.isEnabled = true
      manager.saveToPreferences { saveError in
        guard saveError == nil else { Self.finish(false, result); return }
        // Apple 明确要求：save 之后必须重新 load 才能 startVPNTunnel。
        manager.loadFromPreferences { reloadError in
          guard reloadError == nil else { Self.finish(false, result); return }
          self?.manager = manager
          do {
            try manager.connection.startVPNTunnel()
            Self.finish(true, result)
          } catch {
            Self.finish(false, result)
          }
        }
      }
    }
  }

  private func stop(result: @escaping FlutterResult) {
    NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, _ in
      let manager = managers?.first { Self.isOurs($0) }
      manager?.connection.stopVPNTunnel()
      self?.manager = manager
      Self.finish(true, result)
    }
  }

  private func status(result: @escaping FlutterResult) {
    NETunnelProviderManager.loadAllFromPreferences { managers, _ in
      let state = managers?.first { Self.isOurs($0) }?.connection.status ?? .invalid
      Self.finish(Self.statusMap(state), result)
    }
  }

  @objc private func vpnStatusChanged(_ note: Notification) {
    guard let connection = note.object as? NEVPNConnection,
          connection === manager?.connection else { return }
    let map = Self.statusMap(connection.status)
    DispatchQueue.main.async { [weak self] in
      // 额外推送（Dart 可忽略）；主契约仍以 status() 轮询为准。
      self?.methodChannel?.invokeMethod("onStatusChanged", arguments: map, result: nil)
    }
  }

  private static func isOurs(_ manager: NETunnelProviderManager) -> Bool {
    (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
      == DshBeyondVpnChannels.providerBundleId
  }

  private static func statusMap(_ state: NEVPNStatus) -> [String: Any] {
    let text: String
    switch state {
    case .connected: text = "connected"
    case .connecting: text = "connecting"
    case .disconnected: text = "disconnected"
    case .disconnecting: text = "disconnecting"
    case .reasserting: text = "reasserting"
    case .invalid: text = "invalid"
    @unknown default: text = "unknown"
    }
    return ["status": text, "connected": state == .connected]
  }

  private static func finish(_ value: Any, _ result: @escaping FlutterResult) {
    DispatchQueue.main.async { result(value) }
  }
}

// MARK: - 包 EventChannel

final class BeyondPacketStream: NSObject, FlutterStreamHandler {
  private var sink: FlutterEventSink?
  private var timer: DispatchSourceTimer?
  private let queue = DispatchQueue(label: "dsh.beyondvpn.packets", qos: .utility)
  private let bridge = BeyondPacketBridge(appGroup: DshBeyondVpnChannels.appGroupId)

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    startPolling()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stopPolling()
    sink = nil
    return nil
  }

  private func startPolling() {
    stopPolling()
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now(), repeating: .milliseconds(10))
    timer.setEventHandler { [weak self] in
      guard let self = self, let sink = self.sink else { return }
      let packets = self.bridge.dequeueFromTun()
      guard !packets.isEmpty else { return }
      DispatchQueue.main.async {
        for packet in packets { sink(FlutterStandardTypedData(bytes: packet)) }
      }
    }
    timer.resume()
    self.timer = timer
  }

  private func stopPolling() {
    timer?.cancel()
    timer = nil
  }
}
