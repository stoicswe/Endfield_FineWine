import XCTest
@testable import FineWineCore

/// A runner whose started programs end at once, as `runForSteam` waits for them.
private final class EndingRunner: ProcessRunning, @unchecked Sendable {
    var ran: [LaunchPlan] = []
    var started: [LaunchPlan] = []
    func run(_ plan: LaunchPlan) throws -> ProcessResult {
        ran.append(plan)
        return ProcessResult(status: 0, output: "")
    }
    func start(_ plan: LaunchPlan, logFile: URL?, onExit: @escaping @Sendable (Int32) -> Void) throws -> Int32 {
        started.append(plan)
        onExit(7)
        return 1
    }
}

final class SteamPlayTests: XCTestCase {
    private func client(_ sandbox: Sandbox) -> SteamClient {
        let support = sandbox.root.appendingPathComponent("AppSupport")
        return SteamClient(root: support.appendingPathComponent("Steam"), applicationSupport: support)
    }

    /// A runtime with the bridge's three files in it.
    private func bridgedRuntime(_ sandbox: Sandbox, graphics: [String: GraphicsBackendSpec] = [:]) -> URL {
        let runtime = sandbox.makeRuntime(manifest: RuntimeManifest(id: "bridged", name: "Bridged", version: "1", wineVersion: "11.21",
                                                                    graphics: graphics))
        for file in ["wine/lsteamclient.dll", "wine/lsteamclient.so", "steam/steam.exe", "steam/lsteamclient.dll"] {
            sandbox.write(file, to: runtime.appendingPathComponent("lib/steam-bridge/\(file)"))
        }
        return runtime
    }

    private func valve(_ sandbox: Sandbox, contents: [String: String]) -> ValveClientFiles {
        var valve = ValveClientFiles(directory: sandbox.paths.valveClientFiles)
        valve.files = contents.keys.sorted().map { name in
            let digest = SHA256Hex.of(Data(contents[name]!.utf8))
            return .init(name: name, package: "pkg", pathInPackage: "inner/" + name, sha256: digest)
        }
        return valve
    }

