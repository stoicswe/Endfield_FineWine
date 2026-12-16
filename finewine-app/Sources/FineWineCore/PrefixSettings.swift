import Foundation

/// The Windows version a prefix reports. The raw value is the name Wine itself uses
/// (`winecfg /v <name>`, `HKCU\Software\Wine\Version`).
public enum WindowsVersion: String, Codable, CaseIterable, Sendable {
    case win11, win10, win81, win8, win7, vista, winxp64, winxp

    /// The build number Wine itself reports for this version (dlls/ntdll/version.c).
    public var wineBuild: String {
        switch self {
        case .win11: return "22000"
        case .win10: return "19045"
        case .win81: return "9600"
        case .win8: return "9200"
        case .win7: return "7601"
        case .vista: return "6002"
        case .winxp64: return "3790"
        case .winxp: return "2600"
        }
    }

    /// The build reported when the prefix gives none: Windows 11 as 24H2 (26100), the version
    /// current Windows PCs run and games and their anti-cheat expect (Arknights: Endfield's
    /// does); Wine's own 22000 is the first Windows 11. Every other version keeps Wine's.
    public var defaultBuild: String? {
        self == .win11 ? "26100" : nil
    }

    public var displayName: String {
        switch self {
        case .win11: return "Windows 11"
        case .win10: return "Windows 10"
        case .win81: return "Windows 8.1"
        case .win8: return "Windows 8"
        case .win7: return "Windows 7"
        case .vista: return "Windows Vista"
        case .winxp64: return "Windows XP (64-bit)"
        case .winxp: return "Windows XP"
        }
    }
}

public enum GraphicsBackend: String, Codable, CaseIterable, Sendable {
    /// Direct3D 10/11 on Metal.
    case dxmt
    /// Direct3D on Vulkan, through MoltenVK.
    case dxvk
    /// Wine's own Direct3D (OpenGL/Vulkan); needs nothing from the runtime.
    case wined3d

    public var displayName: String {
        switch self {
        case .dxmt: return tr("backend.dxmt")
        case .dxvk: return tr("backend.dxvk")
        case .wined3d: return tr("backend.wined3d")
        }
    }

    /// What the choice covers, for showing under the picker. Direct3D 12 and Vulkan are not
    /// part of it: a FineWine runtime always provides both, through the prefix's Vulkan driver
    /// (`VulkanDriver`).
    public static var scopeNote: String { tr("backend.scope_note") }
}

/// What draws Direct3D 9 and older: Wine's own Direct3D on OpenGL, DXVK on Vulkan (and Metal
/// through MoltenVK), or mtld3d, which translates Direct3D 9 to Metal itself. The last two come
/// with the runtime: `runtimeKey` is their entry in `runtime.json`'s graphics list, and a
/// runtime without it leaves Direct3D 9 to WineD3D.
public enum Direct3D9Backend: String, Codable, CaseIterable, Sendable {
    /// WineD3D on Apple's OpenGL; needs nothing from the runtime.
    case wined3d
    /// DXVK's Direct3D 9 on the runtime's MoltenVK (scripts/build-dxvk.sh).
    case dxvk
    /// mtld3d, Direct3D 9 straight to Metal (scripts/build-mtld3d.sh).
    case mtld3d

    public var displayName: String {
        switch self {
        case .wined3d: return tr("d3d9backend.wined3d")
        case .dxvk: return tr("d3d9backend.dxvk")
        case .mtld3d: return tr("d3d9backend.mtld3d")
        }
    }

    /// What the choice does, for showing under the picker.
    public var summary: String {
        switch self {
        case .wined3d: return tr("d3d9backend.wined3d_desc")
        case .dxvk: return tr("d3d9backend.dxvk_desc")
        case .mtld3d: return tr("d3d9backend.mtld3d_desc")
        }
    }

    /// The runtime's graphics entry this needs; nil for WineD3D, which every Wine has.
    public var runtimeKey: String? {
        switch self {
        case .wined3d: return nil
        case .dxvk: return WineRuntime.direct3D9OnVulkanKey
        case .mtld3d: return WineRuntime.direct3D9OnMetalKey
        }
    }
}

/// What carries out Vulkan for a prefix's programs, and with it Direct3D 12, which runs on
/// Vulkan. MoltenVK is what every FineWine runtime has, and what a prefix uses when the setting
/// is missing, as in every prefix made before KosmicKrisp became the default; new prefixes on
/// macOS 26+ with a runtime that has KosmicKrisp store KosmicKrisp (`PrefixService.createPrefix`).
/// KosmicKrisp is Mesa's
/// Vulkan driver on Metal: it has Vulkan features MoltenVK lacks (vkd3d-proton needs them), it
/// needs macOS 26 or later, and the runtime must have it (`WineRuntime.kosmicKrispKey`). The raw
/// value is what the runtime reads in `FINEWINE_VULKAN_DRIVER` (runtime patch 0095).
public enum VulkanDriver: String, Codable, CaseIterable, Sendable {
    case moltenvk
    case kosmickrisp

    public var displayName: String {
        switch self {
        case .moltenvk: return tr("vulkandriver.moltenvk")
        case .kosmickrisp: return tr("vulkandriver.kosmickrisp")
        }
    }

    /// What the choice does, for showing under the picker.
    public var summary: String {
        switch self {
        case .moltenvk: return tr("vulkandriver.moltenvk_desc")
        case .kosmickrisp: return tr("vulkandriver.kosmickrisp_desc")
        }
    }

    /// The first macOS KosmicKrisp runs on. The runtime itself runs on older ones.
    public static let kosmicKrispMinimumMacOS = 26
}

/// What draws Direct3D 12: Wine's own vkd3d, or vkd3d-proton, which has Shader Model 6.5 and
/// the rest of what newer games ask for. vkd3d-proton only works on KosmicKrisp (on MoltenVK it
/// cannot create a device), so it is only ever used together with that driver, and only by
/// 64-bit programs: 32-bit ones keep Wine's vkd3d.
public enum Direct3D12Backend: String, Codable, CaseIterable, Sendable {
    case vkd3d
    case vkd3dProton = "vkd3d-proton"

    public var displayName: String {
        switch self {
        case .vkd3d: return tr("d3d12backend.vkd3d")
        case .vkd3dProton: return tr("d3d12backend.vkd3d_proton")
        }
    }

    /// What the choice does, for showing under the picker.
    public var summary: String {
        switch self {
        case .vkd3d: return tr("d3d12backend.vkd3d_desc")
        case .vkd3dProton: return tr("d3d12backend.vkd3d_proton_desc")
        }
    }
}

/// The language Windows programs that are not Unicode are run in: Windows' "Language for
/// non-Unicode programs". It picks the ANSI code page their text goes through (932 Shift-JIS,
/// 936 GBK, 949 for Korean, 950 Big5) and the region formats; Wine's own interface keeps the
/// Mac's language. Unicode programs, most games among them, show every language either way:
/// the runtime has fonts for Chinese, Japanese and Korean whatever this says.
public enum NonUnicodeLanguage: String, Codable, CaseIterable, Sendable {
    /// What the Mac's language and region give (Wine's own choice).
    case automatic
    case english
    case japanese
    case chineseSimplified
    case chineseTraditional
    case korean

    public var displayName: String {
        switch self {
        case .automatic: return tr("nonunicode.automatic")
        case .english: return tr("nonunicode.english")
        // Each language in its own name, as Windows and macOS list them.
        case .japanese: return "日本語"
        case .chineseSimplified: return "简体中文"
        case .chineseTraditional: return "繁體中文"
        case .korean: return "한국어"
        }
    }

    /// The Mac locale Wine takes the code page from (`LC_CTYPE`); nil leaves Wine's own choice.
    public var unixLocale: String? {
        switch self {
        case .automatic: return nil
        case .english: return "en_US.UTF-8"
        case .japanese: return "ja_JP.UTF-8"
        case .chineseSimplified: return "zh_CN.UTF-8"
        case .chineseTraditional: return "zh_TW.UTF-8"
        case .korean: return "ko_KR.UTF-8"
        }
    }

    /// The ANSI code page programs get with this choice; nil for automatic.
    public var codePage: Int? {
        switch self {
        case .automatic: return nil
        case .english: return 1252
        case .japanese: return 932
        case .chineseSimplified: return 936
        case .chineseTraditional: return 950
        case .korean: return 949
        }
    }
}

