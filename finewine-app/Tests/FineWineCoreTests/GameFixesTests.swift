import XCTest
@testable import FineWineCore

final class GameFixesTests: XCTestCase {
    func testKnownGamesGetProtonsSwitches() {
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "553850").environment, ["WINE_HEAP_ZERO_MEMORY": "1"])
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "202990").environment, ["WINE_HEAP_DELAY_FREE": "1"])
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "71230").environment, ["WINE_HEAP_TOP_DOWN": "1"])
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "298110").environment, ["WINE_CPU_TOPOLOGY": "16"])
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "1237970").environment, ["OPENSSL_ia32cap": "~0x20000000"])
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "500810").dllOverrides, ["ddraw": "n,b"])
        XCTAssertTrue(GameFixes.fixes(forSteamAppID: "1").isEmpty)
        // DEATH STRANDING 2 needs the depth-bounds test, faked on KosmicKrisp below Apple GPU family 10.
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "3280350").environment, ["kk_fake_depth_bounds": "true"])
        // Imperiums: Greek Wars is in one list only here; a game in two gets both.
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "1183470").environment, ["WINE_HEAP_DELAY_FREE": "1"])
        // From Proton's table after 11.0-2e (2026-12 bleeding-edge).
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "1361210").environment, ["WINE_IGNORE_STARTUP_SHOW_WINDOW": "1"])
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "607890").environment, ["WINE_CPU_TOPOLOGY": "16"])
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "522020").environment, ["OPENSSL_ia32cap": "~0x20000000"])
    }

    func testAppIDIsFoundFromTheGamesOwnFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gamefixes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default

        // steam_appid.txt two folders above the program
        let game = root.appendingPathComponent("Loose/Game")
        try fm.createDirectory(at: game.appendingPathComponent("bin/x64"), withIntermediateDirectories: true)
        try "553850\n".write(to: game.appendingPathComponent("steam_appid.txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(SteamAppIDFinder.appID(forProgramAt: game.appendingPathComponent("bin/x64/game.exe")), "553850")

        // a Steam library: the manifest that names the game's folder
        let steamapps = root.appendingPathComponent("Library/steamapps")
        try fm.createDirectory(at: steamapps.appendingPathComponent("common/Far Cry 4/bin"), withIntermediateDirectories: true)
        try "\"AppState\"\n{\n\t\"appid\"\t\t\"298110\"\n\t\"installdir\"\t\t\"Far Cry 4\"\n}\n"
            .write(to: steamapps.appendingPathComponent("appmanifest_298110.acf"), atomically: true, encoding: .utf8)
        try "\"AppState\"\n{\n\t\"installdir\"\t\t\"Other Game\"\n}\n"
            .write(to: steamapps.appendingPathComponent("appmanifest_7.acf"), atomically: true, encoding: .utf8)
        XCTAssertEqual(SteamAppIDFinder.appID(forProgramAt: steamapps.appendingPathComponent("common/Far Cry 4/bin/FarCry4.exe")), "298110")

        // nothing to go by
        try fm.createDirectory(at: root.appendingPathComponent("Plain"), withIntermediateDirectories: true)
        XCTAssertNil(SteamAppIDFinder.appID(forProgramAt: root.appendingPathComponent("Plain/app.exe")))
        XCTAssertNil(SteamAppIDFinder.digits("12ab"))
    }

    func testHideWineExportsIsOffAndSendsItsSwitchWhenOn() throws {
        var settings = PrefixSettings()
        XCTAssertFalse(settings.hideWineExports)
        XCTAssertTrue(settings.gameFixes)
        XCTAssertNil(settings.environmentVariables().first { $0.0 == "FINEWINE_HIDE_WINE_EXPORTS" })
        settings.hideWineExports = true
        XCTAssertEqual(settings.environmentVariables().first { $0.0 == "FINEWINE_HIDE_WINE_EXPORTS" }?.1, "1")
        XCTAssertNil(settings.environmentVariables(supporting: []).first { $0.0 == "FINEWINE_HIDE_WINE_EXPORTS" })
    }
}

