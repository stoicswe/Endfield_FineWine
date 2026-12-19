import AppKit
import Foundation

/// Which compatibility tool Steam starts a game with: the game's entry in the
/// `CompatToolMapping` block of Steam's `config/config.vdf`, which Steam's own
/// Properties → Compatibility writes. FineWine changes only that entry, and only while Steam is
/// closed: a running Steam rewrites the whole file from memory, and would put the old tool back.
public struct SteamToolChoice: Sendable {
    public enum Failure: LocalizedError, Equatable {
        case steamRunning
        /// Steam has no tool list yet: no game has had a tool chosen in Steam itself.
        case noToolList
        /// The file is not laid out as FineWine expects, so it is left alone.
        case unreadable
        case badName
        /// A prefix would be renamed to a name that is taken; nothing was changed.
        case prefixInTheWay

        public var errorDescription: String? {
            switch self {
            case .steamRunning: tr("steam.choice_err_running")
            case .prefixInTheWay: tr("steam.choice_err_prefix_in_the_way")
            case .noToolList: tr("steam.choice_err_no_list")
            case .unreadable, .badName: tr("steam.choice_err_unreadable")
            }
        }
    }

    public let client: SteamClient
    let isSteamRunning: @Sendable () -> Bool

    public init(client: SteamClient, isSteamRunning: @escaping @Sendable () -> Bool = SteamToolChoice.steamIsRunning) {
        self.client = client
        self.isSteamRunning = isSteamRunning
    }

    public static let steamBundleID = "com.valvesoftware.steam"

