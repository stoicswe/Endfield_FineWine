import Foundation

/// How a runtime provides one graphics backend: a folder of DLLs to put on Wine's DLL search
/// path, and the load order for each of them.
public struct GraphicsBackendSpec: Codable, Equatable, Sendable {
    /// Folder holding the backend's Wine DLL tree, relative to the runtime root (`lib/dxmt`).
    public var dllPath: String
    /// DLL name → load order in `WINEDLLOVERRIDES` form (`n,b`).
    public var overrides: [String: String]
    /// For a Vulkan driver's entry (`vulkan-kosmickrisp`): whether the driver carries out
    /// FineWine's MetalFX request, the one nvngx.dll records for DLSS in Direct3D 12 and Vulkan
    /// programs (`"metalfx": true`). Missing means it does not. Other entries leave it out.
    public var metalfx: Bool?

    public init(dllPath: String, overrides: [String: String], metalfx: Bool? = nil) {
        self.dllPath = dllPath
        self.overrides = overrides
        self.metalfx = metalfx
    }
}

/// A FineWine feature that needs support inside the runtime. A runtime that lists its
/// capabilities gets only those; the prefix settings for the rest are greyed out and nothing is
/// passed to the runtime for them. See docs/finewine-runtime-format.md.
public enum RuntimeCapability: String, CaseIterable, Codable, Sendable {
    /// MetalFX upscaling of a small picture, the render size, and the menu switch for it.
    case upscaling
    /// DLSS calls carried out by MetalFX.
    case dlss
    /// Reporting the GPU under other ids (`FINEWINE_GPU_*`).
    case gpuIdentity
    /// The choice of how a program goes full screen.
    case fullScreenModes
    case roundedWindows
    /// A second loader inside an app bundle that macOS takes for a game.
    case gameMode
    /// The stand-in for the Steam client.
    case steamStandIn
    /// Showing and hiding Metal's overlay while a program runs.
    case metalHUD
    /// MSync, the Mach-semaphore synchronisation.
    case msync
    /// FineWine's FEX and the settings it reads (`FEX_*`).
    case emulator
    case zeroPages
    /// Calling an anti-cheat kernel driver's callbacks, with a switch to stop it (runtime patch 0150).
    case aceCallbacks
    /// Windows icons redrawn in the Mac's shape for the Dock.
    case macIcons
    /// The Mac's open and save panels in place of Wine's file dialogs.
    case macFileDialogs
    /// Push buttons, check boxes, progress bars, scroll bars and the like drawn by AppKit, in
    /// light or dark (runtime patch 0103); goes with the "Match macOS" setting.
    case macControls
    /// Message boxes shown as Mac alerts (runtime patch 0103).
    case macMessageBoxes
    /// Pop-up menus as Mac menus and window menu bars in the Mac's menu bar (runtime patch 0107).
    case macMenus
    /// Taskbar progress and overlay icons on the Dock icon, balloon messages as notifications
    /// (runtime patch 0108).
    case macShell
    /// The Mac's colour and font panels for ChooseColor and ChooseFont (runtime patch 0109).
    case macPickers
    /// Live AppKit controls over Win32 push buttons, check boxes, radio buttons, progress bars
    /// and sliders (runtime patch 0110, experimental).
    case liveControls
    /// Wine's own progress windows as Mac panels (runtime patches 0130-0133).
    case macProgress
    /// Wine's own dialogs and programs in the Mac's system font (runtime patch 0137).
    case macSystemFont
    /// The two start-up workarounds for Honkai: Star Rail (runtime patch 0057).
    case starRailWorkarounds
    /// Proton's compatibility switches (heap behaviour, processor limit, hidden Wine exports…;
    /// runtime patch 0058), which the per-game fixes and two prefix settings use.
    case compatSwitches
    /// Raw mouse movement for games that capture the cursor (runtime patch 0070).
    case rawMouse
    /// The audio device's own buffer size when it is longer than Wine's period (runtime patch 0072).
    case audioDevicePeriod
    /// A game's gamma ramp put back after Cmd-Tab (runtime patch 0071).
    case restoreGamma
    /// A scaled Retina display switched to an unscaled mode while a game is full screen.
    case nativeDisplayMode
    /// DualSense controller settings (runtime patches 0084-0088).
    case dualSense
    /// The signature the runtime puts on FineWine's nvngx.dll is seen only in a prefix that
    /// opts in, so NVIDIA's Streamline can load the DLSS-to-MetalFX shim there (runtime patch
    /// 0099 plus the signing step in scripts/build-dxmt.sh; the `trustFineWineNVNGX` setting).
    case trustFineWineNVNGX
}

/// `runtime.json`: the description of a Wine build FineWine can run programs with. In a
/// FineWine runtime it is at the root of the build; for any other Wine build it can be alone in
/// a folder and say where the build is (`root`) and how it is started.
public struct RuntimeManifest: Codable, Equatable, Sendable {
    /// The newest `formatVersion` this app understands. Format 3 adds runner runtimes
    /// (`"kind": "runner"`, Seemless's runner contract v1); a Wine description in format 3 means
    /// what it means in format 2.
    public static let currentFormat = 3
    /// The `runnerProtocol` this app speaks with a runner (Seemless docs/spikes/finewine-runner.md §2A).
    public static let runnerProtocolVersion = 1

