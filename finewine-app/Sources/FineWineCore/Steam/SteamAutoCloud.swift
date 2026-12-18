import Foundation
import Darwin

/// Steam and Wine use the same directories. Keep the real data in the prefix so snapshots
/// include it and removing Steam's compatdata doesn't remove the only copy of a save.
struct SteamAutoCloud {
    private static let roots: [GameFileRoot] = [.localLow, .local, .roaming, .documents, .savedGames]
    // Proton's migrate_user_paths. Steam may populate these before Wine first starts.
    private static let aliases: [(path: String, root: GameFileRoot, target: String)] = [
        ("Local Settings/Application Data", .local, "../AppData/Local"),
        ("Application Data", .roaming, "./AppData/Roaming"),
        ("My Documents", .documents, "./Documents"),
    ]
    private static let binding = ".finewine-steam-compat"
    private static let fm = FileManager.default
    private let compat: URL
    private let user: URL
    private var steam: URL { compat.appendingPathComponent("pfx/drive_c/users/steamuser") }

    private struct Link {
        let path: URL
        let target: String
        let directory: URL
    }

    private var steamLinks: [Link] {
        let modern = Self.roots.map { root in
            let directory = user.appendingPathComponent(root.relativePath)
            return Link(path: steam.appendingPathComponent(root.relativePath), target: directory.path, directory: directory)
        }
        return modern + aliases(in: steam)
    }

    private func aliases(in profile: URL) -> [Link] {
        Self.aliases.map { alias in
            Link(path: profile.appendingPathComponent(alias.path), target: alias.target,
                 directory: user.appendingPathComponent(alias.root.relativePath))
        }
    }

    static func prepare(for run: SteamRun, in prefix: Prefix, log: (@Sendable (String) -> Void)? = nil) throws {
        guard run.verb == .waitForExitAndRun, !SteamRun.isSteamHelper(run.executable, installPath: run.installPath),
              prefix.metadata.steamAppID == run.appID, let path = run.environment["STEAM_COMPAT_DATA_PATH"],
              let layout = try layout(path: path, prefix: prefix) else { return }
        try layout.install(in: prefix, log: log)
    }

    private static func layout(path: String, prefix: Prefix) throws -> Self? {
        guard path.hasPrefix("/"), let appID = prefix.metadata.steamAppID, !appID.isEmpty, appID.allSatisfy(\.isNumber) else { return nil }
        let compat = URL(fileURLWithPath: path, isDirectory: true).standardized
        guard compat.lastPathComponent == appID, compat.deletingLastPathComponent().lastPathComponent == "compatdata" else { return nil }
        let users = prefix.directory.appendingPathComponent("drive_c/users")
        guard try directory(users, under: prefix.directory), let user = GameFiles.userFolder(in: prefix.directory),
              user.lastPathComponent.caseInsensitiveCompare("Default") != .orderedSame,
              try directory(user, under: prefix.directory) else { throw conflict(users, compat) }
        return Self(compat: compat, user: user)
    }

    private func install(in prefix: Prefix, log: (@Sendable (String) -> Void)?) throws {
        try Self.ensureDirectory(compat.deletingLastPathComponent())
        try Self.ensureDirectory(compat)
        try withLock { try installLinks(in: prefix, log: log) }
    }

    private func withLock(_ body: () throws -> Void) throws {
        let lock = open(compat.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard lock >= 0 else { throw Self.systemError() }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw Self.systemError() }
        try body()
    }

