import Foundation
import MobileCoreServices

// The extension publishes a batch atomically in the App Group. Photos selected
// inside Runner stay in its private cache, including on an unprovisioned sim.
enum ShareCache {
  static let maximumFiles = 100
  static let extensionLimit = 2 * 1024 * 1024 * 1024

  static func folder(shared: Bool) throws -> URL {
    let fm = FileManager.default
    let root: URL
    if shared {
      guard let container = fm.containerURL(
        forSecurityApplicationGroupIdentifier: "group.io.easylinklabs.easylink"
      ) else { throw CocoaError(.fileNoSuchFile) }
      root = container.appendingPathComponent("Library/Caches/EasyLinkShare", isDirectory: true)
    } else {
      root = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        .appendingPathComponent("EasyLinkSelections", isDirectory: true)
    }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    try checkDirectory(root)
    return root
  }

  static func checkDirectory(_ url: URL) throws {
    let attrs = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard attrs.isDirectory == true, attrs.isSymbolicLink != true else {
      throw CocoaError(.fileReadCorruptFile)
    }
  }

  // Only Runner cleans up old leases; an extension cannot tell which files
  // are still selected or being transmitted in another process.
  static func batches(in folder: URL, protecting leases: Set<String>) throws -> [URL] {
    let fm = FileManager.default
    let entries = try fm.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]
    )
    var ready = [(URL, Date)]()
    for item in entries {
      let parts = item.lastPathComponent.split(separator: "-", maxSplits: 1)
      guard parts.count == 2, UUID(uuidString: String(parts[1])) != nil,
            ["ready", "draft", "leased"].contains(String(parts[0])),
            let attrs = try? item.resourceValues(
              forKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]),
            attrs.isDirectory == true, attrs.isSymbolicLink != true else { continue }
      let date = attrs.contentModificationDate ?? Date()
      if date.timeIntervalSinceNow < -86400 {
        if !leases.contains(where: { $0.hasPrefix(item.path + "/") }) {
          try? fm.removeItem(at: item)
        }
      } else if parts[0] == "ready" {
        ready.append((item, date))
      }
    }
    return ready.sorted { $0.1 < $1.1 }.map { $0.0 }
  }

  static func safeName(_ name: String) -> Bool {
    !name.isEmpty && name != "." && name != ".." &&
      !name.hasPrefix(".easylink-part-") && !name.contains("/") && !name.contains("\\") &&
      !name.unicodeScalars.contains { value in
        CharacterSet.controlCharacters.contains(value) ||
          (0x202A...0x202E).contains(value.value) || (0x2066...0x2069).contains(value.value)
      }
  }

  static func size(_ url: URL) throws -> Int {
    guard url.isFileURL else { throw CocoaError(.fileReadCorruptFile) }
    let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
    guard values.isRegularFile == true, values.isSymbolicLink != true,
          let size = values.fileSize, size >= 0 else { throw CocoaError(.fileReadCorruptFile) }
    return size
  }

  // Keep the actual file extension when a provider suggests just a title.
  // Never read the attachment into a Data object, even for very large movies.
  static func copy(_ url: URL, suggested: String?, into draft: URL, remaining: Int) throws -> Int {
    let length = try size(url)
    guard length <= remaining else { throw ImportFailure.tooLarge }
    var name = url.lastPathComponent
    if let title = suggested, safeName(title) {
      let ext = url.pathExtension
      let suffix = (title as NSString).pathExtension
      if suffix.caseInsensitiveCompare(ext) == .orderedSame || ext.isEmpty {
        name = title
      } else if suffix.isEmpty {
        name = title + "." + ext
      }
    }
    guard safeName(name) else { throw ImportFailure.unreadable }
    let fm = FileManager.default
    let stem = (name as NSString).deletingPathExtension
    let ext = String(name.dropFirst(stem.count))
    var dest = draft.appendingPathComponent(name)
    var index = 1
    while fm.fileExists(atPath: dest.path) {
      dest = draft.appendingPathComponent("\(stem) (\(index))\(ext)")
      index += 1
    }
    try fm.copyItem(at: url, to: dest)
    guard try size(dest) == length else { throw ImportFailure.unreadable }
    return length
  }
}

enum ImportFailure: String, Error {
  case tooLarge = "too_large"
  case unreadable, space, cancelled