    public var id: String
    public var name: String
    /// FineWine's own version of this runtime build.
    public var version: String
    /// The Wine release it is based on.
    public var wineVersion: String
    /// The Mac-side architecture, e.g. `arm64`.
    public var architecture: String
    /// Graphics backends the runtime ships, keyed by `GraphicsBackend` raw value.
    public var graphics: [String: GraphicsBackendSpec]

    // What follows is format 2. Every field can be left out, and a description without them
    // means what it always did.

    /// The format the description is written in; a description for a newer app is refused.
    public var formatVersion: Int?
    /// Where the Wine build is, when it is not the folder of this file: an absolute path, or
    /// one starting with `~/`.
    public var root: String?
    /// The program that starts Wine, relative to the build (default `bin/wine`).
    public var loader: String?
    /// The Wine server, relative to the build (default `bin/wineserver`).
    public var server: String?
    /// Folders of Mac libraries, relative to the build (default `lib`).
    public var libraryPath: [String]?
    /// Variables every process gets. `${root}`, `${prefix}`, `${folder}` and `${home}` in a
    /// value are replaced. A prefix's own variables are set after these.
    public var environment: [String: String]?
    /// The FineWine features the runtime has (`RuntimeCapability`). Left out: all of them.
    public var capabilities: [String]?
    /// The arguments the loader sets a new prefix up with (default `wineboot --init`).
    public var prefixSetup: [String]?
    /// When the runtime was built, ISO 8601 in UTC (`2026-12-07T18:00:00Z`). FineWine's build
    /// writes it; the app uses it to tell which of two FineWine runtimes is the newer one.
    public var built: String?
    /// What it was built from, for people reading log bundles: FineWine's build writes the
    /// commit and the newest runtime patch (`FineWine 1fce10b, runtime patches to 0145`). The id
    /// stays the same from one nightly build to the next; this does not. Otherwise only read by
    /// `PrefixHealth`, for whether a known fix is in.
    public var source: String?

    // Format 3: runner runtimes.

    /// `"wine"` (or left out) for a Wine build; `"runner"` for a program that runs Windows
    /// programs somewhere else (a Seemless VM) through the runner contract.
    public var kind: String?
    /// For a runner: its executable, relative to `root`.
    public var runner: String?
    /// For a runner: the contract version it speaks; FineWine speaks 1.
    public var runnerProtocol: Int?
    /// Which of the keys a runner description may not have were in the file. Not written back.
    public var declaredWineKeys: [String] = []

    /// Whether this describes a runner and not a Wine build.
    public var isRunner: Bool { kind == "runner" }

    /// `built` as a date, when it is there and readable.
    public var builtDate: Date? { built.flatMap { ISO8601DateFormatter().date(from: $0) } }

    public init(id: String, name: String, version: String, wineVersion: String,
                architecture: String = "arm64", graphics: [String: GraphicsBackendSpec] = [:],
                formatVersion: Int? = nil, root: String? = nil, loader: String? = nil, server: String? = nil,
                libraryPath: [String]? = nil, environment: [String: String]? = nil,
                capabilities: [String]? = nil, prefixSetup: [String]? = nil, built: String? = nil,
                source: String? = nil) {
        self.id = id
        self.name = name
        self.version = version
        self.wineVersion = wineVersion
        self.architecture = architecture
        self.graphics = graphics
        self.formatVersion = formatVersion
        self.root = root
        self.loader = loader
        self.server = server
        self.libraryPath = libraryPath
        self.environment = environment
        self.capabilities = capabilities
        self.prefixSetup = prefixSetup
        self.built = built
        self.source = source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        wineVersion = try c.decodeIfPresent(String.self, forKey: .wineVersion) ?? ""
        architecture = try c.decodeIfPresent(String.self, forKey: .architecture) ?? "arm64"
        graphics = try c.decodeIfPresent([String: GraphicsBackendSpec].self, forKey: .graphics) ?? [:]
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion)
        root = try c.decodeIfPresent(String.self, forKey: .root)
        loader = try c.decodeIfPresent(String.self, forKey: .loader)
        server = try c.decodeIfPresent(String.self, forKey: .server)
        libraryPath = try c.decodeIfPresent([String].self, forKey: .libraryPath)
        environment = try c.decodeIfPresent([String: String].self, forKey: .environment)
        capabilities = try c.decodeIfPresent([String].self, forKey: .capabilities)
        prefixSetup = try c.decodeIfPresent([String].self, forKey: .prefixSetup)
        built = try? c.decodeIfPresent(String.self, forKey: .built)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        runner = try c.decodeIfPresent(String.self, forKey: .runner)
        runnerProtocol = try c.decodeIfPresent(Int.self, forKey: .runnerProtocol)
        declaredWineKeys = Self.wineOnlyKeys.filter { c.contains($0) }.map(\.stringValue)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(version, forKey: .version)
        if !isRunner {
            try c.encode(wineVersion, forKey: .wineVersion)
            try c.encode(architecture, forKey: .architecture)
            try c.encode(graphics, forKey: .graphics)
        }
        try c.encodeIfPresent(formatVersion, forKey: .formatVersion)
        try c.encodeIfPresent(root, forKey: .root)
        try c.encodeIfPresent(loader, forKey: .loader)
        try c.encodeIfPresent(server, forKey: .server)
        try c.encodeIfPresent(libraryPath, forKey: .libraryPath)
        try c.encodeIfPresent(environment, forKey: .environment)
        try c.encodeIfPresent(capabilities, forKey: .capabilities)
        try c.encodeIfPresent(prefixSetup, forKey: .prefixSetup)
        try c.encodeIfPresent(built, forKey: .built)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(kind, forKey: .kind)
        try c.encodeIfPresent(runner, forKey: .runner)
        try c.encodeIfPresent(runnerProtocol, forKey: .runnerProtocol)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, version, wineVersion, architecture, graphics, formatVersion, root, loader, server,
             libraryPath, environment, capabilities, prefixSetup, built, source, kind, runner, runnerProtocol
    }

    /// Keys only a Wine build's description may have (§2A.1: refused in a runner's).
    static let wineOnlyKeys: [CodingKeys] = [.loader, .server, .libraryPath, .environment, .graphics, .prefixSetup]

    /// Variables a description may not set: FineWine finds a prefix's processes by them.
    public static let reservedVariables = ["WINEPREFIX"]

    /// A path inside the build: relative, and not leading out of it.
    static func isInsidePath(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.hasPrefix("~") && !path.split(separator: "/").contains("..")
    }
}

