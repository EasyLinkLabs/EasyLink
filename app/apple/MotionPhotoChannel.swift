// SPDX-License-Identifier: Apache-2.0
import Foundation
import Photos
import PhotosUI
#if os(iOS)
import Flutter
import UIKit
#else
import AppKit
import FlutterMacOS
#endif

/// The only resources passed to Photos for import are private output files
/// from the current conversion, kept alive until performChanges completes.
enum MotionFiles {
  static func picks() throws -> URL {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("EasyLinkMotion-Picks", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let info = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard info.isDirectory == true, info.isSymbolicLink == false else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return root
  }

  static func importPair(still: String, video: String) throws -> (URL, URL) {
    var cache = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                            appropriateFor: nil, create: false)
    #if os(macOS)
    // path_provider appends the bundle ID to the macOS caches directory.
    if let bundle = Bundle.main.bundleIdentifier {
      cache = cache.appendingPathComponent(bundle, isDirectory: true)
    }
    #endif
    func file(_ path: String, extensions: [String]) throws -> URL {
      guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw CocoaError(.fileReadInvalidFileName) }
      let url = URL(fileURLWithPath: path)
      let folder = url.deletingLastPathComponent()
      guard extensions.contains(url.pathExtension.lowercased()),
            folder.lastPathComponent.hasPrefix("EasyLinkMotion-"),
            folder.deletingLastPathComponent().resolvingSymlinksInPath().path ==
              cache.resolvingSymlinksInPath().path else { throw CocoaError(.fileReadNoPermission) }
      let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      guard info.isDirectory == true, info.isSymbolicLink == false, attrs.isRegularFile == true,
            attrs.isSymbolicLink == false, (attrs.fileSize ?? 0) > 0 else {
        throw CocoaError(.fileReadCorruptFile)
      }
      return url
    }
    let photo = try file(still, extensions: ["jpg", "jpeg", "heic", "heif"])
    let clip = try file(video, extensions: ["mov"])
    guard photo.deletingPathExtension().path == clip.deletingPathExtension().path else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return (photo, clip)
  }
}

private func motionFailure(_ code: String) -> FlutterError {
  FlutterError(code: code, message: nil, details: nil)
}

final class MotionPhotoChannel: NSObject {
  private let channel: FlutterMethodChannel
  private let worker = DispatchQueue(label: "io.easylinklabs.easylink.motion")
  private var pending: FlutterResult?
  private var sheet: AnyObject?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "io.easylinklabs.easylink/motion", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, reply in
      guard let self else { reply(FlutterMethodNotImplemented); return }
      let args = call.arguments as? [String: String]
      switch call.method {
      case "pickPhotos":
        guard #available(iOS 14, macOS 13, *) else { reply(motionFailure("unavailable")); return }
        self.pick(reply)
      case "importPhotos":
        guard let still = args?["still"], let video = args?["video"] else {
          reply(motionFailure("source_invalid")); return
        }
        self.worker.async {
          do {
            let (photo, clip) = try MotionFiles.importPair(still: still, video: video)
            DispatchQueue.main.async { self.save(photo, clip, reply) }
          } catch {
            DispatchQueue.main.async { reply(motionFailure("source_invalid")) }
          }
        }
      #if os(iOS)
      case "motionSource":
        guard let path = args?["path"] else { reply(motionFailure("source_invalid")); return }
        self.worker.async {
          do {
            let file = try InboxSnapshot.motionSource(path)
            DispatchQueue.main.async { reply(file.path) }
          } catch {
            let code = ImportFailure(error) == .space ? "space" : "source_invalid"
            DispatchQueue.main.async { reply(motionFailure(code)) }
          }
        }
      #endif
      default: reply(FlutterMethodNotImplemented)
      }
    }
  }

  private func save(_ photo: URL, _ clip: URL, _ reply: @escaping FlutterResult) {
    func create() {
      PHPhotoLibrary.shared().performChanges({
        let asset = PHAssetCreationRequest.forAsset()
        asset.addResource(with: .photo, fileURL: photo, options: nil)
        asset.addResource(with: .pairedVideo, fileURL: clip, options: nil)
      }, completionHandler: { ok, _ in
        DispatchQueue.main.async { reply(ok ? nil : motionFailure("unsupported")) }
      })
    }
    if #available(iOS 14, macOS 11, *) {
      PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
        DispatchQueue.main.async {
          guard status == .authorized || status == .limited else {
            reply(motionFailure("permission")); return
          }
          create()
        }
      }
    } else {
      // On iOS 13 Photos presents its own add-only prompt on the first write.
      create()
    }
  }

  @available(iOS 14, macOS 13, *)
  private func pick(_ reply: @escaping FlutterResult) {
    guard pending == nil else { reply(motionFailure("busy")); return }
    #if os(iOS)
    let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
    guard let root = window?.rootViewController, root.presentedViewController == nil,
          root.viewIfLoaded?.window != nil else { reply(motionFailure("busy")); return }
    #else
    guard let window = NSApp.keyWindow, window.attachedSheet == nil,
          let root = window.contentViewController else { reply(motionFailure("busy")); return }
    #endif
    // The system picker grants access to the selected resources. Never ask
    // for a read grant to the whole library to export a single Live Photo.
    let mayFetch = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
    var config = mayFetch ? PHPickerConfiguration(photoLibrary: .shared()) : PHPickerConfiguration()
    config.filter = .livePhotos
    config.selectionLimit = 50
    config.preferredAssetRepresentationMode = .current
    let picker = PHPickerViewController(configuration: config)
    pending = reply
    sheet = picker
    picker.delegate = self
    #if os(iOS)
    root.present(picker, animated: true)
    picker.presentationController?.delegate = self
    #else
    root.presentAsSheet(picker)
    #endif
  }

  private func finish(_ result: Any?) {
    let reply = pending
    pending = nil
    sheet = nil
    reply?(result)
  }
}

