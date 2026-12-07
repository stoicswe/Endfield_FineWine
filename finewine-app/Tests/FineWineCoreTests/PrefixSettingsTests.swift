import XCTest
import notify
@testable import FineWineCore

final class PrefixSettingsTests: XCTestCase {
    private func edit(_ edits: [RegistryEdit], _ key: String, _ name: String) -> RegistryEdit.Action? {
        edits.last { $0.key == key && $0.name == name }?.action
    }

    func testDefaultsProduceTheBaselineEdits() {
        let edits = PrefixSettings().registryEdits()
        XCTAssertEqual(edit(edits, PrefixSettings.wineKey, "Version"), .setString("win11"))
        XCTAssertEqual(edit(edits, PrefixSettings.macDriverKey, "RetinaMode"), .setString("y"), "high-resolution mode is the default")
        XCTAssertEqual(edit(edits, PrefixSettings.macDriverKey, "LeftOptionIsAlt"), .setString("y"))
        XCTAssertEqual(edit(edits, PrefixSettings.desktopKey, "LogPixels"), .setDWord(96))
        XCTAssertEqual(edit(edits, PrefixSettings.explorerKey, "Desktop"), .deleteValue)
        XCTAssertEqual(edit(edits, PrefixSettings.currentVersionKey, "CurrentBuild"), .setString("26100"),
                       "Windows 11 reports 24H2 unless the prefix gives a build")
    }

    func testHighResolutionAndAutomaticScalingAreTheDefaults() {
        let settings = PrefixSettings()
        XCTAssertTrue(settings.retinaMode)
        XCTAssertTrue(settings.automaticDPI)
        // On a Retina display programs get 192 DPI, so they keep their size and gain sharpness.
        XCTAssertEqual(settings.effectiveDPI(displayScale: 2), 192)
        XCTAssertEqual(edit(settings.registryEdits(displayScale: 2), PrefixSettings.desktopKey, "LogPixels"), .setDWord(192))
        XCTAssertEqual(edit(settings.registryEdits(displayScale: 1), PrefixSettings.desktopKey, "LogPixels"), .setDWord(96))
    }

    func testEffectiveDPI() {
        var settings = PrefixSettings()
        XCTAssertEqual(settings.effectiveDPI(displayScale: 1), 96)
        XCTAssertEqual(settings.effectiveDPI(displayScale: 1.5), 144)
        XCTAssertEqual(settings.effectiveDPI(displayScale: 3), 288)
        XCTAssertEqual(settings.effectiveDPI(displayScale: 0), 96, "nonsense scales are clamped")
        XCTAssertEqual(settings.effectiveDPI(displayScale: 99), 384)

        settings.retinaMode = false
        XCTAssertEqual(settings.effectiveDPI(displayScale: 2), 96, "without high-resolution mode Wine already works in points")

        settings.automaticDPI = false
        settings.dpi = 120
        XCTAssertEqual(settings.effectiveDPI(displayScale: 2), 120, "a manual DPI is used as given")
        settings.retinaMode = true
        XCTAssertEqual(edit(settings.registryEdits(displayScale: 2), PrefixSettings.desktopKey, "LogPixels"), .setDWord(120))
    }

    func testAutomaticDPIIgnoresAnOutOfRangeManualValue() {
        var settings = PrefixSettings()
        settings.dpi = 5
        XCTAssertEqual(settings.validationProblems(), [], "the manual value is not in use")
        settings.automaticDPI = false
        XCTAssertEqual(settings.validationProblems().count, 1)
    }

