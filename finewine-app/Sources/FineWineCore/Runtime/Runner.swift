import Foundation

// Runner runtimes: a program, such as Seemless's `seemless-finewine-runner`, that runs Windows
// programs somewhere other than Wine (a Seemless VM) for a FineWine prefix. FineWine talks to it
// through the runner contract v1, pinned in Seemless's docs/spikes/finewine-runner.md §2A:
// `runtime.json` format 3 with `"kind": "runner"` (§2A.1), the per-prefix target and per-program
// key (§2A.2), argv, environment and streams (§2A.3), the commands (§2A.4), exit statuses with
// the final stderr line and the `--result` file (§2A.5), and the `vm:` progress lines (§2A.12).

/// What `runner hello` answers.
public struct RunnerHello: Codable, Equatable, Sendable {
    public var `protocol`: Int
    public var runner: String
    public var version: String
    /// Additive features (`channel.v1`, `play.v1`); missing means none.
    public var features: [String]

    public init(protocol: Int, runner: String, version: String = "", features: [String] = []) {
        self.protocol = `protocol`
        self.runner = runner
        self.version = version
        self.features = features
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        `protocol` = try c.decode(Int.self, forKey: .protocol)
        runner = try c.decodeIfPresent(String.self, forKey: .runner) ?? ""
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        features = (try? c.decodeIfPresent([String].self, forKey: .features)) ?? []
    }

    public func has(_ feature: String) -> Bool { features.contains(feature) }
}

/// One entry of `runner targets`: a VM a prefix can run its programs in.
public struct RunnerTarget: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// `stopped`, `starting`, `running`, `paused` or `unavailable` (then `note` says why).
    public var state: String
    public var note: String?

    public init(id: String, name: String, state: String = "stopped", note: String? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.note = note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? "stopped"
        note = try? c.decodeIfPresent(String.self, forKey: .note)
    }

    public var isAvailable: Bool { state != "unavailable" }
}

/// One entry of `runner programs`: a program installed in the target.
public struct RunnerProgram: Codable, Equatable, Identifiable, Sendable {
    public var key: String
    public var name: String
    /// The program in the guest (`C:\…\X.exe`); may be empty (a Store app).
    public var path: String
    /// `start_menu` or `store`.
    public var source: String
    /// A 256 px PNG's file name in the `--icons` folder, or nil.
    public var icon: String?

    public var id: String { key }

    public init(key: String, name: String, path: String = "", source: String = "start_menu", icon: String? = nil) {
        self.key = key
        self.name = name
        self.path = path
        self.source = source
        self.icon = icon
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? key
        path = (try? c.decodeIfPresent(String.self, forKey: .path)) ?? ""
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? "start_menu"
        icon = try? c.decodeIfPresent(String.self, forKey: .icon)
    }
}

/// The `--result` file a run command writes once at its end (§2A.5).
public struct RunnerResult: Codable, Equatable, Sendable {
    public var `protocol`: Int?
    /// `exited`, `terminated` or `failed`.
    public var status: String
    /// 0…4294967295, or nil when unknown.
    public var exitCode: Int?
    public var exitCodeHex: String?
    public var pid: Int?
    /// nil, `runner`, `vm`, `refused` or `usage`.
    public var failure: String?
    public var reason: String?
    public var started: String?
    public var ended: String?
    /// `play` only (§2A.11): `none`, `saved` or `pending`.
    public var writes: String?
    public var writesReason: String?

    public init(status: String, exitCode: Int? = nil, exitCodeHex: String? = nil, pid: Int? = nil,
                failure: String? = nil, reason: String? = nil) {
        self.protocol = 1
        self.status = status
        self.exitCode = exitCode
        self.exitCodeHex = exitCodeHex
        self.pid = pid
        self.failure = failure
        self.reason = reason
    }

    public static func read(from url: URL) -> RunnerResult? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(RunnerResult.self, from: data)
    }
}