/// What games that use XInput get of a DualSense (runtime patches 0084-0088, `FINEWINE_DS_XINPUT`).
public enum DualSenseXInputMode: String, Codable, CaseIterable, Sendable {
    /// Nothing: XInput games do not see the pad (Wine's own behaviour).
    case off
    /// Only the game's vibration reaches the pad.
    case rumble
    /// The pad as an XInput controller.
    case pad

    public var displayName: String { tr("ds_xinput.\(rawValue)") }
}

/// An effect a DualSense's adaptive trigger plays for games that set none of their own
/// (`FINEWINE_DS_TRIGGER_R2`, `FINEWINE_DS_TRIGGER_L2`).
public enum DualSenseTriggerEffect: String, Codable, CaseIterable, Sendable {
    case off, resist, weapon, slope, vibrate, rumble, recoil

    public var displayName: String { tr("ds_trigger.\(rawValue)") }
}

/// How Windows synchronisation objects (events, mutexes, semaphores) are implemented.
/// How a program's full-screen window is presented on the Mac.
public enum FullScreenMode: String, Codable, CaseIterable, Sendable {
    /// A full-screen Space of its own, as a Mac game has: the menu bar appears at the top
    /// edge, swiping goes back to the desktop, notifications show over the game.
    case space
    /// An ordinary window that covers the screen; the menu bar and Dock hide until the pointer
    /// reaches the edge. The game stays on the desktop it was started on.
    case borderless
    /// Wine's own way: the window is raised above the menu bar and the Dock, which never appear.
    case exclusive

    public var displayName: String {
        switch self {
        case .space: return tr("fullscreen.space")
        case .borderless: return tr("fullscreen.borderless")
        case .exclusive: return tr("fullscreen.exclusive")
        }
    }
}

public enum SyncMode: String, Codable, CaseIterable, Sendable {
    /// Every wait goes through the Wine server.
    case standard
    /// MSync: waits are handled in the program's own process with Mach semaphores, which is
    /// much faster for games. It is the macOS counterpart of ESync and FSync on Linux, neither
    /// of which exists for macOS in this generation of Wine.
    case msync

    public var displayName: String {
        switch self {
        case .standard: return tr("sync.standard")
        case .msync: return tr("sync.msync")
        }
    }

    /// Reads a stored value. Prefixes saved when ESync was still offered fall back to the
    /// Wine server, since no runtime provides ESync.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SyncMode(rawValue: raw) ?? .standard
    }
}

/// How Wine should load one DLL. The raw value is what goes in the registry.
public enum DLLLoadOrder: String, Codable, CaseIterable, Sendable {
    case nativeThenBuiltin = "native,builtin"
    case builtinThenNative = "builtin,native"
    case native
    case builtin
    case disabled = ""

    public var displayName: String {
        switch self {
        case .nativeThenBuiltin: return tr("dll_order.native_builtin")
        case .builtinThenNative: return tr("dll_order.builtin_native")
        case .native: return tr("dll_order.native")
        case .builtin: return tr("dll_order.builtin")
        case .disabled: return tr("dll_order.disabled")
        }
    }

    /// The short form `WINEDLLOVERRIDES` uses.
    public var environmentCode: String {
        switch self {
        case .nativeThenBuiltin: return "n,b"
        case .builtinThenNative: return "b,n"
        case .native: return "n"
        case .builtin: return "b"
        case .disabled: return ""
        }
    }
}

public struct DLLOverride: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The DLL's name without `.dll`, as winecfg stores it (`d3d11`). Programs keep their
    /// extension (`winemenubuilder.exe`).
    public var name: String
    public var order: DLLLoadOrder

    public init(id: UUID = UUID(), name: String, order: DLLLoadOrder) {
        self.id = id
        self.name = name
        self.order = order
    }

    /// Lower-cased, trimmed, and without a `.dll` suffix.
    public static func normalizedName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.hasSuffix(".dll") { name.removeLast(4) }
        return name
    }
}

public struct EnvironmentVariable: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var value: String

    public init(id: UUID = UUID(), name: String, value: String) {
        self.id = id
        self.name = name
        self.value = value
    }

    /// A name the shell would accept: letters, digits and underscores, not starting with a digit.
    public static func isValidName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first else { return false }
        let letters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_")
        let rest = letters.union(CharacterSet(charactersIn: "0123456789"))
        return letters.contains(first) && name.unicodeScalars.allSatisfy(rest.contains)
    }

    /// The beginnings of names that are only set for a whole prefix, never for one program.
    /// The DualSense settings (`FINEWINE_DS_*`) are read in two processes, the controller
    /// driver (winebus, in winedevice.exe) and the game (winecoreaudio), which must agree.
    public static let prefixOnlyPrefixes = ["FINEWINE_DS_"]

    /// Whole names that are only set for a whole prefix. The Vulkan driver
    /// (`FINEWINE_VULKAN_DRIVER`, and the test-only library path that goes with it) must be the
    /// same for every process of a prefix: its server keeps the GPU ids the first process found
    /// with its driver, and a program on the other driver does not fit them.
    public static let prefixOnlyNames = [PrefixSettings.vulkanDriverVariable, PrefixSettings.vulkanDriverVariable + "_PATH"]

    /// Whether `name` may only be set for the whole prefix (see `prefixOnlyPrefixes` and
    /// `prefixOnlyNames`).
    public static func isPrefixOnly(_ name: String) -> Bool {
        let upper = name.uppercased()
        return prefixOnlyNames.contains(upper) || prefixOnlyPrefixes.contains { upper.hasPrefix($0) }
    }

    /// Why the variables of one program cannot be kept as they are: a name that is only set
    /// for the whole prefix. Empty when nothing is wrong.
    public static func perProgramProblems(_ variables: [EnvironmentVariable]) -> [String] {
        var seen = Set<String>()
        return variables.compactMap { variable in
            guard isPrefixOnly(variable.name), seen.insert(variable.name).inserted else { return nil }
            let reason = prefixOnlyNames.contains(variable.name.uppercased())
                ? "validation.env_prefix_only_vulkan" : "validation.env_prefix_only"
            return tr(reason, variable.name)
        }
    }
}

