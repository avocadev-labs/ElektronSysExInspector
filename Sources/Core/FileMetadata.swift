import Foundation

/// What macOS knows about the file. These dates describe the file on this Mac, not the moment of the backup.
public struct FileMetadata: Sendable, Hashable {
    public let name: String
    public let path: String
    public let size: Int
    public let created: Date?
    public let modified: Date?
    /// Spotlight "Where from" (download origin), when the file has one.
    public let whereFrom: [String]

    /// Reads metadata only; never opens the file for writing.
    /// - Parameter url: a local file URL.
    public init(url: URL) {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])
        name = url.lastPathComponent
        path = url.path
        size = values?.fileSize ?? 0
        created = values?.creationDate
        modified = values?.contentModificationDate
        let item = MDItemCreate(nil, url.path as CFString)
        whereFrom = item.flatMap { MDItemCopyAttribute($0, kMDItemWhereFroms) as? [String] } ?? []
    }

    /// - Parameters: plain values, for tests and synthetic input.
    public init(name: String, path: String, size: Int, created: Date?, modified: Date?, whereFrom: [String] = []) {
        self.name = name
        self.path = path
        self.size = size
        self.created = created
        self.modified = modified
        self.whereFrom = whereFrom
    }
}
