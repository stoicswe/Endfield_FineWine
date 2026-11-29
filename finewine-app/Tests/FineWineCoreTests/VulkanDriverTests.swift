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
            "WINEDLLOVERRIDES": "winemenubuilder.exe=d",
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
        XCTAssertEqual(plan.environment, expected)
    }

    // MARK: Fixture

    /// A runtime with DXMT, DXVK's Direct3D 9 and, as asked, KosmicKrisp and vkd3d-proton, and
    /// a prefix for it.
    private struct Fixture {
        let sandbox = Sandbox()
        var runtime: WineRuntime
        var prefix: Prefix

        init(kosmicKrisp: Bool = true, vkd3dProton: Bool = true, settingsFolder: Bool = true) {
            let root = sandbox.makeRuntime()
            var graphics = ["dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: [:]),
                            "dxvk-d3d9": GraphicsBackendSpec(dllPath: "lib/dxvk", overrides: [:])]
            if kosmicKrisp {
                graphics[WineRuntime.kosmicKrispKey] = GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:])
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

        func planner(macOS: Int = 26, profile: GameProfile? = nil) -> LaunchPlanner {
            LaunchPlanner(runtime: runtime, prefix: prefix, profile: profile,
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
        // Mesa's shader cache variable is not set: KosmicKrisp opens no cache on disk
        XCTAssertNil(env["MESA_SHADER_CACHE_DIR"])
        // and nothing else differs from a prefix on MoltenVK
        var rest = env
        for name in ["FINEWINE_VULKAN_DRIVER", "DRIRC_CONFIGDIR"] { rest.removeValue(forKey: name) }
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
        XCTAssertEqual(env["WINEDLLOVERRIDES"], "winemenubuilder.exe=d", "no DLL overrides: the files are marked as Wine's own")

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

    func testTheUsersOwnVariableHasTheLastWord() throws {
        var f = Fixture()
        f.prefix.metadata.settings.vulkanDriver = .kosmickrisp
        f.prefix.metadata.settings.direct3D12Backend = .vkd3dProton
        let game = Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#,
                           environment: [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "moltenvk")])

        // one program back on MoltenVK: no vkd3d-proton for it, and DLSS as on MoltenVK
        var plan = try f.planner().plan(for: game)
        XCTAssertEqual(plan.environment["FINEWINE_VULKAN_DRIVER"], "moltenvk")
        XCTAssertEqual(plan.environment["WINEDLLPATH"], f.lib("dxmt"))
        XCTAssertNil(plan.environment["VKD3D_SHADER_CACHE_PATH"])
        XCTAssertNil(plan.environment["DRIRC_CONFIGDIR"])
        XCTAssertEqual(plan.environment["FINEWINE_DLSS"], "1")
        XCTAssertTrue(plan.notes.contains { $0.contains("Vulkan driver: MoltenVK. Direct3D 12: Wine's vkd3d.") }, "\(plan.notes)")
        XCTAssertTrue(plan.notes.contains { $0.contains("FINEWINE_VULKAN_DRIVER") && $0.contains("own variables") })
        XCTAssertTrue(plan.notes.contains { $0.contains("vkd3d-proton, which only works with KosmicKrisp") })
        // the prefix's other programs keep the prefix's choice
        XCTAssertTrue(f.planner().environment()["WINEDLLPATH"]?.hasPrefix(f.lib("vkd3d-proton") + ":") == true)

        // the prefix's own list does the same for every program; a program's beats the prefix's
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "moltenvk")]
        XCTAssertEqual(f.planner().vulkanChoice().driver, .moltenvk)
        XCTAssertEqual(f.planner().vulkanChoice().driverReason, .userVariable)
        XCTAssertEqual(f.planner().environment()["WINEDLLPATH"], f.lib("dxmt"))
        XCTAssertEqual(f.planner().environment()["FINEWINE_VULKAN_DRIVER"], "moltenvk")
        let forced = Program(name: "Game", windowsPath: #"C:\Game\Game.exe"#,
                             environment: [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "kosmickrisp")])
        plan = try f.planner().plan(for: forced)
        XCTAssertEqual(plan.environment["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        XCTAssertEqual(plan.environment["WINEDLLPATH"], f.lib("vkd3d-proton") + ":" + f.lib("dxmt"))
        XCTAssertNil(plan.environment["FINEWINE_DLSS"])

        // the variable asking for KosmicKrisp in a prefix set to MoltenVK
        f.prefix.metadata.settings = PrefixSettings()
        f.prefix.metadata.settings.environment = [EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "kosmickrisp")]
        var env = f.planner().environment()
        XCTAssertEqual(env["FINEWINE_VULKAN_DRIVER"], "kosmickrisp")
        XCTAssertNil(env["FINEWINE_DLSS"], "the driver in use decides, however it was chosen")
        XCTAssertEqual(env["WINEDLLPATH"], f.lib("dxmt"), "vkd3d-proton is its own setting")
        // where KosmicKrisp cannot run the runtime falls back by itself, and so does the rest
        env = f.planner(macOS: 15).environment()
        XCTAssertEqual(env["FINEWINE_VULKAN_DRIVER"], "kosmickrisp", "the user's variable is passed as written")
        XCTAssertEqual(env["FINEWINE_DLSS"], "1")
        XCTAssertNil(env["DRIRC_CONFIGDIR"])
        XCTAssertEqual(f.planner(macOS: 15).vulkanChoice().driverReason, .unavailable(.macOSTooOld))

        // anything but "kosmickrisp" is MoltenVK to the runtime
        for value in ["", "MoltenVK", "KosmicKrisp", "other"] {
            let choice = VulkanChoice(settings: f.prefix.metadata.settings, runtime: f.runtime, macOSMajorVersion: 26, userVariable: value)
            XCTAssertEqual(choice.driver, .moltenvk, value)
        }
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

        // A prefix made for the game's installer, before the game has an entry: by its profile.
        f.prefix.metadata.programs = [launcher]
        XCTAssertEqual(f.planner().vulkanChoice().driver, .kosmickrisp)
        XCTAssertEqual(f.planner(profile: .endfield).vulkanChoice().driver, .moltenvk)
        XCTAssertEqual(f.planner(profile: .generic).vulkanChoice().driver, .kosmickrisp)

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
        let service = PrefixService(paths: sandbox.paths, runner: runner)
        let source = sandbox.makeRuntime(manifest: RuntimeManifest(
            id: "fw", name: "FineWine", version: "1", wineVersion: "11.21",
            graphics: [WineRuntime.kosmicKrispKey: GraphicsBackendSpec(dllPath: "lib/kosmickrisp", overrides: [:]),
                       WineRuntime.vkd3dProtonKey: GraphicsBackendSpec(dllPath: "lib/vkd3d-proton", overrides: [:])]))
        sandbox.write("dylib", to: source.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"))
        for dll in WineRuntime.vkd3dProtonFiles { sandbox.write("MZ", to: source.appendingPathComponent("lib/vkd3d-proton/\(dll)")) }
        let runtime = try service.runtimes.installManaged(from: source)
        try XCTSkipIf(!runtime.offers(.kosmickrisp), "this Mac runs a macOS older than 26")

        var prefix = try service.createPrefix(name: "P", runtime: runtime, profile: nil)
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

        // and a change of either choice is a change of what draws
        var other = PrefixSettings()
        XCTAssertFalse(ShaderCaches.rendererChanged(from: PrefixSettings(), to: other))
        other.vulkanDriver = .kosmickrisp
        XCTAssertTrue(ShaderCaches.rendererChanged(from: PrefixSettings(), to: other))
        other = PrefixSettings(); other.direct3D12Backend = .vkd3dProton
        XCTAssertTrue(ShaderCaches.rendererChanged(from: PrefixSettings(), to: other))
    }

    // MARK: Localisation

    func testEveryNewStringIsThereInAllSixLanguages() throws {
        let keys = ["config.vulkan_driver_label", "config.vulkan_driver_detail", "config.kosmickrisp_needs_macos",
                    "config.kosmickrisp_runtime_lacks", "config.kosmickrisp_pinned_game", "config.kosmickrisp_limits",
                    "config.d3d12_label", "config.vkd3d_proton_needs_kosmickrisp", "config.vkd3d_proton_runtime_lacks",
                    "vulkandriver.moltenvk", "vulkandriver.kosmickrisp", "vulkandriver.moltenvk_desc",
                    "vulkandriver.kosmickrisp_desc", "d3d12backend.vkd3d", "d3d12backend.vkd3d_proton",
                    "d3d12backend.vkd3d_desc", "d3d12backend.vkd3d_proton_desc"]
        var english: [String: String] = [:]
        for language in ["en", "ar", "ja", "ko", "zh-Hans", "zh-Hant"] {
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
