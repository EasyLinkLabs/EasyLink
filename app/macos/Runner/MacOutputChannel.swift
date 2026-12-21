import AppKit
import CoreAudio
import FlutterMacOS
import Security
import SystemExtensions

private let cameraID = "io.easylinklabs.easylink.Camera"
private let hostID = "io.easylinklabs.easylink"
private let microphoneID = "io.easylinklabs.easylink.microphone.driver"
private let microphoneURL = URL(
  fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/EasyLinkMicrophone.driver", isDirectory: true)

// Only inspect a signed host, its embedded camera and the fixed HAL location.
// Nothing from a Flutter method call is interpreted as a URL, identifier or path.
private enum OutputTrust {
  static func requirement(_ identifier: String, _ team: String) -> SecRequirement? {
    let text = "anchor apple generic and identifier \"\(identifier)\" " +
      "and certificate leaf[subject.OU] = \"\(team)\""
    var result: SecRequirement?
    guard SecRequirementCreateWithString(text as CFString, [], &result) == errSecSuccess
    else { return nil }
    return result
  }

  static func host() -> (team: String, canInstall: Bool)? {
    var running: SecCode?
    var code: SecStaticCode?
    var info: CFDictionary?
    guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
          SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code,
          SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation),
                                        &info) == errSecSuccess,
          let values = info as? [String: Any],
          let team = values[kSecCodeInfoTeamIdentifier as String] as? String,
          team.utf8.count == 10, team.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }),
          let rule = requirement(hostID, team),
          SecCodeCheckValidity(running, [], rule) == errSecSuccess else { return nil }
    let rights = values[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
    let install = rights?["com.apple.developer.system-extension.install"] as? Bool
    let groups = rights?["com.apple.security.application-groups"] as? [String]
    return (team, install == true && groups?.contains("\(team).\(hostID)") == true)
  }

  static func valid(_ url: URL, id: String, team: String) -> Bool {
    var code: SecStaticCode?
    guard url.resolvingSymlinksInPath().standardizedFileURL.path == url.standardizedFileURL.path,
          let rule = requirement(id, team),
          SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
          let code else { return false }
    return SecStaticCodeCheckValidity(code, [], rule) == errSecSuccess
  }

  static func camera(_ team: String) -> Bool {
    let ext = Bundle.main.bundleURL
      .appendingPathComponent("Contents/Library/SystemExtensions/\(cameraID).systemextension")
    guard valid(ext, id: cameraID, team: team),
          let bundle = Bundle(url: ext),
          bundle.object(forInfoDictionaryKey: "EasyLinkTeamID") as? String == team
    else { return false }
    return true
  }

  // A matching file alone is insufficient. Ask the running HAL for its
  // stable device UID and our write-only protocol, without starting audio.
  @available(macOS 13.0, *)
  static func microphone(_ team: String) -> String {
    guard FileManager.default.fileExists(atPath: microphoneURL.path) else { return "missing" }
    guard valid(microphoneURL, id: microphoneID, team: team) else { return "unsigned" }
    var uid = "io.easylinklabs.easylink.microphone.v1" as CFString
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var device = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout.size(ofValue: device))
    let result = withUnsafePointer(to: &uid) { pointer in
      AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
        UInt32(MemoryLayout<CFString>.size), pointer, &size, &device)
    }
    guard result == noErr else { return "unavailable" }
    guard device != kAudioObjectUnknown else { return "needsRestart" }
    address.mSelector = 0x656c7031 // 'elp1'
    return AudioObjectHasProperty(device, &address) ? "ready" : "unavailable"
  }
}

// The window retains this channel. Only an explicit "enable" or "disable"
// submits an activation or deactivation. Status uses a properties request.
final class MacOutputChannel: NSObject, OSSystemExtensionRequestDelegate {
  private let channel: FlutterMethodChannel
  private let inspect = DispatchQueue(label: "io.easylinklabs.easylink.component-check")
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  private var checking = false
  private var pending: OSSystemExtensionRequest?
  private var action = ""
  private var approval = false
  private var reply: ((String) -> Void)?

  init(messenger: FlutterBinaryMessenger, window: NSWindow) {
    channel = FlutterMethodChannel(name: "io.easylinklabs.easylink/macOutput", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      self.handle(call, result)
    }
    observe(.default, NSWindow.willMiniaturizeNotification, window)
    observe(.default, NSWindow.willCloseNotification, window)
    observe(.default, NSApplication.didHideNotification)
    let workspace = NSWorkspace.shared.notificationCenter
    observe(workspace, NSWorkspace.sessionDidResignActiveNotification)
    observe(workspace, NSWorkspace.willSleepNotification)
    observe(workspace, NSWorkspace.screensDidSleepNotification)
    observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"))
  }