/// How a run command ended, read from its exit status, the result file and the final stderr line
/// (§2A.5). The result file is what tells a program's own exit code 125–127, 137 or 143 apart
/// from the runner's statuses; without one the status and the final line are used.
public struct RunnerOutcome: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The program ran and ended; nil when its exit code could not be observed.
        case exited(Int?)
        /// Ended by `stop`, a signal or Seemless quitting (143 graceful, 137 forced).
        case terminated(forced: Bool)
        /// The runner did not run it: `runner`, `vm`, `refused` or `usage`.
        case failed(String)
    }

    public var kind: Kind
    public var status: Int32
    public var result: RunnerResult?
    /// The last stderr line, `seemless: exit …`, `seemless: terminated` or `seemless: failed …`.
    public var finalLine: String?

    public init(status: Int32, result: RunnerResult?, finalLine: String?) {
        self.status = status
        self.result = result
        self.finalLine = finalLine
        if let result {
            switch result.status {
            case "exited": kind = .exited(result.exitCode)
            case "terminated": kind = .terminated(forced: status == 137)
            default: kind = .failed(result.failure ?? RunnerOutcome.failure(fromFinalLine: finalLine) ?? RunnerOutcome.failure(forStatus: status))
            }
            return
        }
        switch status {
        case 143: kind = .terminated(forced: false)
        case 137: kind = .terminated(forced: true)
        case 125, 126, 127:
            kind = .failed(RunnerOutcome.failure(fromFinalLine: finalLine) ?? RunnerOutcome.failure(forStatus: status))
        default:
            if let line = finalLine, let code = RunnerOutcome.exitCode(fromFinalLine: line) {
                kind = .exited(code)
            } else if finalLine?.hasSuffix(": exit unknown") == true {
                kind = .exited(nil)
            } else {
                kind = .exited(Int(status))
            }
        }
    }

    static func failure(forStatus status: Int32) -> String {
        switch status {
        case 126: return "refused"
        case 127: return "usage"
        default: return "runner"
        }
    }

    /// `seemless: failed vm: …` → `vm`.
    static func failure(fromFinalLine line: String?) -> String? {
        guard let line, let range = line.range(of: ": failed ") else { return nil }
        let rest = line[range.upperBound...]
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let word = String(rest[..<colon])
        return word.contains(" ") ? nil : word
    }

    /// `seemless: exit 3221225477 (0xC0000005)` → 3221225477.
    static func exitCode(fromFinalLine line: String) -> Int? {
        guard let range = line.range(of: ": exit ") else { return nil }
        return Int(line[range.upperBound...].prefix { $0.isNumber })
    }

    public var isFailure: Bool { if case .failed = kind { return true } else { return false } }

    /// The one line the runner gave for a failure: the result's `reason`, else the final line
    /// without its `seemless: failed vm: ` lead.
    public var reason: String? {
        if let reason = result?.reason, !reason.isEmpty { return reason }
        guard let line = finalLine, let range = line.range(of: ": failed ") else { return nil }
        let rest = line[range.upperBound...]
        guard let colon = rest.range(of: ": ") else { return String(rest) }
        return String(rest[colon.upperBound...])
    }

    /// Whether the guest tools are too old for what was asked (§2A.9, §2A.11).
    public var guestToolsTooOld: Bool {
        finalLine?.contains("failed vm: the guest tools are too old") == true
    }

    /// What the user is told, for a failure; nil when the program ran or was stopped.
    public func message(runtimeName: String, target: String) -> String? {
        guard case .failed(let failure) = kind else { return nil }
        if guestToolsTooOld { return tr("runner.err_old_guest_tools", target, target) }
        let reason = self.reason ?? tr("runner.reason_unknown")
        switch failure {
        case "refused": return tr("runner.err_refused", reason)
        case "usage": return tr("runner.err_usage", runtimeName, reason)
        case "vm": return tr("runner.err_vm", target, reason)
        default: return tr("runner.err_runner", runtimeName, reason)
        }
    }
}

