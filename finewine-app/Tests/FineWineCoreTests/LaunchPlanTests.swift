import XCTest
@testable import FineWineCore

/// The entry every launch has: Microsoft's Visual C++ libraries first, the runtime's as fallback.
let defaultVisualCpp = LaunchPlanner.defaultVisualCppEntry(LaunchPlanner.visualCppLibraries)

final class LaunchPlannerTests: XCTestCase {
    private struct Fixture {
        let sandbox = Sandbox()
        var runtime: WineRuntime
        var prefix: Prefix

        init(graphics: [String: GraphicsBackendSpec] = [:]) {
            let root = sandbox.makeRuntime()
            runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "11.21",
                                                            graphics: graphics), root: root, kind: .managed)
            let dir = sandbox.root.appendingPathComponent("pfx")
            try! FileManager.default.createDirectory(at: dir.appendingPathComponent("drive_c/Game"), withIntermediateDirectories: true)
            prefix = Prefix(metadata: PrefixMetadata(name: "P", runtimeID: "r"), directory: dir)
        }

        func planner(base: [String: String] = ["PATH": "/usr/bin", "HOME": "/Users/me"]) -> LaunchPlanner {
            LaunchPlanner(runtime: runtime, prefix: prefix, baseEnvironment: base)
        }
    }

    func testBaseEnvironment() {
        let f = Fixture()
        let env = f.planner().environment()
        XCTAssertEqual(env["WINEPREFIX"], f.prefix.directory.path)
        XCTAssertEqual(env["WINESERVER"], f.runtime.root.appendingPathComponent("bin/wineserver").path)
        XCTAssertEqual(env["PATH"], f.runtime.root.appendingPathComponent("bin").path + ":/usr/bin")
        XCTAssertEqual(env["HOME"], "/Users/me")
        XCTAssertEqual(env["WINEDEBUG"], "-all")
        XCTAssertEqual(env["WINEDLLOVERRIDES"], "winemenubuilder.exe=d;" + defaultVisualCpp)
        XCTAssertEqual(env["DYLD_FALLBACK_LIBRARY_PATH"], f.runtime.root.appendingPathComponent("lib").path + ":/usr/local/lib:/usr/lib")
        XCTAssertNil(env["WINEDLLPATH"])
    }

    func testOnlyAllowListedVariablesAreInherited() {
        let f = Fixture()
        let env = f.planner(base: ["PATH": "/bin", "DYLD_INSERT_LIBRARIES": "/evil.dylib", "WINEPREFIX": "/other",
                                   "WINEDLLOVERRIDES": "x=n", "SECRET_TOKEN": "s", "LANG": "ja_JP.UTF-8"]).environment()
        XCTAssertNil(env["DYLD_INSERT_LIBRARIES"])
        XCTAssertNil(env["SECRET_TOKEN"])
        XCTAssertEqual(env["WINEPREFIX"], f.prefix.directory.path)
        XCTAssertEqual(env["WINEDLLOVERRIDES"], "winemenubuilder.exe=d;" + defaultVisualCpp)
        XCTAssertEqual(env["LANG"], "ja_JP.UTF-8")
    }

    func testMissingPATHGetsADefault() {
        let f = Fixture()
        XCTAssertTrue(f.planner(base: [:]).environment()["PATH"]!.hasSuffix(":/usr/bin:/bin"))
    }

    func testGraphicsBackendFromTheRuntimeManifest() throws {
        let dxmt = GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: ["dxgi": "n,b", "d3d11": "n,b"])
        var f = Fixture(graphics: ["dxmt": dxmt, "dxvk-d3d9": Self.allDirect3D9["dxvk-d3d9"]!])
        let program = Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#)
        let expectedEnvironment = f.planner().environment()
        XCTAssertEqual(expectedEnvironment["WINEDLLPATH"], f.runtime.root.appendingPathComponent("lib/dxmt").path)
        XCTAssertEqual(expectedEnvironment["WINEDLLOVERRIDES"], "winemenubuilder.exe=d;d3d11=n,b;dxgi=n,b;" + defaultVisualCpp)
        XCTAssertEqual(expectedEnvironment["DXMT_ENABLE_NVEXT"], "1")

        // DXVK's Direct3D 9 entry does not satisfy a stored Direct3D 10/11 selection.
        f.prefix.metadata.settings.graphicsBackend = .dxvk
        let fallback = try f.planner().plan(for: program)
        XCTAssertEqual(f.planner().environment(), expectedEnvironment)
        XCTAssertEqual(fallback.environment["WINEDLLPATH"], expectedEnvironment["WINEDLLPATH"])
        XCTAssertEqual(f.planner().activeGraphicsSpec, dxmt)
        XCTAssertTrue(fallback.notes.contains("FineWine: runtime R does not provide dxvk for Direct3D 10/11; using dxmt."))

        // An explicit WineD3D selection must not be replaced by DXMT.
        f.prefix.metadata.settings.graphicsBackend = .wined3d
        let wineD3D = f.planner().environment()
        XCTAssertNil(wineD3D["WINEDLLPATH"])
        XCTAssertNil(wineD3D["DXMT_ENABLE_NVEXT"])
        XCTAssertEqual(wineD3D["WINEDLLOVERRIDES"], "winemenubuilder.exe=d;" + defaultVisualCpp)
    }

    func testUnavailableDXMTFallsBackToWhatTheRuntimeProvides() throws {
        let dxvk = GraphicsBackendSpec(dllPath: "lib/dxvk-d3d11", overrides: ["d3d11": "n,b"])
        let custom = Fixture(graphics: ["dxvk": dxvk])
        XCTAssertEqual(custom.planner().environment()["WINEDLLPATH"], custom.runtime.root.appendingPathComponent(dxvk.dllPath).path)
        XCTAssertNil(custom.planner().environment()["DXMT_ENABLE_NVEXT"])

        let plain = Fixture()
        let plan = try plain.planner().plan(for: Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#))
        XCTAssertNil(plan.environment["WINEDLLPATH"])
        XCTAssertTrue(plan.notes.contains("FineWine: runtime R does not provide dxmt for Direct3D 10/11; using wined3d."))
    }

    private static let allDirect3D9 = ["dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: [:]),
                                       "dxvk-d3d9": GraphicsBackendSpec(dllPath: "lib/dxvk", overrides: [:]),
                                       "mtld3d-d3d9": GraphicsBackendSpec(dllPath: "lib/mtld3d", overrides: [:])]
    private static let dxvkVariables = ["FINEWINE_DXVK_FEATURES", "DXVK_LOG_LEVEL", "DXVK_STATE_CACHE_PATH"]

    func testDirect3D9StaysWithWineD3DByDefault() {
        let f = Fixture(graphics: Self.allDirect3D9)
        let env = f.planner().environment()
        XCTAssertEqual(env["WINEDLLPATH"], f.runtime.root.appendingPathComponent("lib/dxmt").path, "WineD3D by default")
        for name in Self.dxvkVariables + ["MTLD3D_CONFIG"] { XCTAssertNil(env[name], name) }
    }

    func testDirect3D9OnVulkanPutsDXVKBeforeWinesDirect3DWhenTheRuntimeHasIt() {
        var f = Fixture(graphics: Self.allDirect3D9)
        f.prefix.metadata.settings.direct3D9Backend = .dxvk
        let env = f.planner().environment()
        XCTAssertEqual(env["WINEDLLPATH"], f.runtime.root.appendingPathComponent("lib/dxvk").path + ":"
                       + f.runtime.root.appendingPathComponent("lib/dxmt").path, "DXMT keeps Direct3D 10 and 11")
        XCTAssertEqual(env["FINEWINE_DXVK_FEATURES"], "1", "DXVK does not start without them")
        XCTAssertEqual(env["DXVK_LOG_LEVEL"], "none", "no log files next to the game")
        XCTAssertEqual(env["DXVK_STATE_CACHE_PATH"],
                       WindowsPath.windowsPath(for: f.prefix.directory.appendingPathComponent(".finewine-dxvk-cache"), inPrefix: f.prefix.directory),
                       "its shader cache in the prefix, where FineWine can clear it")
        XCTAssertNil(env["WINE_D3D_CONFIG"], "it is not WineD3D's Vulkan renderer")
        XCTAssertNil(env["MTLD3D_CONFIG"])
    }

    func testDirect3D9OnMetalPutsMtld3dFirstWithItsLogsInThePrefix() {
        var f = Fixture(graphics: Self.allDirect3D9)
        f.prefix.metadata.settings.direct3D9Backend = .mtld3d
        let env = f.planner().environment()
        XCTAssertEqual(env["WINEDLLPATH"], f.runtime.root.appendingPathComponent("lib/mtld3d").path + ":"
                       + f.runtime.root.appendingPathComponent("lib/dxmt").path)
        let logs = WindowsPath.windowsPath(for: f.prefix.directory.appendingPathComponent(".finewine-mtld3d-logs"),
                                           inPrefix: f.prefix.directory)
        XCTAssertTrue(logs.hasPrefix("Z:\\"), "a Windows path, which mtld3d maps itself: \(logs)")
        XCTAssertEqual(env["MTLD3D_CONFIG"], "log.dir=" + logs)
        for name in Self.dxvkVariables { XCTAssertNil(env[name], name) }

        // The user's own keys come after FineWine's and win: mtld3d takes a key's last value.
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "MTLD3D_CONFIG", value: "cursor.scale=2")]
        let withUsers = f.planner().environment(extra: [EnvironmentVariable(name: "MTLD3D_CONFIG", value: "log.dir=logs")])
        // The program's replaces the prefix's, as other variables do.
        XCTAssertEqual(withUsers["MTLD3D_CONFIG"], "log.dir=\(logs);log.dir=logs")
        let prefixOnly = f.planner().environment()
        XCTAssertEqual(prefixOnly["MTLD3D_CONFIG"], "log.dir=\(logs);cursor.scale=2")
    }

    func testTheUsersMtld3dConfigPassesThroughWithAnotherChoice() {
        var f = Fixture(graphics: Self.allDirect3D9)
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "MTLD3D_CONFIG", value: "cursor.scale=2")]
        XCTAssertEqual(f.planner().environment()["MTLD3D_CONFIG"], "cursor.scale=2")
    }

    func testARuntimeWithoutTheDirect3D9ChoiceLeavesItToWineD3D() {
        for backend in [Direct3D9Backend.dxvk, .mtld3d] {
            var plain = Fixture(graphics: ["dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: [:])])
            plain.prefix.metadata.settings.direct3D9Backend = backend
            XCTAssertFalse(plain.runtime.offers(backend))
            XCTAssertTrue(plain.runtime.offers(.wined3d))
            let env = plain.planner().environment()
            XCTAssertEqual(env["WINEDLLPATH"], plain.runtime.root.appendingPathComponent("lib/dxmt").path, "\(backend)")
            for name in Self.dxvkVariables + ["MTLD3D_CONFIG"] { XCTAssertNil(env[name], "\(backend): \(name)") }
        }
        // Each needs its own entry: DXVK's says nothing of mtld3d.
        var dxvkOnly = Fixture(graphics: ["dxvk-d3d9": GraphicsBackendSpec(dllPath: "lib/dxvk", overrides: [:])])
        dxvkOnly.prefix.metadata.settings.direct3D9Backend = .mtld3d
        XCTAssertNil(dxvkOnly.planner().environment()["WINEDLLPATH"])
        XCTAssertTrue(dxvkOnly.runtime.offers(.dxvk))
        XCTAssertFalse(dxvkOnly.runtime.offers(.mtld3d))
    }

    func testSettingsAndUserOverridesReachTheEnvironment() {
        var f = Fixture()
        f.prefix.metadata.settings.syncMode = .msync
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "WINEDLLOVERRIDES", value: "dinput8=n,b"),
                                                  EnvironmentVariable(name: "DXMT_LOG_LEVEL", value: "info")]
        let env = f.planner().environment(extra: [EnvironmentVariable(name: "DXMT_LOG_LEVEL", value: "debug"),
                                                  EnvironmentVariable(name: "not valid", value: "x")])
        XCTAssertEqual(env["WINEMSYNC"], "1")
        XCTAssertEqual(env["WINEDLLOVERRIDES"], "winemenubuilder.exe=d;dinput8=n,b;" + defaultVisualCpp)
        XCTAssertEqual(env["DXMT_LOG_LEVEL"], "debug", "a program's own variable beats the prefix's")
        XCTAssertNil(env["not valid"])
    }

    func testProgramPlan() throws {
        let f = Fixture()
        let program = Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#, arguments: ["-windowed"],
                              environment: [EnvironmentVariable(name: "GAME_FLAG", value: "1")])
        let plan = try f.planner().plan(for: program)
        XCTAssertEqual(plan.executable, f.runtime.wineBinary)
        XCTAssertEqual(plan.arguments, [#"C:\Game\Game.exe"#, "-windowed"])
        XCTAssertEqual(plan.workingDirectory?.resolvingSymlinksInPath().path,
                       f.prefix.directory.appendingPathComponent("drive_c/Game").resolvingSymlinksInPath().path)
        XCTAssertEqual(plan.environment["GAME_FLAG"], "1")
    }

    func testAProgramsDualSenseVariablesAreLeftOutAndLogged() throws {
        var f = Fixture()
        f.prefix.metadata.settings.dualSenseXInput = .rumble
        let program = Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#,
                              environment: [EnvironmentVariable(name: "FINEWINE_DS_XINPUT", value: "pad"),
                                            EnvironmentVariable(name: "FINEWINE_DS_EDGE", value: "dualsense"),
                                            EnvironmentVariable(name: "GAME_FLAG", value: "1")])
        let plan = try f.planner().plan(for: program)
        XCTAssertEqual(plan.environment["FINEWINE_DS_XINPUT"], "rumble", "the prefix's value, which winebus sees too")
        XCTAssertNil(plan.environment["FINEWINE_DS_EDGE"])
        XCTAssertEqual(plan.environment["GAME_FLAG"], "1")
        XCTAssertEqual(plan.notes.filter { $0.contains("left out") }.count, 2)
        XCTAssertTrue(plan.notes.contains { $0.contains("FINEWINE_DS_EDGE") })
        XCTAssertEqual(LaunchPlanner.programVariables(program).dropped, ["FINEWINE_DS_XINPUT", "FINEWINE_DS_EDGE"])
    }

    func testStartWritesThePlansNotesAtTheTopOfTheLog() throws {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("fw-\(UUID().uuidString)/run.log")
        defer { try? FileManager.default.removeItem(at: log.deletingLastPathComponent()) }
        let exited = expectation(description: "process exits")
        let plan = LaunchPlan(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo logged"], environment: [:],
                              notes: ["FineWine: a note"])
        _ = try SystemProcessRunner().start(plan, logFile: log) { _ in exited.fulfill() }
        wait(for: [exited], timeout: 10)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "FineWine: a note\nlogged\n")
    }

    func testProgramPlanFallsBackToThePrefixWhenTheFolderIsMissing() throws {
        let f = Fixture()
        let plan = try f.planner().plan(for: Program(name: "G", windowsPath: #"C:\Missing\g.exe"#))
        XCTAssertEqual(plan.workingDirectory, f.prefix.directory)
    }

    func testExplicitWorkingDirectoryWins() throws {
        let f = Fixture()
        try FileManager.default.createDirectory(at: f.prefix.directory.appendingPathComponent("drive_c/Saves"),
                                                withIntermediateDirectories: true)
        let plan = try f.planner().plan(for: Program(name: "G", windowsPath: #"C:\Game\g.exe"#, workingDirectory: #"C:\Saves"#))
        XCTAssertTrue(plan.workingDirectory!.path.hasSuffix("drive_c/Saves"))
    }

    func testGameArgumentsApplyOnlyToTheGamesProgram() throws {
        var f = Fixture()
        let planner = f.planner()
        XCTAssertEqual(try planner.plan(for: Program(name: "E", windowsPath: #"C:\Game\Endfield.exe"#, arguments: ["-x"])).arguments,
                       [#"C:\Game\Endfield.exe"#, "-force-d3d11", "-x"])
        XCTAssertEqual(try planner.plan(for: Program(name: "L", windowsPath: #"C:\Game\Launcher.exe"#)).arguments,
                       [#"C:\Game\Launcher.exe"#])
        // Not repeated when the program already passes it.
        XCTAssertEqual(try planner.plan(for: Program(name: "E", windowsPath: #"C:\Game\Endfield.exe"#, arguments: ["-force-d3d11"])).arguments,
                       [#"C:\Game\Endfield.exe"#, "-force-d3d11"])
        // Not added with Game fixes off.
        f.prefix.metadata.settings.gameFixes = false
        XCTAssertEqual(try f.planner().plan(for: Program(name: "E", windowsPath: #"C:\Game\Endfield.exe"#)).arguments,
                       [#"C:\Game\Endfield.exe"#])
    }

    func testToolPlans() throws {
        let f = Fixture()
        XCTAssertEqual(try f.planner().plan(for: WineTool.winecfg).arguments, ["winecfg"])
        XCTAssertEqual(try f.planner().plan(for: WineTool.regedit).arguments, ["regedit"])
        XCTAssertEqual(try f.planner().plan(for: WineTool.cmd).arguments, ["start", "cmd.exe"])
        for tool in WineTool.allCases {
            XCTAssertFalse(tool.displayName.isEmpty)
            XCTAssertFalse(tool.summary.isEmpty)
            XCTAssertEqual(try f.planner().plan(for: tool).workingDirectory, f.prefix.directory)
        }
    }

    func testWinebootRegistryImportAndKillPlans() throws {
        let f = Fixture()
        XCTAssertEqual(try f.planner().plan(for: WinebootAction.initialize).arguments, ["wineboot", "--init"])
        XCTAssertEqual(try f.planner().plan(for: WinebootAction.restart).arguments, ["wineboot", "--restart"])
        XCTAssertEqual(try f.planner().plan(for: WinebootAction.shutdown).arguments,
                       ["wineboot", "--shutdown", "--end-session"])
        // Setting a prefix up must not stop on Wine's Mono and Gecko download prompts.
        XCTAssertEqual(try f.planner().plan(for: WinebootAction.initialize).environment["WINEDLLOVERRIDES"],
                       "winemenubuilder.exe=d;" + defaultVisualCpp + ";mscoree=d;mshtml=d")
        XCTAssertEqual(try f.planner().plan(for: WinebootAction.update).environment["WINEDLLOVERRIDES"],
                       "winemenubuilder.exe=d;" + defaultVisualCpp + ";mscoree=d;mshtml=d")
        XCTAssertEqual(try f.planner().plan(for: WinebootAction.restart).environment["WINEDLLOVERRIDES"],
                       "winemenubuilder.exe=d;" + defaultVisualCpp, "other wineboot actions are left alone")
        // Only the first-time setup leaves out wineboot's own wait window (FineWine shows its own).
        XCTAssertEqual(try f.planner().plan(for: WinebootAction.initialize).environment[LaunchPlanner.winebootWaitVariable], "0")
        XCTAssertNil(try f.planner().plan(for: WinebootAction.update).environment[LaunchPlanner.winebootWaitVariable])
        XCTAssertNil(try f.planner().plan(for: WinebootAction.restart).environment[LaunchPlanner.winebootWaitVariable])
        XCTAssertEqual(try f.planner().plan(importingRegistryFile: URL(fileURLWithPath: "/tmp/a.reg")).arguments,
                       ["regedit", "/S", "/tmp/a.reg"])
        let kill = try f.planner().killPlan()
        XCTAssertEqual(kill.executable, f.runtime.wineserverBinary)
        XCTAssertEqual(kill.arguments, ["-k"])
        XCTAssertEqual(kill.environment["WINEPREFIX"], f.prefix.directory.path)
    }

    func testInstallerPlans() throws {
        let f = Fixture()
        let exe = try f.planner().plan(forExecutableAt: URL(fileURLWithPath: "/Users/me/Downloads/Setup.exe"), arguments: ["/S"])
        XCTAssertEqual(exe.arguments, ["/Users/me/Downloads/Setup.exe", "/S"])
        XCTAssertEqual(exe.workingDirectory?.path, "/Users/me/Downloads")
        let msi = try f.planner().plan(forExecutableAt: URL(fileURLWithPath: "/Users/me/Downloads/Thing.MSI"))
        XCTAssertEqual(msi.arguments, ["msiexec", "/i", "/Users/me/Downloads/Thing.MSI"])
    }

    func testLanguageForNonUnicodeProgramsSetsTheCodePageLocale() {
        var f = Fixture()
        let base = ["PATH": "/usr/bin", "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8"]
        // automatic: whatever FineWine was started with goes through
        var env = f.planner(base: base).environment()
        XCTAssertNil(env["LC_CTYPE"])
        XCTAssertEqual(env["LC_ALL"], "en_US.UTF-8")
        // a language: LC_CTYPE says it, LC_ALL (which would override it) is dropped, and LANG,
        // which Wine's interface language comes from, stays
        f.prefix.metadata.settings.nonUnicodeLanguage = .japanese
        env = f.planner(base: base).environment()
        XCTAssertEqual(env["LC_CTYPE"], "ja_JP.UTF-8")
        XCTAssertNil(env["LC_ALL"])
        XCTAssertEqual(env["LANG"], "en_US.UTF-8")
    }

    func testPlansFailClearlyWithoutWine() {
        let sandbox = Sandbox()
        let root = sandbox.makeRuntime(wine: false, server: false)
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "Broken", version: "", wineVersion: ""),
                                  root: root, kind: .managed)
        let planner = LaunchPlanner(runtime: runtime, prefix: Prefix(metadata: PrefixMetadata(name: "P"),
                                                                     directory: sandbox.root), baseEnvironment: [:])
        XCTAssertThrowsError(try planner.plan(for: WineTool.winecfg)) { XCTAssertTrue($0.localizedDescription.contains("Broken")) }
        XCTAssertThrowsError(try planner.killPlan())
    }
}

final class SystemProcessRunnerTests: XCTestCase {
    func testRunCapturesOutputStatusEnvironmentAndDirectory() throws {
        let dir = realTemporaryDirectory()
        let plan = LaunchPlan(executable: URL(fileURLWithPath: "/bin/sh"),
                              arguments: ["-c", "echo \"$FW_VALUE\"; pwd; echo err >&2; exit 3"],
                              environment: ["FW_VALUE": "hello", "PATH": "/usr/bin:/bin"], workingDirectory: dir)
        let result = try SystemProcessRunner().run(plan)
        XCTAssertEqual(result.status, 3)
        XCTAssertEqual(result.output.split(separator: "\n").map(String.init).sorted(), [dir.path, "err", "hello"].sorted())
    }

    func testARunThatDiscardsOutputDoesNotWaitForWhatItLeavesBehind() throws {
        // As Wine's server started to stay: the program ends, a process it started keeps its
        // standard error.
        let plan = LaunchPlan(executable: URL(fileURLWithPath: "/bin/sh"),
                              arguments: ["-c", "sleep 5 & exit 2"],
                              environment: ["PATH": "/usr/bin:/bin"], discardsOutput: true)
        let start = Date()
        let result = try SystemProcessRunner().run(plan)
        XCTAssertEqual(result.status, 2)
        XCTAssertEqual(result.output, "")
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
    }

    func testRunDoesNotInheritTheParentEnvironment() throws {
        setenv("FW_LEAK_CHECK", "leaked", 1)
        defer { unsetenv("FW_LEAK_CHECK") }
        let plan = LaunchPlan(executable: URL(fileURLWithPath: "/usr/bin/env"), arguments: [], environment: ["ONLY": "this"])
        XCTAssertEqual(try SystemProcessRunner().run(plan).output.trimmingCharacters(in: .whitespacesAndNewlines), "ONLY=this")
    }

    func testRunHandlesOutputLargerThanAPipeBuffer() throws {
        let plan = LaunchPlan(executable: URL(fileURLWithPath: "/bin/sh"),
                              arguments: ["-c", "i=0; while [ $i -lt 20000 ]; do echo 0123456789; i=$((i+1)); done"],
                              environment: [:])
        XCTAssertEqual(try SystemProcessRunner().run(plan).output.utf8.count, 220_000)
    }

    func testStartWritesALogAndReportsTheExitStatus() throws {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("fw-\(UUID().uuidString)/sub/run.log")
        defer { try? FileManager.default.removeItem(at: log.deletingLastPathComponent().deletingLastPathComponent()) }
        let exited = expectation(description: "process exits")
        let plan = LaunchPlan(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo logged; exit 7"], environment: [:])
        let pid = try SystemProcessRunner().start(plan, logFile: log) { status in
            XCTAssertEqual(status, 7)
            exited.fulfill()
        }
        XCTAssertGreaterThan(pid, 0)
        wait(for: [exited], timeout: 10)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "logged\n")
    }

    func testMissingExecutableThrows() {
        let plan = LaunchPlan(executable: URL(fileURLWithPath: "/nonexistent/wine"), arguments: [], environment: [:])
        XCTAssertThrowsError(try SystemProcessRunner().run(plan))
        XCTAssertThrowsError(try SystemProcessRunner().start(plan, logFile: nil) { _ in })
    }
}