    func testToolIsInstalledBesideOthersAndRemovedWithoutTouchingThem() throws {
        let sandbox = Sandbox()
        let client = client(sandbox)
        sandbox.write("theirs", to: client.toolsDirectory.appendingPathComponent("notproton-26.3/run"))
        let tool = SteamTool(client: client)
        XCTAssertFalse(tool.isInstalled)

        let app = URL(fileURLWithPath: "/Applications/Fine'Wine.app")
        try tool.install(app: app)
        XCTAssertTrue(tool.isInstalled)
        XCTAssertEqual(tool.appPath, app.path)
        XCTAssertEqual(tool.directory.lastPathComponent, "finewine-proton")
        // not a name the other tools clean up, and one Steam maps Cloud folders for
        XCTAssertFalse(SteamTool.name.hasPrefix("notproton"))
        XCTAssertFalse(SteamTool.name.hasPrefix("bridgeplay"))
        XCTAssertTrue(SteamTool.name.contains("proton"))
        let declaration = try String(contentsOf: tool.directory.appendingPathComponent("compatibilitytool.vdf"), encoding: .utf8)
        XCTAssertTrue(declaration.contains("\"finewine-proton\""))
        XCTAssertTrue(declaration.contains("\"to_oslist\" \"macos\""))
        let run = tool.directory.appendingPathComponent("run")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: run.path))
        let script = try String(contentsOf: run, encoding: .utf8)
        XCTAssertTrue(script.contains(#"'/Applications/Fine'\''Wine.app'"#), "the app's path is quoted for the shell")
        XCTAssertTrue(script.contains("--steam-run \"$@\""))

        // the script is valid shell and answers Steam's question about the prefix folder
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/bin/sh")
        check.arguments = [run.path, "getcompatpath"]
        check.environment = ["STEAM_COMPAT_DATA_PATH": "/some/where"]
        let pipe = Pipe()
        check.standardOutput = pipe
        try check.run()
        check.waitUntilExit()
        XCTAssertEqual(check.terminationStatus, 0)
        XCTAssertEqual(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), "/some/where\n")

        // a file someone else put in the folder keeps the folder
        sandbox.write("x", to: tool.directory.appendingPathComponent("notes.txt"))
        try tool.remove()
        XCTAssertFalse(tool.isInstalled)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tool.directory.appendingPathComponent("notes.txt").path))
        try FileManager.default.removeItem(at: tool.directory.appendingPathComponent("notes.txt"))
        try tool.install(app: app)
        try tool.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: tool.directory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: client.toolsDirectory.appendingPathComponent("notproton-26.3/run").path))
    }

    func testClientFindsEnablersAndGameNames() throws {
        let sandbox = Sandbox()
        let client = client(sandbox)
        XCTAssertFalse(client.isInstalled)
        XCTAssertEqual(client.steamPlayEnablers, [])
        sandbox.write("""
        "AppState"
        {
        \t"appid"\t\t"2739990"
        \t"name"\t\t"Mahjong Soul"
        \t"installdir"\t\t"Mahjong Soul"
        }
        """, to: client.root.appendingPathComponent("steamapps/appmanifest_2739990.acf"))
        sandbox.write("x", to: client.toolsDirectory.appendingPathComponent("bridgeplay-proton-winecx/run"))
        sandbox.write("1", to: client.applicationSupport.appendingPathComponent("notproton/dylib.version"))
        XCTAssertTrue(client.isInstalled)
        XCTAssertEqual(client.steamPlayEnablers, ["NotProton", "Bridgeplay"])
        XCTAssertEqual(client.appName(appID: "2739990", installPath: nil), "Mahjong Soul")
        XCTAssertNil(client.appName(appID: "1", installPath: nil))
        // a game in another Steam library: the manifest is two folders above the game
        let library = sandbox.root.appendingPathComponent("Drive/SteamLibrary/steamapps")
        sandbox.write("\"AppState\"\n{\n\t\"name\"\t\t\"Other Game\"\n}\n", to: library.appendingPathComponent("appmanifest_42.acf"))
        XCTAssertEqual(client.appName(appID: "42", installPath: library.appendingPathComponent("common/Other Game")), "Other Game")
    }

    func testAGamesPictureIsTakenFromSteamsLibraryCache() {
        let sandbox = Sandbox()
        let client = client(sandbox)
        let cache = client.root.appendingPathComponent("appcache/librarycache")
        XCTAssertNil(client.artwork(appID: "620"))
        // only the small icon, named by its hash
        sandbox.write("i", to: cache.appendingPathComponent("620/77f1478d.jpg"))
        sandbox.write("h", to: cache.appendingPathComponent("620/header.jpg"))
        XCTAssertEqual(client.artwork(appID: "620")?.lastPathComponent, "77f1478d.jpg")
        // the portrait cover wins, also in a folder of its own (newer Steam)
        sandbox.write("c", to: cache.appendingPathComponent("620/82aaec80/library_capsule.jpg"))
        XCTAssertEqual(client.artwork(appID: "620")?.lastPathComponent, "library_capsule.jpg")
        sandbox.write("c", to: cache.appendingPathComponent("620/library_600x900.jpg"))
        XCTAssertEqual(client.artwork(appID: "620")?.lastPathComponent, "library_600x900.jpg")
    }

    func testGamesWhoseLaunchOptionsSteamCannotStartAreFound() throws {
        let sandbox = Sandbox()
        let client = client(sandbox)
        XCTAssertEqual(client.launchOptionProblems(forTool: SteamTool.name), [])
        sandbox.write("\"AppState\"\n{\n\t\"name\"\t\t\"Portal 2\"\n}\n", to: client.root.appendingPathComponent("steamapps/appmanifest_620.acf"))
        func block(_ id: String, _ lines: String...) -> String { "\t\"\(id)\"\n\t{\n" + lines.map { "\t\t\($0)\n" }.joined() + "\t}\n" }
        sandbox.write("\"InstallConfigStore\"\n{\n\t\"CompatToolMapping\"\n\t{\n"
            + block("400", "\"name\"\t\t\"finewine-proton\"", "\"config\"\t\t\"\"")
            + block("620", "\"name\"\t\t\"finewine-proton\"")
            + block("730", "\"name\"\t\t\"notproton-26.3\"")
            + "\t}\n}\n", to: client.root.appendingPathComponent("config/config.vdf"))
        sandbox.write("\"UserLocalConfigStore\"\n{\n\t\"apps\"\n\t{\n"
            + block("400", "\"LaunchOptions\"\t\t\"-novid %command%\"")
            + block("620", "\"LastPlayed\"\t\t\"1\"", "\"LaunchOptions\"\t\t\"NOTPROTON_RETINA=1 WINEMSYNC=1 %command%\"")
            + block("730", "\"LaunchOptions\"\t\t\"WINEMSYNC=1 %command%\"")
            + "\t}\n}\n", to: client.root.appendingPathComponent("userdata/1234/config/localconfig.vdf"))
        // Portal 2 is FineWine's and begins with NAME=value; Portal's options are arguments;
        // the third game is another tool's.
        XCTAssertEqual(client.launchOptionProblems(forTool: SteamTool.name),
                       [SteamClient.LaunchOptionProblem(appID: "620", name: "Portal 2", options: "NOTPROTON_RETINA=1 WINEMSYNC=1 %command%")])
        // before a game is switched to FineWine: the third game would break once it is
        XCTAssertEqual(client.launchOptionProblem(appID: "730")?.options, "WINEMSYNC=1 %command%")
        XCTAssertNil(client.launchOptionProblem(appID: "400"))
        XCTAssertNil(client.launchOptionProblem(appID: "999"))
    }

    func testLaunchOptionsSteamCannotStartWithoutAShell() {
        for (options, breaks) in [("A_1=x %command%", true), ("env WINEDEBUG=-all %command%", true),
                                  ("\tenv %command%", true), ("%command% -novid", false),
                                  ("-w=800 %command%", false), ("environment %command%", false), ("", false)] {
            XCTAssertEqual(SteamClient.steamCannotStart(options), breaks, options)
        }
    }

    func testTheGameIsShutDownWhenSteamEndsTheLauncher() throws {
        let sandbox = Sandbox()
        // stands in for wineserver: writes down that it was asked to shut the prefix down
        let server = sandbox.root.appendingPathComponent("wineserver")
        sandbox.write("#!/bin/sh\necho \"$1 $WINEPREFIX\" > \"$MARK\"\n", to: server)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: server.path)
        func marker(_ name: String) -> URL { sandbox.root.appendingPathComponent(name) }
        func wait(for file: URL, seconds: Double) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if FileManager.default.fileExists(atPath: file.path) { return true }
                usleep(50_000)
            }
            return false
        }

        // The launcher goes away (its end of the pipe closes): the prefix is shut down.
        let gone = marker("gone")
        let watcher = try XCTUnwrap(PrefixService.startStopWatcher(server: server, environment: ["MARK": gone.path, "WINEPREFIX": "/the/prefix"]))
        usleep(300_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path), "nothing happens while the launcher lives")
        try watcher.hold.fileHandleForWriting.close()
        XCTAssertTrue(wait(for: gone, seconds: 5))
        XCTAssertEqual(try String(contentsOf: gone, encoding: .utf8), "-k /the/prefix\n")

        // The game ended by itself: the watcher is told to go and does nothing.
        let ended = marker("ended")
        let second = try XCTUnwrap(PrefixService.startStopWatcher(server: server, environment: ["MARK": ended.path, "WINEPREFIX": "/the/prefix"]))
        usleep(300_000)
        second.cancel()
        second.process.waitUntilExit()
        XCTAssertFalse(wait(for: ended, seconds: 1))
        XCTAssertNil(PrefixService.startStopWatcher(server: nil, environment: [:]))
    }

    func testValveFilesAreAdoptedOnlyWhenTheyAreTheRightOnes() throws {
        let sandbox = Sandbox()
        let valve = valve(sandbox, contents: ["steamclient64.dll": "client", "tier0_s64.dll": "tier0"])
        XCTAssertEqual(valve.missing().map(\.name), ["steamclient64.dll", "tier0_s64.dll"])
        let theirs = sandbox.root.appendingPathComponent("their-bridge")
        sandbox.write("client", to: theirs.appendingPathComponent("steamclient64.dll"))
        sandbox.write("another build", to: theirs.appendingPathComponent("tier0_s64.dll"))
        XCTAssertEqual(try valve.adopt(from: [sandbox.root.appendingPathComponent("nowhere"), theirs]), 1)
        XCTAssertEqual(valve.missing().map(\.name), ["tier0_s64.dll"])
        XCTAssertFalse(valve.isComplete)
    }

    func testValveFilesAreFetchedCheckedAndTakenOutOfThePackage() throws {
        let sandbox = Sandbox()
        // a real zip, made with the system's zip, served by a stand-in for the download
        let staging = sandbox.root.appendingPathComponent("zip-src")
        sandbox.write("client", to: staging.appendingPathComponent("inner/steamclient64.dll"))
        let archive = sandbox.root.appendingPathComponent("package.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "-r", archive.path, "inner"]
        zip.currentDirectoryURL = staging
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)

        var valve = valve(sandbox, contents: ["steamclient64.dll": "client"])
        valve.packages = [.init(id: "pkg", fileName: "package.zip.abc", sha256: try XCTUnwrap(ValveClientFiles.sha256(of: archive)))]
        let asked = LockedBox<[URL]>([])
        valve.download = { url, file in
            asked.set(asked.get() + [url])
            try FileManager.default.copyItem(at: archive, to: file)
        }
        try valve.ensure(adoptingFrom: [])
        XCTAssertTrue(valve.isComplete)
        XCTAssertEqual(asked.get().map(\.lastPathComponent), ["package.zip.abc"])
        XCTAssertEqual(asked.get().first?.host, URL(string: ValveClientFiles.servers[0])?.host)
        // nothing is fetched again once the files are there
        try valve.ensure(adoptingFrom: [])
        XCTAssertEqual(asked.get().count, 1)

        // a package that is not the pinned one is refused, from every server
        var wrong = self.valve(sandbox, contents: ["tier0_s64.dll": "tier0"])
        wrong.packages = [.init(id: "pkg", fileName: "package.zip.abc", sha256: String(repeating: "0", count: 64))]
        wrong.download = valve.download
        XCTAssertThrowsError(try wrong.fetch())
        XCTAssertFalse(wrong.isComplete)
    }

    func testALaunchIsReadFromWhatSteamPasses() throws {
        let env = ["SteamAppId": "2739990", "STEAM_COMPAT_INSTALL_PATH": "/lib/steamapps/common/Game",
                   "STEAM_COMPAT_CLIENT_INSTALL_PATH": "/steam", "SteamUser": "someone", "PATH": "/usr/bin",
                   "ENABLE_VK_LAYER_VALVE_steam_overlay_1": "1"]
        let run = try XCTUnwrap(SteamRun.parse(arguments: ["waitforexitandrun", "/lib/steamapps/common/Game/Game.exe", "-windowed"], environment: env))
        XCTAssertEqual(run.verb, .waitForExitAndRun)
        XCTAssertEqual(run.appID, "2739990")
        XCTAssertEqual(run.arguments, ["-windowed"])
        XCTAssertEqual(run.steamEnvironment.keys.sorted(),
                       ["ENABLE_VK_LAYER_VALVE_steam_overlay_1", "STEAM_COMPAT_CLIENT_INSTALL_PATH", "STEAM_COMPAT_INSTALL_PATH", "SteamAppId", "SteamUser"])
        XCTAssertNil(try SteamRun.parse(arguments: ["getnativepath", "x"], environment: env))

        // The program runs in the folder Steam started the tool in: the install-script
        // evaluator's script path is relative to the client's MacOS folder, not its own.
        let macOS = URL(fileURLWithPath: "/Steam/Steam.AppBundle/Steam/Contents/MacOS", isDirectory: true)
        let evaluator = try XCTUnwrap(SteamRun.parse(
            arguments: ["run", macOS.path + "/legacycompat/iscriptevaluator.exe", #"legacycompat\evaluatorscript_1.vdf"#],
            environment: env, startDirectory: macOS))
        XCTAssertEqual(evaluator.workingDirectory.path, macOS.path)
        // unknown or the root: the program's own folder, as before
        XCTAssertEqual(try XCTUnwrap(SteamRun.parse(arguments: ["run", "/g/Game.exe"], environment: env)).workingDirectory.path, "/g")
        XCTAssertEqual(try XCTUnwrap(SteamRun.parse(arguments: ["run", "/g/Game.exe"], environment: env,
                                                    startDirectory: URL(fileURLWithPath: "/"))).workingDirectory.path, "/g")
        XCTAssertThrowsError(try SteamRun.parse(arguments: ["run"], environment: env))
        XCTAssertThrowsError(try SteamRun.parse(arguments: ["run", "/x.exe"], environment: ["PATH": "/usr/bin"]))

        XCTAssertEqual(SteamRun.prefixName(for: "Game: The Sequel", appID: "5", taken: []), "Game  The Sequel")
        XCTAssertEqual(SteamRun.prefixName(for: nil, appID: "5", taken: []), "Steam 5")
        XCTAssertEqual(SteamRun.prefixName(for: "Game", appID: "5", taken: ["game"]), "Game (Steam)")
        XCTAssertEqual(SteamRun.prefixName(for: "Game", appID: "5", taken: ["Game", "Game (Steam)"]), "Game (Steam 2)")
    }

    func testSteamsHelpersAreNotListedAndTheGameIsStartedThroughSteam() throws {
        let sandbox = Sandbox()
        let store = RuntimeStore(paths: sandbox.paths, bundledRoot: nil)
        _ = try store.installManaged(from: bridgedRuntime(sandbox))
        let service = PrefixService(paths: sandbox.paths, runner: EndingRunner(), runtimes: store)
        let client = client(sandbox)
        let gameFolder = client.root.appendingPathComponent("steamapps/common/Palworld")
        let game = gameFolder.appendingPathComponent("Palworld.exe")
        sandbox.write("MZ", to: game)
        sandbox.write("\"AppState\"\n{\n\t\"name\"\t\t\"Palworld\"\n}\n", to: client.root.appendingPathComponent("steamapps/appmanifest_1623730.acf"))
        let evaluator = client.root.appendingPathComponent("Steam.AppBundle/Steam/Contents/MacOS/legacycompat/iscriptevaluator.exe")
        sandbox.write("MZ", to: evaluator)
        let env = ["SteamAppId": "1623730", "STEAM_COMPAT_INSTALL_PATH": gameFolder.path]

        XCTAssertTrue(SteamRun.isSteamHelper(evaluator, installPath: gameFolder))
        XCTAssertTrue(SteamRun.isSteamHelper(evaluator, installPath: nil))
        XCTAssertTrue(SteamRun.isSteamHelper(client.root.appendingPathComponent("steamapps/common/Steamworks Shared/_CommonRedist/vcredist/2022/VC_redist.x64.exe"), installPath: gameFolder))
        XCTAssertFalse(SteamRun.isSteamHelper(game, installPath: gameFolder))
        XCTAssertFalse(SteamRun.isSteamHelper(gameFolder.appendingPathComponent("Pal/Binaries/Win64/Palworld-Win64-Shipping.exe"), installPath: gameFolder))

        // Steam runs its install-script evaluator before the game: it runs, but is not listed
        let first = try XCTUnwrap(SteamRun.parse(arguments: ["run", evaluator.path, "--get-current-step", "1623730"], environment: env))
        let (prefix, helper) = try service.prepareSteamPrefix(for: first, client: client)
        XCTAssertEqual(prefix.name, "Palworld")
        XCTAssertTrue(prefix.metadata.programs.isEmpty)
        XCTAssertEqual(helper.name, "iscriptevaluator")
        let second = try XCTUnwrap(SteamRun.parse(arguments: ["waitforexitandrun", game.path], environment: env))
        let (listed, program) = try service.prepareSteamPrefix(for: second, client: client)
        XCTAssertEqual(listed.metadata.programs.map(\.name), ["Palworld"])

        // an entry for the evaluator listed by an earlier FineWine is taken out again
        var old = listed
        old.metadata.programs.insert(Program(name: "Palworld", windowsPath: helper.windowsPath), at: 0)
        try service.prefixes.save(old)
        let again = try service.prepareSteamPrefix(for: second, client: client)
        XCTAssertEqual(again.prefix.metadata.programs.map(\.id), [program.id])

        // FineWine starts the game through Steam; other prefixes' programs as before
        XCTAssertEqual(service.steamLaunchURL(for: program, in: again.prefix)?.absoluteString, "steam://rungameid/1623730")
        XCTAssertNil(service.steamLaunchURL(for: helper, in: again.prefix))
        var plain = again.prefix
        plain.metadata.steamAppID = nil
        XCTAssertNil(service.steamLaunchURL(for: program, in: plain))
        XCTAssertNil(SteamRun.steamLaunchURL(appID: "12; rm"))
    }

    func testAGameGetsAPrefixOfItsOwnAndIsStartedThroughTheBridge() throws {
        let sandbox = Sandbox()
        let store = RuntimeStore(paths: sandbox.paths, bundledRoot: nil)
        _ = try store.installManaged(from: bridgedRuntime(sandbox))
        let runner = EndingRunner()
        let service = PrefixService(paths: sandbox.paths, runner: runner, runtimes: store)
        XCTAssertNotNil(service.steamRuntime())

        let client = client(sandbox)
        let game = client.root.appendingPathComponent("steamapps/common/Mahjong Soul/Game.exe")
        sandbox.write("MZ", to: game)
        sandbox.write("\"AppState\"\n{\n\t\"name\"\t\t\"Mahjong Soul\"\n}\n", to: client.root.appendingPathComponent("steamapps/appmanifest_2739990.acf"))
        // Valve's files are there already, as another tool's copy
        let valve = valve(sandbox, contents: ["steamclient64.dll": "client"])

        let env = ["SteamAppId": "2739990", "STEAM_COMPAT_INSTALL_PATH": game.deletingLastPathComponent().path,
                   "STEAM_COMPAT_CLIENT_INSTALL_PATH": "/steam/client", "WINEDLLPATH": "/evil"]
        let run = try XCTUnwrap(SteamRun.parse(arguments: ["waitforexitandrun", game.path, "-windowed"], environment: env))

        let (prefix, program) = try service.prepareSteamPrefix(for: run, client: client)
        XCTAssertEqual(prefix.name, "Mahjong Soul")
        XCTAssertEqual(prefix.metadata.steamAppID, "2739990")
        XCTAssertEqual(program.name, "Mahjong Soul")
        XCTAssertTrue(program.windowsPath.hasPrefix("Z:\\"))
        // the same game again: the same prefix and the same entry
        let again = try service.prepareSteamPrefix(for: run, client: client)
        XCTAssertEqual(again.prefix.id, prefix.id)
        XCTAssertEqual(again.program.id, program.id)
        XCTAssertEqual(service.prefixes.list().count, 1)
        XCTAssertEqual(service.steamPrefix(appID: "2739990")?.id, prefix.id)

        // without Valve's files there is nothing to stage the game against
        XCTAssertThrowsError(try service.stageSteamBridge(from: try service.runtime(for: prefix), valve: valve, in: prefix))
        sandbox.write("client", to: valve.directory.appendingPathComponent("steamclient64.dll"))
        try service.stageSteamBridge(from: try service.runtime(for: prefix), valve: valve, in: prefix)
        let steamFolder = prefix.directory.appendingPathComponent(SteamRun.steamFolderInPrefix)
        for file in ["steam.exe", "lsteamclient.dll", "steamclient64.dll"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: steamFolder.appendingPathComponent(file).path), file)
        }

        let plan = try service.steamLaunchPlan(for: run, program: program, in: prefix)
        XCTAssertEqual(plan.arguments, [SteamRun.helperWindowsPath, program.windowsPath, "-windowed"])
        XCTAssertEqual(plan.environment[SteamRun.bridgeVariable], "1")
        XCTAssertEqual(plan.environment["SteamAppId"], "2739990")
        // Steam left SteamGameId out: the game gets it anyway, for the runtime's single-game cases
        XCTAssertEqual(plan.environment["SteamGameId"], "2739990")
        // ...but not what Steam starts with `run` (a game's install scripts, just before the
        // game): with SteamGameId its steam.exe joins Steam as the game, and Steam then refused
        // the game's own start as "already running"
        var script = run
        script.verb = .run
        let scriptPlan = try service.steamLaunchPlan(for: script, program: program, in: prefix)
        XCTAssertNil(scriptPlan.environment["SteamGameId"])
        XCTAssertEqual(plan.environment["STEAM_COMPAT_CLIENT_INSTALL_PATH"], "/steam/client")
        XCTAssertEqual(plan.environment["WINEPREFIX"], prefix.directory.path)
        // A Steam game gets the prefix's own settings like any other program: the Metal HUD
        // can be shown and hidden, and a game is run as DPI aware.
        XCTAssertEqual(plan.environment["MTL_HUD_ENABLED"], "1")
        XCTAssertEqual(plan.environment[LaunchPlanner.dpiAwareVariable], "1")
        let dllPath = try XCTUnwrap(plan.environment["WINEDLLPATH"])
        XCTAssertTrue(dllPath.hasSuffix("lib/steam-bridge/wine"), dllPath)
        XCTAssertFalse(dllPath.contains("/evil"), "only Steam's own variables are passed on")
        XCTAssertEqual(plan.workingDirectory?.path, game.deletingLastPathComponent().path)
        // the overlay helper is named only when the runtime has it
        XCTAssertNil(plan.environment[SteamRun.overlayShimVariable])
        let runtimeRoot = try service.runtime(for: prefix).root
        sandbox.write("shim", to: runtimeRoot.appendingPathComponent("lib/steam-bridge/overlay-shim.dylib"))
        let withShim = try service.steamLaunchPlan(for: run, program: program, in: prefix)
        XCTAssertEqual(withShim.environment[SteamRun.overlayShimVariable],
                       runtimeRoot.appendingPathComponent("lib/steam-bridge/overlay-shim.dylib").path)
    }

    func testAGameStartedBySteamKeepsVkd3dProtonFirstOnTheDLLPath() throws {
        let sandbox = Sandbox()
        let store = RuntimeStore(paths: sandbox.paths, bundledRoot: nil)
        // the bridged runtime, with DXMT, KosmicKrisp and vkd3d-proton as well
        let source = sandbox.makeRuntime(manifest: RuntimeManifest(
            id: "bridged", name: "Bridged", version: "1", wineVersion: "11.21",
            graphics: ["dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: [:]),
                       WineRuntime.kosmicKrispKey: GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:]),
                       WineRuntime.vkd3dProtonKey: GraphicsBackendSpec(dllPath: "lib/vkd3d-proton", overrides: [:])]))
        for file in ["wine/lsteamclient.dll", "wine/lsteamclient.so", "steam/steam.exe", "steam/lsteamclient.dll"] {
            sandbox.write(file, to: source.appendingPathComponent("lib/steam-bridge/\(file)"))
        }
        sandbox.write("dylib", to: source.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"))
        for dll in WineRuntime.vkd3dProtonFiles { sandbox.write("MZ", to: source.appendingPathComponent("lib/vkd3d-proton/\(dll)")) }
        let runtime = try store.installManaged(from: source)
        try XCTSkipIf(!runtime.offers(.kosmickrisp), "this Mac runs a macOS older than 26")
        var service = PrefixService(paths: sandbox.paths, runner: EndingRunner(), runtimes: store)
        // the prefix made as on macOS 15, on MoltenVK (on 26 a new prefix is made on KosmicKrisp)
        service.macOSMajorVersion = 15

        let client = client(sandbox)
        let game = client.root.appendingPathComponent("steamapps/common/Game/Game.exe")
        sandbox.write("MZ", to: game)
        let env = ["SteamAppId": "50748879", "STEAM_COMPAT_INSTALL_PATH": game.deletingLastPathComponent().path,
                   "STEAM_COMPAT_CLIENT_INSTALL_PATH": "/steam/client", "FINEWINE_VULKAN_DRIVER": "moltenvk"]
        let run = try XCTUnwrap(SteamRun.parse(arguments: ["waitforexitandrun", game.path], environment: env))
        var (prefix, program) = try service.prepareSteamPrefix(for: run, client: client)
        let lib = { (name: String) in runtime.root.appendingPathComponent("lib/\(name)").path }

        // as the prefix is made: MoltenVK and Wine's vkd3d, the bridge after DXMT as before
        var plan = try service.steamLaunchPlan(for: run, program: program, in: prefix)
        XCTAssertEqual(plan.environment["WINEDLLPATH"], lib("dxmt") + ":" + lib("steam-bridge/wine"))
        XCTAssertNil(plan.environment["FINEWINE_VULKAN_DRIVER"], "only Steam's own variables are passed on")
        XCTAssertEqual(plan.environment["FINEWINE_DLSS"], "1")

        prefix.metadata.settings.vulkanDriver = .kosmickrisp
        prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        plan = try service.steamLaunchPlan(for: run, program: program, in: prefix)
        XCTAssertEqual(plan.environment["WINEDLLPATH"],
                       [lib("vkd3d-proton"), lib("dxmt"), lib("steam-bridge/wine")].joined(separator: ":"))
        XCTAssertEqual(plan.environment["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        XCTAssertNil(plan.environment["FINEWINE_DLSS"])
        XCTAssertEqual(plan.environment["VKD3D_SHADER_CACHE_PATH"],
                       WindowsPath.windowsPath(for: ShaderCaches.vkd3dProtonDirectory(inPrefix: prefix.directory), inPrefix: prefix.directory))
        XCTAssertTrue(plan.notes.contains("FineWine: Vulkan driver: KosmicKrisp. Direct3D 12: vkd3d-proton."), "\(plan.notes)")

        // what Steam starts has the cache's folder made for it
        XCTAssertFalse(FileManager.default.fileExists(atPath: ShaderCaches.vkd3dProtonDirectory(inPrefix: prefix.directory).path))
        _ = try service.steamStartPlan(for: run, program: program, in: prefix)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ShaderCaches.vkd3dProtonDirectory(inPrefix: prefix.directory).path))
    }

    /// A prefix Steam makes is a new prefix: on macOS 26 it is made on KosmicKrisp. With Debug
    /// logging on, the game's plan carries the launch's folder.
    func testASteamPrefixIsNewAndCarriesTheDebugLogFolder() throws {
        let sandbox = Sandbox()
        let store = RuntimeStore(paths: sandbox.paths, bundledRoot: nil)
        let source = sandbox.makeRuntime(manifest: RuntimeManifest(
            id: "bridged", name: "Bridged", version: "1", wineVersion: "11.21",
            graphics: ["dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: [:]),
                       WineRuntime.kosmicKrispKey: GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:]),
                       WineRuntime.vkd3dProtonKey: GraphicsBackendSpec(dllPath: "lib/vkd3d-proton", overrides: [:])]))
        for file in ["wine/lsteamclient.dll", "wine/lsteamclient.so", "steam/steam.exe", "steam/lsteamclient.dll"] {
            sandbox.write(file, to: source.appendingPathComponent("lib/steam-bridge/\(file)"))
        }
        sandbox.write("x\u{0}FineWine log files %n %p\u{0}", to: source.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"))
        for dll in WineRuntime.vkd3dProtonFiles { sandbox.write("MZ", to: source.appendingPathComponent("lib/vkd3d-proton/\(dll)")) }
        _ = try store.installManaged(from: source)
        var service = PrefixService(paths: sandbox.paths, runner: EndingRunner(), runtimes: store)
        service.macOSMajorVersion = 26

        let client = client(sandbox)
        let game = client.root.appendingPathComponent("steamapps/common/Game/Game.exe")
        sandbox.write("MZ", to: game)
        let env = ["SteamAppId": "50748880", "STEAM_COMPAT_INSTALL_PATH": game.deletingLastPathComponent().path,
                   "STEAM_COMPAT_CLIENT_INSTALL_PATH": "/steam/client"]
        let run = try XCTUnwrap(SteamRun.parse(arguments: ["waitforexitandrun", game.path], environment: env))
        var (prefix, program) = try service.prepareSteamPrefix(for: run, client: client)
        XCTAssertEqual(prefix.metadata.settings.vulkanDriver, .kosmickrisp)
        XCTAssertEqual(prefix.metadata.settings.direct3D12Backend, .vkd3dProton)
        try XCTSkipIf(ProcessInfo.processInfo.operatingSystemVersion.majorVersion < VulkanDriver.kosmicKrispMinimumMacOS,
                      "this Mac runs a macOS older than 26")

        prefix.metadata.settings.debugLogging = true
        let folder = sandbox.root.appendingPathComponent("Logs/x/2026-11-30 10.00.00 Game debug")
        var plan = try service.steamLaunchPlan(for: run, program: program, in: prefix)
        XCTAssertNil(plan.environment["DXMT_LOG_PATH"])
        plan = try service.steamStartPlan(for: run, program: program, in: prefix, debugLogFolder: folder)
        XCTAssertEqual(plan.environment["DXMT_LOG_PATH"], WindowsPath.windowsPath(for: folder, inPrefix: prefix.directory))
        XCTAssertEqual(plan.environment["VKD3D_LOG_FILE"], WindowsPath.windowsPath(for: folder.appendingPathComponent("vkd3d-proton.log"), inPrefix: prefix.directory))
        XCTAssertEqual(plan.environment["MESA_LOG_FILE"], folder.path + "/kosmickrisp-%n-%p.log")
        XCTAssertEqual(plan.environment[SteamRun.bridgeVariable], "1")
        XCTAssertTrue(plan.notes.contains("FineWine: debug logging is on; layer logs: \(folder.path)"), "\(plan.notes)")
    }
}

