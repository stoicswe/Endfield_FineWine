import XCTest
@testable import FineWineCore

/// FineWine's reading of the runner against Seemless's own contract fixtures
/// (kit/Tests/SeemlessKitTests/Fixtures/finewine-runner-v1, MIT data), read in place from a
/// Seemless checkout beside this one. Skipped when they are not there; `SEEMLESS_FIXTURES`
/// names another folder.
final class RunnerFixtureTests: XCTestCase {
    private static var folder: URL {
        if let named = ProcessInfo.processInfo.environment["SEEMLESS_FIXTURES"], !named.isEmpty {
            return URL(fileURLWithPath: named, isDirectory: true)
        }
        // finewine-app/Tests/FineWineCoreTests → the folder holding FineWine's checkout.
        let checkouts = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../..").standardizedFileURL
        return checkouts.appendingPathComponent("Seemless/kit/Tests/SeemlessKitTests/Fixtures/finewine-runner-v1", isDirectory: true)
    }

    private func load(_ name: String) throws -> [String: Any] {
        let url = Self.folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("Seemless's runner fixtures are not at \(url.path)")
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func cases() throws -> [[String: Any]] {
        try XCTUnwrap(load("cases.json")["cases"] as? [[String: Any]])
    }

    private static let runCommands: Set<String> = ["launch", "run-file", "tool", "play"]

    /// Every run case: its exit status, result file and final line read as §2A.5 says.
    func testEveryRunCaseIsReadAsTheContractSays() throws {
        var checked = 0
        for item in try cases() {
            let name = item["name"] as? String ?? "?"
            let argv = item["argv"] as? [String] ?? []
            guard let command = argv.first, Self.runCommands.contains(command) || command == "frobnicate" else { continue }
            let status = Int32(try XCTUnwrap(item["status"] as? Int, name))
            let final = (item["final"] as? String) ?? (item["finalPrefix"] as? String).map { $0 + " (fixture)" }
            var result: RunnerResult?
            if let fields = item["result"] as? [String: Any] {
                var full: [String: Any] = ["protocol": 1, "exitCode": NSNull(), "exitCodeHex": NSNull(), "pid": NSNull(),
                                           "failure": NSNull(), "reason": NSNull(), "started": NSNull(), "ended": NSNull()]
                fields.forEach { full[$0.key] = $0.value }
                result = try JSONDecoder().decode(RunnerResult.self, from: JSONSerialization.data(withJSONObject: full))
            }
            for withResult in result == nil ? [false] : [true, false] {
                let outcome = RunnerOutcome(status: status, result: withResult ? result : nil, finalLine: final)
                let label = "\(name) (\(withResult ? "with" : "without") the result file)"
                switch status {
                case 143: XCTAssertEqual(outcome.kind, .terminated(forced: false), label)
                case 137: XCTAssertEqual(outcome.kind, .terminated(forced: true), label)
                case 125:
                    guard case .failed(let failure) = outcome.kind else { XCTFail(label); continue }
                    XCTAssertTrue(["vm", "runner"].contains(failure), label)
                    XCTAssertNotNil(outcome.message(runtimeName: "Seemless VM", target: "Windows 11"), label)
                case 126:
                    XCTAssertEqual(outcome.kind, .failed("refused"), label)
                    XCTAssertNotNil(outcome.message(runtimeName: "Seemless VM", target: "Windows 11"), label)
                case 127:
                    XCTAssertEqual(outcome.kind, .failed("usage"), label)
                default:
                    let expected = (item["result"] as? [String: Any])?["exitCode"] as? Int ?? Int(status)
                    XCTAssertEqual(outcome.kind, .exited(expected), label)
                    XCTAssertNil(outcome.message(runtimeName: "Seemless VM", target: "Windows 11"), label)
                }
                if let result = withResult ? result : nil, let failure = result.failure {
                    XCTAssertEqual(outcome.kind, .failed(failure), label)
                }
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 20)
    }

    /// FineWine's own `launch` argv equals each launch case's that isn't a usage error
    /// (FineWine always adds `--wait tree`, the default).
    func testFineWinesLaunchArgumentsMatchTheCases() throws {
        let prefix = URL(fileURLWithPath: "/tmp/finewine fixture prefix", isDirectory: true)
        let result = URL(fileURLWithPath: "/tmp/finewine fixture prefix.result.json")
        var checked = 0
        for item in try cases() {
            let argv = (item["argv"] as? [String] ?? []).map {
                $0.replacingOccurrences(of: "{prefix}", with: prefix.path).replacingOccurrences(of: "{result}", with: result.path)
            }
            guard argv.first == "launch", item["status"] as? Int != 127 else { continue }
            func value(_ option: String) -> String? { argv.firstIndex(of: option).map { argv[$0 + 1] } }
            var arguments: [String] = []
            for (index, element) in argv.enumerated() where element == "--arg" { arguments.append(argv[index + 1]) }
            let item2: RunnerClient.LaunchItem = value("--app-key").map { .appKey($0) } ?? .path(value("--path") ?? "")
            var ours = RunnerClient.launchArguments(prefix: prefix, target: try XCTUnwrap(value("--target")), program: item2,
                                                    workingDirectory: value("--cwd"), arguments: arguments,
                                                    result: value("--result").map { URL(fileURLWithPath: $0) })
            if let wait = ours.firstIndex(of: "--wait"), !argv.contains("--wait") { ours.removeSubrange(wait...wait + 1) }
            XCTAssertEqual(ours, argv, item["name"] as? String ?? "")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 5)
    }

    func testHelloFixtureIsAccepted() throws {
        let hello = try XCTUnwrap(try cases().first { $0["name"] as? String == "hello" }?["json"] as? [String: Any])
        let decoded = try JSONDecoder().decode(RunnerHello.self, from: JSONSerialization.data(withJSONObject: hello))
        XCTAssertEqual(decoded.protocol, RuntimeManifest.runnerProtocolVersion)
        XCTAssertTrue(decoded.has("channel.v1"))
    }

    /// vm-progress.json: every `vm:` line is read, in step order, and the loading window opens
    /// only for a line other than `ready` and closes at `ready` or the final line (§2A.12).
    func testVMProgressTranscripts() throws {
        let transcripts = try XCTUnwrap(load("vm-progress.json")["transcripts"] as? [[String: Any]])
        XCTAssertGreaterThan(transcripts.count, 5)
        for transcript in transcripts {
            let name = transcript["name"] as? String ?? "?"
            let lines = try XCTUnwrap(transcript["stderr"] as? [String], name)
            let steps = lines.compactMap { RunnerVMStep.parse($0, runtimeID: "seemless") }
            XCTAssertEqual(steps.count, lines.count, "\(name): every line is a vm step")
            XCTAssertEqual(steps.map(\.number), steps.map(\.number).sorted(), name)
            var window = RunnerLoadingWindow()
            let actions = steps.map { window.take(.vm($0)) }
            let onlyReady = steps == [.ready]
            if let final = transcript["final"] as? String {
                XCTAssertFalse(steps.contains(.ready), name)
                let outcome = RunnerOutcome(status: Int32(transcript["status"] as? Int ?? 0), result: nil, finalLine: final)
                guard case .failed(let failure) = outcome.kind else { XCTFail(name); continue }
                XCTAssertTrue(["vm", "runner"].contains(failure), name)
                XCTAssertNotNil(outcome.reason, name)
                XCTAssertEqual(window.end(), .close, "\(name): the final line closes the window")
            } else {
                XCTAssertEqual(steps.last, .ready, name)
                XCTAssertEqual(steps.filter { $0 == .ready }.count, 1, name)
                XCTAssertEqual(actions.last, onlyReady ? RunnerLoadingWindow.Action.none : .close, name)
                XCTAssertEqual(window.end(), .none, name)
            }
            if onlyReady { XCTAssertFalse(window.isShown, name) }
        }
    }
}

/// The runner installed on this Mac, through FineWine's real data folder: run only with
/// `FINEWINE_REAL_RUNNER=1`. Read-only: `hello` and `targets`; nothing is launched.
final class RealRunnerTests: XCTestCase {
    func testTheInstalledSeemlessRunnerIsAccepted() throws {
        guard ProcessInfo.processInfo.environment["FINEWINE_REAL_RUNNER"] == "1" else {
            throw XCTSkip("set FINEWINE_REAL_RUNNER=1 to check the installed Seemless runner")
        }
        RunnerHelloCache.shared.forget()
        let store = RuntimeStore(paths: .standard(), bundledRoot: nil)
        let runtime = try XCTUnwrap(store.runtime(id: "seemless"), "no seemless runtime in FineWine's Runtimes folder")
        print("real runner: \(runtime.name) at \(runtime.runnerExecutable?.path ?? "-")")
        XCTAssertTrue(runtime.isRunner)
        XCTAssertEqual(runtime.problems(), [])
        let hello = try XCTUnwrap(runtime.runnerHello)
        print("real runner hello: protocol \(hello.protocol), runner \(hello.runner), version \(hello.version), features \(hello.features)")
        let targets = try XCTUnwrap(runtime.runnerClient).targets()
        print("real runner targets: " + targets.map { "\($0.id) [\($0.state)\($0.note.map { ": " + $0 } ?? "")]" }.joined(separator: ", "))
    }
}
