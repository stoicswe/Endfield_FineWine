import XCTest
@testable import FineWineCore

/// Tag definitions in the preferences, tag ids in a prefix's metadata, and how they fare
/// through duplicate, move, snapshot and restore.
final class PrefixTagsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var tags: PrefixTagStore!
    private var base: URL!
    private var volumes: FakeVolumes!
    private var store: PrefixStore!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        suiteName = "fw-tags-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        tags = PrefixTagStore(defaults: defaults)
        LanguageManager.shared.selectedLanguage = .en

        base = realTemporaryDirectory().appendingPathComponent("fw-tags-\(UUID().uuidString)")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        volumes = FakeVolumes()
        volumes.list = [VolumeInfo(root: URL(fileURLWithPath: "/"), uuid: "STARTUP", name: "Macintosh HD",
                                   fileSystem: "apfs", isInternal: true)]
        let paths = FineWinePaths(root: base.appendingPathComponent("Support"), shortcuts: base.appendingPathComponent("Shortcuts"))
        store = PrefixStore(paths: paths, volumes: volumes)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? fm.removeItem(at: base)
    }

    @discardableResult
    private func plug(_ name: String, uuid: String) throws -> VolumeInfo {
        let root = base.appendingPathComponent("Volumes/\(name)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let volume = VolumeInfo(root: root, uuid: uuid, name: name, fileSystem: "apfs", isInternal: false)
        volumes.list.append(volume)
        try store.drives.use(volume)
        return volume
    }

    private func metadataFile(_ prefix: Prefix) -> URL { prefix.directory.appendingPathComponent(PrefixStore.metadataName) }

    // MARK: Model and store

    func testTagRoundTripsThroughDefaults() throws {
        let a = try tags.create(name: "  Favourites ", color: .red)
        let b = try tags.create(name: "Work", color: .blue)
        let c = try tags.create(name: "Old", color: .green)
        XCTAssertEqual(a.name, "Favourites")
        try tags.rename(b.id, to: "Gacha")
        tags.setColor(c.id, .purple)
        tags.moveUp(c.id)                                     // a c b
        XCTAssertEqual(tags.tags.map(\.id), [a.id, c.id, b.id])
        tags.moveDown(a.id)                                   // c a b
        XCTAssertEqual(tags.tags.map(\.id), [c.id, a.id, b.id])
        tags.moveUp(c.id)                                     // already first: unchanged
        tags.moveDown(b.id)                                   // already last: unchanged
        tags.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)   // b c a
        XCTAssertEqual(tags.tags.map(\.id), [b.id, c.id, a.id])
        tags.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)   // c a b
        XCTAssertEqual(tags.tags.map(\.id), [c.id, a.id, b.id])

        let again = PrefixTagStore(defaults: defaults)
        XCTAssertEqual(again.tags.map(\.id), [c.id, a.id, b.id])
        XCTAssertEqual(again.tags.map(\.name), ["Old", "Favourites", "Gacha"])
        XCTAssertEqual(again.tag(id: c.id)?.color, .purple)
        XCTAssertEqual(again.resolve([b.id, UUID(), c.id]).map(\.id), [c.id, b.id], "known tags, in tag order")
    }

    func testTagNameRules() throws {
        let tag = try tags.create(name: "Gacha", color: .pink)
        XCTAssertThrowsError(try tags.create(name: "   ", color: .red)) {
            XCTAssertEqual(($0 as? FineWineError)?.message, "The tag needs a name.")
        }
        XCTAssertThrowsError(try tags.create(name: String(repeating: "x", count: 33), color: .red))
        XCTAssertNoThrow(try tags.create(name: String(repeating: "y", count: 32), color: .red))
        XCTAssertThrowsError(try tags.create(name: "gACHA", color: .red)) {
            XCTAssertEqual(($0 as? FineWineError)?.message, "A tag named “gACHA” already exists.")
        }
        XCTAssertNoThrow(try tags.rename(tag.id, to: "GACHA"), "its own name in another case")
        XCTAssertEqual(tags.tag(id: tag.id)?.name, "GACHA")
        let other = try tags.create(name: "Other", color: .gray)
        XCTAssertThrowsError(try tags.rename(other.id, to: " gacha "))
        XCTAssertEqual(tags.tags.count, 3)
    }

    func testDamagedTagDataGivesNoTags() throws {
        defaults.set(Data("not json".utf8), forKey: PrefixTagStore.tagsKey)
        XCTAssertEqual(tags.tags, [])
        let id = UUID()
        let json = """
        [{"id":"\(id.uuidString)","name":"Neon","color":"chartreuse"},
         {"name":"No id","color":"red"},
         {"id":"\(UUID().uuidString)","name":"No colour"}]
        """
        defaults.set(Data(json.utf8), forKey: PrefixTagStore.tagsKey)
        XCTAssertEqual(tags.tags.map(\.name), ["Neon", "No colour"], "the entry without an id is dropped")
        XCTAssertEqual(tags.tags.map(\.color), [.gray, .gray])
        XCTAssertEqual(tags.tags.first?.id, id)
    }

    func testDeleteTagTombstonesAndCleansGroupKeys() throws {
        let keep = try tags.create(name: "Keep", color: .blue)
        let gone = try tags.create(name: "Gone", color: .red)
        let prefs = SidebarPreferences(defaults: defaults)
        prefs.collapsed = [.steam, .tag(gone.id), .tag(keep.id)]
        prefs.hidden = [.tag(gone.id), .other]
        tags.delete(gone.id)
        XCTAssertEqual(tags.tags.map(\.id), [keep.id])
        XCTAssertEqual(prefs.collapsed, [.steam, .tag(keep.id)])
        XCTAssertEqual(prefs.hidden, [.other])
        XCTAssertEqual(tags.deletedIDs, [gone.id])
        tags.delete(gone.id)
        XCTAssertEqual(defaults.stringArray(forKey: PrefixTagStore.deletedKey)?.count, 1, "recorded once")
    }

    // MARK: Metadata

    func testOldMetadataWithoutTagIDsLoads() throws {
        let dir = base.appendingPathComponent("old-prefix")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        // The shape a current file has, written before tags existed.
        let prefixID = UUID()
        let json = """
        {
          "createdAt" : "2026-11-20T10:00:00Z",
          "id" : "\(prefixID.uuidString)",
          "name" : "Steam Game",
          "profileID" : "generic",
          "programs" : [
            { "arguments" : [], "environment" : [], "id" : "\(UUID().uuidString)", "name" : "Game",
              "windowsPath" : "C:\\\\Game\\\\Game.exe", "workingDirectory" : "" }
          ],
          "runtimeID" : "fw",
          "settings" : \(String(decoding: try JSONEncoder().encode(PrefixSettings()), as: UTF8.self)),
          "steamAppID" : "1234"
        }
        """
        try Data(json.utf8).write(to: dir.appendingPathComponent(PrefixStore.metadataName))
        let prefix = try XCTUnwrap(store.load(directory: dir))
        XCTAssertEqual(prefix.id, prefixID)
        XCTAssertEqual(prefix.metadata.tagIDs, [])
        XCTAssertEqual(prefix.metadata.steamAppID, "1234")
        XCTAssertNil(prefix.metadata.appliedAppearance)
        XCTAssertEqual(prefix.metadata.programs.map(\.name), ["Game"])
        XCTAssertTrue(prefix.isSteamPrefix)
    }

    func testRequiredKeysStayRequired() throws {
        let dir = base.appendingPathComponent("no-programs")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = """
        {"createdAt":"2026-11-20T10:00:00Z","id":"\(UUID().uuidString)","name":"X",
         "settings":\(String(decoding: try JSONEncoder().encode(PrefixSettings()), as: UTF8.self))}
        """
        try Data(json.utf8).write(to: dir.appendingPathComponent(PrefixStore.metadataName))
        XCTAssertNil(store.load(directory: dir), "programs was required before tags and still is")
    }

    func testDamagedTagIDsDoNotHideThePrefix() throws {
        let prefix = try store.create(name: "Game", runtimeID: "fw")
        for damaged in [#""x""#, "[1,2]", #"["not-a-uuid"]"#, "{}"] {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: metadataFile(prefix))) as? [String: Any])
            object["tagIDs"] = try JSONSerialization.jsonObject(with: Data(damaged.utf8), options: .fragmentsAllowed)
            try JSONSerialization.data(withJSONObject: object).write(to: metadataFile(prefix))
            let loaded = try XCTUnwrap(store.load(directory: prefix.directory), damaged)
            XCTAssertEqual(loaded.metadata.tagIDs, [], damaged)
        }
        XCTAssertEqual(store.list().map(\.name), ["Game"])
    }

    func testTagIDsRoundTripAndDeduplicate() throws {
        let a = UUID(), b = UUID()
        var prefix = try store.create(name: "Game", runtimeID: "fw")
        prefix.metadata.tagIDs = [a, b, a]
        try store.save(prefix)
        XCTAssertTrue(try String(contentsOf: metadataFile(prefix), encoding: .utf8).contains("\"tagIDs\""))
        XCTAssertEqual(store.load(directory: prefix.directory)?.metadata.tagIDs, [a, b])
        XCTAssertEqual(try store.setTagIDs([b, b, a], for: prefix).metadata.tagIDs, [b, a])
    }

    // MARK: Store operations

    func testSetTagIDsReadsFreshMetadata() throws {
        let stale = try store.create(name: "Game", runtimeID: "fw")
        var newer = stale
        newer.metadata.settings.dpi = 192
        newer.metadata.programs = [Program(name: "Game", windowsPath: #"C:\Game.exe"#)]
        try store.save(newer)
        let tag = UUID()
        let updated = try store.setTagIDs([tag], for: stale)
        XCTAssertEqual(updated.metadata.tagIDs, [tag])
        XCTAssertEqual(updated.metadata.settings.dpi, 192)
        let loaded = try XCTUnwrap(store.prefix(id: stale.id))
        XCTAssertEqual(loaded.metadata.tagIDs, [tag])
        XCTAssertEqual(loaded.metadata.settings.dpi, 192, "the stale value did not write over newer settings")
        XCTAssertEqual(loaded.metadata.programs.map(\.name), ["Game"])
    }

    func testRemoveTagCleansEveryPrefix() throws {
        let tag = UUID(), other = UUID()
        let one = try store.setTagIDs([tag, other], for: try store.create(name: "One", runtimeID: "fw"))
        let two = try store.setTagIDs([tag], for: try store.create(name: "Two", runtimeID: "fw"))
        let three = try store.setTagIDs([other], for: try store.create(name: "Three", runtimeID: "fw"))
        let untouched = try Data(contentsOf: metadataFile(three))
        let dateBefore = try fm.attributesOfItem(atPath: metadataFile(three).path)[.modificationDate] as? Date

        let changed = store.removeTag(tag)
        XCTAssertEqual(Set(changed.map(\.id)), [one.id, two.id])
        XCTAssertEqual(store.prefix(id: one.id)?.metadata.tagIDs, [other])
        XCTAssertEqual(store.prefix(id: two.id)?.metadata.tagIDs, [])
        XCTAssertEqual(try Data(contentsOf: metadataFile(three)), untouched)
        XCTAssertEqual(try fm.attributesOfItem(atPath: metadataFile(three).path)[.modificationDate] as? Date, dateBefore)

        // a busy prefix is left for later
        let four = try store.setTagIDs([other], for: try store.create(name: "Four", runtimeID: "fw"))
        XCTAssertEqual(store.removeTag(other, except: [four.id]).map(\.id).sorted(by: { $0.uuidString < $1.uuidString }),
                       [one.id, three.id].sorted(by: { $0.uuidString < $1.uuidString }))
        XCTAssertEqual(store.prefix(id: four.id)?.metadata.tagIDs, [other])
    }

    func testPruneDeletedTagsKeepsUnknownIDs() throws {
        let deleted = try tags.create(name: "Gone", color: .red)
        let foreign = UUID()   // a tag of another Mac using the same drive
        let prefix = try store.setTagIDs([foreign, deleted.id], for: try store.create(name: "Game", runtimeID: "fw"))
        tags.delete(deleted.id)
        XCTAssertEqual(store.pruneDeletedTags(tags.deletedIDs).map(\.id), [prefix.id])
        XCTAssertEqual(store.prefix(id: prefix.id)?.metadata.tagIDs, [foreign])
        XCTAssertEqual(store.pruneDeletedTags(tags.deletedIDs), [], "nothing left to do")
        XCTAssertEqual(store.pruneDeletedTags([]), [])
    }

    // MARK: Copies

    func testDuplicateKeepsTags() throws {
        let tag = UUID()
        let prefix = try store.setTagIDs([tag], for: try store.create(name: "Game", runtimeID: "fw"))
        let copy = try store.duplicate(prefix, as: "Game copy")
        XCTAssertEqual(copy.metadata.tagIDs, [tag])
        XCTAssertEqual(store.prefix(id: copy.id)?.metadata.tagIDs, [tag])
    }

    func testMoveToDriveKeepsTags() throws {
        try plug("T7", uuid: "T7")
        let tag = UUID()
        let prefix = try store.setTagIDs([tag], for: try store.create(name: "Game", runtimeID: "fw"))
        let moved = try store.move(prefix, to: .drive("T7"))
        XCTAssertEqual(moved.place, .drive("T7"))
        XCTAssertEqual(store.prefix(id: prefix.id)?.metadata.tagIDs, [tag])
        XCTAssertEqual(store.prefix(id: prefix.id)?.place, .drive("T7"))
    }

    func testSnapshotRestoreAsNewKeepsTags() throws {
        let tag = UUID()
        let prefix = try store.setTagIDs([tag], for: try store.create(name: "Game", runtimeID: "fw"))
        let snapshot = try store.takeSnapshot(of: prefix)
        let made = try store.restoreAsNew(snapshot, name: "Game (restored)")
        XCTAssertNotEqual(made.id, prefix.id)
        XCTAssertEqual(made.metadata.tagIDs, [tag])
        XCTAssertEqual(store.prefix(id: made.id)?.metadata.tagIDs, [tag])
    }

    func testRestoreOverKeepsCurrentTags() throws {
        let a = UUID(), b = UUID()
        let prefix = try store.setTagIDs([a], for: try store.create(name: "Game", runtimeID: "fw"))
        let snapshot = try store.takeSnapshot(of: prefix)
        _ = try store.setTagIDs([b], for: prefix)
        // `prefix` still has the old tags: the restore reads the folder, not the value
        let restored = try store.restore(snapshot, over: prefix)
        XCTAssertEqual(restored.metadata.tagIDs, [b])
        XCTAssertEqual(store.prefix(id: prefix.id)?.metadata.tagIDs, [b])
    }

    func testPruneOnReconnectedDrive() throws {
        try plug("T7", uuid: "T7")
        let gone = try tags.create(name: "Gone", color: .red)
        let prefix = try store.setTagIDs([gone.id], for: try store.create(name: "Game", runtimeID: "fw", place: .drive("T7")))
        let unplugged = volumes.list.first { $0.uuid == "T7" }!
        volumes.list.removeAll { $0.uuid == "T7" }
        XCTAssertEqual(store.list(), [])

        tags.delete(gone.id)
        XCTAssertEqual(store.removeTag(gone.id), [], "the drive is not here")

        volumes.list.append(unplugged)
        XCTAssertEqual(store.prefix(id: prefix.id)?.metadata.tagIDs, [gone.id])
        XCTAssertEqual(store.pruneDeletedTags(tags.deletedIDs).map(\.id), [prefix.id])
        XCTAssertEqual(store.prefix(id: prefix.id)?.metadata.tagIDs, [])
    }
}