/// How far the runner is in getting the VM ready, from its `vm:` lines (§2A.12).
public enum RunnerVMStep: Equatable, Sendable {
    case startingSeemless
    case starting(String)
    case resuming(String)
    case waitingForWindows
    case showingScreen(String)
    case restarting(String)
    case updatingTools(from: String, to: String)
    case ready

    /// The step a stderr line says, with the runtime's `<id>: ` lead; nil for any other line.
    public static func parse(_ line: String, runtimeID: String) -> RunnerVMStep? {
        let lead = runtimeID + ": vm: "
        guard line.hasPrefix(lead) else { return nil }
        let text = String(line.dropFirst(lead.count))
        func quoted(after head: String) -> String? {
            guard text.hasPrefix(head) else { return nil }
            let rest = text.dropFirst(head.count)
            guard rest.hasPrefix("\""), rest.hasSuffix("\""), rest.count >= 2 else { return nil }
            return String(rest.dropFirst().dropLast())
        }
        if text == "starting Seemless" { return .startingSeemless }
        if text == "waiting for Windows" { return .waitingForWindows }
        if text == "ready" { return .ready }
        if let vm = quoted(after: "starting ") { return .starting(vm) }
        if let vm = quoted(after: "resuming ") { return .resuming(vm) }
        if let vm = quoted(after: "Windows hasn't started; showing the screen of ") { return .showingScreen(vm) }
        if let vm = quoted(after: "Windows didn't start; restarting ") { return .restarting(vm) }
        if text.hasPrefix("updating Seemless Tools ") {
            let parts = text.dropFirst("updating Seemless Tools ".count).components(separatedBy: " → ")
            if parts.count == 2 { return .updatingTools(from: parts[0], to: parts[1]) }
        }
        return nil
    }

    /// Step 1…5 of §2A.12.
    public var number: Int {
        switch self {
        case .startingSeemless: return 1
        case .starting, .resuming: return 2
        case .waitingForWindows, .showingScreen, .restarting: return 3
        case .updatingTools: return 4
        case .ready: return 5
        }
    }

    /// What FineWine's loading window says.
    public var message: String {
        switch self {
        case .startingSeemless: return tr("runner.vm.starting_seemless")
        case .starting(let vm): return tr("runner.vm.starting", vm)
        case .resuming(let vm): return tr("runner.vm.resuming", vm)
        case .waitingForWindows: return tr("runner.vm.waiting")
        case .showingScreen(let vm): return tr("runner.vm.showing_screen", vm)
        case .restarting(let vm): return tr("runner.vm.restarting", vm)
        case .updatingTools(_, let to): return tr("runner.vm.updating_tools", to)
        case .ready: return tr("runner.vm.ready")
        }
    }
}

/// What a run command's stderr tells FineWine's status window while it runs.
public enum RunnerProgress: Equatable, Sendable {
    /// A `vm:` line.
    case vm(RunnerVMStep)
    /// Any other line, without the runtime's `<id>: ` lead.
    case note(String)
}

/// Talks to one runner executable (§2A.3, §2A.4).
public struct RunnerClient: Sendable {
    public let executable: URL
    /// The runtime's id, the lead of the runner's stderr lines (`seemless: `).
    public let runtimeID: String

    public init(executable: URL, runtimeID: String) {
        self.executable = executable
        self.runtimeID = runtimeID
    }

