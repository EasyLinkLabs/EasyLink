import Foundation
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
    let staged = try InboxSnapshot.motionSource(handle)
    let lease = staged.deletingLastPathComponent()
    defer { try? fm.removeItem(at: lease) }
    XCTAssertNotNil(UUID(uuidString: lease.lastPathComponent))
    XCTAssertEqual(lease.deletingLastPathComponent().lastPathComponent, "EasyLinkMotion-Picks")
    try Data([4]).write(to: original)
    XCTAssertEqual(try Data(contentsOf: staged), bytes)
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
