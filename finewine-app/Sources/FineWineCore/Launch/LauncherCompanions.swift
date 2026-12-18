import Foundation

/// Publishers' launchers that stay open after the game they started has ended.
///
/// A Steam game from Ubisoft starts Ubisoft Connect, which stays open after the game ends. Steam
/// counts a game as running until everything in its prefix has ended (`runForSteam` waits for
/// Wine's server), so Steam showed the game as running, and its Stop button was the only way
/// out, for as long as the launcher stayed. Once the program Steam started has ended and only
/// these launchers (and Wine's own programs) are left, the prefix is shut down.
///
/// Only the launchers' background parts are listed. A launcher's "game starter" that waits for
/// the game (Ubisoft's UbisoftGameLauncher.exe) is not, so the prefix stays while it waits.
public enum LauncherCompanions {
    /// A launcher program, by file name (lower case), and when the name alone is too common,
    /// a folder its path must contain (lower case, Windows separators).
    struct Entry {
        let name: String
        let folder: String?
    }

    static let entries: [Entry] = [
        // Ubisoft Connect (formerly Uplay).
        Entry(name: "upc.exe", folder: nil),
        Entry(name: "uplaywebcore.exe", folder: nil),
        Entry(name: "uplayservice.exe", folder: nil),
        Entry(name: "ubisoftconnect.exe", folder: nil),
        Entry(name: "uplay.exe", folder: "\\ubisoft game launcher\\"),
        // EA app.
        Entry(name: "eadesktop.exe", folder: nil),
        Entry(name: "eabackgroundservice.exe", folder: nil),
        Entry(name: "eaconnect_microsoft.exe", folder: nil),
        Entry(name: "qtwebengineprocess.exe", folder: "\\electronic arts\\"),
        // Epic Games Launcher.
        Entry(name: "epicgameslauncher.exe", folder: nil),
        Entry(name: "epicwebhelper.exe", folder: nil),
        // Rockstar Games Launcher.
        Entry(name: "rockstarservice.exe", folder: nil),
        Entry(name: "socialclubhelper.exe", folder: nil),
        Entry(name: "launcher.exe", folder: "\\rockstar games\\launcher\\"),
    ]

    /// How long only launchers must be left before the prefix is shut down: time for a
    /// launcher to finish what it does when a game ends (Ubisoft Connect's cloud saves).
    public static let gracePeriod: TimeInterval = 15

    /// The Windows program path at the start of a Wine process's command line (Wine shows a
    /// program's Windows command line to `ps`), lower case with Windows separators. `nil` for a
    /// Mac process (Wine's server, FineWine's helpers), whose command starts with "/".
    static func windowsProgram(inCommand command: String) -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        let isDrivePath = lower.count > 2 && lower[lower.index(after: lower.startIndex)] == ":"
            && lower.first.map { $0.isLetter } == true
        guard isDrivePath || lower.hasPrefix("\\\\") else { return nil }
        // A path may contain spaces: it ends at its ".exe".
        guard let range = lower.range(of: ".exe") else { return lower.replacingOccurrences(of: "/", with: "\\") }
        return String(lower[..<range.upperBound]).replacingOccurrences(of: "/", with: "\\")
    }

    /// Whether a program (as `windowsProgram` gives it) is Wine's own: everything in the
    /// Windows folder (services, explorer, the device and plug-and-play hosts, lsass).
    static func isWineSystemProgram(_ path: String) -> Bool {
        path.dropFirst(2).hasPrefix("\\windows\\")
    }

    /// Whether a program is a launcher in `entries`.
    static func isCompanion(_ path: String) -> Bool {
        let name = path.split(separator: "\\").last.map(String.init) ?? path
        return entries.contains { entry in
            entry.name == name && (entry.folder.map { path.contains($0) } ?? true)
        }
    }

    /// The launchers left, by file name, when the prefix's programs (the command lines of its
    /// processes) are only launchers and Wine's own programs, with at least one launcher. Empty
    /// otherwise: a game, or anything else, is still running, or nothing but Wine is.
    public static func onlyCompanionsLeft(commands: [String]) -> [String] {
        var launchers: [String] = []
        for command in commands {
            guard let program = windowsProgram(inCommand: command) else { continue }
            if isWineSystemProgram(program) { continue }
            guard isCompanion(program) else { return [] }
            let name = program.split(separator: "\\").last.map(String.init) ?? program
            if !launchers.contains(name) { launchers.append(name) }
        }
        return launchers
    }

    /// The command lines of the prefix's processes right now.
    public static func systemCommands(prefixDirectory: URL) -> [String] {
        let pids = PrefixProcesses.systemPIDs(prefixDirectory: prefixDirectory)
        guard !pids.isEmpty else { return [] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-ww", "-o", "command=", "-p", pids.map(String.init).joined(separator: ",")]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    }
}
