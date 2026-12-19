import CryptoKit
import Foundation

// A Steam game whose prefix is on a runner (Seemless S9 "shape B"). Mac Steam's Play button
// starts FineWine's Steam tool as for any game. FineWine then asks the runner to show the game's
// Mac folder to Windows (`play.v1`, Seemless finewine-runner.md §2A.11) and to start it there
// through FineWine's guest helper (fwsteam.exe). The game's Steamworks calls come back over a
// byte channel (`channel.v1`, §2A.9) to fwsteam-proxy on the Mac, which answers them with the
// Wine runtime's lsteamclient bridge and so with Mac Steam's own client library.
//
// The bridge's pieces are in a Wine runtime's `lib/steam-bridge/vm` (`steamVMBridge`):
// fwsteam-proxy and ntdll.so (Mac), fwsteam-send (Mac, sends files over a channel),
// fwsteam.exe (guest helper; run with no arguments by `run-file` it installs itself in
// `C:\FineWine\steam` and receives the rest over the `files` channel) and guest/ (the
// files it receives: the stand-in steamclient64.dll).

/// Where FineWine's Steam files live in a runner's target, and the channels they use.
public enum SteamVM {
    public static let guestFolder = #"C:\FineWine\steam"#
    public static let guestHelper = guestFolder + #"\fwsteam.exe"#
    /// The channel the game's Steam calls go over, and the one the guest files go over.
    public static let steamChannel = "steam"
    public static let filesChannel = "files"