    func testPrefixesSavedBeforeAutomaticScalingKeepTheirDPI() throws {
        let chosen = try JSONDecoder().decode(PrefixSettings.self, from: Data(#"{"dpi":144,"retinaMode":true}"#.utf8))
        XCTAssertFalse(chosen.automaticDPI)
        XCTAssertEqual(chosen.effectiveDPI(displayScale: 2), 144)
        let untouched = try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(untouched.automaticDPI)
        XCTAssertTrue(untouched.retinaMode)
    }

    private func env(_ settings: PrefixSettings) -> [String: String] {
        Dictionary(settings.environmentVariables().map { ($0.name, $0.value) }, uniquingKeysWith: { _, last in last })
    }

    func testDLSSThroughMetalFXIsOnByDefaultForEveryGraphicsLayer() {
        var settings = PrefixSettings()
        XCTAssertTrue(settings.dlssThroughMetalFX)
        XCTAssertEqual(env(settings)["FINEWINE_DLSS"], "1", "Direct3D 12 and Vulkan games reach MetalFX through MoltenVK")
        XCTAssertEqual(env(settings)["DXMT_ENABLE_NVEXT"], "1", "Direct3D 11 games reach it through DXMT")

        settings.dlssThroughMetalFX = false
        XCTAssertNil(env(settings)["FINEWINE_DLSS"])
        XCTAssertNil(env(settings)["DXMT_ENABLE_NVEXT"])

        settings.dlssThroughMetalFX = true
        settings.graphicsBackend = .wined3d
        XCTAssertEqual(env(settings)["FINEWINE_DLSS"], "1", "Direct3D 12 and Vulkan do not depend on the Direct3D 11 layer")
        XCTAssertNil(env(settings)["DXMT_ENABLE_NVEXT"], "only DXMT has that switch")

        let old = try? JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(old?.dlssThroughMetalFX, true)
    }

    func testTheGPUIsReportedAsItIsUnlessAsked() {
        var settings = PrefixSettings()
        XCTAssertFalse(settings.reportNvidiaGPU)
        XCTAssertNil(env(settings)["FINEWINE_GPU_VENDOR_ID"])
        XCTAssertNil(env(settings)["FINEWINE_GPU_NAME"])
        XCTAssertNil(env(settings)["WINE_D3D_CONFIG"])
        // DXMT would report NVIDIA's vendor id on its own once DLSS is on; it is told Apple's.
        XCTAssertEqual(env(settings)["DXMT_CONFIG"], "dxgi.customVendorId=106b")

        settings.dlssThroughMetalFX = false
        XCTAssertNil(env(settings)["DXMT_CONFIG"], "without DLSS, DXMT reports Apple's id unprompted")

        let old = try? JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(old?.reportNvidiaGPU, false)
    }

    func testDirect3D9IsWineD3DByDefaultAndIsNotASettingOfWinesDirect3D() throws {
        var settings = PrefixSettings()
        XCTAssertEqual(settings.direct3D9Backend, .wined3d)
        XCTAssertFalse(settings.legacyDirect3DOnVulkan)

        // DXVK's or mtld3d's Direct3D 9, which the launch plan puts in place (LaunchPlanTests);
        // Wine's own Direct3D keeps its OpenGL renderer.
        for backend in Direct3D9Backend.allCases {
            settings.direct3D9Backend = backend
            XCTAssertNil(env(settings)["WINE_D3D_CONFIG"])
            let saved = try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(settings))
            XCTAssertEqual(saved.direct3D9Backend, backend)
            XCTAssertEqual(saved.legacyDirect3DOnVulkan, backend == .dxvk)
        }
    }

    func testOldSettingsKeepTheirDirect3D9Choice() throws {
        func decoded(_ json: String) throws -> PrefixSettings {
            try JSONDecoder().decode(PrefixSettings.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try decoded("{}").direct3D9Backend, .wined3d, "a prefix saved before either setting existed")
        XCTAssertEqual(try decoded(#"{"legacyDirect3DOnVulkan": false}"#).direct3D9Backend, .wined3d)
        XCTAssertEqual(try decoded(#"{"legacyDirect3DOnVulkan": true}"#).direct3D9Backend, .dxvk, "the old switch on")
        XCTAssertEqual(try decoded(#"{"direct3D9Backend": "mtld3d"}"#).direct3D9Backend, .mtld3d)
        XCTAssertEqual(try decoded(#"{"direct3D9Backend": "mtld3d", "legacyDirect3DOnVulkan": false}"#).direct3D9Backend, .mtld3d)
        // A choice from a newer FineWine that this one does not know: what the old key says.
        XCTAssertEqual(try decoded(#"{"direct3D9Backend": "later", "legacyDirect3DOnVulkan": true}"#).direct3D9Backend, .dxvk)
        XCTAssertEqual(try decoded(#"{"direct3D9Backend": "later"}"#).direct3D9Backend, .wined3d)

        // What an older FineWine reads in a newer file: the old key, kept in step.
        var settings = PrefixSettings()
        func written() throws -> [String: Any] {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any] ?? [:]
        }
        settings.direct3D9Backend = .dxvk
        XCTAssertEqual(try written()["legacyDirect3DOnVulkan"] as? Bool, true)
        XCTAssertEqual(try written()["direct3D9Backend"] as? String, "dxvk")
        settings.direct3D9Backend = .mtld3d
        XCTAssertEqual(try written()["legacyDirect3DOnVulkan"] as? Bool, false, "an older FineWine has no mtld3d: WineD3D there")
        XCTAssertEqual(try written()["direct3D9Backend"] as? String, "mtld3d")
    }

    func testReportingAnNvidiaGPUUsesTheNameAndIdsOfAnRTX5080OnEveryLayer() throws {
        XCTAssertEqual(PrefixSettings.reportedGPUVendorID, 0x10DE)
        XCTAssertEqual(PrefixSettings.reportedGPUDeviceID, 0x2C02)
        XCTAssertEqual(PrefixSettings.reportedGPUName, "NVIDIA GeForce RTX 5080")

        var settings = PrefixSettings()
        settings.reportNvidiaGPU = true
        var e = env(settings)
        XCTAssertEqual(e["FINEWINE_GPU_VENDOR_ID"], "10de", "Vulkan, through MoltenVK")
        XCTAssertEqual(e["FINEWINE_GPU_DEVICE_ID"], "2c02")
        XCTAssertEqual(e["FINEWINE_GPU_NAME"], "NVIDIA GeForce RTX 5080", "the name, for Vulkan and Wine's Direct3D")
        XCTAssertEqual(e["WINE_D3D_CONFIG"], "VideoPciVendorID=0x10de,VideoPciDeviceID=0x2c02", "Wine's Direct3D, and Direct3D 12 with it")
        XCTAssertEqual(e["DXMT_CONFIG"], "dxgi.customVendorId=10de;dxgi.customDeviceId=2c02;dxgi.customDeviceDesc=\"NVIDIA GeForce RTX 5080\"",
                       "Direct3D 10 and 11, through DXMT")

        settings.graphicsBackend = .wined3d
        e = env(settings)
        XCTAssertEqual(e["WINE_D3D_CONFIG"], "VideoPciVendorID=0x10de,VideoPciDeviceID=0x2c02")
        XCTAssertNil(e["DXMT_CONFIG"], "DXMT is not in use")

        // It is independent of DLSS, and survives being saved.
        settings.dlssThroughMetalFX = false
        XCTAssertEqual(env(settings)["FINEWINE_GPU_VENDOR_ID"], "10de")
        let saved = try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(saved.reportNvidiaGPU)

        // The user's own variables still have the last word.
        settings.environment = [EnvironmentVariable(name: "FINEWINE_GPU_DEVICE_ID", value: "2684")]
        XCTAssertEqual(env(settings)["FINEWINE_GPU_DEVICE_ID"], "2684")
    }

    func testWindowsBuildWritesBothBuildValues() {
        var settings = PrefixSettings()
        settings.windowsBuild = "26100"
        let edits = settings.registryEdits()
        XCTAssertEqual(edit(edits, PrefixSettings.currentVersionKey, "CurrentBuild"), .setString("26100"))
        XCTAssertEqual(edit(edits, PrefixSettings.currentVersionKey, "CurrentBuildNumber"), .setString("26100"))
    }

    func testTheBuildFollowsTheWindowsVersion() {
        var settings = PrefixSettings()
        settings.windowsBuild = "22631"
        XCTAssertEqual(edit(settings.registryEdits(), PrefixSettings.currentVersionKey, "CurrentBuild"), .setString("22631"))

        // Another version has no default of its own: Wine's is left alone...
        var win10 = PrefixSettings()
        win10.windowsVersion = .win10
        XCTAssertNil(win10.effectiveWindowsBuild)
        XCTAssertNil(edit(win10.registryEdits(), PrefixSettings.currentVersionKey, "CurrentBuild"))
        XCTAssertNil(edit(win10.registryEdits(replacing: win10), PrefixSettings.currentVersionKey, "CurrentBuild"))
        // ...unless an earlier build was written: then Wine's own goes back.
        XCTAssertEqual(edit(win10.registryEdits(replacing: PrefixSettings()), PrefixSettings.currentVersionKey, "CurrentBuild"),
                       .setString("19045"))
        XCTAssertEqual(edit(win10.registryEdits(replacing: settings), PrefixSettings.currentVersionKey, "CurrentBuildNumber"),
                       .setString("19045"))
    }

    func testVirtualDesktopEdits() {
        var settings = PrefixSettings()
        settings.virtualDesktop = VirtualDesktop(width: 1920, height: 1080)
        let edits = settings.registryEdits()
        XCTAssertEqual(edit(edits, PrefixSettings.explorerKey, "Desktop"), .setString("Default"))
        XCTAssertEqual(edit(edits, PrefixSettings.desktopsKey, "Default"), .setString("1920x1080"))
    }

    func testDLLOverridesAreNormalizedAndWritten() {
        var settings = PrefixSettings()
        settings.dllOverrides = [DLLOverride(name: " D3D11.DLL ", order: .nativeThenBuiltin),
                                 DLLOverride(name: "winemenubuilder.exe", order: .disabled)]
        let edits = settings.registryEdits()
        XCTAssertEqual(edit(edits, PrefixSettings.overridesKey, "d3d11"), .setString("native,builtin"))
        XCTAssertEqual(edit(edits, PrefixSettings.overridesKey, "winemenubuilder.exe"), .setString(""))
    }

    func testRemovedOverridesAreDeletedOnTheNextApply() {
        var before = PrefixSettings()
        before.dllOverrides = [DLLOverride(name: "dxgi", order: .native), DLLOverride(name: "d3d11", order: .native)]
        var after = before
        after.dllOverrides.removeFirst()
        let edits = after.registryEdits(replacing: before)
        XCTAssertEqual(edit(edits, PrefixSettings.overridesKey, "dxgi"), .deleteValue)
        XCTAssertEqual(edit(edits, PrefixSettings.overridesKey, "d3d11"), .setString("native"))
    }

    func testEnvironmentVariables() {
        var settings = PrefixSettings()
        XCTAssertEqual(settings.environmentVariables().map(\.name), ["WINEDEBUG", "WINEMSYNC", "MTL_HUD_ENABLED", "FINEWINE_METAL_HUD", "FINEWINE_FULLSCREEN",
                        "FEX_HIDEHYPERVISORBIT", "FINEWINE_ZERO_PAGES", "FEX_COMPACTBLOCKRECORDS", "FINEWINE_DLSS", "DXMT_ENABLE_NVEXT", "DXMT_CONFIG"])
        XCTAssertEqual(settings.environmentVariables().first?.value, "-all")
        // The hypervisor flag is hidden unless the prefix says otherwise.
        var shown = PrefixSettings(); shown.hideHypervisor = false
        XCTAssertFalse(shown.environmentVariables().contains { $0.name == "FEX_HIDEHYPERVISORBIT" })
        // Zero pages: on by default; a prefix saved before the setting existed gets the new
        // default (true) so it benefits from the memory saving without the user touching it.
        XCTAssertTrue(PrefixSettings().zeroPages)
        var zeroOff = PrefixSettings(); zeroOff.zeroPages = false
        XCTAssertFalse(zeroOff.environmentVariables().contains { $0.name == "FINEWINE_ZERO_PAGES" })
        XCTAssertTrue(try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8)).zeroPages)
        XCTAssertFalse(try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(zeroOff)).zeroPages)
        // The emulator's compact records: same rules — on by default.
        XCTAssertTrue(PrefixSettings().compactBlockRecords)
        var compactOff = PrefixSettings(); compactOff.compactBlockRecords = false
        XCTAssertFalse(compactOff.environmentVariables().contains { $0.name == "FEX_COMPACTBLOCKRECORDS" })
        XCTAssertTrue(compactOff.environmentVariables().contains { $0.name == "FINEWINE_ZERO_PAGES" })
        XCTAssertTrue(try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8)).compactBlockRecords)
        XCTAssertFalse(try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(compactOff)).compactBlockRecords)

        settings.metalHUD = true
        settings.hideHypervisor = true
        settings.debugChannels = "err+all"
        settings.environment = [EnvironmentVariable(name: "MY_FLAG", value: "1"),
                                EnvironmentVariable(name: "bad name", value: "x")]
        let env = Dictionary(uniqueKeysWithValues: settings.environmentVariables().map { ($0.name, $0.value) })
        XCTAssertEqual(env, ["WINEDEBUG": "err+all", "WINEMSYNC": "1", "MTL_HUD_ENABLED": "1",
                             "FINEWINE_METAL_HUD": "1", "FINEWINE_FULLSCREEN": "space",
                             "FEX_HIDEHYPERVISORBIT": "1", "FINEWINE_ZERO_PAGES": "1",
                             "FEX_COMPACTBLOCKRECORDS": "1", "FINEWINE_DLSS": "1", "DXMT_ENABLE_NVEXT": "1",
                             "DXMT_CONFIG": "dxgi.customVendorId=106b", "MY_FLAG": "1"])
    }

    func testStreamlineLogSetsStreamlinesOwnVariables() throws {
        var settings = PrefixSettings()
        XCTAssertNil(Dictionary(uniqueKeysWithValues: settings.environmentVariables().map { ($0.name, $0.value) })["SL_LOG_LEVEL"])
        settings.streamlineLog = true
        let env = Dictionary(uniqueKeysWithValues: settings.environmentVariables().map { ($0.name, $0.value) })
        XCTAssertEqual(env["SL_LOG_LEVEL"], "2")
        XCTAssertEqual(env["SL_LOG_PATH"], #"C:\"#)
        XCTAssertEqual(env["SL_LOG_NAME"], "streamline.log")
        XCTAssertTrue(try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(settings)).streamlineLog)
    }

    func testUpscalingStartsAutomaticOffOrWithARenderSize() throws {
        func env(_ settings: PrefixSettings) -> [String: String] {
            Dictionary(uniqueKeysWithValues: settings.environmentVariables().map { ($0.name, $0.value) })
        }
        var settings = PrefixSettings()
        // automatic: nothing is said, upscaling starts on, the screen is the real one
        XCTAssertNil(env(settings)["FINEWINE_METALFX_AUTO"])
        XCTAssertNil(env(settings)["FINEWINE_RENDER_SCALE"])
        XCTAssertTrue(settings.upscalesAtStart)
        // a render size is only used while automatic is off
        settings.renderSizeEnabled = true
        settings.renderScale = 70
        XCTAssertNil(settings.effectiveRenderScale)
        XCTAssertNil(env(settings)["FINEWINE_RENDER_SCALE"])
        settings.metalFXUpscaling = false
        XCTAssertEqual(env(settings)["FINEWINE_RENDER_SCALE"], "70")
        XCTAssertNil(env(settings)["FINEWINE_METALFX_AUTO"])
        XCTAssertTrue(settings.upscalesAtStart)
        // out of range values are brought in
        settings.renderScale = 10
        XCTAssertEqual(env(settings)["FINEWINE_RENDER_SCALE"], "50")
        settings.renderScale = 400
        XCTAssertEqual(env(settings)["FINEWINE_RENDER_SCALE"], "95")
        // neither: upscaling starts off
        settings.renderSizeEnabled = false
        XCTAssertEqual(env(settings)["FINEWINE_METALFX_AUTO"], "0")
        XCTAssertNil(env(settings)["FINEWINE_RENDER_SCALE"])
        XCTAssertFalse(settings.upscalesAtStart)
        // stored and read back; settings from before the render size have none
        settings.renderSizeEnabled = true
        settings.renderScale = 65
        let back = try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(back.effectiveRenderScale, 65)
        XCTAssertFalse(try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8)).renderSizeEnabled)
    }

    func testLiveUpscalingSwitchIsReadBack() {
        // a process id nothing uses, so no running program is told anything
        let pid: Int32 = 99_999_989
        XCTAssertEqual(LiveUpscaling.notificationName(processID: 123), "finewine.metalfx.123")
        // The system keeps a state only while something is registered for the name, as a
        // running program is (DXMT, MoltenVK and the Mac driver each register).
        var holder: Int32 = 0
        XCTAssertEqual(notify_register_check(LiveUpscaling.notificationName(processID: pid), &holder), UInt32(NOTIFY_STATUS_OK))
        defer { notify_cancel(holder) }
        XCTAssertEqual(LiveUpscaling.set(true, processIDs: [pid]), 1)
        XCTAssertEqual(LiveUpscaling.current(processID: pid), true)
        LiveUpscaling.set(false, processIDs: [pid])
        XCTAssertEqual(LiveUpscaling.current(processID: pid), false)
        XCTAssertNil(LiveUpscaling.meaning(ofState: 0))
    }

    func testEmptyDebugChannelsFallBackToSilent() {
        var settings = PrefixSettings()
        settings.debugChannels = ""
        let env = Dictionary(uniqueKeysWithValues: settings.environmentVariables().map { ($0.name, $0.value) })
        XCTAssertEqual(env["WINEDEBUG"], "-all")
    }

    func testMSyncIsTheDefaultAndCanBeTurnedOff() throws {
        var settings = PrefixSettings()
        XCTAssertEqual(settings.syncMode, .msync, "measured 4 to 23 times faster than going through the server")
        XCTAssertEqual(env(settings)["WINEMSYNC"], "1")
        settings.syncMode = .standard
        XCTAssertNil(env(settings)["WINEMSYNC"])
        // A prefix saved with the old default keeps what it was saved with.
        let saved = try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(saved.syncMode, .standard)
    }

    func testFullScreenIsAMacSpaceByDefault() throws {
        var settings = PrefixSettings()
        XCTAssertEqual(settings.fullScreenMode, .space)
        XCTAssertEqual(env(settings)["FINEWINE_FULLSCREEN"], "space")
        settings.fullScreenMode = .borderless
        XCTAssertEqual(env(settings)["FINEWINE_FULLSCREEN"], "borderless")
        settings.fullScreenMode = .exclusive
        XCTAssertEqual(env(settings)["FINEWINE_FULLSCREEN"], "exclusive")
        let saved = try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(saved.fullScreenMode, .exclusive)
        XCTAssertEqual(try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8)).fullScreenMode, .space)
    }

    func testTheMetalOverlayIsAlwaysAvailableAndStartsAsTheSettingSays() {
        var settings = PrefixSettings()
        // Metal only has the overlay in a process started with MTL_HUD_ENABLED, so it is always
        // set; whether the overlay is drawn at the start is a separate variable.
        XCTAssertEqual(env(settings)["MTL_HUD_ENABLED"], "1")
        XCTAssertEqual(env(settings)["FINEWINE_METAL_HUD"], "0")
        settings.metalHUD = true
        XCTAssertEqual(env(settings)["MTL_HUD_ENABLED"], "1")
        XCTAssertEqual(env(settings)["FINEWINE_METAL_HUD"], "1")
    }

    func testGameModeIsOnByDefault() throws {
        XCTAssertTrue(PrefixSettings().gameMode)
        let old = try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(old.gameMode)
    }

    func testUserVariablesComeLastSoTheyWin() {
        var settings = PrefixSettings()
        settings.environment = [EnvironmentVariable(name: "WINEDEBUG", value: "+seh")]
        XCTAssertEqual(settings.environmentVariables().last?.value, "+seh")
    }

    func testValidation() {
        XCTAssertEqual(PrefixSettings().validationProblems(), [])
        var settings = PrefixSettings()
        settings.windowsBuild = "24H2"
        settings.automaticDPI = false
        settings.dpi = 20
        settings.virtualDesktop = VirtualDesktop(width: 100, height: 100)
        settings.environment = [EnvironmentVariable(name: "1BAD", value: "")]
        settings.dllOverrides = [DLLOverride(name: "d3d11", order: .native),
                                 DLLOverride(name: "D3D11.dll", order: .builtin),
                                 DLLOverride(name: "  ", order: .builtin)]
        XCTAssertEqual(settings.validationProblems().count, 6)
    }

    func testEnvironmentVariableNames() {
        XCTAssertTrue(EnvironmentVariable.isValidName("WINEDEBUG"))
        XCTAssertTrue(EnvironmentVariable.isValidName("_x9"))
        XCTAssertFalse(EnvironmentVariable.isValidName(""))
        XCTAssertFalse(EnvironmentVariable.isValidName("9X"))
        XCTAssertFalse(EnvironmentVariable.isValidName("A=B"))
        XCTAssertFalse(EnvironmentVariable.isValidName("A B"))
    }

    func testDecodingOlderMetadataFillsInDefaults() throws {
        let json = #"{"windowsVersion":"win7","dpi":120}"#
        let settings = try JSONDecoder().decode(PrefixSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.windowsVersion, .win7)
        XCTAssertEqual(settings.dpi, 120)
        XCTAssertEqual(settings.graphicsBackend, .dxmt)
        XCTAssertEqual(settings.debugChannels, "-all")
        XCTAssertTrue(settings.leftOptionIsAlt)
    }

    func testCodableRoundTrip() throws {
        var settings = PrefixSettings()
        settings.windowsBuild = "26100"
        settings.virtualDesktop = VirtualDesktop(width: 1280, height: 720)
        settings.dllOverrides = [DLLOverride(name: "dxgi", order: .builtinThenNative)]
        settings.environment = [EnvironmentVariable(name: "A", value: "b")]
        let decoded = try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
    }

    func testLoadOrderEnvironmentCodes() {
        XCTAssertEqual(DLLLoadOrder.allCases.map(\.environmentCode), ["n,b", "b,n", "n", "b", ""])
    }

    func testSnapshotReadsThePrefixRegistry() {
        let sandbox = Sandbox()
        let prefix = sandbox.root.appendingPathComponent("pfx")
        sandbox.write(WineRegistryReaderTests.sample, to: prefix.appendingPathComponent("user.reg"))
        sandbox.write("""
        WINE REGISTRY Version 2
        [Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion] 1
        "CurrentBuild"="26100"
        """, to: prefix.appendingPathComponent("system.reg"))
        let snapshot = PrefixRegistrySnapshot.read(prefix: prefix)
        XCTAssertEqual(snapshot.windowsVersion, "win10")
        XCTAssertEqual(snapshot.windowsBuild, "26100")
        XCTAssertEqual(snapshot.dpi, 120)
        XCTAssertEqual(snapshot.dllOverrides["d3d11"], "native,builtin")
        XCTAssertNil(snapshot.virtualDesktop)
        XCTAssertNil(snapshot.retinaMode)
    }

    func testSnapshotOfAMissingPrefixIsEmpty() {
        XCTAssertEqual(PrefixRegistrySnapshot.read(prefix: URL(fileURLWithPath: "/nonexistent/pfx")),
                       PrefixRegistrySnapshot())
    }

    func testRoundedWindowsAreOnUnlessTurnedOff() {
        var settings = PrefixSettings()
        XCTAssertFalse(settings.environmentVariables().contains { $0.0 == "FINEWINE_ROUNDED_WINDOWS" })
        settings.roundedWindows = false
        XCTAssertTrue(settings.environmentVariables().contains { $0.0 == "FINEWINE_ROUNDED_WINDOWS" && $0.1 == "0" })
    }

    func testMetalFXUpscalingIsOnUnlessTurnedOff() throws {
        var settings = PrefixSettings()
        XCTAssertFalse(settings.environmentVariables().contains { $0.0 == "FINEWINE_METALFX_AUTO" })
        settings.metalFXUpscaling = false
        XCTAssertTrue(settings.environmentVariables().contains { $0.0 == "FINEWINE_METALFX_AUTO" && $0.1 == "0" })
        // settings saved before the switch existed have it on
        let old = try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(old.metalFXUpscaling)
    }

    func testNonUnicodeLanguages() throws {
        let expected: [NonUnicodeLanguage: (String?, Int?)] = [
            .automatic: (nil, nil), .english: ("en_US.UTF-8", 1252), .japanese: ("ja_JP.UTF-8", 932),
            .chineseSimplified: ("zh_CN.UTF-8", 936), .chineseTraditional: ("zh_TW.UTF-8", 950),
            .korean: ("ko_KR.UTF-8", 949),
        ]
        for language in NonUnicodeLanguage.allCases {
            XCTAssertEqual(language.unixLocale, expected[language]?.0, "\(language)")
            XCTAssertEqual(language.codePage, expected[language]?.1, "\(language)")
            XCTAssertFalse(language.displayName.isEmpty)
            if let locale = language.unixLocale {
                // the locale has to exist on the Mac, or setlocale() gives Wine "C" for everything
                XCTAssertTrue(FileManager.default.fileExists(atPath: "/usr/share/locale/\(locale)"), locale)
            }
        }
        var settings = PrefixSettings()
        XCTAssertFalse(settings.environmentVariables().contains { $0.0 == "LC_CTYPE" })
        settings.nonUnicodeLanguage = .korean
        XCTAssertTrue(settings.environmentVariables().contains { $0.0 == "LC_CTYPE" && $0.1 == "ko_KR.UTF-8" })
        // round trip, and settings saved before the choice existed (or by a newer FineWine with
        // a value this one does not know) are automatic
        let saved = try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(saved.nonUnicodeLanguage, .korean)
        XCTAssertEqual(try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8)).nonUnicodeLanguage, .automatic)
        let unknown = Data(#"{"nonUnicodeLanguage":"klingon"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(PrefixSettings.self, from: unknown).nonUnicodeLanguage, .automatic)
    }

    func testStarRailWorkaroundsAreOnAndTurnOffWithAVariable() throws {
        var settings = PrefixSettings()
        XCTAssertTrue(settings.starRailWorkarounds)
        XCTAssertNil(settings.environmentVariables().first { $0.0 == "FINEWINE_STARRAIL_WORKAROUNDS" })
        settings.starRailWorkarounds = false
        XCTAssertEqual(settings.environmentVariables().first { $0.0 == "FINEWINE_STARRAIL_WORKAROUNDS" }?.1, "0")
        XCTAssertNil(settings.environmentVariables(supporting: []).first { $0.0 == "FINEWINE_STARRAIL_WORKAROUNDS" },
                     "a runtime without the workarounds is not sent their switch")
        XCTAssertTrue(try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8)).starRailWorkarounds,
                      "a prefix saved before the setting existed has it on")
    }

