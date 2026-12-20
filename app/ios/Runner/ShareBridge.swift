import Flutter
import UIKit

final class ShareBridge: NSObject {
  private let channel: FlutterMethodChannel
  private let worker = DispatchQueue(label: "io.easylinklabs.easylink.share.read")
  private var leased = Set<String>() // worker only

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "io.easylinklabs.easylink/share", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, reply in
      guard let self = self else { reply(nil); return }
      self.worker.async {
        do {
          let value: Any?
          switch call.method {
          case "take": value = try self.take()
          case "release":
            self.release(call.arguments as? [String] ?? [])
            value = nil
          default: value = FlutterMethodNotImplemented
          }
          DispatchQueue.main.async { reply(value) }
        } catch {
          DispatchQueue.main.async {
            reply(FlutterError(code: "share_storage", message: nil, details: nil))
          }
        }
      }
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(notify(_:)), name: UIScene.didActivateNotification, object: nil
    )
  }

  @objc private func notify(_ event: Notification) {
    channel.invokeMethod("available", arguments: nil)
  }

  private func take() throws -> [String]? {
    guard let root = try? ShareCache.folder(),
          let batch = try ShareCache.batches(in: root).first else { return nil }
    let fm = FileManager.default
    let lease = root.appendingPathComponent("leased-" + UUID().uuidString)
    try fm.moveItem(at: batch, to: lease)
    do {
      let files = try fm.contentsOfDirectory(at: lease, includingPropertiesForKeys: nil)
      guard !files.isEmpty, files.count <= ShareCache.maximumFiles else {
        throw CocoaError(.fileReadCorruptFile)
      }
      for file in files {
        let v = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard v.isRegularFile == true, v.isSymbolicLink != true else {
          throw CocoaError(.fileReadCorruptFile)
        }
      }
      let paths = files.map { $0.path }.sorted()
      leased.formUnion(paths)
      return paths
    } catch {
      try? fm.removeItem(at: lease)
      throw error
    }
  }

  private func release(_ paths: [String]) {
    let fm = FileManager.default
    for path in paths where leased.remove(path) != nil {
      let file = URL(fileURLWithPath: path)
      try? fm.removeItem(at: file)
      let folder = file.deletingLastPathComponent()
      if (try? fm.contentsOfDirectory(atPath: folder.path).isEmpty) == true {
        try? fm.removeItem(at: folder)
      }
    }
  }
}
