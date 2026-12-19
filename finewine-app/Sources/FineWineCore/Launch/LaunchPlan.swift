import Foundation

/// Everything needed to start one process: what to run, with which arguments and environment,
/// and where.
public struct LaunchPlan: Equatable, Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    public var workingDirectory: URL?
    /// Run to completion with its output thrown away instead of collected. For a program that
    /// leaves a process behind holding its output open (Wine's server, started to stay): the
    /// collecting would wait for that process to end.
    public var discardsOutput: Bool
    /// Lines FineWine writes at the top of the process's log file before it starts: what it
    /// did, or left out, for this launch.
    public var notes: [String]

    public init(executable: URL, arguments: [String], environment: [String: String], workingDirectory: URL? = nil,
                discardsOutput: Bool = false, notes: [String] = []) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
        self.discardsOutput = discardsOutput
        self.notes = notes
    }
}

/// Wine's own configuration and maintenance programs.
public enum WineTool: String, CaseIterable, Identifiable, Sendable {
    case winecfg, regedit, control, uninstaller, taskmgr, winefile, cmd, notepad

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .winecfg: return tr("tool.winecfg.name")
        case .regedit: return tr("tool.regedit.name")
        case .control: return tr("tool.control.name")
        case .uninstaller: return tr("tool.uninstaller.name")
        case .taskmgr: return tr("tool.taskmgr.name")
        case .winefile: return tr("tool.winefile.name")
        case .cmd: return tr("tool.cmd.name")
        case .notepad: return tr("tool.notepad.name")
        }
    }

    public var summary: String {
        switch self {
        case .winecfg: return tr("tool.winecfg.summary")
        case .regedit: return tr("tool.regedit.summary")
        case .control: return tr("tool.control.summary")
        case .uninstaller: return tr("tool.uninstaller.summary")
        case .taskmgr: return tr("tool.taskmgr.summary")
        case .winefile: return tr("tool.winefile.summary")
        case .cmd: return tr("tool.cmd.summary")
        case .notepad: return tr("tool.notepad.summary")
        }
    }

    public var symbol: String {
        switch self {
        case .winecfg: return "slider.horizontal.3"
        case .regedit: return "list.bullet.indent"
        case .control: return "switch.2"
        case .uninstaller: return "trash"
        case .taskmgr: return "waveform.path.ecg"
        case .winefile: return "folder"
        case .cmd: return "terminal"
        case .notepad: return "doc.text"
        }
    }

    /// The arguments to `wine` that start the tool.
    public var wineArguments: [String] {
        switch self {
        case .cmd: return ["start", "cmd.exe"]   // `start` gives it a console window of its own
        default: return [rawValue]
        }
    }
}

public enum WinebootAction: String, Sendable {
    /// Set a new prefix up, or bring an existing one up to date with the runtime.
    case initialize = "--init"
    case update = "--update"
    /// Simulate a Windows restart (some installers ask for one).
    case restart = "--restart"
    /// Ask every program in the prefix to quit, as a Windows shutdown would.
    case shutdown = "--shutdown"
}

