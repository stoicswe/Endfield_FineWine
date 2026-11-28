import XCTest
@testable import FineWineCore

/// A 32-bit x86 executable with the given imports: `ImportingPE`'s, with the machine field
/// saying i386 (the only field `WindowsExecutable.is32BitProgram` reads).
enum ImportingPE32 {
    static func make(imports: [String]) -> Data {
        var data = ImportingPE.make(imports: imports)
        data.replaceSubrange(0x84..<0x86, with: Bytes.le16(0x014C))
        return data
    }
}

final class GLDirectTests: XCTestCase {
    private static let gldirectSpec = GraphicsBackendSpec(dllPath: "lib/gldirect/i386-windows", overrides: [:])
    private static let dxvkSpec = GraphicsBackendSpec(dllPath: "lib/dxvk", overrides: [:])

    private struct Fixture {
        let sandbox = Sandbox()
        let runner = RecordingRunner()
        let service: PrefixService
        let runtime: WineRuntime
        var prefix: Prefix
        let program: Program

        init(graphics: [String: GraphicsBackendSpec] = ["gldirect": GLDirectTests.gldirectSpec,
                                                        "dxvk-d3d9": GLDirectTests.dxvkSpec],
             exe: Data = ImportingPE32.make(imports: ["KERNEL32.dll", "OPENGL32.dll"]),
             version: String = "1") {
            service = PrefixService(paths: sandbox.paths, runner: runner)
            let source = sandbox.makeRuntime(manifest: RuntimeManifest(id: "fw", name: "FineWine", version: version,
                                                                       wineVersion: "11.21", graphics: graphics))
            sandbox.write("GLDirect opengl32 v1", to: source.appendingPathComponent("lib/gldirect/i386-windows/opengl32.dll"))
            sandbox.write("[gldirect]\nsplash=0\n", to: source.appendingPathComponent("lib/gldirect/i386-windows/gldirect.ini"))
            runtime = try! service.runtimes.installManaged(from: source)
            prefix = try! service.createPrefix(name: "CoD", runtime: runtime, profile: nil)
            sandbox.write(exe, to: prefix.driveC.appendingPathComponent("CoD/CoDSP.exe"))
            prefix = try! service.addProgram(Program(name: "Call of Duty", windowsPath: #"C:\CoD\CoDSP.exe"#,
                                                     openGLThroughDirect3D9: true), to: prefix)
            program = prefix.metadata.programs[0]
        }

        var gameFolder: URL { prefix.driveC.appendingPathComponent("CoD") }
        func beside(_ name: String) -> URL { gameFolder.appendingPathComponent(name) }
        func runtimeFile(_ name: String) -> URL { runtime.root.appendingPathComponent("lib/gldirect/i386-windows/\(name)") }

        mutating func setChoice(_ on: Bool) {
            var edited = program
            edited.openGLThroughDirect3D9 = on
            prefix.metadata.programs[0] = edited
            try! service.prefixes.save(prefix)
        }
    }

    // MARK: When it is offered

    func testOfferedOnlyForA32BitProgramWithBothRuntimeEntries() {
        let f = Fixture()
        let exe = f.beside("CoDSP.exe")
        XCTAssertEqual(GLDirect.offer(forExecutableAt: exe, runtime: f.runtime), .importsOpenGL)

        // A 32-bit program that does not import OpenGL may still load it: offered, with a note.
        let dynamic = f.beside("Loader.exe")
        f.sandbox.write(ImportingPE32.make(imports: ["KERNEL32.dll"]), to: dynamic)
        XCTAssertEqual(GLDirect.offer(forExecutableAt: dynamic, runtime: f.runtime), .mayLoadOpenGL)
        XCTAssertTrue(GLDirect.Offer.mayLoadOpenGL.isOffered)

        // Not for a 64-bit program, even one that imports OpenGL.
        let x64 = f.beside("Game64.exe")
        f.sandbox.write(ImportingPE.make(imports: ["OPENGL32.dll"]), to: x64)
        XCTAssertEqual(GLDirect.offer(forExecutableAt: x64, runtime: f.runtime), .not32Bit)
        XCTAssertEqual(GLDirect.offer(forExecutableAt: nil, runtime: f.runtime), .not32Bit)

        // Not without the runtime's GLDirect, nor without DXVK's Direct3D 9.
        for graphics in [["gldirect": Self.gldirectSpec], ["dxvk-d3d9": Self.dxvkSpec], [:]] {
            var manifest = f.runtime.manifest
            manifest.graphics = graphics
            let other = WineRuntime(manifest: manifest, root: f.runtime.root, kind: .managed)
            XCTAssertEqual(GLDirect.offer(forExecutableAt: exe, runtime: other), .runtimeLacksIt, "\(graphics.keys)")
        }
        XCTAssertEqual(GLDirect.offer(forExecutableAt: exe, runtime: nil), .runtimeLacksIt)
    }

