#if canImport(Testing)
import Foundation
import Testing

/// `dshchat/device_tools` 核心状态机的可执行契约测试（Linux / macOS 均可跑）。
@Suite("DshDeviceToolsCore 通道契约")
struct DshDeviceToolsCoreTests {
  private func makeCore() -> DshDeviceToolsCore {
    DshDeviceToolsCore(
      moduleAvailability: ["calendar": true, "location": true, "photos": false],
      permissionStates: ["calendar": "not_determined", "location": "granted"]
    )
  }

  @Test("describe 返回 ios 平台与 7 个模块")
  func describeShape() {
    let d = makeCore().describe()
    #expect(d["platform"] as? String == "ios")
    let modules = d["modules"] as? [String: Any]
    #expect(modules?.count == 7)
    let calendar = modules?["calendar"] as? [String: Any]
    #expect(calendar?["available"] as? Bool == true)
    #expect((calendar?["tools"] as? [String])?.contains("calendar.create") == true)
    #expect(calendar?["permission"] as? String == "not_determined")
    let photos = modules?["photos"] as? [String: Any]
    #expect(photos?["available"] as? Bool == false)
    #expect((photos?["tools"] as? [String])?.isEmpty == true)
  }

  @Test("invoke 校验 invocationId/tool/冲突/超时范围")
  func acceptValidation() {
    let core = makeCore()
    #expect(core.accept(arguments: nil, scheduleTimeout: { _, _ in }) == DshDeviceToolErrorCode.badArguments)
    #expect(core.accept(arguments: ["invocationId": "a", "tool": "calendar.create"], scheduleTimeout: { _, _ in }) == nil)
    #expect(core.accept(arguments: ["invocationId": "a", "tool": "calendar.busy"], scheduleTimeout: { _, _ in }) == DshDeviceToolErrorCode.conflict)
    #expect(core.accept(arguments: ["invocationId": "b", "tool": "unknown.tool"], scheduleTimeout: { _, _ in }) == nil)
    let unknown = core.invocation(for: "b")
    #expect(unknown?.module == nil)
    #expect(unknown?.timeoutMs == 120000)
    #expect(core.accept(arguments: ["invocationId": "c", "tool": "t", "timeoutMs": 50], scheduleTimeout: { _, _ in }) == nil)
    #expect(core.invocation(for: "c")?.timeoutMs == 1000)
  }

  @Test("事件缓冲与权限/可用性更新")
  func eventBufferAndPermission() {
    let core = makeCore()
    core.setPermission("granted", for: "calendar")
    core.setAvailable(true, for: "photos")
    let photos = (core.describe()["modules"] as? [String: Any])?["photos"] as? [String: Any]
    #expect(photos?["available"] as? Bool == true)
    var events: [[String: Any]] = []
    core.setSink { events.append($0) }
    #expect(events.count == 1)
    #expect(events[0]["type"] as? String == "permission")
    #expect(events[0]["permission"] as? String == "granted")
    core.setSink(nil)
  }

  @Test("cancel 只结算一次，取消后不再投递结果")
  func cancelOnce() {
    let core = makeCore()
    var events: [[String: Any]] = []
    core.setSink { events.append($0) }
    var scheduled: (() -> Void)?
    _ = core.accept(
      arguments: ["invocationId": "inv-1", "tool": "calendar.busy"],
      scheduleTimeout: { timer, _ in scheduled = timer }
    )
    guard let invocation = core.invocation(for: "inv-1") else {
      Issue.record("invocation 未创建")
      return
    }
    #expect(core.cancel(invocationId: "inv-1") == true)
    #expect(core.cancel(invocationId: "inv-1") == false)
    scheduled?()
    invocation.succeed(["ok": true])
    #expect(events.isEmpty)
    #expect(core.invocation(for: "inv-1") == nil)
  }

  @Test("超时只投递一次 failure 事件")
  func timeoutOnce() {
    let core = makeCore()
    var events: [[String: Any]] = []
    core.setSink { events.append($0) }
    var scheduled: (() -> Void)?
    _ = core.accept(
      arguments: ["invocationId": "inv-2", "tool": "calendar.busy", "timeoutMs": 5000],
      scheduleTimeout: { timer, ms in
        #expect(ms == 5000)
        scheduled = timer
      }
    )
    scheduled?()
    scheduled?()
    #expect(events.count == 1)
    #expect(events[0]["status"] as? String == "failure")
    #expect(events[0]["errorCode"] as? String == DshDeviceToolErrorCode.timeout)
    #expect(core.invocation(for: "inv-2") == nil)
  }
}
#endif
