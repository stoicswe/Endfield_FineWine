import XCTest
@testable import FineWineCore

final class PrefixStoreTests: XCTestCase {
    func testCreateWritesMetadataAndLists() throws {
        let sandbox = Sandbox()
        let store = PrefixStore(paths: sandbox.paths)
        let prefix = try store.create(name: "  My Games  ", runtimeID: "r1")
        XCTAssertEqual(prefix.name, "My Games")
        XCTAssertEqual(prefix.metadata.runtimeID, "r1")
        XCTAssertTrue(prefix.directory.path.hasPrefix(sandbox.paths.prefixes.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: prefix.directory.appendingPathComponent("finewine.json").path))
        XCTAssertFalse(prefix.isInitialized)
        XCTAssertEqual(store.list(), [prefix])
        XCTAssertEqual(store.prefix(id: prefix.id), prefix)
    }

    func testCreateInCustomFolder() throws {
        let sandbox = Sandbox()
        let customDir = sandbox.root.appendingPathComponent("CustomBottles", isDirectory: true)
        try FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)
        let store = PrefixStore(paths: sandbox.paths)
        let prefix = try store.create(name: "EndfieldTest", runtimeID: "r1", place: .customFolder(customDir))

        XCTAssertEqual(prefix.place, .customFolder(customDir))
        XCTAssertTrue(prefix.directory.path.hasPrefix(customDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: prefix.directory.appendingPathComponent("finewine.json").path))
        XCTAssertTrue(store.drives.customFolders.contains(where: { $0.path == customDir.path }))
        XCTAssertEqual(store.list(), [prefix])
        XCTAssertEqual(store.prefix(id: prefix.id), prefix)
    }

    func testNewPrefixesReportWindows11As24H2AndHideTheHypervisor() throws {
        let store = PrefixStore(paths: Sandbox().paths)
        let prefix = try store.create(name: "Endfield", runtimeID: "r")
        XCTAssertEqual(prefix.metadata.settings.windowsVersion, .win11)
        XCTAssertEqual(prefix.metadata.settings.effectiveWindowsBuild, "26100")
        XCTAssertTrue(prefix.metadata.settings.hideHypervisor)
    }

    func testAPrefixFileWithAProfileStillLoads() throws {
        let json = #"{"id":"6C1A3C9E-0B8A-4F6E-9C1B-1C2D3E4F5A6B","name":"Old","profileID":"arknights-endfield","createdAt":0,"settings":{},"programs":[]}"#
        let metadata = try JSONDecoder().decode(PrefixMetadata.self, from: Data(json.utf8))
        XCTAssertEqual(metadata.name, "Old")
    }

    func testNamesMustBeUniqueIgnoringCaseAndNotEmpty() throws {
        let store = PrefixStore(paths: Sandbox().paths)
        _ = try store.create(name: "Games", runtimeID: nil)
        XCTAssertThrowsError(try store.create(name: "games", runtimeID: nil))
        XCTAssertThrowsError(try store.create(name: "   ", runtimeID: nil))
        XCTAssertThrowsError(try store.create(name: String(repeating: "x", count: 81), runtimeID: nil))
        XCTAssertEqual(store.list().count, 1)
    }

    func testFolderNamesAreSafeAndDistinct() {
        let id = UUID(uuidString: "ABCDEF12-0000-0000-0000-000000000000")!
        XCTAssertEqual(PrefixStore.folderName(for: "Arknights: Endfield / ARM", id: id), "Arknights-Endfield-ARM-abcdef12")
        XCTAssertEqual(PrefixStore.folderName(for: "../..", id: id), "prefix-abcdef12")
        XCTAssertEqual(PrefixStore.folderName(for: "明日方舟", id: id), "明日方舟-abcdef12")
        XCTAssertNotEqual(PrefixStore.folderName(for: "a", id: id), PrefixStore.folderName(for: "a", id: UUID()))
    }

    func testListIsSortedAndSkipsForeignFolders() throws {
        let sandbox = Sandbox()
        let store = PrefixStore(paths: sandbox.paths)
        _ = try store.create(name: "Zeta", runtimeID: nil)
        _ = try store.create(name: "alpha", runtimeID: nil)
        _ = try store.create(name: "Game 10", runtimeID: nil)
        _ = try store.create(name: "Game 9", runtimeID: nil)
        try FileManager.default.createDirectory(at: sandbox.paths.prefixes.appendingPathComponent("stray"),
                                                withIntermediateDirectories: true)
        sandbox.write("not json", to: sandbox.paths.prefixes.appendingPathComponent("broken/finewine.json"))
        XCTAssertEqual(store.list().map(\.name), ["alpha", "Game 9", "Game 10", "Zeta"])
    }

    func testSaveRoundTripsProgramsAndSettings() throws {
        let store = PrefixStore(paths: Sandbox().paths)
        var prefix = try store.create(name: "P", runtimeID: nil)
        prefix.metadata.settings.dpi = 144
        prefix.metadata.programs = [Program(name: "Game", windowsPath: #"C:\Game\game.exe"#, arguments: ["-x"])]
        try store.save(prefix)
        let loaded = try XCTUnwrap(store.prefix(id: prefix.id))
        XCTAssertEqual(loaded.metadata.settings.dpi, 144)
        XCTAssertEqual(loaded.metadata.programs, prefix.metadata.programs)
        XCTAssertEqual(loaded.program(id: prefix.metadata.programs[0].id)?.name, "Game")
    }

    func testRenameKeepsTheFolder() throws {
        let store = PrefixStore(paths: Sandbox().paths)
        let prefix = try store.create(name: "Old", runtimeID: nil)
        _ = try store.create(name: "Taken", runtimeID: nil)
        let renamed = try store.rename(prefix, to: "New")
        XCTAssertEqual(renamed.directory, prefix.directory)
        XCTAssertEqual(store.prefix(id: prefix.id)?.name, "New")
        XCTAssertThrowsError(try store.rename(renamed, to: "taken"))
        XCTAssertNoThrow(try store.rename(renamed, to: "NEW"), "changing only the case of its own name is fine")
    }

    func testDuplicateCopiesFilesAndDropsShortcuts() throws {
        let sandbox = Sandbox()
        let store = PrefixStore(paths: sandbox.paths)
        var prefix = try store.create(name: "Original", runtimeID: "r")
        prefix.metadata.programs = [Program(name: "G", windowsPath: #"C:\g.exe"#, shortcutPath: "/Apps/G.app")]
        try store.save(prefix)
        sandbox.write("data", to: prefix.driveC.appendingPathComponent("file.txt"))

        let copy = try store.duplicate(prefix, as: "Copy")
        XCTAssertNotEqual(copy.id, prefix.id)
        XCTAssertNotEqual(copy.directory, prefix.directory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.driveC.appendingPathComponent("file.txt").path))
        XCTAssertEqual(copy.metadata.programs.count, 1)
        XCTAssertNil(copy.metadata.programs[0].shortcutPath)
        XCTAssertNotEqual(copy.metadata.programs[0].id, prefix.metadata.programs[0].id)
        XCTAssertEqual(store.list().count, 2)
        XCTAssertThrowsError(try store.duplicate(prefix, as: "copy"))
    }

    func testDeleteRemovesTheFolder() throws {
        let store = PrefixStore(paths: Sandbox().paths)
        let prefix = try store.create(name: "Doomed", runtimeID: nil)
        try store.delete(prefix)
        XCTAssertFalse(FileManager.default.fileExists(atPath: prefix.directory.path))
        XCTAssertEqual(store.list(), [])
    }

    func testDeleteRefusesFoldersOutsideThePrefixesFolder() throws {
        let sandbox = Sandbox()
        let store = PrefixStore(paths: sandbox.paths)
        let outside = sandbox.root.appendingPathComponent("precious", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let fake = Prefix(metadata: PrefixMetadata(name: "x"), directory: outside)
        XCTAssertThrowsError(try store.delete(fake))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        // A path that climbs out with ".." is refused too.
        let sneaky = Prefix(metadata: PrefixMetadata(name: "y"),
                            directory: sandbox.paths.prefixes.appendingPathComponent("../../precious"))
        XCTAssertThrowsError(try store.delete(sneaky))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    func testIsInitializedOnceWineHasWrittenItsRegistry() throws {
        let sandbox = Sandbox()
        let prefix = try PrefixStore(paths: sandbox.paths).create(name: "P", runtimeID: nil)
        sandbox.write("WINE REGISTRY Version 2\n", to: prefix.directory.appendingPathComponent("system.reg"))
        XCTAssertTrue(prefix.isInitialized)
        // Before Wine's server has exited there is no registry file yet, only its marker.
        let fresh = try PrefixStore(paths: sandbox.paths).create(name: "Fresh", runtimeID: nil)
        XCTAssertFalse(fresh.isInitialized)
        sandbox.write("1763190000\n", to: fresh.directory.appendingPathComponent(".update-timestamp"))
        XCTAssertTrue(fresh.isInitialized)
    }
}
