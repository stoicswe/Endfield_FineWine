import Foundation

/// What Settings > About says about the running FineWine build: what build-app.sh wrote into
/// Info.plist (BuildIdentity), and the macOS version and SDK the executable is built for, as
/// its LC_BUILD_VERSION load command records them.
public struct AppBuildDetails: Equatable, Sendable {
    public var identity: BuildIdentity
    /// CFBundleVersion.
    public var bundleVersion: String
    /// LSMinimumSystemVersion, else the executable's own minimum.
    public var minimumSystem: String?
    /// The SDK the executable is linked against ("26.0").
    public var sdk: String?
    /// The architectures the executable has, e.g. ["arm64"].
    public var architectures: [String]
    /// The architecture this process runs as.
    public var runningArchitecture: String
    public var bundleIdentifier: String?

    public init(identity: BuildIdentity, bundleVersion: String, minimumSystem: String?, sdk: String?,
                architectures: [String], runningArchitecture: String, bundleIdentifier: String?) {
        self.identity = identity
        self.bundleVersion = bundleVersion
        self.minimumSystem = minimumSystem
        self.sdk = sdk
        self.architectures = architectures
        self.runningArchitecture = runningArchitecture
        self.bundleIdentifier = bundleIdentifier
    }

    public static func of(bundle: Bundle = .main) -> AppBuildDetails {
        let info = bundle.infoDictionary ?? [:]
        let machO = bundle.executableURL.flatMap { MachOBuildInfo.read(from: $0) }
        let minimum = (info["LSMinimumSystemVersion"] as? String) ?? machO?.slices.first?.minimumOS
        return AppBuildDetails(identity: .of(bundle: bundle),
                               bundleVersion: info["CFBundleVersion"] as? String ?? "",
                               minimumSystem: minimum,
                               sdk: machO?.slices.first(where: { $0.architecture == runningArchitecture })?.sdk ?? machO?.slices.first?.sdk,
                               architectures: machO?.slices.map(\.architecture) ?? [],
                               runningArchitecture: runningArchitecture,
                               bundleIdentifier: bundle.bundleIdentifier)
    }

    public static var runningArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }
}

/// The architectures of a Mach-O file and, for each, the platform versions its LC_BUILD_VERSION
/// (or older LC_VERSION_MIN_MACOSX) load command names.
public struct MachOBuildInfo: Equatable, Sendable {
    public struct Slice: Equatable, Sendable {
        public var architecture: String
        public var minimumOS: String?
        public var sdk: String?
    }

    public var slices: [Slice]

    public static func read(from url: URL) -> MachOBuildInfo? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // The headers and load commands are at the start of each slice; 64 KB is plenty.
        guard let head = try? handle.read(upToCount: 64 * 1024) else { return nil }
        if let info = parse(head), !info.slices.isEmpty { return info }
        // A fat file: each slice's header is at its offset.
        guard let offsets = fatSlices(head), !offsets.isEmpty else { return nil }
        var slices: [Slice] = []
        for offset in offsets {
            guard (try? handle.seek(toOffset: offset)) != nil,
                  let data = try? handle.read(upToCount: 64 * 1024),
                  let slice = parse(data)?.slices.first else { continue }
            slices.append(slice)
        }
        return slices.isEmpty ? nil : MachOBuildInfo(slices: slices)
    }

    /// One thin Mach-O image at the start of `data`.
    public static func parse(_ data: Data) -> MachOBuildInfo? {
        let bytes = [UInt8](data)
        func u32(_ at: Int) -> UInt32? {
            guard at >= 0, at + 4 <= bytes.count else { return nil }
            return UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
        }
        guard let magic = u32(0) else { return nil }
        let headerSize: Int
        switch magic {
        case 0xFEEDFACF: headerSize = 32   // MH_MAGIC_64
        case 0xFEEDFACE: headerSize = 28   // MH_MAGIC
        default: return nil
        }
        guard let cpu = u32(4), let count = u32(16) else { return nil }
        var slice = Slice(architecture: architectureName(cpuType: cpu), minimumOS: nil, sdk: nil)
        var offset = headerSize
        for _ in 0..<min(Int(count), 4096) {
            guard let cmd = u32(offset), let size = u32(offset + 4), size >= 8 else { break }
            switch cmd {
            case 0x32:   // LC_BUILD_VERSION: platform, minos, sdk
                if let minos = u32(offset + 12), let sdk = u32(offset + 16) {
                    slice.minimumOS = versionString(minos)
                    slice.sdk = versionString(sdk)
                }
            case 0x24:   // LC_VERSION_MIN_MACOSX: version, sdk
                if slice.minimumOS == nil, let minos = u32(offset + 8), let sdk = u32(offset + 12) {
                    slice.minimumOS = versionString(minos)
                    slice.sdk = versionString(sdk)
                }
            default: break
            }
            offset += Int(size)
        }
        return MachOBuildInfo(slices: [slice])
    }

    /// The offsets of a fat (universal) file's slices.
    static func fatSlices(_ data: Data) -> [UInt64]? {
        let bytes = [UInt8](data)
        func be32(_ at: Int) -> UInt32? {
            guard at + 4 <= bytes.count else { return nil }
            return UInt32(bytes[at]) << 24 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 8 | UInt32(bytes[at + 3])
        }
        guard let magic = be32(0), magic == 0xCAFEBABE, let count = be32(4), count < 32 else { return nil }
        return (0..<Int(count)).compactMap { be32(8 + $0 * 20 + 8).map(UInt64.init) }
    }

    /// xxxx.yy.zz nibbles, the way the linker encodes versions ("26.0", "15.4.1").
    public static func versionString(_ value: UInt32) -> String {
        let major = value >> 16, minor = (value >> 8) & 0xFF, patch = value & 0xFF
        return patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }

    static func architectureName(cpuType: UInt32) -> String {
        switch cpuType {
        case 0x0100000C: return "arm64"
        case 0x01000007: return "x86_64"
        case 0x0000000C: return "arm"
        case 0x00000007: return "i386"
        default: return String(format: "cpu 0x%x", cpuType)
        }
    }
}