/// Builds launch plans for one prefix and runtime.
public struct LaunchPlanner {
    /// Variables copied from FineWine's own environment. Everything else is left behind so a
    /// stray `DYLD_…` or `WINE…` in the user's session can't change how programs run.
    public static let inheritedVariables = ["PATH", "HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "SHELL"]

    public let runtime: WineRuntime
    public let prefix: Prefix
    public let baseEnvironment: [String: String]
    /// The Mac's macOS (26 for macOS 26): KosmicKrisp needs 26 or later.
    public let macOSMajorVersion: Int
    /// The launch's folder for the layers' own log files, when the prefix has Debug logging on
    /// (`PrefixSettings.debugLogging`, `PrefixService.debugLogFolder(forLog:)`). Nil leaves
    /// them where they would be without it.
    public var debugLogFolder: URL? = nil

    public init(runtime: WineRuntime, prefix: Prefix,
                baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
                macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
        self.runtime = runtime
        self.prefix = prefix
        self.baseEnvironment = baseEnvironment
        self.macOSMajorVersion = macOSMajorVersion
    }

    private func wine() throws -> URL {
        guard let wine = runtime.wineBinary else {
            throw FineWineError(tr("error.runtime_no_wine", runtime.name))
        }
        return wine
    }

    private var activeGraphicsBackend: GraphicsBackend {
        runtime.effectiveGraphicsBackend(for: prefix.metadata.settings.graphicsBackend)
    }

    /// The runtime entry in use for Direct3D 10/11; nil for WineD3D.
    public var activeGraphicsSpec: GraphicsBackendSpec? {
        runtime.graphicsSpec(for: activeGraphicsBackend)
    }

    private var graphicsFallbackNotes: [String] {
        let requested = prefix.metadata.settings.graphicsBackend
        let active = activeGraphicsBackend
        guard requested != active else { return [] }
        return ["FineWine: runtime \(runtime.name) does not provide \(requested.rawValue) for Direct3D 10/11; using \(active.rawValue)."]
    }

    // MARK: Vulkan driver and Direct3D 12 backend

    /// The Vulkan driver and Direct3D 12 backend this prefix's programs are started with
    /// (`VulkanChoice` has the rules), with `settings` (the prefix's own when nil: another set
    /// tells what the prefix used, or will use, with this runtime on this Mac). It is the same
    /// for every program of the prefix: a program cannot set `FINEWINE_VULKAN_DRIVER` for
    /// itself. One in the prefix's variables has the last word; one in the runtime's
    /// description counts as the setting would, below a game that stays on MoltenVK.
    public func vulkanChoice(for settings: PrefixSettings? = nil) -> VulkanChoice {
        let settings = settings ?? prefix.metadata.settings
        let name = PrefixSettings.vulkanDriverVariable
        let users = settings.environment.last { $0.name == name }?.value
        let runtimes = runtime.manifest.environment?[name].map { runtime.expand($0, prefix: prefix.directory) }
        return VulkanChoice(settings: settings, runtime: runtime, macOSMajorVersion: macOSMajorVersion,
                            pinnedGame: GameFixes.moltenVKOnlyGame(in: prefix),
                            userVariable: users, runtimeVariable: runtimes)
    }

    /// The launch log's line for a `FINEWINE_DLSS` that was left out (`droppingDLSSUnderKosmicKrisp`).
    static let droppedDLSSNote = "FineWine: left out FINEWINE_DLSS: FINEWINE_VULKAN_DRIVER is kosmickrisp, so Wine loads KosmicKrisp if it can, and this runtime's KosmicKrisp would misread DLSS requests."

    /// A KosmicKrisp built without FineWine's MetalFX request (`WineRuntime.kosmicKrispTakesMetalFXRequests`)
    /// does not know the DLSS requests nvngx sends with `FINEWINE_DLSS` and would misread them.
    /// Wine goes by the variable alone, not by FineWine's choice: whenever the final
    /// `FINEWINE_VULKAN_DRIVER` says KosmicKrisp and the runtime's KosmicKrisp lacks that support,
    /// the DLSS variable goes, however it got there (the settings, or the user's own). Returns
    /// whether it was there. nvngx.dll also asks the driver itself before it sends anything.
    static func droppingDLSSUnderKosmicKrisp(_ env: inout [String: String], driverTakesRequests: Bool) -> Bool {
        guard !driverTakesRequests,
              env[PrefixSettings.vulkanDriverVariable] == VulkanDriver.kosmickrisp.rawValue else { return false }
        return env.removeValue(forKey: "FINEWINE_DLSS") != nil
    }

    /// `WINEDLLPATH` with vkd3d-proton's folder in front of everything else, when it is on the
    /// path at all: its d3d12.dll must be found before any other.
    private func keepingVkd3dProtonFirst(_ dllPath: String?) -> String? {
        guard let dllPath, let spec = runtime.vkd3dProtonSpec else { return dllPath }
        let own = runtime.root.appendingPathComponent(spec.dllPath).path
        let paths = dllPath.split(separator: ":").map(String.init)
        guard paths.contains(own) else { return dllPath }
        return ([own] + paths.filter { $0 != own }).joined(separator: ":")
    }

    /// The environment every Wine process in this prefix gets. `extra` are one program's own
    /// variables; names only set for the whole prefix (`EnvironmentVariable.isPrefixOnly`) are
    /// left out of them.
    public func environment(extra: [EnvironmentVariable] = []) -> [String: String] {
        environmentAndDLSSDrop(extra: extra).env
    }

    /// `environment(extra:)`, and whether a `FINEWINE_DLSS` was left out for KosmicKrisp.
    private func environmentAndDLSSDrop(extra: [EnvironmentVariable]) -> (env: [String: String], droppedDLSS: Bool) {
        let extra = extra.filter { !EnvironmentVariable.isPrefixOnly($0.name) }
        var env: [String: String] = [:]
        for name in Self.inheritedVariables {
            if let value = baseEnvironment[name] { env[name] = value }
        }
        env["PATH"] = runtime.binDirectory.path + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        env["WINEPREFIX"] = prefix.directory.path
        if let server = runtime.wineserverBinary { env["WINESERVER"] = server.path }
        // The runtime's own dylibs (MoltenVK, GStreamer, …) first, then the system default.
        env["DYLD_FALLBACK_LIBRARY_PATH"] = (runtime.libraryDirectories.map(\.path) + ["/usr/local/lib", "/usr/lib"])
            .joined(separator: ":")
        // What the runtime's description asks for; the prefix's own variables come after.
        for (name, value) in runtime.manifest.environment ?? [:]
        where EnvironmentVariable.isValidName(name) && !RuntimeManifest.reservedVariables.contains(name) {
            env[name] = runtime.expand(value, prefix: prefix.directory)
        }
        // The runtime's Vulkan driver is not passed as it is: VulkanChoice took it in the
        // setting's place, and a game that stays on MoltenVK overrides it. What is chosen is
        // set below (with the settings).
        env.removeValue(forKey: PrefixSettings.vulkanDriverVariable)

        // A game's own installers come first, the runtime's built-in runtimes are the fallback.
        // With a runtime that runs 32-bit programs, the real set-up programs of the Visual C++
        // and DirectX runtimes run (they write the files and registry keys launchers check for)
        // instead of runtime patch 0014's do-nothing stand-in, which stays for runtimes that
        // cannot run them. A FINEWINE_NO_REDIST_STANDIN of the prefix's or the program's own,
        // "0" included, comes later and wins.
        if runtime.runs32BitPrograms { env[Self.noRedistStandInVariable] = "1" }

        // FineWine makes its own shortcut apps, so Wine's menu builder is switched off.
        var overrides = ["winemenubuilder.exe=d"]
        if let spec = activeGraphicsSpec {
            env["WINEDLLPATH"] = runtime.root.appendingPathComponent(spec.dllPath).path
            overrides += spec.overrides.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        }
        // Direct3D 9 and older on DXVK or mtld3d, when the prefix asks for one and the runtime
        // has it: its d3d9.dll (marked as a Wine builtin) is found before Wine's own. Without
        // it in the runtime, Direct3D 9 stays with WineD3D.
        let direct3D9 = prefix.metadata.settings.direct3D9Backend
        var mtld3dConfig: String?
        if let spec = runtime.direct3D9Spec(for: direct3D9) {
            let path = runtime.root.appendingPathComponent(spec.dllPath).path
            env["WINEDLLPATH"] = [path, env["WINEDLLPATH"]].compactMap { $0 }.joined(separator: ":")
            switch direct3D9 {
            case .dxvk:
                env.merge(dxvkVariables()) { _, new in new }
            case .mtld3d:
                // Its logs in the prefix rather than in a folder next to the game. `log.dir` is a
                // Windows path (mtld3d's d3d9.dll joins it to the executable's folder and asks
                // Wine for the Mac path); one with a ';' cannot be written in MTLD3D_CONFIG, so
                // such a prefix keeps mtld3d's default. Its shader cache has no setting: it stays
                // next to the executable (ShaderCaches knows it there).
                let logs = WindowsPath.windowsPath(for: Self.mtld3dLogDirectory(inPrefix: prefix.directory),
                                                   inPrefix: prefix.directory)
                if !logs.contains(";") { mtld3dConfig = "log.dir=\(logs)" }
            case .wined3d:
                break
            }
        }

        // The Vulkan driver and what draws Direct3D 12, decided together (VulkanChoice).
        let vulkan = vulkanChoice()
        if vulkan.direct3D12 == .vkd3dProton, let spec = runtime.vkd3dProtonSpec {
            // vkd3d-proton's d3d12.dll and d3d12core.dll (marked as Wine builtins) before
            // everything else on the path, DXMT's folder and DXVK's included. Its shader cache
            // in the prefix, not next to the game: there FineWine can find it to clear it.
            let path = runtime.root.appendingPathComponent(spec.dllPath).path
            env["WINEDLLPATH"] = [path, env["WINEDLLPATH"]].compactMap { $0 }.joined(separator: ":")
            env[Self.vkd3dProtonCacheVariable] = WindowsPath.windowsPath(
                for: ShaderCaches.vkd3dProtonDirectory(inPrefix: prefix.directory), inPrefix: prefix.directory)
        }
        // Mesa's per-game settings for KosmicKrisp, from the runtime: Mesa would look for them
        // where it was built otherwise.
        if vulkan.driver == .kosmickrisp, let settings = runtime.kosmicKrispSettingsFolder {
            env[Self.mesaSettingsFolderVariable] = settings.path
        }
        // KosmicKrisp's pipeline archive (patch 0036) in the prefix, where FineWine can show
        // and clear it. A KosmicKrisp without the patch ignores the variable.
        if vulkan.driver == .kosmickrisp, prefix.metadata.settings.metalPipelineArchive {
            env[Self.pipelineArchiveVariable] = ShaderCaches.kosmicKrispArchiveDirectory(inPrefix: prefix.directory).path
        }
        // Mesa's disk cache for KosmicKrisp's compiled shaders (patch 0044) in the prefix, with
        // room for a large game: in Mesa's shared default folder, at its default 1 GB, one
        // Unreal Engine game pushes its own shaders out, so every start compiles again. Set
        // before the settings and the program's variables, so that the user's own still win.
        if vulkan.driver == .kosmickrisp {
            env[Self.mesaCacheVariable] = ShaderCaches.mesaDirectory(inPrefix: prefix.directory).path
            env[Self.mesaCacheSizeVariable] = Self.mesaCacheSize
        }
        // The lists of what KosmicKrisp builds (patch 0038), for shader preparation and the
        // shared shader lists: only when one of those app-wide switches is on.
        if vulkan.driver == .kosmickrisp, ShaderPreparation.records {
            env[ShaderPreparation.recipesVariable] = ShaderPreparation.recipesDirectory(inPrefix: prefix.directory).path
        }
        // As many Metal compiler threads as this Mac allows (patch 0036), for KosmicKrisp.
        if vulkan.driver == .kosmickrisp, prefix.metadata.settings.tuneShaderCompilation {
            env[Self.maximumCompilationVariable] = "1"
        }
        // Debug logging: the layers that write files of their own write them into the launch's
        // folder. After DXVK's variables (its "none" is replaced) and before the settings and
        // the program's variables, so that the user's own still win (KosmicKrisp's file is set
        // after them, `addKosmicKrispLogFiles`). Wine, Wine's vkd3d,
        // MoltenVK and FEX only write to stderr, which is the launch log already; mtld3d's
        // logs are in the prefix and collected already.
        if prefix.metadata.settings.debugLogging, let folder = debugLogFolder {
            env.merge(debugLogVariables(folder: folder, vulkan: vulkan)) { _, new in new }
        }

        // A language for non-Unicode programs is set through LC_CTYPE, which an inherited
        // LC_ALL would override.
        if prefix.metadata.settings.nonUnicodeLanguage.unixLocale != nil { env.removeValue(forKey: "LC_ALL") }

        var userOverrides: String?
        // The user's own MTLD3D_CONFIG goes after FineWine's keys: mtld3d takes the last value
        // of a key, so theirs wins. As with every other variable, the program's replaces the
        // prefix's rather than adding to it.
        var userMtld3dConfig: String?
        var settings = prefix.metadata.settings
        settings.graphicsBackend = activeGraphicsBackend
        for (name, value) in settings.environmentVariables(supporting: runtime.capabilities,
                                                          vulkanDriver: vulkan.driver,
                                                          kosmicKrispTakesDLSS: runtime.kosmicKrispTakesMetalFXRequests)
            + extra.map({ ($0.name, $0.value) }) {
            guard EnvironmentVariable.isValidName(name) else { continue }
            if name == "WINEDLLOVERRIDES" { userOverrides = value }
            else if name == Self.mtld3dConfigVariable { userMtld3dConfig = value }
            else { env[name] = value }
        }
        if let userOverrides, !userOverrides.isEmpty { overrides.append(userOverrides) }
        // Microsoft's Visual C++ libraries before the runtime's: a copy a game's installer put in
        // system32/syswow64 is loaded, and where there is none (or it does not load) Wine's
        // built-in one is. A DLL the user set an order for, in WINEDLLOVERRIDES or in the
        // prefix's DLL overrides (the registry, which WINEDLLOVERRIDES would beat), keeps it.
        let named = overrides.reduce(into: Set<String>()) { $0.formUnion(Self.overrideNames($1)) }
            .union(prefix.metadata.settings.dllOverrides.map { DLLOverride.normalizedName($0.name) })
        let visualCpp = Self.visualCppLibraries.filter { !named.contains($0) }
        if !visualCpp.isEmpty { overrides.append(Self.defaultVisualCppEntry(visualCpp)) }
        let mtld3dEntries = [mtld3dConfig, userMtld3dConfig]
            .compactMap { $0 }.filter { !$0.isEmpty }
        if !mtld3dEntries.isEmpty { env[Self.mtld3dConfigVariable] = mtld3dEntries.joined(separator: ";") }
        env["WINEDLLOVERRIDES"] = overrides.joined(separator: ";")
        if prefix.metadata.settings.debugLogging, let folder = debugLogFolder {
            addKosmicKrispLogFiles(to: &env, folder: folder, vulkan: vulkan)
        }
        let droppedDLSS = Self.droppingDLSSUnderKosmicKrisp(&env, driverTakesRequests: runtime.kosmicKrispTakesMetalFXRequests)
        return (env, droppedDLSS)
    }

    /// The file variables of Debug logging for one launch's folder. The layers inside Wine
    /// (DXMT, DXVK, vkd3d-proton) are given Windows paths, KosmicKrisp (a Mac library) a Mac
    /// path. A folder per launch, since DXMT, DXVK and vkd3d-proton empty their files when they
    /// open them, and DXMT and DXVK name them after the program alone.
    func debugLogVariables(folder: URL, vulkan: VulkanChoice) -> [String: String] {
        let windowsFolder = WindowsPath.windowsPath(for: folder, inPrefix: prefix.directory)
        var env = [
            // <exe>_d3d11.log, _dxgi, _d3d10core, _d3d12, _nvngx, _nvapi
            "DXMT_LOG_PATH": windowsFolder,
            // <exe>_d3d9.log; replaces the "none" of dxvkVariables(), and does nothing when
            // DXVK is not used.
            "DXVK_LOG_LEVEL": "info",
            "DXVK_LOG_PATH": windowsFolder,
        ]
        if vulkan.direct3D12 == .vkd3dProton {
            // One file for the launch: only the game loads Direct3D 12, not Steam's helper,
            // so no second process of the launch empties it.
            env["VKD3D_LOG_FILE"] = WindowsPath.windowsPath(for: folder.appendingPathComponent(Self.vkd3dProtonLogName),
                                                            inPrefix: prefix.directory)
        }
        return env
    }

    /// KosmicKrisp's Debug logging files, set once the prefix's and the program's variables are
    /// in `env`: theirs win, and the driver that is checked is the one Wine will load, which
    /// `FINEWINE_VULKAN_DRIVER_PATH` (runtime patch 0095) may name instead of the runtime's.
    /// Mesa opens MESA_LOG_FILE for writing in every process that loads the driver (Steam's
    /// helper too). Only a driver that takes %n and %p (KosmicKrisp patch 0026) gets a file; an
    /// older one would make one shared file that each process empties, so it writes to stderr,
    /// the launch log.
    func addKosmicKrispLogFiles(to env: inout [String: String], folder: URL, vulkan: VulkanChoice) {
        guard vulkan.driver == .kosmickrisp, env["MESA_LOG_FILE"] == nil else { return }
        let perProcess: Bool
        if let path = env[Self.vulkanDriverPathVariable], !path.isEmpty {
            perProcess = WineRuntime.fileContains(URL(fileURLWithPath: path), marker: WineRuntime.kosmicKrispLogMarker)
        } else {
            perProcess = runtime.kosmicKrispLogsPerProcess
        }
        guard perProcess else { return }
        env["MESA_LOG_FILE"] = folder.path + "/" + Self.kosmicKrispLogPattern
        if env["MESA_KK_FAILED_MSL_DIR"] == nil {
            env["MESA_KK_FAILED_MSL_DIR"] = folder.appendingPathComponent(Self.kosmicKrispFailedShaderFolder).path
        }
    }

    /// "0" leaves out wineboot's "the configuration is being updated" window (runtime patch 0148).
    public static let winebootWaitVariable = "FINEWINE_WINEBOOT_WAIT"

    /// Turns off runtime patch 0014's do-nothing stand-in for the set-up programs of the Visual
    /// C++ and DirectX runtimes ("1"); "0" or unset keeps it.
    public static let noRedistStandInVariable = "FINEWINE_NO_REDIST_STANDIN"

    /// The Visual C++ 2015-2022 libraries the runtime has built in, loaded `native,builtin`:
    /// Microsoft's copy first when an installer put one in the prefix, Wine's otherwise.
    public static let visualCppLibraries = [
        "concrt140", "msvcp140", "msvcp140_1", "msvcp140_2", "msvcp140_atomic_wait",
        "msvcp140_codecvt_ids", "vccorlib140", "vcomp140", "vcruntime140", "vcruntime140_1",
    ]

    /// The entry `environment()` adds for `visualCppLibraries`, for the names it covers.
    static func defaultVisualCppEntry(_ names: [String]) -> String {
        names.joined(separator: ",") + "=n,b"
    }

    /// `overrides` with `names` taken out of FineWine's own Visual C++ entry (the entry is
    /// dropped when nothing is left in it). Other entries, the user's included, are kept.
    static func removingDefaultVisualCpp(_ names: Set<String>, from overrides: String) -> String {
        overrides.split(separator: ";", omittingEmptySubsequences: true).compactMap { entry -> String? in
            let parts = entry.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[1] == "n,b" else { return String(entry) }
            let libraries = parts[0].split(separator: ",").map(String.init)
            guard !libraries.isEmpty, libraries.allSatisfy(visualCppLibraries.contains) else { return String(entry) }
            let kept = libraries.filter { !names.contains($0) }
            return kept.isEmpty ? nil : defaultVisualCppEntry(kept)
        }.joined(separator: ";")
    }

    /// The variable that has Wine load another KosmicKrisp than the runtime's (runtime patch 0095).
    public static let vulkanDriverPathVariable = "FINEWINE_VULKAN_DRIVER_PATH"

    /// The names of the files Debug logging has written into a launch's folder.
    public static let vkd3dProtonLogName = "vkd3d-proton.log"
    public static let kosmicKrispLogPattern = "kosmickrisp-%n-%p.log"
    public static let kosmicKrispFailedShaderFolder = "kosmickrisp-failed-msl"

    /// The folder vkd3d-proton keeps its shader cache in, as a Windows path.
    public static let vkd3dProtonCacheVariable = "VKD3D_SHADER_CACHE_PATH"
    /// The folder KosmicKrisp keeps its pipeline archive in (a Mac path).
    public static let pipelineArchiveVariable = "FW_KK_PIPELINE_ARCHIVE_DIR"
    /// The folder Mesa keeps KosmicKrisp's compiled shaders in (a Mac path), and its limit.
    public static let mesaCacheVariable = "MESA_SHADER_CACHE_DIR"
    public static let mesaCacheSizeVariable = "MESA_SHADER_CACHE_MAX_SIZE"
    /// Per prefix. Mesa only takes what is used; a game that needs more evicts its oldest.
    public static let mesaCacheSize = "8G"
    /// Asks Metal for as many compiler threads as it can use, in KosmicKrisp.
    public static let maximumCompilationVariable = "FW_KK_MAX_CONCURRENT_COMPILATION"
    /// The folder Mesa reads its per-game settings from.
    public static let mesaSettingsFolderVariable = "DRIRC_CONFIGDIR"

    /// Whether a plan's program may use vkd3d-proton with its cache in the prefix, whose
    /// folder must then exist (`ShaderCaches.prepareVkd3dProtonDirectory`).
    public func usesVkd3dProtonCache(_ plan: LaunchPlan) -> Bool {
        plan.environment[Self.vkd3dProtonCacheVariable] == WindowsPath.windowsPath(
            for: ShaderCaches.vkd3dProtonDirectory(inPrefix: prefix.directory), inPrefix: prefix.directory)
    }

    /// What DXVK's Direct3D 9 is started with, beside its folder on `WINEDLLPATH`.
    func dxvkVariables() -> [String: String] {
        [
            // The runtime's MoltenVK reports the features DXVK will not start without
            // (Direct3D 9 uses none of them). DXVK's log files, which it would write next
            // to the game, are off.
            "FINEWINE_DXVK_FEATURES": "1",
            "DXVK_LOG_LEVEL": "none",
            // Its shader cache in the prefix, not next to the game (which may be in a Steam
            // library): there FineWine can find it to clear it.
            "DXVK_STATE_CACHE_PATH": WindowsPath.windowsPath(for: ShaderCaches.dxvkDirectory(inPrefix: prefix.directory),
                                                             inPrefix: prefix.directory),
        ]
    }

    // MARK: Variables of one program

    /// A program's own variables as they are used: names that are only set for the whole
    /// prefix (`EnvironmentVariable.isPrefixOnly`, the DualSense settings) are left out, and
    /// named in `dropped` for the launch log.
    public static func programVariables(_ program: Program) -> (kept: [EnvironmentVariable], dropped: [String]) {
        var kept: [EnvironmentVariable] = [], dropped: [String] = []
        for variable in program.environment {
            if EnvironmentVariable.isPrefixOnly(variable.name) {
                if !dropped.contains(variable.name) { dropped.append(variable.name) }
            } else {
                kept.append(variable)
            }
        }
        return (kept, dropped)
    }

    // MARK: GLDirect

    /// Whether the program runs its OpenGL through GLDirect with this runtime.
    public func usesGLDirect(_ program: Program) -> Bool {
        GLDirect.isActive(for: program, in: prefix, runtime: runtime)
    }

    /// What GLDirect adds to the program's environment (`env`, which has the prefix's and the
    /// program's own variables already, and keeps the last word for them): GLDirect's
    /// opengl32 beside the program before Wine's, DXVK's Direct3D 9 in the same process
    /// whatever the prefix's choice for Direct3D 9, no WineD3D renderer, and GLDirect's
    /// effect cache in the prefix.
    func addGLDirectEnvironment(to env: inout [String: String]) {
        guard let dxvk = runtime.direct3D9OnVulkanSpec else { return }
        let dxvkPath = runtime.root.appendingPathComponent(dxvk.dllPath).path
        let paths = (env["WINEDLLPATH"] ?? "").split(separator: ":").map(String.init).filter { $0 != dxvkPath && !$0.isEmpty }
        env["WINEDLLPATH"] = keepingVkd3dProtonFirst(([dxvkPath] + paths).joined(separator: ":"))
        // With DXVK chosen for the prefix these are set already; a value of the user's stays.
        for (name, value) in dxvkVariables() where env[name] == nil { env[name] = value }
        // MTLD3D_CONFIG is for mtld3d, which does not run now.
        if prefix.metadata.settings.direct3D9Backend == .mtld3d { env.removeValue(forKey: Self.mtld3dConfigVariable) }
        let existing = env["WINEDLLOVERRIDES"] ?? ""
        if !Self.overrideNames(existing).contains("opengl32") {
            env["WINEDLLOVERRIDES"] = [existing, "opengl32=n,b"].filter { !$0.isEmpty }.joined(separator: ";")
        }
        let d3d = env["WINE_D3D_CONFIG"] ?? ""
        if !d3d.lowercased().contains("renderer=") {
            env["WINE_D3D_CONFIG"] = [d3d, "renderer=no3d"].filter { !$0.isEmpty }.joined(separator: ",")
        }
        if env[GLDirect.cacheVariable] == nil {
            env[GLDirect.cacheVariable] = WindowsPath.windowsPath(for: GLDirect.cacheDirectory(inPrefix: prefix.directory),
                                                                  inPrefix: prefix.directory)
        }
    }

    /// The DLL names a `WINEDLLOVERRIDES` value sets, lower-cased.
    static func overrideNames(_ value: String) -> Set<String> {
        Set(value.split(separator: ";").flatMap { entry in
            entry.split(separator: "=").first.map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() } } ?? []
        })
    }

    // MARK: mtld3d

    /// mtld3d's settings, as `key=value;key=value` on top of its `mtld3d.conf`.
    public static let mtld3dConfigVariable = "MTLD3D_CONFIG"

    /// Where mtld3d writes its logs (one per process, the ten newest kept) for a prefix
    /// FineWine starts it in: mtld3d creates the folder itself.
    public static func mtld3dLogDirectory(inPrefix prefix: URL) -> URL {
        prefix.appendingPathComponent(".finewine-mtld3d-logs", isDirectory: true)
    }

    // MARK: Memory trace

    /// The environment variable naming the folder the runtime writes memory logs into, one file
    /// per process: every reservation, commit, decommit, release and mapping of 8 MB or more
    /// with the modules that asked for it, and totals every five seconds.
    public static let memoryTraceVariable = "FINEWINE_MEMORY_TRACE"

    // MARK: Game Mode

    /// The environment variable naming the file the runtime creates when a program first uses
    /// Direct3D or Vulkan, and the one naming the loader a program and its children run under.
    public static let gameMarkerVariable = "FINEWINE_GAME_MARKER"
    public static let loaderVariable = "FINEWINE_LOADER"

    /// The file that records that a program, or something it started, rendered with a GPU API.
    public func gameMarker(for program: Program) -> URL {
        prefix.directory.appendingPathComponent(".finewine-games", isDirectory: true)
            .appendingPathComponent("\(program.id.uuidString).rendered")
    }

    /// Whether to start the program as a game: it is a HoYoverse game or HoYoPlay (which only
    /// starts games), it or another entry for the same executable has rendered before (it, or a
    /// game its launcher started), or its executable imports a rendering API.
    ///
    /// macOS decides whether an app is a game when it starts, so the game a launcher starts can
    /// only be in Game Mode if the launcher was started as one. A launcher's own imports say
    /// nothing, and its marker only appears once the game has rendered, too late for that launch.
    public func isGame(_ program: Program) -> Bool {
        if SteamStandIn.appID(forWindowsPath: program.windowsPath) != nil { return true }
        let sameExecutable = prefix.metadata.programs.filter {
            $0.id != program.id && $0.windowsPath.caseInsensitiveCompare(program.windowsPath) == .orderedSame
        }
        for entry in [program] + sameExecutable
        where FileManager.default.fileExists(atPath: gameMarker(for: entry).path) { return true }
        guard let exe = WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory) else { return false }
        return PEImports.usesRenderingAPI(at: exe)
    }

    /// What Game Mode adds to a program's environment. macOS decides from the running
    /// executable whether an app is a game, so a game is run with the loader that says it is;
    /// every program is given the marker to create if it turns out to render after all.
    public func gameModeEnvironment(for program: Program) -> [String: String] {
        guard prefix.metadata.settings.gameMode, runtime.supports(.gameMode), runtime.hasGameLoader else { return [:] }
        var env = [Self.gameMarkerVariable: gameMarker(for: program).path]
        if isGame(program) { env[Self.loaderVariable] = WineRuntime.gameLoaderName }
        return env
    }

    // MARK: The program's bundle

    /// The variable naming the icon (.icns) of the program FineWine starts. The runtime starts
    /// each program from a bundle of its own (runtime patch 0024), with an identifier of its own
    /// (0147), which is what Screen Time counts and what Game Mode's notice takes its icon from;
    /// this icon goes into that bundle before the program starts.
    public static let appIconVariable = "FINEWINE_APP_ICON"

    /// Where FineWine keeps the icon it shows for a program, for the runtime to find
    /// (`PrefixService.storeProgramIcon`). Beside the runtime's bundles, in the prefix.
    public func programIconFile(for program: Program) -> URL {
        prefix.directory.appendingPathComponent(".finewine-apps/icons", isDirectory: true)
            .appendingPathComponent("\(program.id.uuidString).icns")
    }

    /// The variable that makes the runtime treat a program as DPI aware (Windows: "Override
    /// high DPI scaling behaviour: Application"). See `dpiAwareEnvironment`.
    public static let dpiAwareVariable = "FINEWINE_DPI_AWARE"

    /// The variable that turns the Mac alerts in place of Windows message boxes off (runtime 0103).
    public static let nativeMessageBoxesVariable = "FINEWINE_NATIVE_MESSAGE_BOXES"

    /// A game is run as DPI aware whether it says so or not. One that does not, in a prefix
    /// with a high DPI (a Retina prefix has 192), is told a screen half the size of the display
    /// modes it is offered and sizes its full-screen window by the mode, so the window comes
    /// out twice the screen (Portal). Only for a program that draws with a rendering API
    /// itself: a launcher that starts a game is a desktop program, and scaling is for those.
    public func dpiAwareEnvironment(for program: Program) -> [String: String] {
        guard let exe = WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory),
              PEImports.usesRenderingAPI(at: exe) else { return [:] }
        return [Self.dpiAwareVariable: "1"]
    }

    // MARK: Steam stand-in

    /// The Steam id to start the program with, if it is one that is started through the
    /// runtime's stand-in for Steam, the prefix allows it and the runtime has the stand-in.
    public func steamAppID(for program: Program) -> String? {
        guard prefix.metadata.settings.steamForHoYoverse, runtime.supports(.steamStandIn),
              runtime.steamStandIn != nil else { return nil }
        return SteamStandIn.appID(forWindowsPath: program.windowsPath)
    }

    /// The runtime's stand-in to start in place of the program, when the program is Paradox's
    /// dowser.exe, which cannot load on a Mac (`ParadoxDowser`), and the runtime has the stand-in.
    public func paradoxDowserStandIn(for program: Program) -> URL? {
        guard let standIn = runtime.paradoxDowserStandIn,
              let exe = WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory),
              ParadoxDowser.needsStandIn(at: exe) else { return nil }
        return standIn
    }

    /// The Steam app id of a program: the prefix's when Steam made it, else what the game's
    /// own files say (`SteamAppIDFinder`).
    public func realSteamAppID(for program: Program) -> String? {
        if let id = prefix.metadata.steamAppID, !id.isEmpty { return id }
        guard let exe = WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory) else { return nil }
        return SteamAppIDFinder.appID(forProgramAt: exe)
    }

    /// The fixes a game gets by itself, if the prefix allows it and the runtime has the switches.
    public func gameFixes(for program: Program) -> GameFixes {
        guard prefix.metadata.settings.gameFixes, runtime.supports(.compatSwitches),
              let id = realSteamAppID(for: program) else { return GameFixes() }
        return GameFixes.fixes(forSteamAppID: id)
    }

    /// The Unreal Engine settings the game gets by itself (`GameFixes.unrealEngine`), if the
    /// prefix allows game fixes. Unlike the switches, these need nothing from the runtime.
    public func unrealEngineSettings(for program: Program) -> UnrealEngineSettings? {
        guard prefix.metadata.settings.gameFixes, let id = realSteamAppID(for: program) else { return nil }
        return GameFixes.fixes(forSteamAppID: id).unrealEngine
    }

    /// What FineWine writes into, and takes out of, an Unreal Engine game's Engine.ini before
    /// it starts: the game's own fix and the prefix's shader settings. Nil for other programs.
    public func unrealEngineEdits(for program: Program, performanceCores: Int = HostMachine.performanceCores)
        -> (project: String, set: [(name: String, value: String)], remove: [(name: String, value: String)])? {
        guard let exe = WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory) else { return nil }
        let fix = unrealEngineSettings(for: program)
        guard let project = fix?.project ?? UnrealEngineProject.name(forProgramAt: exe) else { return nil }
        let settings = prefix.metadata.settings
        var set = fix?.systemSettings ?? []
        var remove: [(name: String, value: String)] = []
        let skip = (name: Self.unrealSetupVariable, value: "0")
        if settings.skipUnrealShaderSetup { set.append(skip) } else { remove.append(skip) }
        let threads = (name: Self.unrealCompileThreadsVariable, value: String(max(1, performanceCores)))
        if settings.tuneShaderCompilation { set.append(threads) } else { remove.append(threads) }
        return (project, set, remove)
    }

    /// Unreal Engine's switch for its up-front pipeline compilation ("Setup in progress").
    public static let unrealSetupVariable = "r.ShaderPipelineCache.Enabled"
    /// Unreal Engine's thread count for compiling pipelines ahead of time.
    public static let unrealCompileThreadsVariable = "r.pso.PrecompileThreadPoolSize"

    /// Starts the runtime's dialog answerer beside a game whose start-up questions it answers
    /// (`GameFixes.startupDialogExecutables`): nil for every other program, and when the runtime
    /// has no answerer. It watches the game's programs and ends by itself once they have gone.
    public func dialogAnswererPlan(for program: Program) throws -> LaunchPlan? {
        let programs = gameFixes(for: program).startupDialogExecutables
        guard !programs.isEmpty, let answerer = runtime.dialogAnswerer else { return nil }
        return LaunchPlan(executable: try wine(), arguments: [answerer.path] + programs,
                          environment: environment(), workingDirectory: prefix.directory)
    }

    // MARK: Starting Wine ahead of time

    /// How long Wine stays ready, in seconds, after the last program in the prefix closed.
    public static let warmSeconds = 120

    /// Whether Wine is started ahead of time for this prefix: the setting is on, and Steam did
    /// not make the prefix. Steam waits for a prefix's Wine server to end before it counts a
    /// game as closed (`runForSteam`), and a server that stays ready would keep it waiting.
    public var startsWineAhead: Bool { Self.startsWineAhead(in: prefix, runtime: runtime) }

    /// The same rule for a prefix and the runtime it uses, for where no planner is at hand.
    public static func startsWineAhead(in prefix: Prefix, runtime: WineRuntime) -> Bool {
        prefix.metadata.settings.startWineAhead && (prefix.metadata.steamAppID ?? "").isEmpty
            && runtime.wineserverBinary != nil
    }

    /// The variables Wine's server reads when it starts, and that its programs must agree with:
    /// a program started without MSync cannot join a server that runs with it, and fails to
    /// start (server/msync.c, ntdll/unix/msync.c).
    public static let serverVariables = ["WINEMSYNC", "WINEMSYNC_QLIMIT"]

    /// What a server started with `environment` does with the `serverVariables`. MSync is on
    /// for any number but 0, as the server reads it.
    static func serverSettings(_ environment: [String: String]) -> [String] {
        let msync = environment["WINEMSYNC"].map { (Int($0.trimmingCharacters(in: .whitespaces)) ?? 0) != 0 } ?? false
        return [msync ? "1" : "0", environment["WINEMSYNC_QLIMIT"] ?? ""]
    }

    /// Whether a launch can share the server that Wine started ahead of time runs: that server
    /// has the prefix's environment, and a program with its own MSync variables cannot join it.
    public func sharesWarmServer(_ plan: LaunchPlan) -> Bool {
        Self.serverSettings(plan.environment) == Self.serverSettings(environment())
    }

    /// Starts the prefix's Wine server so that it stays `warmSeconds` after the last program
    /// closed, together with Wine's own background processes. When a server is running
    /// already it changes nothing and exits with a status that is not 0.
    public func warmServerPlan() throws -> LaunchPlan {
        guard let server = runtime.wineserverBinary else {
            throw FineWineError(tr("error.runtime_no_wineserver", runtime.name))
        }
        // The server stays with the standard error it was given: that must not be a pipe the
        // app waits on.
        return LaunchPlan(executable: server, arguments: ["-p\(Self.warmSeconds)"], environment: environment(),
                          workingDirectory: prefix.directory, discardsOutput: true)
    }

    /// Runs nothing, so that Wine starts its own background processes (and brings the prefix up
    /// to date after the runtime changed) before a program is started. As for an update, the
    /// offer to download Wine Mono and Wine Gecko is skipped (`addonOverrides`).
    /// It is run to its end (the background processes keep its standard output and error, so
    /// it discards them), so that nothing of it is still starting when Wine is ended for a copy.
    public func warmUpPlan() throws -> LaunchPlan {
        var env = environment()
        env["WINEDLLOVERRIDES"] = (env["WINEDLLOVERRIDES"].map { $0 + ";" } ?? "") + addonOverrides
        return LaunchPlan(executable: try wine(), arguments: ["cmd", "/c", "exit"], environment: env,
                          workingDirectory: prefix.directory, discardsOutput: true)
    }

    /// Runs a program installed in the prefix.
    ///
    /// With `memoryTraceFolder`, the runtime writes a memory log for the program and everything
    /// it starts into that folder: its large allocations with their likely callers, and running
    /// totals with the memory footprint (see `memoryTraceVariable`).
    public func plan(for program: Program, memoryTraceFolder: URL? = nil) throws -> LaunchPlan {
        var arguments = [program.windowsPath]
        // What the game needs on its command line (GameFixes.launchArguments), before the
        // program's own arguments.
        if prefix.metadata.settings.gameFixes {
            arguments += GameFixes.launchArguments(forWindowsPath: program.windowsPath)
                .filter { !program.arguments.contains($0) }
        }
        arguments += program.arguments

        let windowsDirectory = program.workingDirectory.isEmpty
            ? WindowsPath.directory(program.windowsPath) : program.workingDirectory
        var cwd = WindowsPath.macURL(for: windowsDirectory, inPrefix: prefix.directory)
        var isDir: ObjCBool = false
        if let dir = cwd, !(FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue) {
            cwd = nil
        }
        let variables = Self.programVariables(program)
        var notes = variables.dropped.map {
            "FineWine: left out \($0) from this program's variables: it is set for the whole prefix only (its Configuration)."
        }
        var (env, droppedDLSS) = environmentAndDLSSDrop(extra: variables.kept)
        notes += vulkanChoice().notes + graphicsFallbackNotes
        if usesGLDirect(program) {
            addGLDirectEnvironment(to: &env)
            notes.append("FineWine: OpenGL through Direct3D 9 (GLDirect) with DXVK")
        } else if program.openGLThroughDirect3D9 {
            notes.append("FineWine: OpenGL through Direct3D 9 is on, but not offered for this program with this runtime; Wine's OpenGL is used")
        }
        if let standIn = paradoxDowserStandIn(for: program) {
            arguments.insert(WindowsPath.windowsPath(for: standIn, inPrefix: prefix.directory), at: 0)
            notes.append(ParadoxDowser.note)
        }
        if let steamID = steamAppID(for: program) {
            arguments.insert(SteamStandIn.windowsPath, at: 0)
            for name in ["SteamGameId", "SteamAppId"] where env[name] == nil { env[name] = steamID }
        }
        // What the game is known to need (Proton's table). The prefix's and the program's own
        // variables keep the last word; a DLL the user has an override for is left alone.
        let fixes = gameFixes(for: program)
        for (name, value) in fixes.environment where env[name] == nil { env[name] = value }
        // The dialog answerer clicks the game's Windows message boxes. Shown as Mac alerts
        // (runtime 0103, the macMessageBoxes setting) there is no Windows box for it to find,
        // so a game it answers for keeps Windows ones.
        if !fixes.startupDialogExecutables.isEmpty, runtime.dialogAnswerer != nil,
           env[Self.nativeMessageBoxesVariable] == nil {
            env[Self.nativeMessageBoxesVariable] = "0"
        }
        if !fixes.dllOverrides.isEmpty {
            // A fix's order for a Visual C++ library replaces FineWine's own native-first one.
            let fixed = Set(fixes.dllOverrides.keys.map { $0.lowercased() })
            let existing = Self.removingDefaultVisualCpp(fixed, from: env["WINEDLLOVERRIDES"] ?? "")
            let named = Self.overrideNames(existing)
            let added = fixes.dllOverrides.sorted { $0.key < $1.key }
                .filter { !named.contains($0.key.lowercased()) }.map { "\($0.key)=\($0.value)" }
            if !added.isEmpty { env["WINEDLLOVERRIDES"] = ([existing] + added).filter { !$0.isEmpty }.joined(separator: ";") }
        }
        // What macOS calls the program: the name it is listed under here. The runtime uses
        // it for this executable only; anything the program starts names itself.
        if env["FINEWINE_APP_NAME"] == nil, env["FINEWINE_APP_EXE"] == nil {
            env["FINEWINE_APP_NAME"] = program.name
            env["FINEWINE_APP_EXE"] = WindowsPath.lastComponent(program.windowsPath)
            // And the icon it is shown with here, which the runtime puts into the bundle the
            // program is started from before it starts (runtime patch 0147).
            let icon = programIconFile(for: program)
            if env[Self.appIconVariable] == nil, FileManager.default.fileExists(atPath: icon.path) {
                env[Self.appIconVariable] = icon.path
            }
        }
        // The program's own variables keep the last word, as everywhere else.
        for (name, value) in gameModeEnvironment(for: program) where env[name] == nil { env[name] = value }
        for (name, value) in dpiAwareEnvironment(for: program) where env[name] == nil { env[name] = value }
        // How much the shader-compile overlay shows: the app-wide choice (Metal HUD window).
        for (name, value) in ShaderOverlay.environment where env[name] == nil { env[name] = value }
        if let memoryTraceFolder { env[Self.memoryTraceVariable] = memoryTraceFolder.path }
        // Nothing added above may bring DLSS requests back to KosmicKrisp.
        if Self.droppingDLSSUnderKosmicKrisp(&env, driverTakesRequests: runtime.kosmicKrispTakesMetalFXRequests) { droppedDLSS = true }
        if droppedDLSS { notes.append(Self.droppedDLSSNote) }
        return LaunchPlan(executable: try wine(), arguments: arguments,
                          environment: env, workingDirectory: cwd ?? prefix.directory, notes: notes)
    }

    /// Runs any executable or installer from the Mac filesystem inside the prefix.
    public func plan(forExecutableAt url: URL, arguments: [String] = []) throws -> LaunchPlan {
        let isInstallerPackage = url.pathExtension.lowercased() == "msi"
        let command = isInstallerPackage ? ["msiexec", "/i", url.path] : [url.path]
        return LaunchPlan(executable: try wine(), arguments: command + arguments,
                          environment: environment(), workingDirectory: url.deletingLastPathComponent(), notes: graphicsFallbackNotes)
    }

    public func plan(for tool: WineTool) throws -> LaunchPlan {
        LaunchPlan(executable: try wine(), arguments: tool.wineArguments,
                   environment: environment(), workingDirectory: prefix.directory, notes: graphicsFallbackNotes)
    }

    /// The DLLs turned off while Wine sets a prefix up or brings it up to date, so that it does
    /// not offer to download Wine Gecko or Wine Mono. A runtime that ships Wine Mono
    /// (`WineRuntime.hasWineMono`) keeps mscoree on: Wine then installs Mono's support package
    /// (the .NET registry and folders) from the runtime, with no dialog, which .NET programs and
    /// installers' .NET custom actions need (the Paradox Launcher's installer).
    public var addonOverrides: String {
        runtime.hasWineMono ? "mshtml=d" : "mscoree=d;mshtml=d"
    }

    public func plan(for action: WinebootAction) throws -> LaunchPlan {
        var env = environment()
        if action == .initialize || action == .update {
            // Setting a prefix up makes Wine offer to download Wine Mono (.NET) and Wine Gecko
            // (HTML) in dialogs that would sit behind FineWine's own progress display. Turning
            // the DLLs off for this one run skips the offer (`addonOverrides`).
            env["WINEDLLOVERRIDES"] = (env["WINEDLLOVERRIDES"].map { $0 + ";" } ?? "") + addonOverrides
        }
        // A new prefix gets FineWine's own "Setting up" panel, so wineboot's "the configuration
        // is being updated" window is left out (runtime patch 0148; a runtime without it
        // ignores the variable). Updates of an existing prefix still show it.
        if action == .initialize { env[Self.winebootWaitVariable] = "0" }
        var arguments = ["wineboot", action.rawValue]
        // On its own --shutdown only tells wineboot not to boot Windows again. The
        // end-session flag sends WM_QUERYENDSESSION and WM_ENDSESSION to the windows.
        if action == .shutdown { arguments.append("--end-session") }
        if action == .initialize, let setup = runtime.manifest.prefixSetup, !setup.isEmpty {
            arguments = setup.map { runtime.expand($0, prefix: prefix.directory) }
        }
        return LaunchPlan(executable: try wine(), arguments: arguments,
                          environment: env, workingDirectory: prefix.directory)
    }

    /// Imports a `.reg` file without showing any windows.
    public func plan(importingRegistryFile file: URL) throws -> LaunchPlan {
        LaunchPlan(executable: try wine(), arguments: ["regedit", "/S", file.path],
                   environment: environment(), workingDirectory: prefix.directory)
    }

    /// Stops every process in the prefix at once.
    public func killPlan() throws -> LaunchPlan {
        guard let server = runtime.wineserverBinary else {
            throw FineWineError(tr("error.runtime_no_wineserver", runtime.name))
        }
        return LaunchPlan(executable: server, arguments: ["-k"], environment: environment(),
                          workingDirectory: prefix.directory)
    }
}
