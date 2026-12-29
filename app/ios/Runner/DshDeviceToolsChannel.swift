import Flutter
import Foundation
import UIKit
import EventKit
import CoreLocation
import Photos
import MediaPlayer

/// 原生工具执行错误（跨文件共享，供 Support 构造）。
struct DshDeviceToolError: Error {
  let code: String
  let message: String
}

/// `dshchat/device_tools` 的 iOS 原生实现，对接 Android `DeviceToolsChannel.kt`。
/// 结果与权限事件由 `DshDeviceToolsCore` 统一投递，异常一律转为 failure 事件，不向通道外抛。
final class DshDeviceToolsChannel: NSObject,
  FlutterPlugin, FlutterStreamHandler, CLLocationManagerDelegate {

  private static let methodName = "dshchat/device_tools"
  private static let eventName = "dshchat/device_tools/events"

  private let core = DshDeviceToolsCore(moduleAvailability: DshDeviceToolsSupport.moduleAvailability())
  private let eventStore = EKEventStore()
  private let locationManager = CLLocationManager()
  private let queue = DispatchQueue(label: "com.dsh.dshchat.device_tools.io", attributes: .concurrent)
  private var methodChannel: FlutterMethodChannel?
  private var eventChannel: FlutterEventChannel?
  private var photoPicker: PhotoPicker?
    private var locationCompletion: ((Result<[String: Any], DshDeviceToolError>) -> Void)?
  private var locationDenied = false

  static func register(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "DshDeviceTools") else { return }
    let instance = DshDeviceToolsChannel()
    instance.attach(to: registrar.messenger())
  }

  func attach(to messenger: FlutterBinaryMessenger) {
    let methods = FlutterMethodChannel(name: Self.methodName, binaryMessenger: messenger)
    let events = FlutterEventChannel(name: Self.eventName, binaryMessenger: messenger)
    methods.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    events.setStreamHandler(self)
    methodChannel = methods
    eventChannel = events
    locationManager.delegate = self
    refreshPermissionStates()
  }

  func detach() {
    core.cancelAll()
    core.setSink(nil)
    methodChannel?.setMethodCallHandler(nil)
    eventChannel?.setStreamHandler(nil)
    methodChannel = nil
    eventChannel = nil
    locationManager.delegate = nil
    dismissPicker()
  }

  deinit {
    core.cancelAll()
  }

  // MARK: - FlutterStreamHandler

  func onListen(withArguments arguments: Any?, events eventSink: @escaping FlutterEventSink) -> FlutterError? {
    core.setSink(eventSink)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    core.setSink(nil)
    return nil
  }

  // MARK: - MethodChannel

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "describe":
      result(core.describe())
    case "invoke":
      let error = core.accept(
        arguments: call.arguments,
        scheduleTimeout: { [weak self] timer, ms in
          self?.queue.asyncAfter(deadline: .now() + .milliseconds(ms)) { timer() }
        },
        cancelTimeout: { timer in
          // 超时回调内部已做一次性结算，取消只让它空跑；无需额外句柄。
          _ = timer
        }
      )
      if let error = error {
        result(FlutterError(code: error, message: error, details: nil))
        return
      }
      result(true)
      if let args = call.arguments as? [String: Any],
         let invocationId = args["invocationId"] as? String,
         let invocation = core.invocation(for: invocationId) {
        dispatch(invocation)
      }
    case "cancel":
      let invocationId = (call.arguments as? [String: Any])?["invocationId"] as? String ?? ""
      result(core.cancel(invocationId: invocationId))
    case "requestPermission":
      let module = (call.arguments as? [String: Any])?["module"] as? String ?? ""
      requestPermission(module: module, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - 权限

  private func refreshPermissionStates() {
    core.setPermission(ekAuthorizationStatusDescription(EKEventStore.authorizationStatus(for: .event)), for: "calendar")
    core.setPermission(ekAuthorizationStatusDescription(EKEventStore.authorizationStatus(for: .reminder)), for: "reminders")
    switch CLLocationManager.authorizationStatus() {
    case .authorizedAlways, .authorizedWhenInUse:
      core.setPermission("granted", for: "location")
    case .denied, .restricted:
      core.setPermission("denied", for: "location")
    default:
      core.setPermission("not_determined", for: "location")
    }
    switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
    case .authorized, .limited:
      core.setPermission("granted", for: "photos")
    case .denied, .restricted:
      core.setPermission("denied", for: "photos")
    default:
      core.setPermission("not_determined", for: "photos")
    }
    if #available(iOS 17.0, *) {
      switch MPMediaLibrary.authorizationStatus() {
      case .authorized:
        core.setPermission("granted", for: "music")
      case .denied, .restricted:
        core.setPermission("denied", for: "music")
      default:
        core.setPermission("not_determined", for: "music")
      }
    } else {
      core.setPermission(MPMediaLibrary.authorizationStatus() == .authorized ? "granted" : "not_determined", for: "music")
    }
  }

  private func ekAuthorizationStatusDescription(_ status: EKAuthorizationStatus) -> String {
    switch status {
    case .authorized: return "granted"
    case .denied, .restricted: return "denied"
    default: return "not_determined"
    }
  }

  private func requestPermission(module: String, result: @escaping FlutterResult) {
    switch module {
    case "calendar":
      requestEKPermission(.event, module: "calendar", result: result)
    case "reminders":
      requestEKPermission(.reminder, module: "reminders", result: result)
    case "location":
      let status = CLLocationManager.authorizationStatus()
      if status == .authorizedAlways || status == .authorizedWhenInUse {
        result(true)
        return
      }
      guard core.beginPermissionRequest(for: module) else {
        result(false)
        return
      }
      locationManager.requestWhenInUseAuthorization()
      // 系统授权回调不经过本类；用状态轮询兜底，避免 result 悬挂。
      var attempts = 0
      func poll() {
        attempts += 1
        let current = CLLocationManager.authorizationStatus()
        if current == .authorizedAlways || current == .authorizedWhenInUse || current == .denied || current == .restricted || attempts >= 40 {
          let granted = current == .authorizedAlways || current == .authorizedWhenInUse
          core.endPermissionRequest(granted, available: granted)
          updateAvailability()
          result(granted)
          return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: poll)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: poll)
    case "photos":
      guard core.beginPermissionRequest(for: module) else {
        result(false)
        return
      }
      PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
        let granted = status == .authorized || status == .limited
        self?.core.endPermissionRequest(granted, available: granted)
        self?.updateAvailability()
        DispatchQueue.main.async { result(granted) }
      }
    case "music":
      if #available(iOS 17.0, *) {
        guard core.beginPermissionRequest(for: module) else {
          result(false)
          return
        }
        MPMediaLibrary.requestAuthorization { [weak self] status in
          let granted = status == .authorized
          self?.core.endPermissionRequest(granted, available: granted)
          self?.updateAvailability()
          DispatchQueue.main.async { result(granted) }
        }
      } else {
        let granted = MPMediaLibrary.authorizationStatus() == .authorized
        core.setPermission(granted ? "granted" : "not_determined", for: module)
        result(granted)
      }
    default:
      result(false)
    }
  }

  private func requestEKPermission(_ type: EKEntityType, module: String, result: @escaping FlutterResult) {
    let status = EKEventStore.authorizationStatus(for: type)
    if status == .authorized {
      result(true)
      return
    }
    guard core.beginPermissionRequest(for: module) else {
      result(false)
      return
    }
    let completion: (Bool, Error?) -> Void = { [weak self] granted, _ in
      self?.core.endPermissionRequest(granted, available: granted)
      self?.updateAvailability()
      DispatchQueue.main.async { result(granted) }
    }
    if #available(iOS 17.0, *) {
      if type == .event {
        eventStore.requestFullAccessToEvents(completion: completion)
      } else {
        eventStore.requestFullAccessToReminders(completion: completion)
      }
    } else {
      eventStore.requestAccess(to: type, completion: completion)
    }
  }

  // MARK: - 工具派发

  private func dispatch(_ invocation: DshDeviceToolInvocation) {
    let tool = invocation.tool
    guard let module = invocation.module else {
      invocation.fail(DshDeviceToolErrorCode.unsupported, "未知设备工具：\(tool)")
      return
    }
    queue.async { [weak self] in
      guard let self = self, !invocation.isFinished else { return }
      do {
        try self.perform(tool: tool, args: invocation.args, invocation: invocation) { result in
          guard !invocation.isFinished else { return }
          switch result {
          case .success(let payload):
            DispatchQueue.main.async { invocation.succeed(payload) }
          case .failure(let error):
            DispatchQueue.main.async { invocation.fail(error.code, error.message) }
          }
        }
      } catch let error as DshDeviceToolError {
        guard !invocation.isFinished else { return }
        DispatchQueue.main.async { invocation.fail(error.code, error.message) }
      } catch {
        guard !invocation.isFinished else { return }
        DispatchQueue.main.async { invocation.fail(DshDeviceToolErrorCode.internalError, error.localizedDescription) }
      }
    }
  }

  private func requirePermission(_ module: String) throws {
    let description = core.describe()
    guard let modules = description["modules"] as? [String: Any],
          let row = modules[module] as? [String: Any],
          row["available"] as? Bool == true else {
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.unavailable, message: "\(module) 模块不可用")
    }
    guard let permission = row["permission"] as? String,
          permission == "granted" || permission == "authorized" || permission == "allowed" else {
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.permissionDenied, message: "\(module) 权限未授予")
    }
  }

  private func perform(
    tool: String,
    args: [String: Any],
    invocation: DshDeviceToolInvocation,
    completion: @escaping (Result<[String: Any], DshDeviceToolError>) -> Void
  ) throws {
    switch tool {
    case "calendar.create", "calendar.busy":
      try requirePermission("calendar")
      completion(.success(try performCalendar(tool: tool, args: args, store: eventStore)))
    case "reminders.create", "reminders.list":
      try requirePermission("reminders")
      completion(.success(try performReminders(tool: tool, args: args, store: eventStore)))
    case "location.current", "location.precise":
      try requirePermission("location")
      performLocation(precise: tool == "location.precise", completion: completion)
    case "photos.select":
      try requirePermission("photos")
      try performPhotoSelect(invocation: invocation) { completion(.success([:])) }
    case "music.state":
      try requirePermission("music")
      completion(.success(DshDeviceToolsSupport.musicState()))
    case "music.play", "music.pause", "music.seek",
         "music.library", "music.search", "music.catalog-search", "music.play-library":
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.unavailable, message: "iOS 不支持该音乐工具")
    case "health.daily-summary":
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.unavailable, message: "iOS 未接入健康共享")
    case "alarms.open-create", "alarms.create", "alarms.list", "alarms.cancel":
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.unavailable, message: "iOS 不支持系统闹钟写入")
    case "maps.open":
      guard let latitude = args["latitude"] as? Double,
            let longitude = args["longitude"] as? Double else {
        throw DshDeviceToolError(code: DshDeviceToolErrorCode.badArguments, message: "latitude/longitude 缺失")
      }
      try DshDeviceToolsSupport.openMaps(
        latitude: latitude, longitude: longitude,
        name: args["name"] as? String, mode: args["mode"] as? String
      )
      completion(.success(["ready": true]))
    case "maps.search", "maps.geocode", "maps.reverse-geocode", "maps.directions",
         "maps.markers.create", "maps.markers.list", "maps.markers.update", "maps.markers.delete":
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.unavailable, message: "iOS 不支持该地图工具")
    default:
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.unsupported, message: "未知设备工具：\(tool)")
    }
  }

  // MARK: - 日历 / 提醒

  private func performCalendar(tool: String, args: [String: Any], store: EKEventStore) throws -> [String: Any] {
    let timeZone = (args["timeZone"] as? String).flatMap { TimeZone(identifier: $0) } ?? TimeZone.current
    if tool == "calendar.create" {
      guard let title = args["title"] as? String, !title.isEmpty else {
        throw DshDeviceToolError(code: DshDeviceToolErrorCode.badArguments, message: "title 缺失")
      }
      let start = try DshDeviceToolsJSON.date(args["start"], field: "start")
      let end = try DshDeviceToolsJSON.date(args["end"], field: "end")
      guard end > start else {
        throw DshDeviceToolError(code: DshDeviceToolErrorCode.badArguments, message: "end 必须晚于 start")
      }
      let operationId = try DshDeviceToolsJSON.requiredString(args["operationId"], field: "operationId")
      let allDay = args["allDay"] as? Bool ?? false
      let event = EKEvent(eventStore: store)
      event.title = title
      event.calendar = store.defaultCalendarForNewEvents
      event.startDate = start
      event.endDate = end
      event.timeZone = timeZone
      if let notes = args["notes"] as? String { event.notes = notes }
      if let location = args["location"] as? String { event.location = location }
      event.isAllDay = allDay
      do {
        try store.save(event, span: .thisEvent)
      } catch {
        throw DshDeviceToolError(code: DshDeviceToolErrorCode.internalError, message: error.localizedDescription)
      }
      return [
        "id": event.eventIdentifier ?? "",
        "title": event.title,
        "start": DshDeviceToolsJSON.iso(start, timeZone: timeZone),
        "end": DshDeviceToolsJSON.iso(end, timeZone: timeZone),
        "timeZone": timeZone.identifier,
        "allDay": allDay,
        "operationId": operationId,
        "status": "created",
      ]
    }
    let start = try DshDeviceToolsJSON.date(args["start"], field: "start")
    let end = try DshDeviceToolsJSON.date(args["end"], field: "end")
    guard end > start, end.timeIntervalSince(start) <= 8 * 86400 else {
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.badArguments, message: "start/end 区间非法")
    }
    let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
    let events = store.events(matching: predicate).map { event -> [String: Any] in
      [
        "eventIdentifier": event.eventIdentifier ?? "",
        "title": event.title ?? "",
        "start": DshDeviceToolsJSON.iso(event.startDate, timeZone: timeZone),
        "end": DshDeviceToolsJSON.iso(event.endDate, timeZone: timeZone),
        "allDay": event.isAllDay,
      ]
    }
    return ["events": events]
  }

  private func performReminders(tool: String, args: [String: Any], store: EKEventStore) throws -> [String: Any] {
    let timeZone = (args["timeZone"] as? String).flatMap { TimeZone(identifier: $0) } ?? TimeZone.current
    if tool == "reminders.create" {
      guard let title = args["title"] as? String, !title.isEmpty else {
        throw DshDeviceToolError(code: DshDeviceToolErrorCode.badArguments, message: "title 缺失")
      }
      let operationId = try DshDeviceToolsJSON.requiredString(args["operationId"], field: "operationId")
      let reminder = EKReminder(eventStore: store)
      reminder.title = title
      reminder.calendar = store.defaultCalendarForNewReminders()
      if let notes = args["notes"] as? String { reminder.notes = notes }
      let dueDate = (args["dueDate"] as? String).flatMap { DshDeviceToolsJSON.parseDate($0) }
      if let dueDate = dueDate {
        reminder.dueDateComponents = Calendar.current.dateComponents(
          [.year, .month, .day, .hour, .minute], from: dueDate
        )
      }
      do {
        try store.save(reminder, commit: true)
      } catch {
        throw DshDeviceToolError(code: DshDeviceToolErrorCode.internalError, message: error.localizedDescription)
      }
      return [
        "id": reminder.calendarItemIdentifier,
        "title": title,
        "dueDate": dueDate.map { DshDeviceToolsJSON.iso($0, timeZone: timeZone) } ?? NSNull(),
        "timeZone": timeZone.identifier,
        "notify": args["notify"] as? Bool ?? (dueDate != nil),
        "priority": (args["priority"] as? NSNumber)?.intValue ?? 0,
        "operationId": operationId,
        "status": "created",
      ]
    }
    let start = try DshDeviceToolsJSON.date(args["start"], field: "start")
    let end = try DshDeviceToolsJSON.date(args["end"], field: "end")
    guard end > start, end.timeIntervalSince(start) <= 8 * 86400 else {
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.badArguments, message: "start/end 区间非法")
    }
    let predicate = store.predicateForReminders(in: nil)
    let items = try fetchRemindersSync(store: store, predicate: predicate)
    let mapped = items.map { item -> [String: Any] in
      [
        "id": item.calendarItemIdentifier,
        "title": item.title ?? "",
        "completed": item.isCompleted,
        "dueDate": DshDeviceToolsJSON.isoFromComponents(item.dueDateComponents, timeZone: timeZone),
      ]
    }
    return ["reminders": mapped]
  }

  private func fetchRemindersSync(store: EKEventStore, predicate: NSPredicate) throws -> [EKReminder] {
    let sem = DispatchSemaphore(value: 0)
    var resultItems: [EKReminder] = []
    var resultError: Error?
    store.fetchReminders(matching: predicate) { items in
      resultItems = items ?? []
      resultError = nil
      sem.signal()
    }
    if sem.wait(timeout: .now() + 20) == .timedOut {
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.unavailable, message: "提醒查询超时")
    }
    if let error = resultError { throw error }
    return resultItems
  }

  // MARK: - 定位

  private func performLocation(precise: Bool, completion: @escaping (Result<[String: Any], DshDeviceToolError>) -> Void) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else {
        completion(.failure(DshDeviceToolError(code: DshDeviceToolErrorCode.unavailable, message: "通道已释放")))
        return
      }
      self.locationCompletion = completion
      self.locationDenied = precise
      self.locationManager.desiredAccuracy = precise ? kCLLocationAccuracyBest : kCLLocationAccuracyKilometer
      self.locationManager.requestLocation()
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let location = locations.last, let completion = locationCompletion else { return }
    locationCompletion = nil
    let precise = locationDenied
    let lat = precise ? location.coordinate.latitude : (location.coordinate.latitude * 1000).rounded() / 1000
    let lon = precise ? location.coordinate.longitude : (location.coordinate.longitude * 1000).rounded() / 1000
    let accuracy = precise ? location.horizontalAccuracy : max(location.horizontalAccuracy, 1500)
    let payload: [String: Any] = [
      "latitude": lat,
      "longitude": lon,
      "precision": precise ? "precise" : "coarse",
      "horizontalAccuracyMeters": accuracy,
      "sampledAt": DshDeviceToolsJSON.iso(location.timestamp),
    ]
    if precise {
      CLGeocoder().reverseGeocodeLocation(location) { placemarks, _ in
        var result = payload
        if let place = placemarks?.first {
          let address = [place.name, place.subLocality, place.locality, place.administrativeArea, place.country]
            .compactMap { $0 }.joined(separator: ", ")
          result["address"] = address
        }
        DispatchQueue.main.async { completion(.success(result)) }
      }
    } else {
      DispatchQueue.main.async { completion(.success(payload)) }
    }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    guard let completion = locationCompletion else { return }
    locationCompletion = nil
    DispatchQueue.main.async {
      completion(.failure(DshDeviceToolError(code: DshDeviceToolErrorCode.unavailable, message: error.localizedDescription)))
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    refreshPermissionStates()
    updateAvailability()
  }

  private func updateAvailability() {
    for (module, available) in DshDeviceToolsSupport.moduleAvailability() {
      core.setAvailable(available, for: module)
    }
  }

  // MARK: - 相册选图

  private func performPhotoSelect(invocation: DshDeviceToolInvocation, completion: @escaping () -> Void) throws {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.dismissPicker()
      let picker = DshDeviceToolsSupport.pickPhoto(
        presenter: UIApplication.shared.topViewController
      ) { [weak invocation] result in
        guard let invocation = invocation, !invocation.isFinished else { return }
        switch result {
        case .success(let payload): invocation.succeed(payload)
      case .failure(let code):
        let message = code == DshDeviceToolErrorCode.cancelled ? "用户取消选图" : "选图失败"
        invocation.fail(code, message)
        }
      }
      self.photoPicker = picker
      completion()
    }
  }

  private func dismissPicker() {
    photoPicker?.dismiss()
    photoPicker = nil
  }
}

// MARK: - 工具实现辅助

private enum DshDeviceToolsJSON {
  static func parseDate(_ raw: Any?) -> Date? {
    guard let text = raw as? String, !text.isEmpty else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
  }

  static func date(_ raw: Any?, field: String) throws -> Date {
    guard let date = parseDate(raw) else {
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.badArguments, message: "\(field) 缺失或格式不对")
    }
    return date
  }

  static func requiredString(_ raw: Any?, field: String) throws -> String {
    guard let value = raw as? String, !value.isEmpty else {
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.badArguments, message: "\(field) 缺失")
    }
    return value
  }

  static func iso(_ date: Date, timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = timeZone
    return formatter.string(from: date)
  }

  static func isoFromComponents(_ components: DateComponents?, timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!) -> String? {
    guard let components = components else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    guard let date = calendar.date(from: components) else { return nil }
    return iso(date, timeZone: timeZone)
  }
}
