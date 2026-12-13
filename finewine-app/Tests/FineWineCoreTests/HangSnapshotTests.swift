import XCTest
@testable import FineWineCore

/// Hang snapshots (`HangSnapshot`): how the runtime's tool is run in a prefix, what is saved,
/// and what Collect Logs takes of it.
final class HangSnapshotTests: XCTestCase {

    private func setUp(tool: Bool = true, msync: Bool = true) throws -> (Sandbox, PrefixService, RecordingRunner, Prefix) {
        let sandbox = Sandbox()
        let runner = RecordingRunner()
        var service = PrefixService(paths: sandbox.paths, runner: runner,
                                    runtimes: RuntimeStore(paths: sandbox.paths, bundledRoot: nil))
        service.findProcesses = { _ in [] }
        let source = sandbox.makeRuntime(manifest: RuntimeManifest(id: "fw", name: "FineWine", version: "1", wineVersion: "12.0"))
        if tool { sandbox.write("MZ", to: source.appendingPathComponent(HangSnapshot.runtimePath)) }
        let runtime = try service.runtimes.installManaged(from: source)
        var prefix = try service.createPrefix(name: "Genshin", runtime: runtime)
        prefix.metadata.settings.syncMode = msync ? .msync : .standard
        prefix.metadata.settings.debugLogging = true
        prefix = try service.applySettings(to: prefix)
        runner.ran = []
        return (sandbox, service, runner, prefix)
    }

    /// The Mac path of the tool's `--out` argument (a `Z:` path).
    private func outFile(of plan: LaunchPlan) -> URL? {
        guard let index = plan.arguments.firstIndex(of: "--out"), index + 1 < plan.arguments.count else { return nil }
        let windows = plan.arguments[index + 1]
        guard windows.hasPrefix("Z:") else { return nil }
        return URL(fileURLWithPath: String(windows.dropFirst(2)).replacingOccurrences(of: "\\", with: "/"))
    }

    func testTheToolRunsInThePrefixWithItsServerSettingsAndSilent() throws {
        let (sandbox, service, _, prefix) = try setUp()
        defer { withExtendedLifetime(sandbox) {} }
        let runtime = try service.runtime(for: prefix)
        let output = URL(fileURLWithPath: "/tmp/fw test/out.txt")
        let plan = try HangSnapshot.plan(planner: try service.planner(for: prefix), tool: runtime.hangSnapshotTool!, output: output)
        XCTAssertEqual(plan.executable, runtime.wineBinary)
        XCTAssertEqual(plan.arguments.first, runtime.hangSnapshotTool!.path)
        XCTAssertEqual(plan.arguments.last, "--busiest")
        XCTAssertEqual(Array(plan.arguments.drop { $0 != "--out" }.prefix(2)), ["--out", "Z:\\tmp\\fw test\\out.txt"])
        XCTAssertEqual(plan.environment["WINEPREFIX"], prefix.directory.path)
        XCTAssertEqual(plan.environment["WINEMSYNC"], "1", "the running server's sync mode")
        XCTAssertEqual(plan.environment["WINEDEBUG"], "-all", "Debug logging's channels are not wanted here")
    }

    func testStandardSyncLeavesMSyncOut() throws {
        let (sandbox, service, _, prefix) = try setUp(msync: false)
        defer { withExtendedLifetime(sandbox) {} }
        let runtime = try service.runtime(for: prefix)
        let plan = try HangSnapshot.plan(planner: try service.planner(for: prefix), tool: runtime.hangSnapshotTool!,
                                         output: URL(fileURLWithPath: "/tmp/x.txt"))
        XCTAssertNil(plan.environment["WINEMSYNC"])
    }

    func testACaptureSavesTheReportWithAHeaderAndSamplesTheLargestProcess() throws {
        var (sandbox, service, runner, prefix) = try setUp()
        service.findProcesses = { _ in [101, 202, 303] }
        service.processSizes = { _ in " 101   5000 C:\\windows\\system32\\services.exe\n 202 1700000 Z:\\x\\Game.exe\n 303  37000 C:\\windows\\system32\\winedevice.exe\n 999 9999999 other\n" }
        let sampled = SampledBox()
        service.sampleProcess = { pid, seconds, file in
            sampled.pid = pid
            sampled.seconds = seconds
            try? Data("Call graph:\n".utf8).write(to: file)
        }
        runner.onRun = { plan in
            if let out = self.outFile(of: plan) { try? Data("FineWine hang snapshot 1\nprocess:  32  Z:\\x\\game.exe\nthreads: 3\n".utf8).write(to: out) }
        }
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let files = try service.captureHangSnapshot(of: prefix, appVersion: "3.4", date: date)

        XCTAssertEqual(runner.ran.count, 1)
        XCTAssertEqual(files.count, 2)
        let names = HangSnapshot.fileNames(at: date)
        XCTAssertEqual(files.map(\.lastPathComponent), [names.report, names.macSample])
        XCTAssertEqual(files[0].deletingLastPathComponent().standardizedFileURL,
                       service.hangSnapshotFolder(for: prefix).standardizedFileURL)
        let text = try String(contentsOf: files[0], encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("FineWine 3.4, hang snapshot of prefix “Genshin”"), text)
        XCTAssertTrue(text.contains("runtime:  FineWine (fw)"))
        XCTAssertTrue(text.contains("sync msync"))
        XCTAssertTrue(text.contains("FineWine hang snapshot 1\nprocess:  32  Z:\\x\\game.exe\n"), "the tool's report follows the header")
        XCTAssertEqual(sampled.pid, 202, "the process running the report's program")
        XCTAssertEqual(sampled.seconds, HangSnapshot.macSampleSeconds)
        let left = try FileManager.default.contentsOfDirectory(atPath: service.hangSnapshotFolder(for: prefix).path)
        XCTAssertFalse(left.contains { $0.hasSuffix(".part") }, "the tool's own file is removed: \(left)")
        withExtendedLifetime(sandbox) {}
    }

