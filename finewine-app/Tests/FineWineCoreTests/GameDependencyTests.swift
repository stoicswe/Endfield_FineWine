import XCTest
@testable import FineWineCore

/// A game's own installers and Microsoft's Visual C++ libraries come first; the runtime's
/// built-in ones are the fallback.
final class GameDependencyTests: XCTestCase {
    /// Kept for the test: a Sandbox removes its folder when it goes.
    private var sandbox = Sandbox()

    private func planner(runs32Bit: Bool, settings: (inout PrefixSettings) -> Void = { _ in }) -> LaunchPlanner {
        let root = sandbox.makeRuntime()
        if runs32Bit {
            sandbox.write(Data(), to: root.appendingPathComponent("lib/wine/i386-windows/ntdll.dll"))
            sandbox.write(Data(), to: root.appendingPathComponent("lib/wine/aarch64-windows/xtajit.dll"))
        }
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "12.0"),
                                  root: root, kind: .managed)
        let dir = sandbox.root.appendingPathComponent("pfx")
        try! FileManager.default.createDirectory(at: dir.appendingPathComponent("drive_c"), withIntermediateDirectories: true)
        var prefix = Prefix(metadata: PrefixMetadata(name: "P", runtimeID: "r"), directory: dir)
        settings(&prefix.metadata.settings)
        return LaunchPlanner(runtime: runtime, prefix: prefix, baseEnvironment: ["PATH": "/usr/bin"])
    }

    func testRealRedistributableInstallersRunWhenTheRuntimeRuns32BitPrograms() {
        XCTAssertEqual(planner(runs32Bit: true).environment()[LaunchPlanner.noRedistStandInVariable], "1")
        XCTAssertNil(planner(runs32Bit: false).environment()[LaunchPlanner.noRedistStandInVariable],
                     "without a 32-bit side the stand-in stays")
    }

    func testTheUsersOwnStandInChoiceWins() {
        let p = planner(runs32Bit: true) {
            $0.environment = [EnvironmentVariable(name: LaunchPlanner.noRedistStandInVariable, value: "0")]
        }
        XCTAssertEqual(p.environment()[LaunchPlanner.noRedistStandInVariable], "0")
    }

    func testVisualCppLibrariesLoadNativeFirst() {
        let overrides = planner(runs32Bit: false).environment()["WINEDLLOVERRIDES"] ?? ""
        XCTAssertTrue(overrides.contains(defaultVisualCpp), overrides)
        XCTAssertEqual(LaunchPlanner.overrideNames(overrides).intersection(LaunchPlanner.visualCppLibraries).count,
                       LaunchPlanner.visualCppLibraries.count)
    }

    func testAnOrderTheUserSetIsKept() {
        let p = planner(runs32Bit: false) {
            $0.environment = [EnvironmentVariable(name: "WINEDLLOVERRIDES", value: "msvcp140=b")]
            $0.dllOverrides = [DLLOverride(name: "VCRUNTIME140.dll", order: .builtin)]
        }
        let overrides = p.environment()["WINEDLLOVERRIDES"] ?? ""
        let entries = overrides.split(separator: ";").map(String.init)
        XCTAssertTrue(entries.contains("msvcp140=b"), overrides)
        let defaults = entries.first { $0.hasSuffix("=n,b") && $0.contains("concrt140") } ?? ""
        XCTAssertFalse(defaults.split(separator: "=")[0].split(separator: ",").contains("msvcp140"), overrides)
        XCTAssertFalse(defaults.split(separator: "=")[0].split(separator: ",").contains("vcruntime140"),
                       "the prefix's registry override would be beaten by WINEDLLOVERRIDES: \(overrides)")
        XCTAssertTrue(defaults.contains("vcruntime140_1"), overrides)
    }

    func testAGameFixReplacesTheDefaultForItsLibrary() {
        let all = "winemenubuilder.exe=d;" + defaultVisualCpp + ";dinput8=n,b"
        let result = LaunchPlanner.removingDefaultVisualCpp(["msvcp140"], from: all)
        XCTAssertTrue(result.hasPrefix("winemenubuilder.exe=d;concrt140,msvcp140_1,"), result)
        XCTAssertTrue(result.hasSuffix(";dinput8=n,b"), result)
        XCTAssertEqual(LaunchPlanner.removingDefaultVisualCpp(Set(LaunchPlanner.visualCppLibraries), from: all),
                       "winemenubuilder.exe=d;dinput8=n,b")
        XCTAssertEqual(LaunchPlanner.removingDefaultVisualCpp(["msvcp140"], from: "msvcp140=n,b"), "",
                       "an entry of only Visual C++ names in FineWine's order is FineWine's own")
        XCTAssertEqual(LaunchPlanner.removingDefaultVisualCpp(["msvcp140"], from: "msvcp140,d3d11=n,b"),
                       "msvcp140,d3d11=n,b", "an entry with other names is the user's and stays")
    }
}