final class StartupDialogTests: XCTestCase {
    func testCallOfDutyGamesHaveTheirStartupQuestionsAnswered() {
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "311210").startupDialogExecutables, ["BlackOps3.exe"])
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "7940").startupDialogExecutables, ["iw3sp.exe", "iw3mp.exe"])
        XCTAssertEqual(GameFixes.fixes(forSteamAppID: "476620").startupDialogExecutables, ["s2_mp64_ship.exe"])
        // Black Ops II Multiplayer has a heap switch from Proton's table too: it gets both.
        let bo2 = GameFixes.fixes(forSteamAppID: "202990")
        XCTAssertEqual(bo2.environment, ["WINE_HEAP_DELAY_FREE": "1"])
        XCTAssertEqual(bo2.startupDialogExecutables, ["t6mp.exe"])
        XCTAssertTrue(GameFixes.fixes(forSteamAppID: "553850").startupDialogExecutables.isEmpty)
        XCTAssertFalse(GameFixes(startupDialogExecutables: ["a.exe"]).isEmpty)
        // every entry names Windows programs, with no folder
        for (id, programs) in GameFixes.startupDialogsByApp {
            XCTAssertFalse(programs.isEmpty, id)
            for program in programs {
                XCTAssertTrue(program.lowercased().hasSuffix(".exe") && !program.contains("\\") && !program.contains("/"), program)
            }
        }
    }

    private struct Fixture {
        let sandbox = Sandbox()
        let runner = RecordingRunner()
        let service: PrefixService
        let runtime: WineRuntime

        init(answerer: Bool) {
            service = PrefixService(paths: sandbox.paths, runner: runner)
            let source = sandbox.makeRuntime(manifest: RuntimeManifest(id: "fw", name: "FineWine", version: "1", wineVersion: "11.21"))
            if answerer {
                sandbox.write("MZ", to: source.appendingPathComponent(WineRuntime.dialogAnswererPaths[1]))
                sandbox.write("MZ", to: source.appendingPathComponent(WineRuntime.dialogAnswererPaths[0]))
            }
            runtime = try! service.runtimes.installManaged(from: source)
        }

        func prefix(withGameAt windowsPath: String, steamAppID: String?, name: String = "CoD") throws -> Prefix {
            var prefix = try service.createPrefix(name: name, runtime: runtime)
            let path = windowsPath.dropFirst(3).replacingOccurrences(of: "\\", with: "/")
            sandbox.write("MZ", to: prefix.driveC.appendingPathComponent(path))
            if let steamAppID {
                sandbox.write(steamAppID, to: prefix.driveC.appendingPathComponent(path)
                    .deletingLastPathComponent().appendingPathComponent("steam_appid.txt"))
            }
            prefix.metadata.settings.startWineAhead = false
            return try service.addProgram(Program(name: "Game", windowsPath: windowsPath), to: prefix)
        }
    }

    func testTheAnswererStartsBesideAListedGameOnly() throws {
        let f = Fixture(answerer: true)
        let cod = try f.prefix(withGameAt: #"C:\Games\BO3\BlackOps3.exe"#, steamAppID: "311210")
        let planner = try f.service.planner(for: cod)
        let plan = try XCTUnwrap(try planner.dialogAnswererPlan(for: cod.metadata.programs[0]))
        // the ARM64 build comes first: it runs without the x64 emulator
        XCTAssertEqual(plan.arguments, [f.runtime.root.appendingPathComponent(WineRuntime.dialogAnswererPaths[0]).path, "BlackOps3.exe"])
        XCTAssertEqual(plan.executable.lastPathComponent, "wine")
        XCTAssertEqual(plan.environment["WINEPREFIX"], cod.directory.path)
        XCTAssertNil(plan.environment["FINEWINE_LOADER"], "the answerer is not a game")

        f.runner.started.removeAll()
        _ = try f.service.launch(programID: cod.metadata.programs[0].id, in: cod)
        XCTAssertEqual(f.runner.started.count, 2)
        XCTAssertEqual(f.runner.started[0].plan.arguments.first, #"C:\Games\BO3\BlackOps3.exe"#)
        XCTAssertEqual(f.runner.started[1].plan.arguments.last, "BlackOps3.exe")
        XCTAssertTrue(f.runner.started[1].logFile?.lastPathComponent.hasSuffix(" Game (start-up questions).log") == true)
        // the game keeps Windows message boxes: a Mac alert has no box for the answerer to click
        XCTAssertEqual(f.runner.started[0].plan.environment[LaunchPlanner.nativeMessageBoxesVariable], "0")

        // another game: nothing beside it, and its message boxes stay as the prefix sets them
        let other = try f.prefix(withGameAt: #"C:\Games\Other\Other.exe"#, steamAppID: "553850", name: "Other")
        XCTAssertNil(try f.service.planner(for: other).dialogAnswererPlan(for: other.metadata.programs[0]))
        XCTAssertNil(try f.service.planner(for: other).plan(for: other.metadata.programs[0])
            .environment[LaunchPlanner.nativeMessageBoxesVariable])
    }

    func testNoAnswererWithoutTheSettingOrTheRuntimesProgram() throws {
        let f = Fixture(answerer: true)
        var cod = try f.prefix(withGameAt: #"C:\Games\BO3\BlackOps3.exe"#, steamAppID: "311210")
        cod.metadata.settings.gameFixes = false
        XCTAssertNil(try f.service.planner(for: cod).dialogAnswererPlan(for: cod.metadata.programs[0]))

        let bare = Fixture(answerer: false)
        let plain = try bare.prefix(withGameAt: #"C:\Games\BO3\BlackOps3.exe"#, steamAppID: "311210")
        XCTAssertNil(bare.runtime.dialogAnswerer)
        XCTAssertNil(try bare.service.planner(for: plain).dialogAnswererPlan(for: plain.metadata.programs[0]))
        bare.runner.started.removeAll()
        _ = try bare.service.launch(programID: plain.metadata.programs[0].id, in: plain)
        XCTAssertEqual(bare.runner.started.count, 1)
    }

    func testTheAnswererIsEndedWithTheGameOnlyWhileItRuns() {
        // after it has ended by itself its pid may belong to another process of the user's
        var service = PrefixService(paths: Sandbox().paths, runner: RecordingRunner())
        let ended = LockedBox<[Int32]>([])
        service.endProcess = { pid in ended.set(ended.get() + [pid]) }
        let running = PrefixService.DialogAnswererRun(pid: 501, exited: LockedBox(false))
        let gone = PrefixService.DialogAnswererRun(pid: 502, exited: LockedBox(true))
        service.endDialogAnswerer(running)
        service.endDialogAnswerer(gone)
        service.endDialogAnswerer(nil)
        XCTAssertEqual(ended.get(), [501])
    }

    func testLaunchArgumentsGoByTheProgramsFileName() {
        XCTAssertEqual(GameFixes.launchArguments(forWindowsPath: #"C:\Program Files\GRYPHLINK\games\EndField Game\endfield.EXE"#),
                       ["-force-d3d11"])
        XCTAssertEqual(GameFixes.launchArguments(forWindowsPath: #"C:\Program Files\GRYPHLINK\Launcher.exe"#), [])
    }
}
