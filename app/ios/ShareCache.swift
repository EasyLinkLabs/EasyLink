import Foundation

// The extension and Runner use the same App Group. Publish a whole batch by
// renaming its directory so resuming Runner never sees a partial import.
enum ShareCache {
  static let maximumFiles = 100
  static let maximumBytes = 2 * 1024 * 1024 * 1024

  static func folder() throws -> URL {
    let fm = FileManager.default
    guard let container = fm.containerURL(
      forSecurityApplicationGroupIdentifier: "group.io.easylinklabs.easylink"
    ) else { throw CocoaError(.fileNoSuchFile) }
    let root = container.appendingPathComponent("Library/Caches/EasyLinkShare", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  // Cache is not the permanent received-files folder. Only touch our own batches.
  static func batches(in folder: URL) throws -> [URL] {
    let fm = FileManager.default
    let entries = try fm.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]
    )
    var ready = [URL]()
    for item in entries {
      let parts = item.lastPathComponent.split(separator: "-", maxSplits: 1)
      guard parts.count == 2, UUID(uuidString: String(parts[1])) != nil,
            ["ready", "draft", "leased"].contains(String(parts[0])),
            let attrs = try? item.resourceValues(
              forKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]),
            attrs.isDirectory == true, attrs.isSymbolicLink != true else { continue }
      if let date = attrs.contentModificationDate, date.timeIntervalSinceNow < -86400 {
        try? fm.removeItem(at: item)
      } else if parts[0] == "ready" {
        ready.append(item)
      }
    }
    return ready
  }
}
