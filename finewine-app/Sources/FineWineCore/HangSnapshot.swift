import Foundation

/// A hang snapshot: where the threads of a frozen Windows program are.
///
/// macOS's `sample` sees an x64 program only as the ARM64 code the emulator generated for it,
/// which it cannot name. The runtime's hang snapshot tool (`runtime-extras/hang-snapshot`) asks
/// Wine instead: it stops each thread of the program for a moment, reads its x64 registers and
/// the return addresses on its stack, and names them by the program's modules; 20 times, so
/// that a thread spinning in a loop stands out from the ones waiting. FineWine runs it in the
/// prefix, with the prefix's own environment (the same Wine server settings as the frozen
/// program), and takes a short macOS `sample` of the largest process of the prefix beside it.
/// Both go into the prefix's log folder, under "Hang snapshots", where Collect Logs finds them.
public enum HangSnapshot {
    /// Where the tool is in a runtime (`scripts/build-hang-snapshot.sh`).
    public static let runtimePath = "lib/finewine/hang-snapshot/x86_64-windows/finewine-hang-snapshot.exe"
    /// The folder inside the prefix's log folder.
    public static let folderName = "Hang snapshots"
    /// How many times every thread is stopped, and how far apart.
    public static let samples = 20
    public static let intervalMilliseconds = 100
    /// How long macOS's `sample` watches the largest process.
    public static let macSampleSeconds = 3

    /// The two files of a snapshot taken at `date`: the threads report and the macOS sample.
    public static func fileNames(at date: Date) -> (report: String, macSample: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = formatter.string(from: date)
        return ("\(stamp) hang snapshot.txt", "\(stamp) macOS sample.txt")
    }

    /// Whether a file name is one of a snapshot's files.
    static func isSnapshotFileName(_ name: String) -> Bool {
        name.range(of: #"^\d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.\d{2} (hang snapshot|macOS sample)\.txt$"#,
                   options: .regularExpression) != nil
    }

    /// How the tool is run: in the prefix, with the prefix's environment (Wine's server
    /// settings must match the running server's) but silent, writing its report to `output`
    /// and looking at the program with the most threads that is not one of Wine's own.
    public static func plan(planner: LaunchPlanner, tool: URL, output: URL) throws -> LaunchPlan {
        guard let wine = planner.runtime.wineBinary else {
            throw FineWineError(tr("error.runtime_no_wine", planner.runtime.name))
        }
        var environment = planner.environment()
        environment["WINEDEBUG"] = "-all"
        let out = WindowsPath.windowsPath(for: output, inPrefix: planner.prefix.directory)
        return LaunchPlan(executable: wine,
                          arguments: [tool.path, "--samples", String(samples), "--interval", String(intervalMilliseconds),
                                      "--out", out, "--busiest"],
                          environment: environment, workingDirectory: planner.prefix.directory)
    }

    /// The Mac process to sample, from `ps -o pid=,rss=,command=` output, among `pids`: the one
    /// running `program` (the file name of the Windows program the report looked at) when there
    /// is one, else the one with the most resident memory (in a prefix with a game, the game).
    public static func sampleTarget(inPSOutput output: String, among pids: [Int32], program: String? = nil) -> Int32? {
        var best: (pid: Int32, rss: Int)?
        var running: (pid: Int32, rss: Int)?
        let wanted = program?.lowercased()
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count >= 2, let pid = Int32(fields[0]), let rss = Int(fields[1]), pids.contains(pid) else { continue }
            if best == nil || rss > best!.rss { best = (pid, rss) }
            if let wanted, fields.count == 3, fileName(ofCommand: String(fields[2])) == wanted,
               running == nil || rss > running!.rss { running = (pid, rss) }
        }
        return (running ?? best)?.pid
    }

    /// The program's file name, lowercased, from a Wine process's command (`C:\\x\\game.exe -arg`,
    /// `game.exe`).
    static func fileName(ofCommand command: String) -> String {
        let lower = command.lowercased()
        let end = lower.range(of: ".exe").map { lower[..<$0.upperBound] } ?? Substring(lower.split(separator: " ").first ?? "")
        return String(end.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last ?? end)
    }

    /// The file name of the program a report looked at, from its `process:` line.
    public static func program(inReport report: String) -> String? {
        guard let line = report.split(separator: "\n").first(where: { $0.hasPrefix("process:") }) else { return nil }
        let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard fields.count == 3 else { return nil }
        let name = fileName(ofCommand: String(fields[2]))
        return name.isEmpty ? nil : name
    }

    /// The first lines of the report: what was looked at, with what.
    public static func header(prefix: Prefix, runtime: WineRuntime, appVersion: String, date: Date) -> String {
        let settings = prefix.metadata.appliedSettings ?? prefix.metadata.settings
        var lines = [
            "FineWine \(appVersion), hang snapshot of prefix “\(prefix.name)” (\(prefix.directory.lastPathComponent))",
            "taken:    \(ISO8601DateFormatter().string(from: date))",
            "runtime:  \(runtime.name) (\(runtime.id))",
        ]
        if let source = runtime.manifest.source, !source.isEmpty { lines.append("  from:   \(source)") }
        lines.append("settings: sync \(settings.syncMode.rawValue), graphics \(settings.graphicsBackend.rawValue), "
                     + "Vulkan \(settings.vulkanDriver.rawValue), Direct3D 12 \(settings.direct3D12Backend.rawValue)")
        return lines.joined(separator: "\n") + "\n\n"
    }
}

