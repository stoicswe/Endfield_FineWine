import Foundation
import CryptoKit

// Starting Windows games from the Mac Steam client with FineWine's runtime.
//
// The Mac Steam client only offers "compatibility tools" once NotProton or Bridgeplay has
// switched that on (they patch the client; FineWine does not). A tool is a folder in Steam's
// `compatibilitytools.d` with two descriptions and a `run` script. FineWine's tool sits beside
// theirs: its script starts FineWine itself with `--steam-run`, which finds or makes the
// game's prefix and starts the game through the runtime's bridge to Steam
// (runtime-extras/steam-bridge, runtime patch 0042).

/// The Mac Steam client's own folder.
public struct SteamClient: Equatable, Sendable {
    public var root: URL
    /// The user's Application Support folder, where the tools that switch Steam Play on live.
    public var applicationSupport: URL

    public init(root: URL, applicationSupport: URL) {
        self.root = root
        self.applicationSupport = applicationSupport
    }

    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> SteamClient {
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        return SteamClient(root: support.appendingPathComponent("Steam", isDirectory: true), applicationSupport: support)
    }

    public var isInstalled: Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent("steamapps").path) }
    public var toolsDirectory: URL { root.appendingPathComponent("compatibilitytools.d", isDirectory: true) }

    /// The apps that switch Steam Play on in the Mac client, as far as their traces show:
    /// their support folder, or a tool of theirs in Steam's tools folder.
    public var steamPlayEnablers: [String] {
        let fm = FileManager.default
        let tools = (try? fm.contentsOfDirectory(atPath: toolsDirectory.path)) ?? []
        var found: [String] = []
        if fm.fileExists(atPath: applicationSupport.appendingPathComponent("notproton").path)
            || tools.contains(where: { $0.hasPrefix("notproton") }) { found.append("NotProton") }
        if fm.fileExists(atPath: applicationSupport.appendingPathComponent("Bridgeplay").path)
            || fm.fileExists(atPath: applicationSupport.appendingPathComponent("bridgeplay").path)
            || tools.contains(where: { $0.hasPrefix("bridgeplay") }) { found.append("Bridgeplay") }
        return found
    }

    /// Folders where another tool keeps Valve's Windows client files, to copy them from.
    public var valveFileSources: [URL] {
        ["notproton/bridge", "Bridgeplay/bridge", "bridgeplay/bridge"].map { applicationSupport.appendingPathComponent($0) }
    }

    /// A game's name from its `appmanifest_<id>.acf`, looked for beside the game's folder
    /// (`…/steamapps/common/<game>`) and in the client's own library.
    public func appName(appID: String, installPath: URL?) -> String? {
        var libraries = [root.appendingPathComponent("steamapps")]
        if let installPath { libraries.insert(installPath.deletingLastPathComponent().deletingLastPathComponent(), at: 0) }
        for library in libraries {
            let manifest = library.appendingPathComponent("appmanifest_\(appID).acf")
            guard let text = try? String(contentsOf: manifest, encoding: .utf8) else { continue }
            if let name = Self.value(of: "name", inACF: text), !name.isEmpty { return name }
        }
        return nil
    }

    /// The language Steam's own window is shown in, as Steam names it ("english", "schinese"),
    /// from its `registry.vdf`; nil when Steam has not written one.
    public var uiLanguage: String? {
        guard let text = try? String(contentsOf: root.appendingPathComponent("registry.vdf"), encoding: .utf8),
              let value = Self.value(of: "language", inACF: text), !value.isEmpty else { return nil }
        return value.lowercased()
    }

    /// Steam's language names (its API codes) and the language codes they are, most exact first:
    /// every language Steam offers, so that a language FineWine gets strings for later is used
    /// without changing this.
    public static let languageCodes: [String: [String]] = [
        "arabic": ["ar"], "bulgarian": ["bg"], "schinese": ["zh-Hans"], "tchinese": ["zh-Hant"],
        "czech": ["cs"], "danish": ["da"], "dutch": ["nl"], "english": ["en"], "finnish": ["fi"],
        "french": ["fr"], "german": ["de"], "greek": ["el"], "hungarian": ["hu"], "indonesian": ["id"],
        "italian": ["it"], "japanese": ["ja"], "koreana": ["ko"], "korean": ["ko"], "norwegian": ["nb", "no"],
        "polish": ["pl"], "portuguese": ["pt-PT", "pt"], "brazilian": ["pt-BR", "pt"], "romanian": ["ro"],
        "russian": ["ru"], "spanish": ["es"], "latam": ["es-419", "es"], "swedish": ["sv"], "thai": ["th"],
        "turkish": ["tr"], "ukrainian": ["uk"], "vietnamese": ["vi"],
    ]

    /// The language FineWine's text in Steam is written in: Steam's own when FineWine has strings
    /// for it, else `fallback` (FineWine's language). `hasStrings` is replaced in tests.
    public func textLanguage(fallback: String,
                             hasStrings: (String) -> Bool = LanguageManager.hasStrings(for:)) -> String {
        guard let steam = uiLanguage, let codes = Self.languageCodes[steam] else { return fallback }
        return codes.first(where: hasStrings) ?? fallback
    }

    /// A game set to run with a compatibility tool whose Steam launch options start with
    /// `NAME=value` or `env`. Steam on a Mac does not pass launch options through a shell, so it would
    /// try to run `NAME=value` as the program: "Failed to start process: OS Error 260". (NotProton
    /// makes that form work for its own tools only, and its settings page writes it; a game
    /// switched from one of those tools to another keeps the options.)
    public struct LaunchOptionProblem: Equatable, Sendable {
        public var appID: String
        public var name: String
        public var options: String
    }

    /// The games mapped to `tool` whose launch options Steam cannot start. Read from Steam's
    /// own settings files; nothing is changed.
    public func launchOptionProblems(forTool tool: String) -> [LaunchOptionProblem] {
        guard let config = try? String(contentsOf: root.appendingPathComponent("config/config.vdf"), encoding: .utf8) else { return [] }
        let mapped = Set(Self.blocks(in: config).filter { Self.value(of: "name", inACF: $0.body) == tool }.map(\.key))
        guard !mapped.isEmpty else { return [] }
        return launchOptions(of: mapped).compactMap { appID, value -> LaunchOptionProblem? in
            guard Self.steamCannotStart(value) else { return nil }
            return LaunchOptionProblem(appID: appID, name: appName(appID: appID, installPath: nil) ?? appID, options: value)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The problem one game's launch options would have once it runs with FineWine, whatever
    /// tool it uses now: checked before switching it, so the switch is not made to fail.
    public func launchOptionProblem(appID: String) -> LaunchOptionProblem? {
        guard let value = launchOptions(of: [appID])[appID], Self.steamCannotStart(value) else { return nil }
        return LaunchOptionProblem(appID: appID, name: appName(appID: appID, installPath: nil) ?? appID, options: value)
    }

    private func launchOptions(of appIDs: Set<String>) -> [String: String] {
        var options: [String: String] = [:]
        let users = (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("userdata"), includingPropertiesForKeys: nil)) ?? []
        for user in users {
            guard let text = try? String(contentsOf: user.appendingPathComponent("config/localconfig.vdf"), encoding: .utf8) else { continue }
            for block in Self.blocks(in: text) where appIDs.contains(block.key) {
                if let value = Self.value(of: "LaunchOptions", inACF: block.body), !value.isEmpty { options[block.key] = value }
            }
        }
        return options
    }

    /// Whether Steam, which runs launch options without a shell, would take a word that is not a
    /// program as the program: an environment assignment (`NAME=value …`) or `env …` (measured
    /// 2026-12-19: both end in "OS Error 260").
    static func steamCannotStart(_ options: String) -> Bool {
        guard let first = options.split(whereSeparator: { $0 == " " || $0 == "\t" }).first else { return false }
        if first == "env" { return true }
        guard let equals = first.firstIndex(of: "="), equals != first.startIndex else { return false }
        let name = first[first.startIndex..<equals]
        guard let head = name.first, head == "_" || head.isLetter else { return false }
        return name.allSatisfy { $0 == "_" || $0.isLetter || $0.isNumber }
    }

    /// Every `"<number>" { … }` block in a file of Valve's text format, at any depth, with the
    /// lines directly inside it (not those of blocks inside it).
    static func blocks(in text: String) -> [(key: String, body: String)] {
        var found: [(String, String)] = []
        var stack: [(key: String?, lines: [String])] = []
        var pending: String?
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "{" {
                stack.append((pending.flatMap { $0.allSatisfy(\.isNumber) && !$0.isEmpty ? $0 : nil }, []))
                pending = nil
            } else if trimmed == "}" {
                if let top = stack.popLast(), let key = top.key { found.append((key, top.lines.joined(separator: "\n"))) }
                pending = nil
            } else {
                let parts = trimmed.components(separatedBy: "\"")
                // a lone "name" opens a block on the next line; "key" "value" is a value
                if parts.count == 3, parts[0].isEmpty, parts[2].isEmpty { pending = parts[1] } else { pending = nil }
                if !stack.isEmpty { stack[stack.count - 1].lines.append(line) }
            }
        }
        return found
    }

    /// The value of a top-level `"key"  "value"` line in Valve's text format.
    static func value(of key: String, inACF text: String) -> String? {
        for line in text.components(separatedBy: .newlines) {
            let parts = line.components(separatedBy: "\"")
            // "key" <tabs> "value"  →  ["", key, tabs, value, ""]
            if parts.count >= 5, parts[1].caseInsensitiveCompare(key) == .orderedSame,
               parts[2].trimmingCharacters(in: .whitespaces).isEmpty {
                return parts[3].replacingOccurrences(of: "\\\\", with: "\\")
            }
        }
        return nil
    }
}

