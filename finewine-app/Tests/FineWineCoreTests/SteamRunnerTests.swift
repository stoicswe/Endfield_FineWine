import XCTest
@testable import FineWineCore

/// Steam games in a prefix on a runner (S9 shape B): FineWine's side of `channel.v1` and
/// `play.v1` (Seemless finewine-runner.md §2A.9, §2A.11) against the bash stand-in runner, with
/// stand-ins for the bridge's Mac programs (fwsteam-proxy, fwsteam-send).
final class SteamRunnerTests: XCTestCase {
    override func setUp() {
        super.setUp()
        RunnerHelloCache.shared.forget()
    }

    let appID = "2739990"

    struct Setup {
        var sandbox: Sandbox
        var service: PrefixService
        var fake: FakeRunner
        var prefix: Prefix
        var steam: SteamClient
        var game: URL
        var exe: URL
        var vm: URL
    }

    /// A Wine runtime with the Steam bridge and the bridge across a VM (stand-ins), the fake
    /// runner, a Steam library with one game, and the game's prefix on the runner, with no
    /// target chosen.
    private func setUp(_ sandbox: Sandbox, gameFolder: String = "Game", hello: String? = nil) throws -> Setup {
        let fake = hello.map { FakeRunner(in: sandbox, hello: $0) } ?? FakeRunner(in: sandbox)
        fake.install(in: sandbox)
        let wine = sandbox.makeRuntime(manifest: RuntimeManifest(id: "bridged", name: "Bridged", version: "1", wineVersion: "11"))
        let bridge = wine.appendingPathComponent("lib/steam-bridge", isDirectory: true)
        for file in ["wine/lsteamclient.dll", "wine/lsteamclient.so", "steam/steam.exe"] {
            sandbox.write(file, to: bridge.appendingPathComponent(file))
        }
        let vm = bridge.appendingPathComponent("vm", isDirectory: true)
        for file in ["ntdll.so", "fwsteam.exe", "guest/steamclient64.dll"] { sandbox.write(file, to: vm.appendingPathComponent(file)) }
        let proxyLog = vm.appendingPathComponent("proxy-calls.log").path
        sandbox.write("""
        #!/bin/bash
        for a in "$@"; do printf '%s\\037' "$a"; done >> '\(proxyLog)'; printf '\\n' >> '\(proxyLog)'
        env > '\(vm.path)/proxy-env.txt'
        trap 'echo ended >> "\(proxyLog)"; exit 0' TERM
        echo "fwsteam-proxy: app $SteamAppId"
        for i in $(seq 1 300); do sleep 0.1 & wait $!; done
        """, to: vm.appendingPathComponent("fwsteam-proxy"))
        let sendLog = vm.appendingPathComponent("send-calls.log").path
        sandbox.write("""
        #!/bin/bash
        for a in "$@"; do printf '%s\\037' "$a"; done >> '\(sendLog)'; printf '\\n' >> '\(sendLog)'
        echo "fwsteam-send: guest: status 0: ok"
        """, to: vm.appendingPathComponent("fwsteam-send"))
        for file in ["fwsteam-proxy", "fwsteam-send"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: vm.appendingPathComponent(file).path)
        }

        var service = PrefixService(paths: sandbox.paths, runner: RecordingRunner(),
                                    runtimes: RuntimeStore(paths: sandbox.paths, bundledRoot: wine))
        service.endProcess = { _ = kill($0, SIGTERM) }
        let support = sandbox.root.appendingPathComponent("AppSupport")
        let steam = SteamClient(root: support.appendingPathComponent("Steam"), applicationSupport: support)
        let game = steam.root.appendingPathComponent("steamapps/common/\(gameFolder)", isDirectory: true)
        let exe = game.appendingPathComponent("bin/game.exe")
        sandbox.write("MZ", to: exe)
        sandbox.write("\"AppState\"\n{\n\t\"appid\"\t\t\"\(appID)\"\n\t\"name\"\t\t\"Stand-in Game\"\n\t\"installdir\"\t\t\"\(gameFolder)\"\n}\n",
                      to: steam.root.appendingPathComponent("steamapps/appmanifest_\(appID).acf"))