    @Sendable public static func steamIsRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: steamBundleID).isEmpty
    }

    public var configFile: URL { client.root.appendingPathComponent("config/config.vdf") }
    /// The file as it was before FineWine last changed it.
    public var backupFile: URL { client.root.appendingPathComponent("config/config.vdf.finewine-backup") }

    /// The tool the game is set to, or nil for Steam's default.
    public func tool(for appID: String) -> String? {
        guard let text = try? String(contentsOf: configFile, encoding: .utf8) else { return nil }
        return Self.tool(for: appID, in: text)
    }

    /// Sets the game to `tool` (nil: Steam's default). Keeps the file as it was in `backupFile`
    /// and checks the result; nothing is written when the game already has that tool.
    /// Switching to or from FineWine also swaps the game's prefix in Steam's compatdata (see
    /// `prefixMoves`), so that each side keeps its own and nothing is deleted.
    public func set(_ tool: String?, for appID: String) throws {
        guard !isSteamRunning() else { throw Failure.steamRunning }
        guard let text = try? String(contentsOf: configFile, encoding: .utf8) else { throw Failure.unreadable }
        let changed = try Self.choosing(tool, for: appID, in: text)
        guard changed != text else { return }
        let moves = try prefixMoves(for: appID, from: Self.tool(for: appID, in: text), to: tool)
        try Data(text.utf8).write(to: backupFile, options: .atomic)
        try Data(changed.utf8).write(to: configFile, options: .atomic)
        let written = try? String(contentsOf: configFile, encoding: .utf8)
        if written.map({ Self.tool(for: appID, in: $0) }) != .some(tool) {
            try? Data(text.utf8).write(to: configFile, options: .atomic)
            throw Failure.unreadable
        }
        var done: [(from: URL, to: URL)] = []
        do {
            for move in moves {
                try FileManager.default.moveItem(at: move.from, to: move.to)
                done.append(move)
            }
        } catch {
            for move in done.reversed() { try? FileManager.default.moveItem(at: move.to, to: move.from) }
            try? Data(text.utf8).write(to: configFile, options: .atomic)
            throw error
        }
    }

    // MARK: The game's prefix in Steam's compatdata

    /// Another tool's prefix, kept aside while FineWine has the game.
    public static let otherToolsPrefix = "pfx.before-finewine"
    /// FineWine's, kept aside while another tool has the game.
    public static let fineWinesPrefix = "pfx.finewine"

    /// Steam's folder for the game's Windows files, in the library the game is installed in.
    public func compatData(for appID: String) -> URL {
        let library = client.libraries.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("appmanifest_\(appID).acf").path)
        } ?? client.root.appendingPathComponent("steamapps")
        return library.appendingPathComponent("compatdata/\(appID)", isDirectory: true)
    }

    /// A whole Wine prefix, made by another tool: FineWine's own holds only links to its prefix
    /// (`SteamAutoCloud`), and FineWine refuses to start a game over a whole one.
    static func isWholePrefix(_ pfx: URL) -> Bool {
        ["system.reg", "user.reg"].contains { FileManager.default.fileExists(atPath: pfx.appendingPathComponent($0).path) }
    }

    /// Whether choosing `tool` sets another tool's prefix aside (to say so before doing it).
    public func setsAsideOtherPrefix(for appID: String, to tool: String?) -> Bool {
        tool == SteamTool.name && self.tool(for: appID) != SteamTool.name
            && Self.isWholePrefix(compatData(for: appID).appendingPathComponent("pfx"))
    }

    /// The renames that go with a switch between FineWine and another tool: the leaving side's
    /// prefix is set aside and the arriving side's comes back. Between two other tools nothing
    /// moves (NotProton's tools share one prefix). Throws before anything moves when a name is taken.
    func prefixMoves(for appID: String, from current: String?, to tool: String?) throws -> [(from: URL, to: URL)] {
        let toFineWine = tool == SteamTool.name, fromFineWine = current == SteamTool.name
        guard toFineWine != fromFineWine else { return [] }
        let fm = FileManager.default
        let compat = compatData(for: appID)
        let pfx = compat.appendingPathComponent("pfx")
        let leaving = compat.appendingPathComponent(toFineWine ? Self.otherToolsPrefix : Self.fineWinesPrefix)
        let arriving = compat.appendingPathComponent(toFineWine ? Self.fineWinesPrefix : Self.otherToolsPrefix)
        var moves: [(from: URL, to: URL)] = []
        var pfxTaken = fm.fileExists(atPath: pfx.path)
        // Only a prefix of the leaving side's kind is set aside: a whole one when FineWine
        // arrives, FineWine's (not whole) when it leaves.
        if pfxTaken, Self.isWholePrefix(pfx) == toFineWine {
            guard !fm.fileExists(atPath: leaving.path) else { throw Failure.prefixInTheWay }
            moves.append((pfx, leaving))
            pfxTaken = false
        }
        if fm.fileExists(atPath: arriving.path) {
            guard !pfxTaken else { throw Failure.prefixInTheWay }
            moves.append((arriving, pfx))
        }
        return moves
    }

    // MARK: The file's text

    public static func tool(for appID: String, in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let list = try? toolList(in: lines), let entry = entry(appID, in: lines, list: list),
              let line = entry.nameLine else { return nil }
        return quoted(lines[line])?.value
    }

    /// `text` with the game set to `tool` (nil: its entry removed) and every other byte as it was.
    public static func choosing(_ tool: String?, for appID: String, in text: String) throws -> String {
        guard !appID.isEmpty, appID.allSatisfy(\.isASCII), appID.allSatisfy(\.isNumber) else { throw Failure.badName }
        if let tool {
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
            guard !tool.isEmpty, tool.unicodeScalars.allSatisfy(allowed.contains) else { throw Failure.badName }
        }
        var lines = text.components(separatedBy: "\n")
        let list = try toolList(in: lines)
        if let entry = entry(appID, in: lines, list: list) {
            guard let line = entry.nameLine else { throw Failure.unreadable }
            var parts = lines[line].components(separatedBy: "\"")
            guard let tool else {
                lines.removeSubrange(entry.start...entry.end)
                return lines.joined(separator: "\n")
            }
            parts[3] = tool
            lines[line] = parts.joined(separator: "\"")
        } else if let tool {
            let inner = list.indent + "\t"
            lines.insert(contentsOf: ["\(inner)\"\(appID)\"", "\(inner){", "\(inner)\t\"name\"\t\t\"\(tool)\"",
                                      "\(inner)\t\"config\"\t\t\"\"", "\(inner)\t\"priority\"\t\t\"250\"", "\(inner)}"],
                         at: list.close)
        }
        return lines.joined(separator: "\n")
    }

    private struct List { var indent: String; var open: Int; var close: Int }
    private struct Entry { var start: Int; var end: Int; var nameLine: Int? }

    /// The one `CompatToolMapping` block: its indent and the lines of its braces.
    private static func toolList(in lines: [String]) throws -> List {
        let heads = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces) == "\"CompatToolMapping\"" }
        guard let head = heads.first else { throw Failure.noToolList }
        guard heads.count == 1 else { throw Failure.unreadable }
        let indent = String(lines[head].prefix { $0 == "\t" || $0 == " " })
        guard head + 1 < lines.count, lines[head + 1] == indent + "{" else { throw Failure.unreadable }
        var depth = 0
        for index in (head + 1)..<lines.count {
            switch lines[index].trimmingCharacters(in: .whitespaces) {
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 {
                    guard lines[index] == indent + "}" else { throw Failure.unreadable }
                    return List(indent: indent, open: head + 1, close: index)
                }
            default: break
            }
        }
        throw Failure.unreadable
    }

    private static func entry(_ appID: String, in lines: [String], list: List) -> Entry? {
        var depth = 0
        var start: Int?
        var nameLine: Int?
        for index in (list.open + 1)..<list.close {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            switch trimmed {
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0, let start { return Entry(start: start, end: index, nameLine: nameLine) }
            default:
                if depth == 0 { start = trimmed == "\"\(appID)\"" ? index : nil; nameLine = nil }
                if depth == 1, start != nil, quoted(lines[index])?.key == "name" { nameLine = index }
            }
        }
        return nil
    }

    /// A `"key"  "value"` line.
    private static func quoted(_ line: String) -> (key: String, value: String)? {
        let parts = line.components(separatedBy: "\"")
        guard parts.count == 5, parts[0].trimmingCharacters(in: .whitespaces).isEmpty,
              parts[2].trimmingCharacters(in: .whitespaces).isEmpty, parts[4].isEmpty else { return nil }
        return (parts[1], parts[3])
    }
}