public struct VirtualDesktop: Codable, Equatable, Sendable {
    public var width: Int
    public var height: Int
    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// Everything a user can configure about a prefix. Settings are stored in the prefix's metadata
/// and turned into registry edits and environment variables when they are applied.
public struct PrefixSettings: Codable, Equatable, Sendable {
    public var windowsVersion: WindowsVersion = .win11
    /// Overrides the build number Windows reports (e.g. `26100`); empty reports the version's
    /// default (`effectiveWindowsBuild`).
    public var windowsBuild: String = ""
    public var graphicsBackend: GraphicsBackend = .dxmt
    /// MSync by default: Windows events, mutexes and semaphores are Mach semaphores inside the
    /// program instead of requests to Wine's server, which measured 4 to 23 times faster
    /// (docs/project-information/22-performance.md).
    public var syncMode: SyncMode = .msync
    public var dllOverrides: [DLLOverride] = []
    public var environment: [EnvironmentVariable] = []
    /// High-resolution mode: programs render at the display's real pixel resolution instead of
    /// being drawn at half size and scaled up. On by default.
    public var retinaMode: Bool = true
    /// Pick the DPI from the display, so that text and controls stay the size macOS shows them
    /// at while high-resolution mode gives them the display's full sharpness. On by default.
    public var automaticDPI: Bool = true
    /// Screen DPI used when `automaticDPI` is off; 96 is 100% scaling.
    public var dpi: Int = 96
    /// Run programs inside one desktop window of this size instead of separate Mac windows.
    public var virtualDesktop: VirtualDesktop?
    public var leftOptionIsAlt: Bool = true
    public var rightOptionIsAlt: Bool = true
    /// Show Metal's performance overlay.
    public var metalHUD: Bool = false
    /// Hide the "running under a hypervisor" CPU flag from x64 programs (a FEX setting). FEX
    /// sets the flag to announce itself as an emulator; the Mac is not a virtual machine, and
    /// games that refuse to run in one ("cannot run under a Virtual Machine") refuse here too.
    /// On by default, by the user's decision (2026-11-15).
    public var hideHypervisor: Bool = true
    /// Back a program's memory with a shared file of zeroes instead of anonymous memory
    /// (runtime patch 0036, `FINEWINE_ZERO_PAGES`). macOS charges a program for every page it
    /// reads, even one it never wrote; a game that reads through its own memory (anti-cheat
    /// does) then pays for everything it has set aside and not used. With this on such reads
    /// cost nothing; the first write to a page is about a microsecond slower. On by default
    /// since v2.1; can be turned off if a program misbehaves.
    public var zeroPages: Bool = true
    /// Have the x64 emulator keep its per-thread record of translated code in a compact form
    /// (fex patch 0008, `FEX_COMPACTBLOCKRECORDS`). The usual record costs about 60 bytes for
    /// each piece of translated code each thread has run, gigabytes in a large game with many
    /// threads. On by default since v2.1; can be turned off if a game stutters more or misbehaves.
    public var compactBlockRecords: Bool = true
    /// Have the x64 emulator check, before running translated code, that the code it came from
    /// has not been rewritten (`FEX_SMCCHECKS=full`). Off, it notices rewrites by write-protecting
    /// the pages it translated, which a protector that decrypts or patches game code as it runs
    /// can slip past. Slower; for games that crash or exit silently soon after starting.
    public var checkRewrittenCode: Bool = false
    /// Have the x64 emulator translate one block of code at a time instead of joining blocks
    /// that follow each other (`FEX_MULTIBLOCK=0`). Slower; for games whose protection jumps into
    /// the middle of code.
    public var translateSingleBlocks: Bool = false
    /// Call the callbacks an anti-cheat (ACE) kernel driver registers, as Windows does (runtime
    /// patch 0150; off sets `FINEWINE_ACE_CALLBACKS=0`). ACE-CORE in Arknights: Endfield needs
    /// them; they do nothing unless a driver registers some. Off gives upstream Wine's behaviour
    /// (registered, never called), for a game whose anti-cheat does worse with them.
    public var aceKernelCallbacks: Bool = true
    /// Keep the GPU code of the pipelines KosmicKrisp builds in an archive in the prefix
    /// (KosmicKrisp patch 0036, `FW_KK_PIPELINE_ARCHIVE_DIR`), so that the next start finds it
    /// there instead of having Metal compile it again. Beside Metal's own cache, which is shared
    /// and limited. Only programs on KosmicKrisp use it. Cleared with the prefix's shader caches.
    public var metalPipelineArchive: Bool = true
    /// Fit shader compilation to this Mac: Metal may use as many compiler threads as it can
    /// (`FW_KK_MAX_CONCURRENT_COMPILATION`, KosmicKrisp), and Unreal Engine games compile their
    /// pipelines ahead of time with one thread per performance core
    /// (`r.pso.PrecompileThreadPoolSize` in the game's Engine.ini).
    public var tuneShaderCompilation: Bool = true
    /// Have Unreal Engine games skip their up-front shader setup ("compiling shaders",
    /// `r.ShaderPipelineCache.Enabled=0` in the game's Engine.ini): they start sooner, and
    /// build each pipeline when it is first needed instead, which stutters while playing.
    public var skipUnrealShaderSetup: Bool = false
    /// Let games that offer NVIDIA DLSS use Apple's MetalFX instead: super resolution as
    /// MetalFX upscaling, frame generation as MetalFX frame interpolation. Direct3D 10 and 11
    /// games get it from DXMT; Direct3D 12 and Vulkan games from the runtime's MoltenVK. FSR
    /// needs nothing: it is the game's own shader code and runs as it is.
    public var dlssThroughMetalFX: Bool = true
    /// Report the GPU to Windows programs as an NVIDIA GeForce RTX 5080: its name and its PCI
    /// ids. The memory stays what it is. Games only offer DLSS on an NVIDIA adapter, so they
    /// need this to show the option; it is off by default because it is not the truth.
    public var reportNvidiaGPU: Bool = false
    /// Let NVIDIA's Streamline load FineWine's own nvngx.dll (the DLSS-to-MetalFX shim), which
    /// is not signed by NVIDIA. Some games (Control Resonant and other Streamline titles) reach
    /// DLSS through Streamline's NGX loader, which only loads a signed nvngx.dll. The runtime
    /// signs the shim at build time with a throwaway key; with this on, that signature is seen
    /// in this prefix, for C:\windows\system32\nvngx.dll only, and checked like any other
    /// (a changed file fails). Off, the shim looks unsigned, as before. Other files are never
    /// affected. Off by default; needs `dlssThroughMetalFX` to do anything.
    public var trustFineWineNVNGX: Bool = false
    /// What draws Direct3D 9 and older (see `Direct3D9Backend`); LaunchPlan puts DXVK's or
    /// mtld3d's `d3d9.dll` in place when the runtime has it. WineD3D by default: the other two
    /// have been tried with few games.
    public var direct3D9Backend: Direct3D9Backend = .wined3d {
        didSet { legacyDirect3DOnVulkan = direct3D9Backend == .dxvk }
    }
    /// The setting `direct3D9Backend` replaced ("Direct3D 9 and older on Vulkan"), kept equal to
    /// `direct3D9Backend == .dxvk` and still written: an older FineWine reading a newer file then
    /// keeps DXVK where it was chosen (and, as it re-saves only the keys it knows, writes this
    /// one back, which is how the choice survives it). mtld3d reads as off there: WineD3D.
    public private(set) var legacyDirect3DOnVulkan: Bool = false
    /// The Vulkan driver the prefix asks for (see `VulkanDriver`). What a program is started
    /// with is decided in one place, `VulkanChoice`: KosmicKrisp only where it can run.
    /// MoltenVK when the setting is missing, as in every prefix made before KosmicKrisp became
    /// the default; new prefixes on macOS 26+ with a runtime that has KosmicKrisp store
    /// KosmicKrisp (`PrefixService.createPrefix`).
    public var vulkanDriver: VulkanDriver = .moltenvk
    /// What draws Direct3D 12 (see `Direct3D12Backend`). vkd3d-proton is used only while the
    /// Vulkan driver in use is KosmicKrisp (`VulkanChoice`). Wine's vkd3d when the setting is
    /// missing, as in every prefix made before KosmicKrisp became the default; new prefixes on
    /// macOS 26+ with a runtime that has KosmicKrisp and vkd3d-proton store vkd3d-proton
    /// (`PrefixService.createPrefix`).
    public var direct3D12Backend: Direct3D12Backend = .vkd3d

