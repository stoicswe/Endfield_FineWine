import Foundation
import Metal

/// Shader preparation: pipelines a game built are prepared again while the Mac is idle, so that
/// Metal finds them in its cache the next time the game asks; and, apart from that, the lists of
/// those pipelines can be shared between Macs through iCloud Drive.
///
/// KosmicKrisp (patch 0038) writes the lists into the prefix when `FW_KK_RECIPES_DIR` names a
/// folder (`ShaderRecipeStore`): every library's Metal source and compile options, and every
/// pipeline's description and Metal cache folder, plus which pipelines are already in Metal's
/// cache on this Mac's macOS build and GPU ("warm"). Preparing builds only the ones that are not
/// warm (`ShaderPreparer`), in a FineWine process of its own pointed at the game's Metal cache
/// folder. Both switches are app-wide and off until the user turns them on.
public enum ShaderPreparation {
    /// Prepare shaders in the background (when the Mac is plugged in and idle).
    public static let prepareKey = "PrepareShadersInBackground"
    /// Share the shader lists with the user's other Macs through iCloud Drive.
    public static let iCloudKey = "SyncShaderListsWithICloud"
    /// Where the switches are read from. Tests use a suite of their own.
    nonisolated(unsafe) public static var defaults: UserDefaults = .standard

    public static var prepares: Bool { defaults.bool(forKey: prepareKey) }
    public static var syncs: Bool { defaults.bool(forKey: iCloudKey) }
    /// Whether KosmicKrisp writes the lists: either switch needs them.
    public static var records: Bool { prepares || syncs }

    /// The variable that tells KosmicKrisp where the lists go.
    public static let recipesVariable = "FW_KK_RECIPES_DIR"

    public static func recipesDirectory(inPrefix prefix: URL) -> URL {
        prefix.appendingPathComponent(".finewine-shader-recipes", isDirectory: true)
    }

    /// FNV-1a 64, as KosmicKrisp hashes (bridge/mtl_compiler.m, fw_fnv).
    static func fnv(_ bytes: [UInt8], seed: UInt64 = 0xcbf29ce484222325) -> UInt64 {
        var h = seed
        for b in bytes { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }

    static func hex(_ h: UInt64) -> String { String(format: "%016llx", h) }

    /// The stamp warm pipelines are kept under: macOS build and GPU, as KosmicKrisp makes it.
    public static func stamp(osBuild: String, gpuName: String) -> String {
        hex(fnv(Array("\(osBuild)|\(gpuName)".utf8)))
    }

    public static var osBuild: String {
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        guard sysctlbyname("kern.osversion", &buf, &size, nil, 0) == 0 else { return "?" }
        return String(cString: buf)
    }

    /// This Mac's id in list file names, as KosmicKrisp makes it (hardware UUID, hashed).
    public static var machineID: String {
        var uuid = [UInt8](repeating: 0, count: 16)
        var wait = timespec(tv_sec: 0, tv_nsec: 0)
        var text = "unknown"
        if gethostuuid(&uuid, &wait) == 0 {
            text = NSUUID(uuidBytes: uuid).uuidString.lowercased()
        }
        return String(hex(fnv(Array(text.utf8))).prefix(8))
    }

    /// The build UUID of a Mach-O file (LC_UUID), for the driver a list was made with.
    public static func machOUUID(of url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count > 32 else { return nil }
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> String? in
            func u32(_ o: Int) -> UInt32 { raw.loadUnaligned(fromByteOffset: o, as: UInt32.self) }
            guard u32(0) == 0xfeedfacf else { return nil }      // thin 64-bit, as the runtime ships it
            let ncmds = Int(u32(16))
            var off = 32
            for _ in 0..<ncmds {
                guard off + 8 <= raw.count else { return nil }
                let cmd = u32(off), size = Int(u32(off + 4))
                if cmd == 0x1b, off + 24 <= raw.count {           // LC_UUID
                    return (0..<16).map { String(format: "%02x", raw[off + 8 + $0]) }.joined()
                }
                off += size
            }
            return nil
        }
    }
}