    private func installLinks(in prefix: Prefix, log: (@Sendable (String) -> Void)?) throws {
        let fm = Self.fm
        // Never take ownership of a full prefix managed by another compatibility tool.
        try Self.directory(compat.appendingPathComponent("pfx"), under: compat, create: true)
        for registry in ["system.reg", "user.reg"] {
            let file = compat.appendingPathComponent("pfx/" + registry)
            guard try Self.kind(file) == nil else { throw Self.conflict(file, user) }
        }

        let binding = prefix.directory.appendingPathComponent(Self.binding)
        let bound = try Self.boundPath(in: prefix)
        if let old = bound, old != compat.path {
            // A library move can leave a second live library behind. Never hand it the same saves.
            if let prior = try Self.layout(path: old, prefix: prefix), try !prior.ownedLinks().isEmpty {
                throw Self.conflict(prior.steam, steam)
            }
        }
        var pending: [(link: Link, root: URL, existing: Bool)] = []
        var imports = Imports()
        for root in Self.roots {
            try Self.directory(user.appendingPathComponent(root.relativePath), under: prefix.directory, create: true)
        }
        for (root, links) in [(compat, steamLinks), (prefix.directory, aliases(in: user))] {
            for link in links {
                try Self.directory(link.path.deletingLastPathComponent(), under: root, create: true)
                switch try Self.kind(link.path) {
                case S_IFLNK:
                    let target = try fm.destinationOfSymbolicLink(atPath: link.path.path)
                    guard target == link.target || (link.target.hasPrefix("./") && target == String(link.target.dropFirst(2))) else {
                        throw Self.conflict(link.path, link.directory)
                    }
                case S_IFDIR:
                    try imports.collect(from: link.path, into: link.directory)
                    pending.append((link, root, true))
                case nil: pending.append((link, root, false))
                default: throw Self.conflict(link.path, link.directory)
                }
            }
        }
        // Check every spelling for conflicts before importing even one file. An interrupted
        // import is repeatable: originals stay in place and equal files are skipped.
        try imports.install()
        if bound != compat.path {
            try Data(compat.path.utf8).write(to: binding, options: .atomic)
        }
        for (link, root, existing) in pending {
            if !existing {
                try fm.createSymbolicLink(atPath: link.path.path, withDestinationPath: link.target)
            } else {
                // Swap on the source volume. Keep the previous directory outside the profile.
                guard try Self.kind(link.path) == S_IFDIR else { throw Self.conflict(link.path, link.directory) }
                let backup = root.appendingPathComponent(".finewine-backup-\(UUID().uuidString)")
                try fm.createSymbolicLink(atPath: backup.path, withDestinationPath: link.target)
                guard renamex_np(backup.path, link.path.path, UInt32(RENAME_SWAP)) == 0 else {
                    let error = Self.systemError()
                    unlink(backup.path)
                    throw error
                }
                log?("Steam Auto-Cloud: kept \(link.path.path) at \(backup.path)")
            }
        }
        log?("Steam Auto-Cloud: \(steam.path) shares save folders with \(user.path)")
    }

    /// A one-time import, not a list of files to keep in sync. Compare old and modern
    /// names against one another as well as against any files already in the prefix.
    private struct Imports {
        var files: [String: (source: URL, target: URL)] = [:]
        var directories: [String: URL] = [:]

        mutating func collect(from source: URL, into destination: URL) throws {
            for name in try fm.contentsOfDirectory(atPath: source.path) {
                let from = source.appendingPathComponent(name, isDirectory: false)
                let to = destination.appendingPathComponent(name, isDirectory: false)
                let key = to.path.lowercased()
                let existing = try kind(to)
                switch try kind(from) {
                case S_IFDIR:
                    guard files[key] == nil, existing == nil || existing == S_IFDIR else { throw conflict(from, to) }
                    if let other = directories[key], other.path != to.path { throw conflict(from, other) }
                    if existing == nil { directories[key] = to }
                    try collect(from: from, into: to)
                case S_IFREG:
                    guard directories[key] == nil, existing == nil || existing == S_IFREG else { throw conflict(from, to) }
                    if let other = files[key], other.target.path != to.path { throw conflict(from, other.source) }
                    if let other = existing == nil ? files[key]?.source : to {
                        guard fm.contentsEqual(atPath: from.path, andPath: other.path) else { throw conflict(from, other) }
                    } else {
                        files[key] = (from, to)
                    }
                default: throw conflict(from, to)
                }
            }
        }

        func install() throws {
            for directory in directories.values.sorted(by: { $0.path < $1.path }) {
                try ensureDirectory(directory)
            }
            for (source, target) in files.values {
                let temporary = target.deletingLastPathComponent().appendingPathComponent(".finewine-\(UUID().uuidString)")
                defer { unlink(temporary.path) }
                try fm.copyItem(at: source, to: temporary)
                guard try kind(temporary) == S_IFREG, fm.contentsEqual(atPath: source.path, andPath: temporary.path),
                      renamex_np(temporary.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
                    throw conflict(source, target)
                }
            }
        }
    }

    // The binding remembers only where the links live. A move or deletion may change
    // links to this exact prefix, never links to a duplicate or another tool's files.
    private static func boundPath(in prefix: Prefix) throws -> String? {
        let file = prefix.directory.appendingPathComponent(binding)
        guard let type = try kind(file) else { return nil }
        guard type == S_IFREG else { throw FineWineError(tr("error.path_unreadable", file.path)) }
        return try String(contentsOf: file, encoding: .utf8)
    }

