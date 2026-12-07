import XCTest
@testable import FineWineCore

/// Runtimes from the releases page, the runtime kept when the app is updated, and the
/// question at a program's start (RuntimeReleases.swift).
final class RuntimeReleasesTests: XCTestCase {
    private func asset(_ name: String) -> ReleaseInfo.Asset {
        ReleaseInfo.Asset(name: name, size: 100, downloadURL: URL(string: "https://example.invalid/\(name)")!)
    }

    private func manifest(_ id: String, built: String? = nil) -> RuntimeManifest {
        RuntimeManifest(id: id, name: id, version: "1", wineVersion: "12.0", built: built)
    }

    func testRuntimeArchivesAreFoundOnReleasesNewestFirst() {
        let old = ReleaseInfo(tag: "3.3.0", name: "Endfield FineWine 3.3.0", publishedAt: Date(timeIntervalSince1970: 100),
                              assets: [asset("FineWine-3.3.0-abcdef12.zip"), asset("finewine-11.21-3.3.0.tar.xz"), asset("SHA256SUMS.txt")])
        let new = ReleaseInfo(tag: "3.4.0", name: "Endfield FineWine 3.4.0", publishedAt: Date(timeIntervalSince1970: 300),
                              assets: [asset("finewine-12.0-rc1-3.4.0.tar.xz"), asset("endfield-wine-modules.tar.gz")])
        let support = ReleaseInfo(tag: "support_3.3.x_20261207.4", name: "FineWine runtime (support/3.3.x)",
                                  publishedAt: Date(timeIntervalSince1970: 200),
                                  assets: [asset("finewine-11.21-support-3.3.x-20261207.4.tar.xz")])
        let draft = ReleaseInfo(tag: "3.5.0", name: "draft", isDraft: true, publishedAt: Date(timeIntervalSince1970: 400),
                                assets: [asset("finewine-12.0-3.5.0.tar.xz")])
        let nightly = ReleaseInfo(tag: "nightly_x", name: "nightly", publishedAt: Date(timeIntervalSince1970: 50),
                                  assets: [asset("finewine-11.21-3.3.0.tar.xz")])

        let list = RuntimeCatalog.downloads(from: [old, nightly, draft, support, new])
        XCTAssertEqual(list.map(\.id), ["finewine-12.0-rc1-3.4.0", "finewine-11.21-support-3.3.x-20261207.4", "finewine-11.21-3.3.0"])
        XCTAssertEqual(list.last?.release.tag, "3.3.0", "a runtime on two releases comes from the newer")
        XCTAssertEqual(list.last?.checksums?.name, "SHA256SUMS.txt")
        XCTAssertTrue(list[1].isSupportBuild)
        XCTAssertFalse(list[0].isSupportBuild)
    }

    func testOnlySafeRuntimeArchiveNamesCount() {
        XCTAssertEqual(RuntimeCatalog.runtimeID(fromAsset: "finewine-12.0-rc1-3.4.0.tar.xz"), "finewine-12.0-rc1-3.4.0")
        XCTAssertNil(RuntimeCatalog.runtimeID(fromAsset: "endfield-wine-modules.tar.gz"))
        XCTAssertNil(RuntimeCatalog.runtimeID(fromAsset: "FineWine-3.4.0-abc.zip"))
        XCTAssertNil(RuntimeCatalog.runtimeID(fromAsset: "finewine-a b.tar.xz"))
        XCTAssertNil(RuntimeCatalog.runtimeID(fromAsset: "finewine-../x.tar.xz"))
    }

    /// Makes `<id>.tar.xz` the way build-finewine-runtime.sh archive does: one folder, `<id>`.
    private func archive(of root: URL, as id: String, in sandbox: Sandbox) throws -> URL {
        let out = sandbox.root.appendingPathComponent("\(id).tar.xz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-cJf", out.path, "-C", root.deletingLastPathComponent().path,
                         "-s", "|^\(root.lastPathComponent)|\(id)|", root.lastPathComponent]
        try tar.run()
        tar.waitUntilExit()
        XCTAssertEqual(tar.terminationStatus, 0)
        return out
    }

