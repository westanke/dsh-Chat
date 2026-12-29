import Foundation

/// `dshchat/device_tools` 的 iOS 原生通道核心（不依赖 Flutter / UIKit）。
///
/// 与 Android `DeviceToolsChannel.kt` 同契约：
/// - `describe` → `{platform: "ios", modules: {name: {available, tools, permission}}}`
/// - `invoke({invocationId, tool, arguments, timeoutMs})` → 立即返回 true，结果走 events
/// - `cancel({invocationId})` → bool
/// - `requestPermission({module})` → bool（实际弹窗由 DshDeviceToolsChannel 完成）
///
/// 把纯逻辑抽出来是为了在 Linux 上用 swift-corelibs-foundation 编译跑单测，
/// 无需 Xcode / macOS；iOS target 只多挂一个 Swift 文件。
enum DshDeviceToolErrorCode {
  static let badArguments = "bad_arguments"
  static let unsupported = "unsupported"
  static let unavailable = "unavailable"
  static let permissionDenied = "permission_denied"
  static let timeout = "timeout"
  static let cancelled = "cancelled"
  static let notFound = "not_found"
  static let conflict = "conflict"
  static let internalError = "internal_error"
}

/// iOS 当前登记的七个模块与工具清单（与 Android 对齐，未实现的工具在 describe 里标 false）。
enum DshDeviceToolsCatalog {
  static let calendarTools = ["calendar.create", "calendar.busy"]
  static let reminderTools = ["reminders.create", "reminders.list"]
  static let locationTools = [
    "location.precise", "location.current",
    "maps.search", "maps.geocode", "maps.reverse-geocode",
    "maps.directions", "maps.open",
    "maps.markers.create", "maps.markers.list", "maps.markers.update", "maps.markers.delete",
  ]
  static let photoTools = ["photos.select"]
  static let musicTools = [
    "music.catalog-search", "music.library", "music.play-library", "music.search",
    "music.state", "music.play", "music.pause", "music.seek",
  ]
  static let healthTools = ["health.daily-summary"]
  static let alarmTools = ["alarms.open-create", "alarms.create", "alarms.list", "alarms.cancel"]

  static let moduleOrder = [
    "calendar", "reminders", "location", "photos", "music", "health", "alarms",
  ]

  static let toolsByModule: [String: [String]] = [
    "calendar": calendarTools,
    "reminders": reminderTools,
    "location": locationTools,
    "photos": photoTools,
    "music": musicTools,
    "health": healthTools,
    "alarms": alarmTools,
  ]

  static func moduleOf(tool: String) -> String? {
    for module in moduleOrder {
      if let tools = toolsByModule[module], tools.contains(tool) {
        return module
      }
    }
    return nil
  }
}

/// 一次设备工具调用的上下文；结果只投递一次。
final class DshDeviceToolInvocation {
  let invocationId: String
  let tool: String
  let args: [String: Any]
  let timeoutMs: Int
  let module: String?
  private let deliver: ([String: Any]) -> Void
  private let onFinished: (String) -> Void
  private let lock = NSLock()
  private var done = false
  private var cancelledFlag = false

  init(
    invocationId: String,
    tool: String,
    args: [String: Any],
    timeoutMs: Int,
    deliver: @escaping ([String: Any]) -> Void,
    onFinished: @escaping (String) -> Void
  ) {
    self.invocationId = invocationId
    self.tool = tool
    self.args = args
    self.timeoutMs = timeoutMs
    self.module = DshDeviceToolsCatalog.moduleOf(tool: tool)
    self.deliver = deliver
    self.onFinished = onFinished
  }

  var isFinished: Bool {
    lock.lock(); defer { lock.unlock() }
    return done
  }

  var isCancelled: Bool {
    lock.lock(); defer { lock.unlock() }
    return cancelledFlag
  }

  func succeed(_ result: [String: Any]) {
    finish([
      "type": "result",
      "invocationId": invocationId,
      "status": "success",
      "result": result,
    ])
  }

  func fail(_ code: String, _ message: String) {
    finish([
      "type": "result",
      "invocationId": invocationId,
      "status": "failure",
      "errorCode": code,
      "message": message,
    ])
  }

  /// Dart 侧随后自己回 `device-tool-cancelled`，原生不再投递结果。
  @discardableResult
  func cancel() -> Bool {
    lock.lock()
    let won = !done
    if won {
      done = true
      cancelledFlag = true
    }
    lock.unlock()
    if won { onFinished(invocationId) }
    return won
  }

  private func finish(_ event: [String: Any]) {
    lock.lock()
    let won = !done
    if won { done = true }
    lock.unlock()
    guard won else { return }
    onFinished(invocationId)
    deliver(event)
  }
}

/// 平台无关的通道状态机：参数校验、pending/超时/取消、事件缓冲与权限事件。
final class DshDeviceToolsCore {
  private let lock = NSLock()
  private var pending: [String: DshDeviceToolInvocation] = [:]
  private var timeouts: [String: () -> Void] = [:]
  private var buffer: [[String: Any]] = []
  private var sink: (([String: Any]) -> Void)?
  private var activePermissionModule: String?
  private var moduleAvailability: [String: Bool]
  private var permissionStates: [String: String]