    /// The only variables a runner gets (§2A.3).
    public static let inheritedVariables = ["PATH", "HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "SHELL"]

    public static func environment(from source: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        source.filter { inheritedVariables.contains($0.key) }
    }

    /// How long a query may take (§2A.3 "Timing").
    public static let helloTimeout: TimeInterval = 5
    public static let queryTimeout: TimeInterval = 15

    // MARK: Arguments

    public enum LaunchItem: Equatable, Sendable {
        case appKey(String)
        case path(String)
    }

    /// `launch --prefix P --target T (--app-key K | --path W) [--cwd W] [--arg A]… --wait tree --result F`.
    public static func launchArguments(prefix: URL, target: String, program: LaunchItem, workingDirectory: String? = nil,
                                       arguments: [String] = [], result: URL?) -> [String] {
        var out = ["launch", "--prefix", prefix.path, "--target", target]
        switch program {
        case .appKey(let key): out += ["--app-key", key]
        case .path(let path): out += ["--path", path]
        }
        if let workingDirectory, !workingDirectory.isEmpty { out += ["--cwd", workingDirectory] }
        for argument in arguments { out += ["--arg", argument] }
        out += ["--wait", "tree"]
        if let result { out += ["--result", result.path] }
        return out
    }

    public static func runFileArguments(prefix: URL, target: String, file: URL, arguments: [String] = [], result: URL?) -> [String] {
        var out = ["run-file", "--prefix", prefix.path, "--target", target, "--file", file.path]
        for argument in arguments { out += ["--arg", argument] }
        out += ["--wait", "tree"]
        if let result { out += ["--result", result.path] }
        return out
    }

    public static func toolArguments(prefix: URL, target: String, tool: String, result: URL?) -> [String] {
        var out = ["tool", "--prefix", prefix.path, "--target", target, "--tool", tool]
        if let result { out += ["--result", result.path] }
        return out
    }

    // MARK: Queries

    public struct QueryOutput: Sendable {
        public var status: Int32
        public var stdout: Data
        public var stderr: String
        public var timedOut: Bool
        /// The last stderr line.
        public var finalLine: String? {
            stderr.split(whereSeparator: \.isNewline).last.map(String.init)
        }
    }

    /// Runs a query command (one JSON object on stdout) and waits for it, at most `timeout`
    /// seconds (nil: no limit; `programs` may start the VM). `onLine` gets each stderr line.
    public func query(_ arguments: [String], in directory: URL? = nil, timeout: TimeInterval?,
                      onLine: (@Sendable (String) -> Void)? = nil,
                      started: (@Sendable (Int32) -> Void)? = nil) throws -> QueryOutput {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = Self.environment()
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let group = DispatchGroup()
        let stdout = LockedBox(Data())
        let stderr = LockedBox(Data())
        try process.run()
        started?(process.processIdentifier)
        group.enter()
        DispatchQueue.global().async {
            stdout.set(out.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            Self.readLines(from: err.fileHandleForReading, record: { chunk in stderr.update { $0.append(chunk) } }, onLine: onLine)
            group.leave()
        }
        let timedOut = LockedBox(false)
        if let timeout {
            let pid = process.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard process.isRunning else { return }
                timedOut.set(true)
                kill(pid, SIGKILL)
            }
        }
        process.waitUntilExit()
        // A child the runner left behind could keep the pipes open: don't wait for it forever.
        _ = group.wait(timeout: .now() + 2)
        return QueryOutput(status: process.terminationStatus, stdout: stdout.get(),
                           stderr: String(decoding: stderr.get(), as: UTF8.self), timedOut: timedOut.get())
    }

    /// Reads a stream to its end, handing over every chunk as it comes and every whole line.
    static func readLines(from handle: FileHandle, record: (Data) -> Void, onLine: ((String) -> Void)?) {
        var pending = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            record(chunk)
            guard let onLine else { continue }
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[pending.startIndex..<newline]
                pending = Data(pending[pending.index(after: newline)...])
                onLine(String(decoding: line, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
            }
        }
        if let onLine, !pending.isEmpty { onLine(String(decoding: pending, as: UTF8.self)) }
    }

    public struct QueryError: Error, CustomStringConvertible, Sendable {
        public var command: String
        public var status: Int32
        public var finalLine: String?
        public var timedOut: Bool
        public var description: String {
            if timedOut { return "\(command): no answer in time" }
            return "\(command) exited \(status)" + (finalLine.map { ": \($0)" } ?? "")
        }
    }

    func decodeQuery<T: Decodable>(_ type: T.Type, _ arguments: [String], in directory: URL? = nil,
                                   timeout: TimeInterval?, acceptedStatuses: Set<Int32> = [0],
                                   onLine: (@Sendable (String) -> Void)? = nil) throws -> T {
        let output = try query(arguments, in: directory, timeout: timeout, onLine: onLine)
        guard !output.timedOut, acceptedStatuses.contains(output.status) else {
            throw QueryError(command: arguments.first ?? "", status: output.status, finalLine: output.finalLine, timedOut: output.timedOut)
        }
        do { return try JSONDecoder().decode(T.self, from: output.stdout) }
        catch { throw QueryError(command: arguments.first ?? "", status: output.status, finalLine: "unreadable answer", timedOut: false) }
    }

    public func hello() throws -> RunnerHello {
        try decodeQuery(RunnerHello.self, ["hello"], timeout: Self.helloTimeout)
    }

    public func targets() throws -> [RunnerTarget] {
        struct Answer: Decodable { var targets: [RunnerTarget] }
        return try decodeQuery(Answer.self, ["targets"], timeout: Self.queryTimeout).targets
    }

    public func check(prefix: URL, target: String) throws -> (ok: Bool, reason: String?) {
        struct Answer: Decodable { var ok: Bool; var reason: String? }
        let answer = try decodeQuery(Answer.self, ["check", "--prefix", prefix.path, "--target", target],
                                     in: prefix, timeout: Self.queryTimeout, acceptedStatuses: [0, 1])
        return (answer.ok, answer.reason)
    }

    /// The programs installed in the target; their icons are written into `icons`. May start
    /// the VM, so it has no time limit.
    public func programs(prefix: URL, target: String, icons: URL,
                         onLine: (@Sendable (String) -> Void)? = nil) throws -> [RunnerProgram] {
        struct Answer: Decodable { var programs: [RunnerProgram] }
        return try decodeQuery(Answer.self, ["programs", "--prefix", prefix.path, "--target", target, "--icons", icons.path],
                               in: prefix, timeout: nil, onLine: onLine).programs
    }

    /// Ends every launch started for the prefix; returns how many.
    @discardableResult
    public func stop(prefix: URL, target: String, force: Bool) throws -> Int {
        struct Answer: Decodable { var stopped: Int? }
        var arguments = ["stop", "--prefix", prefix.path, "--target", target]
        if force { arguments.append("--force") }
        return try decodeQuery(Answer.self, arguments, in: prefix, timeout: Self.queryTimeout).stopped ?? 0
    }

    public struct RunningLaunch: Decodable, Equatable, Sendable {
        public var launch: String
        public var name: String
        public var pid: Int?
    }

    public func running(prefix: URL) throws -> [RunningLaunch] {
        struct Answer: Decodable { var running: [RunningLaunch] }
        return try decodeQuery(Answer.self, ["running", "--prefix", prefix.path], in: prefix, timeout: Self.queryTimeout).running
    }

    // MARK: Run commands

    /// The stderr line without the runtime's `<id>: ` lead, as the status window shows it.
    public func displayLine(_ line: String) -> String {
        let lead = runtimeID + ": "
        return line.hasPrefix(lead) ? String(line.dropFirst(lead.count)) : line
    }

    public func progress(of line: String) -> RunnerProgress {
        RunnerVMStep.parse(line, runtimeID: runtimeID).map(RunnerProgress.vm) ?? .note(displayLine(line))
    }

    /// Whether one runner argument is safe to pass to the runner process.
    /// Reject control characters and common shell metacharacters to avoid command-style injection
    /// through downstream tooling.
    private static func isSafeRunnerArgument(_ value: String) -> Bool {
        guard !value.isEmpty else { return true }
        let unsafeScalars = CharacterSet(charactersIn: ";&|`$<>\n\r\0")
        if value.rangeOfCharacter(from: unsafeScalars) != nil { return false }
        if value.unicodeScalars.contains(where: { $0.properties.isControl }) { return false }
        return true
    }

    /// Validate all process arguments before execution.
    private static func validateRunnerArguments(_ arguments: [String]) -> Bool {
        arguments.allSatisfy(isSafeRunnerArgument)
    }

    /// Starts a run command (`launch`, `run-file`, `tool`) and returns its pid. stdout and stderr
    /// go into `log` as they come, after `notes`; each stderr line also goes to `onLine`. When it
    /// has ended (and its stderr is read to the end), `onExit` gets its outcome, read with the
    /// result file at `result`.
    public func start(_ arguments: [String], in directory: URL?, log: URL, notes: [String] = [], result: URL?,
                      onLine: (@Sendable (String) -> Void)? = nil,
                      onExit: @escaping @Sendable (RunnerOutcome) -> Void) throws -> Int32 {
        let fm = FileManager.default
        let normalizedLog = log.standardizedFileURL
        let logName = normalizedLog.lastPathComponent
        guard !logName.isEmpty, logName != ".", logName != ".." else {
            throw FineWineError(tr("error.step_failed", log.lastPathComponent, EINVAL))
        }
        let logDirectory = normalizedLog.deletingLastPathComponent().standardizedFileURL
        try fm.createDirectory(at: logDirectory, withIntermediateDirectories: true)
        if let result { try? fm.removeItem(at: result) }
        // Both the runner's stdout and FineWine's copy of its stderr append to the one file.
        let fd = open(normalizedLog.path, O_WRONLY | O_CREAT | O_TRUNC | O_APPEND | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw FineWineError(tr("error.step_failed", normalizedLog.lastPathComponent, Int(errno))) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let header = notes + ["FineWine: \(executable.path) " + arguments.map(Self.quoted).joined(separator: " ")]
        try? handle.write(contentsOf: Data((header.joined(separator: "\n") + "\n").utf8))

        let process = Process()
        process.executableURL = executable
        guard Self.validateRunnerArguments(arguments) else {
            throw FineWineError(tr("error.step_failed", executable.lastPathComponent, 127))
        }
        process.arguments = arguments
        process.environment = Self.environment()
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        let err = Pipe()
        process.standardError = err
        process.qualityOfService = .userInteractive
        let lastLine = LockedBox<String?>(nil)
        let group = DispatchGroup()
        group.enter()
        process.terminationHandler = { _ in group.leave() }
        try process.run()
        group.enter()
        DispatchQueue.global().async {
            Self.readLines(from: err.fileHandleForReading, record: { try? handle.write(contentsOf: $0) }, onLine: { line in
                if !line.trimmingCharacters(in: .whitespaces).isEmpty { lastLine.set(line) }
                onLine?(line)
            })
            group.leave()
        }
        group.notify(queue: .global()) {
            let status = process.terminationStatus
            let outcome = RunnerOutcome(status: status, result: result.flatMap(RunnerResult.read), finalLine: lastLine.get())
            try? handle.write(contentsOf: Data("\nFineWine: the runner exited with status \(status)\n".utf8))
            try? handle.close()
            onExit(outcome)
        }
        return process.processIdentifier
    }

    static func quoted(_ argument: String) -> String {
        argument.contains(where: { $0 == " " || $0 == "'" || $0 == "\"" || $0 == "\\" })
            ? "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'" : argument
    }
}

// MARK: Accepting a runner runtime

extension WineRuntime {
    /// The runner executable, when the description names one inside `root` and it is executable.
    public var runnerExecutable: URL? {
        guard isRunner, let runner = manifest.runner, RuntimeManifest.isInsidePath(runner) else { return nil }
        let url = root.appendingPathComponent(runner)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue,
              FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }

    /// A client for the runner, when there is one.
    public var runnerClient: RunnerClient? { runnerExecutable.map { RunnerClient(executable: $0, runtimeID: id) } }

    /// What `hello` answered, when the runner was accepted (cached, `RunnerHelloCache`).
    public var runnerHello: RunnerHello? {
        guard let client = runnerClient, case .success(let hello)? = RunnerHelloCache.shared.hello(client) else { return nil }
        return hello
    }

    /// §2A.1: the rules for a runner description, then `hello`.
    func runnerProblems() -> [String] {
        let m = manifest
        guard let format = m.formatVersion, format >= 3 else { return [tr("runtime_problem.runner_old_format")] }
        guard RuntimeStore.isSafeIdentifier(m.id) else { return [tr("error.runtime_bad_id", m.id)] }
        if !m.declaredWineKeys.isEmpty {
            return [tr("runtime_problem.runner_wine_keys", m.declaredWineKeys.joined(separator: ", "))]
        }
        if let capabilities = m.capabilities, !capabilities.isEmpty {
            return [tr("runtime_problem.runner_wine_keys", "capabilities")]
        }
        guard let named = m.root, !named.isEmpty else { return [tr("runtime_problem.runner_no_root")] }
        guard named.hasPrefix("/") || named.hasPrefix("~/") else { return [tr("runtime_problem.bad_path", named)] }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            return [tr("runtime_problem.runner_root_missing", root.path)]
        }
        guard let runner = m.runner, !runner.isEmpty else { return [tr("runtime_problem.runner_no_runner")] }
        guard RuntimeManifest.isInsidePath(runner) else { return [tr("runtime_problem.bad_path", runner)] }
        guard let client = runnerClient else { return [tr("runtime_problem.named_missing", runner)] }
        guard m.runnerProtocol == RuntimeManifest.runnerProtocolVersion else {
            return [tr("runtime_problem.runner_protocol", m.runnerProtocol.map(String.init) ?? "–")]
        }
        switch RunnerHelloCache.shared.hello(client) {
        case .success(let hello)?:
            guard hello.protocol == m.runnerProtocol else {
                return [tr("runtime_problem.runner_protocol", String(hello.protocol))]
            }
            return []
        case .failure(let error)?:
            return [tr("runtime_problem.runner_no_hello", error.description)]
        case nil:
            return [tr("runtime_problem.runner_no_hello", "")]
        }
    }
}

/// `hello` answers by runner executable (path, size and modification date): asked once, and a
/// failure asked again after `retryAfter` seconds.
public final class RunnerHelloCache: @unchecked Sendable {
    public static let shared = RunnerHelloCache()
    public var retryAfter: TimeInterval = 10

