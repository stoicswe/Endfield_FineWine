import XCTest
@testable import FineWineCore

final class UnrealEngineConfigTests: XCTestCase {
    let evict = [(name: "r.pso.evictiontime", value: "0")]

    func testMetalGearSolidDeltaTurnsPipelineEvictionOff() {
        let fixes = GameFixes.fixes(forSteamAppID: "2417610")
        XCTAssertEqual(fixes.unrealEngine, UnrealEngineSettings(project: "MGSDelta", systemSettings: [("r.pso.evictiontime", "0")]))
        XCTAssertFalse(fixes.isEmpty)
        XCTAssertTrue(fixes.environment.isEmpty)
        XCTAssertNil(GameFixes.fixes(forSteamAppID: "553850").unrealEngine)
    }

    func testAnEmptyFileGetsTheSection() {
        XCTAssertEqual(UnrealEngineConfig.updated("", with: evict), "[SystemSettings]\nr.pso.evictiontime=0\n")
    }

    func testASectionIsAddedAfterOthersWithABlankLine() {
        let text = "[Core.System]\nPaths=a\nPaths=b\n"
        XCTAssertEqual(UnrealEngineConfig.updated(text, with: evict),
                       "[Core.System]\nPaths=a\nPaths=b\n\n[SystemSettings]\nr.pso.evictiontime=0\n")
    }

    func testAnExistingValueIsReplacedAndTheRestKept() {
        let text = "[SystemSettings]\nr.Foo=1\nR.PSO.EvictionTime=60\n\n[WindowsApplication.Accessibility]\nStickyKeysHotkey=False\n"
        XCTAssertEqual(UnrealEngineConfig.updated(text, with: evict),
                       "[SystemSettings]\nr.Foo=1\nr.pso.evictiontime=0\n\n[WindowsApplication.Accessibility]\nStickyKeysHotkey=False\n")
    }

    func testAMissingValueGoesAtTheEndOfItsSectionNotAnother() {
        let text = "[SystemSettings]\nr.Foo=1\n\n[Other]\nr.pso.evictiontime=5\n"
        XCTAssertEqual(UnrealEngineConfig.updated(text, with: evict),
                       "[SystemSettings]\nr.Foo=1\nr.pso.evictiontime=0\n\n[Other]\nr.pso.evictiontime=5\n")
    }

    func testWindowsLineEndingsStayAndASecondRunChangesNothing() {
        let text = "[Core.System]\r\nPaths=a\r\n"
        let once = UnrealEngineConfig.updated(text, with: evict)
        XCTAssertEqual(once, "[Core.System]\r\nPaths=a\r\n\r\n[SystemSettings]\r\nr.pso.evictiontime=0\r\n")
        XCTAssertEqual(UnrealEngineConfig.updated(once, with: evict), once)
    }

    func testTheFileOfEachPrefixUserIsWritten() throws {
        let fm = FileManager.default
        let prefix = fm.temporaryDirectory.appendingPathComponent("unreal-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: prefix) }
        try fm.createDirectory(at: prefix.appendingPathComponent("drive_c/users/Public"), withIntermediateDirectories: true)
        try fm.createDirectory(at: prefix.appendingPathComponent("drive_c/users/someone"), withIntermediateDirectories: true)
        let settings = GameFixes.fixes(forSteamAppID: "2417610").unrealEngine!
        let changed = UnrealEngineConfig.apply(settings, inPrefix: prefix)
        let ini = prefix.appendingPathComponent("drive_c/users/someone/AppData/Local/MGSDelta/Saved/Config/Windows/Engine.ini")
        XCTAssertEqual(changed.map(\.path), [ini.path])
        XCTAssertEqual(try String(contentsOf: ini, encoding: .utf8), "[SystemSettings]\nr.pso.evictiontime=0\n")
        XCTAssertTrue(UnrealEngineConfig.apply(settings, inPrefix: prefix).isEmpty)
    }
}

final class UnrealEngineProjectTests: XCTestCase {
    func makeGame(_ root: URL) throws -> (launcher: URL, shipping: URL) {
        let fm = FileManager.default
        let bin = root.appendingPathComponent("MGSDelta/MGSDelta/Binaries/Win64")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let shipping = bin.appendingPathComponent("MGSDelta-Win64-Shipping.exe")
        let launcher = root.appendingPathComponent("MGSDelta/MGSDelta.exe")
        fm.createFile(atPath: shipping.path, contents: Data())
        fm.createFile(atPath: launcher.path, contents: Data())
        return (launcher, shipping)
    }

    func testTheProjectIsFoundFromEitherProgram() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ue-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let game = try makeGame(root)
        XCTAssertEqual(UnrealEngineProject.name(forProgramAt: game.shipping), "MGSDelta")
        XCTAssertEqual(UnrealEngineProject.name(forProgramAt: game.launcher), "MGSDelta")
        XCTAssertEqual(UnrealEngineProject.drawingExecutables(forProgramAt: game.launcher), ["MGSDelta-Win64-Shipping.exe"])
        XCTAssertNil(UnrealEngineProject.name(forProgramAt: root.appendingPathComponent("Other/game.exe")))
    }