enum SHA256Hex {
    static func of(_ data: Data) -> String {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sha-\(UUID().uuidString)")
        try? data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return ValveClientFiles.sha256(of: file) ?? ""
    }
}

extension SteamPlayTests {

    // MARK: Settings chosen in Steam

    func testSteamSettingsAreReadFromBothLaunchOptionForms() throws {
        let env = ["SteamAppId": "5", "FINEWINE_HUD": "1", "FINEWINE_VULKAN": "kosmickrisp", "FINEWINE_HOME": "/sandbox"]
        let run = try XCTUnwrap(SteamRun.parse(arguments: ["waitforexitandrun", "/g/Game.exe", "-windowed",
                                                           "FINEWINE_VULKAN=moltenvk", "FINEWINE_TYPO=1", "-dx11"],
                                               environment: env))
        // FINEWINE_* words are never the game's, known or not
        XCTAssertEqual(run.arguments, ["-windowed", "-dx11"])
        // only known names are taken from the environment (FINEWINE_HOME is not a setting);
        // a word after the program wins over the environment
        let values = Dictionary(uniqueKeysWithValues: run.settingValues.map { ($0.name, $0.value) })
        XCTAssertEqual(values, ["FINEWINE_HUD": "1", "FINEWINE_VULKAN": "moltenvk", "FINEWINE_TYPO": "1"])
        // lower-case or malformed words stay the game's
        XCTAssertNil(SteamGameSettings.assignment("finewine_hud=1"))
        XCTAssertNil(SteamGameSettings.assignment("FINEWINE_=1"))
        XCTAssertNil(SteamGameSettings.assignment("FINEWINE_HUD"))
    }

