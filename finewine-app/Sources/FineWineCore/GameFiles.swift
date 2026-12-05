import Foundation

/// The Windows user folders games keep their settings and saved games in.
public enum GameFileRoot: String, CaseIterable, Identifiable, Sendable {
    case documents, savedGames, roaming, local, localLow

    public var id: String { rawValue }

    /// Where it is in `drive_c/users/<user>`.
    public var relativePath: String {
        switch self {
        case .documents: return "Documents"
        case .savedGames: return "Saved Games"
        case .roaming: return "AppData/Roaming"
        case .local: return "AppData/Local"
        case .localLow: return "AppData/LocalLow"
        }
    }

    public var displayName: String { tr("gamefiles.root_\(rawValue)") }

    /// Folders Windows and Wine keep there for themselves, left out of the list.
    var ignoredFolders: Set<String> {
        switch self {
        case .documents, .savedGames: return []
        case .roaming, .local, .localLow:
            return ["microsoft", "temp", "packages", "wine_gecko", "wine_mono", "mono", "d3dscache",
                    "crashdumps", "connecteddevicesplatform", "comms", "history", "temporary internet files",
                    "programs", "apple computer", "microsoft help", "virtualstore"]
        }
    }
}

/// One file a game keeps in a user folder.
public struct GameFile: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    /// Its path below its group's folder.
    public let name: String
    public let size: Int64
    public let modified: Date?

    /// Whether it is most likely a settings file that can be read as text.
    public var isSettingsFile: Bool { GameFiles.settingsExtensions.contains(url.pathExtension.lowercased()) }
}

/// The files below one folder of a user folder, such as `My Games/<Game>`: usually one game's.
public struct GameFileGroup: Identifiable, Hashable, Sendable {
    public var id: String { folder.path }
    /// Its path in the user folder ("" for files lying directly in it).
    public let name: String
    public let folder: URL
    public var files: [GameFile]
    public var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }
    public var lastModified: Date? { files.compactMap(\.modified).max() }
}

public enum GameFiles {
    /// Extensions of files that hold settings as text.
    public static let settingsExtensions: Set<String> = [
        "ini", "cfg", "conf", "config", "xml", "json", "jsonc", "txt", "properties", "yaml", "yml",
        "toml", "lua", "prefs", "set", "settings", "opt", "inf",
    ]