public extension WineRuntime {
    /// The hang snapshot tool (`HangSnapshot`), if this runtime has it.
    var hangSnapshotTool: URL? {
        let url = root.appendingPathComponent(HangSnapshot.runtimePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

public extension PrefixService {
    /// The folder of the prefix's hang snapshots.
    func hangSnapshotFolder(for prefix: Prefix) -> URL {
        paths.logs.appendingPathComponent(prefix.directory.lastPathComponent, isDirectory: true)
            .appendingPathComponent(HangSnapshot.folderName, isDirectory: true)
    }

    /// Takes a hang snapshot of the prefix's busiest program while it runs (see `HangSnapshot`).
    /// Returns the files written: the report, and the macOS sample when there was a process to
    /// sample. Blocks for a few seconds.
    func captureHangSnapshot(of prefix: Prefix, appVersion: String, date: Date = Date()) throws -> [URL] {
        let runtime = try runtime(for: prefix)
        guard let tool = runtime.hangSnapshotTool else {
            throw FineWineError(tr("error.hang_snapshot_missing", runtime.name))
        }
        let pids = findProcesses(prefix.directory)
        guard !pids.isEmpty else { throw FineWineError(tr("error.hang_snapshot_not_running")) }

        let folder = hangSnapshotFolder(for: prefix)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = HangSnapshot.fileNames(at: date)
        let report = folder.appendingPathComponent(names.report)
        let threads = folder.appendingPathComponent(".\(names.report).part")
        defer { try? FileManager.default.removeItem(at: threads) }

        let result = try runner.run(try HangSnapshot.plan(planner: try planner(for: prefix), tool: tool, output: threads))
        let found = (try? Data(contentsOf: threads)) ?? Data()
        guard result.status == 0, !found.isEmpty else {
            let tail = result.output.split(separator: "\n").suffix(6).joined(separator: "\n")
            throw FineWineError(tr("error.step_failed", "finewine-hang-snapshot", Int(result.status)) + (tail.isEmpty ? "" : "\n\(tail)"))
        }
        var text = Data(HangSnapshot.header(prefix: prefix, runtime: runtime, appVersion: appVersion, date: date).utf8)
        text.append(found)
        try text.write(to: report, options: .atomic)

        var written = [report]
        let macSample = folder.appendingPathComponent(names.macSample)
        let program = HangSnapshot.program(inReport: String(decoding: found, as: UTF8.self))
        if let pid = HangSnapshot.sampleTarget(inPSOutput: processSizes(pids), among: pids, program: program) {
            sampleProcess(pid, HangSnapshot.macSampleSeconds, macSample)
            if FileManager.default.fileExists(atPath: macSample.path) { written.append(macSample) }
        }
        return written
    }
}

/// Default implementations of the hooks `captureHangSnapshot` uses (replaced in tests).
enum HangSnapshotSystem {
    static func processSizes(_ pids: [Int32]) -> String {
        guard !pids.isEmpty else { return "" }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-ww", "-o", "pid=,rss=,command=", "-p", pids.map(String.init).joined(separator: ",")]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func sample(_ pid: Int32, seconds: Int, into file: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = [String(pid), String(seconds), "-file", file.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        process.waitUntilExit()
    }
}
