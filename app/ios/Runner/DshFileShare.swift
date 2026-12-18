import Flutter
import UIKit
import UniformTypeIdentifiers

/// 文件字节分享：写入 caches 后交给 UIActivityViewController。
///
/// 与 DshPlatformChannels.swift 的 openFile 分开存放（宪法 §7 单文件
/// 500 行上限）；通道名、参数与 Android `shareFile` 一致。
extension DshPlatformChannels {
  static func shareFile(arguments: Any?, result: @escaping FlutterResult) {
    guard let args = arguments as? [String: Any],
          let name = args["name"] as? String,
          !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let typed = args["bytes"] as? FlutterStandardTypedData,
          !typed.data.isEmpty else {
      result(false)
      return
    }
    guard let caches = FileManager.default.urls(
      for: .cachesDirectory,
      in: .userDomainMask
    ).first,
      let host = topViewController() else {
      result(false)
      return
    }
    let shareDir = caches.appendingPathComponent("share", isDirectory: true)
    do {
      try FileManager.default.createDirectory(
        at: shareDir,
        withIntermediateDirectories: true
      )
    } catch {
      result(false)
      return
    }
    let safeName = name.split(separator: "/").last.map(String.init) ?? "file"
    let fileURL = shareDir.appendingPathComponent("\(UUID().uuidString)-\(safeName)")
    do {
      try typed.data.write(to: fileURL, options: .atomic)
    } catch {
      result(false)
      return
    }
    let controller = UIActivityViewController(
      activityItems: [fileURL],
      applicationActivities: nil
    )
    if let popover = controller.popoverPresentationController {
      popover.sourceView = host.view
      popover.sourceRect = CGRect(
        x: host.view.bounds.midX,
        y: host.view.bounds.midY,
        width: 1,
        height: 1
      )
      popover.permittedArrowDirections = []
    }
    host.present(controller, animated: true) {
      result(true)
    }
  }

  /// 「保存到本机」：字节 → 临时文件 → 系统「文件」导出面板。
  static func saveFile(arguments: Any?, result: @escaping FlutterResult) {
    guard let args = arguments as? [String: Any],
          let name = args["name"] as? String,
          let typed = args["bytes"] as? FlutterStandardTypedData,
          !typed.data.isEmpty else {
      result(false)
      return
    }
    let fileURL = FileManager.default.temporaryDirectory
      .appendingPathComponent(safeNameOf(name))
    do {
      try typed.data.write(to: fileURL, options: .atomic)
    } catch {
      result(false)
      return
    }
    export(fileURL: fileURL, result: result)
  }

  /// 「保存到本机」（视频/音频）：URLSession 流式下载到临时目录后导出。
  static func saveUrl(arguments: Any?, result: @escaping FlutterResult) {
    download(arguments: arguments) { fileURL in
      guard let fileURL else {
        result(false)
        return
      }
      export(fileURL: fileURL, result: result)
    }
  }

  /// 「分享」（视频/音频）：URLSession 流式下载到临时目录后拉起分享面板。
  static func shareUrl(arguments: Any?, result: @escaping FlutterResult) {
    download(arguments: arguments) { fileURL in
      guard let fileURL else {
        result(false)
        return
      }
      DispatchQueue.main.async {
        guard let host = topViewController() else {
          result(false)
          return
        }
        let controller = UIActivityViewController(
          activityItems: [fileURL],
          applicationActivities: nil
        )
        if let popover = controller.popoverPresentationController {
          popover.sourceView = host.view
          popover.sourceRect = CGRect(
            x: host.view.bounds.midX,
            y: host.view.bounds.midY,
            width: 1,
            height: 1
          )
          popover.permittedArrowDirections = []
        }
        host.present(controller, animated: true) {
          result(true)
        }
      }
    }
  }