  init(_ error: Error) {
    if let known = error as? ImportFailure {
      self = known
    } else if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
      self = .space
    } else {
      self = .unreadable
    }
  }
}

final class ShareBatch {
  private let worker = DispatchQueue(label: "io.easylinklabs.easylink.share.copy")
  private let progress = Progress(totalUnitCount: 1)
  private let shared: Bool
  private let update: (Int, Int) -> Void
  private let finish: (Result<URL, ImportFailure>) -> Void
  private var remaining: Int

  init(shared: Bool, update: @escaping (Int, Int) -> Void,
       finish: @escaping (Result<URL, ImportFailure>) -> Void) {
    self.shared = shared
    self.update = update
    self.finish = finish
    // The extension has a separate staging quota. In-app imports use the
    // device's available storage and do not inherit the extension's cap.
    remaining = shared ? ShareCache.extensionLimit : Int.max
  }

  func cancel() {
    progress.cancel()
  }

  func start(_ providers: [NSItemProvider]) {
    worker.async {
      do {
        guard (1...ShareCache.maximumFiles).contains(providers.count) else {
          throw ImportFailure.unreadable
        }
        let root = try ShareCache.folder(shared: self.shared)
        let draft = root.appendingPathComponent("draft-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: draft, withIntermediateDirectories: false)
        self.stage(providers, index: 0, into: draft)
      } catch {
        self.finish(.failure(ImportFailure(error)))
      }
    }
  }

  // A provider owns its temporary URL only until the callback returns.
  // Copy during that callback and never run two iCloud downloads in parallel.
  private func stage(_ providers: [NSItemProvider], index: Int, into draft: URL) {
    if progress.isCancelled { fail(draft, .cancelled); return }
    guard index < providers.count else {
      do {
        let published = draft.deletingLastPathComponent()
          .appendingPathComponent("ready-" + UUID().uuidString)
        try FileManager.default.moveItem(at: draft, to: published)
        finish(.success(published))
      } catch { fail(draft, ImportFailure(error)) }
      return
    }
    update(index + 1, providers.count)
    let provider = providers[index]
    let receive: (URL?, Bool, Error?) -> Void = { url, needsScope, error in
      if self.progress.isCancelled { self.fail(draft, .cancelled); return }
      guard let url = url, url.isFileURL else {
        self.fail(draft, error.map { ImportFailure($0) } ?? .unreadable)
        return
      }
      do {
        if needsScope {
          guard url.startAccessingSecurityScopedResource() else { throw ImportFailure.unreadable }
          defer { url.stopAccessingSecurityScopedResource() }
          var readError: NSError?
          var copied: Result<Int, Error>?
          NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &readError) {
            coordinated in
            copied = Result {
              try ShareCache.copy(coordinated, suggested: nil, into: draft, remaining: self.remaining)
            }
          }
          if let error = readError { throw error }
          guard let result = copied else { throw ImportFailure.unreadable }
          self.remaining -= try result.get()
        } else {
          let bytes = try ShareCache.copy(url, suggested: provider.suggestedName,
                                          into: draft, remaining: self.remaining)
          self.remaining -= bytes
        }
        self.worker.async { self.stage(providers, index: index + 1, into: draft) }
      } catch { self.fail(draft, ImportFailure(error)) }
    }
    let types = provider.registeredTypeIdentifiers
    let media = types.first {
      UTTypeConformsTo($0 as CFString, kUTTypeImage) || UTTypeConformsTo($0 as CFString, kUTTypeMovie)
    }
    let data = types.first {
      UTTypeConformsTo($0 as CFString, kUTTypeData) && !UTTypeConformsTo($0 as CFString, kUTTypeURL)
    }
    if let type = media ?? data {
      let task = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
        receive(url, false, error)
      }
      progress.cancellationHandler = { [weak task] in task?.cancel() }
      if progress.isCancelled { task.cancel() }
    } else if provider.hasItemConformingToTypeIdentifier("public.file-url") {
      provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, error in
        receive(item as? URL, true, error)
      }
    } else {
      fail(draft, .unreadable)
      return
    }
  }

  private func fail(_ draft: URL, _ error: ImportFailure) {
    try? FileManager.default.removeItem(at: draft)
    finish(.failure(error))
  }
}