    // Steam still uses today's library when an older snapshot is restored. Preserve the
    // binding before the swap, and never point live links through a snapshot's Mac folders.
    static func prepareRestore(over prefix: Prefix, staging: URL) throws {
        guard prefix.isSteamPrefix, let path = try boundPath(in: prefix),
              let layout = try layout(path: path, prefix: prefix) else { return }
        let profile = staging.appendingPathComponent("drive_c/users/\(layout.user.lastPathComponent)")
        for root in roots {
            try directory(profile.appendingPathComponent(root.relativePath), under: staging, create: true)
        }
        try Data(path.utf8).write(to: staging.appendingPathComponent(binding), options: .atomic)
    }

    private func ownedLinks() throws -> [Link] {
        guard try Self.directory(steam, under: compat) else { return [] }
        var owned: [Link] = []
        for link in steamLinks {
            guard try Self.directory(link.path.deletingLastPathComponent(), under: compat),
                  try Self.kind(link.path) == S_IFLNK,
                  try Self.fm.destinationOfSymbolicLink(atPath: link.path.path) == link.target else { continue }
            owned.append(link)
        }
        let destinations = Set(owned.filter { $0.target.hasPrefix("/") }.map(\.directory))
        return owned.filter { destinations.contains($0.directory) }
    }

    /// Keep the old links until the move succeeds. An unplugged Steam library must not
    /// prevent a prefix from being removed, and a different tool's links aren't ours.
    static func withRelocatedLinks(of prefix: Prefix, to newDirectory: URL?, perform: () throws -> Void) throws {
        guard prefix.isSteamPrefix, let path = try boundPath(in: prefix),
              let layout = try layout(path: path, prefix: prefix), try kind(layout.compat) != nil else { return try perform() }
        try layout.withLock {
            try layout.relocate(from: prefix.directory, to: newDirectory, perform: perform)
        }
    }

    private func relocate(from oldDirectory: URL, to newDirectory: URL?, perform: () throws -> Void) throws {
        let fm = Self.fm
        let links = try ownedLinks()
        var changed: [(path: URL, original: URL)] = []
        do {
            for link in links {
                let original = compat.appendingPathComponent(".finewine-link-\(UUID().uuidString)")
                if let newDirectory {
                    guard link.target.hasPrefix("/") else { continue }
                    let target = newDirectory.path + link.target.dropFirst(oldDirectory.path.count)
                    try fm.createSymbolicLink(atPath: original.path, withDestinationPath: target)
                    guard renamex_np(original.path, link.path.path, UInt32(RENAME_SWAP)) == 0 else {
                        let error = Self.systemError()
                        unlink(original.path)
                        throw error
                    }
                } else {
                    try fm.moveItem(at: link.path, to: original)
                }
                changed.append((link.path, original))
            }
            try perform()
        } catch {
            for (path, original) in changed.reversed() {
                guard rename(original.path, path.path) == 0 else { throw Self.systemError() }
            }
            throw error
        }
        for item in changed { unlink(item.original.path) }
    }

    private static func conflict(_ a: URL, _ b: URL) -> FineWineError {
        FineWineError(tr("steam.err_cloud_conflict", a.path, b.path))
    }

    private static func systemError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    private static func kind(_ url: URL) throws -> mode_t? {
        var info = stat()
        if lstat(url.path, &info) == 0 { return info.st_mode & S_IFMT }
        if errno == ENOENT { return nil }
        throw systemError()
    }

    private static func ensureDirectory(_ url: URL) throws {
        if try kind(url) == nil { try fm.createDirectory(at: url, withIntermediateDirectories: false) }
        guard try kind(url) == S_IFDIR else { throw FineWineError(tr("error.path_unreadable", url.path)) }
    }

    /// Check each component, including broken links. Documents may point at the Mac's own.
    @discardableResult
    private static func directory(_ url: URL, under root: URL, create: Bool = false) throws -> Bool {
        guard url.path.hasPrefix(root.path + "/"), let type = try kind(root) else { return false }
        guard type == S_IFDIR else { throw FineWineError(tr("error.path_unreadable", root.path)) }
        var current = root
        for name in url.path.dropFirst(root.path.count + 1).split(separator: "/") {
            current.appendPathComponent(String(name), isDirectory: false)
            if !create, try kind(current) == nil { return false }
            try ensureDirectory(current)
        }
        return true
    }
}
