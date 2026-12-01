import XCTest
@testable import FineWineCore

final class ShaderCachesTests: XCTestCase {
    func testOnlyAChangeOfWhatDrawsDirect3DClearsThem() {
        let sandbox = Sandbox()
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "11.21"),
                                  root: sandbox.makeRuntime(), kind: .managed)
        let planner = LaunchPlanner(runtime: runtime, prefix: Prefix(metadata: PrefixMetadata(name: "P", runtimeID: "r"),
                                                                     directory: sandbox.root.appendingPathComponent("pfx")),
                                    baseEnvironment: [:], macOSMajorVersion: 26)
        func rendererChanged(from old: PrefixSettings?, to new: PrefixSettings) -> Bool {
            ShaderCaches.rendererChanged(from: old, to: new, planner: planner)
        }
        var old = PrefixSettings(), new = PrefixSettings()
        XCTAssertFalse(rendererChanged(from: old, to: new))
        XCTAssertFalse(rendererChanged(from: nil, to: new), "a prefix that was never applied has nothing cached")
        new.metalHUD = true
        XCTAssertFalse(rendererChanged(from: old, to: new), "another setting")
        new.direct3D9Backend = .dxvk
        XCTAssertTrue(rendererChanged(from: old, to: new), "Direct3D 9 to Vulkan")
        XCTAssertTrue(rendererChanged(from: new, to: old), "and back")
        old.direct3D9Backend = .mtld3d
        XCTAssertTrue(rendererChanged(from: old, to: new), "Direct3D 9 from Metal to Vulkan")
        old = PrefixSettings()
        old = PrefixSettings(); new = PrefixSettings(); new.graphicsBackend = .wined3d
        XCTAssertTrue(rendererChanged(from: old, to: new), "another backend for Direct3D 10 and 11")
    }

    func testClearingRemovesTheCachesOfThePrefixsProgramsAndMetals() throws {
        let sandbox = Sandbox(), fm = FileManager.default
        let system = sandbox.root.appendingPathComponent("cache")
        let dir = sandbox.root.appendingPathComponent("pfx")
        try fm.createDirectory(at: dir.appendingPathComponent("drive_c/Game"), withIntermediateDirectories: true)
        var metadata = PrefixMetadata(name: "P", runtimeID: "r")
        metadata.programs = [Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#)]
        let prefix = Prefix(metadata: metadata, directory: dir)

        let dxvkInPrefix = ShaderCaches.dxvkDirectory(inPrefix: dir).appendingPathComponent("Game.dxvk-cache")
        let dxvkBesideTheGame = dir.appendingPathComponent("drive_c/Game/Game.dxvk-cache")
        let dxmt = system.appendingPathComponent("dxmt/Game.exe/shaders_320.db")
        let metal = system.appendingPathComponent("org.finewine.game/com.apple.metal/1/functions.data")
        // What must stay: another game's DXMT cache, another program's Metal cache, the game.
        let otherDXMT = system.appendingPathComponent("dxmt/Other.exe/shaders_320.db")
        let otherMetal = system.appendingPathComponent("com.apple.finder/com.apple.metal/1/functions.data")
        let mtld3dBesideTheGame = dir.appendingPathComponent("drive_c/Game/mtld3d_shaders.bin")
        let game = dir.appendingPathComponent("drive_c/Game/Game.exe")
        for file in [dxvkInPrefix, dxvkBesideTheGame, mtld3dBesideTheGame, dxmt, metal, otherDXMT, otherMetal, game] { sandbox.write("x", to: file) }

        let caches = ShaderCaches(systemCacheDirectory: system)
        XCTAssertTrue(caches.locations(for: prefix).map { $0.resolvingSymlinksInPath().path }
                        .contains(mtld3dBesideTheGame.resolvingSymlinksInPath().path), "mtld3d keeps it beside the executable")
        let removed = caches.clear(for: prefix)
        XCTAssertEqual(removed.count, 5)
        for gone in [dxvkInPrefix, dxvkBesideTheGame, mtld3dBesideTheGame, dxmt, metal] {
            XCTAssertFalse(fm.fileExists(atPath: gone.path), gone.path)
        }
        for kept in [otherDXMT, otherMetal, game] {
            XCTAssertTrue(fm.fileExists(atPath: kept.path), kept.path)
        }

        // Without the system folder (a service that was not given it) only the prefix's own go.
        for file in [dxvkInPrefix, dxmt] { sandbox.write("x", to: file) }
        ShaderCaches(systemCacheDirectory: nil).clear(for: prefix)
        XCTAssertFalse(fm.fileExists(atPath: dxvkInPrefix.path))
        XCTAssertTrue(fm.fileExists(atPath: dxmt.path))
    }

    func testMtld3dsCacheIsListedOncePerFolder() {
        let dir = URL(fileURLWithPath: "/nonexistent/pfx")
        var metadata = PrefixMetadata(name: "P", runtimeID: "r")
        metadata.programs = [Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#),
                             Program(name: "Setup", windowsPath: #"C:\Game\Setup.exe"#)]
        let locations = ShaderCaches(systemCacheDirectory: nil).locations(for: Prefix(metadata: metadata, directory: dir))
        XCTAssertEqual(locations.filter { $0.lastPathComponent == ShaderCaches.mtld3dCacheName }.count, 1)
        XCTAssertTrue(locations.contains(dir.appendingPathComponent("drive_c/Game/mtld3d_shaders.bin")))
    }
}
