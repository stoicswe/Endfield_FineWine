import Foundation

/// The compiled shaders kept on disk for the programs of a prefix, and their removal.
///
/// Several things keep them. Metal keeps what it compiled per program that draws, by the
/// identity of the program, which for everything a FineWine runtime starts is one of its
/// loaders: these caches are shared by every prefix. DXMT (Direct3D 10 and 11) keeps one per
/// executable name. DXVK (Direct3D 9 on Vulkan) keeps one per executable, in the prefix when
/// FineWine starts it and, as DXVK does by itself, next to the executable otherwise. mtld3d
/// (Direct3D 9 on Metal) keeps `mtld3d_shaders.bin` next to the executable, with no setting to
/// move it. vkd3d-proton (Direct3D 12 on KosmicKrisp) keeps one file per program name, in the
/// prefix when FineWine starts it. KosmicKrisp itself keeps nothing on disk: its Mesa is built
/// with the shader cache, but the driver never opens one, and what Metal compiles for it is in
/// Metal's own caches. GLDirect (OpenGL on Direct3D 9, chosen per program) keeps its compiled effects in
/// the prefix, and they are also cleared when the runtime changes (`GLDirect.prepareCache`).
///
/// A cache is only ever a shortcut: removing one costs a recompilation the next time a game
/// runs (stutter while shaders are built again) and nothing else. They are cleared when a
/// prefix changes what Direct3D is drawn with, so that nothing built for the one path is
/// left for the other.
public struct ShaderCaches {
    /// macOS' per-user cache folder (`DARWIN_USER_CACHE_DIR`), where Metal and DXMT keep theirs.
    public var systemCacheDirectory: URL?

    public init(systemCacheDirectory: URL? = ShaderCaches.darwinUserCacheDirectory()) {
        self.systemCacheDirectory = systemCacheDirectory
    }

    /// The identities Metal knows a runtime's programs by: FineWine's two loaders (the one
    /// macOS takes for a game, and the plain one) and Wine's own.
    public static let loaderIdentifiers = ["org.finewine.game", "org.finewine.program", "org.winehq.wine"]
    /// What Metal keeps inside a program's cache folder.
    static let metalFolders = ["com.apple.metal", "com.apple.metalfe", "com.apple.gpuarchiver"]

    /// Where DXVK keeps its caches for a prefix (`DXVK_STATE_CACHE_PATH`): one folder deep, as
    /// DXVK creates the folder itself but not its parents.
    public static func dxvkDirectory(inPrefix prefix: URL) -> URL {
        prefix.appendingPathComponent(".finewine-dxvk-cache", isDirectory: true)
    }

    /// Where vkd3d-proton keeps its caches for a prefix (`VKD3D_SHADER_CACHE_PATH`): one file
    /// per program name. vkd3d-proton does not create the folder; `prepareVkd3dProtonDirectory`
    /// does. Without the variable it would write next to the game.
    public static func vkd3dProtonDirectory(inPrefix prefix: URL) -> URL {
        prefix.appendingPathComponent(".finewine-vkd3d-proton-cache", isDirectory: true)
    }

    /// Makes the folder for vkd3d-proton's caches, before a program that uses it starts.
    public static func prepareVkd3dProtonDirectory(inPrefix prefix: URL) {
        try? FileManager.default.createDirectory(at: vkd3dProtonDirectory(inPrefix: prefix), withIntermediateDirectories: true)
    }

    /// The file mtld3d keeps its shaders and pipelines in, in the executable's folder.
    public static let mtld3dCacheName = "mtld3d_shaders.bin"

    public static func darwinUserCacheDirectory() -> URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
    }

    /// Whether going from `old` to `new` changes what draws Direct3D in the prefix. The Vulkan
    /// driver and the Direct3D 12 backend are compared as they are used, not as they are
    /// stored: `planner` (the prefix's runtime, this Mac's macOS and the game that stays on
    /// MoltenVK) tells it for each set of settings, with its own `FINEWINE_VULKAN_DRIVER`.
    /// So a prefix pinned to MoltenVK whose setting changes clears nothing, and one whose
    /// variable changes the driver does.
    public static func rendererChanged(from old: PrefixSettings?, to new: PrefixSettings, planner: LaunchPlanner) -> Bool {
        guard let old else { return false }     // a new prefix has nothing cached
        if old.graphicsBackend != new.graphicsBackend || old.direct3D9Backend != new.direct3D9Backend { return true }
        let used = planner.vulkanChoice(for: old), next = planner.vulkanChoice(for: new)
        return used.driver != next.driver || used.direct3D12 != next.direct3D12
    }

    /// Everything that would be removed for `prefix`, whether or not it exists.
    public func locations(for prefix: Prefix) -> [URL] {
        // GLDirect's compiled effects (GLD_SHADER_CACHE), for programs that have it on.
        var out = [Self.dxvkDirectory(inPrefix: prefix.directory), GLDirect.cacheDirectory(inPrefix: prefix.directory),
                   Self.vkd3dProtonDirectory(inPrefix: prefix.directory)]
        for program in prefix.metadata.programs {
            guard let exe = WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory) else { continue }
            // DXVK by itself: <name without .exe>.dxvk-cache beside the executable
            out.append(exe.deletingPathExtension().appendingPathExtension("dxvk-cache"))
            // mtld3d: mtld3d_shaders.bin beside the executable, once per folder
            let mtld3d = exe.deletingLastPathComponent().appendingPathComponent(Self.mtld3dCacheName)
            if !out.contains(mtld3d) { out.append(mtld3d) }
            // DXMT: dxmt/<executable name>/
            if let system = systemCacheDirectory {
                out.append(system.appendingPathComponent("dxmt/\(exe.lastPathComponent)", isDirectory: true))
            }
        }
        if let system = systemCacheDirectory {
            for id in Self.loaderIdentifiers {
                for folder in Self.metalFolders {
                    out.append(system.appendingPathComponent("\(id)/\(folder)", isDirectory: true))
                }
            }
        }
        return out
    }

    /// Removes the caches of `prefix`'s programs, and Metal's, which every prefix shares.
    /// Returns what was there and is gone.
    @discardableResult
    public func clear(for prefix: Prefix) -> [URL] {
        let fm = FileManager.default
        var removed: [URL] = []
        for url in locations(for: prefix) where fm.fileExists(atPath: url.path) {
            if (try? fm.removeItem(at: url)) != nil { removed.append(url) }
        }
        return removed
    }
}