    func testNothingRunningOrNoToolIsSaidPlainly() throws {
        var (sandbox, service, runner, prefix) = try setUp()
        defer { withExtendedLifetime(sandbox) {} }
        XCTAssertThrowsError(try service.captureHangSnapshot(of: prefix, appVersion: "1")) { error in
            XCTAssertEqual((error as? FineWineError)?.message, tr("error.hang_snapshot_not_running"))
        }
        XCTAssertTrue(runner.ran.isEmpty)

        let (olderSandbox, older, olderRunner, olderPrefix) = try setUp(tool: false)
        defer { withExtendedLifetime(olderSandbox) {} }
        var withPrograms = older
        withPrograms.findProcesses = { _ in [1] }
        XCTAssertThrowsError(try withPrograms.captureHangSnapshot(of: olderPrefix, appVersion: "1")) { error in
            XCTAssertEqual((error as? FineWineError)?.message, tr("error.hang_snapshot_missing", "FineWine"))
        }
        XCTAssertTrue(olderRunner.ran.isEmpty)

        // the tool failing (no report written) is an error, not an empty snapshot
        service.findProcesses = { _ in [1] }
        runner.status = { _ in 1 }
        XCTAssertThrowsError(try service.captureHangSnapshot(of: prefix, appVersion: "1"))
        XCTAssertTrue((try? FileManager.default.contentsOfDirectory(atPath: service.hangSnapshotFolder(for: prefix).path))?.isEmpty ?? true)
    }

    func testTheSampledProcessIsTheReportsProgramElseTheLargest() {
        let ps = """
          7  100 C:\\windows\\system32\\winedevice.exe
          8  900 C:\\windows\\system32\\explorer.exe /desktop
          9   50 Z:\\Games\\Genshin Impact\\GenshinImpact.exe -screen-fullscreen 1
         10   20 hang-target.exe

        """
        XCTAssertEqual(HangSnapshot.sampleTarget(inPSOutput: ps, among: [7, 9, 10], program: "genshinimpact.exe"), 9,
                       "the program the report names, even with spaces in its folder and arguments")
        XCTAssertEqual(HangSnapshot.sampleTarget(inPSOutput: ps, among: [7, 9, 10], program: "hang-target.exe"), 10)
        XCTAssertEqual(HangSnapshot.sampleTarget(inPSOutput: ps, among: [7, 9, 10], program: "other.exe"), 7,
                       "no match: the largest, among the prefix's own processes only")
        XCTAssertEqual(HangSnapshot.sampleTarget(inPSOutput: ps, among: [7, 9, 10]), 7)
        XCTAssertNil(HangSnapshot.sampleTarget(inPSOutput: "", among: [1]))
        XCTAssertNil(HangSnapshot.sampleTarget(inPSOutput: "garbage\n", among: [1]))
    }

    func testTheReportNamesItsProgram() {
        XCTAssertEqual(HangSnapshot.program(inReport: "FineWine hang snapshot 1\nprocess:  32  Z:\\Games\\Genshin Impact\\GenshinImpact.exe\nthreads: 4\n"),
                       "genshinimpact.exe")
        XCTAssertNil(HangSnapshot.program(inReport: "threads: 4\n"))
    }

    func testCollectLogsTakesTheTwoNewestSnapshots() throws {
        let (sandbox, service, _, prefix) = try setUp()
        let folder = service.hangSnapshotFolder(for: prefix)
        for stamp in ["2026-12-10 10.00.00", "2026-12-11 10.00.00", "2026-12-12 10.00.00"] {
            sandbox.write("report", to: folder.appendingPathComponent("\(stamp) hang snapshot.txt"))
        }
        sandbox.write("sample", to: folder.appendingPathComponent("2026-12-12 10.00.00 macOS sample.txt"))
        sandbox.write("other", to: folder.appendingPathComponent("notes.txt"))
        let collector = LogCollector(paths: sandbox.paths)
        let picked = collector.hangSnapshots(for: prefix).map(\.lastPathComponent)
        XCTAssertEqual(picked, ["2026-12-12 10.00.00 macOS sample.txt", "2026-12-12 10.00.00 hang snapshot.txt",
                                "2026-12-11 10.00.00 hang snapshot.txt"])
        XCTAssertTrue(collector.items(for: prefix).contains { $0.path == "hang-snapshots/2026-12-12 10.00.00 hang snapshot.txt" })
        XCTAssertTrue(collector.debugFolders(for: prefix).isEmpty, "the snapshots folder is not a Debug logging folder")
    }
}

private final class SampledBox: @unchecked Sendable {
    var pid: Int32?
    var seconds: Int?
}