    /// Where `play` shows the game's Mac folder in Windows (§2A.11 `--mount-at`).
    public static func guestGameFolder(appID: String) -> String { guestFolder + #"\games\"# + appID }

    /// `file`'s path below `folder`, with links resolved or not (Steam may name either form, and
    /// /var is /private/var). Nil when it is not inside.
    static func relativePath(of file: URL, under folder: URL) -> String? {
        func plain(_ url: URL) -> [String] {
            var parts = url.standardizedFileURL.pathComponents
            if parts.count > 1, parts[1] == "private" { parts.remove(at: 1) }
            return parts
        }
        for (f, d) in [(file, folder), (file.resolvingSymlinksInPath(), folder.resolvingSymlinksInPath())] {
            let fileParts = plain(f), folderParts = plain(d)
            if fileParts.count > folderParts.count, Array(fileParts.prefix(folderParts.count)) == folderParts {
                return fileParts.dropFirst(folderParts.count).joined(separator: "/")
            }
        }
        return nil
    }

    /// A Mac path below the game folder as Windows sees it under `base` (`{game}` or the mount path).
    static func guestPath(_ relative: String, under base: String) -> String {
        relative.isEmpty ? base : base + "\\" + relative.replacingOccurrences(of: "/", with: "\\")
    }

    /// The proxy's `--map` for the game's folder: as Steam names it, with links resolved when
    /// that differs, and the /private form of /var and /tmp.
    static func mapArguments(macFolder: String, guestFolder: String) -> [String] {
        let resolved = URL(fileURLWithPath: macFolder, isDirectory: true).resolvingSymlinksInPath().path
        var forms = [macFolder]
        if resolved != macFolder { forms.append(resolved) }
        if macFolder.hasPrefix("/var/") || macFolder.hasPrefix("/tmp/") { forms.append("/private" + macFolder) }
        var seen = Set<String>()
        return forms.filter { seen.insert($0).inserted }.flatMap { ["--map", "\($0)=\(guestFolder)"] }
    }

    /// What identifies the guest files of a bridge: fwsteam.exe and everything in guest/, by
    /// path and content. A different bridge means the guest files are put in again.
    static func fingerprint(of vm: URL) -> String? {
        let fm = FileManager.default
        var files = ["fwsteam.exe"]
        let guest = vm.appendingPathComponent("guest", isDirectory: true)
        if let walker = fm.enumerator(at: guest, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                if let relative = relativePath(of: url, under: vm) { files.append(relative) }
            }
        }
        var hasher = SHA256()
        for file in files.sorted() {
            guard let data = try? Data(contentsOf: vm.appendingPathComponent(file)) else { return nil }
            hasher.update(data: Data((file + "\0" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + "\n").utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// FineWine's record that its guest files are in a prefix's target (`steam-vm/guest.json` in
/// the prefix folder).
public struct SteamVMGuestFiles: Codable, Equatable, Sendable {
    public var fingerprint: String
    public var installed: Date
    public var target: String

    static func file(in prefix: Prefix) -> URL {
        prefix.directory.appendingPathComponent("steam-vm", isDirectory: true).appendingPathComponent("guest.json")
    }

    public static func read(in prefix: Prefix) -> SteamVMGuestFiles? {
        guard let data = try? Data(contentsOf: file(in: prefix)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SteamVMGuestFiles.self, from: data)
    }

    func write(in prefix: Prefix) throws {
        let url = Self.file(in: prefix)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    static func forget(in prefix: Prefix) { try? FileManager.default.removeItem(at: file(in: prefix)) }
}

extension WineRuntime {
    /// The runtime's Steam bridge across a VM (`lib/steam-bridge/vm`), when it has one beside
    /// its Steam bridge.
    public var steamVMBridge: URL? {
        guard let bridge = steamBridge else { return nil }
        let folder = bridge.appendingPathComponent("vm", isDirectory: true)
        let fm = FileManager.default
        for file in ["fwsteam-proxy", "fwsteam-send"] where !fm.isExecutableFile(atPath: folder.appendingPathComponent(file).path) {
            return nil
        }
        for file in ["ntdll.so", "fwsteam.exe", "guest/steamclient64.dll"] where !fm.fileExists(atPath: folder.appendingPathComponent(file).path) {
            return nil
        }
        return folder
    }
}

extension SteamClient {
    /// The game's folder from its app manifest (`installdir` under `steamapps/common`).
    public func installFolder(appID: String) -> URL? {
        let library = root.appendingPathComponent("steamapps")
        guard let text = try? String(contentsOf: library.appendingPathComponent("appmanifest_\(appID).acf"), encoding: .utf8),
              let dir = Self.value(of: "installdir", inACF: text),
              !dir.isEmpty,
              !dir.contains("/"),
              !dir.contains("\\"),
              !dir.contains(":"),
              dir != "..",
              dir != "." else { return nil }
        let common = library.appendingPathComponent("common", isDirectory: true)
        let folder = common.appendingPathComponent(dir, isDirectory: true)

        let baseParts = common.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let folderParts = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        guard folderParts.count > baseParts.count, Array(folderParts.prefix(baseParts.count)) == baseParts else { return nil }

        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir) && isDir.boolValue ? folder : nil
    }
}

extension PrefixService {
    typealias RunnerSetup = (runtime: WineRuntime, client: RunnerClient, target: String)

    /// The runtime whose Steam bridge answers a runner prefix's game: the first usable one with
    /// the bridge across a VM.
    public func steamVMRuntime() -> WineRuntime? {
        runtimes.list().first { !$0.isRunner && $0.problems().isEmpty && $0.steamVMBridge != nil }
    }

    /// The runner setup of a Steam prefix. A prefix with no target chosen gets the runner's only
    /// available one (Steam prefixes switched to a runner before targets were stored have none).
    func steamRunnerSetup(for prefix: Prefix) throws -> (prefix: Prefix, setup: RunnerSetup) {
        guard let setup = try runnerSetup(for: prefix, needsTarget: false) else {
            throw FineWineError(tr("runner.err_no_target", prefix.name, prefix.metadata.runtimeID ?? ""))
        }
        if !setup.target.isEmpty { return (prefix, setup) }
        let available = ((try? setup.client.targets()) ?? []).filter(\.isAvailable)
        guard available.count == 1 else { throw FineWineError(tr("runner.err_no_target", prefix.name, setup.runtime.name)) }
        let updated = try setRunnerTarget(available[0].id, for: prefix)
        return (updated, (setup.runtime, setup.client, available[0].id))
    }

    /// `runForSteam` for a prefix on a runner. Steam's own helpers (the install-script
    /// evaluator, shared redistributables) are not run: `play` installs the game's dependencies
    /// itself. Returns the game's exit status.
    func runForSteamOnRunner(_ run: SteamRun, prefix stored: Prefix, client steam: SteamClient,
                             log: (@Sendable (String) -> Void)?) throws -> Int32 {
        let runnerName = runnerRuntime(for: stored)?.name ?? stored.metadata.runtimeID ?? ""
        if SteamRun.isSteamHelper(run.executable, installPath: run.installPath) {
            log?("“\(stored.name)” runs on \(runnerName): Steam's helper \(run.executable.lastPathComponent) is not run there")
            return 0
        }
        var (prefix, setup) = try steamRunnerSetup(for: stored)
        let hello = setup.runtime.runnerHello
        guard hello?.has(RunnerClient.channelFeature) == true, hello?.has(RunnerClient.playFeature) == true else {
            throw FineWineError(tr("steam.err_runner_no_play", prefix.name, setup.runtime.name))
        }
        guard let bridgeRuntime = steamVMRuntime(), let vm = bridgeRuntime.steamVMBridge, let bridge = bridgeRuntime.steamBridge else {
            throw FineWineError(tr("steam.err_runner_no_vm_bridge", prefix.name))
        }
        // The game's Mac folder, and the game in it.
        guard let folder = run.installPath ?? steam.installFolder(appID: run.appID),
              let relative = SteamVM.relativePath(of: run.executable, under: folder) else {
            throw FineWineError(tr("steam.err_runner_no_game", run.executable.path))
        }
        let realFolder = folder.resolvingSymlinksInPath()
        let mountAt = SteamVM.guestGameFolder(appID: run.appID)
        let guestExecutable = SteamVM.guestPath(relative, under: mountAt)
        log?("prefix “\(prefix.name)”, runner \(setup.runtime.name), target “\(setup.target)”, game \(guestExecutable) from \(folder.path)")

        // The game in the prefix's list, as Windows sees it, so FineWine can start it (through Steam).
        let name = steam.appName(appID: run.appID, installPath: run.installPath) ?? run.executable.deletingPathExtension().lastPathComponent
        if !prefix.metadata.programs.contains(where: { $0.windowsPath.caseInsensitiveCompare(guestExecutable) == .orderedSame }) {
            prefix = try addProgram(Program(name: name, windowsPath: guestExecutable), to: prefix)
        }

        try installSteamGuestFiles(in: prefix, setup: setup, vm: vm, log: log)

        let client = setup.client
        let progressLine: @Sendable (String) -> Void = { line in log?(client.displayLine(line)) }
        let channel: RunnerClient.Channel
        do {
            channel = try client.channel(prefix: prefix.directory, target: setup.target, name: SteamVM.steamChannel, onLine: progressLine)
        } catch let error as RunnerClient.QueryError {
            throw FineWineError(Self.runnerFailure(error, setup: setup))
        }
        log?("channel \(channel.port) at \(channel.socket)")

        // The proxy first: the guest helper repeats its first message until the proxy is there.
        let gameLog = logFile(for: prefix, name: name)
        let proxyLog = gameLog.deletingPathExtension().appendingPathExtension("steam-proxy.log")
        var env = RunnerClient.environment()
        for (key, value) in run.steamEnvironment { env[key] = value }
        for key in ["SteamAppId", "SteamGameId"] where (env[key] ?? "").isEmpty { env[key] = run.appID }
        let proxyArguments = ["--channel", channel.socket, "--lsteamclient", bridge.appendingPathComponent("wine/lsteamclient.so").path]
            + SteamVM.mapArguments(macFolder: folder.standardizedFileURL.path, guestFolder: mountAt)
            + ["--parent", String(getpid())]
        let proxyEnded = DispatchSemaphore(value: 0)
        let proxyStatus = LockedBox<Int32?>(nil)
        let proxy = try Self.startMacHelper(vm.appendingPathComponent("fwsteam-proxy"), arguments: proxyArguments, environment: env,
                                            directory: prefix.directory, log: proxyLog, logsRoot: paths.logs) { status in
            proxyStatus.set(status)
            proxyEnded.signal()
        }

        // Steam's Stop button ends this process: the runner is then told to end the prefix's
        // launches (the proxy ends with this process by itself, --parent).
        let watcher = Self.startStopWatcher(command: client.executable,
                                            arguments: ["stop", "--prefix", prefix.directory.path, "--target", setup.target, "--force"],
                                            environment: RunnerClient.environment())
        defer { watcher?.cancel() }

        var helperArguments = ["--port", channel.port, "--appid", run.appID]
        if let language = steam.uiLanguage { helperArguments += ["--language", RunnerClient.playLiteral(language)] }
        helperArguments += ["--", SteamVM.guestPath(relative, under: "{game}")]
        helperArguments += run.arguments.map(RunnerClient.playLiteral)
        let gameDirectory = (relative as NSString).deletingLastPathComponent
        let result = runnerResultFile(forLog: gameLog)
        let arguments = RunnerClient.playArguments(prefix: prefix.directory, target: setup.target, folder: realFolder, mountAt: mountAt,
                                                   path: SteamVM.guestHelper,
                                                   workingDirectory: SteamVM.guestPath(gameDirectory, under: "{game}"),
                                                   arguments: helperArguments, result: result)
        let done = DispatchSemaphore(value: 0)
        let ended = LockedBox<(RunnerOutcome, String?)?>(nil)
        let notes = ["FineWine: Steam game started through the runner \(client.executable.path), target “\(setup.target)”, from \(folder.path)"]
        do {
            _ = try startOnRunner(arguments, name: name, setup: setup, in: prefix, log: gameLog, result: result, notes: notes,
                                  events: { event in
                switch event {
                case .progress(.vm(let step)): log?("vm: \(step.message)")
                case .progress(.note(let line)): log?(line)
                case .ended(let outcome, let message): ended.set((outcome, message))
                }
            }, onExit: { _ in done.signal() })
        } catch {
            kill(proxy, SIGTERM)
            throw error
        }
        done.wait()
        if proxyStatus.get() == nil { kill(proxy, SIGTERM) }
        if proxyEnded.wait(timeout: .now() + 3) == .timedOut { kill(proxy, SIGKILL); proxyEnded.wait() }
        log?("the Steam proxy ended with \(proxyStatus.get().map { String($0) } ?? "?")")
        guard let (outcome, message) = ended.get() else { return 1 }
        if let writes = outcome.result?.writes {
            log?("the game's writes: \(writes)" + (outcome.result?.writesReason.map { " (\($0))" } ?? ""))
        }
        if let message {
            // The helper gone from the target (a VM put back to an earlier state): put in again next time.
            if case .failed("refused") = outcome.kind, (outcome.reason ?? "").lowercased().contains("fwsteam") {
                SteamVMGuestFiles.forget(in: prefix)
            }
            throw FineWineError(message)
        }
        log?("the program ended with \(outcome.status)")
        if case .exited(let code?) = outcome.kind { return Int32(truncatingIfNeeded: code) }
        return outcome.status
    }

    /// Puts FineWine's guest files into the target, unless the record says this bridge's files
    /// are there: `run-file` of fwsteam.exe, which installs itself and receives guest/ over the
    /// `files` channel from fwsteam-send.
    func installSteamGuestFiles(in prefix: Prefix, setup: RunnerSetup, vm: URL, log: (@Sendable (String) -> Void)?) throws {
        guard let fingerprint = SteamVM.fingerprint(of: vm) else { throw FineWineError(tr("steam.err_runner_no_vm_bridge", prefix.name)) }
        if let record = SteamVMGuestFiles.read(in: prefix), record.fingerprint == fingerprint, record.target == setup.target { return }
        log?("putting FineWine's Steam files into “\(setup.target)”")
        let client = setup.client
        let channel: RunnerClient.Channel
        do {
            channel = try client.channel(prefix: prefix.directory, target: setup.target, name: SteamVM.filesChannel,
                                         onLine: { line in log?(client.displayLine(line)) })
        } catch let error as RunnerClient.QueryError {
            throw FineWineError(Self.runnerFailure(error, setup: setup))
        }
        let name = "Steam guest files"
        let installLog = logFile(for: prefix, name: name)
        let result = runnerResultFile(forLog: installLog)
        let sendLog = installLog.deletingPathExtension().appendingPathExtension("send.log")
        let sent = DispatchSemaphore(value: 0)
        let sendStatus = LockedBox<Int32>(-1)
        let sender = try Self.startMacHelper(vm.appendingPathComponent("fwsteam-send"),
                                             arguments: ["--channel", channel.socket, "--tree", vm.appendingPathComponent("guest").path],
                                             environment: RunnerClient.environment(), directory: prefix.directory, log: sendLog,
                                             logsRoot: paths.logs) { status in
            sendStatus.set(status)
            sent.signal()
        }
        let done = DispatchSemaphore(value: 0)
        let ended = LockedBox<(RunnerOutcome, String?)?>(nil)
        let arguments = RunnerClient.runFileArguments(prefix: prefix.directory, target: setup.target,
                                                      file: vm.appendingPathComponent("fwsteam.exe"), result: result)
        do {
            _ = try startOnRunner(arguments, name: name, setup: setup, in: prefix, log: installLog, result: result,
                                  events: { event in
                switch event {
                case .progress(.vm(let step)): log?("vm: \(step.message)")
                case .progress(.note(let line)): log?(line)
                case .ended(let outcome, let message): ended.set((outcome, message))
                }
            }, onExit: { _ in done.signal() })
        } catch {
            kill(sender, SIGTERM)
            throw error
        }
        done.wait()
        // The guest side has answered or ended: the sender has its answer, or never will.
        if sent.wait(timeout: .now() + 10) == .timedOut { kill(sender, SIGTERM); sent.wait() }
        if let message = ended.get()?.1 { throw FineWineError(message) }
        if case .exited(let code?)? = ended.get()?.0.kind, code != 0 {
            throw FineWineError(tr("steam.err_runner_guest_files", "fwsteam.exe \(code)", installLog.path))
        }
        guard sendStatus.get() == 0 else {
            throw FineWineError(tr("steam.err_runner_guest_files", "fwsteam-send \(sendStatus.get())", sendLog.path))
        }
        try SteamVMGuestFiles(fingerprint: fingerprint, installed: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)),
                              target: setup.target).write(in: prefix)
    }

    /// What to tell the user when a runner query (`channel`) failed.
    static func runnerFailure(_ error: RunnerClient.QueryError, setup: RunnerSetup) -> String {
        RunnerOutcome(status: error.status, result: nil, finalLine: error.finalLine)
            .message(runtimeName: setup.runtime.name, target: setup.target)
            ?? tr("runner.err_runner", setup.runtime.name, error.description)
    }

    /// Starts one of the bridge's Mac programs with its output in `log`; returns its pid.
    static func startMacHelper(_ executable: URL, arguments: [String], environment: [String: String], directory: URL, log: URL,
                               logsRoot: URL, onExit: @escaping @Sendable (Int32) -> Void) throws -> Int32 {
        let logDirectory = log.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let root = logsRoot.resolvingSymlinksInPath().standardizedFileURL
        let dirParts = logDirectory.pathComponents
        let rootParts = root.pathComponents
        guard dirParts.count >= rootParts.count, Array(dirParts.prefix(rootParts.count)) == rootParts else {
            throw FineWineError(tr("error.step_failed", log.lastPathComponent, EINVAL))
        }

        try FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
        let fd = open(log.path, O_WRONLY | O_CREAT | O_TRUNC | O_APPEND | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw FineWineError(tr("error.step_failed", log.lastPathComponent, Int(errno))) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = handle
        process.terminationHandler = { finished in
            try? handle.close()
            onExit(finished.terminationStatus)
        }
        try process.run()
        return process.processIdentifier
    }
}