    /// How full-screen windows are presented. A Space of their own by default, so that a game
    /// behaves like a Mac game.
    public var fullScreenMode: FullScreenMode = .space
    /// Run programs that use Direct3D, Vulkan or OpenGL with the loader macOS treats as a game,
    /// so that Game Mode turns on when one is full screen.
    public var gameMode: Bool = true
    /// Start HoYoverse's games and launcher through the runtime's stand-in for the Steam
    /// client, as they are started on Linux. See `SteamStandIn`.
    public var steamForHoYoverse: Bool = true
    /// Give windows that have no Mac title bar (launchers, games in a window) a Mac window's
    /// round corners.
    public var roundedWindows: Bool = true
    /// Upscale a picture that is smaller than its window to the window's display pixels with
    /// MetalFX, instead of leaving the stretch to the window server: Direct3D 10 and 11
    /// through DXMT, Vulkan and Direct3D 12 through MoltenVK. This is how upscaling starts;
    /// it can be switched while a program runs (the program's View menu, FineWine's menu).
    public var metalFXUpscaling: Bool = true
    /// Make programs see a smaller screen, `renderScale` percent of the real one in each
    /// direction, and upscale what they draw with MetalFX. Only used while
    /// `metalFXUpscaling` is off: the two are different ways to the same end, one following
    /// the resolution a game is set to and one setting it from outside.
    public var renderSizeEnabled: Bool = false
    /// The render size in percent, 50 to 95.
    public var renderScale: Int = 75
    public static let renderScaleRange = 50...95
    /// The render size as it is used: nil when it is not in effect.
    public var effectiveRenderScale: Int? {
        guard !metalFXUpscaling, renderSizeEnabled else { return nil }
        return min(max(renderScale, Self.renderScaleRange.lowerBound), Self.renderScaleRange.upperBound)
    }
    /// Whether upscaling is on when a program starts.
    public var upscalesAtStart: Bool { metalFXUpscaling || effectiveRenderScale != nil }
    /// Draw programs' icons in the Dock (and their shortcut apps' icons) as Mac app icons: a
    /// rounded square on Apple's icon grid. See `MacIconStyle`. On by default.
    public var macStyleIcons: Bool = true
    /// Show the Mac's own open and save panels when a program asks for a file or a folder,
    /// in place of Wine's file dialog (runtime patch 0056): the Finder's sidebar, drives,
    /// iCloud and search, and no drive Z: to find one's way through. A dialog a program has
    /// put controls of its own into stays Wine's. On by default.
    public var macFileDialogs: Bool = true
    /// Show a program's message boxes as Mac alerts, with the Mac's buttons, icon and Return
    /// and Escape keys (runtime patch 0103). A message box with a Help button or an icon of
    /// the program's own stays Wine's. On by default.
    public var macMessageBoxes: Bool = true
    /// Show a program's pop-up menus (right-click menus, tray icon menus) as Mac menus
    /// (runtime patch 0107). A menu a program draws itself stays Wine's. On by default.
    public var macMenus: Bool = true
    /// Put a window's menu bar in the Mac's menu bar while the window is in front, instead of
    /// inside the window (runtime patch 0107). Windows are then shorter by the bar's height.
    /// Needs `macMenus`. On by default.
    public var macMenuBar: Bool = true
    /// Show a program's taskbar progress and overlay icon on its Dock icon, and its notification
    /// area balloon messages as macOS notifications (runtime patch 0108). On by default.
    public var macDockAndNotifications: Bool = true
    /// Show the Mac's colour and font panels when a program asks for a colour or a font
    /// (runtime patch 0109). A dialog a program has customised stays Wine's. On by default.
    public var macColorFontPanels: Bool = true
    /// Show push buttons, check boxes, radio buttons, progress bars and sliders as live AppKit
    /// controls placed over the Windows ones, with the Mac's animations (runtime patch 0110).
    /// Experimental: off by default. Clicks and keys still go to the Windows controls.
    public var liveMacControls: Bool = false
    /// Show Wine's own progress windows (wineboot's "the configuration is being updated", file
    /// copies, the Mono and Gecko downloads) as Mac panels (runtime patches 0130-0133). On by
    /// default.
    public var macProgressPanels: Bool = true
    /// Set Wine's own dialogs and programs (winecfg, the registry editor…) in the Mac's system
    /// font at the Mac's size; other programs keep their fonts (runtime patch 0137). On by default.
    public var macSystemFont: Bool = true
    /// Which round of "native by default" the settings above were brought up to. Wine's own
    /// interface uses the Mac's components by default (user decision 2026-12-07): a prefix saved
    /// before that gets every one of them turned on once, whatever it had; after that the
    /// troubleshooting switches are the user's again.
    public var nativeMacUIVersion: Int = PrefixSettings.currentNativeMacUIVersion
    public static let currentNativeMacUIVersion = 1
    /// Honkai: Star Rail's first connection is refused and its first signature-catalogue
    /// lookup answered with success, without which it does not start (runtime patch 0057).
    public var starRailWorkarounds: Bool = true
    /// Games known to need one of Proton's compatibility switches get it by themselves
    /// (`GameFixes`, by Steam app id).
    public var gameFixes: Bool = true
    /// Wine is started when the prefix is selected and stays ready for two minutes after its
    /// last program closed, so that Wine itself starts sooner (about 2.5 seconds, measured with
    /// an empty program). Off by default until it has been tried by hand in the app.
    public var startWineAhead: Bool = false
    /// Windows user folders this prefix keeps inside it instead of linking them to the Mac's
    /// (`MacFolderAccess`). Documents is always kept (user decision 2026-12-05): what games
    /// save there stays with the prefix, out of the Mac's own Documents and macOS privacy; an
    /// older prefix is moved over before its next start (`PrefixService.keepDocumentsInPrefix`).
    /// Downloads stays linked unless the user keeps it too.
    public var foldersKeptInPrefix: [ProtectedMacFolder] = [.documents] {
        didSet { foldersKeptInPrefix = Self.alwaysKeepingDocuments(foldersKeptInPrefix) }
    }

    static func alwaysKeepingDocuments(_ folders: [ProtectedMacFolder]) -> [ProtectedMacFolder] {
        folders.contains(.documents) ? folders : [.documents] + folders
    }
    /// Programs do not find Wine's own functions in ntdll, for the ones that refuse to run
    /// on Wine. Off by default: a program that works does not need it.
    public var hideWineExports: Bool = false
    /// Mouse movement reaches a game as raw motion while it has captured the cursor, so that
    /// every movement of a fast mouse counts (runtime patch 0070, `FINEWINE_RAW_MOUSE`). For
    /// shooters; off by default.
    public var rawMouse: Bool = false
    /// Have the x64 emulator work out x87 floating point with 64-bit instead of 80-bit
    /// precision (`FEX_X87REDUCEDPRECISION`): faster for older 32-bit games, with rare
    /// rendering glitches possible. Off by default.
    public var fastX87: Bool = false
    /// Use the audio device's own buffer size when it is longer than Wine's period (runtime
    /// patch 0072), which stops crackling with Bluetooth headphones and some audio
    /// interfaces. On by default; off sets `FINEWINE_AUDIO_DEVICE_PERIOD=0`.
    public var matchAudioDevicePeriod: Bool = true
    /// Put a game's gamma ramp (its brightness) back when it is returned to with Cmd-Tab
    /// (runtime patch 0071). On by default; off sets `FINEWINE_RESTORE_GAMMA=0`.
    public var restoreGamma: Bool = true
    /// While a game is full screen, a Retina display set to a scaled resolution is switched to
    /// a mode it draws without scaling, and back when the game leaves full screen or another
    /// app comes forward (`FINEWINE_NATIVE_DISPLAY_MODE`). Off by default.
    public var nativeDisplayMode: Bool = false
    /// Windows' "Language for non-Unicode programs". See `NonUnicodeLanguage`.
    public var nonUnicodeLanguage: NonUnicodeLanguage = .automatic

    // DualSense controllers (runtime patches 0084-0088, capability `dualSense`). Every
    // default sets nothing. They are read by the controller driver and the game, once per
    // process, so a change applies once the prefix's Wine has stopped.

    /// Show a DualSense on Bluetooth as on a cable, so that games using Sony's own support
    /// find its haptics and triggers (`FINEWINE_DS_BLUETOOTH=wired`). Off by default.
    public var dualSenseBluetoothAsWired: Bool = false
    /// What XInput games get of a DualSense (`FINEWINE_DS_XINPUT`). Nothing by default.
    public var dualSenseXInput: DualSenseXInputMode = .off
    /// The R2 and L2 trigger effects for games that set none (`FINEWINE_DS_TRIGGER_R2`/`_L2`).
    public var dualSenseTriggerR2: DualSenseTriggerEffect = .off
    public var dualSenseTriggerL2: DualSenseTriggerEffect = .off
    /// Their strengths: 0 is the effect's own default, 1 to 8 a strength of its own.
    public var dualSenseTriggerR2Strength: Int = 0
    public var dualSenseTriggerL2Strength: Int = 0
    public static let dualSenseStrengthRange = 0...8
    /// Play the chosen trigger effects in place of the game's own (`FINEWINE_DS_TRIGGER_*_REPLACE`).
    public var dualSenseTriggerReplace: Bool = false
    /// Show a DualSense Edge as a DualSense (`FINEWINE_DS_EDGE=dualsense`). Off by default.
    public var dualSenseEdgeAsDualSense: Bool = false
    /// Show a DualSense as a DualShock 4 (`FINEWINE_DS_PAD_AS=dualshock4`); it overrides
    /// `dualSenseEdgeAsDualSense`, and the XInput choice "pad" is not offered with it.
    public var dualSenseAsDualShock4: Bool = false
    /// A game's old-style rumble sent as the pad's improved rumble. On by default; off sets
    /// `FINEWINE_DS_RUMBLE_EMULATION=legacy`.
    public var dualSenseImprovedRumble: Bool = true

    /// The variable the runtime reads the Vulkan driver from (runtime patch 0095): unset or
    /// `moltenvk` is MoltenVK, `kosmickrisp` is KosmicKrisp. A prefix's or a program's own
    /// variable of this name has the last word (`VulkanChoice`).
    public static let vulkanDriverVariable = "FINEWINE_VULKAN_DRIVER"