    func testOnlyFineWinesOwnValueIsTakenOut() {
        let text = "[SystemSettings]\nr.ShaderPipelineCache.Enabled=0\nr.Foo=1\n"
        XCTAssertEqual(UnrealEngineConfig.removing(text, name: "r.ShaderPipelineCache.Enabled", ifValue: "0"),
                       "[SystemSettings]\nr.Foo=1\n")
        let player = "[SystemSettings]\nr.ShaderPipelineCache.Enabled=1\n"
        XCTAssertEqual(UnrealEngineConfig.removing(player, name: "r.ShaderPipelineCache.Enabled", ifValue: "0"), player)
    }

    func testEditsGoIntoTheExistingConfigFolderAndComeOutAgain() throws {
        let fm = FileManager.default
        let prefix = fm.temporaryDirectory.appendingPathComponent("ue-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: prefix) }
        let config = prefix.appendingPathComponent("drive_c/users/me/AppData/Local/Game/Saved/Config/WindowsNoEditor")
        try fm.createDirectory(at: config, withIntermediateDirectories: true)
        let changed = UnrealEngineConfig.edit(project: "Game", inPrefix: prefix,
                                              set: [("r.ShaderPipelineCache.Enabled", "0")], removeIfFineWines: [])
        XCTAssertEqual(changed.map(\.lastPathComponent), ["Engine.ini"])
        let ini = config.appendingPathComponent("Engine.ini")
        XCTAssertEqual(try String(contentsOf: ini, encoding: .utf8), "[SystemSettings]\nr.ShaderPipelineCache.Enabled=0\n")
        XCTAssertFalse(fm.fileExists(atPath: config.deletingLastPathComponent().appendingPathComponent("Windows").path))
        UnrealEngineConfig.edit(project: "Game", inPrefix: prefix, set: [],
                                removeIfFineWines: [("r.ShaderPipelineCache.Enabled", "0")])
        XCTAssertEqual(try String(contentsOf: ini, encoding: .utf8), "[SystemSettings]\n")
    }

    func testPrefixSettingsDefaultsAndVariable() throws {
        let settings = PrefixSettings()
        XCTAssertTrue(settings.metalPipelineArchive)
        XCTAssertTrue(settings.tuneShaderCompilation)
        XCTAssertFalse(settings.skipUnrealShaderSetup)
        // Set by LaunchPlanner for KosmicKrisp only, never by the settings themselves.
        XCTAssertNil(settings.environmentVariables().first { $0.0 == "FW_KK_MAX_CONCURRENT_COMPILATION" })
        // Old prefix files without the keys get the defaults.
        let decoded = try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(decoded.metalPipelineArchive && decoded.tuneShaderCompilation && !decoded.skipUnrealShaderSetup)
        XCTAssertGreaterThan(HostMachine.performanceCores, 0)
    }
}

final class ShaderCacheEntriesTests: XCTestCase {
    func testTheArchiveAndAnUnrealGamesDXMTCacheAreListedWithSizes() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("sc-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let prefixDir = root.appendingPathComponent("prefix"), system = root.appendingPathComponent("system")
        let game = try UnrealEngineProjectTests().makeGame(prefixDir.appendingPathComponent("drive_c/Games"))
        let archive = ShaderCaches.kosmicKrispArchiveDirectory(inPrefix: prefixDir)
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        try Data(count: 5000).write(to: archive.appendingPathComponent("a.mtl4archive"))
        let mesa = ShaderCaches.mesaDirectory(inPrefix: prefixDir).appendingPathComponent("mesa_shader_cache/00")
        try fm.createDirectory(at: mesa, withIntermediateDirectories: true)
        try Data(count: 3000).write(to: mesa.appendingPathComponent("entry"))
        let dxmt = system.appendingPathComponent("dxmt/MGSDelta-Win64-Shipping.exe/com.apple.metal")
        try fm.createDirectory(at: dxmt, withIntermediateDirectories: true)
        try Data(count: 9000).write(to: dxmt.appendingPathComponent("libraries.data"))
        let shared = system.appendingPathComponent("org.finewine.game/com.apple.metal")
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        try Data(count: 100).write(to: shared.appendingPathComponent("x"))

        var prefix = Prefix(metadata: PrefixMetadata(name: "t"), directory: prefixDir)
        prefix.metadata.programs = [Program(name: "MGS", windowsPath: WindowsPath.windowsPath(for: game.launcher, inPrefix: prefixDir))]
        let caches = ShaderCaches(systemCacheDirectory: system)
        let entries = caches.entries(for: prefix)
        XCTAssertEqual(Set(entries.map(\.kind)), Set<ShaderCaches.Kind>([.kosmicKrispArchive, .kosmicKrispShaders, .dxmt, .metal]))
        XCTAssertTrue(entries.allSatisfy { $0.bytes > 0 })
        XCTAssertEqual(entries.filter(\.shared).map(\.kind), [.metal])

        caches.clear(for: prefix, includingShared: false)
        XCTAssertFalse(fm.fileExists(atPath: archive.path))
        XCTAssertFalse(fm.fileExists(atPath: ShaderCaches.mesaDirectory(inPrefix: prefixDir).path))
        XCTAssertFalse(fm.fileExists(atPath: dxmt.deletingLastPathComponent().path))
        XCTAssertTrue(fm.fileExists(atPath: shared.path))
    }
}
