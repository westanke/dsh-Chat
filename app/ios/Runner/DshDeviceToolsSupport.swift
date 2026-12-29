import Foundation
import UIKit
import MediaPlayer
import EventKit
import CoreLocation
import Photos

/// 设备工具的一组 UIKit 实现：相册选图、音乐播放与地图跳转。
/// 拆成独立文件，保持每个 Swift 文件 ≤ 500 行（工程 §7 纪律）。
enum DshDeviceToolsSupport {
  static let photoMaxSide: CGFloat = 768
  static let photoMaxBytes = 65536

  /// 按桥 `device-tool-validation.ts` 的契约压缩成单张 JPEG 结果。
  static func pickPhoto(
    presenter: UIViewController?,
    completion: @escaping (Result<[String: Any], DshDeviceToolError>) -> Void
  ) -> PhotoPicker {
    let picker = PhotoPicker(presenter: presenter, completion: completion)
    picker.start()
    return picker
  }

  static func compressImage(_ image: UIImage) -> Result<[String: Any], DshDeviceToolError> {
    var bitmap = image
    let longest = max(image.size.width, image.size.height)
    if longest > photoMaxSide {
      let scale = photoMaxSide / longest
      let size = CGSize(width: floor(image.size.width * scale), height: floor(image.size.height * scale))
      bitmap = UIGraphicsImageRenderer(size: size).image { _ in
        image.draw(in: CGRect(origin: .zero, size: size))
      }
    }
    var quality: CGFloat = 0.75
    var data = bitmap.jpegData(compressionQuality: quality) ?? Data()
    while data.count > photoMaxBytes && quality > 0.15 {
      quality -= 0.12
      data = bitmap.jpegData(compressionQuality: quality) ?? Data()
    }
    guard data.count <= photoMaxBytes else {
      return .failure(DshDeviceToolError(code: DshDeviceToolErrorCode.unsupported, message: "图片压缩后仍超过 64KB"))
    }
    return .success([
      "images": [[
        "mediaType": "image/jpeg",
        "width": Int(bitmap.size.width),
        "height": Int(bitmap.size.height),
        "data": data.base64EncodedString(),
      ]],
    ])
  }

  static func musicState() -> [String: Any] {
    let player = MPMusicPlayerController.systemMusicPlayer
    let item = player.nowPlayingItem
    return [
      "playing": player.playbackState == .playing,
      "itemId": item?.playbackStoreID ?? "",
    ]
  }

  static func openMaps(latitude: Double, longitude: Double, name: String?, mode: String?) throws {
    let query = name?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
    let modePart = mode == "directions" ? "?saddr=&daddr=\(latitude),\(longitude)&directions_mode=d" : ""
    let urlString = modePart.isEmpty
      ? "https://maps.apple.com/?ll=\(latitude),\(longitude)&q=\(query)"
      : "https://maps.apple.com/\(modePart)"
    guard let url = URL(string: urlString) else {
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.badArguments, message: "地图参数非法")
    }
    guard UIApplication.shared.canOpenURL(url) else {
      throw DshDeviceToolError(code: DshDeviceToolErrorCode.unavailable, message: "无法打开地图")
    }
    UIApplication.shared.open(url, options: [:], completionHandler: nil)
  }

  /// 动态生成模块可用性：与 Android `describe()` 同口径，由宿主权限决定。
  static func moduleAvailability() -> [String: Bool] {
    let calendar = EKEventStore.authorizationStatus(for: .event) == .authorized
    let reminders = EKEventStore.authorizationStatus(for: .reminder) == .authorized
    let location: Bool
    switch CLLocationManager.authorizationStatus() {
    case .authorizedAlways, .authorizedWhenInUse: location = true
    default: location = false
    }
    let photos: Bool
    switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
    case .authorized, .limited: photos = true
    default: photos = false
    }
    let music: Bool
    if #available(iOS 17.0, *) {
      music = MPMediaLibrary.authorizationStatus() == .authorized
    } else {
      music = MPMediaLibrary.authorizationStatus() == .authorized
    }
    return [
      "calendar": calendar,
      "reminders": reminders,
      "location": location,
      "photos": photos,
      "music": music,
      "health": false,
      "alarms": false,
    ]
  }
}

final class PhotoPicker: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
  private let presenter: UIViewController?
  private let completion: (Result<[String: Any], DshDeviceToolError>) -> Void
  private var controller: UIImagePickerController?

  init(presenter: UIViewController?, completion: @escaping (Result<[String: Any], DshDeviceToolError>) -> Void) {
    self.presenter = presenter
    self.completion = completion
  }

  func start() {
    guard UIImagePickerController.isSourceTypeAvailable(.photoLibrary) else {
      completion(.failure(DshDeviceToolError(code: DshDeviceToolErrorCode.unavailable, message: "相册不可用")))
      return
    }
    let picker = UIImagePickerController()
    picker.sourceType = .photoLibrary
    picker.delegate = self
    controller = picker
    presenter?.present(picker, animated: true)
  }

  func dismiss() {
    controller?.dismiss(animated: false)
    controller = nil
  }

  func imagePickerController(
    _ picker: UIImagePickerController,
    didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
  ) {
    dismiss()
    guard let image = info[.originalImage] as? UIImage else {
      completion(.failure(DshDeviceToolError(code: DshDeviceToolErrorCode.unsupported, message: "无法读取所选图片")))
      return
    }
    completion(DshDeviceToolsSupport.compressImage(image))
  }

  func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
    dismiss()
    completion(.failure(DshDeviceToolError(code: DshDeviceToolErrorCode.cancelled, message: "用户取消选图")))
  }
}

extension UIApplication {
  var topViewController: UIViewController? {
    connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }?
      .rootViewController
  }
}
