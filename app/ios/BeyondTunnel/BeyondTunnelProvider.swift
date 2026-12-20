import Darwin
import Foundation
import NetworkExtension

/// 比扬云连接（BeyondNetwork）的 iOS Packet Tunnel Provider —— 独立 App Extension 进程。
///
/// 职责边界：
/// - 只做 TUN：用 `NEPacketTunnelNetworkSettings` 配好 IPv4/路由/DNS/MTU，再用
///   `packetFlow.readPackets` / `writePackets` 收发裸 IP 包。
/// - 不跑 Dart 协议层（Dart VM 不在 extension）。收发包经 App Group 文件队列与
///   主 App 的 `dsh/beyondvpn/packets` EventChannel / `write()` 对接（详见
///   `DshBeyondVpnChannels.swift` 文件头的 IPC 边界说明：需真机验证）。
/// - IPv6 按规范「可选」暂不配置；如需 IPv6 请在 settings 上补 `ipv6Settings`。
/// - `tunnelOverhead` 取 80 字节（通用隧道经验值），应按比扬云真实封装开销再调。
/// - 本机 Linux 无 Xcode，无法编译/签名；entitlements 需开发者账号开通。
final class BeyondTunnelProvider: NEPacketTunnelProvider {
  private var bridge: ExtensionPacketBridge?
  private var isReading = false
  private var writeTimer: DispatchSourceTimer?
  private let writeQueue = DispatchQueue(label: "dsh.beyondtunnel.write", qos: .utility)

  override func startTunnel(
    options: [String: NSObject]?,
    completionHandler: @escaping (Error?) -> Void
  ) {
    let raw = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration as? [String: Any]
    guard let config = BeyondTunnelConfig.from(raw ?? [:]) else {
      completionHandler(Self.error("invalid provider configuration"))
      return
    }
    bridge = ExtensionPacketBridge(appGroup: "group.com.dsh.dshchat.beyond")

    let settings = NEPacketTunnelNetworkSettings(
      tunnelRemoteAddress: config.gateway ?? config.networkIp
    )
    let ipv4 = NEIPv4Settings(addresses: [config.networkIp], subnetMasks: [config.mask])
    var includedRoutes: [NEIPv4Route] = []
    var routeAddresses = Set<String>()
    // 对齐官方 TunnelVpnService.prepareRoutes：网关前三段 + .0/mask 显式入路由，
    // 否则桥的 100.64.x.x 不在隧道路由里，流量走物理网卡 → 虚拟网探活超时。
    if let gateway = config.gateway {
      let parts = gateway.split(separator: ".", omittingEmptySubsequences: false)
      if parts.count == 4 {
        let subnet = "\(parts[0]).\(parts[1]).\(parts[2]).0"
        routeAddresses.insert(subnet)
        includedRoutes.append(NEIPv4Route(destinationAddress: subnet, subnetMask: config.mask))
      }
    }
    for route in config.routes.compactMap({ route -> NEIPv4Route? in
      let parts = route.split(separator: "/", maxSplits: 1).map(String.init)
      guard let address = parts.first, parts.count == 2 else { return nil }
      guard routeAddresses.insert(address).inserted else { return nil }
      return NEIPv4Route(destinationAddress: address, subnetMask: parts[1])
    }) {
      includedRoutes.append(route)
    }
    ipv4.includedRoutes = includedRoutes
    settings.ipv4Settings = ipv4

    let dns = NEDNSSettings(servers: config.dns)
    dns.matchDomains = [""] // 全部 DNS 走隧道
    settings.dnsSettings = dns

    settings.mtu = NSNumber(value: config.mtu)
    settings.tunnelOverhead = NSNumber(value: 80)

    setTunnelNetworkSettings(settings) { [weak self] error in
      guard let self = self, error == nil else {
        completionHandler(error)
        return
      }
      self.startReadLoop()
      self.startWritePoll()
      completionHandler(nil)
    }
  }

  override func stopTunnel(
    with reason: NEProviderStopReason,
    completionHandler: @escaping () -> Void
  ) {
    isReading = false
    writeTimer?.cancel()
    writeTimer = nil
    completionHandler()
  }

