import CryptoKit
import Foundation

/// What a run command on a runner tells the app while it runs, and how it ended.
public enum RunnerEvent: Sendable {
    /// A stderr line: a `vm:` step or another note (`RunnerProgress`).
    case progress(RunnerProgress)
    /// It has ended; `message` is what to tell the user for a failure, nil otherwise.
    case ended(RunnerOutcome, message: String?)
}

/// The runner processes FineWine started, by prefix folder: what "running" means for a prefix
/// on a runner (§2A.7: there are no Wine processes to find), and what Force Shut Down ends.
public final class RunnerProcesses: @unchecked Sendable {
    public static let shared = RunnerProcesses()
    private let lock = NSLock()
    private var byPrefix: [String: [Int32: String]] = [:]

    public init() {}

    func add(_ pid: Int32, name: String, prefix: URL) {
        lock.lock(); byPrefix[prefix.standardizedFileURL.path, default: [:]][pid] = name; lock.unlock()
    }

    func remove(_ pid: Int32, prefix: URL) {
        lock.lock()
        let key = prefix.standardizedFileURL.path
        byPrefix[key]?[pid] = nil
        if byPrefix[key]?.isEmpty == true { byPrefix[key] = nil }
        lock.unlock()
    }

    public func pids(prefix: URL) -> [Int32] {
        lock.lock(); defer { lock.unlock() }
        return (byPrefix[prefix.standardizedFileURL.path] ?? [:]).keys.sorted()
    }

    public func names(prefix: URL) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return (byPrefix[prefix.standardizedFileURL.path] ?? [:]).values.sorted()
    }
}

extension WineTool {
    /// The runner's `tool` for this Wine tool (§2A.4).
    public var runnerTool: String {
        switch self {
        case .regedit: return "regedit"
        case .control: return "control"
        case .taskmgr: return "taskmgr"
        case .cmd: return "cmd"
        case .notepad: return "notepad"
        case .winefile: return "explorer"
        case .uninstaller: return "appsfeatures"
        case .winecfg: return "settings"
        }
    }
}

extension PrefixMetadata {
    /// Whether what is stored says the prefix was on a runner, for when its runner runtime is
    /// not installed any more: such a prefix must not fall back to Wine.
    var looksLikeRunnerPrefix: Bool { runnerTarget != nil || programs.contains { $0.runnerKey != nil } }
}

extension PrefixService {
    /// The folder in a runner prefix that holds the icons of the programs listed from the target.
    public static let runnerIconsFolder = "runner-icons"

    // MARK: Which prefixes are on a runner

    /// The runner runtime the prefix names, when it names one that is installed (usable or not).
    public func runnerRuntime(for prefix: Prefix) -> WineRuntime? {
        guard let id = prefix.metadata.runtimeID, let runtime = runtimes.runtime(id: id), runtime.isRunner else { return nil }
        return runtime
    }

    /// Whether the prefix runs its programs through a runner and not Wine.
    public func isOnRunner(_ prefix: Prefix) -> Bool {
        if runnerRuntime(for: prefix) != nil { return true }
        guard let id = prefix.metadata.runtimeID else { return false }
        return runtimes.runtime(id: id) == nil && prefix.metadata.looksLikeRunnerPrefix
    }

    /// The runner a prefix uses, its client and its target; nil for a prefix on Wine. Throws when
    /// the runner can't be used or no target is chosen.
    func runnerSetup(for prefix: Prefix, needsTarget: Bool = true) throws -> (runtime: WineRuntime, client: RunnerClient, target: String)? {
        guard isOnRunner(prefix) else { return nil }
        let runtime = try self.runtime(for: prefix)
        guard let client = runtime.runnerClient else {
            throw FineWineError(tr("error.runtime_cant_use", runtime.name, tr("runtime_problem.runner_no_runner")))
        }
        let target = prefix.metadata.runnerTarget ?? ""
        if needsTarget, target.isEmpty { throw FineWineError(tr("runner.err_no_target", prefix.name, runtime.name)) }
        return (runtime, client, target)
    }

    /// The result file of a launch, beside its log.
    func runnerResultFile(forLog log: URL) -> URL {
        log.deletingPathExtension().appendingPathExtension("result.json")
    }

