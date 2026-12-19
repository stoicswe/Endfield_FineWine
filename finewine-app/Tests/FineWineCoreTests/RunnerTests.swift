import XCTest
@testable import FineWineCore

/// Runner runtimes (Seemless docs/spikes/finewine-runner.md §2A, runner contract v1), against
/// the bash stand-in in FakeRunner.swift.
final class RunnerTests: XCTestCase {
    override func setUp() {
        super.setUp()
        RunnerHelloCache.shared.forget()
    }

    private func store(_ sandbox: Sandbox) -> RuntimeStore { RuntimeStore(paths: sandbox.paths, bundledRoot: nil) }

    private func runnerRuntime(_ sandbox: Sandbox, _ fake: FakeRunner, json: String? = nil) -> WineRuntime {
        fake.install(in: sandbox, json: json)
        return store(sandbox).runtime(id: "seemless")!
    }

    /// A service with a Wine runtime built in, the fake runner installed, and a prefix on it.
    private func setUpPrefix(_ sandbox: Sandbox, target: String? = "Windows 11",
                             runner: RecordingRunner = RecordingRunner()) throws -> (PrefixService, FakeRunner, Prefix) {
        let fake = FakeRunner(in: sandbox)
        fake.install(in: sandbox)
        let bundled = sandbox.makeRuntime(manifest: RuntimeManifest(id: "finewine-test", name: "FineWine", version: "1", wineVersion: "11"))
        var service = PrefixService(paths: sandbox.paths, runner: runner,
                                    runtimes: RuntimeStore(paths: sandbox.paths, bundledRoot: bundled))
        service.endProcess = { _ = kill($0, SIGTERM) }
        let runtime = try XCTUnwrap(service.runtimes.runtime(id: "seemless"))
        let prefix = try service.createPrefix(name: "VM Apps", runtime: runtime, runnerTarget: target)
        return (service, fake, prefix)
    }

    // MARK: runtime.json format 3 (§2A.1)

    func testSeemlessDescriptionIsAcceptedAfterHello() throws {
        let sandbox = Sandbox()
        let fake = FakeRunner(in: sandbox)
        let runtime = runnerRuntime(sandbox, fake)
        XCTAssertTrue(runtime.isRunner)
        XCTAssertEqual(runtime.name, "Seemless VM")
        XCTAssertEqual(runtime.root.path, fake.root.path)
        XCTAssertEqual(runtime.runnerExecutable?.path, fake.executable.path)
        XCTAssertEqual(runtime.problems(), [])
        XCTAssertTrue(runtime.isUsable)
        XCTAssertEqual(runtime.runnerHello?.features, ["channel.v1", "play.v1"])
        XCTAssertEqual(fake.calls("hello").count, 1)
        // A runner has none of Wine's features, and FineWine finds no Wine in it.
        XCTAssertTrue(runtime.capabilities.isEmpty)
        XCTAssertNil(runtime.steamBridge)
        // Asked once: the answer is kept for the same executable.
        _ = runtime.problems()
        XCTAssertEqual(fake.calls("hello").count, 1)
        // It is listed with the other runtimes, and not offered as Steam's runtime.
        XCTAssertEqual(store(sandbox).list().map(\.id), ["seemless"])
    }

    func testRealSeemlessFileDecodes() throws {
        // What Seemless 0.0.1 wrote on the owner's Mac (2026-12-18), byte for byte.
        let json = #"{"formatVersion":3,"id":"seemless","kind":"runner","name":"Seemless VM","root":"/Applications/Seemless.app","runner":"Contents/Helpers/seemless-finewine-runner","runnerProtocol":1,"version":"0.0.1"}"#
        let manifest = try JSONDecoder().decode(RuntimeManifest.self, from: Data(json.utf8))
        XCTAssertTrue(manifest.isRunner)
        XCTAssertEqual(manifest.formatVersion, 3)
        XCTAssertEqual(manifest.runner, "Contents/Helpers/seemless-finewine-runner")
        XCTAssertEqual(manifest.runnerProtocol, 1)
        XCTAssertEqual(manifest.declaredWineKeys, [])
        // Written back, a runner's description has no Wine keys either.
        let again = try JSONDecoder().decode(RuntimeManifest.self, from: JSONEncoder().encode(manifest))
        XCTAssertEqual(again.declaredWineKeys, [])
        XCTAssertEqual(again.runner, manifest.runner)
    }

