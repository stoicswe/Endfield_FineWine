import Foundation

/// The Vulkan driver and the Direct3D 12 backend the programs of a prefix are started with,
/// and why. This is the one place that decides it; the environment, the DLL search path, the
/// launch log and the configuration screen all go by its answer.
///
/// The rules. KosmicKrisp is used only when it is asked for, the runtime has it (its entry in
/// `runtime.json` and the driver's file) and the Mac runs macOS 26 or later; in every other
/// case MoltenVK is. vkd3d-proton is used only when the prefix asks for it, the driver in use
/// is KosmicKrisp and the runtime has it; in every other case Wine's vkd3d is. So vkd3d-proton
/// is never paired with MoltenVK, on which it cannot create a device.
///
/// Who asks, the last one winning: the prefix's setting; a game that stays on MoltenVK
/// (`GameFixes.moltenVKOnlyGame`), which overrides the setting; and a `FINEWINE_VULKAN_DRIVER`
/// variable of the user's (the prefix's list or a program's), which overrides both, as the
/// user's variables do everywhere.
public struct VulkanChoice: Equatable, Sendable {
    /// Why KosmicKrisp cannot be used.
    public enum Unavailable: Equatable, Sendable {
        /// The runtime has no KosmicKrisp entry, or the driver's file is missing.
        case runtimeLacksIt
        /// The Mac runs a macOS older than 26.
        case macOSTooOld
    }

    /// Where the driver in use comes from.
    public enum DriverReason: Equatable, Sendable {
        /// The prefix's setting, as it is.
        case setting
        /// The user's own `FINEWINE_VULKAN_DRIVER`, which named this driver.
        case userVariable
        /// The setting says KosmicKrisp, and a game in the prefix stays on MoltenVK.
        case pinnedGame(String)
        /// KosmicKrisp was asked for (by the setting or the user's variable) and cannot be used.
        case unavailable(Unavailable)
    }

    /// Where the Direct3D 12 backend in use comes from.
    public enum BackendReason: Equatable, Sendable {
        case setting
        /// The setting says vkd3d-proton, and the Vulkan driver in use is MoltenVK.
        case needsKosmicKrisp
        /// The setting says vkd3d-proton, and the runtime has no vkd3d-proton.
        case runtimeLacksIt
    }

    public var driver: VulkanDriver
    public var driverReason: DriverReason
    public var direct3D12: Direct3D12Backend
    public var direct3D12Reason: BackendReason

    /// - Parameters:
    ///   - macOSMajorVersion: the Mac's macOS (26 for macOS 26).
    ///   - pinnedGame: the name of a game in the prefix that stays on MoltenVK, if there is one.
    ///   - userVariable: the value of the user's own `FINEWINE_VULKAN_DRIVER`, if they set one.
    public init(settings: PrefixSettings, runtime: WineRuntime, macOSMajorVersion: Int,
                pinnedGame: String? = nil, userVariable: String? = nil) {
        let unavailable = runtime.unavailability(of: .kosmickrisp, macOSMajorVersion: macOSMajorVersion)
        if let userVariable {
            // The runtime takes exactly "kosmickrisp" for KosmicKrisp and anything else for
            // MoltenVK. It also falls back to MoltenVK by itself where KosmicKrisp cannot load.
            if userVariable != VulkanDriver.kosmickrisp.rawValue {
                (driver, driverReason) = (.moltenvk, .userVariable)
            } else if let unavailable {
                (driver, driverReason) = (.moltenvk, .unavailable(unavailable))
            } else {
                (driver, driverReason) = (.kosmickrisp, .userVariable)
            }
        } else if settings.vulkanDriver == .kosmickrisp {
            if let pinnedGame {
                (driver, driverReason) = (.moltenvk, .pinnedGame(pinnedGame))
            } else if let unavailable {
                (driver, driverReason) = (.moltenvk, .unavailable(unavailable))
            } else {
                (driver, driverReason) = (.kosmickrisp, .setting)
            }
        } else {
            (driver, driverReason) = (.moltenvk, .setting)
        }

        if settings.direct3D12Backend == .vkd3dProton {
            if driver != .kosmickrisp {
                (direct3D12, direct3D12Reason) = (.vkd3d, .needsKosmicKrisp)
            } else if !runtime.offers(.vkd3dProton) {
                (direct3D12, direct3D12Reason) = (.vkd3d, .runtimeLacksIt)
            } else {
                (direct3D12, direct3D12Reason) = (.vkd3dProton, .setting)
            }
        } else {
            (direct3D12, direct3D12Reason) = (.vkd3d, .setting)
        }
    }

    /// The lines for the top of a program's log: what was chosen, and why a choice was not
    /// followed. In English, like the rest of a log.
    public var notes: [String] {
        let driverName = driver == .kosmickrisp ? "KosmicKrisp" : "MoltenVK"
        let backendName = direct3D12 == .vkd3dProton ? "vkd3d-proton" : "Wine's vkd3d"
        var notes = ["FineWine: Vulkan driver: \(driverName). Direct3D 12: \(backendName)."]
        switch driverReason {
        case .setting:
            break
        case .userVariable:
            notes.append("FineWine: the Vulkan driver is set by \(PrefixSettings.vulkanDriverVariable) in the prefix's or the program's own variables, not by the prefix's setting.")
        case .pinnedGame(let game):
            notes.append("FineWine: the prefix asks for KosmicKrisp, but \(game) stays on MoltenVK, and every program of a prefix uses the same driver; MoltenVK is used.")
        case .unavailable(.runtimeLacksIt):
            notes.append("FineWine: KosmicKrisp is asked for, but this runtime does not have it; MoltenVK is used.")
        case .unavailable(.macOSTooOld):
            notes.append("FineWine: KosmicKrisp is asked for, but it needs macOS \(VulkanDriver.kosmicKrispMinimumMacOS) or later; MoltenVK is used.")
        }
        switch direct3D12Reason {
        case .setting:
            break
        case .needsKosmicKrisp:
            notes.append("FineWine: the prefix asks for vkd3d-proton, which only works with KosmicKrisp as the Vulkan driver; Wine's vkd3d is used.")
        case .runtimeLacksIt:
            notes.append("FineWine: the prefix asks for vkd3d-proton, but this runtime does not have it; Wine's vkd3d is used.")
        }
        if driver == .kosmickrisp {
            notes.append("FineWine: with KosmicKrisp, DLSS through MetalFX, MetalFX upscaling, FineWine's ray tracing and the NVIDIA GPU report do not apply to Vulkan and Direct3D 12 programs yet. Direct3D 10 and 11 through DXMT are not affected.")
        }
        return notes
    }
}