  private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ object: Any? = nil) {
    let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
      self?.channel.invokeMethod("hidden", arguments: nil)
    }
    observers.append((center, token))
  }

  deinit {
    for (center, token) in observers { center.removeObserver(token) }
    channel.setMethodCallHandler(nil)
    pending?.delegate = nil
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let method = call.method
    let status = method == "status"
    guard status || ["enable", "disable", "settings"].contains(method)
    else { result(FlutterMethodNotImplemented); return }
    let kind = (call.arguments as? [String: Any])?["kind"] as? String
    guard status || kind == "video" || kind == "audio" else { result("unavailable"); return }
    func both(_ value: String) {
      if status { result(["camera": value, "microphone": value]) } else { result(value) }
    }
    guard #available(macOS 13.0, *) else { both("unsupported"); return }
    if method == "settings" {
      let screen: String
      if kind == "audio" {
        screen = "com.apple.Sound-Settings.extension"
      } else if #available(macOS 15.0, *) {
        screen = "com.apple.LoginItems-Settings.extension"
      } else {
        screen = "com.apple.settings.PrivacySecurity.extension"
      }
      let url = URL(string: "x-apple.systempreferences:\(screen)")!
      result(NSWorkspace.shared.open(url) ? "opened" : "unavailable")
      return
    }
    guard status || kind == "video" else { result("unavailable"); return }
    guard !checking else { both("busy"); return }
    checking = true
    inspect.async { [weak self] in
      let host = OutputTrust.host()
      let camera = host.map { $0.canInstall && OutputTrust.camera($0.team) } ?? false
      let audio = status ? host.map { OutputTrust.microphone($0.team) } ?? "unsigned" : ""
      DispatchQueue.main.async {
        guard let self else { both("unavailable"); return }
        self.checking = false
        let deliver: (String) -> Void = { state in
          if status { result(["camera": state, "microphone": audio]) } else { result(state) }
        }
        guard camera else { deliver("unsigned"); return }
        self.submit(method, deliver)
      }
    }
  }

  @available(macOS 13.0, *)
  private func submit(_ method: String, _ deliver: @escaping (String) -> Void) {
    guard pending == nil else { deliver(approval ? "needsApproval" : "busy"); return }
    let request: OSSystemExtensionRequest
    switch method {
    case "enable": request = .activationRequest(forExtensionWithIdentifier: cameraID, queue: .main)
    case "disable": request = .deactivationRequest(forExtensionWithIdentifier: cameraID, queue: .main)
    default: request = .propertiesRequest(forExtensionWithIdentifier: cameraID, queue: .main)
    }
    pending = request
    action = method
    reply = deliver
    approval = false
    request.delegate = self
    OSSystemExtensionManager.shared.submitRequest(request)
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self, weak request] in
      guard let self, let request, self.pending === request else { return }
      if method == "status" { self.finish(request, "unavailable") }
      else { self.send("busy") } // keep ownership until the OS resolves it
    }
  }

  private func send(_ state: String) {
    let reply = self.reply
    self.reply = nil
    reply?(state)
  }

  private func finish(_ request: OSSystemExtensionRequest, _ state: String) {
    guard pending === request else { return }
    request.delegate = nil
    pending = nil
    approval = false
    send(state)
  }

  @available(macOS 12.0, *)
  func request(_ request: OSSystemExtensionRequest, foundProperties properties: [OSSystemExtensionProperties]) {
    let current = properties.filter { $0.bundleIdentifier == cameraID }
    if current.contains(where: { $0.isUninstalling }) { finish(request, "needsRestart") }
    else if current.contains(where: { $0.isAwaitingUserApproval }) { finish(request, "needsApproval") }
    else { finish(request, current.contains(where: { $0.isEnabled }) ? "ready" : "missing") }
  }

  func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
    guard request === pending else { return }
    approval = true
    send("needsApproval")
  }

  func request(_ request: OSSystemExtensionRequest,
               actionForReplacingExtension old: OSSystemExtensionProperties,
               withExtension new: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
    guard request === pending, action == "enable", old.bundleIdentifier == cameraID,
          new.bundleIdentifier == cameraID, let previous = UInt64(old.bundleVersion),
          let next = UInt64(new.bundleVersion), next > previous else { return .cancel }
    return .replace
  }

  func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
    guard result == .completed else { finish(request, "needsRestart"); return }
    finish(request, action == "enable" ? "ready" : (action == "disable" ? "missing" : "unavailable"))
  }

  func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
    let e = error as NSError
    if e.domain == OSSystemExtensionError.errorDomain &&
        e.code == OSSystemExtensionError.extensionNotFound.rawValue {
      finish(request, "missing")
    } else {
      finish(request, "unavailable")
    }
  }
}
