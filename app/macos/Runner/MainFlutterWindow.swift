import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var discovery: AppleDiscovery?
  private var motionPhotos: MotionPhotoChannel?
  private var macOutput: MacOutputChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let messenger = flutterViewController.engine.binaryMessenger
    discovery = AppleDiscovery(messenger: messenger)
    motionPhotos = MotionPhotoChannel(messenger: messenger)
    ThumbnailChannel.register(messenger)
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
    if let area = (screen ?? NSScreen.main)?.visibleFrame {
      let size = NSSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
      setFrame(NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                      width: size.width, height: size.height), display: false)
    }
  }
}
