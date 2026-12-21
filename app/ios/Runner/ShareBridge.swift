import Flutter
import PhotosUI
import QuickLook
import UIKit

final class ShareBridge: NSObject {
  private let channel: FlutterMethodChannel
  private let files: FlutterMethodChannel
  private let worker = DispatchQueue(label: "io.easylinklabs.easylink.share.read")
  private var leased = Set<String>() // worker only

  // Only one presented system sheet at a time. Its callback and (if needed)
  // read-only snapshot live until it finishes, including interactive dismissal.
  private var pending: FlutterResult?
  private var sheet: UIViewController?
  private var snapshot: URL?
  private var batch: ShareBatch?

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "io.easylinklabs.easylink/share", binaryMessenger: messenger)
    files = FlutterMethodChannel(name: "io.easylinklabs.easylink/files", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, reply in
      guard let self = self else { reply(nil); return }
      if call.method == "pickPhotos" {
        self.pickPhotos(reply)
        return
      }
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
          let code = (error as? ImportFailure)?.rawValue ?? "share_storage"
          DispatchQueue.main.async { reply(Self.error(code)) }
        }
      }
    }
    files.setMethodCallHandler { [weak self] call, reply in
      guard let self = self else { reply(nil); return }
      guard ["preview", "share", "export"].contains(call.method) else {
        reply(FlutterMethodNotImplemented)
        return
      }
      guard let name = call.arguments as? String, ShareCache.safeName(name) else {
        reply(Self.error("source_invalid"))
        return
      }
      self.open(name: name, action: call.method, reply: reply)
    }
    worker.async {
      if let root = try? ShareCache.folder(shared: false) {
        _ = try? ShareCache.batches(in: root, protecting: [])
      }
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(notify(_:)), name: UIScene.didActivateNotification, object: nil
    )
  }

  private static func error(_ code: String) -> FlutterError {
    FlutterError(code: code, message: nil, details: nil)
  }

  @objc private func notify(_ event: Notification) {
    channel.invokeMethod("available", arguments: nil)
  }

  private func take() throws -> [String]? {
    // Installing a signed App Group is optional for in-app selections.
    guard let root = try? ShareCache.folder(shared: true),
          let batch = try ShareCache.batches(in: root, protecting: leased).first else { return nil }
    return try lease(batch, limit: ShareCache.extensionLimit)
  }

  private func lease(_ batch: URL, limit: Int) throws -> [String] {
    let fm = FileManager.default
    let lease = batch.deletingLastPathComponent().appendingPathComponent("leased-" + UUID().uuidString)
    try fm.moveItem(at: batch, to: lease)
    do {
      try ShareCache.checkDirectory(lease)
      let files = try fm.contentsOfDirectory(at: lease, includingPropertiesForKeys: nil)
      guard (1...ShareCache.maximumFiles).contains(files.count) else {
        throw ImportFailure.unreadable
      }
      var remaining = limit
      for file in files {
        guard ShareCache.safeName(file.lastPathComponent) else { throw ImportFailure.unreadable }
        let length = try ShareCache.size(file)
        guard length <= remaining else { throw ImportFailure.tooLarge }
        remaining -= length
      }
      let paths = files.map { $0.path }.sorted()
      leased.formUnion(paths)
      return paths
    } catch {
      try? fm.removeItem(at: lease)
      throw ImportFailure(error)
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

  // MARK: System sheets (main thread)

  private var presenter: UIViewController? {
    let root = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
      .flatMap { $0.windows }
      .first(where: { $0.isKeyWindow })?.rootViewController
    guard root?.presentedViewController == nil, root?.viewIfLoaded?.window != nil else { return nil }
    return root
  }

  private func show(_ controller: UIViewController, from root: UIViewController) {
    sheet = controller
    root.present(controller, animated: true)
    controller.presentationController?.delegate = self
  }

  private func finish(_ result: Any?) {
    let reply = pending
    pending = nil
    sheet = nil
    batch = nil
    if let file = snapshot {
      snapshot = nil
      worker.async { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    }
    reply?(result)
  }

  private func pickPhotos(_ reply: @escaping FlutterResult) {
    guard #available(iOS 14, *) else { reply(Self.error("unsupported")); return }
    guard pending == nil, let root = presenter else { reply(Self.error("busy")); return }
    var config = PHPickerConfiguration()
    config.filter = .any(of: [.images, .videos])
    config.selectionLimit = ShareCache.maximumFiles
    config.preferredAssetRepresentationMode = .current
    let picker = PHPickerViewController(configuration: config)
    picker.delegate = self
    pending = reply
    show(picker, from: root)
  }

  private func importPhotos(_ providers: [NSItemProvider]) {
    guard !providers.isEmpty else { finish(nil); return }
    let alert = UIAlertController(title: "正在准备照片或视频", message: "请稍候…", preferredStyle: .alert)
    let batch = ShareBatch(shared: false, update: { [weak alert] index, count in
      DispatchQueue.main.async { alert?.message = "正在准备第 \(index) 个文件，共 \(count) 个" }
    }) { [weak self, weak alert] result in
      guard let self = self else { return }
      self.worker.async {
        let response: Any?
        do {
          response = try self.lease(result.get(), limit: Int.max)
        } catch {
          let failure = ImportFailure(error)
          response = failure == .cancelled ? nil : Self.error(failure.rawValue)
        }
        DispatchQueue.main.async {
          guard let alert = alert, self.sheet === alert else {
            if let paths = response as? [String] { self.worker.async { self.release(paths) } }
            return
          }
          if let sheet = self.sheet, sheet.presentingViewController != nil, !sheet.isBeingDismissed {
            sheet.dismiss(animated: true) { self.finish(response) }
          } else {
            self.finish(response)
          }
        }
      }
    }
    self.batch = batch
    alert.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self, weak alert] _ in
      guard let self = self, let alert = alert, self.sheet === alert else { return }
      self.batch?.cancel()
      self.finish(nil)
    })
    sheet = alert
    if let root = presenter {
      root.present(alert, animated: true)
    }
    batch.start(providers)
  }

  private func open(name: String, action: String, reply: @escaping FlutterResult) {
    guard pending == nil, presenter != nil else { reply(Self.error("busy")); return }
    pending = reply
    worker.async {
      do {
        let fm = FileManager.default
        let documents = try fm.url(for: .documentDirectory, in: .userDomainMask,
                                   appropriateFor: nil, create: false)
        let file = try InboxSnapshot.create(name: name,
          inbox: documents.appendingPathComponent("EasyLink", isDirectory: true),
          cache: ShareCache.folder(shared: false))
        DispatchQueue.main.async {
          self.snapshot = file
          self.presentFile(file, action: action)
        }
      } catch {
        let code = ImportFailure(error) == .space ? "space" : "source_invalid"
        DispatchQueue.main.async { self.finish(Self.error(code)) }
      }
    }
  }

  private func presentFile(_ url: URL, action: String) {
    guard let root = presenter else { finish(Self.error("busy")); return }
    switch action {
    case "preview":
      guard QLPreviewController.canPreview(url as NSURL) else { finish(Self.error("preview")); return }
      let preview = QLPreviewController()
      preview.dataSource = self
      preview.delegate = self
      show(preview, from: root)
    case "export":
      let picker: UIDocumentPickerViewController
      if #available(iOS 14, *) {
        picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
      } else {
        picker = UIDocumentPickerViewController(url: url, in: .exportToService)
      }
      picker.delegate = self
      show(picker, from: root)
    case "share":
      let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
      if let anchor = activity.popoverPresentationController {
        anchor.sourceView = root.view
        anchor.sourceRect = CGRect(x: root.view.bounds.midX, y: root.view.bounds.midY, width: 1, height: 1)
        anchor.permittedArrowDirections = []
      }
      activity.completionWithItemsHandler = { [weak self, weak activity] _, completed, _, error in
        guard let self = self, let activity = activity, self.sheet === activity else { return }
        if error != nil { self.finish(Self.error("share")) } else { self.finish(completed) }
      }
      show(activity, from: root)
    default: finish(FlutterMethodNotImplemented)
    }
  }
}