public extension Array where Element == WineRuntime {
    /// The runtime a prefix that names `id` starts with: that one when it is here, else the one
    /// built into the app (`PrefixService.runtime(for:)` does the same). An update of the app
    /// brings a built-in runtime with a new id (finewine-11.21-1 became finewine-12.0-rc1-1),
    /// and prefixes made with the old one go on with the new one; so does a prefix whose
    /// runtime was removed or is on a drive that is not connected. The prefix keeps the id it
    /// names, so it goes back to that runtime when it is there again.
    func runtime(forPrefixRuntimeID id: String?) -> WineRuntime? {
        if let id, let own = first(where: { $0.id == id }) { return own }
        return first { $0.kind == .bundled }
    }
}

/// A Wine build FineWine can run programs with.
public struct WineRuntime: Equatable, Identifiable, Sendable {
    public enum Kind: String, Sendable {
        /// Installed under FineWine's own Runtimes folder.
        case managed
        /// The runtime inside FineWine.app itself. It is always there and cannot be removed.
        case bundled
        /// A Wine folder elsewhere on disk that the user pointed FineWine at.
        case external
    }

    public var manifest: RuntimeManifest
    /// The folder the description is in (or, without one, the folder that was added). It is
    /// the Wine build too unless the description names another place.
    public var folder: URL
    public var kind: Kind

    public var id: String { manifest.id }
    public var name: String { manifest.name }
    /// Whether this is a runner runtime (Seemless VM) and not a Wine build.
    public var isRunner: Bool { manifest.isRunner }

    /// `root` is the runtime's folder; the Wine build is there unless its description says
    /// otherwise.
    public init(manifest: RuntimeManifest, root: URL, kind: Kind) {
        self.manifest = manifest
        self.folder = root
        self.kind = kind
    }

    /// The Wine build: what the description names, or the runtime's own folder.
    public var root: URL {
        guard let named = manifest.root, !named.isEmpty else { return folder }
        return URL(fileURLWithPath: (named as NSString).expandingTildeInPath, isDirectory: true)
    }

    public static let wineBinaryNames = ["wine", "wine64"]
    public static let serverBinaryNames = ["wineserver", "wineserver-arm64"]

    /// The folder of the loader, where Wine's other tools are.
    public var binDirectory: URL {
        if let loader = manifest.loader, RuntimeManifest.isInsidePath(loader) {
            return root.appendingPathComponent(loader).deletingLastPathComponent()
        }
        return root.appendingPathComponent("bin", isDirectory: true)
    }