    /// The PCI ids reported when `reportNvidiaGPU` is on: NVIDIA, and its GeForce RTX 5080.
    public static let reportedGPUVendorID: UInt16 = 0x10DE
    public static let reportedGPUDeviceID: UInt16 = 0x2C02
    public static let reportedGPUName = "NVIDIA GeForce RTX 5080"
    /// Apple's PCI vendor id, which is what the GPU really is.
    public static let appleGPUVendorID: UInt16 = 0x106B
    /// Give Windows controls macOS colours, fonts and the Mac's accent colour; with a runtime that
    /// has `macControls`, the controls themselves are drawn by AppKit too.
    public var macAppearance: Bool = true
    /// Wine debug channels (`WINEDEBUG`). `-all` is silent and fastest.
    public var debugChannels: String = "-all"
    /// Have NVIDIA's Streamline, the layer games reach DLSS and frame generation through, write
    /// its detailed log: each check it makes for a feature and which one fails. The switch is
    /// Streamline's own (`SL_LOG_LEVEL` and friends), so it works in any game that ships it.
    public var streamlineLog: Bool = false
    /// The log's file name, at the top of the prefix's C: drive.
    public static let streamlineLogName = "streamline.log"
    /// Turns on the logging needed to find out why a game fails, in every layer, written per
    /// launch beside the launch log. Off by default; off changes nothing.
    public var debugLogging: Bool = false
    /// The Wine debug channels used with `debugLogging` while the channel field is still the
    /// default ("-all" or empty): errors and fixmes of every channel, thread names, and which
    /// DLLs load, with the time and process of each line. Not `warn+seh`: Wine writes a line for
    /// every exception raised and every OutputDebugString, which games with anti-cheat and
    /// web-view launchers do all the time, so a long session's log would grow to gigabytes; an
    /// exception that ends a program is reported as an error anyway.
    public static let debugLoggingWineChannels = "+timestamp,+pid,err+all,fixme+all,warn+threadname,+loaddll"

    public init() {}

    // Decoded field by field so a metadata file written by an older FineWine (missing newer
    // fields) still loads, with defaults for whatever it lacks.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PrefixSettings()
        windowsVersion = try c.decodeIfPresent(WindowsVersion.self, forKey: .windowsVersion) ?? d.windowsVersion
        windowsBuild = try c.decodeIfPresent(String.self, forKey: .windowsBuild) ?? d.windowsBuild
        graphicsBackend = try c.decodeIfPresent(GraphicsBackend.self, forKey: .graphicsBackend) ?? d.graphicsBackend
        syncMode = try c.decodeIfPresent(SyncMode.self, forKey: .syncMode) ?? d.syncMode
        dllOverrides = try c.decodeIfPresent([DLLOverride].self, forKey: .dllOverrides) ?? d.dllOverrides
        environment = try c.decodeIfPresent([EnvironmentVariable].self, forKey: .environment) ?? d.environment
        retinaMode = try c.decodeIfPresent(Bool.self, forKey: .retinaMode) ?? d.retinaMode
        dpi = try c.decodeIfPresent(Int.self, forKey: .dpi) ?? d.dpi
        // A prefix saved before automatic scaling existed keeps the DPI its user chose.
        automaticDPI = try c.decodeIfPresent(Bool.self, forKey: .automaticDPI) ?? (c.contains(.dpi) ? false : d.automaticDPI)
        virtualDesktop = try c.decodeIfPresent(VirtualDesktop.self, forKey: .virtualDesktop)
        leftOptionIsAlt = try c.decodeIfPresent(Bool.self, forKey: .leftOptionIsAlt) ?? d.leftOptionIsAlt
        rightOptionIsAlt = try c.decodeIfPresent(Bool.self, forKey: .rightOptionIsAlt) ?? d.rightOptionIsAlt
        metalHUD = try c.decodeIfPresent(Bool.self, forKey: .metalHUD) ?? d.metalHUD
        hideHypervisor = try c.decodeIfPresent(Bool.self, forKey: .hideHypervisor) ?? d.hideHypervisor
        zeroPages = try c.decodeIfPresent(Bool.self, forKey: .zeroPages) ?? d.zeroPages
        compactBlockRecords = try c.decodeIfPresent(Bool.self, forKey: .compactBlockRecords) ?? d.compactBlockRecords
        checkRewrittenCode = try c.decodeIfPresent(Bool.self, forKey: .checkRewrittenCode) ?? d.checkRewrittenCode
        translateSingleBlocks = try c.decodeIfPresent(Bool.self, forKey: .translateSingleBlocks) ?? d.translateSingleBlocks
        aceKernelCallbacks = try c.decodeIfPresent(Bool.self, forKey: .aceKernelCallbacks) ?? d.aceKernelCallbacks
        metalPipelineArchive = try c.decodeIfPresent(Bool.self, forKey: .metalPipelineArchive) ?? d.metalPipelineArchive
        tuneShaderCompilation = try c.decodeIfPresent(Bool.self, forKey: .tuneShaderCompilation) ?? d.tuneShaderCompilation
        skipUnrealShaderSetup = try c.decodeIfPresent(Bool.self, forKey: .skipUnrealShaderSetup) ?? d.skipUnrealShaderSetup
        debugChannels = try c.decodeIfPresent(String.self, forKey: .debugChannels) ?? d.debugChannels
        streamlineLog = try c.decodeIfPresent(Bool.self, forKey: .streamlineLog) ?? d.streamlineLog
        debugLogging = try c.decodeIfPresent(Bool.self, forKey: .debugLogging) ?? d.debugLogging
        macAppearance = try c.decodeIfPresent(Bool.self, forKey: .macAppearance) ?? d.macAppearance
        dlssThroughMetalFX = try c.decodeIfPresent(Bool.self, forKey: .dlssThroughMetalFX) ?? d.dlssThroughMetalFX
        reportNvidiaGPU = try c.decodeIfPresent(Bool.self, forKey: .reportNvidiaGPU) ?? d.reportNvidiaGPU
        trustFineWineNVNGX = try c.decodeIfPresent(Bool.self, forKey: .trustFineWineNVNGX) ?? d.trustFineWineNVNGX
        // A prefix saved before the choice existed had DXVK on or off; an unknown choice (from a
        // newer FineWine) falls back to what the older key says.
        let onVulkan = try c.decodeIfPresent(Bool.self, forKey: .legacyDirect3DOnVulkan) ?? false
        direct3D9Backend = (try? c.decodeIfPresent(Direct3D9Backend.self, forKey: .direct3D9Backend))
            ?? (onVulkan ? .dxvk : d.direct3D9Backend)
        legacyDirect3DOnVulkan = direct3D9Backend == .dxvk
        // Unknown choices (from a newer FineWine) fall back to MoltenVK and Wine's vkd3d.
        vulkanDriver = (try? c.decodeIfPresent(VulkanDriver.self, forKey: .vulkanDriver)) ?? d.vulkanDriver
        direct3D12Backend = (try? c.decodeIfPresent(Direct3D12Backend.self, forKey: .direct3D12Backend)) ?? d.direct3D12Backend
        gameMode = try c.decodeIfPresent(Bool.self, forKey: .gameMode) ?? d.gameMode
        steamForHoYoverse = try c.decodeIfPresent(Bool.self, forKey: .steamForHoYoverse) ?? d.steamForHoYoverse
        roundedWindows = try c.decodeIfPresent(Bool.self, forKey: .roundedWindows) ?? d.roundedWindows
        metalFXUpscaling = try c.decodeIfPresent(Bool.self, forKey: .metalFXUpscaling) ?? d.metalFXUpscaling
        renderSizeEnabled = try c.decodeIfPresent(Bool.self, forKey: .renderSizeEnabled) ?? d.renderSizeEnabled
        renderScale = try c.decodeIfPresent(Int.self, forKey: .renderScale) ?? d.renderScale
        fullScreenMode = try c.decodeIfPresent(FullScreenMode.self, forKey: .fullScreenMode) ?? d.fullScreenMode
        macStyleIcons = try c.decodeIfPresent(Bool.self, forKey: .macStyleIcons) ?? d.macStyleIcons
        macFileDialogs = try c.decodeIfPresent(Bool.self, forKey: .macFileDialogs) ?? d.macFileDialogs
        macMessageBoxes = try c.decodeIfPresent(Bool.self, forKey: .macMessageBoxes) ?? d.macMessageBoxes
        macMenus = try c.decodeIfPresent(Bool.self, forKey: .macMenus) ?? d.macMenus
        macMenuBar = try c.decodeIfPresent(Bool.self, forKey: .macMenuBar) ?? d.macMenuBar
        macDockAndNotifications = try c.decodeIfPresent(Bool.self, forKey: .macDockAndNotifications) ?? d.macDockAndNotifications
        macColorFontPanels = try c.decodeIfPresent(Bool.self, forKey: .macColorFontPanels) ?? d.macColorFontPanels
        liveMacControls = try c.decodeIfPresent(Bool.self, forKey: .liveMacControls) ?? d.liveMacControls
        macProgressPanels = try c.decodeIfPresent(Bool.self, forKey: .macProgressPanels) ?? d.macProgressPanels
        macSystemFont = try c.decodeIfPresent(Bool.self, forKey: .macSystemFont) ?? d.macSystemFont
        if (try c.decodeIfPresent(Int.self, forKey: .nativeMacUIVersion) ?? 0) < Self.currentNativeMacUIVersion {
            macAppearance = true
            macFileDialogs = true
            macMessageBoxes = true
            macMenus = true
            macMenuBar = true
            macDockAndNotifications = true
            macColorFontPanels = true
        }
        nativeMacUIVersion = Self.currentNativeMacUIVersion
        starRailWorkarounds = try c.decodeIfPresent(Bool.self, forKey: .starRailWorkarounds) ?? d.starRailWorkarounds
        gameFixes = try c.decodeIfPresent(Bool.self, forKey: .gameFixes) ?? d.gameFixes
        startWineAhead = try c.decodeIfPresent(Bool.self, forKey: .startWineAhead) ?? d.startWineAhead
        // A folder this FineWine does not know (from a newer one) is dropped.
        // Settings stored before Documents was always kept get it too.
        foldersKeptInPrefix = Self.alwaysKeepingDocuments(((try? c.decodeIfPresent([String].self, forKey: .foldersKeptInPrefix)) ?? nil)
            .map { $0.compactMap(ProtectedMacFolder.init(rawValue:)) } ?? d.foldersKeptInPrefix)
        hideWineExports = try c.decodeIfPresent(Bool.self, forKey: .hideWineExports) ?? d.hideWineExports
        rawMouse = try c.decodeIfPresent(Bool.self, forKey: .rawMouse) ?? d.rawMouse
        fastX87 = try c.decodeIfPresent(Bool.self, forKey: .fastX87) ?? d.fastX87
        matchAudioDevicePeriod = try c.decodeIfPresent(Bool.self, forKey: .matchAudioDevicePeriod) ?? d.matchAudioDevicePeriod
        restoreGamma = try c.decodeIfPresent(Bool.self, forKey: .restoreGamma) ?? d.restoreGamma
        nativeDisplayMode = try c.decodeIfPresent(Bool.self, forKey: .nativeDisplayMode) ?? d.nativeDisplayMode
        // An unknown value (from a newer FineWine) falls back to automatic.
        nonUnicodeLanguage = (try? c.decodeIfPresent(NonUnicodeLanguage.self, forKey: .nonUnicodeLanguage)) ?? d.nonUnicodeLanguage
        dualSenseBluetoothAsWired = try c.decodeIfPresent(Bool.self, forKey: .dualSenseBluetoothAsWired) ?? d.dualSenseBluetoothAsWired
        // Unknown choices (from a newer FineWine) fall back to off.
        dualSenseXInput = (try? c.decodeIfPresent(DualSenseXInputMode.self, forKey: .dualSenseXInput)) ?? d.dualSenseXInput
        dualSenseTriggerR2 = (try? c.decodeIfPresent(DualSenseTriggerEffect.self, forKey: .dualSenseTriggerR2)) ?? d.dualSenseTriggerR2
        dualSenseTriggerL2 = (try? c.decodeIfPresent(DualSenseTriggerEffect.self, forKey: .dualSenseTriggerL2)) ?? d.dualSenseTriggerL2
        dualSenseTriggerR2Strength = try c.decodeIfPresent(Int.self, forKey: .dualSenseTriggerR2Strength) ?? d.dualSenseTriggerR2Strength
        dualSenseTriggerL2Strength = try c.decodeIfPresent(Int.self, forKey: .dualSenseTriggerL2Strength) ?? d.dualSenseTriggerL2Strength
        dualSenseTriggerReplace = try c.decodeIfPresent(Bool.self, forKey: .dualSenseTriggerReplace) ?? d.dualSenseTriggerReplace
        dualSenseEdgeAsDualSense = try c.decodeIfPresent(Bool.self, forKey: .dualSenseEdgeAsDualSense) ?? d.dualSenseEdgeAsDualSense
        dualSenseAsDualShock4 = try c.decodeIfPresent(Bool.self, forKey: .dualSenseAsDualShock4) ?? d.dualSenseAsDualShock4
        dualSenseImprovedRumble = try c.decodeIfPresent(Bool.self, forKey: .dualSenseImprovedRumble) ?? d.dualSenseImprovedRumble
    }