@available(iOS 14, *)
extension ShareBridge: PHPickerViewControllerDelegate {
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    guard sheet === picker else { return }
    sheet = nil
    picker.dismiss(animated: true) { self.importPhotos(results.map { $0.itemProvider }) }
  }
}

extension ShareBridge: UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    if sheet === controller { finish(!urls.isEmpty) }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    if sheet === controller { finish(false) }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if sheet === presentationController.presentedViewController { finish(nil) }
  }
}

private final class PreviewItem: NSObject, QLPreviewItem {
  let previewItemURL: URL?

  init(_ url: URL?) {
    previewItemURL = url
  }
}

extension ShareBridge: QLPreviewControllerDataSource, QLPreviewControllerDelegate {
  func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
    snapshot == nil ? 0 : 1
  }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
    PreviewItem(snapshot)
  }

  func previewControllerDidDismiss(_ controller: QLPreviewController) {
    if sheet === controller { finish(true) }
  }
}

// Files can rename or replace a document while a picker is open. Coordinate
// a private snapshot so system sheets never receive a mutable journal path.
enum InboxSnapshot {
  static func create(name: String, inbox: URL, cache: URL) throws -> URL {
    guard ShareCache.safeName(name) else { throw ImportFailure.unreadable }
    try ShareCache.checkDirectory(inbox)
    let source = inbox.appendingPathComponent(name)
    let folder = cache.appendingPathComponent("leased-" + UUID().uuidString, isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    do {
      var readError: NSError?
      var result: Result<URL, Error>?
      NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &readError) {
        file in
        result = Result {
          try ShareCache.checkDirectory(inbox)
          guard file.lastPathComponent == name,
                file.deletingLastPathComponent().resolvingSymlinksInPath().path ==
                  inbox.resolvingSymlinksInPath().path else { throw ImportFailure.unreadable }
          _ = try ShareCache.copy(file, suggested: nil, into: folder, remaining: Int.max)
          return folder.appendingPathComponent(name)
        }
      }
      if let error = readError { throw error }
      guard let result = result else { throw ImportFailure.unreadable }
      return try result.get()
    } catch {
      try? fm.removeItem(at: folder)
      throw error
    }
  }
}