    private func executable(named: String?, defaults: [String]) -> URL? {
        if let named {
            guard RuntimeManifest.isInsidePath(named) else { return nil }
            let url = root.appendingPathComponent(named)
            return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
        }
        return defaults.map { root.appendingPathComponent("bin/\($0)") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// The `wine` loader, if the runtime has one.
    public var wineBinary: URL? { executable(named: manifest.loader, defaults: Self.wineBinaryNames) }

    /// The folders of Mac libraries the runtime's programs look in.
    public var libraryDirectories: [URL] {
        (manifest.libraryPath ?? ["lib"]).filter(RuntimeManifest.isInsidePath)
            .map { root.appendingPathComponent($0, isDirectory: true) }
    }

    /// Whether the runtime has a FineWine feature. One that does not list its capabilities is
    /// taken to have them all, as every runtime before the list existed did; a plain Wine
    /// folder with no description has none.
    public func supports(_ capability: RuntimeCapability) -> Bool {
        if isRunner { return false }
        return manifest.capabilities.map { $0.contains(capability.rawValue) } ?? true
    }

    public var capabilities: Set<RuntimeCapability> { Set(RuntimeCapability.allCases.filter(supports)) }

    /// A value from the description with its placeholders filled in.
    public func expand(_ value: String, prefix: URL) -> String {
        value.replacingOccurrences(of: "${root}", with: root.path)
            .replacingOccurrences(of: "${folder}", with: folder.path)
            .replacingOccurrences(of: "${prefix}", with: prefix.path)
            .replacingOccurrences(of: "${home}", with: NSHomeDirectory())
    }

    /// The copy of Wine's loader that macOS treats as a game: it is inside an app bundle whose
    /// Info.plist says so, beside the usual loader. The path is relative to the loader's folder.
    public static let gameLoaderName = "FineWine Game.app/Contents/MacOS/wine-game"

    /// Whether this runtime has that copy. Without it programs still run, just never in Game Mode.
    /// Whether the runtime can run 32-bit Windows programs: it has the 32-bit Windows side and
    /// the emulator's 32-bit front end (runtime patch 0043, FEX patch 0011).
    public var runs32BitPrograms: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: root.appendingPathComponent("lib/wine/i386-windows/ntdll.dll").path)
            && fm.fileExists(atPath: root.appendingPathComponent("lib/wine/aarch64-windows/xtajit.dll").path)
    }

    public var hasGameLoader: Bool {
        FileManager.default.isExecutableFile(
            atPath: root.appendingPathComponent("lib/wine/aarch64-unix/\(Self.gameLoaderName)").path)
    }