    func testADownloadedArchiveIsInstalledAsAManagedRuntime() throws {
        let sandbox = Sandbox()
        let id = "finewine-11.21-3.3.0"
        let built = sandbox.makeRuntime(manifest: manifest(id, built: "2026-11-30T12:00:00Z"))
        let file = try archive(of: built, as: id, in: sandbox)
        let store = RuntimeStore(paths: sandbox.paths, bundledRoot: nil)

        XCTAssertThrowsError(try RuntimeCatalog.install(archive: file, id: id, expectedSHA256: String(repeating: "0", count: 64), into: store),
                             "a wrong checksum is refused")
        let sum = try UpdateInstaller.sha256(of: file)
        let installed = try RuntimeCatalog.install(archive: file, id: id, expectedSHA256: sum, into: store)
        XCTAssertEqual(installed.kind, .managed)
        XCTAssertEqual(installed.folder, sandbox.paths.runtimes.appendingPathComponent(id, isDirectory: true))
        XCTAssertTrue(installed.isUsable)
        XCTAssertEqual(store.list().map(\.id), [id])
        // Nothing is left of the unpacking.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: sandbox.paths.runtimes.path).filter { $0.hasPrefix(".") }
        XCTAssertEqual(leftovers, [])

        // An archive whose folder is another runtime than its name says is refused.
        XCTAssertThrowsError(try RuntimeCatalog.install(archive: file, id: "finewine-12.0-3.4.0", expectedSHA256: nil, into: store))
    }

    private func app(_ name: String, runtime id: String?, in sandbox: Sandbox) -> URL {
        let app = sandbox.root.appendingPathComponent("\(name)/FineWine.app", isDirectory: true)
        try! FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        if let id {
            sandbox.makeRuntime(at: app.appendingPathComponent("Contents/Resources/Runtime", isDirectory: true), manifest: manifest(id))
        }
        return app
    }

    func testAnUpdateKeepsTheRuntimeItReplaces() throws {
        let sandbox = Sandbox()
        let store = RuntimeStore(paths: sandbox.paths, bundledRoot: nil)
        let installed = app("old", runtime: "finewine-11.21-3.3.0", in: sandbox)

        // The same runtime in the new app: nothing to keep.
        XCTAssertNil(try store.keepBuiltInRuntime(ofReplacedApp: installed, newApp: app("same", runtime: "finewine-11.21-3.3.0", in: sandbox)))
        XCTAssertEqual(store.list(), [])

        let kept = try XCTUnwrap(try store.keepBuiltInRuntime(ofReplacedApp: installed, newApp: app("new", runtime: "finewine-12.0-rc1-3.4.0", in: sandbox)))
        XCTAssertEqual(kept.id, "finewine-11.21-3.3.0")
        XCTAssertEqual(kept.kind, .managed)
        XCTAssertTrue(kept.isUsable)
        // The old app is untouched (it is moved aside and trashed by the updater itself).
        XCTAssertNotNil(RuntimeStore.bundledManifest(ofApp: installed))
        // Again (an update retried): the kept one is used as it is.
        XCTAssertEqual(try store.keepBuiltInRuntime(ofReplacedApp: installed, newApp: app("new2", runtime: "finewine-12.0-rc1-3.4.0", in: sandbox))?.id,
                       "finewine-11.21-3.3.0")

        // The new app as the built-in runtime: the kept one is listed after it.
        let newApp = app("installed-new", runtime: "finewine-12.0-rc1-3.4.0", in: sandbox)
        let after = RuntimeStore(paths: sandbox.paths, bundledRoot: newApp.appendingPathComponent("Contents/Resources/Runtime"))
        XCTAssertEqual(after.list().map(\.id), ["finewine-12.0-rc1-3.4.0", "finewine-11.21-3.3.0"])
        XCTAssertEqual(after.list().first?.kind, .bundled)

        // An app without a runtime keeps nothing.
        XCTAssertNil(try store.keepBuiltInRuntime(ofReplacedApp: app("none", runtime: nil, in: sandbox), newApp: newApp))
    }

