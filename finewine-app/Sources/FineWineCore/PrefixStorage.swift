import Foundation

/// One part of a prefix's storage: a folder, a file, or the prefix's own data beside drive_c.
public struct StorageEntry: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case folder, file
        /// The registry and FineWine's own files at the top of the prefix, beside drive_c.
        case prefixData
    }

    public var id: String { kind == .prefixData ? "prefixData:" + url.path : url.path }
    public let name: String
    public let url: URL
    public let kind: Kind
    /// Space it takes on the drive (allocated, so sparse and cloned files count as macOS counts them).
    public let bytes: Int64
    public let files: Int
    public let folders: Int
    public let modified: Date?

    public init(name: String, url: URL, kind: Kind, bytes: Int64, files: Int, folders: Int, modified: Date?) {
        self.name = name
        self.url = url
        self.kind = kind
        self.bytes = bytes
        self.files = files
        self.folders = folders
        self.modified = modified
    }

    public var isFolder: Bool { kind != .file }
}

/// What a folder holds, largest part first.
public struct StorageReport: Sendable {
    public let folder: URL
    public let entries: [StorageEntry]
    public let largestFiles: [StorageEntry]

    public var total: Int64 { entries.reduce(0) { $0 + $1.bytes } }
    public var files: Int { entries.reduce(0) { $0 + $1.files } }
    public var folders: Int { entries.reduce(0) { $0 + $1.folders + ($1.kind == .folder ? 1 : 0) } }
}

/// Measures where a prefix's space goes. Symbolic links are never followed (a prefix's
/// dosdevices link z: to the whole Mac), so only what is really in the prefix is counted.
public enum PrefixStorage {
    /// How many of the largest files a report keeps.
    public static let largestFileCount = 10

    /// The prefix as a whole: each folder in drive_c, and the prefix's own data (registry,
    /// FineWine's files) as one part.
    public static func overview(of prefix: URL, isCancelled: @Sendable () -> Bool = { false }) -> StorageReport {
        var collector = LargestFiles()
        var entries: [StorageEntry] = []
        let driveC = prefix.appendingPathComponent("drive_c")
        for child in children(of: driveC) {
            if isCancelled() { break }
            if let entry = measureEntry(child, largest: &collector, isCancelled: isCancelled) { entries.append(entry) }
        }
        // Everything at the top of the prefix except drive_c and dosdevices.
        var bytes: Int64 = 0, files = 0, folders = 0
        var newest: Date?
        for child in children(of: prefix) where !["drive_c", "dosdevices"].contains(child.lastPathComponent) {
            if isCancelled() { break }
            guard let entry = measureEntry(child, largest: &collector, isCancelled: isCancelled) else { continue }
            bytes += entry.bytes
            files += entry.files
            folders += entry.folders + (entry.kind == .folder ? 1 : 0)
            if let m = entry.modified, newest.map({ m > $0 }) ?? true { newest = m }
        }
        if bytes > 0 {
            entries.append(StorageEntry(name: "", url: prefix, kind: .prefixData, bytes: bytes, files: files,
                                        folders: folders, modified: newest))
        }
        return StorageReport(folder: prefix, entries: entries.sorted(by: larger), largestFiles: collector.files)
    }

    /// One folder's parts: each folder and file directly in it.
    public static func breakdown(of folder: URL, isCancelled: @Sendable () -> Bool = { false }) -> StorageReport {
        var collector = LargestFiles()
        var entries: [StorageEntry] = []
        for child in children(of: folder) {
            if isCancelled() { break }
            if let entry = measureEntry(child, largest: &collector, isCancelled: isCancelled) { entries.append(entry) }
        }
        return StorageReport(folder: folder, entries: entries.sorted(by: larger), largestFiles: collector.files)
    }

    private static func larger(_ a: StorageEntry, _ b: StorageEntry) -> Bool {
        a.bytes != b.bytes ? a.bytes > b.bytes : a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    private static let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
                                                 .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey]

    private static func children(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [])) ?? []
    }

    private static func size(_ values: URLResourceValues) -> Int64 {
        Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
    }

    /// A file or folder with everything in it; nil for a symbolic link.
    private static func measureEntry(_ url: URL, largest: inout LargestFiles, isCancelled: @Sendable () -> Bool) -> StorageEntry? {
        guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { return nil }
        let name = url.lastPathComponent
        if values.isDirectory != true {
            let entry = StorageEntry(name: name, url: url, kind: .file, bytes: size(values), files: 1, folders: 0,
                                     modified: values.contentModificationDate)
            largest.add(entry)
            return entry
        }
        var bytes: Int64 = 0, files = 0, folders = 0
        var newest = values.contentModificationDate
        // The enumerator does not descend through symbolic links.
        if let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: []) {
            for case let item as URL in walker {
                if isCancelled() { break }
                guard let v = try? item.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else { continue }
                if v.isDirectory == true { folders += 1; continue }
                guard v.isRegularFile == true else { continue }
                let fileBytes = size(v)
                bytes += fileBytes
                files += 1
                if let m = v.contentModificationDate, newest.map({ m > $0 }) ?? true { newest = m }
                largest.add(StorageEntry(name: item.lastPathComponent, url: item, kind: .file, bytes: fileBytes,
                                         files: 1, folders: 0, modified: v.contentModificationDate))
            }
        }
        return StorageEntry(name: name, url: url, kind: .folder, bytes: bytes, files: files, folders: folders, modified: newest)
    }

    /// Keeps the largest files seen, largest first.
    private struct LargestFiles {
        private(set) var files: [StorageEntry] = []

        mutating func add(_ file: StorageEntry) {
            if files.count == PrefixStorage.largestFileCount, let last = files.last, file.bytes <= last.bytes { return }
            let index = files.firstIndex { $0.bytes < file.bytes } ?? files.endIndex
            files.insert(file, at: index)
            if files.count > PrefixStorage.largestFileCount { files.removeLast() }
        }
    }
}