    // MARK: Files beside the program

    func testFilesArePlacedAtLaunchAndRemovedWhenTurnedOff() throws {
        var f = Fixture()
        try f.service.launch(programID: f.program.id, in: f.prefix)
        let fm = FileManager.default
        for name in ["opengl32.dll", "gldirect.ini"] {
            XCTAssertTrue(fm.contentsEqual(atPath: f.beside(name).path, andPath: f.runtimeFile(name).path), name)
        }
        XCTAssertFalse(fm.fileExists(atPath: f.prefix.directory.appendingPathComponent("drive_c/windows/syswow64/opengl32.dll").path),
                       "never into syswow64")
        XCTAssertEqual(GLDirect.placements(inPrefix: f.prefix.directory).count, 2, "what was placed is recorded")
        XCTAssertTrue(f.runner.started.last!.plan.notes.contains { $0.contains("GLDirect placed") })

        // A second start changes nothing.
        XCTAssertEqual(try GLDirect.sync(f.program, in: f.prefix, runtime: f.runtime), GLDirect.Outcome())

        // Turned off: both go, and the record with them.
        f.setChoice(false)
        let outcome = try f.service.syncGLDirect(for: f.program.id, in: f.prefix)
        XCTAssertEqual(Set(outcome.removed.map(\.lastPathComponent)), ["opengl32.dll", "gldirect.ini"])
        for name in ["opengl32.dll", "gldirect.ini"] { XCTAssertFalse(fm.fileExists(atPath: f.beside(name).path), name) }
        XCTAssertTrue(GLDirect.placements(inPrefix: f.prefix.directory).isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: f.beside("CoDSP.exe").path), "the game stays")
    }

    func testAForeignOpenGL32IsNeverReplacedAndTheStartIsRefused() throws {
        let f = Fixture()
        f.sandbox.write("someone else's opengl32", to: f.beside("opengl32.dll"))
        XCTAssertThrowsError(try f.service.launch(programID: f.program.id, in: f.prefix)) { error in
            XCTAssertTrue("\(error)".contains("opengl32.dll"), "\(error)")
        }
        XCTAssertTrue(f.runner.started.isEmpty, "nothing was started")
        XCTAssertEqual(try String(contentsOf: f.beside("opengl32.dll"), encoding: .utf8), "someone else's opengl32")
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.beside("gldirect.ini").path), "nothing was copied either")
        XCTAssertTrue(GLDirect.placements(inPrefix: f.prefix.directory).isEmpty)
    }

    func testAFileChangedAfterItWasPlacedIsLeftWhenTurnedOff() throws {
        var f = Fixture()
        try GLDirect.sync(f.program, in: f.prefix, runtime: f.runtime)
        f.sandbox.write("[gldirect]\nsplash=1\n", to: f.beside("gldirect.ini"))   // the user's own settings
        f.setChoice(false)
        let outcome = try GLDirect.sync(f.prefix.metadata.programs[0], in: f.prefix, runtime: f.runtime)
        XCTAssertEqual(outcome.removed.map(\.lastPathComponent), ["opengl32.dll"])
        XCTAssertEqual(outcome.keptChanged.map(\.lastPathComponent), ["gldirect.ini"])
        XCTAssertEqual(try String(contentsOf: f.beside("gldirect.ini"), encoding: .utf8), "[gldirect]\nsplash=1\n")
    }

    func testAnUpdatedRuntimeReplacesItsOwnOlderCopy() throws {
        let f = Fixture()
        try GLDirect.sync(f.program, in: f.prefix, runtime: f.runtime)
        // The runtime's file changes (a newer build): FineWine's older copy is recognised by its
        // record and replaced, where a foreign one would be refused.
        f.sandbox.write("GLDirect opengl32 v2", to: f.runtimeFile("opengl32.dll"))
        let outcome = try GLDirect.sync(f.program, in: f.prefix, runtime: f.runtime)
        XCTAssertEqual(outcome.placed.map(\.lastPathComponent), ["opengl32.dll"])
        XCTAssertEqual(try String(contentsOf: f.beside("opengl32.dll"), encoding: .utf8), "GLDirect opengl32 v2")
    }

    func testAFileSharedWithAnotherProgramStaysUntilBothAreOff() throws {
        var f = Fixture()
        f.sandbox.write(ImportingPE32.make(imports: ["OPENGL32.dll"]), to: f.beside("CoDMP.exe"))
        f.prefix = try f.service.addProgram(Program(name: "Multiplayer", windowsPath: #"C:\CoD\CoDMP.exe"#,
                                                    openGLThroughDirect3D9: true), to: f.prefix)
        let multiplayer = f.prefix.metadata.programs[1]
        try GLDirect.sync(f.program, in: f.prefix, runtime: f.runtime)
        try GLDirect.sync(multiplayer, in: f.prefix, runtime: f.runtime)
        f.setChoice(false)
        try GLDirect.sync(f.prefix.metadata.programs[0], in: f.prefix, runtime: f.runtime)
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.beside("opengl32.dll").path), "multiplayer still has it on")
        // Removing the other program from the prefix takes them away.
        f.prefix = try f.service.removeProgram(id: multiplayer.id, from: f.prefix)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.beside("opengl32.dll").path))
        XCTAssertTrue(GLDirect.placements(inPrefix: f.prefix.directory).isEmpty)
    }

    func testARuntimeWithoutGLDirectTakesThePlacedFilesAwayAndUsesWinesOpenGL() throws {
        let f = Fixture()
        try GLDirect.sync(f.program, in: f.prefix, runtime: f.runtime)
        var manifest = f.runtime.manifest
        manifest.graphics = [:]
        let plain = WineRuntime(manifest: manifest, root: f.runtime.root, kind: .managed)
        let outcome = try GLDirect.sync(f.program, in: f.prefix, runtime: plain)
        XCTAssertEqual(outcome.removed.count, 2, "recognised by the record")
        let env = try LaunchPlanner(runtime: plain, prefix: f.prefix).plan(for: f.program).environment
        XCTAssertFalse((env["WINEDLLOVERRIDES"] ?? "").contains("opengl32"))
        XCTAssertNil(env[GLDirect.cacheVariable])
    }

    // MARK: Environment

    func testTheEnvironmentIsForThatProgramOnly() throws {
        var f = Fixture()
        f.prefix.metadata.settings.direct3D9Backend = .wined3d
        f.prefix.metadata.settings.reportNvidiaGPU = true
        let planner = LaunchPlanner(runtime: f.runtime, prefix: f.prefix, baseEnvironment: ["PATH": "/usr/bin"])
        let env = try planner.plan(for: f.program).environment
        let dxvk = f.runtime.root.appendingPathComponent("lib/dxvk").path
        XCTAssertEqual(env["WINEDLLPATH"]?.split(separator: ":").first.map(String.init), dxvk, "DXVK first, whatever the prefix's choice")
        XCTAssertTrue(env["WINEDLLOVERRIDES"]!.split(separator: ";").contains("opengl32=n,b"))
        XCTAssertEqual(env["FINEWINE_DXVK_FEATURES"], "1")
        XCTAssertEqual(env["DXVK_LOG_LEVEL"], "none")
        XCTAssertEqual(env["DXVK_STATE_CACHE_PATH"],
                       WindowsPath.windowsPath(for: ShaderCaches.dxvkDirectory(inPrefix: f.prefix.directory), inPrefix: f.prefix.directory))
        XCTAssertTrue(env["WINE_D3D_CONFIG"]!.hasSuffix(",renderer=no3d"), "added to the prefix's own: \(env["WINE_D3D_CONFIG"]!)")
        XCTAssertTrue(env["WINE_D3D_CONFIG"]!.contains("VideoPciVendorID"))
        XCTAssertEqual(env[GLDirect.cacheVariable],
                       WindowsPath.windowsPath(for: GLDirect.cacheDirectory(inPrefix: f.prefix.directory), inPrefix: f.prefix.directory))

        // Another program, and the prefix's own processes, get none of it.
        let other = Program(name: "Setup", windowsPath: #"C:\CoD\CoDSP.exe"#)
        for env in [try planner.plan(for: other).environment, planner.environment()] {
            XCTAssertFalse((env["WINEDLLOVERRIDES"] ?? "").contains("opengl32"))
            XCTAssertNil(env[GLDirect.cacheVariable])
            XCTAssertNil(env["FINEWINE_DXVK_FEATURES"])
            XCTAssertFalse((env["WINE_D3D_CONFIG"] ?? "").contains("no3d"))
        }

        // The program's own variables keep the last word.
        var own = f.program
        own.environment = [EnvironmentVariable(name: "WINEDLLOVERRIDES", value: "opengl32=b"),
                           EnvironmentVariable(name: "GLD_SHADER_CACHE", value: #"C:\cache"#)]
        let ownEnv = try planner.plan(for: own).environment
        XCTAssertFalse(ownEnv["WINEDLLOVERRIDES"]!.contains("opengl32=n,b"))
        XCTAssertEqual(ownEnv[GLDirect.cacheVariable], #"C:\cache"#)
    }

    func testWithMtld3dChosenDXVKStillDrawsForGLDirect() throws {
        var f = Fixture(graphics: ["gldirect": Self.gldirectSpec, "dxvk-d3d9": Self.dxvkSpec,
                                   "mtld3d-d3d9": GraphicsBackendSpec(dllPath: "lib/mtld3d", overrides: [:])])
        f.prefix.metadata.settings.direct3D9Backend = .mtld3d
        let env = try LaunchPlanner(runtime: f.runtime, prefix: f.prefix).plan(for: f.program).environment
        let paths = env["WINEDLLPATH"]!.split(separator: ":").map(String.init)
        XCTAssertEqual(paths.first, f.runtime.root.appendingPathComponent("lib/dxvk").path)
        XCTAssertNil(env["MTLD3D_CONFIG"])
    }

    // MARK: Cache

    func testTheCacheIsClearedWithTheOthersAndWhenTheRuntimeChanges() throws {
        let f = Fixture()
        let cache = GLDirect.cacheDirectory(inPrefix: f.prefix.directory)
        try f.service.launch(programID: f.program.id, in: f.prefix)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path), "made at the first start")
        let effect = cache.appendingPathComponent("0123abcd.fxo")
        f.sandbox.write("compiled", to: effect)

        // The same runtime keeps it.
        XCTAssertFalse(GLDirect.prepareCache(inPrefix: f.prefix.directory, runtime: f.runtime))
        XCTAssertTrue(FileManager.default.fileExists(atPath: effect.path))
        // Another runtime version clears it.
        var manifest = f.runtime.manifest
        manifest.version = "2"
        XCTAssertTrue(GLDirect.prepareCache(inPrefix: f.prefix.directory,
                                            runtime: WineRuntime(manifest: manifest, root: f.runtime.root, kind: .managed)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: effect.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path), "ready again")

        // And clearing the prefix's shader caches takes it.
        f.sandbox.write("compiled", to: effect)
        XCTAssertTrue(ShaderCaches(systemCacheDirectory: nil).locations(for: f.prefix).contains(cache))
        ShaderCaches(systemCacheDirectory: nil).clear(for: f.prefix)
        XCTAssertFalse(FileManager.default.fileExists(atPath: effect.path))
    }

    func testACacheThatCouldNotBeClearedIsTriedAgain() throws {
        let f = Fixture()
        let cache = GLDirect.cacheDirectory(inPrefix: f.prefix.directory)
        let effect = cache.appendingPathComponent("0123abcd.fxo")
        f.sandbox.write("compiled", to: effect)
        // The folder cannot be emptied: it is read-only.
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: cache.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cache.path) }
        XCTAssertFalse(GLDirect.prepareCache(inPrefix: f.prefix.directory, runtime: f.runtime))
        XCTAssertTrue(fm.fileExists(atPath: effect.path))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cache.path)
        XCTAssertTrue(GLDirect.prepareCache(inPrefix: f.prefix.directory, runtime: f.runtime), "not stamped as done")
        XCTAssertFalse(fm.fileExists(atPath: effect.path))
    }

    // MARK: Elsewhere

    func testAProgramAtADriveRootGetsPlainPaths() throws {
        var f = Fixture()
        f.sandbox.write(ImportingPE32.make(imports: ["OPENGL32.dll"]), to: f.prefix.driveC.appendingPathComponent("Root.exe"))
        f.prefix = try f.service.addProgram(Program(name: "Root", windowsPath: #"C:\Root.exe"#,
                                                    openGLThroughDirect3D9: true), to: f.prefix)
        try GLDirect.sync(f.prefix.metadata.programs[1], in: f.prefix, runtime: f.runtime)
        let paths = GLDirect.placements(inPrefix: f.prefix.directory).map(\.windowsPath)
        XCTAssertTrue(paths.contains(#"C:\opengl32.dll"#), "\(paths)")
        XCTAssertFalse(paths.contains { $0.contains(#"\\"#) }, "\(paths)")
    }

    func testDeletingThePrefixTakesThePlacedFilesAway() throws {
        // A game outside the prefix folder, as in a Steam library on z:.
        var f = Fixture()
        let outside = f.sandbox.root.appendingPathComponent("Library/CoD", isDirectory: true)
        f.sandbox.write(ImportingPE32.make(imports: ["OPENGL32.dll"]), to: outside.appendingPathComponent("CoDMP.exe"))
        f.prefix = try f.service.addProgram(Program(name: "Outside", windowsPath: "Z:" + outside.appendingPathComponent("CoDMP.exe").path
                                                        .replacingOccurrences(of: "/", with: "\\"),
                                                    openGLThroughDirect3D9: true), to: f.prefix)
        try GLDirect.sync(f.prefix.metadata.programs[1], in: f.prefix, runtime: f.runtime)
        let dll = outside.appendingPathComponent("opengl32.dll")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dll.path))
        try f.service.deletePrefix(f.prefix)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dll.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("gldirect.ini").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.appendingPathComponent("CoDMP.exe").path))
    }

    func testASteamStartPlacesTheFilesAndRefusesAForeignOne() throws {
        let f = Fixture()
        let game = f.beside("CoDSP.exe")
        let run = try XCTUnwrap(SteamRun.parse(arguments: ["waitforexitandrun", game.path],
                                               environment: ["SteamAppId": "2620", "STEAM_COMPAT_CLIENT_INSTALL_PATH": "/steam/client"]))
        // The runtime needs the bridge for a Steam start.
        for file in ["wine/lsteamclient.dll", "wine/lsteamclient.so", "steam/steam.exe", "steam/lsteamclient.dll"] {
            f.sandbox.write(file, to: f.runtime.root.appendingPathComponent("lib/steam-bridge/\(file)"))
        }
        let plan = try f.service.steamStartPlan(for: run, program: f.program, in: f.prefix)
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: f.beside("opengl32.dll").path,
                                                        andPath: f.runtimeFile("opengl32.dll").path))
        XCTAssertTrue(plan.notes.contains { $0.contains("GLDirect placed") }, "\(plan.notes)")
        XCTAssertTrue(plan.notes.contains { $0.contains("OpenGL through Direct3D 9") }, "the planner's notes are kept")
        XCTAssertTrue(FileManager.default.fileExists(atPath: GLDirect.cacheDirectory(inPrefix: f.prefix.directory).path))
        XCTAssertTrue(plan.environment["WINEDLLOVERRIDES"]?.contains("opengl32=n,b") ?? false)

        // A foreign opengl32.dll stops a Steam start too.
        try FileManager.default.removeItem(at: f.beside("opengl32.dll"))
        try GLDirect.savePlacements([], inPrefix: f.prefix.directory)
        f.sandbox.write("someone else's opengl32", to: f.beside("opengl32.dll"))
        XCTAssertThrowsError(try f.service.steamStartPlan(for: run, program: f.program, in: f.prefix))
    }

    // MARK: Saved programs

    func testAProgramSavedBeforeTheChoiceExistedHasItOff() throws {
        let old = Data(#"{"id":"6C8E2C1E-7A57-4C0B-9F45-0D7E0E7E4F11","name":"Game","windowsPath":"C:\\Game.exe","arguments":[],"workingDirectory":"","environment":[]}"#.utf8)
        let program = try JSONDecoder().decode(Program.self, from: old)
        XCTAssertFalse(program.openGLThroughDirect3D9)
        var on = program
        on.openGLThroughDirect3D9 = true
        XCTAssertEqual(try JSONDecoder().decode(Program.self, from: JSONEncoder().encode(on)), on)
    }
}
