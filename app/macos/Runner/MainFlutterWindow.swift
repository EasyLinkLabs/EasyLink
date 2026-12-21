import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var discovery: AppleDiscovery?
  private var macOutput: MacOutputChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let messenger = flutterViewController.engine.binaryMessenger
    discovery = AppleDiscovery(messenger: messenger)
    macOutput = MacOutputChannel(messenger: messenger, window: self)
    let finder = FlutterMethodChannel(name: "io.easylinklabs.easylink/finder", binaryMessenger: messenger)
    finder.setMethodCallHandler { call, reply in
      guard call.method == "reveal" else { reply(FlutterMethodNotImplemented); return }
      guard let path = call.arguments as? String, path.hasPrefix("/"),
            !path.utf8.contains(0) else { reply(false); return }
      let file = URL(fileURLWithPath: path)
      let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      guard info?.isRegularFile == true, info?.isSymbolicLink == false else { reply(false); return }
      NSWorkspace.shared.activateFileViewerSelecting([file])
      reply(true)
    }
    super.awakeFromNib()
  }
}
