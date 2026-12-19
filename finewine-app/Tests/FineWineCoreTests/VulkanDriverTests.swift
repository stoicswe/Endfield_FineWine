import XCTest
@testable import FineWineCore

/// The prefix's choice of Vulkan driver (MoltenVK or KosmicKrisp) and of Direct3D 12 backend
/// (Wine's vkd3d or vkd3d-proton): what is stored, what is used, and what a program is started with.
final class VulkanDriverTests: XCTestCase {
    // MARK: The default prefix is what it was

    /// A prefix that chooses nothing is started exactly as before the two settings existed:
    /// every variable and every value, with a runtime that has both new parts.
    func testTheDefaultPrefixIsStartedAsBefore() throws {
        let sandbox = Sandbox()
        let root = sandbox.makeRuntime()
        let graphics = ["dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: [:]),
                        "vulkan-kosmickrisp": GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:]),
                        "vkd3d-proton-d3d12": GraphicsBackendSpec(dllPath: "lib/vkd3d-proton", overrides: [:])]
        sandbox.write("dylib", to: root.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"))
        sandbox.write("conf", to: root.appendingPathComponent("lib/kosmickrisp/drirc.d/00-kk-defaults.conf"))
        for dll in ["d3d12.dll", "d3d12core.dll"] {
            sandbox.write("MZ", to: root.appendingPathComponent("lib/vkd3d-proton/aarch64-windows/\(dll)"))
        }
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "11.21",
                                                            graphics: graphics), root: root, kind: .managed)
        let dir = sandbox.root.appendingPathComponent("pfx")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("drive_c/Game"), withIntermediateDirectories: true)
        let prefix = Prefix(metadata: PrefixMetadata(name: "P", runtimeID: "r"), directory: dir)
        let planner = LaunchPlanner(runtime: runtime, prefix: prefix, baseEnvironment: ["PATH": "/usr/bin", "HOME": "/Users/me"])

        XCTAssertEqual(planner.environment(), [
            "PATH": root.appendingPathComponent("bin").path + ":/usr/bin",
            "HOME": "/Users/me",
            "WINEPREFIX": dir.path,
            "WINESERVER": root.appendingPathComponent("bin/wineserver").path,
            "DYLD_FALLBACK_LIBRARY_PATH": root.appendingPathComponent("lib").path + ":/usr/local/lib:/usr/lib",
            "WINEDLLPATH": root.appendingPathComponent("lib/dxmt").path,
            "WINEDLLOVERRIDES": "winemenubuilder.exe=d;" + defaultVisualCpp,
            "WINEDEBUG": "-all",
            "WINEMSYNC": "1",
            "MTL_HUD_ENABLED": "1",
            "FINEWINE_METAL_HUD": "0",
            "FINEWINE_FULLSCREEN": "space",
            "FEX_HIDEHYPERVISORBIT": "1",
            "FINEWINE_ZERO_PAGES": "1",
            "FEX_COMPACTBLOCKRECORDS": "1",
            "FINEWINE_DLSS": "1",
            "DXMT_ENABLE_NVEXT": "1",
            "DXMT_CONFIG": "dxgi.customVendorId=106b",
        ])
        // What the settings alone give, in the order they are set.
        let variables = PrefixSettings().environmentVariables().map { "\($0.name)=\($0.value)" }
        XCTAssertEqual(variables, ["WINEDEBUG=-all", "WINEMSYNC=1", "MTL_HUD_ENABLED=1", "FINEWINE_METAL_HUD=0",
                                   "FINEWINE_FULLSCREEN=space", "FEX_HIDEHYPERVISORBIT=1", "FINEWINE_ZERO_PAGES=1",
                                   "FEX_COMPACTBLOCKRECORDS=1", "FINEWINE_DLSS=1", "DXMT_ENABLE_NVEXT=1",
                                   "DXMT_CONFIG=dxgi.customVendorId=106b"])

        // A program of it: the same, plus what every program gets.
        let plan = try planner.plan(for: Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#))
        var expected = planner.environment()
        expected["FINEWINE_APP_NAME"] = "Game"
        expected["FINEWINE_APP_EXE"] = "Game.exe"
        expected[ShaderOverlay.environmentVariable] = ShaderOverlay.detail.rawValue
        XCTAssertEqual(plan.environment, expected)
    }

    // MARK: Fixture

    /// A runtime with DXMT, DXVK's Direct3D 9 and, as asked, KosmicKrisp and vkd3d-proton, and
    /// a prefix for it.
    private struct Fixture {
        let sandbox = Sandbox()
        var runtime: WineRuntime
        var prefix: Prefix

        init(kosmicKrisp: Bool = true, vkd3dProton: Bool = true, settingsFolder: Bool = true, kosmicKrispMetalFX: Bool? = nil) {
            let root = sandbox.makeRuntime()
            var graphics = ["dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: [:]),
                            "dxvk-d3d9": GraphicsBackendSpec(dllPath: "lib/dxvk", overrides: [:])]
            if kosmicKrisp {
                graphics[WineRuntime.kosmicKrispKey] = GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:],
                                                                           metalfx: kosmicKrispMetalFX)
                sandbox.write("dylib", to: root.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"))
                if settingsFolder {
                    sandbox.write("conf", to: root.appendingPathComponent("lib/kosmickrisp/drirc.d/00-kk-defaults.conf"))
                }
            }
            if vkd3dProton {
                graphics[WineRuntime.vkd3dProtonKey] = GraphicsBackendSpec(dllPath: "lib/vkd3d-proton", overrides: [:])
                for dll in ["d3d12.dll", "d3d12core.dll"] {
                    sandbox.write("MZ", to: root.appendingPathComponent("lib/vkd3d-proton/aarch64-windows/\(dll)"))
                }
            }
            runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "11.21",
                                                            graphics: graphics), root: root, kind: .managed)
            let dir = sandbox.root.appendingPathComponent("pfx")
            try! FileManager.default.createDirectory(at: dir.appendingPathComponent("drive_c/Game"), withIntermediateDirectories: true)
            prefix = Prefix(metadata: PrefixMetadata(name: "P", runtimeID: "r"), directory: dir)
        }

        func planner(macOS: Int = 26) -> LaunchPlanner {
            LaunchPlanner(runtime: runtime, prefix: prefix,
                          baseEnvironment: ["PATH": "/usr/bin", "HOME": "/Users/me"], macOSMajorVersion: macOS)
        }

        func lib(_ name: String) -> String { runtime.root.appendingPathComponent("lib/\(name)").path }
        var cachePath: String {
            WindowsPath.windowsPath(for: prefix.directory.appendingPathComponent(".finewine-vkd3d-proton-cache"), inPrefix: prefix.directory)
        }
    }

    private func decoded(_ json: String) throws -> PrefixSettings {
        try JSONDecoder().decode(PrefixSettings.self, from: Data(json.utf8))
    }

    // MARK: The settings

    func testMoltenVKAndWinesVkd3dAreTheDefaultsAndUnknownChoicesFallBackToThem() throws {
        let settings = PrefixSettings()
        XCTAssertEqual(settings.vulkanDriver, .moltenvk)
        XCTAssertEqual(settings.direct3D12Backend, .vkd3d)
        // a prefix saved before the settings existed
        XCTAssertEqual(try decoded("{}").vulkanDriver, .moltenvk)
        XCTAssertEqual(try decoded("{}").direct3D12Backend, .vkd3d)
        XCTAssertEqual(try decoded(#"{"vulkanDriver": "kosmickrisp", "direct3D12Backend": "vkd3d-proton"}"#).vulkanDriver, .kosmickrisp)
        XCTAssertEqual(try decoded(#"{"vulkanDriver": "kosmickrisp", "direct3D12Backend": "vkd3d-proton"}"#).direct3D12Backend, .vkd3dProton)
        // choices from a newer FineWine that this one does not know, and values of the wrong kind
        let later = try decoded(#"{"vulkanDriver": "later", "direct3D12Backend": "later", "dpi": 120}"#)
        XCTAssertEqual(later.vulkanDriver, .moltenvk)
        XCTAssertEqual(later.direct3D12Backend, .vkd3d)
        XCTAssertEqual(later.dpi, 120, "the rest of the file still loads")
        XCTAssertEqual(try decoded(#"{"vulkanDriver": 3, "direct3D12Backend": true}"#).vulkanDriver, .moltenvk)

        var chosen = PrefixSettings()
        chosen.vulkanDriver = .kosmickrisp
        chosen.direct3D12Backend = .vkd3dProton
        let saved = try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(chosen))
        XCTAssertEqual(saved, chosen)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(chosen)) as? [String: Any])
        XCTAssertEqual(written["vulkanDriver"] as? String, "kosmickrisp")
        XCTAssertEqual(written["direct3D12Backend"] as? String, "vkd3d-proton")
    }

    func testTheSettingsAloneSetNothingForMoltenVKAndTheDriverForKosmicKrisp() {
        var settings = PrefixSettings()
        settings.vulkanDriver = .kosmickrisp
        settings.direct3D12Backend = .vkd3dProton
        // The setting by itself changes nothing: only the driver that is in use does.
        XCTAssertEqual(settings.environmentVariables().map(\.name), PrefixSettings().environmentVariables().map(\.name))
        let names = settings.environmentVariables(vulkanDriver: .kosmickrisp).map(\.name)
        XCTAssertEqual(names, ["WINEDEBUG", "WINEMSYNC", "MTL_HUD_ENABLED", "FINEWINE_METAL_HUD", "FINEWINE_FULLSCREEN",
                               "FEX_HIDEHYPERVISORBIT", "FINEWINE_ZERO_PAGES", "FEX_COMPACTBLOCKRECORDS",
                               "FINEWINE_VULKAN_DRIVER", "DXMT_ENABLE_NVEXT", "DXMT_CONFIG"])
    }

    // MARK: The driver and backend in use

    func testKosmicKrispNeedsTheSettingTheRuntimesDriverAndMacOS26() {
        var f = Fixture()
        XCTAssertEqual(f.planner().vulkanChoice().driver, .moltenvk, "not asked for")
        XCTAssertEqual(f.planner().vulkanChoice().driverReason, .setting)
        XCTAssertTrue(f.runtime.offers(.kosmickrisp, macOSMajorVersion: 26))
        XCTAssertTrue(f.runtime.offers(.moltenvk, macOSMajorVersion: 15))

        f.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        XCTAssertEqual(f.planner(macOS: 26).vulkanChoice().driver, .kosmickrisp)
        XCTAssertEqual(f.planner(macOS: 26).vulkanChoice().driverReason, .setting)
        XCTAssertEqual(f.planner(macOS: 27).vulkanChoice().driver, .kosmickrisp)

        // macOS 15: the runtime runs there, KosmicKrisp does not
        let older = f.planner(macOS: 15).vulkanChoice()
        XCTAssertEqual(older.driver, .moltenvk)
        XCTAssertEqual(older.driverReason, .unavailable(.macOSTooOld))
        XCTAssertFalse(f.runtime.offers(.kosmickrisp, macOSMajorVersion: 25))
        XCTAssertEqual(f.runtime.unavailability(of: .kosmickrisp, macOSMajorVersion: 15), .macOSTooOld)

        // a runtime without the entry
        var plain = Fixture(kosmicKrisp: false)
        plain.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        XCTAssertEqual(plain.planner().vulkanChoice().driver, .moltenvk)
        XCTAssertEqual(plain.planner().vulkanChoice().driverReason, .unavailable(.runtimeLacksIt))
        XCTAssertNil(plain.runtime.kosmicKrispLibrary)
        XCTAssertFalse(plain.runtime.offers(.kosmickrisp, macOSMajorVersion: 26))

        // the entry without the driver's file
        try? FileManager.default.removeItem(at: f.runtime.root.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"))
        XCTAssertEqual(f.planner().vulkanChoice().driver, .moltenvk)
        XCTAssertEqual(f.planner().vulkanChoice().driverReason, .unavailable(.runtimeLacksIt))
        XCTAssertEqual(f.planner(macOS: 15).vulkanChoice().driverReason, .unavailable(.runtimeLacksIt), "the runtime is named first")
    }

    func testVkd3dProtonIsOnlyEverUsedWithKosmicKrisp() {
        var f = Fixture()
        f.prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        // asked for with MoltenVK as the driver: on MoltenVK it cannot create a device
        var choice = f.planner().vulkanChoice()
        XCTAssertEqual(choice.direct3D12, .vkd3d)
        XCTAssertEqual(choice.direct3D12Reason, .needsKosmicKrisp)

        f.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        choice = f.planner().vulkanChoice()
        XCTAssertEqual(choice.driver, .kosmickrisp)
        XCTAssertEqual(choice.direct3D12, .vkd3dProton)
        XCTAssertEqual(choice.direct3D12Reason, .setting)

        // KosmicKrisp asked for and not usable: vkd3d-proton goes with it
        choice = f.planner(macOS: 15).vulkanChoice()
        XCTAssertEqual(choice.driver, .moltenvk)
        XCTAssertEqual(choice.direct3D12, .vkd3d)
        XCTAssertEqual(choice.direct3D12Reason, .needsKosmicKrisp)

        // a runtime with KosmicKrisp and without vkd3d-proton
        var without = Fixture(vkd3dProton: false)
        without.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        without.prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        choice = without.planner().vulkanChoice()
        XCTAssertEqual(choice.driver, .kosmickrisp)
        XCTAssertEqual(choice.direct3D12, .vkd3d)
        XCTAssertEqual(choice.direct3D12Reason, .runtimeLacksIt)
        XCTAssertFalse(without.runtime.offers(.vkd3dProton))
        XCTAssertTrue(without.runtime.offers(.vkd3d))

        // the entry with one of its two files missing
        try? FileManager.default.removeItem(at: f.runtime.root.appendingPathComponent("lib/vkd3d-proton/aarch64-windows/d3d12core.dll"))
        XCTAssertNil(f.runtime.vkd3dProtonSpec)
        XCTAssertEqual(f.planner().vulkanChoice().direct3D12, .vkd3d)

        // every combination: never vkd3d-proton on MoltenVK
        for driver in VulkanDriver.allCases {
            for backend in Direct3D12Backend.allCases {
                for macOS in [15, 26] {
                    for fixture in [Fixture(), Fixture(kosmicKrisp: false), Fixture(vkd3dProton: false)] {
                        var fixture = fixture
                        fixture.prefix.metadata.settings.vulkanDriver = driver
                        fixture.prefix.metadata.settings.direct3D12Backend = backend
                        let choice = fixture.planner(macOS: macOS).vulkanChoice()
                        if choice.direct3D12 == .vkd3dProton { XCTAssertEqual(choice.driver, .kosmickrisp) }
                        let env = fixture.planner(macOS: macOS).environment()
                        let onPath = (env["WINEDLLPATH"] ?? "").contains("vkd3d-proton")
                        XCTAssertEqual(onPath, choice.direct3D12 == .vkd3dProton)
                        if onPath { XCTAssertEqual(env["FINEWINE_VULKAN_DRIVER"], "kosmickrisp") }
                    }
                }
            }
        }
    }

    // MARK: What programs are started with

    func testKosmicKrispAloneSetsTheDriverAndKeepsDLSSRequestsFromIt() {
        var f = Fixture()
        f.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        let before = Fixture().planner().environment()
        let env = f.planner().environment()
        XCTAssertEqual(env["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        XCTAssertEqual(env["DRIRC_CONFIGDIR"], f.lib("kosmickrisp/drirc.d"), "Mesa's settings come from the runtime")
        // KosmicKrisp would misread the DLSS requests nvngx sends to the Vulkan driver.
        XCTAssertNil(env["FINEWINE_DLSS"])
        // Direct3D 10 and 11 on DXMT do not use Vulkan: their DLSS stays as it was.
        XCTAssertEqual(env["DXMT_ENABLE_NVEXT"], "1")
        XCTAssertEqual(env["DXMT_CONFIG"], "dxgi.customVendorId=106b")
        // Wine's vkd3d stays: nothing of vkd3d-proton
        XCTAssertEqual(env["WINEDLLPATH"], f.lib("dxmt"))
        XCTAssertNil(env["VKD3D_SHADER_CACHE_PATH"])
        // Mesa's disk cache for KosmicKrisp's shaders (patch 0044) in the prefix, with room for a large game
        XCTAssertEqual(env["MESA_SHADER_CACHE_DIR"], f.prefix.directory.appendingPathComponent(".finewine-mesa-cache").path)
        XCTAssertEqual(env["MESA_SHADER_CACHE_MAX_SIZE"], "8G")
        // KosmicKrisp's pipeline archive in the prefix, and Metal's compiler threads (patch 0036)
        XCTAssertEqual(env["FW_KK_PIPELINE_ARCHIVE_DIR"], f.prefix.directory.appendingPathComponent(".finewine-metal-pipelines").path)
        XCTAssertEqual(env["FW_KK_MAX_CONCURRENT_COMPILATION"], "1")
        // and nothing else differs from a prefix on MoltenVK
        var rest = env
        for name in ["FINEWINE_VULKAN_DRIVER", "DRIRC_CONFIGDIR", "FW_KK_PIPELINE_ARCHIVE_DIR", "FW_KK_MAX_CONCURRENT_COMPILATION",
                     "MESA_SHADER_CACHE_DIR", "MESA_SHADER_CACHE_MAX_SIZE"] {
            rest.removeValue(forKey: name)
        }
        var expected = before
        expected.removeValue(forKey: "FINEWINE_DLSS")
        for name in ["PATH", "WINEPREFIX", "WINESERVER", "DYLD_FALLBACK_LIBRARY_PATH", "WINEDLLPATH"] {
            rest.removeValue(forKey: name); expected.removeValue(forKey: name)     // these name the fixture's own folders
        }
        XCTAssertEqual(rest, expected)

        // every DLSS and upscaling setting on, and the GPU reported as NVIDIA: still no DLSS
        // request to the driver; DXMT's side and the upscaling switch are as on MoltenVK
        f.prefix.metadata.settings.reportNvidiaGPU = true
        f.prefix.metadata.settings.metalFXUpscaling = false
        let all = f.planner().environment()
        XCTAssertNil(all["FINEWINE_DLSS"])
        XCTAssertEqual(all["DXMT_ENABLE_NVEXT"], "1")
        XCTAssertEqual(all["FINEWINE_METALFX_AUTO"], "0", "read by DXMT and the window driver")
        XCTAssertTrue(all["DXMT_CONFIG"]?.contains("customVendorId=10de") == true)

        // DLSS off: as on MoltenVK
        f.prefix.metadata.settings.dlssThroughMetalFX = false
        XCTAssertNil(f.planner().environment()["DXMT_ENABLE_NVEXT"])

        // a runtime without the settings folder
        var bare = Fixture(settingsFolder: false)
        bare.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        XCTAssertEqual(bare.planner().environment()["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        XCTAssertNil(bare.planner().environment()["DRIRC_CONFIGDIR"])

        // on a Mac that cannot run it: exactly a MoltenVK prefix
        var older = Fixture()
        older.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        let fallback = older.planner(macOS: 15).environment()
        XCTAssertNil(fallback["FINEWINE_VULKAN_DRIVER"])
        XCTAssertNil(fallback["DRIRC_CONFIGDIR"])
        XCTAssertEqual(fallback["FINEWINE_DLSS"], "1")
    }

    func testVkd3dProtonGoesFirstOnTheDLLPathWithItsCacheInThePrefix() {
        var f = Fixture()
        f.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        f.prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        var env = f.planner().environment()
        XCTAssertEqual(env["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        XCTAssertNil(env["FINEWINE_DLSS"])
        XCTAssertEqual(env["WINEDLLPATH"], f.lib("vkd3d-proton") + ":" + f.lib("dxmt"), "before DXMT, whose DXGI stays in use")
        XCTAssertEqual(env["VKD3D_SHADER_CACHE_PATH"], f.cachePath)
        XCTAssertTrue(f.cachePath.hasPrefix("Z:\\"), "a Windows path: \(f.cachePath)")
        XCTAssertEqual(env["WINEDLLOVERRIDES"], "winemenubuilder.exe=d;" + defaultVisualCpp, "no graphics DLL overrides: the files are marked as Wine's own")

        // with DXVK for Direct3D 9 as well: still first
        f.prefix.metadata.settings.direct3D9Backend = .dxvk
        env = f.planner().environment()
        XCTAssertEqual(env["WINEDLLPATH"], [f.lib("vkd3d-proton"), f.lib("dxvk"), f.lib("dxmt")].joined(separator: ":"))

        // with GLDirect, which puts DXVK in front for one program: still first
        f.prefix.metadata.settings.direct3D9Backend = .wined3d
        env = f.planner().environment()
        f.planner().addGLDirectEnvironment(to: &env)
        XCTAssertEqual(env["WINEDLLPATH"], [f.lib("vkd3d-proton"), f.lib("dxvk"), f.lib("dxmt")].joined(separator: ":"))

        // without DXMT (WineD3D for Direct3D 10 and 11): alone on the path
        f.prefix.metadata.settings.graphicsBackend = .wined3d
        XCTAssertEqual(f.planner().environment()["WINEDLLPATH"], f.lib("vkd3d-proton"))

        // the user's own cache folder is kept
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "VKD3D_SHADER_CACHE_PATH", value: "0")]
        XCTAssertEqual(f.planner().environment()["VKD3D_SHADER_CACHE_PATH"], "0")

        // the setting with MoltenVK: nothing of it
        f.prefix.metadata.settings = PrefixSettings()
        f.prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        env = f.planner().environment()
        XCTAssertEqual(env["WINEDLLPATH"], f.lib("dxmt"))
        XCTAssertNil(env["VKD3D_SHADER_CACHE_PATH"])
        XCTAssertEqual(env["FINEWINE_DLSS"], "1")
        // GLDirect does not bring it in either
        f.planner().addGLDirectEnvironment(to: &env)
        XCTAssertEqual(env["WINEDLLPATH"], f.lib("dxvk") + ":" + f.lib("dxmt"))
    }

    func testTheUsersOwnVariableHasTheLastWordForTheWholePrefixOnly() throws {
        var f = Fixture()
        f.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        f.prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        let game = Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#,
                           environment: [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "moltenvk")])

        // A program's own copy is left out: every process of a prefix uses the same driver,
        // as its server keeps the GPU ids the first one found. The log says so.
        XCTAssertTrue(EnvironmentVariable.isPrefixOnly("FINEWINE_VULKAN_DRIVER"))
        var plan = try f.planner().plan(for: game)
        XCTAssertEqual(plan.environment["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        XCTAssertEqual(plan.environment["WINEDLLPATH"], f.lib("vkd3d-proton") + ":" + f.lib("dxmt"))
        XCTAssertNil(plan.environment["FINEWINE_DLSS"])
        XCTAssertTrue(plan.notes.contains("FineWine: left out FINEWINE_VULKAN_DRIVER from this program's variables: it is set for the whole prefix only (its Configuration)."), "\(plan.notes)")
        XCTAssertTrue(plan.notes.contains("FineWine: Vulkan driver: KosmicKrisp. Direct3D 12: vkd3d-proton."), "\(plan.notes)")
        // nor does one passed straight to the environment count
        XCTAssertEqual(f.planner().environment(extra: game.environment)["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")

        // The prefix's own list does it for every program.
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "moltenvk")]
        XCTAssertEqual(f.planner().vulkanChoice().driver, .moltenvk)
        XCTAssertEqual(f.planner().vulkanChoice().driverReason, .userVariable)
        XCTAssertEqual(f.planner().environment()["WINEDLLPATH"], f.lib("dxmt"))
        XCTAssertEqual(f.planner().environment()["FINEWINE_VULKAN_DRIVER"], "moltenvk")
        XCTAssertEqual(f.planner().environment()["FINEWINE_DLSS"], "1")
        plan = try f.planner().plan(for: Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#))
        XCTAssertTrue(plan.notes.contains { $0.contains("FINEWINE_VULKAN_DRIVER") && $0.contains("prefix's own variables") }, "\(plan.notes)")
        XCTAssertTrue(plan.notes.contains { $0.contains("vkd3d-proton, which only works with KosmicKrisp") })
        // a program asking for the other one is still on the prefix's
        let forced = Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#,
                             environment: [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "kosmickrisp")])
        plan = try f.planner().plan(for: forced)
        XCTAssertEqual(plan.environment["FINEWINE_VULKAN_DRIVER"], "moltenvk")
        XCTAssertEqual(plan.environment["WINEDLLPATH"], f.lib("dxmt"))
        XCTAssertEqual(plan.environment["FINEWINE_DLSS"], "1")

        // the variable asking for KosmicKrisp in a prefix set to MoltenVK
        f.prefix.metadata.settings = PrefixSettings()
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "kosmickrisp")]
        var env = f.planner().environment()
        XCTAssertEqual(env["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        XCTAssertNil(env["FINEWINE_DLSS"], "the driver in use decides, however it was chosen")
        XCTAssertEqual(env["WINEDLLPATH"], f.lib("dxmt"), "vkd3d-proton is its own setting")
        // Where KosmicKrisp cannot run, the runtime falls back by itself and so does the rest,
        // but Wine goes by the variable: no DLSS requests while it says kosmickrisp.
        env = f.planner(macOS: 15).environment()
        XCTAssertEqual(env["FINEWINE_VULKAN_DRIVER"], "kosmickrisp", "the user's variable is passed as written")
        XCTAssertNil(env["FINEWINE_DLSS"])
        XCTAssertNil(env["DRIRC_CONFIGDIR"])
        XCTAssertEqual(f.planner(macOS: 15).vulkanChoice().driverReason, .unavailable(.macOSTooOld))
        plan = try f.planner(macOS: 15).plan(for: Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#))
        XCTAssertNil(plan.environment["FINEWINE_DLSS"])
        XCTAssertTrue(plan.notes.contains(LaunchPlanner.droppedDLSSNote), "\(plan.notes)")

        // anything but "kosmickrisp" is MoltenVK to the runtime
        for value in ["", "MoltenVK", "KosmicKrisp", "other"] {
            let choice = VulkanChoice(settings: f.prefix.metadata.settings, runtime: f.runtime, macOSMajorVersion: 26, userVariable: value)
            XCTAssertEqual(choice.driver, .moltenvk, value)
        }
    }

    /// A KosmicKrisp that carries out FineWine's MetalFX request (`"metalfx": true` in its
    /// runtime.json entry) gets DLSS for Direct3D 12 and Vulkan programs, as MoltenVK does; one
    /// without the flag, or with it false, does not.
    func testDLSSReachesAKosmicKrispThatTakesTheMetalFXRequest() throws {
        var f = Fixture(kosmicKrispMetalFX: true)
        XCTAssertTrue(f.runtime.kosmicKrispTakesMetalFXRequests)
        f.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        f.prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        let env = f.planner().environment()
        XCTAssertEqual(env["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        XCTAssertEqual(env["FINEWINE_DLSS"], "1")
        XCTAssertEqual(env["DXMT_ENABLE_NVEXT"], "1")
        var plan = try f.planner().plan(for: Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#))
        XCTAssertEqual(plan.environment["FINEWINE_DLSS"], "1")
        XCTAssertFalse(plan.notes.contains(LaunchPlanner.droppedDLSSNote), "\(plan.notes)")
        XCTAssertTrue(plan.notes.contains { $0.contains("DLSS through MetalFX and the NVIDIA GPU report do.") }, "\(plan.notes)")
        XCTAssertFalse(plan.notes.contains { $0.contains("NVIDIA GPU report do not apply") }, "\(plan.notes)")
        XCTAssertFalse(plan.notes.contains { $0.contains("DLSS through MetalFX, MetalFX upscaling") }, "\(plan.notes)")
        // a FINEWINE_DLSS of the user's own stays as well
        f.prefix.metadata.settings.dlssThroughMetalFX = false
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_DLSS", value: "1")]
        plan = try f.planner().plan(for: Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#))
        XCTAssertEqual(plan.environment["FINEWINE_DLSS"], "1")
        // and the setting off still means off
        f.prefix.metadata.settings.environment = []
        XCTAssertNil(f.planner().environment()["FINEWINE_DLSS"])

        // the flag false, or missing: no DLSS requests reach KosmicKrisp
        for flag in [false, nil] as [Bool?] {
            var g = Fixture(kosmicKrispMetalFX: flag)
            XCTAssertFalse(g.runtime.kosmicKrispTakesMetalFXRequests)
            g.prefix.metadata.settings.vulkanDriver = .kosmickrisp
            XCTAssertNil(g.planner().environment()["FINEWINE_DLSS"], "\(String(describing: flag))")
            plan = try g.planner().plan(for: Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#))
            XCTAssertTrue(plan.notes.contains { $0.contains("DLSS through MetalFX, MetalFX upscaling") }, "\(plan.notes)")
        }

        // the flag only counts with the driver's file there
        let sandbox = Sandbox()
        let root = sandbox.makeRuntime()
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "11.21",
                                                            graphics: [WineRuntime.kosmicKrispKey: GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:], metalfx: true)]),
                                  root: root, kind: .managed)
        XCTAssertFalse(runtime.kosmicKrispTakesMetalFXRequests)
    }

    /// The "Let Streamline load FineWine's DLSS" setting (trustFineWineNVNGX) sets
    /// FINEWINE_TRUST_FINEWINE_NVNGX only when it is on, DLSS-through-MetalFX is on, and the
    /// runtime has the wintrust change; off by default, and absent on a runtime that lacks it.
    func testTrustFineWineNVNGXIsOptInAndNeedsTheRuntimeCapability() throws {
        // off by default: no variable
        var s = PrefixSettings()
        XCTAssertFalse(s.trustFineWineNVNGX)
        XCTAssertNil(s.environmentVariables().first { $0.name == "FINEWINE_TRUST_FINEWINE_NVNGX" })

        // on, with a runtime that has every capability: the variable is "1"
        s.trustFineWineNVNGX = true
        func value(_ caps: Set<RuntimeCapability>) -> String? {
            s.environmentVariables(supporting: caps).first { $0.name == "FINEWINE_TRUST_FINEWINE_NVNGX" }?.value
        }
        XCTAssertEqual(value(Set(RuntimeCapability.allCases)), "1")

        // on, but the runtime lacks the wintrust capability: nothing is set
        var without = Set(RuntimeCapability.allCases)
        without.remove(.trustFineWineNVNGX)
        XCTAssertNil(value(without))

        // on, but DLSS-through-MetalFX off: nothing is set (the shim would never load)
        s.dlssThroughMetalFX = false
        XCTAssertNil(value(Set(RuntimeCapability.allCases)))
        s.dlssThroughMetalFX = true

        // on, but the runtime lacks DLSS at all: nothing is set
        var noDLSS = Set(RuntimeCapability.allCases)
        noDLSS.remove(.dlss)
        XCTAssertNil(value(noDLSS))

        // a metadata file written before the key existed decodes to off
        let decoded = try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(decoded.trustFineWineNVNGX)
    }

    /// runtime.json's `"metalfx": true` in the KosmicKrisp entry, as scripts/build-kosmickrisp.sh
    /// writes it; entries without it read as before and are written back without it.
    func testTheMetalFXFlagOfTheKosmicKrispEntryIsRead() throws {
        let json = #"{"dllPath": "lib/kosmickrisp", "overrides": {}, "metalfx": true}"#
        let spec = try JSONDecoder().decode(GraphicsBackendSpec.self, from: Data(json.utf8))
        XCTAssertEqual(spec, GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:], metalfx: true))
        let plain = try JSONDecoder().decode(GraphicsBackendSpec.self, from: Data(#"{"dllPath": "lib/dxmt", "overrides": {}}"#.utf8))
        XCTAssertNil(plain.metalfx)
        let written = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        XCTAssertFalse(written.contains("metalfx"), written)
    }

    /// Wine (patch 0095) loads KosmicKrisp from a fixed place whenever the variable says so,
    /// without reading runtime.json: FineWine must see the driver there too, and never let a
    /// DLSS request reach it.
    func testWineAndFineWineAgreeOnWhereKosmicKrispIs() throws {
        // the driver's file in the fixed place, and no entry in runtime.json
        let sandbox = Sandbox()
        let root = sandbox.makeRuntime()
        sandbox.write("dylib", to: root.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"))
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "11.21"),
                                  root: root, kind: .managed)
        XCTAssertEqual(runtime.kosmicKrispLibrary?.path, root.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib").path)
        XCTAssertTrue(runtime.offers(.kosmickrisp, macOSMajorVersion: 26))
        let dir = sandbox.root.appendingPathComponent("pfx")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("drive_c/Game"), withIntermediateDirectories: true)
        var prefix = Prefix(metadata: PrefixMetadata(name: "P", runtimeID: "r"), directory: dir)
        prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "kosmickrisp")]
        let planner = LaunchPlanner(runtime: runtime, prefix: prefix, baseEnvironment: [:], macOSMajorVersion: 26)
        XCTAssertEqual(planner.vulkanChoice().driver, .kosmickrisp)
        XCTAssertNil(planner.environment()["FINEWINE_DLSS"])

        // an entry whose folder is elsewhere still counts, as before
        let f = Fixture()
        XCTAssertNotNil(f.runtime.kosmicKrispLibrary)

        // a FINEWINE_DLSS of the user's own goes too while the variable says kosmickrisp
        var g = Fixture()
        g.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        g.prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_DLSS", value: "1")]
        let plan = try g.planner().plan(for: Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#))
        XCTAssertEqual(plan.environment["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        XCTAssertNil(plan.environment["FINEWINE_DLSS"])
        XCTAssertTrue(plan.notes.contains(LaunchPlanner.droppedDLSSNote), "\(plan.notes)")
        // and is kept on MoltenVK
        g.prefix.metadata.settings.vulkanDriver = .moltenvk
        XCTAssertEqual(g.planner().environment()["FINEWINE_DLSS"], "1")
        XCTAssertFalse(try g.planner().plan(for: Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#)).notes
            .contains(LaunchPlanner.droppedDLSSNote))
    }

    /// A FINEWINE_VULKAN_DRIVER in the runtime's description counts as the setting would: a
    /// game that stays on MoltenVK overrides it, and only the prefix's own variable beats that.
    func testTheRuntimesDescriptionIsADefaultBelowThePin() throws {
        func fixture(_ value: String) -> Fixture {
            var f = Fixture()
            f.runtime.manifest.environment = ["FINEWINE_VULKAN_DRIVER": value]
            return f
        }
        let endfield = Program(name: "Endfield", windowsPath: #"C:\Game\Endfield.exe"#)
        let game = Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#)

        // KosmicKrisp from the runtime, with the setting on MoltenVK
        var f = fixture("kosmickrisp")
        f.prefix.metadata.programs = [game]
        XCTAssertEqual(f.planner().vulkanChoice().driver, .kosmickrisp)
        XCTAssertEqual(f.planner().vulkanChoice().driverReason, .runtimeDescription)
        var plan = try f.planner().plan(for: game)
        XCTAssertEqual(plan.environment["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        XCTAssertNil(plan.environment["FINEWINE_DLSS"])
        XCTAssertTrue(plan.notes.contains { $0.contains("set by the runtime's description") }, "\(plan.notes)")
        XCTAssertFalse(plan.notes.contains { $0.contains("own variables") }, "not reported as the user's")
        // on a Mac that cannot run it: MoltenVK, and the variable is not passed on
        let older = f.planner(macOS: 15).environment()
        XCTAssertNil(older["FINEWINE_VULKAN_DRIVER"])
        XCTAssertEqual(older["FINEWINE_DLSS"], "1")

        // with Endfield in the prefix the pin wins: the whole prefix on MoltenVK
        f.prefix.metadata.programs = [game, endfield]
        XCTAssertEqual(f.planner().vulkanChoice().driver, .moltenvk)
        XCTAssertEqual(f.planner().vulkanChoice().driverReason, .pinnedGame("Arknights: Endfield"))
        for program in [game, endfield] {
            plan = try f.planner().plan(for: program)
            XCTAssertNil(plan.environment["FINEWINE_VULKAN_DRIVER"], program.name)
            XCTAssertEqual(plan.environment["FINEWINE_DLSS"], "1", program.name)
            XCTAssertTrue(plan.notes.contains { $0.contains("Arknights: Endfield stays on MoltenVK") }, "\(plan.notes)")
        }
        // and the prefix's own variable beats the pin
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "kosmickrisp")]
        XCTAssertEqual(f.planner().vulkanChoice().driverReason, .userVariable)
        XCTAssertEqual(f.planner().environment()["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")

        // MoltenVK from the runtime, with the setting on KosmicKrisp: the runtime's word counts
        var m = fixture("moltenvk")
        m.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        XCTAssertEqual(m.planner().vulkanChoice().driver, .moltenvk)
        XCTAssertEqual(m.planner().vulkanChoice().driverReason, .runtimeDescription)
        XCTAssertNil(m.planner().environment()["FINEWINE_VULKAN_DRIVER"])
        XCTAssertEqual(m.planner().environment()["FINEWINE_DLSS"], "1")
    }

    // MARK: Arknights: Endfield

    func testArknightsEndfieldStaysOnMoltenVKWhateverThePrefixSays() throws {
        XCTAssertEqual(GameFixes.moltenVKOnlyGame(forWindowsPath: #"C:\Program Files\GRYPHLINK\games\EndField Game\Endfield.exe"#), "Arknights: Endfield")
        XCTAssertEqual(GameFixes.moltenVKOnlyGame(forWindowsPath: #"C:\x\ENDFIELD.EXE"#), "Arknights: Endfield")
        XCTAssertNil(GameFixes.moltenVKOnlyGame(forWindowsPath: #"C:\Game\Game.exe"#))
        XCTAssertNil(GameFixes.moltenVKOnlyGame(forWindowsPath: #"C:\Endfield.exe\Other.exe"#))

        var f = Fixture()
        f.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        f.prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        let endfield = Program(name: "Endfield", windowsPath: #"C:\Game\Endfield.exe"#)
        let launcher = Program(name: "Launcher", windowsPath: #"C:\Game\Launcher.exe"#)
        f.prefix.metadata.programs = [launcher, endfield]
        XCTAssertEqual(GameFixes.moltenVKOnlyGame(in: f.prefix), "Arknights: Endfield")

        // The game, and the launcher that starts it: one driver for the whole prefix.
        for program in [endfield, launcher] {
            let plan = try f.planner().plan(for: program)
            XCTAssertNil(plan.environment["FINEWINE_VULKAN_DRIVER"], program.name)
            XCTAssertEqual(plan.environment["WINEDLLPATH"], f.lib("dxmt"), program.name)
            XCTAssertNil(plan.environment["VKD3D_SHADER_CACHE_PATH"])
            XCTAssertNil(plan.environment["DRIRC_CONFIGDIR"])
            XCTAssertEqual(plan.environment["FINEWINE_DLSS"], "1", "everything MoltenVK has stays on")
            XCTAssertTrue(plan.notes.contains { $0.contains("Vulkan driver: MoltenVK") }, "\(plan.notes)")
            XCTAssertTrue(plan.notes.contains { $0.contains("Arknights: Endfield stays on MoltenVK") }, "\(plan.notes)")
        }
        XCTAssertEqual(f.planner().vulkanChoice().driverReason, .pinnedGame("Arknights: Endfield"))
        XCTAssertNil(f.planner().environment()["FINEWINE_VULKAN_DRIVER"], "Wine's own tools in the prefix too")

        // A prefix made for the game's installer, before the game has an entry: the setting.
        f.prefix.metadata.programs = [launcher]
        XCTAssertEqual(f.planner().vulkanChoice().driver, .kosmickrisp)

        // The user's own variable still has the last word, as with every fix.
        f.prefix.metadata.programs = [endfield]
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "kosmickrisp")]
        XCTAssertEqual(f.planner().vulkanChoice().driver, .kosmickrisp)

        // A prefix on MoltenVK has nothing to say about it.
        var plain = Fixture()
        plain.prefix.metadata.programs = [endfield]
        let plan = try plain.planner().plan(for: endfield)
        XCTAssertEqual(plan.notes.filter { $0.contains("Vulkan") }, ["FineWine: Vulkan driver: MoltenVK. Direct3D 12: Wine's vkd3d."])
    }

    // MARK: The launch log

    func testTheLogSaysWhatWasChosenAndWhyAChoiceFellBack() throws {
        let game = Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#)
        func notes(_ f: Fixture, macOS: Int = 26) throws -> [String] {
            try f.planner(macOS: macOS).plan(for: game).notes
        }
        var f = Fixture()
        XCTAssertEqual(try notes(f), ["FineWine: Vulkan driver: MoltenVK. Direct3D 12: Wine's vkd3d."])

        f.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        var lines = try notes(f)
        XCTAssertEqual(lines.first, "FineWine: Vulkan driver: KosmicKrisp. Direct3D 12: Wine's vkd3d.")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[1].contains("DLSS through MetalFX") && lines[1].contains("MetalFX upscaling")
                      && lines[1].contains("ray tracing") && lines[1].contains("NVIDIA GPU report"), lines[1])

        f.prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        XCTAssertEqual(try notes(f).first, "FineWine: Vulkan driver: KosmicKrisp. Direct3D 12: vkd3d-proton.")

        lines = try notes(f, macOS: 15)
        XCTAssertEqual(lines.first, "FineWine: Vulkan driver: MoltenVK. Direct3D 12: Wine's vkd3d.")
        XCTAssertTrue(lines.contains { $0.contains("needs macOS 26 or later; MoltenVK is used") }, "\(lines)")
        XCTAssertTrue(lines.contains { $0.contains("only works with KosmicKrisp") && $0.contains("Wine's vkd3d is used") }, "\(lines)")
        XCTAssertFalse(lines.contains { $0.contains("do not apply") })

        var plain = Fixture(kosmicKrisp: false, vkd3dProton: false)
        plain.prefix.metadata.settings = f.prefix.metadata.settings
        XCTAssertTrue(try notes(plain).contains { $0.contains("this runtime does not have it; MoltenVK is used") })

        var half = Fixture(vkd3dProton: false)
        half.prefix.metadata.settings = f.prefix.metadata.settings
        lines = try notes(half)
        XCTAssertEqual(lines.first, "FineWine: Vulkan driver: KosmicKrisp. Direct3D 12: Wine's vkd3d.")
        XCTAssertTrue(lines.contains { $0.contains("vkd3d-proton, but this runtime does not have it") }, "\(lines)")
    }

    // MARK: Shader caches

    func testVkd3dProtonsCacheIsInThePrefixMadeBeforeAStartAndClearedWithTheOthers() throws {
        let sandbox = Sandbox(), fm = FileManager.default
        let runner = RecordingRunner()
        var service = PrefixService(paths: sandbox.paths, runner: runner)
        // made as on macOS 15, so that it starts on MoltenVK (on 26 a new prefix is made on
        // KosmicKrisp); the planner still goes by this Mac's macOS
        service.macOSMajorVersion = 15
        let source = sandbox.makeRuntime(manifest: RuntimeManifest(
            id: "fw", name: "FineWine", version: "1", wineVersion: "11.21",
            graphics: [WineRuntime.kosmicKrispKey: GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:]),
                       WineRuntime.vkd3dProtonKey: GraphicsBackendSpec(dllPath: "lib/vkd3d-proton", overrides: [:])]))
        sandbox.write("dylib", to: source.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"))
        for dll in WineRuntime.vkd3dProtonFiles { sandbox.write("MZ", to: source.appendingPathComponent("lib/vkd3d-proton/\(dll)")) }
        let runtime = try service.runtimes.installManaged(from: source)
        try XCTSkipIf(!runtime.offers(.kosmickrisp), "this Mac runs a macOS older than 26")

        var prefix = try service.createPrefix(name: "P", runtime: runtime)
        sandbox.write("MZ", to: prefix.driveC.appendingPathComponent("Game/Game.exe"))
        prefix = try service.addProgram(Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#), to: prefix)
        let cache = ShaderCaches.vkd3dProtonDirectory(inPrefix: prefix.directory)
        XCTAssertEqual(cache.lastPathComponent, ".finewine-vkd3d-proton-cache")

        // a prefix on MoltenVK: no folder is made
        _ = try service.launch(programID: prefix.metadata.programs[0].id, in: prefix)
        XCTAssertFalse(fm.fileExists(atPath: cache.path))
        XCTAssertNil(runner.started.last?.plan.environment["VKD3D_SHADER_CACHE_PATH"])

        // Changing the driver stops what runs in the prefix first: every program of a prefix
        // must use the same one. The Direct3D 12 backend alone does not.
        runner.ran.removeAll()
        prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        prefix = try service.applySettings(to: prefix)
        XCTAssertFalse(runner.ran.contains { $0.arguments == ["-k"] })
        runner.ran.removeAll()
        prefix.metadata.settings.vulkanDriver = .kosmickrisp
        prefix = try service.applySettings(to: prefix)
        XCTAssertEqual(runner.ran.first?.arguments, ["-k"])
        XCTAssertEqual(runner.ran.last?.environment["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")

        // vkd3d-proton does not make its folder itself
        let cacheForWindows = WindowsPath.windowsPath(for: cache, inPrefix: prefix.directory)
        _ = try service.launch(programID: prefix.metadata.programs[0].id, in: prefix)
        var isDir: ObjCBool = false
        XCTAssertTrue(fm.fileExists(atPath: cache.path, isDirectory: &isDir) && isDir.boolValue)
        let started = try XCTUnwrap(runner.started.last?.plan)
        XCTAssertEqual(started.environment["VKD3D_SHADER_CACHE_PATH"], cacheForWindows)
        XCTAssertTrue(started.notes.contains("FineWine: Vulkan driver: KosmicKrisp. Direct3D 12: vkd3d-proton."), "\(started.notes)")

        // cleared like the other caches
        sandbox.write("x", to: cache.appendingPathComponent("vkd3d-proton.Game.exe.cache"))
        let caches = ShaderCaches(systemCacheDirectory: nil)
        XCTAssertTrue(caches.locations(for: prefix).contains(cache))
        XCTAssertTrue(caches.clear(for: prefix).contains(cache))
        XCTAssertFalse(fm.fileExists(atPath: cache.path))

        // Run a file and Wine's tools: the folder is made for them too.
        XCTAssertFalse(fm.fileExists(atPath: cache.path), "cleared above")
        _ = try service.launch(executable: prefix.driveC.appendingPathComponent("Game/Game.exe"), in: prefix)
        XCTAssertEqual(runner.started.last?.plan.environment["VKD3D_SHADER_CACHE_PATH"], cacheForWindows)
        XCTAssertTrue(fm.fileExists(atPath: cache.path, isDirectory: &isDir) && isDir.boolValue)
        try fm.removeItem(at: cache)
        _ = try service.launch(tool: .control, in: prefix)
        XCTAssertEqual(runner.started.last?.plan.environment["VKD3D_SHADER_CACHE_PATH"], cacheForWindows)
        XCTAssertTrue(fm.fileExists(atPath: cache.path, isDirectory: &isDir) && isDir.boolValue)
    }

    /// What is compared is the driver and backend in use, not the stored settings.
    func testAChangeOfTheDriverInUseIsAChangeOfWhatDraws() {
        var f = Fixture()
        let changed = { (old: PrefixSettings, new: PrefixSettings, f: Fixture) in
            ShaderCaches.rendererChanged(from: old, to: new, planner: f.planner())
        }
        var other = PrefixSettings()
        XCTAssertFalse(changed(PrefixSettings(), other, f))
        other.vulkanDriver = .kosmickrisp
        XCTAssertTrue(changed(PrefixSettings(), other, f))
        // vkd3d-proton chosen with KosmicKrisp in use; on MoltenVK it is never used
        var kk = PrefixSettings(); kk.vulkanDriver = .kosmickrisp
        other = kk; other.direct3D12Backend = .vkd3dProton
        XCTAssertTrue(changed(kk, other, f))
        other = PrefixSettings(); other.direct3D12Backend = .vkd3dProton
        XCTAssertFalse(changed(PrefixSettings(), other, f), "Wine's vkd3d before and after")
        // a Mac that cannot run KosmicKrisp: the setting changes nothing in use
        XCTAssertFalse(ShaderCaches.rendererChanged(from: PrefixSettings(), to: kk, planner: f.planner(macOS: 15)))
        // the prefix's own variable changes the driver in use, with the setting as it was
        other = PrefixSettings()
        other.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "kosmickrisp")]
        XCTAssertTrue(changed(PrefixSettings(), other, f))
        XCTAssertFalse(changed(kk, other, f), "KosmicKrisp both ways")
        // a prefix with Endfield stays on MoltenVK whatever the setting says
        f.prefix.metadata.programs = [Program(name: "Endfield", windowsPath: #"C:\Game\Endfield.exe"#)]
        XCTAssertFalse(changed(PrefixSettings(), kk, f))
        // and the runtime's description counts as the setting would
        var r = Fixture()
        r.runtime.manifest.environment = ["FINEWINE_VULKAN_DRIVER": "kosmickrisp"]
        XCTAssertFalse(changed(PrefixSettings(), kk, r), "KosmicKrisp both ways")
    }

    /// Stopping Wine when the driver changes goes by the driver in use too.
    func testWineIsStoppedWhenTheDriverInUseChanges() throws {
        let sandbox = Sandbox(), fm = FileManager.default
        let runner = RecordingRunner()
        var service = PrefixService(paths: sandbox.paths, runner: runner)
        // made as on macOS 15, so that it starts on MoltenVK (on 26 a new prefix is made on
        // KosmicKrisp); the planner still goes by this Mac's macOS
        service.macOSMajorVersion = 15
        let source = sandbox.makeRuntime(manifest: RuntimeManifest(
            id: "fw", name: "FineWine", version: "1", wineVersion: "11.21",
            graphics: [WineRuntime.kosmicKrispKey: GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:]),
                       WineRuntime.vkd3dProtonKey: GraphicsBackendSpec(dllPath: "lib/vkd3d-proton", overrides: [:])]))
        sandbox.write("dylib", to: source.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"))
        for dll in WineRuntime.vkd3dProtonFiles { sandbox.write("MZ", to: source.appendingPathComponent("lib/vkd3d-proton/\(dll)")) }
        let runtime = try service.runtimes.installManaged(from: source)
        try XCTSkipIf(!runtime.offers(.kosmickrisp), "this Mac runs a macOS older than 26")
        var prefix = try service.createPrefix(name: "P", runtime: runtime)
        let cache = ShaderCaches.vkd3dProtonDirectory(inPrefix: prefix.directory)
        func stopped() -> Bool { runner.ran.contains { $0.arguments == ["-k"] } }

        // the prefix's own variable: stopped, and the caches cleared
        sandbox.write("x", to: cache.appendingPathComponent("old.cache"))
        runner.ran.removeAll()
        prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "kosmickrisp")]
        prefix = try service.applySettings(to: prefix)
        XCTAssertTrue(stopped())
        XCTAssertFalse(fm.fileExists(atPath: cache.path))

        // the setting to KosmicKrisp as well: in use already, nothing stopped or cleared
        sandbox.write("x", to: cache.appendingPathComponent("old.cache"))
        runner.ran.removeAll()
        prefix.metadata.settings.vulkanDriver = .kosmickrisp
        prefix = try service.applySettings(to: prefix)
        XCTAssertFalse(stopped())
        XCTAssertTrue(fm.fileExists(atPath: cache.path))

        // Endfield in a prefix on MoltenVK: the setting changes nothing in use
        prefix.metadata.settings = PrefixSettings()
        prefix = try service.applySettings(to: prefix)
        sandbox.write("MZ", to: prefix.driveC.appendingPathComponent("Game/Endfield.exe"))
        prefix = try service.addProgram(Program(name: "Endfield", windowsPath: #"C:\Game\Endfield.exe"#), to: prefix)
        sandbox.write("x", to: cache.appendingPathComponent("old.cache"))
        runner.ran.removeAll()
        prefix.metadata.settings.vulkanDriver = .kosmickrisp
        prefix = try service.applySettings(to: prefix)
        XCTAssertFalse(stopped())
        XCTAssertTrue(fm.fileExists(atPath: cache.path))
    }

    // MARK: Localisation

    func testEveryNewStringIsThereInAllSixLanguages() throws {
        let keys = ["validation.env_prefix_only_vulkan", "config.vulkan_driver_label", "config.vulkan_driver_detail", "config.kosmickrisp_needs_macos",
                    "config.kosmickrisp_runtime_lacks", "config.kosmickrisp_pinned_game", "config.kosmickrisp_limits", "config.kosmickrisp_limits_with_dlss",
                    "config.d3d12_label", "config.vkd3d_proton_needs_kosmickrisp", "config.vkd3d_proton_runtime_lacks",
                    "vulkandriver.moltenvk", "vulkandriver.kosmickrisp", "vulkandriver.moltenvk_desc",
                    "vulkandriver.kosmickrisp_desc", "d3d12backend.vkd3d", "d3d12backend.vkd3d_proton",
                    "d3d12backend.vkd3d_desc", "d3d12backend.vkd3d_proton_desc",
                    "config.trust_finewine_nvngx_title", "config.trust_finewine_nvngx_desc"]
        var english: [String: String] = [:]
        for language in ["en", "ar", "ja", "ko", "zh-Hans", "zh-Hant", "es"] {
            let folder = try XCTUnwrap(Bundle.module.path(forResource: language, ofType: "lproj"), language)
            let url = URL(fileURLWithPath: folder).appendingPathComponent("Localizable.strings")
            let table = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], language)
            for key in keys {
                let value = try XCTUnwrap(table[key], "\(language): \(key)")
                XCTAssertFalse(value.isEmpty, "\(language): \(key)")
                // the same placeholders as in English
                if language == "en" { english[key] = value }
                XCTAssertEqual(value.components(separatedBy: "%@").count, english[key]?.components(separatedBy: "%@").count,
                               "\(language): \(key)")
                // product names stay as they are
                for name in ["KosmicKrisp", "MoltenVK", "vkd3d-proton"] where english[key]?.contains(name) == true {
                    XCTAssertTrue(value.contains(name), "\(language): \(key) lost \(name)")
                }
            }
        }
        XCTAssertEqual(VulkanDriver.kosmickrisp.displayName, "KosmicKrisp")
        XCTAssertEqual(Direct3D12Backend.vkd3dProton.displayName, "vkd3d-proton")
    }
}
