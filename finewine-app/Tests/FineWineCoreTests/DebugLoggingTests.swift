import XCTest
@testable import FineWineCore

/// The prefix setting "Debug logging" (`PrefixSettings.debugLogging`), and what a new prefix
/// starts with on macOS 26 and later (`PrefixService.newPrefixSettings`).
final class DebugLoggingTests: XCTestCase {
    private func dict(_ list: [(name: String, value: String)]) -> [String: String] {
        Dictionary(list.map { ($0.name, $0.value) }, uniquingKeysWith: { _, last in last })
    }

    private func names(_ list: [(name: String, value: String)]) -> [String] { list.map(\.name) }

    // MARK: The setting

    func testOffChangesNothingAndOldFilesReadAsOff() throws {
        var settings = PrefixSettings()
        settings.vulkanDriver = .kosmickrisp
        settings.streamlineLog = true
        let old = try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(old.debugLogging)
        XCTAssertFalse(PrefixSettings().debugLogging)
        for driver in VulkanDriver.allCases {
            var off = settings
            off.debugLogging = false
            let before = settings.environmentVariables(vulkanDriver: driver)
            XCTAssertEqual(names(off.environmentVariables(vulkanDriver: driver)), names(before))
            XCTAssertEqual(dict(off.environmentVariables(vulkanDriver: driver)), dict(before))
            XCTAssertEqual(dict(old.environmentVariables(vulkanDriver: driver)), dict(PrefixSettings().environmentVariables(vulkanDriver: driver)))
        }
        // written and read back
        var on = PrefixSettings()
        on.debugLogging = true
        let data = try JSONEncoder().encode(on)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(#""debugLogging":true"#))
        XCTAssertEqual(try JSONDecoder().decode(PrefixSettings.self, from: data), on)
    }

    func testOnSetsEachLayersLoggingAndKeepsTheUsersOwn() {
        var settings = PrefixSettings()
        settings.debugLogging = true
        var env = dict(settings.environmentVariables(vulkanDriver: .moltenvk))
        XCTAssertEqual(env["WINEDEBUG"], PrefixSettings.debugLoggingWineChannels)
        XCTAssertEqual(PrefixSettings.debugLoggingWineChannels, "+timestamp,+pid,err+all,fixme+all,warn+threadname,+loaddll")
        XCTAssertFalse(PrefixSettings.debugLoggingWineChannels.contains("seh"), "a line per exception would grow without end")
        XCTAssertEqual(env["VKD3D_DEBUG"], "fixme")
        XCTAssertEqual(env["VKD3D_SHADER_DEBUG"], "fixme")
        XCTAssertEqual(env["DXMT_LOG_LEVEL"], "info")
        XCTAssertEqual(env["MVK_CONFIG_LOG_LEVEL"], "3")
        XCTAssertEqual(env["FEX_SILENTLOG"], "0")
        XCTAssertNil(env["FINEWINE_KK_LOG"])
        XCTAssertNil(env["MESA_LOG_LEVEL"])
        XCTAssertEqual(settings.environmentVariables().filter { $0.name == "WINEDEBUG" }.count, 1)

        // KosmicKrisp's only with KosmicKrisp in use
        env = dict(settings.environmentVariables(vulkanDriver: .kosmickrisp))
        XCTAssertEqual(env["FINEWINE_KK_LOG"], "1")
        XCTAssertEqual(env["MESA_LOG_LEVEL"], "info")

        // FEX's only with the emulator
        env = dict(settings.environmentVariables(supporting: Set(RuntimeCapability.allCases).subtracting([.emulator])))
        XCTAssertNil(env["FEX_SILENTLOG"])

        // an empty channel field counts as the default; channels the user typed are kept
        settings.debugChannels = ""
        XCTAssertEqual(dict(settings.environmentVariables())["WINEDEBUG"], PrefixSettings.debugLoggingWineChannels)
        settings.debugChannels = "+relay"
        XCTAssertEqual(dict(settings.environmentVariables())["WINEDEBUG"], "+relay")

        // the user's own variables have the last word
        settings.environment = [EnvironmentVariable(name: "VKD3D_DEBUG", value: "trace")]
        XCTAssertEqual(dict(settings.environmentVariables())["VKD3D_DEBUG"], "trace")
    }

    // MARK: The launch's files

    private struct Fixture {
        let sandbox = Sandbox()
        var runtime: WineRuntime
        var prefix: Prefix

        init(marker: Bool = true) {
            let root = sandbox.makeRuntime()
            let graphics = [
                "dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: [:]),
                WineRuntime.direct3D9OnVulkanKey: GraphicsBackendSpec(dllPath: "lib/dxvk", overrides: [:]),
                WineRuntime.kosmicKrispKey: GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:]),
                WineRuntime.vkd3dProtonKey: GraphicsBackendSpec(dllPath: "lib/vkd3d-proton", overrides: [:]),
            ]
            sandbox.write("\u{7F}ELF....." + (marker ? "x\0FineWine log files %n %p: KosmicKrisp %s\0" : "x\0other\0"),
                          to: root.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"))
            for dll in WineRuntime.vkd3dProtonFiles { sandbox.write("MZ", to: root.appendingPathComponent("lib/vkd3d-proton/\(dll)")) }
            runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "11.21",
                                                            graphics: graphics), root: root, kind: .managed)
            let dir = sandbox.root.appendingPathComponent("pfx")
            try! FileManager.default.createDirectory(at: dir.appendingPathComponent("drive_c"), withIntermediateDirectories: true)
            prefix = Prefix(metadata: PrefixMetadata(name: "P", runtimeID: "r"), directory: dir)
        }

        var folder: URL { sandbox.root.appendingPathComponent("Logs/pfx/2026-11-30 10.00.00 Game debug", isDirectory: true) }

        func environment(macOS: Int = 26, folder: URL?) -> [String: String] {
            var planner = LaunchPlanner(runtime: runtime, prefix: prefix, baseEnvironment: ["PATH": "/usr/bin"], macOSMajorVersion: macOS)
            planner.debugLogFolder = folder
            return planner.environment()
        }
    }

    func testTheLayersFilesGoIntoTheLaunchsFolder() {
        var f = Fixture()
        f.prefix.metadata.settings.direct3D9Backend = .dxvk
        // off: as before, with the folder or without it
        var env = f.environment(folder: f.folder)
        XCTAssertEqual(env["DXVK_LOG_LEVEL"], "none")
        for name in ["DXMT_LOG_PATH", "DXVK_LOG_PATH", "VKD3D_LOG_FILE", "MESA_LOG_FILE", "MESA_KK_FAILED_MSL_DIR", "VKD3D_DEBUG"] {
            XCTAssertNil(env[name], name)
        }
        XCTAssertEqual(f.environment(folder: f.folder), f.environment(folder: nil))

        // on, MoltenVK
        f.prefix.metadata.settings.debugLogging = true
        let windowsFolder = WindowsPath.windowsPath(for: f.folder, inPrefix: f.prefix.directory)
        XCTAssertTrue(windowsFolder.hasPrefix(#"Z:\"#) && windowsFolder.hasSuffix(#"\Logs\pfx\2026-11-30 10.00.00 Game debug"#), windowsFolder)
        env = f.environment(folder: f.folder)
        XCTAssertEqual(env["DXMT_LOG_PATH"], windowsFolder)
        XCTAssertEqual(env["DXVK_LOG_PATH"], windowsFolder)
        XCTAssertEqual(env["DXVK_LOG_LEVEL"], "info")
        XCTAssertNil(env["VKD3D_LOG_FILE"], "vkd3d-proton is not in use")
        XCTAssertNil(env["MESA_LOG_FILE"], "KosmicKrisp is not in use")
        XCTAssertEqual(env["VKD3D_DEBUG"], "fixme")

        // on, KosmicKrisp and vkd3d-proton
        f.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        f.prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        env = f.environment(folder: f.folder)
        XCTAssertEqual(env["VKD3D_LOG_FILE"], windowsFolder + #"\vkd3d-proton.log"#)
        XCTAssertEqual(env["MESA_LOG_FILE"], f.folder.path + "/kosmickrisp-%n-%p.log")
        XCTAssertEqual(env["MESA_KK_FAILED_MSL_DIR"], f.folder.path + "/kosmickrisp-failed-msl")
        XCTAssertEqual(env["FINEWINE_KK_LOG"], "1")
        // on macOS 15 the prefix runs on MoltenVK and Wine's vkd3d
        env = f.environment(macOS: 15, folder: f.folder)
        XCTAssertNil(env["VKD3D_LOG_FILE"])
        XCTAssertNil(env["MESA_LOG_FILE"])

        // no folder: the variables without a path only
        env = f.environment(folder: nil)
        for name in ["DXMT_LOG_PATH", "DXVK_LOG_PATH", "VKD3D_LOG_FILE", "MESA_LOG_FILE", "MESA_KK_FAILED_MSL_DIR"] { XCTAssertNil(env[name], name) }
        XCTAssertEqual(env["DXVK_LOG_LEVEL"], "none")
        XCTAssertEqual(env["FINEWINE_KK_LOG"], "1")

        // the user's own file wins
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "VKD3D_LOG_FILE", value: #"C:\mine.log"#),
                                                  EnvironmentVariable(name: "MESA_LOG_FILE", value: "/tmp/mine.log")]
        env = f.environment(folder: f.folder)
        XCTAssertEqual(env["VKD3D_LOG_FILE"], #"C:\mine.log"#)
        XCTAssertEqual(env["MESA_LOG_FILE"], "/tmp/mine.log")
    }

    func testAKosmicKrispWithoutPerProcessFilesWritesToTheLaunchLog() {
        var f = Fixture(marker: false)
        XCTAssertFalse(f.runtime.kosmicKrispLogsPerProcess)
        let withMarker = Fixture()
        XCTAssertTrue(withMarker.runtime.kosmicKrispLogsPerProcess)
        f.prefix.metadata.settings.debugLogging = true
        f.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        let env = f.environment(folder: f.folder)
        XCTAssertNil(env["MESA_LOG_FILE"])
        XCTAssertNil(env["MESA_KK_FAILED_MSL_DIR"])
        XCTAssertEqual(env["FINEWINE_KK_LOG"], "1")
        XCTAssertEqual(env["MESA_LOG_LEVEL"], "info")
    }

    func testTheDriverAPrefixLoadsInsteadOfTheRuntimesIsTheOneChecked() {
        let f = Fixture()   // the runtime's driver takes %n and %p
        var prefix = f.prefix
        prefix.metadata.settings.debugLogging = true
        prefix.metadata.settings.vulkanDriver = .kosmickrisp
        func environment() -> [String: String] {
            var planner = LaunchPlanner(runtime: f.runtime, prefix: prefix, baseEnvironment: ["PATH": "/usr/bin"], macOSMajorVersion: 26)
            planner.debugLogFolder = f.folder
            return planner.environment()
        }
        // an older driver of the prefix's own (like a diagnostic build): no shared file
        let old = f.sandbox.root.appendingPathComponent("old/libvulkan_kosmickrisp-diag.dylib")
        f.sandbox.write("x\0other\0", to: old)
        prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER_PATH", value: old.path)]
        XCTAssertNil(environment()["MESA_LOG_FILE"])
        XCTAssertNil(environment()["MESA_KK_FAILED_MSL_DIR"])
        XCTAssertEqual(environment()["FINEWINE_KK_LOG"], "1")
        // a missing one: neither
        prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER_PATH", value: "/nowhere/x.dylib")]
        XCTAssertNil(environment()["MESA_LOG_FILE"])
        // one of its own that has the patch: a file per process
        let new = f.sandbox.root.appendingPathComponent("new/libvulkan_kosmickrisp.dylib")
        f.sandbox.write("x\0FineWine log files %n %p\0", to: new)
        prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER_PATH", value: new.path)]
        XCTAssertEqual(environment()["MESA_LOG_FILE"], f.folder.path + "/kosmickrisp-%n-%p.log")
        // the runtime's driver lacks it, the prefix's has it: the prefix's counts
        let noMarker = Fixture(marker: false)
        var planner = LaunchPlanner(runtime: noMarker.runtime, prefix: prefix, baseEnvironment: ["PATH": "/usr/bin"], macOSMajorVersion: 26)
        planner.debugLogFolder = f.folder
        XCTAssertEqual(planner.environment()["MESA_LOG_FILE"], f.folder.path + "/kosmickrisp-%n-%p.log")
        // the user's own MESA_LOG_FILE and failed-shader folder still win
        prefix.metadata.settings.environment = [EnvironmentVariable(name: "MESA_LOG_FILE", value: "/tmp/mine.log"),
                                                EnvironmentVariable(name: "MESA_KK_FAILED_MSL_DIR", value: "/tmp/msl")]
        XCTAssertEqual(environment()["MESA_LOG_FILE"], "/tmp/mine.log")
        XCTAssertEqual(environment()["MESA_KK_FAILED_MSL_DIR"], "/tmp/msl")
    }

    // MARK: Launches

    private struct ServiceFixture {
        let sandbox = Sandbox()
        let runner = RecordingRunner()
        var service: PrefixService
        let runtime: WineRuntime

        init() {
            service = PrefixService(paths: sandbox.paths, runner: runner)
            service.macOSMajorVersion = 15
            let source = sandbox.makeRuntime(manifest: RuntimeManifest(id: "fw", name: "FineWine", version: "1", wineVersion: "11.21",
                                                                       graphics: ["dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: [:])]))
            runtime = try! service.runtimes.installManaged(from: source)
        }
    }

    func testALaunchWithDebugLoggingGetsAFolderBesideItsLog() throws {
        let f = ServiceFixture()
        var prefix = try f.service.createPrefix(name: "P", runtime: f.runtime, profile: nil)
        f.sandbox.write("MZ", to: prefix.driveC.appendingPathComponent("Game/Game.exe"))
        prefix = try f.service.addProgram(Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#), to: prefix)
        let logs = f.sandbox.paths.logs.appendingPathComponent(prefix.directory.lastPathComponent)
        func debugFolders() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: logs.path)) ?? []).filter { $0.hasSuffix(" debug") }
        }

        // off: no folder, no variables, no note
        _ = try f.service.launch(programID: prefix.metadata.programs[0].id, in: prefix)
        var started = try XCTUnwrap(f.runner.started.last)
        XCTAssertNil(started.plan.environment["DXMT_LOG_PATH"])
        XCTAssertFalse(started.plan.notes.contains { $0.contains("debug logging") })
        XCTAssertEqual(debugFolders(), [])

        // Turned on: Wine is not stopped for it, and no shader cache is cleared.
        f.runner.ran.removeAll()
        let marker = ShaderCaches.vkd3dProtonDirectory(inPrefix: prefix.directory).appendingPathComponent("keep.cache")
        f.sandbox.write("x", to: marker)
        prefix.metadata.settings.debugLogging = true
        prefix = try f.service.applySettings(to: prefix)
        XCTAssertFalse(f.runner.ran.contains { $0.arguments == ["-k"] })
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertFalse(ShaderCaches.rendererChanged(from: PrefixSettings(), to: prefix.metadata.settings,
                                                    planner: try f.service.planner(for: prefix)))

        _ = try f.service.launch(programID: prefix.metadata.programs[0].id, in: prefix)
        started = try XCTUnwrap(f.runner.started.last)
        let log = try XCTUnwrap(started.logFile)
        let folder = f.service.debugLogFolder(forLog: log)
        XCTAssertEqual(folder.lastPathComponent, log.deletingPathExtension().lastPathComponent + " debug")
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("kosmickrisp-failed-msl").path, isDirectory: &isDir) && isDir.boolValue)
        // planned before the folder is made (the temporary folder's /var is not resolved to
        // /private/var then; both are the same place for Wine's Z:)
        func isWindowsPath(of folder: URL, _ value: String?) -> Bool {
            guard let value else { return false }
            return value.hasPrefix(#"Z:\"#) && value.hasSuffix(#"\"# + folder.lastPathComponent)
        }
        XCTAssertTrue(isWindowsPath(of: folder, started.plan.environment["DXMT_LOG_PATH"]), "\(started.plan.environment["DXMT_LOG_PATH"] ?? "")")
        XCTAssertEqual(started.plan.environment["WINEDEBUG"], PrefixSettings.debugLoggingWineChannels)
        XCTAssertTrue(started.plan.notes.contains("FineWine: debug logging is on; layer logs: \(folder.path)"), "\(started.plan.notes)")

        // files run from the Mac and Wine's tools too
        _ = try f.service.launch(executable: prefix.driveC.appendingPathComponent("Game/Game.exe"), in: prefix)
        started = try XCTUnwrap(f.runner.started.last)
        XCTAssertTrue(isWindowsPath(of: f.service.debugLogFolder(forLog: try XCTUnwrap(started.logFile)),
                                    started.plan.environment["DXMT_LOG_PATH"]))
        _ = try f.service.launch(tool: .control, in: prefix)
        started = try XCTUnwrap(f.runner.started.last)
        XCTAssertTrue(started.plan.notes.contains { $0.hasPrefix("FineWine: debug logging is on") })
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.service.debugLogFolder(forLog: try XCTUnwrap(started.logFile)).path))
    }

    // MARK: What a new prefix starts with

    /// A runtime installed in the service's store, with KosmicKrisp and vkd3d-proton as asked.
    private func installRuntime(_ sandbox: Sandbox, _ service: PrefixService, kosmicKrisp: Bool = true, vkd3dProton: Bool = true) throws -> WineRuntime {
        var graphics: [String: GraphicsBackendSpec] = [:]
        if kosmicKrisp { graphics[WineRuntime.kosmicKrispKey] = GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:]) }
        if vkd3dProton { graphics[WineRuntime.vkd3dProtonKey] = GraphicsBackendSpec(dllPath: "lib/vkd3d-proton", overrides: [:]) }
        let source = sandbox.makeRuntime(manifest: RuntimeManifest(id: "fw-\(kosmicKrisp)-\(vkd3dProton)", name: "FineWine",
                                                                   version: "1", wineVersion: "11.21", graphics: graphics))
        if kosmicKrisp { sandbox.write("dylib", to: source.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib")) }
        if vkd3dProton {
            for dll in WineRuntime.vkd3dProtonFiles { sandbox.write("MZ", to: source.appendingPathComponent("lib/vkd3d-proton/\(dll)")) }
        }
        return try service.runtimes.installManaged(from: source)
    }

    private func stored(_ prefix: Prefix, in service: PrefixService) throws -> PrefixSettings {
        try XCTUnwrap(service.prefixes.load(directory: prefix.directory)).metadata.settings
    }

    func testANewPrefixOnMacOS26IsMadeOnKosmicKrispAndVkd3dProton() throws {
        let sandbox = Sandbox(), runner = RecordingRunner()
        var service = PrefixService(paths: sandbox.paths, runner: runner)
        service.macOSMajorVersion = 26
        let runtime = try installRuntime(sandbox, service)
        // what finewine.json says when Wine first runs
        var atFirstRun: String?
        runner.onRun = { plan in
            guard atFirstRun == nil, let prefix = plan.environment["WINEPREFIX"] else { return }
            atFirstRun = try? String(contentsOf: URL(fileURLWithPath: prefix).appendingPathComponent(PrefixStore.metadataName), encoding: .utf8)
        }
        let prefix = try service.createPrefix(name: "P", runtime: runtime, profile: nil)
        XCTAssertEqual(prefix.metadata.settings.vulkanDriver, .kosmickrisp)
        XCTAssertEqual(prefix.metadata.settings.direct3D12Backend, .vkd3dProton)
        XCTAssertEqual(try stored(prefix, in: service).vulkanDriver, .kosmickrisp)
        XCTAssertEqual(try stored(prefix, in: service).direct3D12Backend, .vkd3dProton)
        let json = try XCTUnwrap(atFirstRun)
        XCTAssertTrue(json.contains(#""vulkanDriver":"kosmickrisp""#) || json.contains(#""vulkanDriver" : "kosmickrisp""#), json)
        // Wine set the prefix up with it (the planner goes by this Mac's macOS)
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= VulkanDriver.kosmicKrispMinimumMacOS {
            XCTAssertEqual(runner.ran.first?.environment["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        }

        // a runtime with KosmicKrisp alone: only the driver
        let half = try installRuntime(sandbox, service, vkd3dProton: false)
        let p2 = try service.createPrefix(name: "P2", runtime: half, profile: nil)
        XCTAssertEqual(try stored(p2, in: service).vulkanDriver, .kosmickrisp)
        XCTAssertEqual(try stored(p2, in: service).direct3D12Backend, .vkd3d)

        // a runtime without KosmicKrisp: as before
        let plain = try installRuntime(sandbox, service, kosmicKrisp: false)
        let p3 = try service.createPrefix(name: "P3", runtime: plain, profile: nil)
        XCTAssertEqual(try stored(p3, in: service).vulkanDriver, .moltenvk)
        XCTAssertEqual(try stored(p3, in: service).direct3D12Backend, .vkd3d)
    }

    func testOnMacOS15AndForEndfieldNothingChanges() throws {
        let sandbox = Sandbox()
        var service = PrefixService(paths: sandbox.paths, runner: RecordingRunner())
        service.macOSMajorVersion = 15
        let runtime = try installRuntime(sandbox, service)
        let p15 = try service.createPrefix(name: "Old Mac", runtime: runtime, profile: nil)
        XCTAssertEqual(try stored(p15, in: service).vulkanDriver, .moltenvk)
        XCTAssertEqual(try stored(p15, in: service).direct3D12Backend, .vkd3d)

        service.macOSMajorVersion = 26
        let endfield = try service.createPrefix(name: "Endfield", runtime: runtime, profile: .endfield)
        XCTAssertEqual(try stored(endfield, in: service).vulkanDriver, .moltenvk)
        XCTAssertEqual(try stored(endfield, in: service).direct3D12Backend, .vkd3d)
        XCTAssertEqual(LaunchPlanner(runtime: runtime, prefix: endfield, profile: .endfield, macOSMajorVersion: 26).vulkanChoice().driver, .moltenvk)

        // a profile that chose something else keeps it
        var chosen = PrefixSettings()
        chosen.direct3D12Backend = .vkd3dProton
        XCTAssertEqual(PrefixService.newPrefixSettings(chosen, runtime: runtime, pinnedGame: nil, macOSMajorVersion: 26), chosen)
    }

    func testExistingCopiedAndMovedPrefixesKeepTheirDriver() throws {
        let sandbox = Sandbox()
        var service = PrefixService(paths: sandbox.paths, runner: RecordingRunner())
        service.findProcesses = { _ in [] }
        service.macOSMajorVersion = 15
        let runtime = try installRuntime(sandbox, service)
        let old = try service.createPrefix(name: "Made Before", runtime: runtime, profile: nil)
        // a metadata file from before the settings existed reads as MoltenVK and Wine's vkd3d
        let file = old.directory.appendingPathComponent(PrefixStore.metadataName)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var settings = try XCTUnwrap(object["settings"] as? [String: Any])
        settings.removeValue(forKey: "vulkanDriver")
        settings.removeValue(forKey: "direct3D12Backend")
        object["settings"] = settings
        try JSONSerialization.data(withJSONObject: object).write(to: file)
        let loaded = try XCTUnwrap(service.prefixes.load(directory: old.directory))
        XCTAssertEqual(loaded.metadata.settings.vulkanDriver, .moltenvk)
        XCTAssertEqual(loaded.metadata.settings.direct3D12Backend, .vkd3d)

        // on macOS 26 now: copies and moves keep what they have
        service.macOSMajorVersion = 26
        let copy = try service.duplicatePrefix(loaded, as: "Copy")
        XCTAssertEqual(try stored(copy, in: service).vulkanDriver, .moltenvk)
        XCTAssertEqual(try stored(copy, in: service).direct3D12Backend, .vkd3d)
        // and starting it changes nothing stored
        XCTAssertEqual(try stored(loaded, in: service).vulkanDriver, .moltenvk)
        XCTAssertNoThrow(try service.applySettings(to: loaded))
        XCTAssertEqual(try stored(loaded, in: service).vulkanDriver, .moltenvk)
    }

    /// A runner that ends every program at once, as a tool that ran and closed would.
    private final class ExitingRunner: ProcessRunning, @unchecked Sendable {
        var started: [(plan: LaunchPlan, logFile: URL?)] = []
        func run(_ plan: LaunchPlan) throws -> ProcessResult { ProcessResult(status: 0, output: "") }
        func start(_ plan: LaunchPlan, logFile: URL?, onExit: @escaping @Sendable (Int32) -> Void) throws -> Int32 {
            started.append((plan, logFile))
            if let logFile {
                try FileManager.default.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: logFile.path, contents: Data((plan.notes.joined(separator: "\n") + "\n").utf8))
            }
            onExit(3)
            return 1
        }
    }

    func testALaunchEndsItsLogWithTheExitAndAnEmptyFolderGoes() throws {
        let sandbox = Sandbox(), runner = ExitingRunner()
        var service = PrefixService(paths: sandbox.paths, runner: runner)
        service.macOSMajorVersion = 15
        let source = sandbox.makeRuntime(manifest: RuntimeManifest(id: "fw", name: "FineWine", version: "1", wineVersion: "11.21"))
        let runtime = try service.runtimes.installManaged(from: source)
        var prefix = try service.createPrefix(name: "P", runtime: runtime, profile: nil)
        prefix.metadata.settings.debugLogging = true
        prefix = try service.applySettings(to: prefix)

        let exited = LockedBox<Int32?>(nil)
        _ = try service.launch(tool: .taskmgr, in: prefix) { exited.set($0) }
        XCTAssertEqual(exited.get(), 3)
        let log = try XCTUnwrap(runner.started.last?.logFile)
        let text = try String(contentsOf: log, encoding: .utf8)
        XCTAssertTrue(text.hasSuffix("\(PrefixService.debugLoggingExitLine) 3\n"), text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.debugLogFolder(forLog: log).path), "nothing was written into it")

        // a folder with a file stays
        let kept = service.debugLogFolder(forLog: log)
        sandbox.write("x", to: kept.appendingPathComponent("vkd3d-proton.log"))
        PrefixService.removeIfEmpty(kept)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))

        // off: no exit line
        prefix.metadata.settings.debugLogging = false
        prefix = try service.applySettings(to: prefix)
        _ = try service.launch(tool: .cmd, in: prefix)
        let plain = try String(contentsOf: try XCTUnwrap(runner.started.last?.logFile), encoding: .utf8)
        XCTAssertFalse(plain.contains(PrefixService.debugLoggingExitLine))
    }

    func testAStartThatFailsWhilePlannedLeavesNoFolderAndOldFoldersArePruned() throws {
        let f = ServiceFixture()
        var prefix = try f.service.createPrefix(name: "P", runtime: f.runtime, profile: nil)
        prefix.metadata.settings.debugLogging = true
        prefix = try f.service.applySettings(to: prefix)
        let logs = f.sandbox.paths.logs.appendingPathComponent(prefix.directory.lastPathComponent)
        // the program's file is missing: the start fails before anything is made
        prefix = try f.service.addProgram(Program(name: "Gone", windowsPath: #"C:\Gone\Gone.exe"#), to: prefix)
        XCTAssertThrowsError(try f.service.launch(programID: prefix.metadata.programs[0].id, in: prefix))
        XCTAssertFalse(((try? FileManager.default.contentsOfDirectory(atPath: logs.path)) ?? []).contains { $0.hasSuffix(" debug") })

        // twelve older launches' folders: the newest ten are kept with the new one
        for index in 10..<22 {
            f.sandbox.write("x", to: logs.appendingPathComponent("2026-11-01 10.00.\(index) Game debug/vkd3d-proton.log"))
        }
        _ = try f.service.launch(tool: .cmd, in: prefix)
        let folders = ((try? FileManager.default.contentsOfDirectory(atPath: logs.path)) ?? []).filter { $0.hasSuffix(" debug") }.sorted()
        XCTAssertEqual(folders.count, PrefixService.debugLogFoldersKept)
        XCTAssertFalse(folders.contains("2026-11-01 10.00.12 Game debug"))
        XCTAssertTrue(folders.contains("2026-11-01 10.00.21 Game debug"))
        XCTAssertTrue(folders.contains { $0.hasSuffix(" cmd debug") })
    }
}
