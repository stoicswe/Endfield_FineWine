import XCTest
@testable import FineWineCore

final class ParadoxDowserTests: XCTestCase {
    /// A PE header with just what `onlyLoadsBelow4GB` reads.
    private func pe(magic: Int = 0x20B, base: UInt64, stripped: Bool, relocationSize: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: 0x200)
        func put16(_ o: Int, _ v: Int) { bytes[o] = UInt8(v & 0xFF); bytes[o + 1] = UInt8((v >> 8) & 0xFF) }
        func put32(_ o: Int, _ v: Int) { put16(o, v & 0xFFFF); put16(o + 2, (v >> 16) & 0xFFFF) }
        put16(0, 0x5A4D)
        put32(0x3C, 0x40)
        put32(0x40, 0x4550)
        put16(0x40 + 4, magic == 0x20B ? 0x8664 : 0x14C)
        put16(0x40 + 22, stripped ? 0x0223 : 0x0022)
        let optional = 0x40 + 24
        put16(optional, magic)
        put32(optional + 24, Int(base & 0xFFFF_FFFF))
        put32(optional + 28, Int(base >> 32))
        put32(optional + 112 + 5 * 8 + 4, relocationSize)
        return Data(bytes)
    }

    func testOnlyAFixedLow64BitImageIsRecognised() {
        // Paradox's dowser: Go 1.13, 0x400000, relocations stripped.
        XCTAssertTrue(ParadoxDowser.onlyLoadsBelow4GB(pe(base: 0x400000, stripped: true, relocationSize: 0)))
        XCTAssertTrue(ParadoxDowser.onlyLoadsBelow4GB(pe(base: 0x400000, stripped: false, relocationSize: 0)))
        // Relocatable, or already above 4 GB (Cities2.exe: 0x140000000 with relocations).
        XCTAssertFalse(ParadoxDowser.onlyLoadsBelow4GB(pe(base: 0x400000, stripped: false, relocationSize: 0x100)))
        XCTAssertFalse(ParadoxDowser.onlyLoadsBelow4GB(pe(base: 0x1_4000_0000, stripped: false, relocationSize: 0x650)))
        XCTAssertFalse(ParadoxDowser.onlyLoadsBelow4GB(pe(base: 0x1_4000_0000, stripped: true, relocationSize: 0)))
        // 32-bit programs run in their own window and are left alone; so is anything not a PE.
        XCTAssertFalse(ParadoxDowser.onlyLoadsBelow4GB(pe(magic: 0x10B, base: 0x400000, stripped: true, relocationSize: 0)))
        XCTAssertFalse(ParadoxDowser.onlyLoadsBelow4GB(Data("not a program".utf8)))
    }

    private func fixture(standIn: Bool = true, settings: Bool = true, fixedLow: Bool = true)
        -> (Sandbox, LaunchPlanner, Program, URL) {
        let sandbox = Sandbox()
        let root = sandbox.makeRuntime()
        let standInURL = root.appendingPathComponent(ParadoxDowser.runtimePath)
        if standIn { sandbox.write(Data("MZ stand-in".utf8), to: standInURL) }
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "11.21"),
                                  root: root, kind: .managed)
        let prefix = Prefix(metadata: PrefixMetadata(name: "P", runtimeID: "r"),
                            directory: sandbox.root.appendingPathComponent("pfx"))
        let launcher = prefix.directory.appendingPathComponent("drive_c/Games/Cities Skylines II/Launcher")
        sandbox.write(pe(base: fixedLow ? 0x400000 : 0x1_4000_0000, stripped: fixedLow, relocationSize: fixedLow ? 0 : 0x100),
                      to: launcher.appendingPathComponent("dowser.exe"))
        if settings { sandbox.write("{}", to: launcher.appendingPathComponent("launcher-settings.json")) }
        let planner = LaunchPlanner(runtime: runtime, prefix: prefix, baseEnvironment: [:])
        let program = Program(name: "Cities: Skylines II",
                              windowsPath: #"C:\Games\Cities Skylines II\Launcher\dowser.exe"#, arguments: ["--x"])
        return (sandbox, planner, program, standInURL)
    }

    func testDowserIsStartedThroughTheStandInWithItsOwnPathFirst() throws {
        let (sandbox, planner, program, standIn) = fixture(); _ = sandbox
        let plan = try planner.plan(for: program)
        let standInPath = WindowsPath.windowsPath(for: standIn, inPrefix: planner.prefix.directory)
        XCTAssertTrue(standInPath.hasPrefix("Z:\\"))
        XCTAssertEqual(plan.arguments, [standInPath, program.windowsPath, "--x"])
        XCTAssertTrue(plan.notes.contains(ParadoxDowser.note))
    }

    func testOtherDowsersAndRuntimesWithoutTheStandInAreLeftAlone() throws {
        for (standIn, settings, fixedLow) in [(false, true, true), (true, false, true), (true, true, false)] {
            let (sandbox, planner, program, _) = fixture(standIn: standIn, settings: settings, fixedLow: fixedLow); _ = sandbox
            let plan = try planner.plan(for: program)
            XCTAssertEqual(plan.arguments, [program.windowsPath, "--x"], "\(standIn) \(settings) \(fixedLow)")
            XCTAssertFalse(plan.notes.contains(ParadoxDowser.note))
        }
    }

    func testARuntimeWithWineMonoKeepsDotNetOnWhileAPrefixIsSetUp() throws {
        let sandbox = Sandbox()
        let root = sandbox.makeRuntime()
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "11.21"),
                                  root: root, kind: .managed)
        let prefix = Prefix(metadata: PrefixMetadata(name: "P", runtimeID: "r"),
                            directory: sandbox.root.appendingPathComponent("pfx"))
        XCTAssertFalse(runtime.hasWineMono)
        var planner = LaunchPlanner(runtime: runtime, prefix: prefix, baseEnvironment: [:])
        XCTAssertEqual(planner.addonOverrides, "mscoree=d;mshtml=d")

        // Only the layout Wine looks for counts: the ARM64 libmono in wine-mono-<version>.
        sandbox.write(Data(), to: root.appendingPathComponent("share/wine/mono/wine-mono-11.3.0/lib/x.dll"))
        XCTAssertFalse(runtime.hasWineMono)
        sandbox.write(Data(), to: root.appendingPathComponent("share/wine/mono/wine-mono-11.3.0/bin/libmono-2.0-arm64.dll"))
        XCTAssertTrue(runtime.hasWineMono)
        planner = LaunchPlanner(runtime: runtime, prefix: prefix, baseEnvironment: [:])
        XCTAssertEqual(planner.addonOverrides, "mshtml=d")
        let boot = try planner.plan(for: .update)
        XCTAssertFalse(boot.environment["WINEDLLOVERRIDES"]?.contains("mscoree") ?? false)
        XCTAssertTrue(boot.environment["WINEDLLOVERRIDES"]?.contains("mshtml=d") ?? false)
        XCTAssertFalse(try planner.warmUpPlan().environment["WINEDLLOVERRIDES"]?.contains("mscoree") ?? false)
    }
}