    func testMacFileDialogsAreOnAndTurnOffWithAVariable() throws {
        var settings = PrefixSettings()
        XCTAssertTrue(settings.macFileDialogs)
        XCTAssertFalse(settings.environmentVariables().contains { $0.0 == "FINEWINE_NATIVE_FILE_DIALOGS" })
        settings.macFileDialogs = false
        XCTAssertTrue(settings.environmentVariables().contains { $0.0 == "FINEWINE_NATIVE_FILE_DIALOGS" && $0.1 == "0" })
        XCTAssertFalse(settings.environmentVariables(supporting: [.msync]).contains { $0.0 == "FINEWINE_NATIVE_FILE_DIALOGS" },
                       "a runtime without the panels is not told about them")
        XCTAssertTrue(try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8)).macFileDialogs,
                      "a prefix saved before the setting existed")
    }

    func testMacMessageBoxesAreOnAndTurnOffWithAVariable() throws {
        var settings = PrefixSettings()
        XCTAssertTrue(settings.macMessageBoxes)
        XCTAssertFalse(settings.environmentVariables().contains { $0.0 == "FINEWINE_NATIVE_MESSAGE_BOXES" })
        settings.macMessageBoxes = false
        XCTAssertTrue(settings.environmentVariables().contains { $0.0 == "FINEWINE_NATIVE_MESSAGE_BOXES" && $0.1 == "0" })
        XCTAssertFalse(settings.environmentVariables(supporting: [.msync]).contains { $0.0 == "FINEWINE_NATIVE_MESSAGE_BOXES" },
                       "a runtime without Mac alerts is not told about them")
        XCTAssertTrue(try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8)).macMessageBoxes,
                      "a prefix saved before the setting existed")
    }

    func testMacMenusAndMenuBarSwitches() throws {
        var settings = PrefixSettings()
        XCTAssertTrue(settings.macMenus)
        XCTAssertTrue(settings.macMenuBar)
        XCTAssertFalse(settings.environmentVariables().contains { $0.0.hasPrefix("FINEWINE_MAC_MENU") })
        settings.macMenuBar = false
        XCTAssertTrue(settings.environmentVariables().contains { $0.0 == "FINEWINE_MAC_MENU_BAR" && $0.1 == "0" })
        settings.macMenus = false
        let env = settings.environmentVariables()
        XCTAssertTrue(env.contains { $0.0 == "FINEWINE_MAC_MENUS" && $0.1 == "0" })
        XCTAssertFalse(env.contains { $0.0 == "FINEWINE_MAC_MENU_BAR" }, "all menus off covers the menu bar")
        XCTAssertFalse(settings.environmentVariables(supporting: [.msync]).contains { $0.0.hasPrefix("FINEWINE_MAC_MENU") })
        let old = try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(old.macMenus && old.macMenuBar, "a prefix saved before the settings existed")
    }

    func testDockNotificationsAndPickersSwitches() throws {
        var settings = PrefixSettings()
        XCTAssertTrue(settings.macDockAndNotifications)
        XCTAssertTrue(settings.macColorFontPanels)
        XCTAssertFalse(settings.environmentVariables().contains { ["FINEWINE_MAC_SHELL", "FINEWINE_NATIVE_PICKERS"].contains($0.0) })
        settings.macDockAndNotifications = false
        settings.macColorFontPanels = false
        let env = settings.environmentVariables()
        XCTAssertTrue(env.contains { $0.0 == "FINEWINE_MAC_SHELL" && $0.1 == "0" })
        XCTAssertTrue(env.contains { $0.0 == "FINEWINE_NATIVE_PICKERS" && $0.1 == "0" })
        XCTAssertFalse(settings.environmentVariables(supporting: [.msync]).contains { $0.0 == "FINEWINE_MAC_SHELL" })
        let old = try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(old.macDockAndNotifications && old.macColorFontPanels, "a prefix saved before the settings existed")
    }

    func testLiveControlsAreOffAndNeedMatchMacOS() throws {
        var settings = PrefixSettings()
        XCTAssertFalse(settings.liveMacControls, "experimental: off by default")
        XCTAssertFalse(settings.environmentVariables().contains { $0.0 == "FINEWINE_LIVE_CONTROLS" })
        settings.liveMacControls = true
        XCTAssertTrue(settings.environmentVariables().contains { $0.0 == "FINEWINE_LIVE_CONTROLS" && $0.1 == "1" })
        settings.macAppearance = false
        XCTAssertFalse(settings.environmentVariables().contains { $0.0 == "FINEWINE_LIVE_CONTROLS" },
                       "live controls go with Match macOS")
        settings.macAppearance = true
        XCTAssertFalse(settings.environmentVariables(supporting: [.msync]).contains { $0.0 == "FINEWINE_LIVE_CONTROLS" })
        XCTAssertFalse(try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8)).liveMacControls)
    }

    func testProgressPanelsAndSystemFontSwitches() {
        var settings = PrefixSettings()
        XCTAssertTrue(settings.macProgressPanels && settings.macSystemFont, "on by default")
        XCTAssertFalse(settings.environmentVariables().contains { ["FINEWINE_NATIVE_PROGRESS", "FINEWINE_MAC_FONT"].contains($0.0) })
        settings.macProgressPanels = false
        settings.macSystemFont = false
        let env = settings.environmentVariables()
        XCTAssertTrue(env.contains { $0.0 == "FINEWINE_NATIVE_PROGRESS" && $0.1 == "0" })
        XCTAssertTrue(env.contains { $0.0 == "FINEWINE_MAC_FONT" && $0.1 == "0" })
        XCTAssertFalse(settings.environmentVariables(supporting: [.msync]).contains { $0.0 == "FINEWINE_MAC_FONT" })
    }

    /// Wine's own interface is native by default (user decision 2026-12-07): a prefix saved
    /// before that gets every Mac component on once; one saved after keeps its choices.
    func testNativeMacUIIsTurnedOnOnceForOlderPrefixes() throws {
        let off = #"{"macAppearance":false,"macFileDialogs":false,"macMessageBoxes":false,"macMenus":false,"#
            + #""macMenuBar":false,"macDockAndNotifications":false,"macColorFontPanels":false}"#
        let old = try JSONDecoder().decode(PrefixSettings.self, from: Data(off.utf8))
        XCTAssertTrue(old.macAppearance && old.macFileDialogs && old.macMessageBoxes && old.macMenus
                      && old.macMenuBar && old.macDockAndNotifications && old.macColorFontPanels)
        XCTAssertEqual(old.nativeMacUIVersion, PrefixSettings.currentNativeMacUIVersion)

        var chosen = PrefixSettings()
        chosen.macMessageBoxes = false
        let again = try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(chosen))
        XCTAssertFalse(again.macMessageBoxes, "a troubleshooting switch turned off after the change stays off")
    }

    func testMacControlsFollowMatchMacOS() {
        var settings = PrefixSettings()
        XCTAssertFalse(settings.environmentVariables().contains { $0.0 == "FINEWINE_MAC_CONTROLS" })
        settings.macAppearance = false
        XCTAssertTrue(settings.environmentVariables().contains { $0.0 == "FINEWINE_MAC_CONTROLS" && $0.1 == "0" })
        XCTAssertFalse(settings.environmentVariables(supporting: [.msync]).contains { $0.0 == "FINEWINE_MAC_CONTROLS" })
    }

    func testRawMouseFastX87AudioPeriodAndGammaDefaults() {
        let settings = PrefixSettings()
        XCTAssertFalse(settings.rawMouse)
        XCTAssertFalse(settings.fastX87)
        XCTAssertTrue(settings.matchAudioDevicePeriod)
        XCTAssertTrue(settings.restoreGamma)
        let names = Set(settings.environmentVariables().map(\.name))
        for name in ["FINEWINE_RAW_MOUSE", "FEX_X87REDUCEDPRECISION", "FINEWINE_AUDIO_DEVICE_PERIOD", "FINEWINE_RESTORE_GAMMA"] {
            XCTAssertFalse(names.contains(name), "\(name) is not set by default")
        }
    }

    func testRawMouseFastX87AudioPeriodAndGammaVariables() {
        var settings = PrefixSettings()
        settings.rawMouse = true
        settings.fastX87 = true
        settings.matchAudioDevicePeriod = false
        settings.restoreGamma = false
        let all = Dictionary(settings.environmentVariables().map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
        XCTAssertEqual(all["FINEWINE_RAW_MOUSE"], "1")
        XCTAssertEqual(all["FEX_X87REDUCEDPRECISION"], "1")
        XCTAssertEqual(all["FINEWINE_AUDIO_DEVICE_PERIOD"], "0")
        XCTAssertEqual(all["FINEWINE_RESTORE_GAMMA"], "0")

        // a runtime without the features is sent none of them
        let none = Set(settings.environmentVariables(supporting: [.msync]).map(\.name))
        for name in ["FINEWINE_RAW_MOUSE", "FEX_X87REDUCEDPRECISION", "FINEWINE_AUDIO_DEVICE_PERIOD", "FINEWINE_RESTORE_GAMMA"] {
            XCTAssertFalse(none.contains(name), "\(name) without its capability")
        }
        // each one follows its own capability
        XCTAssertEqual(Set(settings.environmentVariables(supporting: [.rawMouse]).map(\.name))
            .intersection(["FINEWINE_RAW_MOUSE", "FEX_X87REDUCEDPRECISION", "FINEWINE_AUDIO_DEVICE_PERIOD", "FINEWINE_RESTORE_GAMMA"]),
                       ["FINEWINE_RAW_MOUSE"])
        XCTAssertTrue(settings.environmentVariables(supporting: [.emulator]).contains { $0.name == "FEX_X87REDUCEDPRECISION" })
        XCTAssertTrue(settings.environmentVariables(supporting: [.audioDevicePeriod]).contains { $0.name == "FINEWINE_AUDIO_DEVICE_PERIOD" })
        XCTAssertTrue(settings.environmentVariables(supporting: [.restoreGamma]).contains { $0.name == "FINEWINE_RESTORE_GAMMA" })
    }

    func testRawMouseFastX87AudioPeriodAndGammaDecodeFromOldSettings() throws {
        // settings saved before these existed
        let old = Data(#"{"windowsVersion":"win10","syncMode":"msync","hideWineExports":true}"#.utf8)
        let decoded = try JSONDecoder().decode(PrefixSettings.self, from: old)
        XCTAssertFalse(decoded.rawMouse)
        XCTAssertFalse(decoded.fastX87)
        XCTAssertTrue(decoded.matchAudioDevicePeriod)
        XCTAssertTrue(decoded.restoreGamma)
        var changed = PrefixSettings()
        changed.rawMouse = true
        changed.fastX87 = true
        changed.matchAudioDevicePeriod = false
        changed.restoreGamma = false
        XCTAssertEqual(try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(changed)), changed)
    }

    func testNativeDisplayModeDefaultsOff() {
        let settings = PrefixSettings()
        XCTAssertFalse(settings.nativeDisplayMode)
        XCTAssertFalse(settings.environmentVariables().contains { $0.name == "FINEWINE_NATIVE_DISPLAY_MODE" })
    }

    func testNativeDisplayModeVariable() {
        var settings = PrefixSettings()
        settings.nativeDisplayMode = true
        let all = Dictionary(settings.environmentVariables().map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
        XCTAssertEqual(all["FINEWINE_NATIVE_DISPLAY_MODE"], "1")
        XCTAssertEqual(settings.environmentVariables(supporting: [.nativeDisplayMode])
            .first { $0.name == "FINEWINE_NATIVE_DISPLAY_MODE" }?.value, "1")
        // a runtime without the capability is not sent it
        XCTAssertFalse(settings.environmentVariables(supporting: [.msync, .fullScreenModes])
            .contains { $0.name == "FINEWINE_NATIVE_DISPLAY_MODE" })
        settings.nativeDisplayMode = false
        XCTAssertFalse(settings.environmentVariables().contains { $0.name == "FINEWINE_NATIVE_DISPLAY_MODE" })
    }

    func testNativeDisplayModeDecodesFromOldSettings() throws {
        let old = Data(#"{"windowsVersion":"win10","syncMode":"msync","restoreGamma":false}"#.utf8)
        let decoded = try JSONDecoder().decode(PrefixSettings.self, from: old)
        XCTAssertFalse(decoded.nativeDisplayMode)
        XCTAssertFalse(decoded.restoreGamma)
        var changed = PrefixSettings()
        changed.nativeDisplayMode = true
        XCTAssertEqual(try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(changed)), changed)
    }

    // MARK: DualSense

    private func dualSense(_ settings: PrefixSettings,
                           supporting capabilities: Set<RuntimeCapability> = Set(RuntimeCapability.allCases)) -> [String: String] {
        Dictionary(settings.environmentVariables(supporting: capabilities).filter { $0.name.hasPrefix("FINEWINE_DS_") }
            .map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
    }

    func testDualSenseDefaultsSetNothing() {
        let settings = PrefixSettings()
        XCTAssertFalse(settings.dualSenseBluetoothAsWired)
        XCTAssertEqual(settings.dualSenseXInput, .off)
        XCTAssertEqual(settings.dualSenseTriggerR2, .off)
        XCTAssertEqual(settings.dualSenseTriggerL2, .off)
        XCTAssertTrue(settings.dualSenseImprovedRumble, "on by default")
        XCTAssertEqual(dualSense(settings), [:])
    }

    func testDualSenseVariables() {
        var settings = PrefixSettings()
        settings.dualSenseBluetoothAsWired = true
        settings.dualSenseXInput = .rumble
        settings.dualSenseTriggerR2 = .weapon
        settings.dualSenseTriggerR2Strength = 6
        settings.dualSenseTriggerL2 = .resist
        settings.dualSenseEdgeAsDualSense = true
        settings.dualSenseAsDualShock4 = true
        settings.dualSenseImprovedRumble = false
        XCTAssertEqual(dualSense(settings), [
            "FINEWINE_DS_BLUETOOTH": "wired",
            "FINEWINE_DS_XINPUT": "rumble",
            "FINEWINE_DS_TRIGGER_R2": "weapon@6",
            "FINEWINE_DS_TRIGGER_L2": "resist",
            "FINEWINE_DS_EDGE": "dualsense",
            "FINEWINE_DS_PAD_AS": "dualshock4",
            "FINEWINE_DS_RUMBLE_EMULATION": "legacy",
        ])
        // Shown as a DualShock 4, the pad is not also an XInput pad, even from a settings file
        // edited by hand.
        settings.dualSenseXInput = .pad
        XCTAssertNil(dualSense(settings)["FINEWINE_DS_XINPUT"])
        settings.dualSenseAsDualShock4 = false
        XCTAssertEqual(dualSense(settings)["FINEWINE_DS_XINPUT"], "pad")
        // A strength out of range is the effect's own default.
        settings.dualSenseTriggerL2Strength = 12
        XCTAssertEqual(dualSense(settings)["FINEWINE_DS_TRIGGER_L2"], "resist")
    }

    func testDualSenseReplaceOnlyForATriggerThatHasAnEffect() {
        var settings = PrefixSettings()
        settings.dualSenseTriggerReplace = true
        XCTAssertEqual(dualSense(settings), [:], "no effect, nothing to replace with")
        settings.dualSenseTriggerR2 = .recoil
        XCTAssertEqual(dualSense(settings), ["FINEWINE_DS_TRIGGER_R2": "recoil", "FINEWINE_DS_TRIGGER_R2_REPLACE": "on"])
        settings.dualSenseTriggerL2 = .slope
        settings.dualSenseTriggerL2Strength = 3
        XCTAssertEqual(dualSense(settings)["FINEWINE_DS_TRIGGER_L2_REPLACE"], "on")
        XCTAssertEqual(dualSense(settings)["FINEWINE_DS_TRIGGER_L2"], "slope@3")
    }

    func testDualSenseImprovedRumbleOffIsLegacy() {
        var settings = PrefixSettings()
        settings.dualSenseImprovedRumble = false
        XCTAssertEqual(dualSense(settings), ["FINEWINE_DS_RUMBLE_EMULATION": "legacy"])
    }

    func testDualSenseNeedsItsCapability() {
        var settings = PrefixSettings()
        settings.dualSenseBluetoothAsWired = true
        settings.dualSenseTriggerR2 = .vibrate
        settings.dualSenseImprovedRumble = false
        XCTAssertEqual(dualSense(settings, supporting: Set(RuntimeCapability.allCases).subtracting([.dualSense])), [:])
        XCTAssertEqual(dualSense(settings, supporting: [.dualSense]).count, 3)
    }

    func testDualSenseDecodesFromOldSettings() throws {
        let old = Data(#"{"windowsVersion":"win10","rawMouse":true}"#.utf8)
        let decoded = try JSONDecoder().decode(PrefixSettings.self, from: old)
        XCTAssertEqual(dualSense(decoded), [:])
        XCTAssertTrue(decoded.dualSenseImprovedRumble)
        // An unknown choice from a newer FineWine is off.
        let newer = Data(#"{"dualSenseXInput":"hidden","dualSenseTriggerR2":"laser","dualSenseTriggerR2Strength":4}"#.utf8)
        let fromNewer = try JSONDecoder().decode(PrefixSettings.self, from: newer)
        XCTAssertEqual(fromNewer.dualSenseXInput, .off)
        XCTAssertEqual(fromNewer.dualSenseTriggerR2, .off)
        var changed = PrefixSettings()
        changed.dualSenseXInput = .pad
        changed.dualSenseTriggerL2 = .rumble
        changed.dualSenseTriggerL2Strength = 8
        changed.dualSenseTriggerReplace = true
        changed.dualSenseImprovedRumble = false
        XCTAssertEqual(try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(changed)), changed)
    }

    func testDualSenseVariablesAreRefusedForOneProgram() {
        XCTAssertTrue(EnvironmentVariable.isPrefixOnly("FINEWINE_DS_XINPUT"))
        XCTAssertTrue(EnvironmentVariable.isPrefixOnly("finewine_ds_motor_power"))
        XCTAssertFalse(EnvironmentVariable.isPrefixOnly("FINEWINE_DLSS"))
        // the Vulkan driver, by its whole name: every process of a prefix uses the same one
        XCTAssertTrue(EnvironmentVariable.isPrefixOnly("FINEWINE_VULKAN_DRIVER"))
        XCTAssertTrue(EnvironmentVariable.isPrefixOnly("FINEWINE_VULKAN_DRIVER_PATH"))
        XCTAssertFalse(EnvironmentVariable.isPrefixOnly("FINEWINE_VULKAN_DRIVERS"))
        XCTAssertFalse(EnvironmentVariable.isPrefixOnly("FINEWINE_VULKAN"))
        let vulkan = EnvironmentVariable.perProgramProblems([EnvironmentVariable(name: "FINEWINE_VULKAN_DRIVER", value: "moltenvk")])
        XCTAssertEqual(vulkan, [tr("validation.env_prefix_only_vulkan", "FINEWINE_VULKAN_DRIVER")], "its own reason")
        let problems = EnvironmentVariable.perProgramProblems([
            EnvironmentVariable(name: "FINEWINE_DS_MOTOR_POWER", value: "full"),
            EnvironmentVariable(name: "DXVK_HUD", value: "1"),
            EnvironmentVariable(name: "FINEWINE_DS_MOTOR_POWER", value: "full"),
        ])
        XCTAssertEqual(problems.count, 1)
        XCTAssertTrue(problems[0].contains("FINEWINE_DS_MOTOR_POWER"))
        // The prefix's own variables may set them (custom ones such as FINEWINE_DS_MOTOR_POWER).
        var settings = PrefixSettings()
        settings.environment = [EnvironmentVariable(name: "FINEWINE_DS_MOTOR_POWER", value: "full")]
        XCTAssertTrue(settings.validationProblems().isEmpty)
        XCTAssertEqual(dualSense(settings)["FINEWINE_DS_MOTOR_POWER"], "full")
    }
}