/// What Settings > About shows of one runtime: its runtime.json read again in full, so that the
/// fields the app does not otherwise use (components, kind) are there too. Older runtimes,
/// written before a field existed, simply have it empty.
public struct RuntimeBuildInfo: Equatable, Sendable {
    /// An upstream piece of the runtime, as runtime.json "components" records it
    /// (scripts/lib/runtime-components.sh).
    public struct Component: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var version: String?
        public var commit: String?

        /// "v1.4.2 · db660224".
        public var summary: String {
            var parts: [String] = []
            if let version, !version.isEmpty { parts.append(version) }
            if let commit, !commit.isEmpty { parts.append(String(commit.prefix(8))) }
            return parts.joined(separator: " · ")
        }
    }

    /// A graphics backend the runtime offers (a runtime.json "graphics" key), with the component
    /// it is made of when "components" names it.
    public struct Graphics: Equatable, Sendable, Identifiable {
        public var id: String
        public var component: Component?
    }

    /// Whether the runtime is a Wine build or a runner (format 3, `"kind": "runner"`).
    public enum Kind: String, Sendable {
        case wine, runner, unknown
    }

    public var id: String
    public var name: String
    public var version: String
    public var wineVersion: String
    public var architecture: String
    public var built: Date?
    public var builtText: String?
    public var source: String?
    public var formatVersion: Int?
    public var kind: Kind
    public var kindText: String?
    public var graphics: [Graphics]
    public var components: [Component]

    /// The graphics keys and the component each is made of.
    public static let graphicsComponents: [String: String] = [
        "dxmt": "dxmt",
        "vulkan-kosmickrisp": "kosmickrisp",
        "vkd3d-proton-d3d12": "vkd3d-proton",
        "dxvk-d3d9": "dxvk",
        "mtld3d-d3d9": "mtld3d",
        "gldirect": "gldirect",
        "moltenvk": "moltenvk",
    ]

    /// The order components are shown in; others follow by name.
    public static let componentOrder = ["wine", "fex", "moltenvk", "kosmickrisp", "dxmt", "vkd3d-proton", "dxvk",
                                        "mtld3d", "gldirect", "wine-mono", "steam-bridge", "ffmpeg", "gstreamer",
                                        "sdl2", "gnutls", "llvm-mingw"]

    public static func of(_ runtime: WineRuntime) -> RuntimeBuildInfo {
        let url = runtime.folder.appendingPathComponent(RuntimeStore.manifestName)
        let raw = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return make(manifest: runtime.manifest, raw: raw ?? [:])
    }

    /// From a runtime.json's decoded manifest and the same file as a plain dictionary.
    public static func make(manifest: RuntimeManifest, raw: [String: Any]) -> RuntimeBuildInfo {
        var components: [Component] = []
        if let list = raw["components"] as? [String: Any] {
            for (key, value) in list {
                guard let entry = value as? [String: Any] else { continue }
                components.append(Component(id: key, name: entry["name"] as? String ?? key,
                                            version: entry["version"] as? String, commit: entry["commit"] as? String))
            }
        }
        components.sort { a, b in
            let ia = componentOrder.firstIndex(of: a.id) ?? Int.max, ib = componentOrder.firstIndex(of: b.id) ?? Int.max
            return ia != ib ? ia < ib : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        let byID = Dictionary(components.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let graphics = manifest.graphics.keys.sorted().map { key in
            Graphics(id: key, component: graphicsComponents[key].flatMap { byID[$0] })
        }
        let kindText = raw["kind"] as? String
        let kind: Kind
        switch kindText {
        case nil, "wine": kind = .wine
        case "runner": kind = .runner
        default: kind = .unknown
        }
        return RuntimeBuildInfo(id: manifest.id, name: manifest.name, version: manifest.version,
                                wineVersion: manifest.wineVersion, architecture: manifest.architecture,
                                built: manifest.builtDate, builtText: manifest.built, source: manifest.source,
                                formatVersion: manifest.formatVersion, kind: kind, kindText: kindText,
                                graphics: graphics, components: components)
    }

    public init(id: String, name: String, version: String, wineVersion: String, architecture: String,
                built: Date?, builtText: String?, source: String?, formatVersion: Int?, kind: Kind,
                kindText: String?, graphics: [Graphics], components: [Component]) {
        self.id = id
        self.name = name
        self.version = version
        self.wineVersion = wineVersion
        self.architecture = architecture
        self.built = built
        self.builtText = builtText
        self.source = source
        self.formatVersion = formatVersion
        self.kind = kind
        self.kindText = kindText
        self.graphics = graphics
        self.components = components
    }

    /// Where a FineWine runtime keeps the licences of the libraries build-finewine-deps.sh built
    /// (with SOURCES.txt), for "Show in Finder".
    public static let licenseFolderPath = "share/finewine/licenses"

    public static func licenseFolder(in runtime: WineRuntime) -> URL? {
        let url = runtime.root.appendingPathComponent(licenseFolderPath, isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}