    /// The stand-in for the Steam client, if this runtime has it.
    public var steamStandIn: URL? {
        let url = root.appendingPathComponent(SteamStandIn.runtimePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Whether this runtime ships Wine Mono (scripts/build-wine-mono.sh), Wine's .NET, where Wine
    /// looks for it: share/wine/mono/wine-mono-<version> with the ARM64 libmono.
    public var hasWineMono: Bool {
        let mono = root.appendingPathComponent("share/wine/mono")
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: mono.path) else { return false }
        return entries.contains { name in
            name.hasPrefix("wine-mono-") && FileManager.default.fileExists(
                atPath: mono.appendingPathComponent(name).appendingPathComponent("bin/libmono-2.0-arm64.dll").path)
        }
    }

    /// The stand-in for Paradox's dowser.exe (`ParadoxDowser`), if this runtime has it.
    public var paradoxDowserStandIn: URL? {
        let url = root.appendingPathComponent(ParadoxDowser.runtimePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Where the dialog answerer is in a runtime, for each kind of Windows program, the one the
    /// app prefers first: the ARM64 one runs without the x64 emulator.
    public static let dialogAnswererPaths = [
        "lib/finewine/dialog-answerer/aarch64-windows/finewine-dialog-answerer.exe",
        "lib/finewine/dialog-answerer/x86_64-windows/finewine-dialog-answerer.exe",
        "lib/finewine/dialog-answerer/i386-windows/finewine-dialog-answerer.exe",
    ]

    /// The program that answers a game's start-up questions (`GameFixes.startupDialogExecutables`),
    /// if this runtime has it.
    public var dialogAnswerer: URL? {
        Self.dialogAnswererPaths.lazy.map { self.root.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    public var wineserverBinary: URL? { executable(named: manifest.server, defaults: Self.serverBinaryNames) }

    /// Whether this folder is CrossOver's (or a part of it) and not a Wine build of its own.
    /// CrossOver's `bin/wine` is a script that only works with CrossOver's bottles: started for
    /// a FineWine prefix it ignores the prefix and fails with "Unable to find the 'default'
    /// bottle". Its Wine also depends on the rest of CrossOver, so FineWine cannot use it.
    public var isCrossOver: Bool {
        let fm = FileManager.default
        if ["bin/cxbottle", "lib/perl/CXBottle.pm", "etc/CrossOver.conf"].contains(where: {
            fm.fileExists(atPath: root.appendingPathComponent($0).path)
        }) { return true }
        return root.resolvingSymlinksInPath().pathComponents.contains {
            $0.hasSuffix(".app") && $0.lowercased().hasPrefix("crossover")
        }
    }

    /// Reasons this runtime can't be used; empty when it looks complete.
    public func problems() -> [String] {
        if let format = manifest.formatVersion, format > RuntimeManifest.currentFormat {
            return [tr("runtime_problem.newer_format")]
        }
        if let kind = manifest.kind, kind != "wine", kind != "runner" {
            return [tr("runtime_problem.unknown_kind", kind)]
        }
        if isRunner { return runnerProblems() }
        if let named = manifest.root, !named.isEmpty {
            guard named.hasPrefix("/") || named.hasPrefix("~/") else { return [tr("runtime_problem.bad_path", named)] }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
                return [tr("runtime_problem.root_missing", root.path)]
            }
        }
        // CrossOver's own way in (bin/wine) cannot be used; a description that names another
        // loader in it has said how it is to be started instead.
        if isCrossOver, manifest.loader == nil { return [tr("runtime_problem.crossover")] }
        var problems: [String] = []
        for path in [manifest.loader, manifest.server].compactMap({ $0 }) + (manifest.libraryPath ?? [])
        where !RuntimeManifest.isInsidePath(path) {
            problems.append(tr("runtime_problem.bad_path", path))
        }
        for name in (manifest.environment ?? [:]).keys.sorted()
        where RuntimeManifest.reservedVariables.contains(name) || !EnvironmentVariable.isValidName(name) {
            problems.append(tr("runtime_problem.bad_variable", name))
        }
        if wineBinary == nil {
            problems.append(manifest.loader.map { tr("runtime_problem.named_missing", $0) } ?? tr("runtime_problem.wine_missing"))
        }
        if wineserverBinary == nil {
            problems.append(manifest.server.map { tr("runtime_problem.named_missing", $0) } ?? tr("runtime_problem.wineserver_missing"))
        }
        var isDir: ObjCBool = false
        let lib = root.appendingPathComponent("lib/wine").path
        if !FileManager.default.fileExists(atPath: lib, isDirectory: &isDir) || !isDir.boolValue {
            problems.append(tr("runtime_problem.lib_missing"))
        }
        return problems
    }

    public var isUsable: Bool { problems().isEmpty }

    /// The Direct3D 10/11 entry. The separate `dxvk-d3d9` entry does not provide this DXVK backend.
    public func graphicsSpec(for backend: GraphicsBackend) -> GraphicsBackendSpec? {
        backend == .wined3d ? nil : manifest.graphics[backend.rawValue]
    }

    public func offersGraphicsBackend(_ backend: GraphicsBackend) -> Bool {
        backend == .wined3d || graphicsSpec(for: backend) != nil
    }

    /// Keep the selected backend if available; otherwise prefer DXMT, then DXVK, then Wine's own.
    public func effectiveGraphicsBackend(for backend: GraphicsBackend) -> GraphicsBackend {
        if offersGraphicsBackend(backend) { return backend }
        if offersGraphicsBackend(.dxmt) { return .dxmt }
        return offersGraphicsBackend(.dxvk) ? .dxvk : .wined3d
    }

    /// The entry of `runtime.json`'s graphics list for DXVK's Direct3D 9 (scripts/build-dxvk.sh).
    public static let direct3D9OnVulkanKey = "dxvk-d3d9"
    /// Where the runtime keeps DXVK's Direct3D 9, if it has it: what the prefix setting
    /// "Direct3D 9 and older on Vulkan" needs.
    public var direct3D9OnVulkanSpec: GraphicsBackendSpec? { manifest.graphics[Self.direct3D9OnVulkanKey] }
    /// The entry for mtld3d, Direct3D 9 straight to Metal (scripts/build-mtld3d.sh).
    public static let direct3D9OnMetalKey = "mtld3d-d3d9"

    /// Where the runtime keeps what draws Direct3D 9 for `backend`, if it has it; nil for
    /// WineD3D, which is Wine's own and needs no entry.
    public func direct3D9Spec(for backend: Direct3D9Backend) -> GraphicsBackendSpec? {
        backend.runtimeKey.flatMap { manifest.graphics[$0] }
    }

    /// Whether the prefix setting can choose `backend` with this runtime.
    public func offers(_ backend: Direct3D9Backend) -> Bool {
        backend == .wined3d || direct3D9Spec(for: backend) != nil
    }

    // MARK: KosmicKrisp and vkd3d-proton

    /// The entry of `runtime.json`'s graphics list for KosmicKrisp, the second Vulkan driver
    /// (scripts/build-kosmickrisp.sh), and the driver's file in the entry's folder.
    public static let kosmicKrispKey = "vulkan-kosmickrisp"
    public static let kosmicKrispLibraryName = "libvulkan_kosmickrisp.dylib"
    /// The entry for vkd3d-proton's Direct3D 12 (scripts/build-vkd3d-proton.sh), and the files
    /// of it a 64-bit program loads, in the entry's folder.
    public static let vkd3dProtonKey = "vkd3d-proton-d3d12"
    public static let vkd3dProtonFiles = ["aarch64-windows/d3d12.dll", "aarch64-windows/d3d12core.dll"]

    /// Where Wine loads KosmicKrisp from whenever `FINEWINE_VULKAN_DRIVER` is `kosmickrisp`
    /// (runtime patch 0095): a fixed place in the runtime. Wine does not read `runtime.json`.
    public static let kosmicKrispFixedPath = "lib/kosmickrisp/" + kosmicKrispLibraryName

    /// The KosmicKrisp driver, if the runtime has it: the file in the fixed place Wine loads it
    /// from, or else the one in the folder of the runtime's entry. The fixed place counts
    /// without an entry, since Wine uses it then too, so that FineWine and Wine agree on
    /// whether a prefix runs on KosmicKrisp.
    public var kosmicKrispLibrary: URL? {
        let fm = FileManager.default
        let fixed = root.appendingPathComponent(Self.kosmicKrispFixedPath)
        if fm.fileExists(atPath: fixed.path) { return fixed }
        guard let spec = manifest.graphics[Self.kosmicKrispKey], RuntimeManifest.isInsidePath(spec.dllPath) else { return nil }
        let url = root.appendingPathComponent(spec.dllPath).appendingPathComponent(Self.kosmicKrispLibraryName)
        return fm.fileExists(atPath: url.path) ? url : nil
    }

    /// Whether the runtime's KosmicKrisp carries out the MetalFX request nvngx.dll records for
    /// DLSS (`"metalfx": true` in its `vulkan-kosmickrisp` entry, which scripts/build-kosmickrisp.sh
    /// writes for a driver built with that support). A driver without the entry, or with the
    /// flag missing or false, would misread the request, so DLSS stays off for Direct3D 12 and
    /// Vulkan programs on it.
    public var kosmicKrispTakesMetalFXRequests: Bool {
        manifest.graphics[Self.kosmicKrispKey]?.metalfx == true && kosmicKrispLibrary != nil
    }

    /// The text KosmicKrisp patch 0026 puts into the driver: its `MESA_LOG_FILE` then takes
    /// `%n` (program name) and `%p` (process id) and appends, so each process has its own file.
    public static let kosmicKrispLogMarker = "FineWine log files %n %p"

    /// Whether the runtime's KosmicKrisp writes one log file per process (`kosmicKrispLogMarker`
    /// is in the driver). An older driver would open a `MESA_LOG_FILE` named with `%n-%p` as it
    /// is, for every process, and each one would empty what the one before wrote.
    public var kosmicKrispLogsPerProcess: Bool {
        guard let library = kosmicKrispLibrary else { return false }
        return Self.fileContains(library, marker: Self.kosmicKrispLogMarker)
    }

    /// The answers of `fileContains`, by path, size and modification date, so that a launch
    /// does not read the driver again.
    private static let markerCache = LockedBox<[String: Bool]>([:])

    /// Whether the file's bytes contain `marker` (ASCII).
    static func fileContains(_ url: URL, marker: String) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? -1
        let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)\u{0}\(size)\u{0}\(date)\u{0}\(marker)"
        if let known = markerCache.get()[key] { return known }
        let found = (try? Data(contentsOf: url, options: .alwaysMapped))
            .map { $0.range(of: Data(marker.utf8)) != nil } ?? false
        markerCache.update { $0[key] = found }
        return found
    }

    /// The folder of Mesa's per-game settings that comes with the driver (`DRIRC_CONFIGDIR`),
    /// if the runtime has one. Mesa looks for them in the folder it was built for otherwise,
    /// which does not exist on a user's Mac.
    public var kosmicKrispSettingsFolder: URL? {
        guard let library = kosmicKrispLibrary else { return nil }
        let folder = library.deletingLastPathComponent().appendingPathComponent("drirc.d", isDirectory: true)
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir) && isDir.boolValue ? folder : nil
    }

    /// Where the runtime keeps vkd3d-proton, if it lists it and its files are there.
    public var vkd3dProtonSpec: GraphicsBackendSpec? {
        guard let spec = manifest.graphics[Self.vkd3dProtonKey], RuntimeManifest.isInsidePath(spec.dllPath) else { return nil }
        let folder = root.appendingPathComponent(spec.dllPath)
        let complete = Self.vkd3dProtonFiles.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        return complete ? spec : nil
    }

    /// Why this runtime cannot use `driver` on a Mac with macOS `macOSMajorVersion`; nil when
    /// it can. MoltenVK always can.
    public func unavailability(of driver: VulkanDriver,
                               macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        -> VulkanChoice.Unavailable? {
        guard driver == .kosmickrisp else { return nil }
        if kosmicKrispLibrary == nil { return .runtimeLacksIt }
        if macOSMajorVersion < VulkanDriver.kosmicKrispMinimumMacOS { return .macOSTooOld }
        return nil
    }

    /// Whether the prefix setting can choose `driver` with this runtime on this Mac.
    public func offers(_ driver: VulkanDriver,
                       macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) -> Bool {
        unavailability(of: driver, macOSMajorVersion: macOSMajorVersion) == nil
    }

    /// Whether the runtime has what draws Direct3D 12 for `backend`. vkd3d-proton also needs
    /// KosmicKrisp as the Vulkan driver, which `VulkanChoice` decides.
    public func offers(_ backend: Direct3D12Backend) -> Bool {
        backend == .vkd3d || vkd3dProtonSpec != nil
    }
}

/// Finds, adds and removes runtimes.
public struct RuntimeStore {
    public static let manifestName = "runtime.json"

    /// The folder of the runtime built into the app, inside its Resources.
    public static let bundledFolderName = "Runtime"

    public let paths: FineWinePaths
    /// Where the built-in runtime is, if the app has one.
    public let bundledRoot: URL?
    public let volumes: VolumeProviding
    private let fm = FileManager.default

    /// `bundledRoot` defaults to the running app's own; a development build run outside an app
    /// bundle, and the tests, have none.
    public init(paths: FineWinePaths,
                bundledRoot: URL? = Bundle.main.resourceURL?.appendingPathComponent(RuntimeStore.bundledFolderName, isDirectory: true),
                volumes: VolumeProviding = SystemVolumes()) {
        self.paths = paths
        self.bundledRoot = bundledRoot
        self.volumes = volumes
    }

    /// The runtime built into the app.
    public var bundled: WineRuntime? {
        guard let root = bundledRoot, let manifest = Self.readManifest(in: root) else { return nil }
        return WineRuntime(manifest: manifest, root: root, kind: .bundled)
    }

    /// The built-in runtime first, then managed ones, then external ones, each sorted by name.
    /// The first usable one is what a new prefix gets. An installed runtime with the built-in
    /// one's id is left out: the one in the app is the one that is used.
    public func list() -> [WineRuntime] {
        let all = listInstalled()
        guard let bundled else { return all }
        return [bundled] + all.filter { $0.id != bundled.id }
    }

    private func listInstalled() -> [WineRuntime] {
        var managed: [WineRuntime] = []
        var seenPaths = Set<String>()
        let dirs = (try? fm.contentsOfDirectory(at: paths.runtimes, includingPropertiesForKeys: nil)) ?? []
        for dir in dirs {
            guard let manifest = Self.readManifest(in: dir) else { continue }
            managed.append(WineRuntime(manifest: manifest, root: dir, kind: .managed))
            seenPaths.insert(dir.resolvingSymlinksInPath().path)
        }
        var externalMap: [String: WineRuntime] = [:]
        for path in externalPaths() {
            let root = URL(fileURLWithPath: path, isDirectory: true)
            let resPath = root.resolvingSymlinksInPath().path
            guard !seenPaths.contains(resPath) else { continue }
            let manifest = Self.readManifest(in: root) ?? Self.inferredManifest(for: root)
            externalMap[resPath] = WineRuntime(manifest: manifest, root: root, kind: .external)
            seenPaths.insert(resPath)
        }

        // Also discover runtimes on mounted volumes in <volume>/FineWine/Runtimes
        let mountedVolumes = volumes.mounted().filter { $0.root.standardizedFileURL.path != "/" }
        for vol in mountedVolumes {
            let driveRuntimesDir = Self.runtimesFolder(on: vol)
            let subdirs = (try? fm.contentsOfDirectory(at: driveRuntimesDir, includingPropertiesForKeys: nil)) ?? []
            for sub in subdirs {
                let resPath = sub.resolvingSymlinksInPath().path
                if !seenPaths.contains(resPath) {
                    if let manifest = Self.readManifest(in: sub) {
                        externalMap[resPath] = WineRuntime(manifest: manifest, root: sub, kind: .external)
                        seenPaths.insert(resPath)
                    }
                }
            }
        }

        let byName: (WineRuntime, WineRuntime) -> Bool = {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return managed.sorted(by: byName) + Array(externalMap.values).sorted(by: byName)
    }

    public func runtime(id: String) -> WineRuntime? { list().first { $0.id == id } }

    static func readManifest(in dir: URL) -> RuntimeManifest? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(manifestName)) else { return nil }
        return try? JSONDecoder().decode(RuntimeManifest.self, from: data)
    }

    /// A manifest for a plain Wine folder that has no `runtime.json`.
    static func inferredManifest(for root: URL) -> RuntimeManifest {
        RuntimeManifest(id: "external:" + root.standardizedFileURL.path,
                        name: root.lastPathComponent, version: "", wineVersion: "", capabilities: [])
    }

    // MARK: External runtimes

    public func externalPaths() -> [String] {
        guard let data = try? Data(contentsOf: paths.externalRuntimes),
              let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return list
    }

    /// Registers a Wine folder that stays where it is. Throws if it doesn't look like Wine.
    @discardableResult
    public func addExternal(_ root: URL) throws -> WineRuntime {
        let root = root.standardizedFileURL
        let manifest = Self.readManifest(in: root) ?? Self.inferredManifest(for: root)
        let runtime = WineRuntime(manifest: manifest, root: root, kind: .external)
        let problems = runtime.problems()
        guard problems.isEmpty else {
            throw FineWineError(tr("error.runtime_unusable", root.lastPathComponent, problems.joined(separator: " ")))
        }
        var list = externalPaths()
        if !list.contains(root.path) { list.append(root.path) }
        try writeExternal(list)
        return runtime
    }

    public func removeExternal(_ root: URL) throws {
        try writeExternal(externalPaths().filter { $0 != root.standardizedFileURL.path })
    }

    private func writeExternal(_ list: [String]) throws {
        try paths.ensureDirectories()
        try JSONEncoder().encode(list).write(to: paths.externalRuntimes, options: .atomic)
    }

    // MARK: Managed & Custom Placed runtimes

    /// Installs a runtime from an unpacked folder that has a `runtime.json`, by copying it into
    /// the Runtimes folder. A runtime with the same id is replaced.
    @discardableResult
    public func installManaged(from source: URL) throws -> WineRuntime {
        guard let manifest = Self.readManifest(in: source) else {
            throw FineWineError(tr("error.runtime_no_manifest", source.lastPathComponent))
        }
        try paths.ensureDirectories()
        let destination = paths.runtimes.appendingPathComponent(manifest.id, isDirectory: true)
        return try install(from: source, to: destination)
    }

    /// Installs a runtime into an arbitrary destination directory (e.g. on an external disk).
    /// If the destination is inside `paths.runtimes`, it is managed; otherwise it is registered
    /// as an external runtime so FineWine knows where it sits.
    @discardableResult
    public func install(from source: URL, to destination: URL) throws -> WineRuntime {
        guard let manifest = Self.readManifest(in: source) else {
            throw FineWineError(tr("error.runtime_no_manifest", source.lastPathComponent))
        }
        guard Self.isSafeIdentifier(manifest.id) else {
            throw FineWineError(tr("error.runtime_bad_id", manifest.id))
        }

        let parent = destination.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        try? paths.ensureDirectories()

        let destResolved = destination.resolvingSymlinksInPath().path
        let parentResolved = parent.resolvingSymlinksInPath().path
        let managedResolved = paths.runtimes.resolvingSymlinksInPath().path
        let isManaged = parentResolved == managedResolved
            || destination.standardizedFileURL.path.hasPrefix(paths.runtimes.standardizedFileURL.path)
        let kind: WineRuntime.Kind = isManaged ? .managed : .external

        let problems = WineRuntime(manifest: manifest, root: source, kind: kind).problems()
        guard problems.isEmpty else {
            throw FineWineError(tr("error.runtime_unusable", manifest.name, problems.joined(separator: " ")))
        }

        let staging = parent.appendingPathComponent(".installing-\(UUID().uuidString)", isDirectory: true)
        try FolderCopy.copy(source, to: staging)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: staging, to: destination)

        let installed = WineRuntime(manifest: manifest, root: destination, kind: kind)
        if isManaged {
            // Ensure managed destination is not lingering in external-runtimes.json
            let list = externalPaths().filter { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path != destResolved }
            try? writeExternal(list)
        } else {
            var list = externalPaths()
            let destPath = destination.path
            if !list.contains(destPath) && !list.contains(destResolved) {
                list.append(destPath)
                try writeExternal(list)
            }
        }
        return installed
    }