/// The lists KosmicKrisp writes into a prefix (see `ShaderPreparation`).
public struct ShaderRecipeStore {
    public let root: URL
    public init(root: URL) { self.root = root }

    public struct Header: Equatable {
        public var machine: String
        public var name: String
        public var os: String
        public var gpu: String
        public var driver: String
        public var time: Int
    }

    /// What a pipeline was built under, which a preparing process has to show Metal as well:
    /// Metal's cache folder (relative to the user cache folder when inside it), the game's main
    /// bundle resource folder ("@prefix/..." inside the prefix) and Metal's modules cache path
    /// ("@cache/..." inside the user cache folder). Metal hands the last two to its compiler as
    /// -working-directory and -fmodules-cache-path, and the length of that option text is part
    /// of every library's cache key: a library built under other paths is not found by the game
    /// (measured 2026-12-02). Lists from before KosmicKrisp recorded them have neither.
    public struct Setting: Hashable {
        public var cacheFolder: String
        public var resourceFolder: String?
        public var modulesPath: String?
        public init(cacheFolder: String, resourceFolder: String? = nil, modulesPath: String? = nil) {
            self.cacheFolder = cacheFolder
            self.resourceFolder = resourceFolder
            self.modulesPath = modulesPath
        }
    }

    public struct Recipe {
        public var key: String
        public var setting: Setting
        public var fields: [String: Any]
        public var cacheFolder: String { setting.cacheFolder }
    }

    public var libsDirectory: URL { root.appendingPathComponent("libs", isDirectory: true) }
    public var listsDirectory: URL { root.appendingPathComponent("lists", isDirectory: true) }
    public var warmDirectory: URL { root.appendingPathComponent("warm", isDirectory: true) }