  init(
    moduleAvailability: [String: Bool] = [:],
    permissionStates: [String: String] = [:]
  ) {
    var availability: [String: Bool] = [:]
    var permissions: [String: String] = [:]
    for module in DshDeviceToolsCatalog.moduleOrder {
      availability[module] = moduleAvailability[module] ?? false
      permissions[module] = permissionStates[module] ?? "not_determined"
    }
    self.moduleAvailability = availability
    self.permissionStates = permissions
  }

  // MARK: - 事件流

  func setSink(_ sink: (([String: Any]) -> Void)?) {
    lock.lock()
    self.sink = sink
    let queued = buffer
    buffer.removeAll()
    lock.unlock()
    if let sink = sink {
      for event in queued { sink(event) }
    }
  }

  private func emit(_ event: [String: Any]) {
    lock.lock()
    let target = sink
    if target == nil { buffer.append(event) }
    lock.unlock()
    target?(event)
  }

  func setPermission(_ state: String, for module: String) {
    lock.lock()
    permissionStates[module] = state
    lock.unlock()
    emit(["type": "permission", "module": module, "permission": state])
  }

  func setAvailable(_ available: Bool, for module: String) {
    lock.lock()
    moduleAvailability[module] = available
    lock.unlock()
  }

  func beginPermissionRequest(for module: String) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard activePermissionModule == nil else { return false }
    activePermissionModule = module
    return true
  }

  func endPermissionRequest(_ granted: Bool, available: Bool? = nil) {
    lock.lock()
    let module = activePermissionModule
    activePermissionModule = nil
    if let module = module, let available = available {
      moduleAvailability[module] = available
    }
    lock.unlock()
    guard let module = module else { return }
    setPermission(granted ? "granted" : "denied", for: module)
  }

  // MARK: - 元信息

  func describe(platform: String = "ios") -> [String: Any] {
    lock.lock()
    let availability = moduleAvailability
    let permissions = permissionStates
    lock.unlock()
    var modules: [String: Any] = [:]
    for module in DshDeviceToolsCatalog.moduleOrder {
      let available = availability[module] ?? false
      modules[module] = [
        "available": available,
        "tools": available ? (DshDeviceToolsCatalog.toolsByModule[module] ?? []) : [],
        "permission": permissions[module] ?? "not_determined",
      ]
    }
    return ["platform": platform, "modules": modules]
  }

  // MARK: - 调用生命周期

  /// 返回错误码，nil 表示已接受。
  func accept(
    arguments: Any?,
    scheduleTimeout: (@escaping () -> Void, Int) -> Void,
    cancelTimeout: @escaping (@escaping () -> Void) -> Void = { _ in }
  ) -> String? {
    guard let raw = arguments as? [String: Any] else { return DshDeviceToolErrorCode.badArguments }
    guard let invocationId = raw["invocationId"] as? String,
          !invocationId.isEmpty, invocationId.count <= 128 else {
      return DshDeviceToolErrorCode.badArguments
    }
    guard let tool = raw["tool"] as? String,
          !tool.isEmpty, tool.count <= 64 else {
      return DshDeviceToolErrorCode.badArguments
    }
    let argsRaw = raw["arguments"] as? [String: Any] ?? [:]
    var args: [String: Any] = [:]
    for (key, value) in argsRaw where key.count <= 64 {
      args[key] = value
    }
    let timeoutRaw = (raw["timeoutMs"] as? NSNumber)?.intValue ?? 120000
    let timeoutMs = max(1000, min(120000, timeoutRaw))

    let invocation = DshDeviceToolInvocation(
      invocationId: invocationId,
      tool: tool,
      args: args,
      timeoutMs: timeoutMs,
      deliver: { [weak self] event in self?.emit(event) },
      onFinished: { [weak self] _ in
        guard let self = self else { return }
        self.lock.lock()
        self.pending.removeValue(forKey: invocationId)
        let timer = self.timeouts.removeValue(forKey: invocationId)
        self.lock.unlock()
        if let timer = timer { cancelTimeout(timer) }
      }
    )

    lock.lock()
    if pending[invocationId] != nil {
      lock.unlock()
      return DshDeviceToolErrorCode.conflict
    }
    pending[invocationId] = invocation
    let onTimeout = { [weak invocation] in
      invocation?.fail(DshDeviceToolErrorCode.timeout, "工具执行超时（\(timeoutMs)ms）")
    }
    let cancelTimeout: () -> Void = { _ = onTimeout }
    timeouts[invocationId] = cancelTimeout
    lock.unlock()

    scheduleTimeout(cancelTimeout, timeoutMs)
    return nil
  }

  func invocation(for invocationId: String) -> DshDeviceToolInvocation? {
    lock.lock(); defer { lock.unlock() }
    return pending[invocationId]
  }

  func cancel(invocationId: String) -> Bool {
    guard !invocationId.isEmpty, let invocation = invocation(for: invocationId) else { return false }
    return invocation.cancel()
  }

  func cancelAll() {
    lock.lock()
    let snapshot = Array(pending.values)
    pending.removeAll()
    timeouts.removeAll()
    lock.unlock()
    for invocation in snapshot { _ = invocation.cancel() }
  }
}