/// FineWine's compatibility tool in Steam's tools folder.
public struct SteamTool: Sendable {
    /// The folder's name is the tool's name. Not one of the names NotProton or Bridgeplay
    /// treat as theirs (they remove folders starting "notproton" or "bridgeplay-proton" that
    /// they did not list), and with "proton" in it: Steam maps Steam Cloud's Windows folders
    /// only for a tool so named.
    public static let name = "finewine-proton"
    public static let displayName = "FineWine"
    /// The file that marks the folder as made by FineWine and says which app it starts.
    static let markerFile = "finewine-app"

    public let client: SteamClient
    public init(client: SteamClient) { self.client = client }

    public var directory: URL { client.toolsDirectory.appendingPathComponent(Self.name, isDirectory: true) }
    public var isInstalled: Bool { FileManager.default.fileExists(atPath: directory.appendingPathComponent("run").path) }

    /// The FineWine.app the installed tool starts.
    public var appPath: String? {
        (try? String(contentsOf: directory.appendingPathComponent(Self.markerFile), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let manifest = "\"manifest\"\n{\n  \"version\" \"2\"\n  \"commandline\" \"/run %verb%\"\n}\n"

    static var declaration: String {
        """
        "compatibilitytools"
        {
          "compat_tools"
          {
            "\(name)"
            {
              "install_path" "."
              "display_name" "\(displayName)"
              "from_oslist" "windows"
              "to_oslist" "macos"
            }
          }
        }

        """
    }

    /// The script Steam runs. It only hands over to FineWine, which does the work
    /// (`SteamRun`): the app it was installed from, or FineWine wherever else it is.
    static func runScript(app: URL) -> String {
        let quoted = "'" + app.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        #!/bin/sh
        # FineWine's Steam compatibility tool. Made by FineWine; remove it from FineWine's settings.
        case "$1" in
          getcompatpath) printf '%s\\n' "$STEAM_COMPAT_DATA_PATH"; exit 0 ;;
        esac
        for app in \(quoted) "/Applications/FineWine.app" "$HOME/Applications/FineWine.app"; do
          if [ -x "$app/Contents/MacOS/FineWine" ]; then
            exec "$app/Contents/MacOS/FineWine" --steam-run "$@"
          fi
        done
        /usr/bin/osascript -e 'display alert "FineWine was not found" message "This Steam tool starts games with FineWine, which is no longer where it was. Open FineWine and install the Steam tool again from its settings."' >/dev/null 2>&1
        exit 1

        """
    }

    /// Writes the tool (again). Steam reads its tools folder when it starts, so a running
    /// Steam shows the tool after it is restarted.
    public func install(app: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(Self.declaration.utf8).write(to: directory.appendingPathComponent("compatibilitytool.vdf"), options: .atomic)
        try Data(Self.manifest.utf8).write(to: directory.appendingPathComponent("toolmanifest.vdf"), options: .atomic)
        let run = directory.appendingPathComponent("run")
        try Data(Self.runScript(app: app).utf8).write(to: run, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run.path)
        try Data((app.path + "\n").utf8).write(to: directory.appendingPathComponent(Self.markerFile), options: .atomic)
    }

    /// Removes the tool: only the files FineWine wrote, and the folder if nothing else is in it.
    public func remove() throws {
        let fm = FileManager.default
        for file in ["compatibilitytool.vdf", "toolmanifest.vdf", "run", Self.markerFile] {
            let url = directory.appendingPathComponent(file)
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        }
        if let left = try? fm.contentsOfDirectory(atPath: directory.path), left.isEmpty {
            try fm.removeItem(at: directory)
        }
    }
}

/// Valve's own Windows client files, which a game's `steam_api64.dll` loads from the Steam
/// folder in the prefix. They are Valve's: FineWine does not ship them. They are copied from
/// another tool's folder when one has exactly these files, or downloaded from Valve's servers,
/// and checked against the hashes below either way.
public struct ValveClientFiles: Sendable {
    public struct File: Equatable, Sendable {
        public var name: String
        public var package: String
        public var pathInPackage: String
        public var sha256: String
    }
    public struct Package: Equatable, Sendable {
        public var id: String
        public var fileName: String
        public var sha256: String
    }

    /// Valve's servers for client packages, tried in order.
    public static let servers = ["https://client-update.akamai.steamstatic.com",
                                 "https://steamcdn-a.akamaihd.net/client",
                                 "https://media.steampowered.com/client"]
    public static let packages = [
        Package(id: "linux", fileName: "bins_misc_ubuntu12.zip.3f92810725ee673827371a0470cd4f8c7ea8cfae",
                sha256: "026b984726c728bbf81ae3ba16623bcd96e2bf837a859c235acf0ee279d940fd"),
        Package(id: "win64", fileName: "bins_win64.zip.36f5d9202e79ab2aa3e3c5902e84bbd799d31fc0",
                sha256: "93f5b6bea0267fd85dc8cc823fdab5c5fb55d7f3a1deab0598acefef0e133bce"),
    ]
    public static let files = [
        File(name: "steamclient64.dll", package: "linux", pathInPackage: "steamclient64.dll",
             sha256: "caba4826aa3501039d095aee1843a6bfb270fb43a3ab4455b2d6733223579fee"),
        File(name: "steamclient.dll", package: "linux", pathInPackage: "legacycompat/steamclient.dll",
             sha256: "e9e961c914a418b6a3c597822bdc920bdea62c842ff42de23dc306331da563f8"),
        File(name: "tier0_s64.dll", package: "win64", pathInPackage: "tier0_s64.dll",
             sha256: "30f7bb8d9b86006852493c26124ba253bd9e7ffd40a8b3c7254f86a9032c3be3"),
        File(name: "vstdlib_s64.dll", package: "win64", pathInPackage: "vstdlib_s64.dll",
             sha256: "99efb4c2ad47f90c803b5ee0bd6424916b28facb9fa2568845b1b1f58a36062a"),
    ]

    public let directory: URL
    public var files: [File] = ValveClientFiles.files
    public var packages: [Package] = ValveClientFiles.packages
    /// Fetches a URL into a file. Replaced in tests.
    public var download: @Sendable (URL, URL) throws -> Void = ValveClientFiles.systemDownload

    public init(directory: URL) { self.directory = directory }

    public static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The files that are missing or are not the ones named above.
    public func missing() -> [File] {
        files.filter { Self.sha256(of: directory.appendingPathComponent($0.name)) != $0.sha256 }
    }
    public var isComplete: Bool { missing().isEmpty }

    /// Copies whichever missing files another tool already has, when they are exactly these.
    /// Returns how many were copied.
    @discardableResult
    public func adopt(from folders: [URL]) throws -> Int {
        let fm = FileManager.default
        var copied = 0
        for file in missing() {
            for folder in folders {
                let source = folder.appendingPathComponent(file.name)
                guard Self.sha256(of: source) == file.sha256 else { continue }
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                let target = directory.appendingPathComponent(file.name)
                try? fm.removeItem(at: target)
                try fm.copyItem(at: source, to: target)
                copied += 1
                break
            }
        }
        return copied
    }

    /// Downloads the packages that hold the missing files from Valve, checks them, and takes
    /// the files out. `progress` is told what is being fetched.
    public func fetch(progress: (@Sendable (String) -> Void)? = nil) throws {
        let fm = FileManager.default
        let needed = missing()
        guard !needed.isEmpty else { return }
        let work = directory.appendingPathComponent(".fetch-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        for package in packages where needed.contains(where: { $0.package == package.id }) {
            progress?(package.fileName)
            let archive = work.appendingPathComponent(package.id + ".zip")
            var lastError: Error = FineWineError(tr("steam.err_valve_download", package.fileName))
            var fetched = false
            for server in Self.servers {
                guard let url = URL(string: server + "/" + package.fileName) else { continue }
                do {
                    try? fm.removeItem(at: archive)
                    try download(url, archive)
                    guard Self.sha256(of: archive) == package.sha256 else {
                        lastError = FineWineError(tr("steam.err_valve_checksum", package.fileName))
                        continue
                    }
                    fetched = true
                    break
                } catch { lastError = error }
            }
            guard fetched else { throw lastError }

            for file in needed where file.package == package.id {
                let unzip = Process()
                unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
                unzip.arguments = ["-q", "-o", archive.path, file.pathInPackage, "-d", work.appendingPathComponent(package.id).path]
                unzip.standardOutput = FileHandle.nullDevice
                unzip.standardError = FileHandle.nullDevice
                try unzip.run()
                unzip.waitUntilExit()
                let extracted = work.appendingPathComponent(package.id).appendingPathComponent(file.pathInPackage)
                guard Self.sha256(of: extracted) == file.sha256 else {
                    throw FineWineError(tr("steam.err_valve_checksum", file.name))
                }
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                let target = directory.appendingPathComponent(file.name)
                try? fm.removeItem(at: target)
                try fm.moveItem(at: extracted, to: target)
            }
        }
    }

    /// Makes sure the files are there: from another tool's copy if it has them, else from Valve.
    public func ensure(adoptingFrom folders: [URL], progress: (@Sendable (String) -> Void)? = nil) throws {
        if isComplete { return }
        try adopt(from: folders)
        if isComplete { return }
        try fetch(progress: progress)
    }

    public static func systemDownload(_ url: URL, to file: URL) throws {
        let done = DispatchSemaphore(value: 0)
        let result = LockedBox<Result<Void, Error>>(.failure(FineWineError(tr("error.download_unfinished"))))
        let task = URLSession.shared.downloadTask(with: url) { location, response, error in
            defer { done.signal() }
            if let error { result.set(.failure(error)); return }
            guard let location, (response as? HTTPURLResponse)?.statusCode == 200 else {
                result.set(.failure(FineWineError(tr("error.download_status", (response as? HTTPURLResponse)?.statusCode ?? 0, url.lastPathComponent))))
                return
            }
            do {
                try? FileManager.default.removeItem(at: file)
                try FileManager.default.moveItem(at: location, to: file)
                result.set(.success(()))
            } catch { result.set(.failure(error)) }
        }
        task.resume()
        done.wait()
        try result.get().get()
    }
}

final class LockedBox<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    func set(_ new: Value) { lock.lock(); value = new; lock.unlock() }
    func get() -> Value { lock.lock(); defer { lock.unlock() }; return value }
    func update(_ body: (inout Value) -> Void) { lock.lock(); body(&value); lock.unlock() }
}

extension WineRuntime {
    /// The runtime's bridge to the Mac's Steam (`scripts/build-steam-bridge.sh`), if it has one.
    public var steamBridge: URL? {
        let folder = root.appendingPathComponent("lib/steam-bridge", isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.appendingPathComponent("wine/lsteamclient.dll").path),
              fm.fileExists(atPath: folder.appendingPathComponent("wine/lsteamclient.so").path),
              fm.fileExists(atPath: folder.appendingPathComponent("steam/steam.exe").path) else { return nil }
        return folder
    }
}

extension FineWinePaths {
    /// What FineWine keeps for Steam: Valve's Windows client files.
    public var steam: URL { root.appendingPathComponent("Steam", isDirectory: true) }
    public var valveClientFiles: URL { steam.appendingPathComponent("valve", isDirectory: true) }
}

/// One launch asked for by Steam: `run <verb> <program> [arguments…]`, with what Steam says
/// about the game in the environment.
public struct SteamRun: Equatable, Sendable {
    public enum Verb: String, Sendable { case run, waitForExitAndRun = "waitforexitandrun" }

    public var verb: Verb
    public var appID: String
    public var executable: URL
    public var arguments: [String]
    public var installPath: URL?
    public var environment: [String: String]
    /// FineWine settings Steam passed for this launch (`SteamGameSettings`), by name.
    public var settingValues: [(name: String, value: String)] = []
    /// The folder Steam started the tool in, which the program runs in too (as under Proton).
    /// Steam names some files relative to it: the install-script evaluator gets
    /// `legacycompat\evaluatorscript_<appid>.vdf`, relative to the client's MacOS folder, so
    /// started in its own folder (`MacOS/legacycompat`) it found no script and every game's
    /// install steps (DirectX, the PlayStation PC SDK runtime, …) failed with exit code 1.
    public var startDirectory: URL?

    public static func == (a: SteamRun, b: SteamRun) -> Bool {
        a.verb == b.verb && a.appID == b.appID && a.executable == b.executable && a.arguments == b.arguments
            && a.installPath == b.installPath && a.environment == b.environment
            && a.settingValues.map { "\($0.name)=\($0.value)" } == b.settingValues.map { "\($0.name)=\($0.value)" }
            && a.startDirectory == b.startDirectory
    }

    /// The switch the loader looks for before it sends Steam's client library to the bridge.
    public static let bridgeVariable = "FINEWINE_STEAM_BRIDGE"
    /// The name lsteamclient reads the overlay helper's path from (NotProton's port, unchanged).
    public static let overlayShimVariable = "NOTPROTON_OVERLAY_SHIM"
    public static let steamFolderInPrefix = "drive_c/Program Files (x86)/Steam"
    public static let helperWindowsPath = #"C:\Program Files (x86)\Steam\steam.exe"#

    /// Reads a launch from the tool's arguments. `nil` for a verb that starts nothing.
    public static func parse(arguments: [String], environment: [String: String],
                             startDirectory: URL? = nil) throws -> SteamRun? {
        guard let first = arguments.first, let verb = Verb(rawValue: first) else { return nil }
        guard arguments.count >= 2 else { throw FineWineError(tr("steam.err_no_program")) }
        guard let appID = [environment["SteamAppId"], environment["STEAM_COMPAT_APP_ID"], environment["SteamGameId"]]
            .compactMap({ $0 }).first(where: { !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else {
            throw FineWineError(tr("steam.err_no_app_id"))
        }
        // FINEWINE_* settings, from `env NAME=value %command%` or after `%command%`; those
        // words are not the game's.
        let settings = SteamGameSettings.collect(environment: environment, arguments: Array(arguments.dropFirst(2)))
        return SteamRun(verb: verb, appID: appID, executable: URL(fileURLWithPath: arguments[1]),
                        arguments: settings.arguments,
                        installPath: environment["STEAM_COMPAT_INSTALL_PATH"].map { URL(fileURLWithPath: $0, isDirectory: true) },
                        environment: environment, settingValues: settings.values,
                        startDirectory: startDirectory)
    }

    /// Where the program runs: the folder Steam started the tool in, or the program's own
    /// folder when that is unknown or the file system's root (not a folder Steam chose).
    public var workingDirectory: URL {
        if let startDirectory, startDirectory.standardizedFileURL.path != "/" { return startDirectory }
        return executable.deletingLastPathComponent()
    }

    /// The variables Steam sets for a game that have to reach it: who and what is running,
    /// where the Mac client is, and the overlay's libraries.
    public var steamEnvironment: [String: String] {
        environment.filter { name, _ in
            name.hasPrefix("Steam") || name.hasPrefix("STEAM") || name.hasPrefix("ENABLE_VK_LAYER_VALVE")
        }
    }

    /// Whether what Steam asked to run is one of Steam's own helpers rather than the game:
    /// the install-script evaluator Steam runs before each start (`legacycompat/iscriptevaluator.exe`
    /// in the client), or a shared redistributable installer. Those run in the game's prefix
    /// but are not listed in it: listed under the game's name, they were a second entry that
    /// started nothing anyone could see.
    public static func isSteamHelper(_ executable: URL, installPath: URL?) -> Bool {
        let components = executable.standardizedFileURL.pathComponents.map { $0.lowercased() }
        if components.last == "iscriptevaluator.exe" || components.contains("legacycompat") { return true }
        if components.contains("_commonredist") || components.contains("steamworks shared") { return true }
        if let installPath {
            // As written, or with links resolved: Steam may name either form.
            // (A path that does not exist yet keeps /var where an existing one becomes /private/var.)
            func plain(_ url: URL) -> String {
                let path = url.path.lowercased()
                return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
            }
            func inside(_ exe: URL, _ folder: URL) -> Bool {
                let base = plain(folder)
                return plain(exe).hasPrefix(base.hasSuffix("/") ? base : base + "/")
            }
            let exe = executable.standardizedFileURL, folder = installPath.standardizedFileURL
            if !inside(exe, folder), !inside(exe.resolvingSymlinksInPath(), folder.resolvingSymlinksInPath()) { return true }
        }
        return false
    }

    /// Whether the program a Steam prefix lists is one of Steam's helpers (`isSteamHelper`),
    /// for entries listed before helpers were left out.
    static func isListedSteamHelper(_ program: Program, inPrefix prefix: URL) -> Bool {
        guard let exe = WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix) else { return false }
        return isSteamHelper(exe, installPath: nil)
    }

    /// The link that has the Mac Steam client start a game, which then comes back to FineWine
    /// through the Steam tool with Steam's bridge in place.
    public static func steamLaunchURL(appID: String) -> URL? {
        guard !appID.isEmpty, appID.allSatisfy(\.isNumber) else { return nil }
        return URL(string: "steam://rungameid/\(appID)")
    }

    /// A prefix name for the game that the store accepts and that is free.
    static func prefixName(for game: String?, appID: String, taken: [String]) -> String {
        let cleaned = (game ?? "").components(separatedBy: CharacterSet(charactersIn: "/:\\\n\r")).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        let base = cleaned.isEmpty ? "Steam \(appID)" : cleaned
        let isTaken = { (name: String) in taken.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
        if !isTaken(base) { return base }
        if !isTaken(base + " (Steam)") { return base + " (Steam)" }
        var n = 2
        while isTaken("\(base) (Steam \(n))") { n += 1 }
        return "\(base) (Steam \(n))"
    }
}

extension PrefixService {
    /// The prefix a Steam game runs in, if it has been started before.
    public func steamPrefix(appID: String) -> Prefix? {
        prefixes.list().first { $0.metadata.steamAppID == appID }
    }

    /// The runtime new Steam prefixes get: the first usable one that has the bridge.
    public func steamRuntime() -> WineRuntime? {
        runtimes.list().first { $0.problems().isEmpty && $0.steamBridge != nil }
    }

    /// Finds the game's prefix or makes one, named after the game, and lists the game in it.
    public func prepareSteamPrefix(for run: SteamRun, client: SteamClient,
                                   progress: (@Sendable (String) -> Void)? = nil) throws -> (prefix: Prefix, program: Program) {
        var prefix: Prefix
        if let existing = steamPrefix(appID: run.appID) {
            prefix = existing
        } else {
            guard let runtime = steamRuntime() else { throw FineWineError(tr("steam.err_no_runtime")) }
            let game = client.appName(appID: run.appID, installPath: run.installPath)
            let name = SteamRun.prefixName(for: game, appID: run.appID, taken: prefixes.list().map(\.name))
            prefix = try createPrefix(name: name, runtime: runtime, progress: progress)
            prefix.metadata.steamAppID = run.appID
            try prefixes.save(prefix)
        }
        prefix = try removeSteamHelperPrograms(from: prefix)
        let windowsPath = WindowsPath.windowsPath(for: run.executable, inPrefix: prefix.directory)
        // Steam's own helpers run in the prefix but are not listed in it.
        if SteamRun.isSteamHelper(run.executable, installPath: run.installPath) {
            return (prefix, Program(name: run.executable.deletingPathExtension().lastPathComponent, windowsPath: windowsPath))
        }
        if let program = prefix.metadata.programs.first(where: {
            $0.windowsPath.caseInsensitiveCompare(windowsPath) == .orderedSame }) {
            return (prefix, program)
        }
        let name = client.appName(appID: run.appID, installPath: run.installPath)
            ?? run.executable.deletingPathExtension().lastPathComponent
        let program = Program(name: name, windowsPath: windowsPath)
        prefix = try addProgram(program, to: prefix)
        return (prefix, prefix.metadata.programs.first { $0.id == program.id } ?? program)
    }

    /// Takes Steam's helpers out of a Steam prefix's list, with their shortcut apps: FineWine
    /// before this listed each one under the game's name. Changes nothing in other prefixes.
    @discardableResult
    public func removeSteamHelperPrograms(from prefix: Prefix) throws -> Prefix {
        guard prefix.isSteamPrefix else { return prefix }
        let helpers = prefix.metadata.programs.filter { SteamRun.isListedSteamHelper($0, inPrefix: prefix.directory) }
        guard !helpers.isEmpty else { return prefix }
        var updated = prefix
        for helper in helpers { updated = try removeProgram(id: helper.id, from: updated) }
        return updated
    }

    /// How FineWine starts a program of a Steam prefix: through the Mac Steam client, which
    /// hands the game back to the Steam tool with its bridge (a game started any other way has
    /// no Steam to talk to). `nil` for a program that is not the prefix's game.
    /// On a runner, the game as Windows sees it (under `SteamVM.guestGameFolder`) is the game too.
    public func steamLaunchURL(for program: Program, in prefix: Prefix) -> URL? {
        if prefix.isSteamPrefix, let appID = prefix.metadata.steamAppID,
           program.windowsPath.lowercased().hasPrefix(SteamVM.guestGameFolder(appID: appID).lowercased() + "\\") {
            return SteamRun.steamLaunchURL(appID: appID)
        }
        guard prefix.isSteamPrefix, let appID = prefix.metadata.steamAppID,
              !SteamRun.isListedSteamHelper(program, inPrefix: prefix.directory),
              let exe = WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory),
              exe.standardizedFileURL.pathComponents.contains(where: { $0.lowercased() == "steamapps" }) else { return nil }
        return SteamRun.steamLaunchURL(appID: appID)
    }

    /// Puts what the game needs to find Steam into the prefix's Steam folder: the bridge's
    /// Windows half (Wine only loads it from a file) with the helper, and Valve's client files.
    public func stageSteamBridge(from runtime: WineRuntime, valve: ValveClientFiles, in prefix: Prefix) throws {
        guard let bridge = runtime.steamBridge else { throw FineWineError(tr("steam.err_no_runtime")) }
        let fm = FileManager.default
        let folder = prefix.directory.appendingPathComponent(SteamRun.steamFolderInPrefix, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let sources = ((try? fm.contentsOfDirectory(at: bridge.appendingPathComponent("steam"), includingPropertiesForKeys: nil)) ?? [])
            + valve.files.map { valve.directory.appendingPathComponent($0.name) }
        for source in sources {
            let target = folder.appendingPathComponent(source.lastPathComponent)
            if fm.contentsEqual(atPath: source.path, andPath: target.path) { continue }
            try? fm.removeItem(at: target)
            try fm.copyItem(at: source, to: target)
        }
        // 32-bit games load the 32-bit bridge. It has the same file name as the 64-bit one, so
        // it goes where only 32-bit programs look: the prefix's 32-bit system folder.
        let bridge32 = bridge.appendingPathComponent("wine/i386-windows/lsteamclient.dll")
        let system32Bit = prefix.directory.appendingPathComponent("drive_c/windows/syswow64", isDirectory: true)
        if fm.fileExists(atPath: bridge32.path), fm.fileExists(atPath: system32Bit.path) {
            let target = system32Bit.appendingPathComponent("lsteamclient.dll")
            if !fm.contentsEqual(atPath: bridge32.path, andPath: target.path) {
                try? fm.removeItem(at: target)
                try fm.copyItem(at: bridge32, to: target)
            }
        }
    }

    /// How the game is started: through the helper, with the prefix's settings, Steam's own
    /// variables and the bridge switched on. `debugLogFolder` is the launch's folder for the
    /// layers' logs when the prefix has Debug logging on (`PrefixService.debugLogFolder(forLog:)`).
    public func steamLaunchPlan(for run: SteamRun, program: Program, in prefix: Prefix,
                                debugLogFolder: URL? = nil) throws -> LaunchPlan {
        var planner = try planner(for: prefix)
        planner.debugLogFolder = debugLogFolder
        guard let bridge = planner.runtime.steamBridge else { throw FineWineError(tr("steam.err_no_runtime")) }
        storeProgramIcon(for: program, planner: planner, in: prefix)
        let base = try planner.plan(for: program)
        var arguments = base.arguments
        // A game FineWine would start through its stand-in for Steam has the real one here.
        if arguments.first == SteamStandIn.windowsPath { arguments.removeFirst() }
        arguments.insert(SteamRun.helperWindowsPath, at: 0)
        arguments += run.arguments

        var env = base.environment
        for (name, value) in run.steamEnvironment { env[name] = value }
        // Steam does not always set SteamGameId (Proton's script says so too), and the runtime's
        // single-game cases read it (or SteamAppId): DEATH STRANDING 2's GetConnectivity throttle,
        // runtime 0119, among them. Both get the app id the run was found by when Steam left them out,
        // for the game only (`waitforexitandrun`). Not for `run`, which is how Steam starts a game's
        // install scripts just before the game: with SteamGameId, steam.exe joins Steam as the game,
        // and Steam refused the game's own start ("Game already running") until it saw that end.
        if run.verb == .waitForExitAndRun {
            for name in ["SteamGameId", "SteamAppId"] where (env[name] ?? "").isEmpty { env[name] = run.appID }
        }
        // After what is there already: vkd3d-proton's folder, when the prefix uses it, stays first.
        let bridgePath = bridge.appendingPathComponent("wine").path
        env["WINEDLLPATH"] = [env["WINEDLLPATH"], bridgePath].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ":")
        env[SteamRun.bridgeVariable] = "1"
        // What Steam starts is a game, whichever of its files draws: see LaunchPlanner.dpiAwareEnvironment.
        if env[LaunchPlanner.dpiAwareVariable] == nil { env[LaunchPlanner.dpiAwareVariable] = "1" }
        // The bridge loads Steam's overlay library into the game (Steam names it in
        // STEAM_DYLD_INSERT_LIBRARIES) together with this helper for it, when the runtime has one.
        let shim = bridge.appendingPathComponent("overlay-shim.dylib")
        if FileManager.default.fileExists(atPath: shim.path) { env[SteamRun.overlayShimVariable] = shim.path }
        return LaunchPlan(executable: base.executable, arguments: arguments, environment: env,
                          workingDirectory: run.workingDirectory, notes: base.notes)
    }

    /// What `runForSteam` starts: `steamLaunchPlan`, after GLDirect's files beside the game were
    /// brought in line with the program's choice (and its cache with the runtime), as
    /// `launch(programID:in:)` does. A foreign opengl32.dll there stops the start.
    public func steamStartPlan(for run: SteamRun, program: Program, in prefix: Prefix,
                               debugLogFolder: URL? = nil) throws -> LaunchPlan {
        let planner = try planner(for: prefix)
        let glDirect = try GLDirect.sync(program, in: prefix, runtime: planner.runtime)
        if planner.usesGLDirect(program) { GLDirect.prepareCache(inPrefix: prefix.directory, runtime: planner.runtime) }
        var plan = try steamLaunchPlan(for: run, program: program, in: prefix, debugLogFolder: debugLogFolder)
        plan.notes = glDirect.notes + plan.notes + applyUnrealEngineSettings(for: program, planner: planner, in: prefix)
        if let debugLogFolder { plan.notes.append(Self.debugLoggingNote(folder: debugLogFolder)) }
        prepareToStart(plan, planner: planner, in: prefix)
        return plan
    }

    /// The prefix as this launch uses it: its stored settings with the values Steam passed
    /// (`SteamGameSettings`) on top. Never saved.
    func steamLaunchPrefix(_ prefix: Prefix, values: [(name: String, value: String)], runtime: WineRuntime,
                           log: (@Sendable (String) -> Void)?) -> Prefix {
        guard !values.isEmpty else { return prefix }
        let busy = SteamGameSettings.all.contains { setting in
            setting.wholePrefix && values.contains { $0.name == setting.name }
        } && !findProcesses(prefix.directory).isEmpty
        let outcome = SteamGameSettings.apply(values, to: prefix.metadata.settings, runtime: runtime, prefixIsBusy: busy)
        for line in outcome.log { log?("Steam setting \(line)") }
        var launched = prefix
        launched.metadata.settings = outcome.settings
        return launched
    }

    /// Holds the watcher that shuts a prefix down when this process dies.
    final class StopWatcher: @unchecked Sendable {
        let process: Process
        let hold: Pipe
        init(process: Process, hold: Pipe) { self.process = process; self.hold = hold }
        /// The game ended by itself: the watcher is not needed any more.
        func cancel() { if process.isRunning { process.terminate() } }
    }

    /// What the watcher runs. It leaves this process's session, so that whatever ends this
    /// process and its children leaves it alone, waits for the end of its input, which comes
    /// when this process is gone (the other end of the pipe is held here and nowhere else),
    /// and then shuts the prefix down. Ended with SIGTERM, when the game finished by itself,
    /// it does nothing.
    static let stopWatcherScript = "use POSIX; POSIX::setsid(); $SIG{HUP} = 'IGNORE'; $SIG{INT} = 'IGNORE'; "
        + "my $b; while (sysread(STDIN, $b, 4096)) {} exec @ARGV;"

    /// Starts the watcher for a game Steam is waiting on. `nil` when there is nothing to run.
    static func startStopWatcher(server: URL?, environment: [String: String]) -> StopWatcher? {
        guard let server else { return nil }
        return startStopWatcher(command: server, arguments: ["-k"], environment: environment)
    }

    /// The same for any command: `command arguments…` runs when this process is gone.
    static func startStopWatcher(command: URL, arguments: [String], environment: [String: String]) -> StopWatcher? {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/perl") else { return nil }
        let process = Process()
        let hold = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", stopWatcherScript, command.path] + arguments
        process.environment = environment
        process.standardInput = hold.fileHandleForReading
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        return StopWatcher(process: process, hold: hold)
    }

    /// Runs a game for Steam and waits for it. Returns the game's exit status.
    public func runForSteam(_ run: SteamRun, client: SteamClient = .standard(),
                            log: (@Sendable (String) -> Void)? = nil) throws -> Int32 {
        log?("app \(run.appID): \(run.executable.path)")
        // FineWine's rows on the game's Steam page, in Steam's language as it is now.
        NotProtonSettingsPage(client: client).refresh()
        // A prefix on a runner: the game runs in the runner's VM (SteamPlay+Runner).
        if let existing = steamPrefix(appID: run.appID), isOnRunner(existing) {
            return try runForSteamOnRunner(run, prefix: existing, client: client, log: log)
        }
        let (stored, program) = try prepareSteamPrefix(for: run, client: client) { log?($0) }
        // Settings chosen in Steam apply to this launch only: the prefix keeps its own.
        let runtime = try self.runtime(for: stored)
        let prefix = steamLaunchPrefix(stored, values: run.settingValues, runtime: runtime, log: log)
        guard runtime.steamBridge != nil else { throw FineWineError(tr("steam.err_no_runtime")) }
        log?("prefix “\(prefix.name)”, runtime \(runtime.name)")

        let valve = ValveClientFiles(directory: paths.valveClientFiles)
        try valve.ensure(adoptingFrom: client.valveFileSources) { log?("fetching \($0) from Valve") }
        try stageSteamBridge(from: runtime, valve: valve, in: prefix)

        let planner = try planner(for: prefix)
        try? FileManager.default.createDirectory(at: planner.gameMarker(for: program).deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        keepDesktopInPrefix(prefix)
        refreshEmulator(in: prefix, from: runtime)

        let gameLog = logFile(for: prefix, name: program.name)
        let debugFolder = plannedDebugLogFolder(forLog: gameLog, in: prefix)
        try SteamAutoCloud.prepare(for: run, in: prefix, log: log)
        let plan = try steamStartPlan(for: run, program: program, in: prefix, debugLogFolder: debugFolder)
        // Steam's Stop button ends this process, not the Windows game it started, which
        // would keep running. A watcher outlives this process and ends the game with it.
        let watcher = run.verb == .waitForExitAndRun
            ? Self.startStopWatcher(server: runtime.wineserverBinary, environment: plan.environment) : nil
        defer { watcher?.cancel() }
        let done = DispatchSemaphore(value: 0)
        let status = LockedBox<Int32>(0)
        _ = try start(plan, log: gameLog, debugFolder: debugFolder) { code in
            status.set(code)
            done.signal()
        }
        // The game's start-up questions answered (GameFixes); ended with the game, as the
        // wait below would otherwise wait for it.
        let answerer = startDialogAnswerer(for: program, planner: planner, in: prefix)
        done.wait()
        endDialogAnswerer(answerer)
        log?("the program ended with \(status.get())")
        // Steam counts the game as running until this returns: wait for everything it started,
        // except a publisher's launcher that stays open after the game (LauncherCompanions).
        if run.verb == .waitForExitAndRun, let server = runtime.wineserverBinary {
            waitForPrefix(server: server, environment: plan.environment, prefix: prefix, log: log)
        }
        return status.get()
    }

    /// Waits until the prefix has no programs left (`wineserver -w`). When for
    /// `LauncherCompanions.gracePeriod` only launchers have been left, shuts it down instead.
    func waitForPrefix(server: URL, environment: [String: String], prefix: Prefix,
                       log: (@Sendable (String) -> Void)?) {
        let waiter = Process()
        waiter.executableURL = server
        waiter.arguments = ["-w"]
        waiter.environment = environment
        waiter.currentDirectoryURL = prefix.directory
        waiter.standardOutput = FileHandle.nullDevice
        waiter.standardError = FileHandle.nullDevice
        guard (try? waiter.run()) != nil else { return }
        var onlyLaunchersSince: Date?
        while waiter.isRunning {
            Thread.sleep(forTimeInterval: 2)
            guard waiter.isRunning else { break }
            let launchers = LauncherCompanions.onlyCompanionsLeft(
                commands: LauncherCompanions.systemCommands(prefixDirectory: prefix.directory))
            guard !launchers.isEmpty else { onlyLaunchersSince = nil; continue }
            let since = onlyLaunchersSince ?? Date()
            onlyLaunchersSince = since
            guard Date().timeIntervalSince(since) >= LauncherCompanions.gracePeriod else { continue }
            log?("only \(launchers.joined(separator: ", ")) left after the game: shutting the prefix down")
            let kill = Process()
            kill.executableURL = server
            kill.arguments = ["-k"]
            kill.environment = environment
            kill.currentDirectoryURL = prefix.directory
            kill.standardOutput = FileHandle.nullDevice
            kill.standardError = FileHandle.nullDevice
            if (try? kill.run()) != nil { kill.waitUntilExit() }
            break
        }
        waiter.waitUntilExit()
    }
}