    // MARK: DualSense

    /// What the DualSense settings set: nothing at all for the defaults.
    func dualSenseVariables() -> [(String, String)] {
        var out: [(String, String)] = []
        if dualSenseBluetoothAsWired { out.append(("FINEWINE_DS_BLUETOOTH", "wired")) }
        // Shown as a DualShock 4, the pad is not also an XInput pad (the card disables that
        // choice; a settings file edited by hand may still have both).
        let xinput = dualSenseAsDualShock4 && dualSenseXInput == .pad ? .off : dualSenseXInput
        if xinput != .off { out.append(("FINEWINE_DS_XINPUT", xinput.rawValue)) }
        for (name, effect, strength) in [("R2", dualSenseTriggerR2, dualSenseTriggerR2Strength),
                                         ("L2", dualSenseTriggerL2, dualSenseTriggerL2Strength)] where effect != .off {
            let strength = Self.dualSenseStrengthRange.contains(strength) ? strength : 0
            out.append(("FINEWINE_DS_TRIGGER_\(name)", strength > 0 ? "\(effect.rawValue)@\(strength)" : effect.rawValue))
            if dualSenseTriggerReplace { out.append(("FINEWINE_DS_TRIGGER_\(name)_REPLACE", "on")) }
        }
        if dualSenseEdgeAsDualSense { out.append(("FINEWINE_DS_EDGE", "dualsense")) }
        if dualSenseAsDualShock4 { out.append(("FINEWINE_DS_PAD_AS", "dualshock4")) }
        if !dualSenseImprovedRumble { out.append(("FINEWINE_DS_RUMBLE_EMULATION", "legacy")) }
        return out
    }

    // MARK: Validation

    /// Problems that would make the settings fail to apply, in the user's terms.
    public func validationProblems() -> [String] {
        var problems: [String] = []
        if !windowsBuild.isEmpty, UInt32(windowsBuild) == nil {
            problems.append(tr("validation.win_build_number"))
        }
        if !automaticDPI, !(72...480).contains(dpi) {
            problems.append(tr("validation.dpi_range"))
        }
        if let desktop = virtualDesktop, desktop.width < 640 || desktop.height < 480 {
            problems.append(tr("validation.desktop_min"))
        }
        for variable in environment where !EnvironmentVariable.isValidName(variable.name) {
            problems.append(tr("validation.env_invalid", variable.name))
        }
        let names = dllOverrides.map { DLLOverride.normalizedName($0.name) }
        if names.contains(where: \.isEmpty) {
            problems.append(tr("validation.dll_empty"))
        }
        if Set(names).count != names.count {
            problems.append(tr("validation.dll_duplicate"))
        }
        return problems
    }

    // MARK: Registry

    static let wineKey = #"HKEY_CURRENT_USER\Software\Wine"#
    static let overridesKey = #"HKEY_CURRENT_USER\Software\Wine\DllOverrides"#
    static let macDriverKey = #"HKEY_CURRENT_USER\Software\Wine\Mac Driver"#
    static let explorerKey = #"HKEY_CURRENT_USER\Software\Wine\Explorer"#
    static let desktopsKey = #"HKEY_CURRENT_USER\Software\Wine\Explorer\Desktops"#
    static let desktopKey = #"HKEY_CURRENT_USER\Control Panel\Desktop"#
    static let currentVersionKey = #"HKEY_LOCAL_MACHINE\Software\Microsoft\Windows NT\CurrentVersion"#

    /// The registry edits that bring a prefix in line with these settings. `previous` is what
    /// was applied last time; overrides it had that are gone now are deleted.
    /// The DPI Windows programs are told about. With automatic scaling it follows the display:
    /// in high-resolution mode a Retina display (scale 2) gives 192, so a program laid out for
    /// 96 DPI ends up the same physical size as on macOS, drawn with four times the pixels.
    /// Without high-resolution mode Wine already works in points, so the DPI stays at 96.
    public func effectiveDPI(displayScale: Double) -> Int {
        guard automaticDPI else { return dpi }
        guard retinaMode else { return 96 }
        let scale = min(max(displayScale, 1), 4)
        return Int((96 * scale).rounded())
    }

