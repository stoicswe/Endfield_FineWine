import Foundation
import FineWineCore

/// `FineWine --prepare-shaders <lists folder> <Metal cache folder> [threads] [resource folder]
/// [modules path]`: builds the cold pipelines of one setting (`ShaderRecipeStore.Setting`, "-" for
/// a path a list did not record) with ShaderPreparer and exits. SIGTERM stops it between
/// pipelines; what was built by then stays marked warm.
enum PrepareShadersCommand {
    nonisolated(unsafe) static var stopRequested = false

    static func run(_ args: [String]) -> Int32 {
        guard args.count >= 2 else {
            FileHandle.standardError.write(Data("usage: FineWine --prepare-shaders <lists folder> <cache folder> [threads] [resource folder] [modules path]\n".utf8))
            return 2
        }
        signal(SIGTERM) { _ in PrepareShadersCommand.stopRequested = true }
        let store = ShaderRecipeStore(root: URL(fileURLWithPath: args[0], isDirectory: true))
        func path(_ i: Int) -> String? { args.count > i && args[i] != "-" ? args[i] : nil }
        let setting = ShaderRecipeStore.Setting(cacheFolder: args[1], resourceFolder: path(3), modulesPath: path(4))
        let threads = args.count > 2 ? Int(args[2]) ?? 2 : 2
        let prefix = store.root.deletingLastPathComponent()
        guard let userCache = ShaderCaches.darwinUserCacheDirectory(),
              let paths = ShaderPreparer.setUp(setting, prefix: prefix, userCache: userCache) else {
            print("prepare-shaders: could not point Metal at \(setting.cacheFolder)")
            return 1
        }
        if !paths.lengthMatches {
            print("prepare-shaders: the game's modules path is shorter than \(paths.cache); libraries will not be found by the game")
        }
        typealias GetPath = @convention(c) () -> Unmanaged<NSString>?
        if let get = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "MTLGetShaderCachePath") {
            print("prepare-shaders: Metal cache folder \(unsafeBitCast(get, to: GetPath.self)()?.takeUnretainedValue() ?? "?")")
        }
        print("prepare-shaders: resource folder \(paths.resource ?? "(own)")")
        let preparer = ShaderPreparer(store: store, setting: setting) { PrepareShadersCommand.stopRequested }
        let start = Date()
        let result = preparer.run(threads: threads) { print("prepare-shaders: \($0)") }
        // Metal stores what it compiled in its cache a moment later, on a queue of its own;
        // leaving at once loses the libraries' entries (seen: the library list stayed empty).
        Thread.sleep(forTimeInterval: Double(ProcessInfo.processInfo.environment["FW_PREPARE_SETTLE_S"] ?? "") ?? 3)
        print(String(format: "prepare-shaders: %d built, %d failed%@ in %.1f s", result.built, result.failed,
                     result.stopped ? ", stopped early" : "", Date().timeIntervalSince(start)))
        return 0
    }
}
