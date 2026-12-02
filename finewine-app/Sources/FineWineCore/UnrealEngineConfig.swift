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

extension UnrealEngineConfig {
    /// Removes `name` from `[SystemSettings]` when its value is `value` (what FineWine wrote),
    /// and nothing else. A value the player or the game changed is left alone.
    public static func removing(_ text: String, name: String, ifValue value: String) -> String {
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        var lines = text.components(separatedBy: newline)
        guard let start = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(section) == .orderedSame
        }) else { return text }
        var i = start + 1
        while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("[") {
            if key(of: lines[i])?.caseInsensitiveCompare(name) == .orderedSame,
               let eq = lines[i].firstIndex(of: "="),
               lines[i][lines[i].index(after: eq)...].trimmingCharacters(in: .whitespaces) == value {
                lines.remove(at: i)
                continue
            }
            i += 1
        }
        return lines.joined(separator: newline)
    }

    /// The Engine.ini files of an Unreal Engine project in the prefix: `Windows` (Unreal
    /// Engine 5) and `WindowsNoEditor` (4), whichever exist, or both when the game has not run.
    public static func engineIniFiles(project: String, inPrefix directory: URL,
                                      fileManager: FileManager = .default) -> [URL] {
        let users = directory.appendingPathComponent("drive_c/users", isDirectory: true)
        let names = ((try? fileManager.contentsOfDirectory(atPath: users.path)) ?? [])
            .filter { $0.lowercased() != "public" && !$0.hasPrefix(".") }.sorted()
        var out: [URL] = []
        for name in names {
            let config = users.appendingPathComponent(name, isDirectory: true)
                .appendingPathComponent("AppData/Local/\(project)/Saved/Config", isDirectory: true)
            let existing = ["Windows", "WindowsNoEditor"].filter {
                fileManager.fileExists(atPath: config.appendingPathComponent($0).path)
            }
            for folder in existing.isEmpty ? ["Windows", "WindowsNoEditor"] : existing {
                out.append(config.appendingPathComponent("\(folder)/Engine.ini"))
            }
        }
        return out
    }

    /// Sets and removes values in the project's Engine.ini files. Returns the files changed.
    @discardableResult
    public static func edit(project: String, inPrefix directory: URL,
                            set values: [(name: String, value: String)],
                            removeIfFineWines removals: [(name: String, value: String)],
                            fileManager: FileManager = .default) -> [URL] {
        var changed: [URL] = []
        for file in engineIniFiles(project: project, inPrefix: directory, fileManager: fileManager) {
            let exists = fileManager.fileExists(atPath: file.path)
            // Nothing to take away from a file that is not there, and nothing to make it for.
            if !exists && values.isEmpty { continue }
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            var new = old
            for r in removals { new = removing(new, name: r.name, ifValue: r.value) }
            if !values.isEmpty { new = updated(new, with: values) }
            guard new != old else { continue }
            do {
                try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try new.write(to: file, atomically: true, encoding: .utf8)
                changed.append(file)
            } catch { continue }
        }
        return changed
    }
}

/// Finds the Unreal Engine project a program belongs to, from its files: a packaged game's
/// `<Project>/Binaries/Win64/<Project>-Win64-Shipping.exe`, or the small start-up program
/// beside the `<Project>` folder (`MGSDelta.exe` next to `MGSDelta/Binaries/Win64`).
public enum UnrealEngineProject {
    static let suffixes = ["-Win64-Shipping", "-Win64-Test", "-Win64-DebugGame", "-WinGDK-Shipping"]

    public static func name(forProgramAt exe: URL, fileManager: FileManager = .default) -> String? {
        let stem = exe.deletingPathExtension().lastPathComponent
        for suffix in suffixes where stem.hasSuffix(suffix) {
            let project = String(stem.dropLast(suffix.count))
            let folder = exe.deletingLastPathComponent()
            // .../<Project>/Binaries/Win64/<exe>
            if folder.deletingLastPathComponent().lastPathComponent.lowercased() == "binaries", !project.isEmpty {
                return project
            }
        }
        let binaries = exe.deletingLastPathComponent().appendingPathComponent("\(stem)/Binaries/Win64", isDirectory: true)
        if let files = try? fileManager.contentsOfDirectory(atPath: binaries.path),
           files.contains(where: { name in suffixes.contains { name.lowercased().hasPrefix((stem + $0).lowercased()) } }) {
            return stem
        }
        return nil
    }

    /// The executables of the project that draw: the shipping program the start-up program
    /// starts, for caches kept by executable name.
    public static func drawingExecutables(forProgramAt exe: URL, fileManager: FileManager = .default) -> [String] {
        guard let project = name(forProgramAt: exe, fileManager: fileManager) else { return [] }
        let stem = exe.deletingPathExtension().lastPathComponent
        let folder = stem == project
            ? exe.deletingLastPathComponent().appendingPathComponent("\(project)/Binaries/Win64", isDirectory: true)
            : exe.deletingLastPathComponent()
        let files = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.filter { name in suffixes.contains { name.lowercased() == (project + $0 + ".exe").lowercased() } }.sorted()
    }
}

/// This Mac's processors, for settings chosen to fit it.
public enum HostMachine {
    static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0, value > 0 else { return nil }
        return Int(value)
    }

    /// Performance cores (all cores on a Mac without efficiency cores).
    public static var performanceCores: Int {
        sysctlInt("hw.perflevel0.physicalcpu") ?? sysctlInt("hw.physicalcpu") ?? ProcessInfo.processInfo.activeProcessorCount
    }
}