  // MARK: - 数据包收发

  /// TUN -> 主 App：readPackets 是异步回调，回调里再次调用不构成栈增长。
  private func startReadLoop() {
    guard !isReading else { return }
    isReading = true
    packetFlow.readPackets { [weak self] packets, _ in
      guard let self = self, self.isReading else { return }
      for packet in packets { self.bridge?.enqueueFromTun(packet) }
      self.startReadLoop()
    }
  }

  /// 主 App -> TUN：轮询 to-tun 目录，把 Dart 下发的包写回 packetFlow。
  private func startWritePoll() {
    writeTimer?.cancel()
    let timer = DispatchSource.makeTimerSource(queue: writeQueue)
    timer.schedule(deadline: .now(), repeating: .milliseconds(10))
    timer.setEventHandler { [weak self] in
      guard let self = self else { return }
      let packets = self.bridge?.dequeueToTun() ?? []
      for packet in packets {
        self.packetFlow.writePackets([packet], withProtocols: [NSNumber(value: AF_INET)])
      }
    }
    timer.resume()
    writeTimer = timer
  }

  private static func error(_ message: String) -> NSError {
    NSError(
      domain: "com.dsh.dshchat.BeyondTunnel",
      code: 1,
      userInfo: [NSLocalizedDescriptionKey: message]
    )
  }
}

// MARK: - 配置模型（与 DshBeyondVpnChannels.swift 内同名 struct 必须同步）

struct BeyondTunnelConfig: Codable {
  var networkIp: String
  var mask: String
  var routes: [String]
  var dns: [String]
  var gateway: String?
  var mtu: Int

  static func from(_ dict: [String: Any]) -> BeyondTunnelConfig? {
    guard let ip = dict["networkIp"] as? String, !ip.isEmpty,
          let rawMask = dict["mask"] as? String,
          let mask = normalizeMask(rawMask) else { return nil }
    let rawRoutes = (dict["routes"] as? [String]) ?? []
    let dns = (dict["dns"] as? [String]) ?? []
    let gateway = (dict["gateway"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    let mtu: Int
    if let value = dict["mtu"] as? Int { mtu = value }
    else if let number = dict["mtu"] as? NSNumber { mtu = number.intValue }
    else { mtu = 1500 }
    return BeyondTunnelConfig(
      networkIp: ip, mask: mask,
      routes: rawRoutes.compactMap(normalizeRoute),
      dns: dns, gateway: gateway, mtu: max(576, min(mtu, 9000))
    )
  }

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

  static func normalizeRoute(_ raw: String) -> String? {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    let parts = text.split(separator: "/", maxSplits: 1).map(String.init)
    guard isValidIPv4(parts[0]) else { return nil }
    let mask = parts.count == 2 ? (normalizeMask(parts[1]) ?? "255.255.255.255") : "255.255.255.255"
    return "\(parts[0])/\(mask)"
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

// MARK: - extension 侧文件队列（与 DshBeyondVpnChannels.swift 内同名类必须同步）

final class ExtensionPacketBridge {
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

  /// TUN 读到 -> 主 App：一个包一个原子写文件。
  func enqueueFromTun(_ packet: Data) -> Bool {
    guard let from = fromTunDir, !packet.isEmpty else { return false }
    let url = from.appendingPathComponent("\(UUID().uuidString).pkt")
    return (try? packet.write(to: url, options: .atomic)) != nil
  }

  /// 主 App 下发 -> TUN：取出并删掉 to-tun 目录里所有包。
  func dequeueToTun() -> [Data] {
    guard let to = toTunDir else { return [] }
    let files = (try? FileManager.default.contentsOfDirectory(
      at: to, includingPropertiesForKeys: nil
    )) ?? []
    var packets: [Data] = []
    for url in files where url.pathExtension == "pkt" {
      if let data = try? Data(contentsOf: url) { packets.append(data) }
      try? FileManager.default.removeItem(at: url)
    }
    return packets
  }
}