extension SteamClient {
    public struct InstalledGame: Equatable, Sendable {
        public var appID: String
        public var name: String
    }

    /// Steam's own runtime pieces, which are installed like games but are not games.
    static let notGames: Set<String> = ["228980"]

    /// Steam's `steamapps` folders: this one and the others in `libraryfolders.vdf`.
    public var libraries: [URL] {
        var libraries = [root.appendingPathComponent("steamapps")]
        if let text = try? String(contentsOf: root.appendingPathComponent("steamapps/libraryfolders.vdf"), encoding: .utf8) {
            for line in text.components(separatedBy: "\n") {
                let parts = line.components(separatedBy: "\"")
                guard parts.count >= 5, parts[1] == "path", !parts[3].isEmpty else { continue }
                let library = URL(fileURLWithPath: parts[3].replacingOccurrences(of: "\\\\", with: "\\"))
                    .appendingPathComponent("steamapps")
                if !libraries.contains(where: { $0.standardizedFileURL == library.standardizedFileURL }) { libraries.append(library) }
            }
        }
        return libraries
    }

    /// A game's picture from Steam's library cache, for its tile on Home: the portrait cover
    /// (in a folder of its own in newer Steam), else the small icon named by its hash.
    public func artwork(appID: String) -> URL? {
        let folder = root.appendingPathComponent("appcache/librarycache/\(appID)", isDirectory: true)
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
        for cover in ["library_600x900.jpg", "library_capsule.jpg"] {
            if let found = files.filter({ $0.lastPathComponent == cover }).min(by: { $0.pathComponents.count < $1.pathComponents.count }) { return found }
        }
        return files.first {
            $0.pathExtension == "jpg" && $0.deletingLastPathComponent().lastPathComponent == appID
                && !$0.lastPathComponent.hasPrefix("library_") && $0.lastPathComponent != "header.jpg"
        }
    }

    /// The games in Steam's libraries, by name.
    public func installedGames() -> [InstalledGame] {
        let fm = FileManager.default
        var games: [String: InstalledGame] = [:]
        for library in libraries {
            for file in (try? fm.contentsOfDirectory(atPath: library.path)) ?? []
            where file.hasPrefix("appmanifest_") && file.hasSuffix(".acf") {
                guard let text = try? String(contentsOf: library.appendingPathComponent(file), encoding: .utf8),
                      let appID = Self.value(of: "appid", inACF: text), !appID.isEmpty, appID.allSatisfy(\.isNumber),
                      !Self.notGames.contains(appID),
                      let name = Self.value(of: "name", inACF: text), !name.isEmpty else { continue }
                games[appID] = InstalledGame(appID: appID, name: name)
            }
        }
        return games.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public struct CompatTool: Equatable, Sendable {
        /// The name Steam keeps in a game's entry.
        public var name: String
        /// The name Steam shows in Properties → Compatibility.
        public var displayName: String
    }

    /// The tools in Steam's tools folder, as Steam lists them.
    public var compatibilityTools: [CompatTool] {
        let fm = FileManager.default
        var tools: [CompatTool] = []
        for folder in ((try? fm.contentsOfDirectory(atPath: toolsDirectory.path)) ?? []).sorted() {
            let file = toolsDirectory.appendingPathComponent(folder).appendingPathComponent("compatibilitytool.vdf")
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            // "compat_tools" { "<name>" { … } }
            guard let list = lines.firstIndex(of: "\"compat_tools\""), list + 3 < lines.count, lines[list + 1] == "{",
                  lines[list + 3] == "{" else { continue }
            let parts = lines[list + 2].components(separatedBy: "\"")
            guard parts.count == 3, parts[0].isEmpty, parts[2].isEmpty, !parts[1].isEmpty else { continue }
            let display = Self.value(of: "display_name", inACF: text) ?? parts[1]
            tools.append(CompatTool(name: parts[1], displayName: display.isEmpty ? parts[1] : display))
        }
        return tools.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }
}