    func testSteamSettingsApplyOnTopOfThePrefixAndWaitForAnIdlePrefix() {
        let sandbox = Sandbox()
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "11.21"),
                                  root: sandbox.root, kind: .managed)
        var stored = PrefixSettings()
        stored.syncMode = .msync
        stored.vulkanDriver = .moltenvk
        let values: [(name: String, value: String)] = [
            ("FINEWINE_HUD", "on"), ("FINEWINE_SYNC", "standard"), ("FINEWINE_VULKAN", "kk"),
            ("FINEWINE_D3D12", "vkd3d-proton"), ("FINEWINE_RENDER_SCALE", "67%"), ("FINEWINE_GRAPHICS", "metal"),
            ("FINEWINE_DLSS", ""), ("FINEWINE_NOPE", "1"), ("FINEWINE_FULLSCREEN", "space"),
        ]
        let idle = SteamGameSettings.apply(values, to: stored, runtime: runtime, prefixIsBusy: false)
        XCTAssertTrue(idle.settings.metalHUD)
        XCTAssertEqual(idle.settings.syncMode, .standard)
        XCTAssertEqual(idle.settings.vulkanDriver, .kosmickrisp)
        XCTAssertEqual(idle.settings.direct3D12Backend, .vkd3dProton)
        XCTAssertEqual(idle.settings.effectiveRenderScale, 67)
        XCTAssertEqual(idle.settings.graphicsBackend, stored.graphicsBackend, "an unknown value changes nothing")
        XCTAssertEqual(idle.settings.dlssThroughMetalFX, stored.dlssThroughMetalFX, "an empty value is Default")
        XCTAssertTrue(idle.log.contains { $0.hasPrefix("FINEWINE_GRAPHICS=metal: ignored") }, idle.log.joined(separator: "\n"))
        XCTAssertTrue(idle.log.contains { $0.hasPrefix("FINEWINE_NOPE=1: ignored") })
        XCTAssertTrue(idle.log.contains("FINEWINE_FULLSCREEN=space: the prefix has this already"))

        // with something running, the whole-prefix settings stay; the rest still apply
        let busy = SteamGameSettings.apply(values, to: stored, runtime: runtime, prefixIsBusy: true)
        XCTAssertEqual(busy.settings.syncMode, .msync)
        XCTAssertEqual(busy.settings.vulkanDriver, .moltenvk)
        XCTAssertTrue(busy.settings.metalHUD)
        XCTAssertEqual(busy.log.filter { $0.contains("still running") }.count, 2)

        // switching a render size off, and MetalFX back on
        var scaled = PrefixSettings()
        scaled.metalFXUpscaling = false
        scaled.renderSizeEnabled = true
        let off = SteamGameSettings.apply([("FINEWINE_RENDER_SCALE", "off"), ("FINEWINE_METALFX", "1")],
                                          to: scaled, runtime: runtime, prefixIsBusy: false)
        XCTAssertNil(off.settings.effectiveRenderScale)
        XCTAssertTrue(off.settings.metalFXUpscaling)
    }

    func testASteamLaunchUsesItsSettingsWithoutChangingThePrefix() throws {
        let sandbox = Sandbox()
        let store = RuntimeStore(paths: sandbox.paths, bundledRoot: nil)
        let runtime = try store.installManaged(from: bridgedRuntime(sandbox, graphics: [
            "dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: ["d3d11": "n,b"]),
            "dxvk-d3d9": GraphicsBackendSpec(dllPath: "lib/dxvk", overrides: [:]),
        ]))
        var service = PrefixService(paths: sandbox.paths, runner: EndingRunner(), runtimes: store)
        let processes = LockedBox<[Int32]>([])
        service.findProcesses = { _ in processes.get() }
        let client = self.client(sandbox)
        let game = client.root.appendingPathComponent("steamapps/common/Game/Game.exe")
        sandbox.write("MZ", to: game)
        let env = ["SteamAppId": "77", "STEAM_COMPAT_INSTALL_PATH": game.deletingLastPathComponent().path,
                   "FINEWINE_HUD": "1", "FINEWINE_SYNC": "standard", "FINEWINE_GRAPHICS": "dxvk"]
        // Steam's own arguments for the game (and the user's after %command%) reach it in order
        let run = try XCTUnwrap(SteamRun.parse(arguments: ["waitforexitandrun", game.path, "-applaunch", "FINEWINE_DLSS=0",
                                                           "-screen-width", "1920", "+connect", "a=b"], environment: env))
        let (prefix, program) = try service.prepareSteamPrefix(for: run, client: client)
        XCTAssertFalse(prefix.metadata.settings.metalHUD)
        XCTAssertEqual(prefix.metadata.settings.syncMode, .msync)

        let lines = LockedBox<[String]>([])
        let launched = service.steamLaunchPrefix(prefix, values: run.settingValues, runtime: runtime) { line in
            lines.update { $0.append(line) }
        }
        let plan = try service.steamLaunchPlan(for: run, program: program, in: launched)
        XCTAssertEqual(plan.environment["FINEWINE_METAL_HUD"], "1")
        XCTAssertNil(plan.environment["WINEMSYNC"], "MSync off for this launch")
        XCTAssertEqual(Array(plan.arguments.suffix(5)), ["-applaunch", "-screen-width", "1920", "+connect", "a=b"])
        XCTAssertTrue(lines.get().contains("Steam setting FINEWINE_GRAPHICS=dxvk: ignored, runtime Bridged does not provide it for Direct3D 10/11; using dxmt"))
        XCTAssertTrue(plan.environment["WINEDLLPATH"]?.hasPrefix(runtime.root.appendingPathComponent("lib/dxmt").path + ":") == true)
        XCTAssertTrue(plan.environment["WINEDLLOVERRIDES"]?.contains("d3d11=n,b") == true)
        // nothing was saved
        let reread = try XCTUnwrap(service.steamPrefix(appID: "77"))
        XCTAssertFalse(reread.metadata.settings.metalHUD)
        XCTAssertEqual(reread.metadata.settings.syncMode, .msync)

        // something already running in the prefix: MSync stays as the prefix has it
        processes.set([42])
        let busy = service.steamLaunchPrefix(prefix, values: run.settingValues, runtime: runtime, log: nil)
        XCTAssertEqual(busy.metadata.settings.syncMode, .msync)
        XCTAssertTrue(busy.metadata.settings.metalHUD)
    }

    func testSteamGraphicsOverridesRespectTheRuntimeAndKeepTheStoredChoice() {
        let sandbox = Sandbox()
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "Custom", version: "1", wineVersion: "11.21", graphics: [
            "dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: [:]),
            "dxvk": GraphicsBackendSpec(dllPath: "lib/dxvk-d3d11", overrides: ["d3d11": "n,b"]),
        ]), root: sandbox.root, kind: .managed)
        var stored = PrefixSettings()
        stored.graphicsBackend = .wined3d
        func apply(_ value: String) -> SteamGameSettings.Outcome {
            SteamGameSettings.apply([("FINEWINE_GRAPHICS", value)], to: stored, runtime: runtime, prefixIsBusy: false)
        }
        let rejected = apply("d3dmetal")
        XCTAssertEqual(rejected.settings.graphicsBackend, .wined3d)
        XCTAssertEqual(rejected.log, ["FINEWINE_GRAPHICS=d3dmetal: ignored, D3DMetal is not a FineWine runtime backend; using wined3d for Direct3D 10/11"])

        let accepted = apply("dxvk")
        XCTAssertEqual(accepted.log, ["FINEWINE_GRAPHICS=dxvk: applied for this launch"])
        let prefix = Prefix(metadata: PrefixMetadata(name: "P", runtimeID: runtime.id, settings: accepted.settings),
                            directory: sandbox.root)
        XCTAssertEqual(LaunchPlanner(runtime: runtime, prefix: prefix).environment()["WINEDLLPATH"],
                       runtime.root.appendingPathComponent("lib/dxvk-d3d11").path)
    }

    func testNotProtonGetsAPluginFileItAccepts() throws {
        let sandbox = Sandbox()
        let client = self.client(sandbox)
        let page = NotProtonSettingsPage(client: client, fallbackLanguage: "en")
        XCTAssertEqual(page.language, "en")
        XCTAssertEqual(page.state, NotProtonSettingsPage.State.noNotProton)
        XCTAssertThrowsError(try page.install())

        let support = client.applicationSupport.appendingPathComponent("notproton")
        sandbox.write("1.2.7\n", to: support.appendingPathComponent("dylib.version"))
        XCTAssertEqual(page.state, NotProtonSettingsPage.State.notProtonTooOld("1.2.7"))
        XCTAssertThrowsError(try page.install())
        for (version, ok) in [("1.2.9", true), ("1.2.10", true), ("1.3", true), ("2.0.0", true), ("1.2.8", false), ("1.1.99", false)] {
            XCTAssertEqual(NotProtonSettingsPage.isSupported(version), ok, version)
        }

        sandbox.write("1.2.9\n", to: support.appendingPathComponent("dylib.version"))
        XCTAssertEqual(page.state, NotProtonSettingsPage.State.off)
        try page.install()
        XCTAssertEqual(page.state, NotProtonSettingsPage.State.on)
        XCTAssertEqual(page.file.lastPathComponent, "50-finewine.conf")
        XCTAssertEqual(page.file.deletingLastPathComponent().lastPathComponent, "plugins")

        // The file keeps to NotProton's grammar (dylib/feats/conf.c and its filter for a tool
        // that is not its own): ids NOTPROTON_ENV_ + [A-Z0-9_], lists of at most 16 values,
        // at most 32 rows and 4 KB a row, one value per line.
        let text = try String(contentsOf: page.file, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix(NotProtonSettingsPage.marker))
        let sections = text.components(separatedBy: "\n[").dropFirst()
        XCTAssertEqual(sections.count, SteamGameSettings.all.filter(\.onSteamPage).count)
        XCTAssertLessThanOrEqual(sections.count, 12, "keep room for the user's own plugins")
        for section in sections {
            let id = String(section.prefix { $0 != "]" })
            XCTAssertNotNil(id.range(of: "^NOTPROTON_ENV_FINEWINE_[A-Z0-9_]+$", options: .regularExpression), id)
            XCTAssertLessThan(section.utf8.count, 4096, id)
            let lines = section.split(separator: "\n").dropFirst()
            XCTAssertTrue(lines.contains("tools       = finewine-proton"), id)
            XCTAssertTrue(lines.contains("section     = dev"), id)
            XCTAssertTrue(lines.contains("type        = choice"), id)
            let choices = lines.filter { $0.hasPrefix("choice") }
            XCTAssertTrue((1...16).contains(choices.count), id)
            for line in lines where !line.hasPrefix("#") {
                XCTAssertNotNil(line.range(of: "^[a-z_]+ += .+$", options: .regularExpression), "\(id): \(line)")
            }
            // every value offered is one FineWine accepts back
            let setting = try XCTUnwrap(SteamGameSettings.setting(named: String(id.dropFirst("NOTPROTON_ENV_".count))))
            for choice in choices {
                let value = choice.components(separatedBy: " = ")[1]
                XCTAssertEqual(SteamGameSettings.normalized(setting, value), value, id)
            }
        }

        // refresh rewrites a stale file, and removes it when NotProton went back to an old version
        try Data((NotProtonSettingsPage.marker + "\nstale").utf8).write(to: page.file)
        page.refresh()
        XCTAssertEqual(try String(contentsOf: page.file, encoding: .utf8), NotProtonSettingsPage.contents(language: "en"))
        sandbox.write("1.2.8", to: support.appendingPathComponent("dylib.version"))
        page.refresh()
        XCTAssertFalse(page.isInstalled)

        // a file of the same name that is not FineWine's is left alone
        sandbox.write("[NOTPROTON_ENV_SOMEONE]\nlabel = x\n", to: page.file)
        try page.remove()
        XCTAssertTrue(page.isInstalled)
    }

    func testTheSteamPageIsWrittenInSteamsLanguageFromTheStringsFiles() throws {
        let sandbox = Sandbox()
        let client = self.client(sandbox)
        let registry = client.root.appendingPathComponent("registry.vdf")
        func steamLanguage(_ name: String) {
            sandbox.write("\"Registry\"\n{\n\t\"HKCU\"\n\t{\n\t\t\"Software\"\n\t\t{\n\t\t\t\"Valve\"\n\t\t\t{\n\t\t\t\t\"Steam\"\n\t\t\t\t{\n\t\t\t\t\t\"language\"\t\t\"\(name)\"\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n", to: registry)
        }
        // no Steam language yet: FineWine's own
        XCTAssertEqual(client.textLanguage(fallback: "ko"), "ko")
        steamLanguage("japanese")
        XCTAssertEqual(client.uiLanguage, "japanese")
        XCTAssertEqual(NotProtonSettingsPage(client: client, fallbackLanguage: "en").language, "ja")
        // a Steam language FineWine has no strings for falls back; a new .lproj would be found
        steamLanguage("brazilian")
        XCTAssertEqual(client.textLanguage(fallback: "en", hasStrings: { $0 == "zh-Hans" }), "en")
        XCTAssertEqual(client.textLanguage(fallback: "en", hasStrings: { $0 == "pt" }), "pt")
        XCTAssertEqual(client.textLanguage(fallback: "en", hasStrings: { ["pt", "pt-BR"].contains($0) }), "pt-BR")

        // The text comes from the strings files of that language, not FineWine's own language.
        let japanese = NotProtonSettingsPage.contents(language: "ja")
        let english = NotProtonSettingsPage.contents(language: "en")
        let jaHUD = LanguageManager.shared.tr("config.metal_hud_title", language: "ja")
        XCTAssertNotEqual(jaHUD, "config.metal_hud_title")
        XCTAssertTrue(japanese.contains("label       = " + jaHUD))
        XCTAssertTrue(english.contains("label       = " + LanguageManager.shared.tr("config.metal_hud_title", language: "en")))
        XCTAssertNotEqual(japanese, english)
        XCTAssertTrue(japanese.contains(LanguageManager.shared.tr("steamsettings.whole_prefix_note", language: "ja")))
        XCTAssertTrue(japanese.contains(PrefixSettings.reportedGPUName), "the GPU name is filled in")
        XCTAssertFalse(japanese.contains("%@"))
    }

    /// Every language FineWine has strings for has every text the Steam page uses, so that a
    /// gamer reads all of it in their language (a missing one would show in English).
    func testEveryLanguageHasTheSteamPagesTexts() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/FineWineCore/Resources").standardizedFileURL
        let folders = try FileManager.default.contentsOfDirectory(atPath: resources.path).filter { $0.hasSuffix(".lproj") }
        XCTAssertGreaterThanOrEqual(folders.count, 6)
        let keys = SteamGameSettings.stringKeys
        XCTAssertGreaterThan(keys.count, 20)
        for folder in folders {
            let data = try Data(contentsOf: resources.appendingPathComponent(folder).appendingPathComponent("Localizable.strings"))
            let table = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String], folder)
            let missing = keys.filter { (table[$0] ?? "").isEmpty }.sorted()
            XCTAssertEqual(missing, [], "\(folder) lacks texts shown on Steam's page")
        }
    }
}