    // MARK: Targets and programs

    /// The targets (VMs) the prefix's runner offers.
    public func runnerTargets(for runtime: WineRuntime) throws -> [RunnerTarget] {
        guard let client = runtime.runnerClient else {
            throw FineWineError(tr("error.runtime_cant_use", runtime.name, tr("runtime_problem.runner_no_runner")))
        }
        return try client.targets()
    }

    /// Stores the target the prefix's programs run in.
    @discardableResult
    public func setRunnerTarget(_ target: String?, for prefix: Prefix) throws -> Prefix {
        var updated = prefix
        updated.metadata.runnerTarget = (target?.isEmpty ?? true) ? nil : target
        try prefixes.save(updated)
        return updated
    }

    /// The programs installed in the prefix's target. Their icons are copied into the prefix's
    /// `runner-icons` folder. May start the VM, so it can take minutes; `onLine` gets the
    /// runner's progress.
    public func runnerPrograms(in prefix: Prefix, onLine: (@Sendable (RunnerProgress) -> Void)? = nil) throws -> [RunnerProgram] {
        guard let setup = try runnerSetup(for: prefix) else { return [] }
        // The runner writes the icons into a folder outside the prefix (§2A.2: it writes
        // nothing into the prefix); FineWine copies the ones it keeps.
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("finewine-runner-icons-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let client = setup.client
        let programs: [RunnerProgram]
        var lineHandler: (@Sendable (String) -> Void)?
        if let onLine { lineHandler = { @Sendable line in onLine(client.progress(of: line)) } }
        do {
            programs = try client.programs(prefix: prefix.directory, target: setup.target, icons: temp, onLine: lineHandler)
        } catch let error as RunnerClient.QueryError {
            let outcome = RunnerOutcome(status: error.status, result: nil, finalLine: error.finalLine)
            throw FineWineError(outcome.message(runtimeName: setup.runtime.name, target: setup.target)
                                ?? tr("runner.err_runner", setup.runtime.name, error.description))
        }
        let icons = prefix.directory.appendingPathComponent(Self.runnerIconsFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        for program in programs {
            guard let name = program.icon, !name.contains("/"), name != "..", !name.isEmpty else { continue }
            let source = temp.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: source.path) else { continue }
            let target = Self.runnerIconFile(forKey: program.key, in: prefix)
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.copyItem(at: source, to: target)
        }
        return programs
    }

    /// Where a runner program's icon is kept in the prefix.
    public static func runnerIconFile(forKey key: String, in prefix: Prefix) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return prefix.directory.appendingPathComponent(runnerIconsFolder, isDirectory: true).appendingPathComponent("\(digest).png")
    }

    /// Adds programs listed by `runnerPrograms`; one with the same key is updated in place.
    @discardableResult
    public func addRunnerPrograms(_ found: [RunnerProgram], to prefix: Prefix) throws -> (prefix: Prefix, added: Int) {
        var updated = prefix
        var added = 0
        for program in found {
            if let index = updated.metadata.programs.firstIndex(where: { $0.runnerKey == program.key }) {
                updated.metadata.programs[index].name = program.name
                updated.metadata.programs[index].windowsPath = program.path
            } else {
                updated.metadata.programs.append(Program(name: program.name, windowsPath: program.path, runnerKey: program.key))
                added += 1
            }
        }
        try prefixes.save(updated)
        return (updated, added)
    }

    // MARK: Running

    /// Starts a run command for a prefix and keeps its pid while it runs.
    func startOnRunner(_ arguments: [String], name: String, setup: (runtime: WineRuntime, client: RunnerClient, target: String),
                       in prefix: Prefix, log: URL, result: URL, notes extraNotes: [String] = [],
                       events: (@Sendable (RunnerEvent) -> Void)?,
                       onExit: @escaping @Sendable (Int32) -> Void) throws -> Int32 {
        let client = setup.client
        let runtimeName = setup.runtime.name
        let target = setup.target
        let directory = prefix.directory
        let pidBox = LockedBox<Int32>(0)
        let notes = extraNotes + ["FineWine: runner \(setup.runtime.id) (\(runtimeName)), target \(target)"]
        let pid = try client.start(arguments, in: directory, log: log, notes: notes, result: result,
                                   onLine: { line in events?(.progress(client.progress(of: line))) },
                                   onExit: { outcome in
            RunnerProcesses.shared.remove(pidBox.get(), prefix: directory)
            events?(.ended(outcome, message: outcome.message(runtimeName: runtimeName, target: target)))
            onExit(outcome.status)
        })
        pidBox.set(pid)
        RunnerProcesses.shared.add(pid, name: name, prefix: directory)
        return pid
    }

