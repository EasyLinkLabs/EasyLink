import UIKit

// Stage files only. The user chooses a device and confirms in the main app.
final class ShareViewController: UIViewController {
  private let message = UILabel()
  private var batch: ShareBatch?
  private let done = UIButton(type: .system)

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    message.numberOfLines = 0
    message.textAlignment = .center
    message.font = .preferredFont(forTextStyle: .headline)
    message.text = "正在准备文件…"
    done.setTitle("取消", for: .normal)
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
    let batch = ShareBatch(shared: true, update: { [weak self] index, count in
      DispatchQueue.main.async {
        self?.message.text = "正在准备第 \(index) 个文件，共 \(count) 个…"
      }
    }) { [weak self] result in
      DispatchQueue.main.async {
        switch result {
        case .success:
          self?.finish("文件已准备好。请打开 EasyLink，选择接收设备。")
        case .failure(.tooLarge):
          self?.finish("这批文件超过 2 GB，请打开 EasyLink，点「选择文件」直接选取。")
        case .failure(.space):
          self?.finish("设备剩余空间不足，请清理空间后再试。")
        case .failure(.unreadable):
          self?.finish("无法读取文件，请确认文件已下载到本机，或在 EasyLink 内点「选择文件」。")
        case .failure(.cancelled):
          self?.finish("已取消，未添加文件。")
        }
      }
    }
    self.batch = batch
    batch.start(providers)
  }

  private func finish(_ text: String) {
    batch = nil
    message.text = text
    done.setTitle("完成", for: .normal)
  }

  @objc private func close() {
    if let batch = batch {
      batch.cancel()
      extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    } else {
      extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
  }
}
