import XCTest
@testable import FineWineCore

final class LogCollectorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func setDate(_ date: Date, of url: URL) {
        try! FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    private func makePrefix(in sandbox: Sandbox) -> Prefix {
        let dir = sandbox.paths.prefixes.appendingPathComponent("Game-1234")
        var metadata = PrefixMetadata(name: "My Game", runtimeID: "r")
        metadata.programs = [Program(name: "Launcher", windowsPath: #"C:\Program Files\Launcher\launcher.exe"#)]
        sandbox.write(#"{"note":"/Users/alice/x"}"#, to: dir.appendingPathComponent(PrefixStore.metadataName))
        return Prefix(metadata: metadata, directory: dir)
    }

    func testTakesProgramLogsAndLeavesBrowserStorageBinaryAndOldFilesOut() throws {
        let sandbox = Sandbox()
        let prefix = makePrefix(in: sandbox)
        let appData = prefix.driveC.appendingPathComponent("users/alice/AppData")
        let wanted = appData.appendingPathComponent("Roaming/Vendor/HYP/1_0/logs/launcher.log")
        let unity = appData.appendingPathComponent("LocalLow/Vendor/Game/output_log.txt")
        let beside = prefix.driveC.appendingPathComponent("Program Files/Launcher/logs/run.log")
        let storage = appData.appendingPathComponent("Roaming/Vendor/HYP/1_0/fedata/Local Storage/leveldb/000003.log")
        let indexed = appData.appendingPathComponent("Roaming/Vendor/x.indexeddb.leveldb/000004.log")
        let binary = appData.appendingPathComponent("Roaming/Vendor/binary.log")
        let old = appData.appendingPathComponent("Roaming/Vendor/old.log")
        let other = appData.appendingPathComponent("Roaming/Vendor/readme.txt")
        for file in [wanted, unity, beside, storage, indexed, old, other] { sandbox.write("line\n", to: file) }
        sandbox.write(Data([0x4D, 0x5A, 0, 0, 1, 2]), to: binary)
        let journal = appData.appendingPathComponent("Roaming/Vendor/GCM Store/000003.log")
        sandbox.write("x", to: journal)
        sandbox.write("", to: appData.appendingPathComponent("Roaming/Vendor/empty.log"))
        for file in [wanted, unity, beside, storage, indexed, binary, other] { setDate(now.addingTimeInterval(-3600), of: file) }
        setDate(now.addingTimeInterval(-40 * 24 * 3600), of: old)

        let collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: nil, now: now)
        let folder = sandbox.root.appendingPathComponent("out")
        let written = try collector.write(for: prefix, runtime: nil, appVersion: "9.9", to: folder)
        XCTAssertEqual(Set(written), ["summary.txt", "prefix-settings.json",
                                      "programs/AppData/Roaming/Vendor/HYP/1_0/logs/launcher.log",
                                      "programs/AppData/LocalLow/Vendor/Game/output_log.txt",
                                      "programs/Launcher/logs/run.log"])
        let summary = try String(contentsOf: folder.appendingPathComponent("summary.txt"), encoding: .utf8)
        XCTAssertTrue(summary.contains("FineWine:  9.9"))
        XCTAssertTrue(summary.contains("Launcher: C:\\Program Files\\Launcher\\launcher.exe"))
        XCTAssertTrue(summary.contains("programs/Launcher/logs/run.log"))
        let settings = try String(contentsOf: folder.appendingPathComponent("prefix-settings.json"), encoding: .utf8)
        XCTAssertEqual(settings, #"{"note":"/Users/USER/x"}"#)
    }

    func testTakesTheNewestLaunchLogsTheSteamLogAndWineCrashReports() throws {
        let sandbox = Sandbox()
        var prefix = makePrefix(in: sandbox)
        let logs = sandbox.paths.logs.appendingPathComponent("Game-1234")
        for index in 0..<5 {
            let file = logs.appendingPathComponent("2026-11-30 10.0\(index).00 Game \(index).log")
            sandbox.write(String(repeating: "launch \(index)\n", count: 40), to: file)
            setDate(now.addingTimeInterval(Double(-index) * 60), of: file)
        }
        sandbox.write("quiet\n", to: logs.appendingPathComponent("2026-11-30 10.09.00 Shut down.log"))
        sandbox.write("memory", to: logs.appendingPathComponent("2026-11-30 10.00.00 Game 0 memory/trace.txt"))
        sandbox.write("steam\n", to: sandbox.paths.logs.appendingPathComponent("steam-tool.log"))
        let reports = sandbox.root.appendingPathComponent("reports")
        let crash = reports.appendingPathComponent("wine-game-2026-11-22.ips")
        let unrelated = reports.appendingPathComponent("Finder-2026-11-22.ips")
        for file in [crash, unrelated] { sandbox.write("{}", to: file); setDate(now, of: file) }

        var collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: reports, now: now)
        collector.launchLogLimit = 2
        XCTAssertEqual(collector.items(for: prefix).map(\.path),
                       ["finewine/2026-11-30 10.00.00 Game 0.log", "finewine/2026-11-30 10.01.00 Game 1.log",
                        "crash-reports/wine-game-2026-11-22.ips"])
        prefix.metadata.steamAppID = "620"
        XCTAssertTrue(collector.items(for: prefix).map(\.path).contains("finewine/steam-tool.log"))
    }

    func testCutsLongFilesAndReplacesTheAccountName() throws {
        let sandbox = Sandbox()
        var collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: nil, now: now)
        collector.maximumFileSize = 80
        let file = sandbox.root.appendingPathComponent("long.log")
        sandbox.write("START " + String(repeating: "x", count: 500) + " END\n", to: file)
        let tail = try XCTUnwrap(collector.text(of: file))
        XCTAssertTrue(tail.hasSuffix(" END\n"))
        XCTAssertFalse(tail.contains("START"))
        XCTAssertTrue(tail.contains("bytes left out"))

        XCTAssertEqual(collector.redacted(#"/Users/alice/Library C:\users\alice\AppData Z:\Users\alice /Users/alicia Z:\\Users\\alice\\x"#),
                       #"/Users/USER/Library C:\users\USER\AppData Z:\Users\USER /Users/alicia Z:\\Users\\USER\\x"#)
        let wide = sandbox.root.appendingPathComponent("wide.log")
        sandbox.write("hello /Users/alice".data(using: .utf16)!, to: wide)
        XCTAssertEqual(collector.text(of: wide), "hello /Users/USER")
    }

    func testSessionLogKeepsItsStartEachProcessesLastLinesAndItsEnd() throws {
        let sandbox = Sandbox()
        var collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: nil, now: now)
        collector.maximumFileSize = 4000
        var log = "FineWine: debug logging is on\n"
        for i in 0..<40 { log += "100.\(String(format: "%03d", i)):0100:0104:trace:loaddll:build_module Loaded L\"early\(i).dll\"\n" }
        // the game logs, then freezes; its last line must survive
        for i in 0..<60 { log += "200.\(String(format: "%03d", i)):0200:0204:fixme:game:step \(i)\n" }
        log += "200.999:0200:0208:err:game:the last thing the game did\n"
        // the launcher goes on logging long after
        for i in 0..<200 { log += "300.\(String(format: "%03d", i)):0300:0304:trace:launcher:tick \(i) /Users/alice/x\n" }
        // and the ended server leaves thousands of the same error behind
        for i in 0..<5000 { log += "400.\(String(format: "%03d", i % 1000)):0300:03\(i % 2 == 0 ? "08" : "0c"):err:sync:server_register_wait Failed to send server register wait: 0x10000003\n" }
        log += "FineWine: the program exited with status 0\n"
        let file = sandbox.root.appendingPathComponent("session.log")
        sandbox.write(log, to: file)
        XCTAssertGreaterThan(log.utf8.count, collector.maximumFileSize)

        let text = try XCTUnwrap(collector.text(of: file, keepStart: true))
        XCTAssertTrue(text.hasPrefix("FineWine: debug logging is on\n"))
        XCTAssertTrue(text.contains("the last thing the game did"))
        XCTAssertTrue(text.contains("the last lines of process 0200"))
        XCTAssertTrue(text.contains("the line above came 4999 more times"))
        XCTAssertEqual(text.components(separatedBy: "server_register_wait").count - 1, 1)
        XCTAssertTrue(text.hasSuffix("FineWine: the program exited with status 0\n"))
        XCTAssertFalse(text.contains("/Users/alice"))
        XCTAssertLessThanOrEqual(text.utf8.count, collector.maximumFileSize + 400)

        // a short session log is kept as it is
        let short = sandbox.root.appendingPathComponent("short.log")
        sandbox.write("one\ntwo\n", to: short)
        XCTAssertEqual(collector.text(of: short, keepStart: true), "one\ntwo\n")
    }

    func testCollectWritesAZipWithTheFolderInside() throws {
        let sandbox = Sandbox()
        let prefix = makePrefix(in: sandbox)
        let collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: nil, now: now)
        XCTAssertTrue(collector.suggestedFileName(for: prefix).hasPrefix("FineWine logs My Game "))
        let zip = sandbox.root.appendingPathComponent("FineWine logs.zip")
        try collector.collect(for: prefix, runtime: nil, appVersion: "9.9", into: zip)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-Z1", zip.path]
        let pipe = Pipe()
        unzip.standardOutput = pipe
        try unzip.run()
        let listing = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        unzip.waitUntilExit()
        XCTAssertTrue(listing.contains("FineWine logs/summary.txt"), listing)
    }

    // MARK: Debug logging

    func testOtherLogsInTheLogFolderAreLayerLogsAndTakeNoLaunchLogPlace() throws {
        let sandbox = Sandbox()
        let prefix = makePrefix(in: sandbox)
        let logs = sandbox.paths.logs.appendingPathComponent("Game-1234")
        let launch = logs.appendingPathComponent("2026-11-30 10.00.00 Game.log")
        sandbox.write(String(repeating: "wine\n", count: 80), to: launch)
        for name in ["vkd3d-proton.log", "mesa-kosmickrisp.log"] {
            sandbox.write("vkd3d says /Users/alice/x\n", to: logs.appendingPathComponent(name))
        }
        let old = logs.appendingPathComponent("old-layer.log")
        sandbox.write("old\n", to: old)
        for file in [launch, logs.appendingPathComponent("vkd3d-proton.log"), logs.appendingPathComponent("mesa-kosmickrisp.log")] {
            setDate(now.addingTimeInterval(-60), of: file)
        }
        setDate(now.addingTimeInterval(-40 * 24 * 3600), of: old)
        var collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: nil, now: now)
        collector.launchLogLimit = 1
        collector.unifiedLog = false
        let paths = collector.items(for: prefix).map(\.path)
        XCTAssertEqual(paths.filter { $0.hasPrefix("finewine/") && !$0.hasPrefix("finewine/layers/") },
                       ["finewine/2026-11-30 10.00.00 Game.log"])
        XCTAssertEqual(Set(paths.filter { $0.hasPrefix("finewine/layers/") }),
                       ["finewine/layers/vkd3d-proton.log", "finewine/layers/mesa-kosmickrisp.log"])
        let folder = sandbox.root.appendingPathComponent("out")
        try collector.write(for: prefix, runtime: nil, appVersion: "9.9", to: folder)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("finewine/layers/vkd3d-proton.log"), encoding: .utf8),
                       "vkd3d says /Users/USER/x\n")
    }

    func testDebugFoldersShadersAndStreamlinesLogAreCollectedAndRedacted() throws {
        let sandbox = Sandbox()
        var prefix = makePrefix(in: sandbox)
        prefix.metadata.settings.debugLogging = true
        let logs = sandbox.paths.logs.appendingPathComponent("Game-1234")
        sandbox.write(String(repeating: "wine\n", count: 80), to: logs.appendingPathComponent("2026-11-30 10.00.00 Game.log"))
        let debug = logs.appendingPathComponent("2026-11-30 10.00.00 Game debug")
        sandbox.write("device lost in /Users/alice/Game\n", to: debug.appendingPathComponent("kosmickrisp-Game.exe-4242.log"))
        sandbox.write("vkd3d\n", to: debug.appendingPathComponent("vkd3d-proton.log"))
        sandbox.write("// /Users/alice/shader\n" + String(repeating: "x", count: 2000), to: debug.appendingPathComponent("kosmickrisp-failed-msl/4242-0.metal"))
        sandbox.write("", to: debug.appendingPathComponent("Game_d3d11.log"))
        sandbox.write("deep\n", to: debug.appendingPathComponent("a/b/c/too-deep.log"))
        // older launches' folders beyond the limit are left out
        for minute in 1...4 {
            sandbox.write("x\n", to: logs.appendingPathComponent("2026-11-29 09.0\(minute).00 Game debug/vkd3d-proton.log"))
        }
        sandbox.write("streamline /Users/alice\n", to: prefix.driveC.appendingPathComponent("streamline.log"))

        var collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: nil, now: now)
        collector.unifiedLog = false
        collector.maximumShaderSize = 100
        XCTAssertEqual(collector.debugFolders(for: prefix).map(\.lastPathComponent),
                       ["2026-11-30 10.00.00 Game debug", "2026-11-29 09.04.00 Game debug",
                        "2026-11-29 09.03.00 Game debug", "2026-11-29 09.02.00 Game debug"])
        let folder = sandbox.root.appendingPathComponent("out")
        let written = Set(try collector.write(for: prefix, runtime: nil, appVersion: "9.9", to: folder))
        let base = "finewine/2026-11-30 10.00.00 Game debug/"
        XCTAssertTrue(written.isSuperset(of: [base + "kosmickrisp-Game.exe-4242.log", base + "vkd3d-proton.log",
                                              base + "kosmickrisp-failed-msl/4242-0.metal", "programs/streamline.log"]), "\(written)")
        XCTAssertFalse(written.contains(base + "Game_d3d11.log"), "empty")
        XCTAssertFalse(written.contains { $0.contains("too-deep") })
        XCTAssertFalse(written.contains { $0.hasPrefix("finewine/2026-11-29 09.01.00") })
        XCTAssertFalse(written.contains(LogCollector.unifiedLogName))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(base + "kosmickrisp-Game.exe-4242.log"), encoding: .utf8),
                       "device lost in /Users/USER/Game\n")
        let shader = try String(contentsOf: folder.appendingPathComponent(base + "kosmickrisp-failed-msl/4242-0.metal"), encoding: .utf8)
        XCTAssertTrue(shader.hasPrefix("// /Users/USER/shader"), shader)
        XCTAssertTrue(shader.contains("bytes left out") && shader.count < 300, shader)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("programs/streamline.log"), encoding: .utf8),
                       "streamline /Users/USER\n")
        let summary = try String(contentsOf: folder.appendingPathComponent("summary.txt"), encoding: .utf8)
        XCTAssertTrue(summary.contains("Debug logging: on"), summary)
    }

    func testTheSummarySaysWhatIsInUse() throws {
        let sandbox = Sandbox()
        let prefix = makePrefix(in: sandbox)
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "11.21",
                                                            built: "2026-12-10T08:00:00Z",
                                                            source: "FineWine abc1234, runtime patches to 0145"),
                                  root: sandbox.makeRuntime(), kind: .managed)
        var collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: nil, now: now)
        collector.unifiedLog = false
        let folder = sandbox.root.appendingPathComponent("out")
        try collector.write(for: prefix, runtime: runtime, appVersion: "9.9", to: folder)
        let summary = try String(contentsOf: folder.appendingPathComponent("summary.txt"), encoding: .utf8)
        XCTAssertTrue(summary.contains("Debug logging: off"), summary)
        XCTAssertTrue(summary.contains("Vulkan in use: moltenvk, Direct3D 12 in use: vkd3d"), summary)
        XCTAssertTrue(summary.contains("  FineWine: Vulkan driver: MoltenVK."), summary)
        XCTAssertTrue(summary.contains("  from:    downloaded, "), summary)
        XCTAssertTrue(summary.contains("; built 2026-12-10T08:00:00Z; FineWine abc1234, runtime patches to 0145"), summary)
    }

    func testTheUnifiedLogIsReadForTheLastLaunchWithDebugLogging() throws {
        let sandbox = Sandbox()
        var prefix = makePrefix(in: sandbox)
        let logs = sandbox.paths.logs.appendingPathComponent("Game-1234")
        let collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: nil, now: now)
        // never on: not read
        let plain = logs.appendingPathComponent("2026-11-30 10.00.00 Game.log")
        sandbox.write(String(repeating: "wine\n", count: 80), to: plain)
        XCTAssertNil(collector.unifiedLogWindow(for: prefix))

        // the setting on: the last launch
        prefix.metadata.settings.debugLogging = true
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let started = formatter.date(from: "2026-11-30 10.00.00")!
        setDate(started.addingTimeInterval(600), of: plain)
        var window = try XCTUnwrap(collector.unifiedLogWindow(for: prefix))
        // no exit line: the program may still run, so the stretch ends now (at most six hours)
        XCTAssertEqual(window.end, now)
        XCTAssertEqual(window.start, max(started.addingTimeInterval(-5), now.addingTimeInterval(-6 * 3600)))
        // with the exit line: a minute after it was written, however long the log was quiet
        sandbox.write(String(repeating: "wine\n", count: 80) + "\n\(PrefixService.debugLoggingExitLine) 0\n", to: plain)
        setDate(started.addingTimeInterval(600), of: plain)
        window = try XCTUnwrap(collector.unifiedLogWindow(for: prefix))
        XCTAssertEqual(window.start, started.addingTimeInterval(-5))
        XCTAssertEqual(window.end, min(now, started.addingTimeInterval(660)))

        // a later launch without a folder does not count over one with a folder
        let debugged = logs.appendingPathComponent("2026-11-30 09.00.00 Other.log")
        sandbox.write("x\n\(PrefixService.debugLoggingExitLine) 1\n", to: debugged)
        sandbox.write("kk\n", to: logs.appendingPathComponent("2026-11-30 09.00.00 Other debug/kosmickrisp-Other.exe-1.log"))
        let earlier = formatter.date(from: "2026-11-30 09.00.00")!
        setDate(earlier.addingTimeInterval(30), of: debugged)
        setDate(earlier.addingTimeInterval(20 * 3600), of: logs.appendingPathComponent("2026-11-30 09.00.00 Other debug/kosmickrisp-Other.exe-1.log"))
        prefix.metadata.settings.debugLogging = false
        window = try XCTUnwrap(collector.unifiedLogWindow(for: prefix))
        // at most six hours, ending with the newest file
        let end = min(now, earlier.addingTimeInterval(20 * 3600 + 60))
        XCTAssertEqual(window.end, end)
        XCTAssertEqual(window.start, max(earlier.addingTimeInterval(-5), end.addingTimeInterval(-6 * 3600)))
    }

    func testTheUnifiedLogsArguments() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let start = formatter.date(from: "2026-11-30 09:59:55")!, end = formatter.date(from: "2026-11-30 10:11:00")!
        let arguments = LogCollector.unifiedLogArguments(start: start, end: end,
                                                         runtimeRoot: URL(fileURLWithPath: "/tmp/no such \"runtime\""))
        XCTAssertEqual(Array(arguments.prefix(8)), ["show", "--style", "compact", "--info",
                                                    "--start", "2026-11-30 09:59:55", "--end", "2026-11-30 10:11:00"])
        XCTAssertEqual(arguments[8], "--predicate")
        XCTAssertEqual(arguments[9], #"((processImagePath BEGINSWITH "/tmp/no such \"runtime\"/" OR process == "wine-game" OR process BEGINSWITH "wine") AND (subsystem BEGINSWITH "com.apple.Metal" OR subsystem BEGINSWITH "com.apple.gpu" OR subsystem BEGINSWITH "com.apple.AGX" OR messageType == error OR messageType == fault)) OR (process == "kernel" AND (senderImagePath CONTAINS[c] "AGX" OR senderImagePath CONTAINS[c] "IOGPU"))"#)
        let noRuntime = LogCollector.unifiedLogArguments(start: start, end: end, runtimeRoot: nil)
        XCTAssertTrue(noRuntime[9].hasPrefix(#"((process == "wine-game" OR"#), noRuntime[9])
    }

    private func stampDate(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.date(from: text)!
    }

    func testAGamesLogThatWentQuietStillGetsItsWholeSession() throws {
        let sandbox = Sandbox()
        var prefix = makePrefix(in: sandbox)
        prefix.metadata.settings.debugLogging = true
        let logs = sandbox.paths.logs.appendingPathComponent("Game-1234")
        let game = logs.appendingPathComponent("2026-11-30 10.00.00 Game.log")
        let start = stampDate("2026-11-30 10.00.00")
        // last line 20 s in, the game ended 40 minutes later (the exit line's time)
        sandbox.write("FineWine: debug logging is on; layer logs: x\n" + String(repeating: "wine\n", count: 80), to: game)
        setDate(start.addingTimeInterval(20), of: game)
        var collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: nil, now: start.addingTimeInterval(3 * 3600))
        collector.unifiedLog = false
        var window = try XCTUnwrap(collector.unifiedLogWindow(for: prefix))
        XCTAssertEqual(window.end, collector.now, "still running: up to now")
        sandbox.write("FineWine: debug logging is on\n...\n\(PrefixService.debugLoggingExitLine) -1\n", to: game)
        setDate(start.addingTimeInterval(2400), of: game)
        window = try XCTUnwrap(collector.unifiedLogWindow(for: prefix))
        XCTAssertEqual(window.start, start.addingTimeInterval(-5))
        XCTAssertEqual(window.end, start.addingTimeInterval(2460))
    }

    func testToolLaunchesAndEmptyFoldersDoNotPushTheGameOut() throws {
        let sandbox = Sandbox()
        var prefix = makePrefix(in: sandbox)
        prefix.metadata.settings.debugLogging = true
        let logs = sandbox.paths.logs.appendingPathComponent("Game-1234")
        sandbox.write("FineWine: debug logging is on\n" + String(repeating: "wine\n", count: 80) + "\(PrefixService.debugLoggingExitLine) 0\n",
                      to: logs.appendingPathComponent("2026-11-30 10.00.00 Game.log"))
        setDate(stampDate("2026-11-30 10.30.00"), of: logs.appendingPathComponent("2026-11-30 10.00.00 Game.log"))
        sandbox.write("vkd3d\n", to: logs.appendingPathComponent("2026-11-30 10.00.00 Game debug/vkd3d-proton.log"))
        // Dated like the rest: the window ends a minute after the newest file of the game's
        // launch, and a file left at the time the test runs would move it (after 10.30 local).
        setDate(stampDate("2026-11-30 10.25.00"), of: logs.appendingPathComponent("2026-11-30 10.00.00 Game debug/vkd3d-proton.log"))
        // Task Manager opened later, four times: logs with the note, folders with nothing in them
        for minute in 1...4 {
            let name = "2026-11-30 10.1\(minute).00 taskmgr"
            sandbox.write("FineWine: debug logging is on\n" + String(repeating: "x", count: 300), to: logs.appendingPathComponent(name + ".log"))
            try FileManager.default.createDirectory(at: logs.appendingPathComponent(name + " debug/kosmickrisp-failed-msl"),
                                                    withIntermediateDirectories: true)
        }
        // and "Shut down", long with Debug logging on
        sandbox.write(String(repeating: "loaddll\n", count: 100), to: logs.appendingPathComponent("2026-11-30 10.20.00 Shut down.log"))
        var collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: nil, now: now)
        collector.unifiedLog = false
        XCTAssertEqual(collector.debugFolders(for: prefix).map(\.lastPathComponent), ["2026-11-30 10.00.00 Game debug"])
        let window = try XCTUnwrap(collector.unifiedLogWindow(for: prefix))
        XCTAssertEqual(window.start, stampDate("2026-11-30 10.00.00").addingTimeInterval(-5))
        XCTAssertEqual(window.end, stampDate("2026-11-30 10.31.00"))
        XCTAssertFalse(collector.launchLogs(for: prefix).contains { $0.lastPathComponent.contains("Shut down") })
        XCTAssertTrue(collector.launchLogs(for: prefix).contains { $0.lastPathComponent == "2026-11-30 10.00.00 Game.log" })
    }

    func testShadersCannotPushALaunchsLogsOut() throws {
        let sandbox = Sandbox()
        let prefix = makePrefix(in: sandbox)
        let debug = sandbox.paths.logs.appendingPathComponent("Game-1234/2026-11-30 10.00.00 Game debug")
        let logNames = ["steam.exe_dxgi.log", "Game_d3d11.log", "kosmickrisp-steam.exe-1.log", "kosmickrisp-Game.exe-2.log"]
        for name in logNames {
            sandbox.write("log\n", to: debug.appendingPathComponent(name))
            setDate(now.addingTimeInterval(-3600), of: debug.appendingPathComponent(name))
        }
        for index in 0..<80 { sandbox.write("shader\n", to: debug.appendingPathComponent("kosmickrisp-failed-msl/2-\(index).metal")) }
        var collector = LogCollector(paths: sandbox.paths, userName: "alice", diagnosticReports: nil, now: now)
        collector.unifiedLog = false
        let items = collector.debugFolderItems(for: prefix).map(\.path)
        for name in logNames { XCTAssertTrue(items.contains("finewine/2026-11-30 10.00.00 Game debug/" + name), name) }
        XCTAssertEqual(items.filter { $0.hasSuffix(".metal") }.count, collector.debugFolderShaderLimit)
        XCTAssertLessThanOrEqual(items.count, collector.debugFolderFileLimit)
    }
}