    /// The prefix's Windows user folder (`drive_c/users/<user>`): the Mac user's when it is there,
    /// else the first one that is not Public.
    public static func userFolder(in prefix: URL) -> URL? {
        let users = prefix.appendingPathComponent("drive_c/users", isDirectory: true)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: users.path)) ?? [])
            .filter { $0 != "Public" && !$0.hasPrefix(".") }.sorted()
        let mine = NSUserName()
        guard let name = names.contains(mine) ? mine : names.first else { return nil }
        return users.appendingPathComponent(name, isDirectory: true)
    }

    public static func folder(_ root: GameFileRoot, in prefix: URL) -> URL? {
        userFolder(in: prefix)?.appendingPathComponent(root.relativePath, isDirectory: true)
    }

    /// Whether the prefix's Documents is (still) a link to the Mac's own.
    public static func documentsLinkedToMac(in prefix: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        MacFolderAccess.linkedFolders(in: prefix, home: home).contains(.documents)
    }

    /// The files in a user folder, by group, newest group first. Links are not followed (a
    /// Documents linked to the Mac's is not listed: it is the whole Mac Documents folder).
    /// Stops after `limit` files.
    public static func scan(_ root: GameFileRoot, in prefix: URL, limit: Int = 4000) -> [GameFileGroup] {
        guard let folder = folder(root, in: prefix) else { return [] }
        return scan(folder: folder, ignoring: root.ignoredFolders, limit: limit)
    }

    /// Whether any game has written a settings file (INI, CFG, JSON, XML...) into one of the
    /// prefix's user folders yet: the Game Files tab shows only then. Stops at the first one.
    public static func hasSettingsFiles(in prefix: URL) -> Bool {
        let fm = FileManager.default
        for root in GameFileRoot.allCases {
            guard let folder = folder(root, in: prefix),
                  (try? fm.destinationOfSymbolicLink(atPath: folder.path)) == nil,
                  let walk = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                           options: [.skipsHiddenFiles], errorHandler: { _, _ in true }) else { continue }
            let base = folder.standardizedFileURL.path
            for case let url as URL in walk {
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true { continue }
                if values?.isRegularFile != true {
                    let relative = url.standardizedFileURL.path.dropFirst(base.count + 1)
                    if !relative.contains("/"), root.ignoredFolders.contains(relative.lowercased()) { walk.skipDescendants() }
                    continue
                }
                if settingsExtensions.contains(url.pathExtension.lowercased()) { return true }
            }
        }
        return false
    }

    static func scan(folder: URL, ignoring ignored: Set<String> = [], limit: Int = 4000) -> [GameFileGroup] {
        let fm = FileManager.default
        guard (try? fm.destinationOfSymbolicLink(atPath: folder.path)) == nil else { return [] }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let walk = fm.enumerator(at: folder, includingPropertiesForKeys: keys,
                                       options: [.skipsHiddenFiles], errorHandler: { _, _ in true }) else { return [] }
        let base = folder.standardizedFileURL.path
        var groups: [String: GameFileGroup] = [:]
        var count = 0
        for case let url as URL in walk {
            let relative = String(url.standardizedFileURL.path.dropFirst(base.count + 1))
            let parts = relative.split(separator: "/").map(String.init)
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                if parts.count == 1, ignored.contains(parts[0].lowercased()) { walk.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true else { continue }
            let groupParts = groupComponents(parts)
            let groupName = groupParts.joined(separator: "/")
            let groupFolder = groupParts.isEmpty ? folder : folder.appendingPathComponent(groupName, isDirectory: true)
            let file = GameFile(url: url, name: parts.dropFirst(groupParts.count).joined(separator: "/"),
                                size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate)
            groups[groupName, default: GameFileGroup(name: groupName, folder: groupFolder, files: [])].files.append(file)
            count += 1
            if count >= limit { break }
        }
        return groups.values.map { group in
            var group = group
            group.files.sort { ($0.isSettingsFile ? 0 : 1, $0.name.lowercased()) < ($1.isSettingsFile ? 0 : 1, $1.name.lowercased()) }
            return group
        }.sorted { a, b in
            // loose files last; else the group changed last first
            if a.name.isEmpty != b.name.isEmpty { return !a.name.isEmpty }
            return (a.lastModified ?? .distantPast, b.name) > (b.lastModified ?? .distantPast, a.name)
        }
    }

    /// The folders a file is grouped by: `My Games/<Game>` (and `<Publisher>/<Game>` style
    /// folders count as their first part), the first folder otherwise, none for a loose file.
    static func groupComponents(_ parts: [String]) -> [String] {
        guard parts.count > 1 else { return [] }
        if parts[0].caseInsensitiveCompare("My Games") == .orderedSame, parts.count > 2 { return Array(parts.prefix(2)) }
        return [parts[0]]
    }
}

// MARK: - Writing settings files

/// Backups of the settings files FineWine changed, kept in the prefix (`.finewine-backups`)
/// rather than next to the file, where a game might read them.
public enum GameFileBackups {
    public static let folderName = ".finewine-backups"
    /// Backups kept for each file; older ones are removed.
    public static let kept = 10

    public struct Backup: Identifiable, Hashable, Sendable {
        public var id: String { url.path }
        public let url: URL
        public let date: Date
        /// 1, or 2, 3, ... for later backups made in the same second.
        let sequence: Int
    }

    static func folder(for file: URL, prefix: URL) -> URL? {
        let base = prefix.standardizedFileURL.path + "/"
        let path = file.standardizedFileURL.path
        guard path.hasPrefix(base) else { return nil }
        return prefix.appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent(String(path.dropFirst(base.count)), isDirectory: true)
    }

    private static let stampFormat = "yyyy-MM-dd'T'HH-mm-ss"