    func launchOnRunner(_ program: Program, in prefix: Prefix,
                        setup: (runtime: WineRuntime, client: RunnerClient, target: String),
                        events: (@Sendable (RunnerEvent) -> Void)?,
                        onExit: @escaping @Sendable (Int32) -> Void) throws -> Int32 {
        let item: RunnerClient.LaunchItem
        if let key = program.runnerKey, !key.isEmpty { item = .appKey(key) }
        else if !program.windowsPath.isEmpty { item = .path(program.windowsPath) }
        else { throw FineWineError(tr("error.program_missing", program.windowsPath, prefix.name)) }
        let log = logFile(for: prefix, name: program.name)
        let result = runnerResultFile(forLog: log)
        let arguments = RunnerClient.launchArguments(prefix: prefix.directory, target: setup.target, program: item,
                                                     workingDirectory: program.workingDirectory,
                                                     arguments: program.arguments, result: result)
        return try startOnRunner(arguments, name: program.name, setup: setup, in: prefix, log: log, result: result,
                                 events: events, onExit: onExit)
    }

    func launchOnRunner(tool: WineTool, in prefix: Prefix,
                        setup: (runtime: WineRuntime, client: RunnerClient, target: String),
                        events: (@Sendable (RunnerEvent) -> Void)?,
                        onExit: @escaping @Sendable (Int32) -> Void) throws -> Int32 {
        let log = logFile(for: prefix, name: tool.rawValue)
        let result = runnerResultFile(forLog: log)
        let arguments = RunnerClient.toolArguments(prefix: prefix.directory, target: setup.target, tool: tool.runnerTool, result: result)
        return try startOnRunner(arguments, name: tool.displayName, setup: setup, in: prefix, log: log, result: result,
                                 events: events, onExit: onExit)
    }

    func launchOnRunner(executable: URL, in prefix: Prefix,
                        setup: (runtime: WineRuntime, client: RunnerClient, target: String),
                        events: (@Sendable (RunnerEvent) -> Void)?,
                        onExit: @escaping @Sendable (Int32) -> Void) throws -> Int32 {
        let ext = executable.pathExtension.lowercased()
        guard ext == "exe" || ext == "msi" else { throw FineWineError(tr("runner.err_file_kind", executable.lastPathComponent)) }
        let log = logFile(for: prefix, name: executable.lastPathComponent)
        let result = runnerResultFile(forLog: log)
        let arguments = RunnerClient.runFileArguments(prefix: prefix.directory, target: setup.target, file: executable, result: result)
        return try startOnRunner(arguments, name: executable.lastPathComponent, setup: setup, in: prefix, log: log, result: result,
                                 events: events, onExit: onExit)
    }

    // MARK: Stopping

    /// Shut Down for a runner prefix: `stop`, which asks the windows to close and ends the rest
    /// after 10 s (§2A.4). Never stops the VM.
    func shutDownOnRunner(_ prefix: Prefix) throws {
        guard let setup = try runnerSetup(for: prefix, needsTarget: false), !setup.target.isEmpty else { return }
        try setup.client.stop(prefix: prefix.directory, target: setup.target, force: false)
    }

    /// Force Shut Down for a runner prefix: SIGTERM to every runner process FineWine started for
    /// it, then `stop --force`. Returns how many runner processes there were.
    func forceShutDownOnRunner(_ prefix: Prefix) -> Int {
        let pids = RunnerProcesses.shared.pids(prefix: prefix.directory)
        pids.forEach(endProcess)
        if let setup = try? runnerSetup(for: prefix, needsTarget: false), !setup.target.isEmpty {
            _ = try? setup.client.stop(prefix: prefix.directory, target: setup.target, force: true)
        }
        return pids.count
    }
}
