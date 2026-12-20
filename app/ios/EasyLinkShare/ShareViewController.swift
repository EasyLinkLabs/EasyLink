import UIKit
import MobileCoreServices

// Stage files only. The user chooses a device and confirms in the main app.
final class ShareViewController: UIViewController {
  private let message = UILabel()
  private let done = UIButton(type: .system)

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    message.numberOfLines = 0
    message.textAlignment = .center
    message.font = .preferredFont(forTextStyle: .headline)
    message.text = "正在准备文件…"
    done.setTitle("完成", for: .normal)
    done.isHidden = true
    done.addTarget(self, action: #selector(close), for: .touchUpInside)
    let stack = UIStackView(arrangedSubviews: [message, done])
    stack.axis = .vertical
    stack.spacing = 16
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
      stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor)
    ])
    let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    let providers = items.flatMap { $0.attachments ?? [] }
    guard !providers.isEmpty, providers.count <= ShareCache.maximumFiles else {
      finish("每次请选择 1 至 100 个文件。")
      return
    }
    ShareBatch { [weak self] text in
      DispatchQueue.main.async { self?.finish(text) }
    }.start(providers)
  }

  private func finish(_ text: String) {
    message.text = text
    done.isHidden = false
  }

  @objc private func close() {
    extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
  }
}

private final class ShareBatch {
  private let worker = DispatchQueue(label: "io.easylinklabs.easylink.share.copy")
  private let batch = UUID().uuidString
  private var remaining = ShareCache.maximumBytes

  private let finish: (String) -> Void

  init(finish: @escaping (String) -> Void) {
    self.finish = finish
  }

  func start(_ providers: [NSItemProvider]) {
    worker.async {
      do {
        let root = try ShareCache.folder()
        _ = try ShareCache.batches(in: root)
        let draft = root.appendingPathComponent("draft-" + self.batch)
        try FileManager.default.createDirectory(at: draft, withIntermediateDirectories: false)
        self.stage(providers[...], into: draft)
      } catch {
        self.finish("无法准备文件，请检查存储空间和共享权限。")
      }
    }
  }

  // Each provider owns its temporary URL until the completion block returns.
  // Copy before returning, then begin the next item to bound memory usage.
  private func stage(_ providers: ArraySlice<NSItemProvider>, into draft: URL) {
    guard let provider = providers.first else {
      do {
        let published = draft.deletingLastPathComponent().appendingPathComponent("ready-" + batch)
        try FileManager.default.moveItem(at: draft, to: published)
        finish("文件已准备好。请打开 EasyLink，选择接收设备。")
      } catch { fail(draft) }
      return
    }
    let receive: (URL?, Bool) -> Void = { url, needsScope in
      guard let url = url, url.isFileURL else { self.fail(draft); return }
      let scoped = url.startAccessingSecurityScopedResource()
      guard !needsScope || scoped else { self.fail(draft); return }
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      do {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size >= 0, size <= self.remaining else {
          self.fail(draft)
          return
        }
        let name = url.lastPathComponent
        var dest = draft.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: dest.path) {
          dest = draft.appendingPathComponent(UUID().uuidString + "-" + name)
        }
        try FileManager.default.copyItem(at: url, to: dest)
        self.remaining -= size
        self.worker.async { self.stage(providers.dropFirst(), into: draft) }
      } catch { self.fail(draft) }
    }
    if let type = provider.registeredTypeIdentifiers.first(where: {
      UTTypeConformsTo($0 as CFString, kUTTypeData) && !UTTypeConformsTo($0 as CFString, kUTTypeURL)
    }) {
      provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in receive(url, false) }
    } else if provider.hasItemConformingToTypeIdentifier("public.file-url") {
      // A provider-supplied path must carry a real security-scoped grant.
      provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
        receive(item as? URL, true)
      }
    } else { fail(draft) }
  }

  private func fail(_ draft: URL) {
    try? FileManager.default.removeItem(at: draft)
    finish("无法导入，请选择可读取的普通文件，每批不超过 2 GB。")
  }
}