#if os(iOS)
extension MotionPhotoChannel: UIAdaptivePresentationControllerDelegate {
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if sheet === presentationController.presentedViewController { finish([String]()) }
  }
}
#endif

@available(iOS 14, macOS 13, *)
extension MotionPhotoChannel: PHPickerViewControllerDelegate {
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    guard sheet === picker else { return }
    sheet = nil
    #if os(iOS)
    picker.dismiss(animated: true)
    #else
    picker.presentingViewController?.dismiss(picker)
    #endif
    guard !results.isEmpty else { finish([String]()); return }
    let batch = MotionSelections(results) { [weak self] result in
      DispatchQueue.main.async { self?.finish(result) }
    }
    worker.async { batch.next() }
  }
}

/// One result at a time. Keep each still and movie in its own directory
/// even when several captures have the same original file name.
@available(iOS 14, macOS 13, *)
private final class MotionSelections {
  private let results: [PHPickerResult]
  private let complete: (Any) -> Void
  private var directories = [URL]()
  private var paths = [String]()

  init(_ results: [PHPickerResult], complete: @escaping (Any) -> Void) {
    self.results = results
    self.complete = complete
  }

  func next() {
    let index = paths.count / 2
    guard index < results.count else { complete(paths); return }
    let result = results[index]
    if let id = result.assetIdentifier,
       PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
       let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject {
      write(PHAssetResource.assetResources(for: asset), keeping: asset)
      return
    }
    result.itemProvider.loadObject(ofClass: PHLivePhoto.self) { object, error in
      guard let live = object as? PHLivePhoto, error == nil else { self.fail(error); return }
      self.write(PHAssetResource.assetResources(for: live), keeping: live)
    }
  }

  private func write(_ resources: [PHAssetResource], keeping source: AnyObject) {
    guard let photo = resources.first(where: { $0.type == .photo }),
          let movie = resources.first(where: { $0.type == .pairedVideo }) else {
      fail(nil); return
    }
    do {
      let folder = try MotionFiles.picks().appendingPathComponent(UUID().uuidString, isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
      directories.append(folder)
      let still = try destination(photo, in: folder, extensions: ["jpg", "jpeg", "heic", "heif"])
      let clip = try destination(movie, in: folder, extensions: ["mov", "mp4"])
      let manager = PHAssetResourceManager.default()
      let options = PHAssetResourceRequestOptions()
      options.isNetworkAccessAllowed = true
      manager.writeData(for: photo, toFile: still, options: options) { error in
        if let error { self.fail(error); return }
        manager.writeData(for: movie, toFile: clip, options: options) { error in
          // A picker-backed PHLivePhoto owns the temporary source resources.
          withExtendedLifetime(source) {}
          if let error { self.fail(error); return }
          self.paths.append(contentsOf: [still.path, clip.path])
          self.next()
        }
      }
    } catch { fail(error) }
  }

  private func destination(_ resource: PHAssetResource, in folder: URL, extensions: [String]) throws -> URL {
    let name = resource.originalFilename
    guard !name.contains("/"), !name.contains("\\"), !name.hasPrefix("."),
          !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
          extensions.contains((name as NSString).pathExtension.lowercased()) else {
      throw CocoaError(.fileReadInvalidFileName)
    }
    return folder.appendingPathComponent(name)
  }

  private func fail(_ error: Error?) {
    for folder in directories { try? FileManager.default.removeItem(at: folder) }
    let code = (error as? CocoaError)?.code == .fileWriteOutOfSpace ? "space" : "unsupported"
    complete(motionFailure(code))
  }
}
