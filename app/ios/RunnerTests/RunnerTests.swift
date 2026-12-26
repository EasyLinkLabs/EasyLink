import AVFoundation
import CoreVideo
import Darwin
import Foundation
import Photos
import UIKit
import XCTest
@testable import Runner

/// Only generated files and synthetic item providers. No photo-library
/// permission, App Group provisioning or user-provided data is required.
final class RunnerTests: XCTestCase {
  private let fm = FileManager.default
  private var root: URL!
  private var inbox: URL!
  private var cache: URL!

  override func setUpWithError() throws {
    root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    inbox = root.appendingPathComponent("EasyLink", isDirectory: true)
    cache = root.appendingPathComponent("Cache", isDirectory: true)
    try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    if let root = root, fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) }
  }

  #if targetEnvironment(simulator)
  func testMovieThumbnailIsSmallAndKeepsItsAspectRatio() throws {
    let movie = root.appendingPathComponent("capture.mov")
    try makeSampleMovie(at: movie)
    let bytes = try XCTUnwrap(ThumbnailChannel.thumbnail(path: movie.path, size: nil, video: true))
    let image = try XCTUnwrap(UIImage(data: bytes)?.cgImage)
    XCTAssertEqual(image.width, 192)
    XCTAssertEqual(image.height, 144)
  }

  // Exercise the signed app's actual Rust ABI and Apple's local-file loader.
  // PHLivePhoto.request validates the two resources without a library import.
  func testMotionExportLoadsAsLivePhoto() throws {
    let still = root.appendingPathComponent("capture.jpg")
    let movie = root.appendingPathComponent("capture.mov")
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let image = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 480), format: format)
    let jpeg = image.jpegData(withCompressionQuality: 0.95) { frame in
      Self.drawFrame(45, in: frame.cgContext)
    }
    try jpeg.write(to: still)
    try makeSampleMovie(at: movie)
    let originalMovie = try Data(contentsOf: movie)
    let resources = try exportLivePhoto(still: still, movie: movie)
    XCTAssertEqual(try Data(contentsOf: still), jpeg)
    XCTAssertEqual(try Data(contentsOf: movie), originalMovie)
    let loaded = expectation(description: "PhotoKit recognized both exported Live Photo resources")
    let request = PHLivePhoto.request(withResourceFileURLs: resources, placeholderImage: nil,
                                      targetSize: CGSize(width: 640, height: 480),
                                      contentMode: .aspectFit) { photo, info in
      guard (info[PHLivePhotoInfoIsDegradedKey] as? NSNumber)?.boolValue != true else { return }
      defer { loaded.fulfill() }
      if let error = info[PHLivePhotoInfoErrorKey] as? NSError {
        XCTFail("PhotoKit rejected the Rust output: \(error)")
        return
      }
      guard let photo else { XCTFail("Missing full Live Photo"); return }
      let parts = PHAssetResource.assetResources(for: photo)
      XCTAssertTrue(parts.contains { $0.type == .photo })
      XCTAssertTrue(parts.contains { $0.type == .pairedVideo })
    }
    defer { PHLivePhoto.cancelRequest(withRequestID: request) }
    wait(for: [loaded], timeout: 30)
  }

  private static func drawFrame(_ index: Int, in context: CGContext) {
    context.setFillColor(red: 0.12, green: 0.25, blue: 0.48, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
    context.setFillColor(red: 0.96, green: 0.69, blue: 0.16, alpha: 1)
    context.fillEllipse(in: CGRect(x: CGFloat(55 + 5 * index), y: 200, width: 80, height: 80))
  }

  private func makeSampleMovie(at url: URL) throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 480
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    let attributes: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 480
    ]
    let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
                                                      sourcePixelBufferAttributes: attributes)
    guard writer.canApply(outputSettings: settings, forMediaType: .video), writer.canAdd(input) else {
      throw XCTSkip("H.264 encoding unavailable on this simulator")
    }
    func encodingFailure() -> Error {
      if let error = writer.error as? AVError,
         error.code == .encoderNotFound || error.code == .encoderTemporarilyUnavailable {
        return XCTSkip("Simulator H.264 encoder unavailable: \(error)")
      }
      return writer.error ?? CocoaError(.fileWriteUnknown)
    }
    writer.add(input)
    guard writer.startWriting() else { throw encodingFailure() }
    defer { if writer.status == .writing { writer.cancelWriting() } }
    writer.startSession(atSourceTime: .zero)
    guard let pool = adapter.pixelBufferPool else { throw encodingFailure() }
    let limit = Date().addingTimeInterval(20)
    for index in 0..<90 {
      while !input.isReadyForMoreMediaData {
        guard writer.status == .writing, Date() < limit else { throw encodingFailure() }
        Thread.sleep(forTimeInterval: 0.005)
      }
      var raw: CVPixelBuffer?
      let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &raw)
      guard status == kCVReturnSuccess, let buffer = raw else { throw encodingFailure() }
      do {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw encodingFailure() }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        let ctx = try XCTUnwrap(CGContext(data: CVPixelBufferGetBaseAddress(buffer),
          width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: flags))
        Self.drawFrame(index, in: ctx)
      }
      guard adapter.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 30))
      else { throw encodingFailure() }
    }
    input.markAsFinished()
    let finished = expectation(description: "AVAssetWriter finalized the test movie")
    writer.finishWriting { finished.fulfill() }
    wait(for: [finished], timeout: 20)
    guard writer.status == .completed else { throw encodingFailure() }
  }

  private func exportLivePhoto(still: URL, movie: URL) throws -> [URL] {
    typealias Start = @convention(c) (UnsafePointer<CChar>) -> UnsafeMutableRawPointer?
    typealias Poll = @convention(c) (UnsafeMutableRawPointer) -> UnsafeMutablePointer<CChar>?
    typealias Free = @convention(c) (UnsafeMutablePointer<CChar>) -> Void
    typealias Close = @convention(c) (UnsafeMutableRawPointer) -> Void
    let process = try XCTUnwrap(dlopen(nil, RTLD_NOW))
    defer { dlclose(process) }
    let start = unsafeBitCast(try XCTUnwrap(dlsym(process, "el_start_v1")), to: Start.self)
    let poll = unsafeBitCast(try XCTUnwrap(dlsym(process, "el_poll")), to: Poll.self)
    let release = unsafeBitCast(try XCTUnwrap(dlsym(process, "el_free")), to: Free.self)
    let close = unsafeBitCast(try XCTUnwrap(dlsym(process, "el_close")), to: Close.self)
    let payload = try JSONSerialization.data(withJSONObject: [
      "action": "motion", "operation": "export", "target": "apple",
      "path": still.path, "video": movie.path, "directory": cache.path
    ])
    let request = String(decoding: payload, as: UTF8.self)
    let job = try XCTUnwrap(request.withCString { start($0) })
    defer { close(job) }
    let deadline = Date().addingTimeInterval(15)
    while Date() < deadline {
      guard let raw = poll(job) else { Thread.sleep(forTimeInterval: 0.01); continue }
      defer { release(raw) }
      let data = Data(bytes: raw, count: strlen(raw))
      let event = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
      guard event["type"] as? String == "motion", let paths = event["paths"] as? [String],
            paths.count == 2 else {
        XCTFail("Expected a motion export event, received \(event)")
        throw CocoaError(.fileReadCorruptFile)
      }
      let urls = paths.map { URL(fileURLWithPath: $0) }
      XCTAssertEqual(urls.map { $0.pathExtension }, ["jpg", "mov"])
      XCTAssertTrue(urls.allSatisfy { $0.deletingLastPathComponent().path == cache.path })
      return urls
    }
    throw CocoaError(.fileReadUnknown)
  }
  #endif

  func testInboxSnapshotSurvivesOriginalBeingChanged() throws {
    let name = "报告 (1).pdf"
    let original = inbox.appendingPathComponent(name)
    let bytes = Data("original".utf8)
    try bytes.write(to: original)
    let exported = try InboxSnapshot.create(name: name, inbox: inbox, cache: cache)
    XCTAssertEqual(exported.lastPathComponent, name)
    XCTAssertTrue(exported.path.hasPrefix(cache.path + "/leased-"))
    try Data("changed".utf8).write(to: original)
    XCTAssertEqual(try Data(contentsOf: exported), bytes)
    try fm.removeItem(at: exported)
    XCTAssertEqual(try Data(contentsOf: original), Data("changed".utf8))
  }

  func testThumbnailUsesOnlyAMatchingReceiptAndFileSize() throws {
    let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    let name = id + ".png"
    let handle = "/.easylink-received/" + id + "/" + name
    let docs = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let folder = docs.appendingPathComponent("EasyLink", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let original = folder.appendingPathComponent(name)
    let data = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 480)).pngData { frame in
      UIColor.blue.setFill()
      frame.fill(CGRect(x: 0, y: 0, width: 240, height: 480))
    }
    try data.write(to: original, options: .withoutOverwriting)
    defer {
      try? fm.removeItem(at: original)
      UserDefaults.standard.removeObject(forKey: "name:" + id)
    }
    func preview(_ path: String, _ size: Int) -> Data? {
      ThumbnailChannel.thumbnail(path: path, size: size, video: false)
    }
    XCTAssertNil(preview(handle, data.count))
    UserDefaults.standard.set(name, forKey: "name:" + id)
    XCTAssertNil(preview(handle, data.count + 1))
    XCTAssertNil(preview(handle + "/../" + name, data.count))
    XCTAssertNil(preview(original.absoluteString, data.count))
    let bytes = try XCTUnwrap(preview(handle, data.count))
    let image = try XCTUnwrap(UIImage(data: bytes)?.cgImage)
    XCTAssertEqual(image.width, 96)
    XCTAssertEqual(image.height, 192)
    XCTAssertEqual(try Data(contentsOf: original), data)
  }

  func testRefusesTraversalPartialFilesLinksAndDirectories() throws {
    let other = root.appendingPathComponent("private.txt")
    try Data("outside".utf8).write(to: other)
    try fm.createSymbolicLink(at: inbox.appendingPathComponent("alias.txt"), withDestinationURL: other)
    try fm.createDirectory(at: inbox.appendingPathComponent("folder"), withIntermediateDirectories: false)
    try Data().write(to: inbox.appendingPathComponent(".easylink-part-123"))
    for name in ["", ".", "..", "../private.txt", "/private.txt", "a\\b", "abc\u{202e}.jpg",
                 ".easylink-part-123", "alias.txt", "folder"] {
      XCTAssertThrowsError(try InboxSnapshot.create(name: name, inbox: inbox, cache: cache))
    }
    let alias = root.appendingPathComponent("inbox-link")
    try fm.createSymbolicLink(at: alias, withDestinationURL: inbox)
    XCTAssertThrowsError(try InboxSnapshot.create(name: "alias.txt", inbox: alias, cache: cache))
    XCTAssertTrue(try fm.contentsOfDirectory(atPath: cache.path).isEmpty)
  }

  func testMotionSourceResolvesOnlyAnExistingReceipt() throws {
    let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    let name = id + ".jpg"
    let record = "name:" + id
    let handle = "/.easylink-received/" + id + "/" + name
    let docs = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let folder = docs.appendingPathComponent("EasyLink", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let original = folder.appendingPathComponent(name)
    let bytes = Data([1, 2, 3])
    try bytes.write(to: original, options: .withoutOverwriting)
    defer {
      try? fm.removeItem(at: original)
      UserDefaults.standard.removeObject(forKey: record)
    }
    XCTAssertThrowsError(try InboxSnapshot.motionSource(handle))
    UserDefaults.standard.set(name, forKey: record)
    for invalid in [original.path, original.absoluteString, handle + ".jpg", handle + "/../" + name,
                    "content://host/" + name, handle + "/"] {
      XCTAssertThrowsError(try InboxSnapshot.motionSource(invalid))
    }
    let source = try InboxSnapshot.motionSource(handle)
    XCTAssertEqual(source.resolvingSymlinksInPath(), original.resolvingSymlinksInPath())
    let writer = try FileHandle(forWritingTo: original)
    try writer.truncate(atOffset: 64 * 1024 * 1024 + 1)
    try writer.close()
    XCTAssertEqual(try ShareCache.size(InboxSnapshot.motionSource(handle)), 64 * 1024 * 1024 + 1)
    try fm.removeItem(at: original)
    let other = root.appendingPathComponent("elsewhere.jpg")
    try bytes.write(to: other)
    try fm.createSymbolicLink(at: original, withDestinationURL: other)
    XCTAssertThrowsError(try InboxSnapshot.motionSource(handle))
  }

  func testProviderMotionSnapshotAboveFormerLimit() throws {
    let source = inbox.appendingPathComponent("long.mov")
    XCTAssertTrue(fm.createFile(atPath: source.path, contents: nil))
    let handle = try FileHandle(forWritingTo: source)
    try handle.truncate(atOffset: 64 * 1024 * 1024 + 1)
    try handle.close()
    let snapshot = try InboxSnapshot.create(name: "long.mov", inbox: inbox,
                                            cache: cache, motion: true)
    XCTAssertNotNil(UUID(uuidString: snapshot.deletingLastPathComponent().lastPathComponent))
    XCTAssertEqual(try ShareCache.size(snapshot), 64 * 1024 * 1024 + 1)
  }

  func testPhotoImportAcceptsOnlySiblingOutputsInTheConversionCache() throws {
    let caches = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let work = caches.appendingPathComponent("EasyLinkMotion-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: work, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: work) }
    let photo = work.appendingPathComponent("one.heic")
    let clip = work.appendingPathComponent("one.mov")
    let other = work.appendingPathComponent("two.mov")
    for file in [photo, clip, other] { try Data([1]).write(to: file) }
    XCTAssertNoThrow(try MotionFiles.importPair(still: photo.path, video: clip.path))
    XCTAssertThrowsError(try MotionFiles.importPair(still: photo.path, video: other.path))
    XCTAssertThrowsError(try MotionFiles.importPair(still: photo.absoluteString, video: clip.path))
    try fm.removeItem(at: clip)
    try fm.createSymbolicLink(at: clip, withDestinationURL: other)
    XCTAssertThrowsError(try MotionFiles.importPair(still: photo.path, video: clip.path))
  }

  func testFileCopiesKeepExtensionsAndDisambiguateDuplicates() throws {
    let original = inbox.appendingPathComponent("photo.jpg")
    try Data([1, 2, 3]).write(to: original)
    for _ in 0..<2 {
      XCTAssertEqual(try ShareCache.copy(original, suggested: "合照", into: cache, remaining: 3), 3)
    }
    _ = try ShareCache.copy(original, suggested: "../escape", into: cache, remaining: Int.max)
    XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: cache.path)),
                   Set(["合照.jpg", "合照 (1).jpg", "photo.jpg"]))
    XCTAssertEqual(try Data(contentsOf: original), Data([1, 2, 3]))
  }

  func testOverQuotaSparseFileIsRejectedBeforeCopy() throws {
    let source = inbox.appendingPathComponent("large.mov")
    try Data().write(to: source)
    let handle = try FileHandle(forWritingTo: source)
    let length = ShareCache.extensionLimit + 1
    try handle.truncate(atOffset: UInt64(length))
    try handle.close()
    XCTAssertEqual(try ShareCache.size(source), length)
    XCTAssertThrowsError(try ShareCache.copy(source, suggested: nil, into: cache,
                                              remaining: ShareCache.extensionLimit)) {
      XCTAssertEqual($0 as? ImportFailure, .tooLarge)
    }
    XCTAssertTrue(try fm.contentsOfDirectory(atPath: cache.path).isEmpty)
  }

  func testBatchCleanupRespectsActiveSelection() throws {
    let ready = cache.appendingPathComponent("ready-" + UUID().uuidString)
    let active = cache.appendingPathComponent("leased-" + UUID().uuidString)
    let draft = cache.appendingPathComponent("draft-" + UUID().uuidString)
    let unrelated = cache.appendingPathComponent("draft-user-folder")
    for directory in [ready, active, draft, unrelated] {
      try fm.createDirectory(at: directory, withIntermediateDirectories: false)
    }
    let selection = active.appendingPathComponent("selected.txt")
    try Data("selected".utf8).write(to: selection)
    for old in [active, draft, unrelated] {
      try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -90000)], ofItemAtPath: old.path)
    }
    let batches = try ShareCache.batches(in: cache, protecting: [selection.path])
    XCTAssertEqual(batches.map { $0.path }, [ready.path])
    XCTAssertTrue(fm.fileExists(atPath: selection.path))
    XCTAssertTrue(fm.fileExists(atPath: unrelated.path))
    XCTAssertFalse(fm.fileExists(atPath: draft.path))
    _ = try ShareCache.batches(in: cache, protecting: [])
    XCTAssertFalse(fm.fileExists(atPath: active.path))
  }

  func testPrivateProviderBatchPublishesOnlyCompletedFiles() throws {
    let original = root.appendingPathComponent("input.txt")
    let contents = Data("test content".utf8)
    try contents.write(to: original)
    let provider = NSItemProvider()
    provider.registerFileRepresentation(forTypeIdentifier: "public.plain-text", fileOptions: [],
                                        visibility: .all) { completion in
      completion(original, false, nil)
      return nil
    }
    let done = expectation(description: "private import")
    let batch = ShareBatch(shared: false, update: { _, _ in }) { result in
      defer { done.fulfill() }
      do {
        let folder = try result.get()
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertTrue(folder.lastPathComponent.hasPrefix("ready-"))
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let file = try XCTUnwrap(files.first)
        XCTAssertEqual(try Data(contentsOf: file), contents)
      } catch { XCTFail("Unexpected private import error: \(error)") }
    }
    batch.start([provider])
    wait(for: [done], timeout: 15)
  }
}
