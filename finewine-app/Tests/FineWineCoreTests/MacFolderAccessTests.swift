import XCTest
@testable import FineWineCore

final class MacFolderAccessTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var prefix: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("macfolders-\(UUID().uuidString)").resolvingSymlinksInPath()
        home = root.appendingPathComponent("home")
        prefix = root.appendingPathComponent("pfx")
        for name in ["Documents", "Downloads", "Desktop", "Music"] {
            try fm.createDirectory(at: home.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let user = prefix.appendingPathComponent("drive_c/users/me")
        try fm.createDirectory(at: user, withIntermediateDirectories: true)
        try fm.createDirectory(at: prefix.appendingPathComponent("drive_c/users/Public/Documents"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: user.appendingPathComponent("Documents"), withDestinationURL: home.appendingPathComponent("Documents"))
        try fm.createSymbolicLink(at: user.appendingPathComponent("Downloads"), withDestinationURL: home.appendingPathComponent("Downloads"))
        try fm.createSymbolicLink(at: user.appendingPathComponent("Music"), withDestinationURL: home.appendingPathComponent("Music"))
        try fm.createDirectory(at: user.appendingPathComponent("Desktop"), withIntermediateDirectories: false)
        // How Wine reaches drive C.
        try fm.createDirectory(at: prefix.appendingPathComponent("dosdevices"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: prefix.appendingPathComponent("dosdevices/c:").path, withDestinationPath: "../drive_c")
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    func testFindsOnlyLinksIntoProtectedFolders() {
        XCTAssertEqual(MacFolderAccess.linkedFolders(in: prefix, home: home), [.documents, .downloads])
    }

    func testKeepInPrefixReplacesTheLinkAndLeavesTheMacFolder() throws {
        try Data("save".utf8).write(to: home.appendingPathComponent("Documents/save.dat"))
        XCTAssertTrue(MacFolderAccess.keepInPrefix(.documents, prefix: prefix))
        let kept = prefix.appendingPathComponent("drive_c/users/me/Documents")
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: kept.path))
        var isDir: ObjCBool = false
        XCTAssertTrue(fm.fileExists(atPath: kept.path, isDirectory: &isDir) && isDir.boolValue)
        XCTAssertTrue(fm.fileExists(atPath: home.appendingPathComponent("Documents/save.dat").path))
        XCTAssertEqual(MacFolderAccess.linkedFolders(in: prefix, home: home), [.downloads])
        XCTAssertFalse(MacFolderAccess.keepInPrefix(.documents, prefix: prefix), "a second time changes nothing")
    }

    func testLinkToMacOnlyWhenThePrefixFolderIsEmpty() throws {
        MacFolderAccess.keepInPrefix(.documents, prefix: prefix)
        let kept = prefix.appendingPathComponent("drive_c/users/me/Documents")
        try Data().write(to: kept.appendingPathComponent("game.sav"))
        XCTAssertThrowsError(try MacFolderAccess.linkToMac(.documents, prefix: prefix, home: home))
        XCTAssertTrue(fm.fileExists(atPath: kept.appendingPathComponent("game.sav").path), "files are never removed")
        try fm.removeItem(at: kept.appendingPathComponent("game.sav"))
        try MacFolderAccess.linkToMac(.documents, prefix: prefix, home: home)
        XCTAssertEqual(MacFolderAccess.linkedFolders(in: prefix, home: home), [.documents, .downloads])
    }

    func testRefusalsAreMappedThroughWinesLinksAndCleared() throws {
        let file = prefix.appendingPathComponent(MacFolderAccess.refusedFileName)
        try fm.createDirectory(at: home.appendingPathComponent("Documents/Game"), withIntermediateDirectories: true)
        let lines = [
            prefix.path + "/dosdevices/c:/users/me/Documents/Game/",
            prefix.path + "/dosdevices/c:/users/me/Documents/Game/",
            "/Volumes/Games/lib",
        ]
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        let refusals = MacFolderAccess.takeRefusals(in: prefix, home: home)
        XCTAssertEqual(refusals.map(\.folder), [.documents, nil])
        XCTAssertEqual(refusals.first?.path, home.appendingPathComponent("Documents/Game").path)
        XCTAssertFalse(fm.fileExists(atPath: file.path))
        XCTAssertEqual(MacFolderAccess.takeRefusals(in: prefix, home: home), [])
    }

    func testContaining() {
        XCTAssertEqual(ProtectedMacFolder.containing(home.appendingPathComponent("Downloads/a/b"), home: home), .downloads)
        XCTAssertEqual(ProtectedMacFolder.containing(home.appendingPathComponent("Documents"), home: home), .documents)
        XCTAssertNil(ProtectedMacFolder.containing(home.appendingPathComponent("DocumentsOld/x"), home: home))
        XCTAssertNil(ProtectedMacFolder.containing(home.appendingPathComponent("Music"), home: home))
    }

    func testAccess() throws {
        XCTAssertEqual(MacFolderAccess.access(to: home.appendingPathComponent("Documents")), .allowed)
        XCTAssertEqual(MacFolderAccess.access(to: home.appendingPathComponent("Nope")), .missing)
        let locked = home.appendingPathComponent("Locked")
        try fm.createDirectory(at: locked, withIntermediateDirectories: false)
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        XCTAssertEqual(MacFolderAccess.access(to: locked), .refused)
    }

    func testSettingRoundTripsAndDropsUnknownFolders() throws {
        var settings = PrefixSettings()
        XCTAssertEqual(settings.foldersKeptInPrefix, [.documents])
        settings.foldersKeptInPrefix = [.downloads]
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(PrefixSettings.self, from: data).foldersKeptInPrefix, [.documents, .downloads])
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object["foldersKeptInPrefix"] = ["documents", "pictures"]
        let newer = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(try JSONDecoder().decode(PrefixSettings.self, from: newer).foldersKeptInPrefix, [.documents])
        object.removeValue(forKey: "foldersKeptInPrefix")
        let older = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(try JSONDecoder().decode(PrefixSettings.self, from: older).foldersKeptInPrefix, [.documents])
    }
}
