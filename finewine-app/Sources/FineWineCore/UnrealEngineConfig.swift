import Foundation

/// Console variables for one Unreal Engine game, set in the `[SystemSettings]` section of its
/// user `Engine.ini` (`drive_c/users/<user>/AppData/Local/<project>/Saved/Config/Windows/`),
/// which the engine reads at start-up and keeps when it writes the file back.
public struct UnrealEngineSettings: Equatable, Sendable {
    /// The game's project name: the folder under `AppData/Local` (`MGSDelta`).
    public var project: String
    /// Console variable names and values, in the order they are written.
    public var systemSettings: [(name: String, value: String)]

    public init(project: String, systemSettings: [(String, String)]) {
        self.project = project
        self.systemSettings = systemSettings.map { (name: $0.0, value: $0.1) }
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.project == b.project && a.systemSettings.map(\.name) == b.systemSettings.map(\.name)
            && a.systemSettings.map(\.value) == b.systemSettings.map(\.value)
    }
}

public enum UnrealEngineConfig {
    static let section = "[SystemSettings]"

    /// The user `Engine.ini` files the settings go into: one for each Windows user of the
    /// prefix (normally one), whether or not the game has made the file yet.
    public static func engineIniFiles(for settings: UnrealEngineSettings, inPrefix directory: URL,
                                      fileManager: FileManager = .default) -> [URL] {
        let users = directory.appendingPathComponent("drive_c/users", isDirectory: true)
        let names = ((try? fileManager.contentsOfDirectory(atPath: users.path)) ?? [])
            .filter { $0.lowercased() != "public" && !$0.hasPrefix(".") }.sorted()
        return names.map {
            users.appendingPathComponent($0, isDirectory: true)
                .appendingPathComponent("AppData/Local/\(settings.project)/Saved/Config/Windows/Engine.ini")
        }
    }

    /// Writes the settings into every user `Engine.ini` of the prefix. Returns the files changed.
    @discardableResult
    public static func apply(_ settings: UnrealEngineSettings, inPrefix directory: URL,
                             fileManager: FileManager = .default) -> [URL] {
        var changed: [URL] = []
        for file in engineIniFiles(for: settings, inPrefix: directory, fileManager: fileManager) {
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            let new = updated(old, with: settings.systemSettings)
            guard new != old else { continue }
            do {
                try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try new.write(to: file, atomically: true, encoding: .utf8)
                changed.append(file)
            } catch { continue }
        }
        return changed
    }

    /// The text of an ini file with each `name=value` set in `[SystemSettings]`: an existing line
    /// for the name there is replaced, a missing one added at the end of the section, and a
    /// missing section added at the end of the file. Everything else is left as it was,
    /// line endings included.
    public static func updated(_ text: String, with values: [(name: String, value: String)]) -> String {
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        var lines = text.isEmpty ? [] : text.components(separatedBy: newline)
        // A file that ends with a newline splits into a last empty element; keep it last.
        let endedWithNewline = lines.last == ""
        if endedWithNewline { lines.removeLast() }

        var start = lines.firstIndex { $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(section) == .orderedSame }
        if start == nil {
            if let last = lines.last, !last.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("") }
            lines.append(section)
            start = lines.count - 1
        }
        for (name, value) in values {
            let begin = start! + 1
            var end = lines.count
            for i in begin..<lines.count where lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("[") { end = i; break }
            let wanted = "\(name)=\(value)"
            if let i = (begin..<end).first(where: { key(of: lines[$0])?.caseInsensitiveCompare(name) == .orderedSame }) {
                lines[i] = wanted
            } else {
                // After the section's last non-empty line.
                var at = end
                while at > begin, lines[at - 1].trimmingCharacters(in: .whitespaces).isEmpty { at -= 1 }
                lines.insert(wanted, at: at)
            }
        }
        return lines.joined(separator: newline) + newline
    }

    static func key(of line: String) -> String? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let name = line[..<eq].trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name.hasPrefix(";") ? nil : name
    }
}