    /// The build number written for the prefix: its own, or its Windows version's default
    /// (`WindowsVersion.defaultBuild`), or nil to leave Wine's.
    public var effectiveWindowsBuild: String? {
        windowsBuild.isEmpty ? windowsVersion.defaultBuild : windowsBuild
    }

    /// `appearance` is the Mac's current look; with it and `macAppearance` on, the edits also
    /// style Windows controls to match. `displayScale` is the main display's backing scale
    /// factor (2 on a Retina display), used for automatic DPI.
    public func registryEdits(replacing previous: PrefixSettings? = nil,
                              appearance: MacAppearance? = nil,
                              displayScale: Double = 1) -> [RegistryEdit] {
        var edits: [RegistryEdit] = [.string(Self.wineKey, "Version", windowsVersion.rawValue)]

        // The build the prefix reports. With none of its own and no default for the version,
        // Wine's own is written back if an earlier one was written, so that switching from
        // Windows 11 (or clearing a typed build) does not leave the old number behind.
        if let build = effectiveWindowsBuild ?? (previous?.effectiveWindowsBuild != nil ? windowsVersion.wineBuild : nil) {
            edits.append(.string(Self.currentVersionKey, "CurrentBuild", build))
            edits.append(.string(Self.currentVersionKey, "CurrentBuildNumber", build))
        }

        let current = Set(dllOverrides.map { DLLOverride.normalizedName($0.name) })
        for old in previous?.dllOverrides ?? [] {
            let name = DLLOverride.normalizedName(old.name)
            if !name.isEmpty, !current.contains(name) { edits.append(.delete(Self.overridesKey, name)) }
        }
        for override in dllOverrides {
            let name = DLLOverride.normalizedName(override.name)
            guard !name.isEmpty else { continue }
            edits.append(.string(Self.overridesKey, name, override.order.rawValue))
        }

        edits.append(.string(Self.macDriverKey, "RetinaMode", retinaMode ? "y" : "n"))
        edits.append(.string(Self.macDriverKey, "LeftOptionIsAlt", leftOptionIsAlt ? "y" : "n"))
        edits.append(.string(Self.macDriverKey, "RightOptionIsAlt", rightOptionIsAlt ? "y" : "n"))
        edits.append(.dword(Self.desktopKey, "LogPixels", UInt32(max(effectiveDPI(displayScale: displayScale), 0))))

        if let desktop = virtualDesktop {
            edits.append(.string(Self.explorerKey, "Desktop", "Default"))
            edits.append(.string(Self.desktopsKey, "Default", "\(desktop.width)x\(desktop.height)"))
        } else {
            edits.append(.delete(Self.explorerKey, "Desktop"))
        }

        // The localized names of Windows' Chinese, Japanese and Korean fonts (宋体, ＭＳ ゴシック,
        // 맑은 고딕, ...); the runtime's wine.inf maps the English ones. See CJKFonts.
        edits += CJKFonts.registryEdits(localizedOnly: true)

        if macAppearance, let appearance {
            edits += MacStyle.registryEdits(for: appearance)
        } else if !macAppearance, previous?.macAppearance == true {
            edits += MacStyle.removalEdits()
        }
        return edits
    }

    // MARK: Environment