    func testAPrefixOnAnOlderRuntimeIsOfferedTheBuiltInOne() {
        let sandbox = Sandbox()
        func runtime(_ id: String, built: String?, _ kind: WineRuntime.Kind) -> WineRuntime {
            let root = sandbox.makeRuntime(manifest: manifest(id, built: built))
            return WineRuntime(manifest: manifest(id, built: built), root: root, kind: kind)
        }
        let builtIn = runtime("finewine-12.0-rc1-3.4.0", built: "2026-12-07T10:00:00Z", .bundled)
        let older = runtime("finewine-11.21-3.3.0", built: "2026-11-30T10:00:00Z", .managed)
        let newer = runtime("finewine-12.0-support-3.4.x-1", built: "2026-12-20T10:00:00Z", .managed)
        let other = runtime("crossover-wine", built: "2020-01-01T00:00:00Z", .managed)
        let runtimes = [builtIn, older, newer, other]
        func metadata(_ id: String?, neverAsk: Bool = false) -> PrefixMetadata {
            var m = PrefixMetadata(name: "Game", runtimeID: id)
            m.neverAskToUpgradeRuntime = neverAsk
            return m
        }

        XCTAssertEqual(RuntimeUpgrade.offer(for: metadata(older.id), among: runtimes)?.id, builtIn.id)
        XCTAssertNil(RuntimeUpgrade.offer(for: metadata(older.id, neverAsk: true), among: runtimes), "don't ask again")
        XCTAssertNil(RuntimeUpgrade.offer(for: metadata(builtIn.id), among: runtimes), "already on it")
        XCTAssertNil(RuntimeUpgrade.offer(for: metadata(newer.id), among: runtimes), "a newer runtime than the app's")
        XCTAssertNil(RuntimeUpgrade.offer(for: metadata(other.id), among: runtimes), "not a FineWine runtime")
        XCTAssertNil(RuntimeUpgrade.offer(for: metadata("finewine-gone-1"), among: runtimes), "gone: it runs on the built-in one already")
        XCTAssertNil(RuntimeUpgrade.offer(for: metadata(nil), among: runtimes))
        XCTAssertNil(RuntimeUpgrade.offer(for: metadata(older.id), among: [older]), "no built-in runtime")

        // A runtime from before "built" was written is dated by its runtime.json.
        let undated = runtime("finewine-11.21-1", built: nil, .managed)
        let file = undated.folder.appendingPathComponent(RuntimeStore.manifestName)
        try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: file.path)
        XCTAssertEqual(RuntimeUpgrade.offer(for: metadata(undated.id), among: [builtIn, undated])?.id, builtIn.id)
    }

    func testDontAskAgainIsKeptWithThePrefix() throws {
        var m = PrefixMetadata(name: "Game", runtimeID: "finewine-11.21-1")
        XCTAssertFalse(m.neverAskToUpgradeRuntime)
        m.neverAskToUpgradeRuntime = true
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(PrefixMetadata.self, from: encoder.encode(m))
        XCTAssertTrue(back.neverAskToUpgradeRuntime)

        // A file written before the setting existed asks.
        var json = try JSONSerialization.jsonObject(with: encoder.encode(m)) as! [String: Any]
        json.removeValue(forKey: "neverAskToUpgradeRuntime")
        let older = try decoder.decode(PrefixMetadata.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(older.neverAskToUpgradeRuntime)
    }

    func testBuiltIsReadFromRuntimeJSON() throws {
        let json = #"{"id":"finewine-12.0-rc1-3.4.0","name":"FineWine 12.0-rc1 (3.4.0)","version":"3.4.0","wineVersion":"12.0-rc1","built":"2026-12-07T18:00:00Z"}"#
        let m = try JSONDecoder().decode(RuntimeManifest.self, from: Data(json.utf8))
        XCTAssertEqual(m.builtDate, ISO8601DateFormatter().date(from: "2026-12-07T18:00:00Z"))
        let bad = try JSONDecoder().decode(RuntimeManifest.self, from: Data(#"{"id":"x","built":5}"#.utf8))
        XCTAssertNil(bad.built, "a damaged value does not make the runtime unreadable")
    }
}