        let runner = try XCTUnwrap(service.runtimes.runtime(id: "seemless"))
        var prefix = try service.createPrefix(name: "Stand-in Game", runtime: runner, runnerTarget: nil)
        prefix.metadata.steamAppID = appID
        try service.prefixes.save(prefix)
        return Setup(sandbox: sandbox, service: service, fake: fake, prefix: prefix, steam: steam, game: game, exe: exe, vm: vm)
    }

    private func run(_ s: Setup, executable: URL? = nil, arguments: [String] = ["-windowed", "{game}"]) throws -> SteamRun {
        try XCTUnwrap(SteamRun.parse(arguments: ["waitforexitandrun", (executable ?? s.exe).path] + arguments,
                                     environment: ["SteamAppId": appID, "STEAM_COMPAT_INSTALL_PATH": s.game.path,
                                                   "STEAM_COMPAT_CLIENT_INSTALL_PATH": s.steam.root.path, "HOME": NSHomeDirectory()]))
    }

    private func lines(_ file: URL) -> [[String]] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map { line in
            line.contains("\u{1F}") ? line.split(separator: "\u{1F}", omittingEmptySubsequences: false).dropLast().map(String.init) : [String(line)]
        }
    }

    func testAGameIsPlayedInTheVMThroughTheGuestHelperAndTheProxy() throws {
        let s = try setUp(Sandbox())
        let logged = LockedBox<[String]>([])
        let status = try s.service.runForSteam(try run(s), client: s.steam) { line in logged.update { $0.append(line) } }
        XCTAssertEqual(status, 3, "the game's exit code")

        // The only available target was chosen and kept.
        let stored = try XCTUnwrap(s.service.prefixes.list().first { $0.id == s.prefix.id })
        XCTAssertEqual(stored.metadata.runnerTarget, "Windows 11")
        // The game is listed as Windows sees it, and FineWine starts it through Steam.
        let program = try XCTUnwrap(stored.metadata.programs.first)
        XCTAssertEqual(program.windowsPath, #"C:\FineWine\steam\games\2739990\bin\game.exe"#)
        XCTAssertEqual(program.name, "Stand-in Game")
        XCTAssertNotNil(s.service.steamLaunchURL(for: program, in: stored))

        // Guest files first: the files channel, fwsteam-send with guest/, run-file of fwsteam.exe.
        XCTAssertEqual(s.fake.calls().map { $0.first ?? "" }, ["hello", "targets", "channel", "run-file", "channel", "play"])
        let channels = s.fake.calls("channel")
        XCTAssertEqual(channels[0], ["channel", "--prefix", s.prefix.directory.path, "--target", "Windows 11", "--name", "files"])
        XCTAssertEqual(channels[1].last, "steam")
        XCTAssertEqual(s.fake.calls("run-file").first,
                       ["run-file", "--prefix", s.prefix.directory.path, "--target", "Windows 11",
                        "--file", s.vm.appendingPathComponent("fwsteam.exe").path, "--wait", "tree", "--result",
                        try XCTUnwrap(s.fake.calls("run-file").first?.last)])
        XCTAssertEqual(lines(s.vm.appendingPathComponent("send-calls.log")),
                       [["--channel", "/tmp/fake-runner-chan/files.sock", "--tree", s.vm.appendingPathComponent("guest").path]])
        let record = try XCTUnwrap(SteamVMGuestFiles.read(in: s.prefix))
        XCTAssertEqual(record.target, "Windows 11")
        XCTAssertEqual(record.fingerprint, SteamVM.fingerprint(of: s.vm))

        // The game: play with the Mac folder mounted at the app's folder, through fwsteam.exe.
        let play = try XCTUnwrap(s.fake.calls("play").first)
        let result = try XCTUnwrap(play.last)
        XCTAssertEqual(play, ["play", "--prefix", s.prefix.directory.path, "--target", "Windows 11",
                              "--folder", s.game.resolvingSymlinksInPath().path, "--mount-at", #"C:\FineWine\steam\games\2739990"#,
                              "--path", #"C:\FineWine\steam\fwsteam.exe"#, "--cwd", #"{game}\bin"#,
                              "--arg", "--port", "--arg", "app.seemless.chan.steam", "--arg", "--appid", "--arg", appID,
                              "--arg", "--", "--arg", #"{game}\bin\game.exe"#,
                              "--arg", "-windowed", "--arg", "{{game}}",
                              "--deps", "auto", "--wait", "tree", "--result", result])
        XCTAssertTrue(result.hasSuffix(".result.json"))

        // The proxy: the steam channel, the bridge, the folder mapped to where Windows sees it, ended with the game.
        let proxy = lines(s.vm.appendingPathComponent("proxy-calls.log"))
        guard proxy.count == 2 else { return XCTFail("\(proxy)") }
        XCTAssertEqual(Array(proxy[0].prefix(4)), ["--channel", "/tmp/fake-runner-chan/steam.sock", "--lsteamclient",
                                                   s.vm.deletingLastPathComponent().appendingPathComponent("wine/lsteamclient.so").path])
        XCTAssertEqual(Array(proxy[0][4...5]), ["--map", "\(s.game.standardizedFileURL.path)=C:\\FineWine\\steam\\games\\2739990"])
        XCTAssertEqual(Array(proxy[0][6...7]), ["--map", "/private\(s.game.standardizedFileURL.path)=C:\\FineWine\\steam\\games\\2739990"],
                       "the sandbox is in /var, which is /private/var")
        XCTAssertEqual(Array(proxy[0].suffix(2)), ["--parent", String(getpid())])
        XCTAssertEqual(proxy[1], ["ended"])
        let proxyEnv = (try? String(contentsOf: s.vm.appendingPathComponent("proxy-env.txt"), encoding: .utf8)) ?? ""
        XCTAssertTrue(proxyEnv.contains("SteamAppId=\(appID)"))
        XCTAssertTrue(proxyEnv.contains("STEAM_COMPAT_CLIENT_INSTALL_PATH=\(s.steam.root.path)"))

        XCTAssertTrue(logged.get().contains("the game's writes: saved"), "\(logged.get())")
        XCTAssertTrue(logged.get().contains("the Steam proxy ended with 0"), "\(logged.get())")

        // Again: the guest files are there already.
        RunnerHelloCache.shared.forget()
        try? FileManager.default.removeItem(at: s.fake.callsFile)
        XCTAssertEqual(try s.service.runForSteam(try run(s), client: s.steam), 3)
        XCTAssertEqual(s.fake.calls().map { $0.first ?? "" }, ["hello", "channel", "play"])
        XCTAssertEqual(s.service.prefixes.list().first { $0.id == s.prefix.id }?.metadata.programs.count, 1, "listed once")
    }

    func testSteamHelpersAreNotRunInTheVM() throws {
        let s = try setUp(Sandbox())
        let helper = s.steam.root.appendingPathComponent("Steam.AppBundle/Steam/Contents/MacOS/legacycompat/iscriptevaluator.exe")
        XCTAssertEqual(try s.service.runForSteam(try run(s, executable: helper, arguments: []), client: s.steam), 0)
        XCTAssertEqual(s.fake.calls().filter { $0.first != "hello" }, [], "nothing but the runtime check reached the runner")
    }

    func testARunnerWithoutPlayIsTold() throws {
        let s = try setUp(Sandbox(), hello: #"{"protocol":1,"runner":"seemless","version":"0.0.1","features":["channel.v1"]}"#)
        XCTAssertThrowsError(try s.service.runForSteam(try run(s), client: s.steam)) { error in
            XCTAssertTrue(error.localizedDescription.contains("can't play Steam games yet"), error.localizedDescription)
        }
        XCTAssertEqual(s.fake.calls("play"), [])
    }

    func testNoBridgeAcrossAVMIsTold() throws {
        let s = try setUp(Sandbox())
        try FileManager.default.removeItem(at: s.vm.appendingPathComponent("fwsteam-proxy"))
        XCTAssertThrowsError(try s.service.runForSteam(try run(s), client: s.steam)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Steam bridge for a VM"), error.localizedDescription)
        }
    }

    func testGuestToolsTooOldForPlay() throws {
        let s = try setUp(Sandbox(), gameFolder: "toolsold game")
        XCTAssertThrowsError(try s.service.runForSteam(try run(s), client: s.steam)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Seemless Tools"), error.localizedDescription)
        }
        let proxy = lines(s.vm.appendingPathComponent("proxy-calls.log"))
        XCTAssertEqual(proxy.last, ["ended"], "the proxy is ended when play fails")
    }

    func testAMissingGuestHelperIsPutInAgainNextTime() throws {
        let s = try setUp(Sandbox(), gameFolder: "nohelper game")
        XCTAssertThrowsError(try s.service.runForSteam(try run(s), client: s.steam))
        XCTAssertNil(SteamVMGuestFiles.read(in: s.prefix), "the record is dropped")
    }

    func testAnotherBridgePutsTheGuestFilesInAgain() throws {
        let s = try setUp(Sandbox())
        _ = try s.service.runForSteam(try run(s), client: s.steam)
        s.sandbox.write("newer stand-in", to: s.vm.appendingPathComponent("guest/steamclient64.dll"))
        try? FileManager.default.removeItem(at: s.fake.callsFile)
        _ = try s.service.runForSteam(try run(s), client: s.steam)
        XCTAssertEqual(s.fake.calls("run-file").count, 1)
    }

    func testPlayArgumentsAndLiterals() {
        XCTAssertEqual(RunnerClient.playLiteral("{game}/{game}x"), "{{game}}/{{game}}x")
        XCTAssertTrue(RunnerClient.isChannelName("steam"))
        XCTAssertTrue(RunnerClient.isChannelName("a-1"))
        XCTAssertFalse(RunnerClient.isChannelName("Steam"))
        XCTAssertFalse(RunnerClient.isChannelName(""))
        XCTAssertFalse(RunnerClient.isChannelName(String(repeating: "a", count: 33)))
        XCTAssertEqual(SteamVM.guestPath("", under: "{game}"), "{game}")
        XCTAssertEqual(SteamVM.guestPath("a/b.exe", under: "{game}"), #"{game}\a\b.exe"#)
    }

    func testTheProxysMapForms() {
        XCTAssertEqual(SteamVM.mapArguments(macFolder: "/var/x", guestFolder: "C:\\g"),
                       ["--map", "/var/x=C:\\g", "--map", "/private/var/x=C:\\g"])
    }
}
