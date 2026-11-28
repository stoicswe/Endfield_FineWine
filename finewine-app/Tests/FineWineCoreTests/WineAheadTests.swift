import XCTest
@testable import FineWineCore

final class WineAheadTests: XCTestCase {
    private struct Fixture {
        let sandbox = Sandbox()
        let runner = RecordingRunner()
        var service: PrefixService
        let runtime: WineRuntime

        init(processes: [Int32] = []) {
            service = PrefixService(paths: sandbox.paths, runner: runner)
            service.findProcesses = { _ in processes }
            service.commandsOfProcesses = { _ in [] }
            let source = sandbox.makeRuntime(manifest: RuntimeManifest(id: "fw", name: "FineWine", version: "1", wineVersion: "11.21"))
            runtime = try! service.runtimes.installManaged(from: source)
        }
    }

    /// A prefix with the setting on (it is off by default).
    private func warmPrefix(_ f: Fixture, name: String = "P") throws -> Prefix {
        var prefix = try f.service.createPrefix(name: name, runtime: f.runtime, profile: nil)
        prefix.metadata.settings.startWineAhead = true
        try f.service.prefixes.save(prefix)
        return prefix
    }

    func testTheSettingIsOffByDefaultAndKeptInOlderFiles() throws {
        XCTAssertFalse(PrefixSettings().startWineAhead)
        let decoded = try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(decoded.startWineAhead)
        var on = PrefixSettings()
        on.startWineAhead = true
        let again = try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(on))
        XCTAssertTrue(again.startWineAhead)
    }

    func testStartsTheServerToStayThenWinesBackgroundProcesses() throws {
        let f = Fixture()
        let prefix = try warmPrefix(f)
        f.runner.ran.removeAll()
        f.runner.started.removeAll()
        XCTAssertTrue(f.service.startWineAhead(in: prefix))
        XCTAssertEqual(f.runner.ran.map(\.arguments), [["-p\(LaunchPlanner.warmSeconds)"], ["cmd", "/c", "exit"]])
        XCTAssertEqual(f.runner.ran[0].executable.lastPathComponent, "wineserver")
        XCTAssertEqual(f.runner.ran[0].environment["WINEPREFIX"], prefix.directory.path)
        XCTAssertTrue(f.runner.ran[0].discardsOutput, "the server it leaves behind keeps its standard error")
        // run to its end, so that nothing of it is still starting when Wine is ended for a copy
        let boot = f.runner.ran[1]
        XCTAssertTrue(boot.discardsOutput, "the background processes keep its output open")
        XCTAssertTrue(boot.environment["WINEDLLOVERRIDES"]?.hasSuffix(";mscoree=d;mshtml=d") == true)
        XCTAssertTrue(f.runner.started.isEmpty)
    }

    func testNothingIsStartedWhenWineRunsOrIsNotWanted() throws {
        // something runs in the prefix already
        let busy = Fixture(processes: [77])
        let prefix = try warmPrefix(busy)
        busy.runner.ran.removeAll()
        XCTAssertFalse(busy.service.startWineAhead(in: prefix))
        XCTAssertTrue(busy.runner.ran.isEmpty)

        // a server came first: the background processes are its business
        let f = Fixture()
        var other = try warmPrefix(f, name: "Q")
        f.runner.ran.removeAll()
        f.runner.status = { $0.executable.lastPathComponent == "wineserver" ? 2 : 0 }
        XCTAssertFalse(f.service.startWineAhead(in: other))
        XCTAssertEqual(f.runner.ran.count, 1, "no boot after the server's")

        // the setting is off, or Steam made the prefix
        f.runner.status = { _ in 0 }
        f.runner.ran.removeAll()
        other.metadata.settings.startWineAhead = false
        XCTAssertFalse(f.service.startWineAhead(in: other))
        other.metadata.settings.startWineAhead = true
        other.metadata.steamAppID = "311210"
        XCTAssertFalse(f.service.startWineAhead(in: other))
        XCTAssertTrue(f.runner.ran.isEmpty)
    }

    func testALaunchLeavesWineReadyAfterTheProgram() throws {
        let f = Fixture()
        var prefix = try warmPrefix(f)
        f.sandbox.write("MZ", to: prefix.driveC.appendingPathComponent("Game/Game.exe"))
        prefix = try f.service.addProgram(Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#), to: prefix)
        f.runner.ran.removeAll()
        _ = try f.service.launch(programID: prefix.metadata.programs[0].id, in: prefix)
        XCTAssertEqual(f.runner.ran.map(\.arguments), [["-p\(LaunchPlanner.warmSeconds)"]])
        XCTAssertEqual(f.runner.started.last?.plan.arguments, [#"C:\Game\Game.exe"#])

        prefix.metadata.settings.startWineAhead = false
        f.runner.ran.removeAll()
        _ = try f.service.launch(programID: prefix.metadata.programs[0].id, in: prefix)
        XCTAssertTrue(f.runner.ran.isEmpty)
    }

    func testWineStartedAheadIsEndedOnlyWhenNoProgramRuns() throws {
        var f = Fixture(processes: [10, 11])
        let prefix = try f.service.createPrefix(name: "P", runtime: f.runtime, profile: nil)
        f.service.commandsOfProcesses = { _ in [#"C:\windows\system32\services.exe"#, #"C:\windows\system32\plugplay.exe"#] }
        f.runner.ran.removeAll()
        XCTAssertTrue(f.service.endWineStartedAhead(in: prefix))
        XCTAssertEqual(f.runner.ran.map(\.arguments), [["-k"]])

        f.service.commandsOfProcesses = { _ in [#"C:\Games\Game.exe"#] }
        f.runner.ran.removeAll()
        XCTAssertFalse(f.service.endWineStartedAhead(in: prefix))
        XCTAssertTrue(f.runner.ran.isEmpty)

        let empty = Fixture()
        XCTAssertTrue(empty.service.endWineStartedAhead(in: prefix))
        XCTAssertTrue(empty.runner.ran.isEmpty)
    }

    func testAProgramWithItsOwnMSyncDoesNotShareTheServerStartedAhead() throws {
        // MSync is the default; a program set to run without it cannot join a server with it
        var f = Fixture(processes: [10])
        f.service.commandsOfProcesses = { _ in [#"C:\windows\system32\services.exe"#] }
        var prefix = try warmPrefix(f)
        XCTAssertEqual(try f.service.planner(for: prefix).environment()["WINEMSYNC"], "1")
        f.sandbox.write("MZ", to: prefix.driveC.appendingPathComponent("Game/Game.exe"))
        var program = Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#)
        program.environment = [EnvironmentVariable(name: "WINEMSYNC", value: "0")]
        prefix = try f.service.addProgram(program, to: prefix)
        f.runner.ran.removeAll()
        _ = try f.service.launch(programID: prefix.metadata.programs[0].id, in: prefix)
        // the warm Wine is ended, and no server is made to stay with the program's settings
        XCTAssertEqual(f.runner.ran.map(\.arguments), [["-k"]])
        XCTAssertEqual(f.runner.started.last?.plan.environment["WINEMSYNC"], "0")

        // the same value written another way still shares it
        let planner = try f.service.planner(for: prefix)
        var plan = try planner.plan(for: prefix.metadata.programs[0])
        plan.environment["WINEMSYNC"] = "01"
        XCTAssertTrue(planner.sharesWarmServer(plan))
        plan.environment["WINEMSYNC_QLIMIT"] = "64"
        XCTAssertFalse(planner.sharesWarmServer(plan))
    }

    func testWineIsNotStartedAheadWhileThePrefixIsCopied() throws {
        let f = Fixture()
        let prefix = try warmPrefix(f)
        f.runner.ran.removeAll()
        f.service.wineAheadGate.hold(prefix.id)
        XCTAssertFalse(f.service.startWineAhead(in: prefix))
        XCTAssertTrue(f.runner.ran.isEmpty)
        f.service.wineAheadGate.hold(prefix.id)
        f.service.wineAheadGate.release(prefix.id)
        XCTAssertFalse(f.service.startWineAhead(in: prefix), "held twice, released once")
        f.service.wineAheadGate.release(prefix.id)
        XCTAssertTrue(f.service.startWineAhead(in: prefix))

        // a start under way is finished before a hold is given
        let gate = WineAheadGate()
        let id = UUID()
        let order = LockedBox<[String]>([])
        let entered = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = gate.whileNotHeld(id) {
                entered.signal()
                Thread.sleep(forTimeInterval: 0.2)
                order.set(order.get() + ["start"])
            }
            done.signal()
        }
        entered.wait()
        gate.hold(id)
        order.set(order.get() + ["hold"])
        done.wait()
        XCTAssertEqual(order.get(), ["start", "hold"])
    }

    func testDuplicatingEndsIdleWineFirst() throws {
        var f = Fixture(processes: [10])
        f.service.commandsOfProcesses = { _ in [#"C:\windows\system32\services.exe"#] }
        let prefix = try warmPrefix(f)
        f.runner.ran.removeAll()
        let copy = try f.service.duplicatePrefix(prefix, as: "P copy")
        XCTAssertEqual(f.runner.ran.map(\.arguments), [["-k"]])
        XCTAssertEqual(copy.name, "P copy")
    }
}
