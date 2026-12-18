import Foundation

/// The Mac folders a prefix's Windows user folders can be linked to that macOS privacy (TCC)
/// guards: a program may use them only when the app that started it has been allowed to.
///
/// Wine links a prefix's Documents and Downloads (and, before FineWine kept the desktop inside
/// the prefix, Desktop) to the Mac's own. The permission belongs to the app that started Wine:
/// FineWine for a program started from FineWine, Steam for a game Steam starts. Without it,
/// macOS lets a program create new files there but refuses opening existing ones and listing
/// folders (EPERM, checked 2026-12-04), so a game writes its saves, settings or shader
/// database and never finds them again. Runtime patch 0118 reports such refusals to
/// `<prefix>/.finewine-privacy-refused`, and posts `MacFolderAccess.refusedNotification`.
public enum ProtectedMacFolder: String, Codable, CaseIterable, Identifiable, Sendable {
    case documents, desktop, downloads

    public var id: String { rawValue }

    /// The folder's name in the home folder, and in a prefix's `drive_c/users/<name>`.
    public var folderName: String {
        switch self {
        case .documents: return "Documents"
        case .desktop: return "Desktop"
        case .downloads: return "Downloads"
        }
    }

    public var displayName: String { tr("macfolder.\(rawValue)") }

    public func macURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(folderName, isDirectory: true)
    }

    /// The folder a path is in, after following links; nil for a path in none of them.
    public static func containing(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ProtectedMacFolder? {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let homePath = home.resolvingSymlinksInPath().standardizedFileURL.path
        return allCases.first { folder in
            let base = homePath + "/" + folder.folderName
            return path == base || path.hasPrefix(base + "/")
        }
    }
}

public enum MacFolderAccess {
    /// The Darwin notification runtime patch 0118 posts after a refusal.
    public static let refusedNotification = "finewine.privacy-refused"
    /// The file in a prefix the runtime writes refused paths into, one per line.
    public static let refusedFileName = ".finewine-privacy-refused"
    /// Files & Folders in System Settings (macOS 13 and later).
    public static let privacySettingsURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_FilesAndFolders")!

    public enum Access: Equatable, Sendable {
        /// This app may list the folder.
        case allowed
        /// macOS refused (the user said Don't Allow, or turned it off in System Settings).
        case refused
        /// There is no such folder on this Mac.
        case missing
    }

    /// Whether this app may use a folder. The first time, macOS asks the user (showing the
    /// reason from Info.plist) and this waits for the answer: call it off the main thread.
    public static func access(to folder: URL) -> Access {
        guard let dir = opendir(folder.path) else {
            switch errno {
            case EPERM, EACCES: return .refused
            default: return .missing
            }
        }
        closedir(dir)
        return .allowed
    }

    /// The Windows user folders in a prefix that are links into a protected Mac folder, for
    /// every Windows user the prefix has.
    public static func linkedFolders(in prefix: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [ProtectedMacFolder] {
        var found: [ProtectedMacFolder] = []
        for folder in ProtectedMacFolder.allCases where userFolders(folder, in: prefix).contains(where: { link in
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return false }
            return ProtectedMacFolder.containing(URL(fileURLWithPath: target, relativeTo: link.deletingLastPathComponent()), home: home) == folder
        }) {
            found.append(folder)
        }
        return found
    }

    /// `drive_c/users/<user>/<Folder>` for each Windows user (not Public).
    static func userFolders(_ folder: ProtectedMacFolder, in prefix: URL) -> [URL] {
        let users = prefix.appendingPathComponent("drive_c/users", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: users.path)) ?? []
        return names.filter { $0 != "Public" && !$0.hasPrefix(".") }.sorted()
            .map { users.appendingPathComponent($0, isDirectory: true).appendingPathComponent(folder.folderName) }
    }

    /// Gives the prefix a folder of its own in place of the link to the Mac's folder. Wine only
    /// links a user folder that does not exist, so it stays. Nothing in the Mac folder is
    /// touched. Returns whether anything changed.
    @discardableResult
    public static func keepInPrefix(_ folder: ProtectedMacFolder, prefix: URL) -> Bool {
        let fm = FileManager.default
        var changed = false
        for link in userFolders(folder, in: prefix) where (try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil {
            guard (try? fm.removeItem(at: link)) != nil else { continue }
            try? fm.createDirectory(at: link, withIntermediateDirectories: false)
            changed = true
        }
        return changed
    }

    /// Links the prefix's folder to the Mac's again. A folder of the prefix's own that has files
    /// in it is left as it is and named in the error: those files would otherwise be hidden.
    public static func linkToMac(_ folder: ProtectedMacFolder, prefix: URL,
                                 home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let fm = FileManager.default
        for path in userFolders(folder, in: prefix) {
            if (try? fm.destinationOfSymbolicLink(atPath: path.path)) != nil { continue }
            if fm.fileExists(atPath: path.path) {
                let inside = ((try? fm.contentsOfDirectory(atPath: path.path)) ?? []).filter { $0 != ".DS_Store" }
                guard inside.isEmpty else {
                    throw FineWineError(tr("macfolder.err_not_empty", folder.displayName, path.path))
                }
                try fm.removeItem(at: path)
            }
            try fm.createSymbolicLink(at: path, withDestinationURL: folder.macURL(home: home))
        }
    }

    /// The refusals the runtime reported for a prefix since the last call, as the protected
    /// folders they were in (other paths, such as drives, are returned as nil folders), and
    /// clears them.
    public static func takeRefusals(in prefix: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Refusal] {
        let file = prefix.appendingPathComponent(refusedFileName)
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        try? FileManager.default.removeItem(at: file)
        var seen = Set<String>()
        return text.split(separator: "\n").compactMap { line in
            let path = String(line)
            guard !path.isEmpty, seen.insert(path).inserted else { return nil }
            let url = URL(fileURLWithPath: path)
            return Refusal(path: url.resolvingSymlinksInPath().path, folder: ProtectedMacFolder.containing(url, home: home))
        }
    }

    public struct Refusal: Equatable, Sendable {
        /// The refused path on the Mac, links followed.
        public var path: String
        /// The protected folder it is in; nil for a drive or anything else.
        public var folder: ProtectedMacFolder?
    }
}
