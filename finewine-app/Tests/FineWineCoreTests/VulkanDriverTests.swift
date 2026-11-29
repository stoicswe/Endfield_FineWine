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
}