    /// The environment variables these settings add to every Wine process in the prefix. The
    /// user's own variables come last so they can override anything above them.
    /// `capabilities` are the FineWine features the runtime has (`WineRuntime.capabilities`):
    /// a setting for one it lacks is left out, as nothing in that runtime would read it.
    /// `vulkanDriver` is the driver the programs are started with (`VulkanChoice.driver`), which
    /// is not always the one the setting names. For MoltenVK nothing is set, as before the
    /// choice existed. `kosmicKrispTakesDLSS` says whether the runtime's KosmicKrisp carries out
    /// the MetalFX request DLSS turns into (`WineRuntime.kosmicKrispTakesMetalFXRequests`).
    public func environmentVariables(supporting capabilities: Set<RuntimeCapability> = Set(RuntimeCapability.allCases),
                                     vulkanDriver: VulkanDriver = .moltenvk,
                                     kosmicKrispTakesDLSS: Bool = false)
        -> [(name: String, value: String)] {
        func has(_ capability: RuntimeCapability) -> Bool { capabilities.contains(capability) }
        var out: [(String, String)] = [("WINEDEBUG", debugChannels.isEmpty ? "-all" : debugChannels)]
        switch syncMode {
        case .standard: break
        case .msync: if has(.msync) { out.append(("WINEMSYNC", "1")) }
        }
        // Metal only has its performance overlay in a process started with this set, so it is
        // always set: the overlay can then be shown and hidden while a game runs (View > Metal
        // HUD, or Option-F12). The setting decides whether it starts out shown.
        out.append(("MTL_HUD_ENABLED", "1"))
        if has(.metalHUD) { out.append(("FINEWINE_METAL_HUD", metalHUD ? "1" : "0")) }
        if has(.fullScreenModes) { out.append(("FINEWINE_FULLSCREEN", fullScreenMode.rawValue)) }
        if has(.roundedWindows), !roundedWindows { out.append(("FINEWINE_ROUNDED_WINDOWS", "0")) }
        // Upscaling starts on with "automatic" or with a render size; a render size also makes
        // the program see a smaller screen (runtime patch 0040).
        if has(.upscaling) {
            if let scale = effectiveRenderScale { out.append(("FINEWINE_RENDER_SCALE", String(scale))) }
            else if !metalFXUpscaling { out.append(("FINEWINE_METALFX_AUTO", "0")) }
        }
        if has(.macIcons), !macStyleIcons { out.append(("FINEWINE_MAC_ICONS", "0")) }
        if has(.macFileDialogs), !macFileDialogs { out.append(("FINEWINE_NATIVE_FILE_DIALOGS", "0")) }
        // Controls drawn by AppKit are part of matching macOS; off, Wine draws them its way.
        if has(.macControls), !macAppearance { out.append(("FINEWINE_MAC_CONTROLS", "0")) }
        if has(.macMessageBoxes), !macMessageBoxes { out.append(("FINEWINE_NATIVE_MESSAGE_BOXES", "0")) }
        if has(.macMenus) {
            if !macMenus { out.append(("FINEWINE_MAC_MENUS", "0")) }
            else if !macMenuBar { out.append(("FINEWINE_MAC_MENU_BAR", "0")) }
        }
        if has(.macShell), !macDockAndNotifications { out.append(("FINEWINE_MAC_SHELL", "0")) }
        if has(.macPickers), !macColorFontPanels { out.append(("FINEWINE_NATIVE_PICKERS", "0")) }
        if has(.macProgress), !macProgressPanels { out.append(("FINEWINE_NATIVE_PROGRESS", "0")) }
        if has(.macSystemFont), !macSystemFont { out.append(("FINEWINE_MAC_FONT", "0")) }
        // Live controls draw over the controls that "Match macOS" draws, so they need it on.
        if has(.liveControls), liveMacControls, macAppearance { out.append(("FINEWINE_LIVE_CONTROLS", "1")) }
        if has(.starRailWorkarounds), !starRailWorkarounds { out.append(("FINEWINE_STARRAIL_WORKAROUNDS", "0")) }
        if has(.compatSwitches), hideWineExports { out.append(("FINEWINE_HIDE_WINE_EXPORTS", "1")) }
        if has(.emulator), hideHypervisor { out.append(("FEX_HIDEHYPERVISORBIT", "1")) }
        if has(.zeroPages), zeroPages { out.append(("FINEWINE_ZERO_PAGES", "1")) }
        if has(.emulator), compactBlockRecords { out.append(("FEX_COMPACTBLOCKRECORDS", "1")) }
        if has(.emulator), checkRewrittenCode { out.append(("FEX_SMCCHECKS", "full")) }
        if has(.emulator), translateSingleBlocks { out.append(("FEX_MULTIBLOCK", "0")) }
        if has(.aceCallbacks), !aceKernelCallbacks { out.append(("FINEWINE_ACE_CALLBACKS", "0")) }
        if has(.emulator), fastX87 { out.append(("FEX_X87REDUCEDPRECISION", "1")) }
        if has(.rawMouse), rawMouse { out.append(("FINEWINE_RAW_MOUSE", "1")) }
        if has(.audioDevicePeriod), !matchAudioDevicePeriod { out.append(("FINEWINE_AUDIO_DEVICE_PERIOD", "0")) }
        if has(.restoreGamma), !restoreGamma { out.append(("FINEWINE_RESTORE_GAMMA", "0")) }
        if has(.nativeDisplayMode), nativeDisplayMode { out.append(("FINEWINE_NATIVE_DISPLAY_MODE", "1")) }
        if has(.dualSense) { out += dualSenseVariables() }
        if streamlineLog {
            out.append(("SL_LOG_LEVEL", "2"))       // 2: verbose
            out.append(("SL_LOG_PATH", "C:\\"))
            out.append(("SL_LOG_NAME", Self.streamlineLogName))
        }
        if debugLogging {
            // What the layers that only write to stderr (into the launch log) say. The files
            // of the layers that write their own (DXMT, DXVK, vkd3d-proton, KosmicKrisp) are
            // set by LaunchPlanner, which knows the launch's folder.
            // Left out on purpose, as they slow a game down too much or write too much to
            // leave on while playing: Wine's +seh and +relay; MoltenVK's MVK_CONFIG_DEBUG and
            // MVK_CONFIG_TRACE_VULKAN_CALLS; DXMT's and DXVK's debug and trace levels;
            // vkd3d-proton's VKD3D_LOG_BUFFERED and the VKD3D_CONFIG options vk_debug,
            // log_memory_budget, breadcrumbs and fault; Mesa's MESA_KK_DEBUG,
            // MESA_KK_GPU_CAPTURE* and MESA_VK_ABORT_ON_DEVICE_LOSS; Metal's MTL_DEBUG_LAYER and
            // MTL_SHADER_VALIDATION; FEX's code dumps and disassembly; mtld3d's RUST_LOG (it
            // stays at info, and its log is collected already).
            // Wine: only in place of the default; channels the user typed are kept.
            if debugChannels.isEmpty || debugChannels == "-all" { out[0] = ("WINEDEBUG", Self.debugLoggingWineChannels) }
            // Wine's vkd3d keeps err/fixme/message with this; vkd3d-proton's API channel.
            out.append(("VKD3D_DEBUG", "fixme"))
            // vkd3d-proton's shader channel (Wine's vkd3d does not read it).
            out.append(("VKD3D_SHADER_DEBUG", "fixme"))
            out.append(("DXMT_LOG_LEVEL", "info"))
            // MoltenVK at info, to stderr (the launch log).
            out.append(("MVK_CONFIG_LOG_LEVEL", "3"))
            if has(.emulator) { out.append(("FEX_SILENTLOG", "0")) }
            if vulkanDriver == .kosmickrisp {
                out.append(("MESA_LOG_LEVEL", "info"))
                // KosmicKrisp patch 0026: Vulkan errors, device-lost reasons, failed and slow
                // command buffers. A driver without it ignores the variable.
                out.append(("FINEWINE_KK_LOG", "1"))
            }
        }
        // Wine takes the ANSI code page from LC_CTYPE, and the interface language from
        // LC_MESSAGES or LANG (or, with neither, the Mac's language), which stay as they are.
        // LC_ALL would override LC_CTYPE, so the environment drops it (LaunchPlanner).
        if let locale = nonUnicodeLanguage.unixLocale { out.append(("LC_CTYPE", locale)) }
        let dlssThroughMetalFX = dlssThroughMetalFX && has(.dlss)
        let reportNvidiaGPU = reportNvidiaGPU && has(.gpuIdentity)
        if vulkanDriver == .kosmickrisp { out.append((Self.vulkanDriverVariable, vulkanDriver.rawValue)) }
        if dlssThroughMetalFX {
            // Lets nvngx.dll load for Direct3D 12 and Vulkan programs, whose DLSS calls it
            // turns into MetalFX work in the Vulkan driver. A KosmicKrisp built without that
            // request would misread it, so on such a one the variable is not set.
            if vulkanDriver == .moltenvk || kosmicKrispTakesDLSS { out.append(("FINEWINE_DLSS", "1")) }
            // DXMT turns its NVIDIA stand-ins on with this variable: it then registers its
            // nvngx.dll where the DLSS SDK inside a game looks for NVIDIA's, and Direct3D 11
            // DLSS runs as MetalFX. Without it DXMT removes that registration.
            if graphicsBackend == .dxmt { out.append(("DXMT_ENABLE_NVEXT", "1")) }
            // Games that reach DLSS through NVIDIA's Streamline (Control Resonant and other
            // Streamline titles) load nvngx.dll only if it carries a signature Windows accepts.
            // The runtime signs FineWine's nvngx.dll at build time but treats that signature as
            // absent (runtime patch 0099) unless this variable is set, and even then only for
            // C:\windows\system32\nvngx.dll. A runtime without the change would ignore the
            // variable, so it is set only when the capability is there.
            if trustFineWineNVNGX && has(.trustFineWineNVNGX) {
                out.append(("FINEWINE_TRUST_FINEWINE_NVNGX", "1"))
            }
        }
        // The ids the GPU is reported under, to each layer a program can ask: Vulkan
        // (MoltenVK), Wine's Direct3D (which Direct3D 12 also reports through), and DXMT.
        let vendor = String(Self.reportedGPUVendorID, radix: 16), device = String(Self.reportedGPUDeviceID, radix: 16)
        // Wine's Direct3D reads all of its settings from one variable.
        var wineD3D: [String] = []
        if reportNvidiaGPU {
            out.append(("FINEWINE_GPU_VENDOR_ID", vendor))
            out.append(("FINEWINE_GPU_DEVICE_ID", device))
            out.append(("FINEWINE_GPU_NAME", Self.reportedGPUName))
            wineD3D += ["VideoPciVendorID=0x\(vendor)", "VideoPciDeviceID=0x\(device)"]
            if graphicsBackend == .dxmt {
                out.append(("DXMT_CONFIG", "dxgi.customVendorId=\(vendor);dxgi.customDeviceId=\(device);dxgi.customDeviceDesc=\"\(Self.reportedGPUName)\""))
            }
        } else if dlssThroughMetalFX, graphicsBackend == .dxmt {
            // With its NVIDIA stand-ins on, DXMT reports NVIDIA's vendor id by itself. Whether
            // the GPU is reported as NVIDIA is this prefix's other setting, so say Apple's.
            out.append(("DXMT_CONFIG", "dxgi.customVendorId=\(String(Self.appleGPUVendorID, radix: 16))"))
        }
        if !wineD3D.isEmpty { out.append(("WINE_D3D_CONFIG", wineD3D.joined(separator: ","))) }
        for variable in environment where EnvironmentVariable.isValidName(variable.name) {
            out.append((variable.name, variable.value))
        }
        return out
    }
}

/// What a prefix's registry files say right now, for showing next to the stored settings.
public struct PrefixRegistrySnapshot: Equatable, Sendable {
    public var windowsVersion: String?
    public var windowsBuild: String?
    public var dllOverrides: [String: String] = [:]
    public var retinaMode: Bool?
    public var dpi: Int?
    public var virtualDesktop: String?

    public init() {}

    /// Reads `user.reg` and `system.reg` from a prefix. Missing files give an empty snapshot.
    public static func read(prefix: URL) -> PrefixRegistrySnapshot {
        var snapshot = PrefixRegistrySnapshot()
        if let user = try? WineRegistryReader(contentsOf: prefix.appendingPathComponent("user.reg")) {
            snapshot.windowsVersion = user.string(key: #"Software\Wine"#, name: "Version")
            for (name, value) in user.values(key: #"Software\Wine\DllOverrides"#) {
                if case .string(let order) = value { snapshot.dllOverrides[name] = order }
            }
            snapshot.retinaMode = user.string(key: #"Software\Wine\Mac Driver"#, name: "RetinaMode").map {
                $0.lowercased().hasPrefix("y")
            }
            snapshot.dpi = user.dword(key: #"Control Panel\Desktop"#, name: "LogPixels").map(Int.init)
            if user.string(key: #"Software\Wine\Explorer"#, name: "Desktop") != nil {
                snapshot.virtualDesktop = user.string(key: #"Software\Wine\Explorer\Desktops"#, name: "Default")
            }
        }
        if let system = try? WineRegistryReader(contentsOf: prefix.appendingPathComponent("system.reg")) {
            snapshot.windowsBuild = system.string(key: #"Software\Microsoft\Windows NT\CurrentVersion"#,
                                                  name: "CurrentBuild")
        }
        return snapshot
    }
}
