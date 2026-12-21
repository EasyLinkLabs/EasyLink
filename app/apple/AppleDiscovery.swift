import Foundation
import Darwin
#if os(iOS)
import Flutter
import UIKit
#else
import FlutterMacOS
#endif

/// DNS-SD only discovers the existing HTTPS listener. No extra port is bound.
/// Advertising and browsing have independent lifetimes. A UUID service name
/// prevents the OS from exposing the account or computer name as the alias.
final class AppleDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  private static let type = "_easylink._tcp."
  private let channel: FlutterMethodChannel
  private var browser: NetServiceBrowser?
  private var resolving: [ObjectIdentifier: NetService] = [:]
  private var publication: NetService?
  private var record: [String: Any]?
  private var scanID: Int?
  private var suspended = false

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "io.easylinklabs.easylink/bonjour", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, reply in
      guard let self = self, let args = call.arguments as? [String: Any],
            let id = args["id"] as? Int else {
        reply(FlutterError(code: "request", message: nil, details: nil))
        return
      }
      switch call.method {
      case "browse":
        self.stopBrowsing()
        self.scanID = id
        self.startBrowsing()
      case "stopBrowse":
        if self.scanID == id { self.scanID = nil; self.stopBrowsing() }
      case "publish":
        self.stopPublishing()
        self.record = args
        self.startPublishing()
      case "unpublish":
        if self.record?["id"] as? Int == id { self.record = nil; self.stopPublishing() }
      default:
        reply(FlutterMethodNotImplemented)
        return
      }
      reply(nil)
    }
    #if os(iOS)
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(suspendDiscovery),
                       name: UIApplication.didEnterBackgroundNotification, object: nil)
    center.addObserver(self, selector: #selector(resumeDiscovery),
                       name: UIApplication.willEnterForegroundNotification, object: nil)
    #endif
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
    stopBrowsing()
    stopPublishing()
  }

  @objc private func suspendDiscovery() {
    suspended = true
    stopPublishing()
    stopBrowsing()
  }

  @objc private func resumeDiscovery() {
    suspended = false
    startPublishing()
    startBrowsing()
  }

  private func startPublishing() {
    guard !suspended, publication == nil, let data = record,
          let port = data["port"] as? Int, (1024...65535).contains(port),
          let pin = data["fingerprint"] as? String, pin.utf8.count == 64,
          let alias = data["alias"] as? String, (1...128).contains(alias.utf8.count),
          let icon = data["icon"] as? String, icon.utf8.count <= 12 else { return }
    let service = NetService(domain: "local.", type: Self.type, name: UUID().uuidString, port: Int32(port))
    service.delegate = self
    let txt = ["v": "1", "fp": pin, "alias": alias, "icon": icon].mapValues { Data($0.utf8) }
    guard service.setTXTRecord(NetService.data(fromTXTRecord: txt)) else { return }
    publication = service
    service.publish()
  }

  private func stopPublishing() {
    publication?.delegate = nil
    publication?.stop()
    publication = nil
  }

  private func startBrowsing() {
    guard !suspended, scanID != nil, browser == nil else { return }
    let active = NetServiceBrowser()
    browser = active
    active.delegate = self
    active.searchForServices(ofType: Self.type, inDomain: "local.")
  }

  private func stopBrowsing() {
    browser?.delegate = nil
    browser?.stop()
    browser = nil
    for service in resolving.values { service.delegate = nil; service.stop() }
    resolving.removeAll()
  }

  func netServiceBrowser(_ sender: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    guard sender === browser, resolving.count < 64, service.name != publication?.name else { return }
    resolving[ObjectIdentifier(service)] = service
    service.delegate = self
    service.resolve(withTimeout: 4)
  }

  func netServiceBrowser(_ sender: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    if sender === browser { forget(service) }
  }

  private func forget(_ service: NetService) {
    guard resolving.removeValue(forKey: ObjectIdentifier(service)) != nil else { return }
    service.delegate = nil
    service.stop()
  }

  func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
    forget(sender)
  }

  func netServiceDidResolveAddress(_ sender: NetService) {
    defer { forget(sender) }
    guard let id = scanID, resolving[ObjectIdentifier(sender)] === sender,
          (1024...65535).contains(sender.port),
          let raw = sender.txtRecordData(), raw.count <= 512 else { return }
    let txt = NetService.dictionary(fromTXTRecord: raw)
    func field(_ key: String) -> String? {
      guard let data = txt[key] else { return nil }
      return String(data: data, encoding: .utf8)
    }
    guard field("v") == "1", let pin = field("fp"), pin != record?["fingerprint"] as? String,
          let alias = field("alias"), let icon = field("icon") else { return }
    for address in sender.addresses ?? [] {
      var socket = sockaddr_in()
      guard address.count == MemoryLayout<sockaddr_in>.size else { continue }
      _ = withUnsafeMutableBytes(of: &socket) { address.copyBytes(to: $0) }
      guard socket.sin_family == sa_family_t(AF_INET) else { continue }
      var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      guard inet_ntop(AF_INET, &socket.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
      channel.invokeMethod("peer", arguments: [
        "id": id, "address": String(cString: buffer), "port": sender.port,
        "alias": alias, "fingerprint": pin, "icon": icon
      ])
    }
  }
}