    func testRefusedDescriptions() {
        let sandbox = Sandbox()
        let fake = FakeRunner(in: sandbox)
        func problems(_ json: String) -> [String] {
            RunnerHelloCache.shared.forget()
            let manifest = try! JSONDecoder().decode(RuntimeManifest.self, from: Data(json.utf8))
            return WineRuntime(manifest: manifest, root: sandbox.root, kind: .managed).problems()
        }
        XCTAssertEqual(problems(fake.manifestJSON()), [])
        // A lower format for a runner, and a newer one than this FineWine knows.
        XCTAssertEqual(problems(fake.manifestJSON(format: 2)), [tr("runtime_problem.runner_old_format")])
        XCTAssertEqual(problems(fake.manifestJSON(format: 4)), [tr("runtime_problem.newer_format")])
        // Wine-only keys must be absent.
        for key in ["\"loader\":\"bin/wine\"", "\"server\":\"x\"", "\"libraryPath\":[]", "\"environment\":{}",
                    "\"graphics\":{}", "\"prefixSetup\":[]"] {
            XCTAssertEqual(problems(fake.manifestJSON(extra: "," + key)).count, 1, key)
        }
        XCTAssertEqual(problems(fake.manifestJSON(extra: ",\"capabilities\":[]")), [])
        XCTAssertEqual(problems(fake.manifestJSON(extra: ",\"capabilities\":[\"dlss\"]")).count, 1)
        // The runner path: inside root, executable.
        XCTAssertEqual(problems(fake.manifestJSON(runner: "../x")), [tr("runtime_problem.bad_path", "../x")])
        XCTAssertEqual(problems(fake.manifestJSON(runner: "/bin/sh")), [tr("runtime_problem.bad_path", "/bin/sh")])
        XCTAssertEqual(problems(fake.manifestJSON(runner: "hello.json")), [tr("runtime_problem.named_missing", "hello.json")])
        XCTAssertEqual(problems(fake.manifestJSON(runner: "Contents")), [tr("runtime_problem.named_missing", "Contents")])
        // Protocol 1 only.
        XCTAssertEqual(problems(fake.manifestJSON(runnerProtocol: 2)), [tr("runtime_problem.runner_protocol", "2")])
        // root: required, absolute, an existing folder.
        let noRoot = fake.manifestJSON().replacingOccurrences(of: "\"root\":\"\(fake.root.path)\",", with: "")
        XCTAssertEqual(problems(noRoot), [tr("runtime_problem.runner_no_root")])
        let gone = fake.manifestJSON().replacingOccurrences(of: fake.root.path, with: "/nonexistent/Seemless.app")
        XCTAssertEqual(problems(gone), [tr("runtime_problem.runner_root_missing", "/nonexistent/Seemless.app")])
        let relative = fake.manifestJSON().replacingOccurrences(of: fake.root.path, with: "Seemless.app")
        XCTAssertEqual(problems(relative), [tr("runtime_problem.bad_path", "Seemless.app")])
        // A kind this FineWine doesn't know.
        XCTAssertEqual(problems(fake.manifestJSON().replacingOccurrences(of: "\"runner\",\"name\"", with: "\"vm\",\"name\"")),
                       [tr("runtime_problem.unknown_kind", "vm")])
    }