    public struct HelloError: Error, Sendable { public var description: String }

    private let lock = NSLock()
    private var answers: [String: (answer: Result<RunnerHello, HelloError>, at: Date)] = [:]

    public init() {}

    func key(for executable: URL) -> String {
        let attributes = try? FileManager.default.attributesOfItem(atPath: executable.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? -1
        let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(executable.path)\u{0}\(size)\u{0}\(date)"
    }

    public func hello(_ client: RunnerClient) -> Result<RunnerHello, HelloError>? {
        let key = key(for: client.executable)
        lock.lock()
        if let known = answers[key] {
            if case .success = known.answer { lock.unlock(); return known.answer }
            if Date().timeIntervalSince(known.at) < retryAfter { lock.unlock(); return known.answer }
        }
        lock.unlock()
        let answer: Result<RunnerHello, HelloError>
        do { answer = .success(try client.hello()) }
        catch { answer = .failure(HelloError(description: String(describing: error))) }
        lock.lock()
        answers[key] = (answer, Date())
        lock.unlock()
        return answer
    }

    public func forget() {
        lock.lock()
        answers.removeAll()
        lock.unlock()
    }
}

/// FineWine's loading window for a run command on a runner (§2A.12): shown from the first `vm:`
/// line that isn't `ready`, updated by the next ones, and closed at `ready` or when the command
/// ends. A VM that is ready already gives only `ready`, so no window at all.
public struct RunnerLoadingWindow: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case none
        case show(String)
        case update(String)
        case close
    }

    public private(set) var isShown = false
    public private(set) var isClosed = false

    public init() {}

    public mutating func take(_ progress: RunnerProgress) -> Action {
        guard !isClosed, case .vm(let step) = progress else { return .none }
        if step == .ready {
            isClosed = true
            return isShown ? .close : .none
        }
        if isShown { return .update(step.message) }
        isShown = true
        return .show(step.message)
    }

    /// The command has ended (its final line came).
    public mutating func end() -> Action {
        defer { isClosed = true }
        return isShown && !isClosed ? .close : .none
    }
}