  /// 带鉴权头的流式下载（大文件不占内存）；完成回调在后台线程。
  private static func download(
    arguments: Any?,
    completion: @escaping (URL?) -> Void
  ) {
    guard let args = arguments as? [String: Any],
          let name = args["name"] as? String,
          let urlString = args["url"] as? String,
          let url = URL(string: urlString) else {
      completion(nil)
      return
    }
    var request = URLRequest(url: url)
    if let headers = args["headers"] as? [String: String] {
      for (key, value) in headers {
        request.setValue(value, forHTTPHeaderField: key)
      }
    }
    URLSession.shared.downloadTask(with: request) { tempURL, _, _ in
      guard let tempURL else {
        completion(nil)
        return
      }
      let dest = FileManager.default.temporaryDirectory
        .appendingPathComponent(safeNameOf(name))
      try? FileManager.default.removeItem(at: dest)
      do {
        try FileManager.default.moveItem(at: tempURL, to: dest)
        completion(dest)
      } catch {
        completion(nil)
      }
    }.resume()
  }

  /// 系统「文件」导出面板（保存到「我的 iPhone / iCloud 云盘」）。
  private static func export(fileURL: URL, result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      guard let host = topViewController() else {
        result(false)
        return
      }
      let picker = UIDocumentPickerViewController(forExporting: [fileURL])
      host.present(picker, animated: true) {
        result(true)
      }
    }
  }

  private static func safeNameOf(_ name: String) -> String {
    let base = name.split(separator: "/").last.map(String.init) ?? "file"
    return base.isEmpty ? "file" : base
  }
}

/// 系统文件选择器（契约 A：手机本地文件发送）。
///
/// 与选图分开：UIDocumentPickerViewController(forOpeningContentTypes: [.data])
/// 覆盖所有文档类型；选中的 URL 先启动安全作用域，复制字节进 caches/picked
/// 后停止访问，回调 {path,name,size}（size 为十进制字节字符串）；取消回 nil。
final class DshDocumentPicker: NSObject, UIDocumentPickerDelegate {
  private var result: FlutterResult?
  private var onDone: (() -> Void)?

  func present(
    from host: UIViewController,
    result: @escaping FlutterResult,
    onDone: @escaping () -> Void
  ) {
    self.result = result
    self.onDone = onDone
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: false)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    host.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(nil)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    guard let url = urls.first else {
      finish(nil)
      return
    }
    let granted = url.startAccessingSecurityScopedResource()
    defer {
      if granted {
        url.stopAccessingSecurityScopedResource()
      }
    }
    finish(cache(url: url))
  }

  private func cache(url: URL) -> [String: String] {
    guard let caches = FileManager.default.urls(
      for: .cachesDirectory,
      in: .userDomainMask
    ).first else {
      return ["error": "无法访问应用缓存目录"]
    }
    let dir = caches.appendingPathComponent("picked", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let data = try Data(contentsOf: url)
      let rawName = url.lastPathComponent
      let name = rawName.isEmpty ? "file" : rawName
      let dest = dir.appendingPathComponent(
        "pick-\(Int(Date().timeIntervalSince1970 * 1000))-\(sanitize(name))"
      )
      try data.write(to: dest, options: .atomic)
      return [
        "path": dest.path,
        "name": name,
        "size": String(data.count),
      ]
    } catch {
      return ["error": "文件读取或缓存失败"]
    }
  }

  private func sanitize(_ raw: String) -> String {
    let allowed = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_. "
    )
    let cleaned = raw.unicodeScalars.map { scalar in
      allowed.contains(scalar) ? String(scalar) : "_"
    }.joined()
    let compact = cleaned.replacingOccurrences(of: " ", with: "_")
    let trimmed = compact.trimmingCharacters(in: CharacterSet(charactersIn: "._-"))
    let base = trimmed.isEmpty ? "file" : trimmed
    return String(base.prefix(120))
  }

  private func finish(_ value: Any?) {
    let callback = result
    let done = onDone
    result = nil
    onDone = nil
    DispatchQueue.main.async {
      callback?(value)
      done?()
    }
  }
}
