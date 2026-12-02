import XCTest
@testable import FineWineCore

final class ShaderPreparationTests: XCTestCase {
    var root: URL!
    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shaderprep-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    /// A list as KosmicKrisp writes it: a header line, then pipelines.
    func writeList(_ store: ShaderRecipeStore, name: String, machine: String, driver: String, keys: [String], time: Int = 100) throws {
        try FileManager.default.createDirectory(at: store.listsDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: store.libsDirectory, withIntermediateDirectories: true)
        var lines = ["{\"gpu\":\"Apple M3\",\"header\":1,\"kk\":\"\(driver)\",\"machine\":\"\(machine)\",\"name\":\"\(machine).local\",\"os\":\"26C\",\"time\":\(time)}"]
        for k in keys {
            lines.append("{\"cache\":\"dxmt/game.exe/com.apple.metal\",\"fn\":\"main\",\"icb\":0,\"k\":\"\(k)\",\"lib\":\"lib\(k)\",\"t\":\"c\",\"threads\":64}")
            try Data("{\"f\":1,\"m\":0,\"n\":1,\"v\":196610}\nZ".utf8).write(to: store.libsDirectory.appendingPathComponent("lib\(k).msl.z"))
        }
        try (lines.joined(separator: "\n") + "\n").write(to: store.listsDirectory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func testTheStampIsMadeAsKosmicKrispMakesIt() {
        // FNV-1a 64 of "<os build>|<gpu>", as bridge/mtl_compiler.m fw_rec_stamp; the file name
        // KosmicKrisp wrote for this Mac in the recording test was a58945dd5ae25ded.keys.
        XCTAssertEqual(ShaderPreparation.stamp(osBuild: "26C5056a", gpuName: "Apple M3"), "a58945dd5ae25ded")
        XCTAssertEqual(ShaderPreparation.machineID.count, 8)
    }

    func testOnlyPipelinesNotWarmHereAreCold() throws {
        let store = ShaderRecipeStore(root: root)
        try writeList(store, name: "aaaa0000-1-1.jsonl", machine: "aaaa0000", driver: "d1", keys: ["k1", "k2", "k3"])
        try writeList(store, name: "aaaa0000-2-2.jsonl", machine: "aaaa0000", driver: "d1", keys: ["k3", "k4"])
        XCTAssertEqual(store.recipes().map(\.key), ["k1", "k2", "k3", "k4"], "each pipeline once")
        store.markWarm(["k1", "k3"], stamp: "s1")
        XCTAssertEqual(store.coldRecipes(stamp: "s1").map(\.key), ["k2", "k4"])
        XCTAssertEqual(store.coldRecipes(stamp: "s2").count, 4, "another macOS build or GPU starts cold")
        store.forgetWarm()
        XCTAssertEqual(store.coldRecipes(stamp: "s1").count, 4)
    }

    func testUploadSendsOnlyThisMacsListsAndNothingTwice() throws {
        let store = ShaderRecipeStore(root: root.appendingPathComponent("local"))
        try writeList(store, name: "aaaa0000-1-1.jsonl", machine: "aaaa0000", driver: "d1", keys: ["k1", "k2"])
        try writeList(store, name: "bbbb0000-1-1.jsonl", machine: "bbbb0000", driver: "d1", keys: ["k9"])
        let sync = ShaderListSync(cloudRoot: root.appendingPathComponent("cloud"))
        let game = sync.cloudRoot.appendingPathComponent("steam-1")
        XCTAssertEqual(sync.upload(from: store, game: game, machine: "aaaa0000"), 3, "two libraries and one list")
        XCTAssertEqual(sync.upload(from: store, game: game, machine: "aaaa0000"), 0, "nothing again")
        XCTAssertFalse(FileManager.default.fileExists(atPath: game.appendingPathComponent("lists/bbbb0000-1-1.jsonl").path),
                       "another Mac's list is never sent back")
    }

    func testOffersNeedTheSameDriverAndTakingBringsListsAndLibraries() throws {
        let cloud = ShaderListSync(cloudRoot: root.appendingPathComponent("cloud"))
        let game = cloud.cloudRoot.appendingPathComponent("steam-1")
        let desktop = ShaderRecipeStore(root: root.appendingPathComponent("desktop"))
        try writeList(desktop, name: "dddd0000-5-1.jsonl", machine: "dddd0000", driver: "d1", keys: ["k1", "k2"], time: 500)
        try writeList(desktop, name: "dddd0000-6-1.jsonl", machine: "dddd0000", driver: "OLD", keys: ["k7"], time: 600)
        cloud.upload(from: desktop, game: game, machine: "dddd0000")

        let laptop = ShaderRecipeStore(root: root.appendingPathComponent("laptop"))
        try writeList(laptop, name: "1111aaaa-1-1.jsonl", machine: "1111aaaa", driver: "d1", keys: ["k1"])
        let offer = try XCTUnwrap(cloud.offer(for: laptop, game: game, machine: "1111aaaa", driver: "d1"))
        XCTAssertEqual(offer.files.map(\.lastPathComponent), ["dddd0000-5-1.jsonl"], "only lists of the same driver build")
        XCTAssertEqual(offer.pipelines, 1, "k1 is here already")
        XCTAssertEqual(offer.fromName, "dddd0000.local")
        XCTAssertNil(cloud.offer(for: laptop, game: game, machine: "1111aaaa", driver: "d2"))

        XCTAssertEqual(cloud.take(offer, into: laptop, game: game), 1)
        XCTAssertEqual(Set(laptop.recipes().map(\.key)), ["k1", "k2"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: laptop.libsDirectory.appendingPathComponent("libk2.msl.z").path))
        XCTAssertNil(cloud.offer(for: laptop, game: game, machine: "1111aaaa", driver: "d1"), "nothing left to offer")
    }

    func testTheGameFolderIsTheSteamAppIDOrTheName() {
        let sync = ShaderListSync(cloudRoot: root)
        var prefix = Prefix(metadata: PrefixMetadata(name: "My Game: 2"), directory: root)
        XCTAssertEqual(sync.gameFolder(for: prefix).lastPathComponent, "My-Game--2")
        prefix.metadata.steamAppID = "2417610"
        XCTAssertEqual(sync.gameFolder(for: prefix).lastPathComponent, "steam-2417610")
    }

    func testTheDriverOnlyGetsTheListFolderWhenASwitchIsOn() throws {
        let suite = UserDefaults(suiteName: "shaderprep-\(UUID().uuidString)")!
        let saved = ShaderPreparation.defaults
        ShaderPreparation.defaults = suite
        defer { ShaderPreparation.defaults = saved }
        XCTAssertFalse(ShaderPreparation.records, "off until the user turns it on")
        suite.set(true, forKey: ShaderPreparation.iCloudKey)
        XCTAssertTrue(ShaderPreparation.records, "either switch records")
        XCTAssertFalse(ShaderPreparation.prepares)
    }

    func testThePreparerShowsMetalTheGamesPathLengths() {
        let prefix = URL(fileURLWithPath: "/Users/me/Prefixes/Game")
        let cache = URL(fileURLWithPath: "/var/folders/ab/xyz/C/", isDirectory: true)
        let setting = ShaderRecipeStore.Setting(cacheFolder: "org.finewine.program/com.apple.metal",
                                                resourceFolder: "@prefix/.finewine-apps/program/game.app/Contents/Resources",
                                                modulesPath: "@cache//org.finewine.program/com.apple.metalfe")
        let p = ShaderPreparer.paths(for: setting, prefix: prefix, userCache: cache)
        XCTAssertEqual(p.resource, "/Users/me/Prefixes/Game/.finewine-apps/program/game.app/Contents/Resources")
        XCTAssertTrue(p.lengthMatches)
        XCTAssertEqual(p.cache.utf8.count, "/var/folders/ab/xyz/C//org.finewine.program/com.apple.metalfe".utf8.count,
                       "the modules path the game had")
        XCTAssertEqual((p.cache as NSString).standardizingPath, "/var/folders/ab/xyz/C/org.finewine.program/com.apple.metal",
                       "still the game's cache folder")

        // DXMT sets the path itself: then the modules path is the cache folder, as written.
        let dxmt = ShaderRecipeStore.Setting(cacheFolder: "dxmt/game.exe/com.apple.metal", resourceFolder: "/elsewhere",
                                             modulesPath: "@cache/dxmt/game.exe/com.apple.metal")
        let d = ShaderPreparer.paths(for: dxmt, prefix: prefix, userCache: cache)
        XCTAssertEqual(d.cache, "/var/folders/ab/xyz/C/dxmt/game.exe/com.apple.metal")
        XCTAssertEqual(d.resource, "/elsewhere")

        let short = ShaderRecipeStore.Setting(cacheFolder: "a/very/long/folder", modulesPath: "/x")
        XCTAssertFalse(ShaderPreparer.paths(for: short, prefix: prefix, userCache: cache).lengthMatches)
        let old = ShaderRecipeStore.Setting(cacheFolder: "org.finewine.program/com.apple.metal")
        XCTAssertEqual(ShaderPreparer.paths(for: old, prefix: prefix, userCache: cache).resource, nil, "lists from before: own paths")
    }
}