    private static func formatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = stampFormat
        return formatter
    }

    /// The file's backups, newest first.
    public static func backups(of file: URL, prefix: URL) -> [Backup] {
        guard let folder = folder(for: file, prefix: prefix) else { return [] }
        let formatter = formatter()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name in
            let stampLength = stampFormat.count - 2
            guard let date = formatter.date(from: String(name.prefix(stampLength))) else { return nil }
            var sequence = 1
            let rest = name.dropFirst(stampLength)
            if rest.hasPrefix("-") { sequence = Int(rest.dropFirst().prefix { $0.isNumber }) ?? 1 }
            return Backup(url: folder.appendingPathComponent(name), date: date, sequence: sequence)
        }.sorted { ($0.date, $0.sequence) > ($1.date, $1.sequence) }
    }

    /// Copies the file into its backups and lets go of the oldest beyond `kept`.
    @discardableResult
    public static func backUp(_ file: URL, prefix: URL, now: Date = Date()) throws -> URL {
        guard let folder = folder(for: file, prefix: prefix) else {
            throw FineWineError(tr("gamefiles.err_outside", file.path))
        }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = file.pathExtension
        var name = formatter().string(from: now) + (ext.isEmpty ? "" : ".\(ext)")
        var n = 2
        while fm.fileExists(atPath: folder.appendingPathComponent(name).path) {
            name = formatter().string(from: now) + "-\(n)" + (ext.isEmpty ? "" : ".\(ext)")
            n += 1
        }
        let backup = folder.appendingPathComponent(name)
        try fm.copyItem(at: file, to: backup)
        for old in backups(of: file, prefix: prefix).dropFirst(kept) { try? fm.removeItem(at: old.url) }
        return backup
    }

    /// Writes new contents over a file in the prefix, after backing it up. The file keeps its
    /// permissions. Returns the backup.
    @discardableResult
    public static func write(_ data: Data, to file: URL, prefix: URL, now: Date = Date()) throws -> URL {
        let backup = try backUp(file, prefix: prefix, now: now)
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        try data.write(to: file, options: .atomic)
        if let mode = attributes?[.posixPermissions] {
            try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
        }
        return backup
    }

    /// Puts a backup back (the file as it is now is backed up first).
    public static func restore(_ backup: Backup, to file: URL, prefix: URL, now: Date = Date()) throws {
        let data = try Data(contentsOf: backup.url)
        if FileManager.default.fileExists(atPath: file.path) {
            try write(data, to: file, prefix: prefix, now: now)
        } else {
            try data.write(to: file, options: .atomic)
        }
    }
}

// MARK: - Bringing files over from the Mac's Documents

/// Copying what games saved in the Mac's own Documents into a prefix that now keeps its
/// Documents inside it. Copies only: nothing in the Mac's Documents is moved or deleted.
public enum DocumentsCopy {
    public struct Candidate: Identifiable, Hashable, Sendable {
        public var id: String { relativePath }
        /// Its path in Documents, such as `My Games/Tom Clancy's The Division`.
        public let relativePath: String
        public let url: URL
        public let isFolder: Bool
        /// Whether its name matches the prefix's or one of its programs'.
        public let suggested: Bool
    }

