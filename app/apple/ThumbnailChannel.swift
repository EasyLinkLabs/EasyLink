// SPDX-License-Identifier: Apache-2.0
import AVFoundation
import Foundation
import ImageIO
#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

enum ThumbnailChannel {
  private static let worker = DispatchQueue(label: "io.easylinklabs.easylink.thumbnail", qos: .utility)
  private static let edge = 192

  static func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "io.easylinklabs.easylink/thumbnail", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, reply in
      let video = call.method == "videoFrame"
      guard video || call.method == "imageThumbnail" else { reply(FlutterMethodNotImplemented); return }
      guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
        reply(nil); return
      }
      let size = args["size"] as? Int
      worker.async {
        let bytes = autoreleasepool { thumbnail(path: path, size: size, video: video) }
        DispatchQueue.main.async { reply(bytes.map { FlutterStandardTypedData(bytes: $0) }) }
      }
    }
  }

  static func thumbnail(path: String, size: Int?, video: Bool) -> Data? {
    guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.utf8.contains(0) else { return nil }
    func read(_ url: URL) -> Data? {
      guard url.isFileURL,
            let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
            attrs.isRegularFile == true, attrs.isSymbolicLink == false,
            let length = attrs.fileSize, length > 0, size == nil || length == size else { return nil }
      let image = video ? firstFrame(url) : still(url)
      let bytes = NSMutableData()
      guard let image,
            let dest = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil)
      else { return nil }
      CGImageDestinationAddImage(dest, image, nil)
      return CGImageDestinationFinalize(dest) ? bytes as Data : nil
    }
    #if os(iOS)
    if path.hasPrefix("/.easylink-received/") {
      return try? InboxSnapshot.readReceipt(path, read)
    }
    #endif
    return read(URL(fileURLWithPath: path))
  }

  private static func still(_ url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: edge
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }

  // Keep the decode inside the coordinated read on the worker queue so an iOS
  // provider's security scope lasts through the final read of the movie.
  private static func firstFrame(_ url: URL) -> CGImage? {
    let asset = AVURLAsset(url: url, options: [
      AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
    ])
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: edge, height: edge)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    return try? generator.copyCGImage(at: .zero, actualTime: nil)
  }
}