    func testHelloMustAnswerWithTheProtocol() {
        let sandbox = Sandbox()
        let failing = FakeRunner(in: sandbox, helloStatus: 1)
        XCTAssertEqual(runnerRuntime(sandbox, failing).problems().count, 1)
        XCTAssertFalse(runnerRuntime(sandbox, failing).isUsable)

        let other = Sandbox()
        let wrong = FakeRunner(in: other, hello: #"{"protocol":2,"runner":"seemless","version":"9"}"#)
        XCTAssertEqual(runnerRuntime(other, wrong).problems(), [tr("runtime_problem.runner_protocol", "2")])

        let third = Sandbox()
        let garbage = FakeRunner(in: third, hello: "hello there")
        XCTAssertEqual(runnerRuntime(third, garbage).problems().count, 1)
    }

    func testFailedHelloIsAskedAgainAfterAWhile() {
        let sandbox = Sandbox()
        let fake = FakeRunner(in: sandbox, helloStatus: 1)
        let runtime = runnerRuntime(sandbox, fake)
        let cache = RunnerHelloCache()
        cache.retryAfter = 0.3
        let client = runtime.runnerClient!
        guard case .failure? = cache.hello(client) else { return XCTFail("hello should fail") }
        _ = cache.hello(client)
        XCTAssertEqual(fake.calls("hello").count, 1)
        sandbox.write("0", to: fake.root.appendingPathComponent("hello-status"))
        Thread.sleep(forTimeInterval: 0.4)
        guard case .success? = cache.hello(client) else { return XCTFail("hello should be asked again") }
        XCTAssertEqual(fake.calls("hello").count, 2)
    }

    func testWineDescriptionsInFormat3AreStillWine() {
        let sandbox = Sandbox()
        let dir = sandbox.makeRuntime(manifest: RuntimeManifest(id: "w", name: "W", version: "1", wineVersion: "11", formatVersion: 3))
        let runtime = store(sandbox).list().first ?? WineRuntime(manifest: RuntimeStore.readManifest(in: dir)!, root: dir, kind: .external)
        XCTAssertFalse(runtime.isRunner)
        XCTAssertEqual(runtime.problems(), [])
        XCTAssertTrue(runtime.supports(.dlss))
    }

    // MARK: Prefixes on a runner (§2A.2)

    func testARunnerPrefixIsMadeWithoutWine() throws {
        let sandbox = Sandbox()
        let recorder = RecordingRunner()
        let (service, _, prefix) = try setUpPrefix(sandbox, runner: recorder)
        XCTAssertEqual(recorder.ran, [])
        XCTAssertEqual(recorder.started.count, 0)
        XCTAssertEqual(prefix.metadata.runtimeID, "seemless")
        XCTAssertEqual(prefix.metadata.runnerTarget, "Windows 11")
        XCTAssertFalse(FileManager.default.fileExists(atPath: prefix.driveC.path))
        XCTAssertTrue(service.isOnRunner(prefix))
        // The stored file has the new field, and reads back.
        let stored = try XCTUnwrap(service.prefixes.list().first)
        XCTAssertEqual(stored.metadata.runnerTarget, "Windows 11")
        // Nothing of Wine applies.
        XCTAssertThrowsError(try service.planner(for: prefix))
        XCTAssertEqual(try service.applySettings(to: prefix), prefix)
        XCTAssertEqual(try service.importDiscoveredPrograms(into: prefix).added, 0)
        XCTAssertEqual(recorder.ran, [])
    }

    func testAPrefixWhoseRunnerIsGoneDoesNotFallBackToWine() throws {
        let sandbox = Sandbox()
        let (service, _, prefix) = try setUpPrefix(sandbox)
        try service.runtimes.removeManaged(id: "seemless")
        XCTAssertTrue(service.isOnRunner(prefix))
        XCTAssertThrowsError(try service.runtime(for: prefix)) { error in
            XCTAssertEqual((error as? FineWineError)?.message, tr("runner.err_runtime_gone", prefix.name, "seemless"))
        }
        // A Wine prefix with a missing runtime still uses the built-in one.
        var wine = prefix
        wine.metadata.runnerTarget = nil
        XCTAssertEqual(try service.runtime(for: wine).id, "finewine-test")
    }

    func testTargets() throws {
        let sandbox = Sandbox()
        let (service, fake, prefix) = try setUpPrefix(sandbox, target: nil)
        let runtime = try XCTUnwrap(service.runnerRuntime(for: prefix))
        let targets = try service.runnerTargets(for: runtime)
        XCTAssertEqual(targets.map(\.id), ["Windows 11", "Old Mac VM"])
        XCTAssertEqual(targets.map(\.isAvailable), [true, false])
        XCTAssertEqual(targets[1].note, "a WacOS VM")
        XCTAssertEqual(fake.calls("targets"), [["targets"]])
        // Launching asks for a target first.
        let program = Program(name: "Notepad", windowsPath: #"C:\Windows\notepad.exe"#)
        let withProgram = try service.addProgram(program, to: prefix)
        XCTAssertThrowsError(try service.launch(programID: program.id, in: withProgram)) { error in
            XCTAssertEqual((error as? FineWineError)?.message, tr("runner.err_no_target", prefix.name, "Seemless VM"))
        }
        let chosen = try service.setRunnerTarget("Windows 11", for: withProgram)
        XCTAssertEqual(service.prefixes.list().first?.metadata.runnerTarget, "Windows 11")
        let client = try XCTUnwrap(runtime.runnerClient)
        XCTAssertTrue(try client.check(prefix: chosen.directory, target: "Windows 11").ok)
        XCTAssertEqual(try client.check(prefix: chosen.directory, target: "Nope").reason, "no VM named 'Nope'")
        XCTAssertEqual(try client.running(prefix: chosen.directory), [])
    }

    func testProgramsFromTheTargetWithTheirIcons() throws {
        let sandbox = Sandbox()
        let (service, fake, prefix) = try setUpPrefix(sandbox)
        let lines = LockedBox<[RunnerProgress]>([])
        let found = try service.runnerPrograms(in: prefix) { line in lines.update { $0.append(line) } }
        XCTAssertEqual(found.map(\.name), ["Notepad", "Photos"])
        XCTAssertEqual(found[1].path, "")
        XCTAssertEqual(found[1].source, "store")
        XCTAssertEqual(lines.get(), [.vm(.ready)])
        // The icons folder given to the runner is outside the prefix; FineWine keeps a copy.
        let call = try XCTUnwrap(fake.calls("programs").first)
        let icons = try XCTUnwrap(call.firstIndex(of: "--icons").map { call[$0 + 1] })
        XCTAssertFalse(icons.hasPrefix(prefix.directory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: icons), "the temporary folder is removed")
        XCTAssertEqual(Array(call.prefix(5)), ["programs", "--prefix", prefix.directory.path, "--target", "Windows 11"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: PrefixService.runnerIconFile(forKey: "notepad", in: prefix).path))

        var (updated, added) = try service.addRunnerPrograms(found, to: prefix)
        XCTAssertEqual(added, 2)
        XCTAssertEqual(updated.metadata.programs.map(\.runnerKey), ["notepad", "Microsoft.Photos_8wekyb3d8bbwe!App"])
        (updated, added) = try service.addRunnerPrograms(found, to: updated)
        XCTAssertEqual(added, 0, "the same key is not added twice, even with an empty path")
        XCTAssertEqual(updated.metadata.programs.count, 2)
        let notepad = updated.metadata.programs[0]
        XCTAssertNotNil(PrefixService.iconData(for: notepad, in: updated))
        XCTAssertNil(PrefixService.iconData(for: updated.metadata.programs[1], in: updated))
    }

    // MARK: Launching (§2A.3–§2A.5)

    /// Starts `program` in a fresh prefix and waits for its end.
    private func run(_ windowsPath: String, key: String? = nil, arguments: [String] = [], cwd: String = "",
                     _ check: (PrefixService, FakeRunner, Prefix, RunnerOutcome, String?, [RunnerProgress]) throws -> Void) throws {
        let sandbox = Sandbox()
        let (service, fake, prefix0) = try setUpPrefix(sandbox)
        let program = Program(name: "Test", windowsPath: windowsPath, arguments: arguments, workingDirectory: cwd, runnerKey: key)
        let prefix = try service.addProgram(program, to: prefix0)
        let ended = LockedBox<(RunnerOutcome, String?)?>(nil)
        let lines = LockedBox<[RunnerProgress]>([])
        let status = LockedBox<Int32?>(nil)
        let pid = try service.launch(programID: program.id, in: prefix, runnerEvents: { event in
            switch event {
            case .progress(let line): lines.update { $0.append(line) }
            case .ended(let outcome, let message): ended.set((outcome, message))
            }
        }, onExit: { status.set($0) })
        XCTAssertGreaterThan(pid, 0)
        XCTAssertTrue(waitUntil { status.get() != nil })
        let (outcome, message) = try XCTUnwrap(ended.get())
        XCTAssertEqual(status.get(), outcome.status)
        XCTAssertEqual(RunnerProcesses.shared.pids(prefix: prefix.directory), [])
        try check(service, fake, prefix, outcome, message, lines.get())
    }

    func testLaunchArgumentsEnvironmentAndLog() throws {
        try run(#"C:\Games\exit7.exe"#, arguments: ["-windowed", "two words"], cwd: #"C:\Games"#) { service, fake, prefix, outcome, message, lines in
            let call = try XCTUnwrap(fake.calls("launch").first)
            let logs = try FileManager.default.contentsOfDirectory(at: service.paths.logs.appendingPathComponent(prefix.directory.lastPathComponent),
                                                                    includingPropertiesForKeys: nil)
            let log = try XCTUnwrap(logs.first { $0.pathExtension == "log" })
            let result = log.deletingPathExtension().appendingPathExtension("result.json")
            XCTAssertEqual(call, ["launch", "--prefix", prefix.directory.path, "--target", "Windows 11",
                                  "--path", #"C:\Games\exit7.exe"#, "--cwd", #"C:\Games"#,
                                  "--arg", "-windowed", "--arg", "two words",
                                  "--wait", "tree", "--result", result.path])
            // Only the inherited variables; cwd is the prefix.
            let env = fake.environment(of: "launch")
            XCTAssertEqual(Set(env.keys).subtracting(RunnerClient.inheritedVariables), [])
            XCTAssertEqual(fake.workingDirectory(of: "launch"), realpath(prefix.directory.path, nil).map { p in defer { free(p) }; return String(cString: p) })
            XCTAssertEqual(outcome.kind, .exited(7))
            XCTAssertEqual(outcome.status, 7)
            XCTAssertEqual(outcome.result?.exitCodeHex, "0x00000007")
            XCTAssertEqual(outcome.finalLine, "seemless: exit 7 (0x00000007)")
            XCTAssertNil(message)
            XCTAssertEqual(lines, [.vm(.ready), .note("exit 7 (0x00000007)")])
            // stdout and stderr both in the one log.
            let text = try String(contentsOf: log, encoding: .utf8)
            XCTAssertTrue(text.contains("seven"))
            XCTAssertTrue(text.contains("seemless: exit 7 (0x00000007)"))
            XCTAssertTrue(text.contains("FineWine: runner seemless (Seemless VM), target Windows 11"))
        }
    }

    func testLaunchByKey() throws {
        try run("", key: "Microsoft.Photos_8wekyb3d8bbwe!App") { _, fake, _, outcome, _, _ in
            let call = try XCTUnwrap(fake.calls("launch").first)
            XCTAssertEqual(Array(call[5...6]), ["--app-key", "Microsoft.Photos_8wekyb3d8bbwe!App"])
            XCTAssertFalse(call.contains("--path"))
            XCTAssertEqual(outcome.kind, .exited(0))
        }
    }

    func testExitCodeAboveAByte() throws {
        try run(#"C:\Tests\crash.exe"#) { _, _, _, outcome, message, _ in
            XCTAssertEqual(outcome.status, 5)
            XCTAssertEqual(outcome.kind, .exited(3221225477))
            XCTAssertNil(message)
        }
    }

    func testUnknownExitCode() throws {
        try run(#"C:\Tests\unknown.exe"#) { _, _, _, outcome, message, _ in
            XCTAssertEqual(outcome.kind, .exited(nil))
            XCTAssertNil(message)
        }
    }

    func testRefusedByTheGuest() throws {
        try run(#"C:\Tests\denied.exe"#) { _, _, _, outcome, message, _ in
            XCTAssertEqual(outcome.kind, .failed("refused"))
            XCTAssertEqual(message, tr("runner.err_refused", "access is denied"))
        }
    }

    func testRefusedWithoutAResultFile() throws {
        try run(#"C:\Tests\noresult.exe"#) { _, _, _, outcome, message, _ in
            XCTAssertNil(outcome.result)
            XCTAssertEqual(outcome.kind, .failed("refused"))
            XCTAssertEqual(message, tr("runner.err_refused", #"C:\Tests\noresult.exe was not found"#))
        }
    }

    func testVMFailure() throws {
        try run(#"C:\Tests\vmfail.exe"#) { _, _, _, outcome, message, lines in
            XCTAssertEqual(outcome.kind, .failed("vm"))
            XCTAssertEqual(message, tr("runner.err_vm", "Windows 11", #"couldn't start "Windows 11": its disk is in use by another program"#))
            XCTAssertEqual(lines.first, .vm(.starting("Windows 11")))
        }
    }

    func testGuestToolsTooOld() throws {
        try run(#"C:\Tests\toolsold.exe"#) { _, _, _, outcome, message, _ in
            XCTAssertTrue(outcome.guestToolsTooOld)
            XCTAssertEqual(message, tr("runner.err_old_guest_tools", "Windows 11", "Windows 11"))
        }
    }

    func testColdStartShowsTheLoadingWindow() throws {
        try run(#"C:\Tests\cold.exe"#) { _, _, _, outcome, _, lines in
            XCTAssertEqual(outcome.kind, .exited(0))
            var window = RunnerLoadingWindow()
            let actions = lines.map { window.take($0) } + [window.end()]
            XCTAssertEqual(actions, [.show(tr("runner.vm.starting_seemless")), .update(tr("runner.vm.starting", "Windows 11")),
                                     .update(tr("runner.vm.waiting")), .close, .none, .none])
        }
    }

    func testForceShutDownEndsTheRunnerAndStopsForce() throws {
        let sandbox = Sandbox()
        let (service, fake, prefix0) = try setUpPrefix(sandbox)
        let program = Program(name: "Waits", windowsPath: #"C:\Tests\wait.exe"#)
        let prefix = try service.addProgram(program, to: prefix0)
        let ended = LockedBox<RunnerOutcome?>(nil)
        let pid = try service.launch(programID: program.id, in: prefix, runnerEvents: { event in
            if case .ended(let outcome, _) = event { ended.set(outcome) }
        })
        XCTAssertTrue(waitUntil { FileManager.default.fileExists(atPath: fake.root.appendingPathComponent("started").path) })
        XCTAssertEqual(RunnerProcesses.shared.pids(prefix: prefix.directory), [pid])
        XCTAssertEqual(service.runningProgramNames(in: prefix), ["Waits"])
        XCTAssertEqual(try service.forceShutDown(prefix), 1)
        XCTAssertTrue(waitUntil { ended.get() != nil })
        XCTAssertEqual(ended.get()?.kind, .terminated(forced: false))
        XCTAssertEqual(ended.get()?.status, 143)
        XCTAssertEqual(ended.get()?.finalLine, "seemless: terminated")
        XCTAssertEqual(fake.calls("stop"), [["stop", "--prefix", prefix.directory.path, "--target", "Windows 11", "--force"]])
        XCTAssertEqual(RunnerProcesses.shared.pids(prefix: prefix.directory), [])
        // Shut Down asks the runner to stop, gracefully.
        try service.shutDown(prefix)
        XCTAssertEqual(fake.calls("stop").last, ["stop", "--prefix", prefix.directory.path, "--target", "Windows 11"])
    }

    func testToolsAndFilesFromTheMac() throws {
        let sandbox = Sandbox()
        let (service, fake, prefix) = try setUpPrefix(sandbox)
        let done = LockedBox(0)
        for tool in WineTool.allCases {
            try service.launch(tool: tool, in: prefix, onExit: { _ in done.update { $0 += 1 } })
        }
        XCTAssertTrue(waitUntil { done.get() == WineTool.allCases.count })
        XCTAssertEqual(Set(fake.calls("tool").map { $0[6] }),
                       ["regedit", "control", "taskmgr", "cmd", "notepad", "explorer", "appsfeatures", "settings"])
        XCTAssertEqual(Array(fake.calls("tool")[0].prefix(5)), ["tool", "--prefix", prefix.directory.path, "--target", "Windows 11"])

        let installer = sandbox.root.appendingPathComponent("Setup Thing.exe")
        sandbox.write("MZ", to: installer)
        try service.launch(executable: installer, in: prefix, onExit: { _ in done.update { $0 += 1 } })
        XCTAssertTrue(waitUntil { done.get() == WineTool.allCases.count + 1 })
        let call = try XCTUnwrap(fake.calls("run-file").first)
        XCTAssertEqual(Array(call.prefix(9)), ["run-file", "--prefix", prefix.directory.path, "--target", "Windows 11",
                                               "--file", installer.path, "--wait", "tree"])
        let script = sandbox.root.appendingPathComponent("run.bat")
        sandbox.write("@echo", to: script)
        XCTAssertThrowsError(try service.launch(executable: script, in: prefix))
    }

    // MARK: Reading the runner's output

    func testVMLines() {
        XCTAssertEqual(RunnerVMStep.parse("seemless: vm: starting Seemless", runtimeID: "seemless"), .startingSeemless)
        XCTAssertEqual(RunnerVMStep.parse(#"seemless: vm: resuming "My "VM""#, runtimeID: "seemless"), .resuming(#"My "VM"#))
        XCTAssertEqual(RunnerVMStep.parse("seemless: vm: updating Seemless Tools 0.0.20 → 0.0.21", runtimeID: "seemless"),
                       .updatingTools(from: "0.0.20", to: "0.0.21"))
        XCTAssertNil(RunnerVMStep.parse("seemless: copying setup.exe", runtimeID: "seemless"))
        XCTAssertNil(RunnerVMStep.parse("other: vm: ready", runtimeID: "seemless"))
        let client = RunnerClient(executable: URL(fileURLWithPath: "/x"), runtimeID: "seemless")
        XCTAssertEqual(client.progress(of: "seemless: deps: VCRedist: installing"), .note("deps: VCRedist: installing"))
        XCTAssertEqual(client.displayLine("Program says hi"), "Program says hi")
    }

    func testOutcomeWithoutResultFile() {
        XCTAssertEqual(RunnerOutcome(status: 137, result: nil, finalLine: "seemless: terminated").kind, .terminated(forced: true))
        XCTAssertEqual(RunnerOutcome(status: 127, result: nil, finalLine: "seemless: failed usage: --path: not absolute").kind, .failed("usage"))
        XCTAssertEqual(RunnerOutcome(status: 125, result: nil, finalLine: "seemless: failed runner: Seemless did not answer within 30 s").kind,
                       .failed("runner"))
        XCTAssertEqual(RunnerOutcome(status: 125, result: nil, finalLine: nil).kind, .failed("runner"))
        // A program that itself exits 126 is told apart by the result file.
        let real = RunnerResult(status: "exited", exitCode: 126)
        XCTAssertEqual(RunnerOutcome(status: 126, result: real, finalLine: "seemless: exit 126 (0x0000007E)").kind, .exited(126))
        XCTAssertNil(RunnerOutcome(status: 126, result: real, finalLine: nil).message(runtimeName: "S", target: "T"))
    }
}