    /// The names a prefix's game folders are matched against: the prefix's, its programs' and
    /// their executables'.
    public static func names(for prefix: Prefix) -> [String] {
        [prefix.name] + prefix.metadata.programs.map(\.name)
            + prefix.metadata.programs.map { ($0.windowsPath.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent }
    }

    /// What there is in the Mac's Documents to copy: its folders and files, with the folders
    /// in `My Games` one by one. Ones matching the prefix's name or its programs' come first and
    /// are suggested.
    public static func candidates(in macDocuments: URL, matching names: [String]) -> [Candidate] {
        let fm = FileManager.default
        func entries(_ folder: URL, prefix: String) -> [Candidate] {
            let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                     options: [.skipsHiddenFiles])) ?? []
            return items.compactMap { url in
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isSymbolicLink != true else { return nil }
                let relative = prefix + url.lastPathComponent
                return Candidate(relativePath: relative, url: url, isFolder: values?.isDirectory == true,
                                 suggested: matches(url.lastPathComponent, names))
            }
        }
        var found: [Candidate] = []
        for item in entries(macDocuments, prefix: "") {
            if item.isFolder, item.relativePath.caseInsensitiveCompare("My Games") == .orderedSame {
                found += entries(item.url, prefix: item.relativePath + "/")
            } else {
                found.append(item)
            }
        }
        return found.sorted { ($0.suggested ? 0 : 1, $0.relativePath.lowercased()) < ($1.suggested ? 0 : 1, $1.relativePath.lowercased()) }
    }

    private static let commonWords: Set<String> = ["the", "game", "games", "of", "and", "edition", "online", "launcher",
                                                   "my", "for", "win64", "win32", "x64", "steam", "setup", "data", "a"]

    static func words(_ s: String) -> [String] {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// Whether a folder name looks like one of the names: the same letters, or a shared word
    /// of four letters or more that is not a common one.
    static func matches(_ folderName: String, _ names: [String]) -> Bool {
        let folderWords = words(folderName)
        let folderJoined = folderWords.joined()
        guard folderJoined.count >= 3 else { return false }
        for name in names {
            let nameWords = words(name)
            let joined = nameWords.joined()
            guard joined.count >= 3 else { continue }
            if joined.contains(folderJoined) || folderJoined.contains(joined) { return true }
            let significant = Set(nameWords.filter { $0.count >= 4 && !commonWords.contains($0) })
            if folderWords.contains(where: { significant.contains($0) }) { return true }
        }
        return false
    }

    public struct Result: Equatable, Sendable {
        /// Files copied.
        public var copied = 0
        /// Paths (in Documents) that were already in the prefix and were left as they are there.
        public var skipped: [String] = []

        public init(copied: Int = 0, skipped: [String] = []) {
            self.copied = copied
            self.skipped = skipped
        }
    }

    /// Copies the items (paths relative to `macDocuments`) into `prefixDocuments`, merging into
    /// folders already there. A file already in the prefix is kept, not replaced. Links are
    /// copied as links.
    public static func copy(_ relativePaths: [String], from macDocuments: URL, into prefixDocuments: URL) throws -> Result {
        let fm = FileManager.default
        guard (try? fm.destinationOfSymbolicLink(atPath: prefixDocuments.path)) == nil else {
            throw FineWineError(tr("gamefiles.err_still_linked"))
        }
        var result = Result()
        for relative in relativePaths {
            let source = macDocuments.appendingPathComponent(relative)
            let target = prefixDocuments.appendingPathComponent(relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try merge(source, into: target, relative: relative, result: &result)
        }
        return result
    }

    private static func merge(_ source: URL, into target: URL, relative: String, result: inout Result) throws {
        let fm = FileManager.default
        let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey])
        var targetIsFolder: ObjCBool = false
        let targetExists = fm.fileExists(atPath: target.path, isDirectory: &targetIsFolder)
            || (try? fm.destinationOfSymbolicLink(atPath: target.path)) != nil
        if values.isSymbolicLink == true {
            if targetExists { result.skipped.append(relative); return }
            try fm.createSymbolicLink(atPath: target.path, withDestinationPath: fm.destinationOfSymbolicLink(atPath: source.path))
            return
        }
        if values.isDirectory == true {
            if !targetExists {
                try FolderCopy.copy(source, to: target)
                result.copied += countFiles(in: target)
                return
            }
            guard targetIsFolder.boolValue else { result.skipped.append(relative); return }
            for name in try fm.contentsOfDirectory(atPath: source.path) {
                try merge(source.appendingPathComponent(name), into: target.appendingPathComponent(name),
                          relative: relative + "/" + name, result: &result)
            }
            return
        }
        guard values.isRegularFile == true else { return }
        if targetExists { result.skipped.append(relative); return }
        try fm.copyItem(at: source, to: target)
        result.copied += 1
    }

    private static func countFiles(in folder: URL) -> Int {
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return 0 }
        var n = 0
        for case let url as URL in walk where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { n += 1 }
        return n
    }
}