    /// Installs a runtime from `source` to a `RuntimePlace` (this Mac, external drive, or custom folder).
    @discardableResult
    public func install(from source: URL, to place: RuntimePlace, volumes: VolumeProviding = SystemVolumes()) throws -> WineRuntime {
        guard let manifest = Self.readManifest(in: source) else {
            throw FineWineError(tr("error.runtime_no_manifest", source.lastPathComponent))
        }
        guard let target = targetDirectory(for: place, runtimeID: manifest.id, volumes: volumes) else {
            throw FineWineError(tr("error.destination_unavailable"))
        }
        return try install(from: source, to: target)
    }

    /// Moves an existing runtime to another destination directory (e.g. moving between disks).
    @discardableResult
    public func move(runtime: WineRuntime, to destination: URL) throws -> WineRuntime {
        guard runtime.kind != .bundled else {
            throw FineWineError(tr("error.runtime_builtin_move"))
        }
        let destination = destination.standardizedFileURL
        guard runtime.folder.standardizedFileURL.path != destination.path else {
            return runtime
        }

        let oldFolder = runtime.folder
        let oldKind = runtime.kind

        let installed = try install(from: oldFolder, to: destination)

        // Clean up old location
        switch oldKind {
        case .managed:
            try? removeManaged(id: runtime.id)
        case .external:
            try? removeExternal(oldFolder)
            try? fm.removeItem(at: oldFolder)
        case .bundled:
            break
        }

        return installed
    }

    /// Moves an existing runtime to a `RuntimePlace` (e.g. another disk or custom folder).
    @discardableResult
    public func move(runtime: WineRuntime, to place: RuntimePlace, volumes: VolumeProviding = SystemVolumes()) throws -> WineRuntime {
        guard let target = targetDirectory(for: place, runtimeID: runtime.id, volumes: volumes) else {
            throw FineWineError(tr("error.destination_unavailable"))
        }
        return try move(runtime: runtime, to: target)
    }

    public func removeManaged(id: String) throws {
        guard Self.isSafeIdentifier(id) else { throw FineWineError(tr("error.runtime_not_managed", id)) }
        let dir = paths.runtimes.appendingPathComponent(id, isDirectory: true)
        guard fm.fileExists(atPath: dir.path) else { return }
        try fm.removeItem(at: dir)
    }

    /// Letters, digits, dot, dash and underscore only — safe as a single path component.
    static func isSafeIdentifier(_ id: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return !id.isEmpty && id != "." && id != ".." && id.unicodeScalars.allSatisfy(allowed.contains)
    }
}