    public func listFiles(fileManager: FileManager = .default) -> [URL] {
        ((try? fileManager.contentsOfDirectory(at: listsDirectory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func lines(of url: URL) -> [[String: Any]] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }

    public static func header(of url: URL) -> Header? {
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let first = text.split(separator: "\n").first,
              let d = (try? JSONSerialization.jsonObject(with: Data(first.utf8))) as? [String: Any],
              d["header"] != nil else { return nil }
        return Header(machine: d["machine"] as? String ?? "?", name: d["name"] as? String ?? "?",
                      os: d["os"] as? String ?? "?", gpu: d["gpu"] as? String ?? "?",
                      driver: d["kk"] as? String ?? "?", time: d["time"] as? Int ?? 0)
    }

    /// Every pipeline in the lists, once each.
    public func recipes() -> [Recipe] {
        var seen = Set<String>(), out: [Recipe] = []
        for file in listFiles() {
            for d in Self.lines(of: file) where d["header"] == nil {
                guard let key = d["k"] as? String, let cache = d["cache"] as? String, seen.insert(key).inserted else { continue }
                out.append(Recipe(key: key, setting: Setting(cacheFolder: cache, resourceFolder: d["res"] as? String,
                                                             modulesPath: d["mod"] as? String), fields: d))
            }
        }
        return out
    }

    public func warmFile(stamp: String) -> URL { warmDirectory.appendingPathComponent("\(stamp).keys") }

    public func warmKeys(stamp: String) -> Set<String> {
        guard let text = try? String(contentsOf: warmFile(stamp: stamp), encoding: .utf8) else { return [] }
        return Set(text.split(separator: "\n").map(String.init))
    }

    /// The pipelines not yet in Metal's cache on this macOS build and GPU.
    public func coldRecipes(stamp: String) -> [Recipe] {
        let warm = warmKeys(stamp: stamp)
        return recipes().filter { !warm.contains($0.key) }
    }

    public func markWarm(_ keys: [String], stamp: String) {
        guard !keys.isEmpty else { return }
        try? FileManager.default.createDirectory(at: warmDirectory, withIntermediateDirectories: true)
        let file = warmFile(stamp: stamp)
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((keys.joined(separator: "\n") + "\n").utf8))
    }

    /// Forgets what is warm, for when Metal's caches were cleared.
    public func forgetWarm() {
        try? FileManager.default.removeItem(at: warmDirectory)
    }

    /// A library's Metal source and compile options (libs/<key>.msl.z: a JSON line, then zlib).
    public func library(_ key: String) -> (source: String, version: UInt, mathMode: Int, functions: Int)? {
        guard let data = try? Data(contentsOf: libsDirectory.appendingPathComponent("\(key).msl.z")),
              let nl = data.firstIndex(of: 0x0a),
              let head = (try? JSONSerialization.jsonObject(with: data[..<nl])) as? [String: Any] else { return nil }
        let z = data[data.index(after: nl)...]
        // zlib: a 2-byte header and a 4-byte checksum around raw deflate, which Foundation reads.
        guard z.count > 6, let raw = try? (Data(z.dropFirst(2).dropLast(4)) as NSData).decompressed(using: .zlib) as Data,
              var text = String(data: raw, encoding: .utf8) else { return nil }
        if text.last == "\0" { text.removeLast() }
        return (text, (head["v"] as? NSNumber)?.uintValue ?? 0, (head["m"] as? NSNumber)?.intValue ?? 0,
                (head["f"] as? NSNumber)?.intValue ?? 0)
    }
}

/// Builds pipelines from the lists in this process, which must be set up for one setting first
/// (`setUp`), before Metal is used. Run by `FineWine --prepare-shaders`.
public final class ShaderPreparer {
    public let store: ShaderRecipeStore
    public let setting: ShaderRecipeStore.Setting
    private let stop: () -> Bool

    public init(store: ShaderRecipeStore, setting: ShaderRecipeStore.Setting, stop: @escaping () -> Bool) {
        self.store = store
        self.setting = setting
        self.stop = stop
    }

    /// The paths this process shows Metal for a setting: the cache folder written so that its
    /// length is the game's modules cache path's (Metal uses the cache folder as the modules path
    /// once it is set, and extra slashes keep it the same folder), and the resource folder.
    public struct Paths: Equatable {
        public var cache: String
        public var resource: String?
        /// False when the game's modules path is shorter than the cache folder can be written.
        public var lengthMatches: Bool
    }

    public static func paths(for setting: ShaderRecipeStore.Setting, prefix: URL, userCache: URL) -> Paths {
        let base = userCache.path.hasSuffix("/") ? String(userCache.path.dropLast()) : userCache.path
        let folder = setting.cacheFolder.hasPrefix("/") ? setting.cacheFolder : base + "/" + setting.cacheFolder
        let resource = setting.resourceFolder.map { r in
            r.hasPrefix("@prefix/") ? prefix.path + r.dropFirst("@prefix".count) : r
        }
        guard let mod = setting.modulesPath else { return Paths(cache: folder, resource: resource, lengthMatches: true) }
        let modules = mod.hasPrefix("@cache/") ? base + "/" + mod.dropFirst("@cache/".count) : mod
        let pad = modules.utf8.count - folder.utf8.count
        guard pad >= 0 else { return Paths(cache: folder, resource: resource, lengthMatches: false) }
        return Paths(cache: String(repeating: "/", count: pad) + folder, resource: resource, lengthMatches: true)
    }

    /// Shows Metal the setting's paths. Must run before this process uses Metal.
    public static func setUp(_ setting: ShaderRecipeStore.Setting, prefix: URL, userCache: URL) -> Paths? {
        let p = paths(for: setting, prefix: prefix, userCache: userCache)
        if let resource = p.resource { overrideMainResourcePath(resource) }
        guard setCacheFolder(p.cache, userCache: userCache) else { return nil }
        return p
    }

    /// Metal takes -working-directory from the main bundle's resource folder.
    static func overrideMainResourcePath(_ path: String) {
        guard let method = class_getInstanceMethod(Bundle.self, #selector(getter: Bundle.resourcePath)) else { return }
        typealias Getter = @convention(c) (AnyObject, Selector) -> NSString?
        let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let main = Bundle.main
        let block: @convention(block) (AnyObject) -> NSString? = { me in
            me === main ? path as NSString : original(me, #selector(getter: Bundle.resourcePath))
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// Metal's cache folder for this process (Metal's private MTLSetShaderCachePath, as DXMT
    /// uses it). A relative folder is inside the user cache folder, as KosmicKrisp records it.
    public static func setCacheFolder(_ folder: String, userCache: URL) -> Bool {
        let path = folder.hasPrefix("/") ? folder : userCache.appendingPathComponent(folder).path
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        typealias SetPath = @convention(c) (NSString) -> Void
        typealias GetPath = @convention(c) () -> Unmanaged<NSString>?
        guard let set = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "MTLSetShaderCachePath"),
              let get = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "MTLGetShaderCachePath") else { return false }
        unsafeBitCast(set, to: SetPath.self)(path as NSString)
        let now = unsafeBitCast(get, to: GetPath.self)()?.takeUnretainedValue() as String?
        return now.map { ($0 as NSString).standardizingPath == (path as NSString).standardizingPath } ?? false
    }

    public struct Result: Equatable { public var built = 0, failed = 0, skipped = 0, stopped = false }

    /// Builds the cold pipelines of this cache folder, `threads` at a time, and marks each one
    /// warm as it is done. Stops between pipelines when `stop` says so.
    public func run(threads: Int, log: (String) -> Void) -> Result {
        guard let device = MTLCreateSystemDefaultDevice() else { log("no Metal device"); return Result() }
        let stamp = ShaderPreparation.stamp(osBuild: ShaderPreparation.osBuild, gpuName: device.name)
        let todo = store.coldRecipes(stamp: stamp).filter { $0.setting == setting }
        log("\(todo.count) pipelines to prepare for \(setting.cacheFolder) (\(device.name), macOS \(ShaderPreparation.osBuild))")
        guard !todo.isEmpty, let compiler = try? device.makeCompiler(descriptor: MTL4CompilerDescriptor()) else { return Result() }

        let lock = NSLock()
        var result = Result()
        var libraries: [String: MTLLibrary] = [:]
        var warm: [String] = []
        func library(_ key: String) -> MTLLibrary? {
            lock.lock(); let have = libraries[key]; lock.unlock()
            if let have { return have }
            guard let lib = store.library(key) else { return nil }
            let options = MTLCompileOptions()
            if let v = MTLLanguageVersion(rawValue: lib.version) { options.languageVersion = v }
            if let m = MTLMathMode(rawValue: lib.mathMode) { options.mathMode = m }
            if let f = MTLMathFloatingPointFunctions(rawValue: lib.functions) { options.mathFloatingPointFunctions = f }
            let desc = MTL4LibraryDescriptor()
            desc.source = lib.source
            desc.options = options
            guard let made = try? compiler.makeLibrary(descriptor: desc) else { return nil }
            lock.lock(); libraries[key] = made; lock.unlock()
            return made
        }
        func function(_ lib: String?, _ name: String?) -> MTL4LibraryFunctionDescriptor? {
            guard let lib, let name, let library = library(lib) else { return nil }
            let fd = MTL4LibraryFunctionDescriptor()
            fd.name = name
            fd.library = library
            return fd
        }
        func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }

        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = max(1, threads)
        queue.qualityOfService = .background
        for recipe in todo {
            queue.addOperation {
                if self.stop() {
                    lock.lock(); result.stopped = true; lock.unlock()
                    return
                }
                let f = recipe.fields
                var ok = false
                if f["t"] as? String == "c", let fd = function(f["lib"] as? String, f["fn"] as? String) {
                    let d = MTL4ComputePipelineDescriptor()
                    d.computeFunctionDescriptor = fd
                    d.maxTotalThreadsPerThreadgroup = int(f["threads"])
                    d.supportIndirectCommandBuffers = MTL4IndirectCommandBufferSupportState(rawValue: int(f["icb"])) ?? .disabled
                    ok = (try? compiler.makeComputePipelineState(descriptor: d)) != nil
                } else if f["t"] as? String == "r", let vfd = function(f["vlib"] as? String, f["vfn"] as? String) {
                    let d = MTL4RenderPipelineDescriptor()
                    d.vertexFunctionDescriptor = vfd
                    var fragmentOK = true
                    if f["flib"] != nil {
                        if let ffd = function(f["flib"] as? String, f["ffn"] as? String) { d.fragmentFunctionDescriptor = ffd }
                        else { fragmentOK = false }
                    }
                    d.inputPrimitiveTopology = MTLPrimitiveTopologyClass(rawValue: UInt(int(f["topo"]))) ?? .unspecified
                    d.rasterSampleCount = int(f["samples"])
                    d.alphaToCoverageState = MTL4AlphaToCoverageState(rawValue: int(f["a2c"])) ?? .disabled
                    d.alphaToOneState = MTL4AlphaToOneState(rawValue: int(f["a2o"])) ?? .disabled
                    d.isRasterizationEnabled = int(f["raster"]) != 0
                    d.maxVertexAmplificationCount = int(f["amp"])
                    d.supportIndirectCommandBuffers = MTL4IndirectCommandBufferSupportState(rawValue: int(f["icb"])) ?? .disabled
                    for case let a as [NSNumber] in (f["ca"] as? [Any] ?? []) where a.count == 10 {
                        let att = d.colorAttachments[a[0].intValue]!
                        att.pixelFormat = MTLPixelFormat(rawValue: a[1].uintValue) ?? .invalid
                        att.writeMask = MTLColorWriteMask(rawValue: a[2].uintValue)
                        att.blendingState = MTL4BlendState(rawValue: a[3].intValue) ?? .disabled
                        att.sourceRGBBlendFactor = MTLBlendFactor(rawValue: a[4].uintValue) ?? .one
                        att.destinationRGBBlendFactor = MTLBlendFactor(rawValue: a[5].uintValue) ?? .zero
                        att.rgbBlendOperation = MTLBlendOperation(rawValue: a[6].uintValue) ?? .add
                        att.sourceAlphaBlendFactor = MTLBlendFactor(rawValue: a[7].uintValue) ?? .one
                        att.destinationAlphaBlendFactor = MTLBlendFactor(rawValue: a[8].uintValue) ?? .zero
                        att.alphaBlendOperation = MTLBlendOperation(rawValue: a[9].uintValue) ?? .add
                    }
                    ok = fragmentOK && (try? compiler.makeRenderPipelineState(descriptor: d)) != nil
                }
                lock.lock()
                if ok {
                    result.built += 1
                    warm.append(recipe.key)
                    if warm.count >= 64 { self.store.markWarm(warm, stamp: stamp); warm.removeAll() }
                } else {
                    result.failed += 1
                }
                lock.unlock()
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        store.markWarm(warm, stamp: stamp)
        return result
    }
}

/// The lists shared through iCloud Drive (a plain folder: FineWine is not signed for CloudKit).
/// Each list file is written once by one Mac and never changed afterwards, and each library file
/// is named by its content, so a Mac only ever adds files the other side does not have.
public struct ShaderListSync {
    public let cloudRoot: URL
    public init(cloudRoot: URL) { self.cloudRoot = cloudRoot }

    /// `~/Library/Mobile Documents/com~apple~CloudDocs/FineWine/Shader Lists`, when iCloud Drive is on.
    public static func defaultCloudRoot(fileManager: FileManager = .default) -> URL? {
        let drive = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard fileManager.fileExists(atPath: drive.path) else { return nil }
        return drive.appendingPathComponent("FineWine/Shader Lists", isDirectory: true)
    }

    /// The folder a game's lists are shared in: its Steam app id when it has one, else the
    /// prefix's name, which the user can give the same on both Macs.
    public func gameFolder(for prefix: Prefix) -> URL {
        let id: String
        if let app = prefix.metadata.steamAppID, !app.isEmpty { id = "steam-\(app)" }
        else {
            id = prefix.metadata.name.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined()
        }
        return cloudRoot.appendingPathComponent(id, isDirectory: true)
    }

    static func names(in folder: URL, suffix: String) -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(suffix) })
    }

    static func copy(_ from: URL, to: URL) -> Bool {
        try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = to.deletingLastPathComponent().appendingPathComponent(".\(to.lastPathComponent).part")
        try? FileManager.default.removeItem(at: tmp)
        guard (try? FileManager.default.copyItem(at: from, to: tmp)) != nil else { return false }
        return (try? FileManager.default.moveItem(at: tmp, to: to)) != nil
    }

    /// The libraries a list file names.
    static func libraries(of list: URL) -> Set<String> {
        var out = Set<String>()
        for d in ShaderRecipeStore.lines(of: list) {
            for k in ["lib", "vlib", "flib"] { if let v = d[k] as? String { out.insert(v) } }
        }
        return out
    }

    /// Copies this Mac's finished list files, and the libraries they name, that the cloud folder
    /// does not have yet. Lists of other Macs are never sent back. Returns how many files went up.
    @discardableResult
    public func upload(from store: ShaderRecipeStore, game: URL, machine: String) -> Int {
        let cloudLists = game.appendingPathComponent("lists"), cloudLibs = game.appendingPathComponent("libs")
        let haveLists = Self.names(in: cloudLists, suffix: ".jsonl")
        let haveLibs = Self.names(in: cloudLibs, suffix: ".msl.z")
        var sent = 0
        for list in store.listFiles() where list.lastPathComponent.hasPrefix(machine + "-") && !haveLists.contains(list.lastPathComponent) {
            // Libraries first: a list on the other Mac never names a library that is not there.
            var complete = true
            for lib in Self.libraries(of: list) where !haveLibs.contains("\(lib).msl.z") {
                let src = store.libsDirectory.appendingPathComponent("\(lib).msl.z")
                if Self.copy(src, to: cloudLibs.appendingPathComponent("\(lib).msl.z")) { sent += 1 } else { complete = false }
            }
            if complete, Self.copy(list, to: cloudLists.appendingPathComponent(list.lastPathComponent)) { sent += 1 }
        }
        return sent
    }

    /// Lists another Mac shared that this prefix does not have, made with the same driver build
    /// (only that one writes the same Metal source), newest first.
    public struct Offer: Equatable {
        public var files: [URL]
        public var fromName: String
        public var newest: Int
        public var pipelines: Int
    }

    public func offer(for store: ShaderRecipeStore, game: URL, machine: String, driver: String) -> Offer? {
        let local = Set(store.listFiles().map(\.lastPathComponent))
        let lists = game.appendingPathComponent("lists")
        let files = ((try? FileManager.default.contentsOfDirectory(at: lists, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jsonl" && !$0.lastPathComponent.hasPrefix(machine + "-") && !local.contains($0.lastPathComponent) }
        var chosen: [(URL, ShaderRecipeStore.Header)] = []
        for file in files {
            guard let header = ShaderRecipeStore.header(of: file), header.driver == driver else { continue }
            chosen.append((file, header))
        }
        guard !chosen.isEmpty else { return nil }
        let known = Set(store.recipes().map(\.key))
        var newKeys = Set<String>()
        for (file, _) in chosen {
            for d in ShaderRecipeStore.lines(of: file) {
                if let k = d["k"] as? String, !known.contains(k) { newKeys.insert(k) }
            }
        }
        guard !newKeys.isEmpty else { return nil }
        let newest = chosen.max { $0.1.time < $1.1.time }!
        return Offer(files: chosen.map(\.0).sorted { $0.lastPathComponent < $1.lastPathComponent },
                     fromName: newest.1.name, newest: newest.1.time, pipelines: newKeys.count)
    }

    /// Brings an offer's lists, and the libraries they name, into the prefix. Returns the lists taken.
    @discardableResult
    public func take(_ offer: Offer, into store: ShaderRecipeStore, game: URL) -> Int {
        let cloudLibs = game.appendingPathComponent("libs")
        let haveLibs = Self.names(in: store.libsDirectory, suffix: ".msl.z")
        var taken = 0
        for list in offer.files {
            var complete = true
            for lib in Self.libraries(of: list) where !haveLibs.contains("\(lib).msl.z") {
                if !Self.copy(cloudLibs.appendingPathComponent("\(lib).msl.z"), to: store.libsDirectory.appendingPathComponent("\(lib).msl.z")) {
                    complete = false     // not downloaded from iCloud yet: try again later
                }
            }
            if complete, Self.copy(list, to: store.listsDirectory.appendingPathComponent(list.lastPathComponent)) { taken += 1 }
        }
        return taken
    }
}
