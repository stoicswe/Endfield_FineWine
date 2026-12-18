import XCTest
@testable import FineWineCore

final class SteamAutoCloudTests: XCTestCase {
    private let sandbox = Sandbox()
    private let fm = FileManager.default
    private let appID = "42"
    private let low = "AppData/LocalLow/Example Studio/Player's Game/Profiles"
    private var compat: URL { sandbox.root.appendingPathComponent("Steam Library/steamapps/compatdata/\(appID)") }
    private var steam: URL { compat.appendingPathComponent("pfx/drive_c/users/steamuser") }
    private var prefix: Prefix {
        var metadata = PrefixMetadata(name: "Game")
        metadata.steamAppID = appID
        return Prefix(metadata: metadata, directory: sandbox.root.appendingPathComponent("prefix"))
    }
    private var user: URL { prefix.directory.appendingPathComponent("drive_c/users/\(NSUserName())") }

    override func setUpWithError() throws {
        try fm.createDirectory(at: user, withIntermediateDirectories: true)
        try fm.createDirectory(at: compat.deletingLastPathComponent().deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    private func request(_ verb: String = "waitforexitandrun", exe: String = "Game.exe") throws -> SteamRun {
        try XCTUnwrap(SteamRun.parse(arguments: [verb, "/games/\(exe)"], environment: [
            "SteamAppId": appID, "STEAM_COMPAT_DATA_PATH": compat.path + "/",
        ]))
    }

    private func launch() throws { try SteamAutoCloud.prepare(for: request(), in: prefix) }
    private func text(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }
    private func inode(_ file: URL) throws -> UInt64 {
        try XCTUnwrap(fm.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber).uint64Value
    }

    func testConflictingTutorialStopsAllImportsUntilTheUserSetsItAside() throws {
        let cloud = steam.appendingPathComponent(low), local = user.appendingPathComponent(low)
        let remote = cloud.appendingPathComponent("main.sav"), main = local.appendingPathComponent("main.sav")
        let slot = "Saves/slot1.sav", tutorial = "Saves/tutorial.sav", mod = "Mods/ExampleMod/progress.json"
        sandbox.write("normal", to: remote)
        sandbox.write("slot", to: cloud.appendingPathComponent(slot))
        sandbox.write("tutorial", to: main)
        sandbox.write("teach", to: local.appendingPathComponent(tutorial))
        sandbox.write("local-only", to: local.appendingPathComponent(mod))
        sandbox.write("other", to: steam.appendingPathComponent("AppData/Local/other"))
        XCTAssertThrowsError(try launch()) { error in
            XCTAssertTrue(error.localizedDescription.contains(remote.path), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains(main.path), error.localizedDescription)
        }
        XCTAssertEqual(try text(main), "tutorial")
        XCTAssertEqual(try text(remote), "normal")
        XCTAssertFalse(fm.fileExists(atPath: local.appendingPathComponent(slot).path))
        XCTAssertFalse(fm.fileExists(atPath: user.appendingPathComponent("AppData/Local/other").path))

        let aside = sandbox.root.appendingPathComponent("tutorial.sav")
        try fm.moveItem(at: main, to: aside)
        try launch()
        XCTAssertEqual(try text(aside), "tutorial")
        XCTAssertEqual(try text(main), "normal")
        XCTAssertEqual(try inode(main), try inode(remote))
        XCTAssertEqual(try text(local.appendingPathComponent(slot)), "slot")
        XCTAssertEqual(try text(local.appendingPathComponent(tutorial)), "teach")
        XCTAssertEqual(try text(local.appendingPathComponent(mod)), "local-only")
        XCTAssertEqual(try text(user.appendingPathComponent("AppData/Local/other")), "other")
    }

    func testNoExitHookNeededForAtomicSavesNewSlotsOrDeletion() throws {
        let local = user.appendingPathComponent(low + "/main.sav"), remote = steam.appendingPathComponent(low + "/main.sav")
        sandbox.write("original", to: remote)
        let original = try inode(remote)
        try launch()
        let backups = try fm.contentsOfDirectory(at: compat, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(".finewine-backup-") }
        let backup = try XCTUnwrap(backups.first).appendingPathComponent(String(low.dropFirst("AppData/LocalLow/".count)) + "/main.sav")
        XCTAssertEqual(try inode(backup), original)
        try Data("played".utf8).write(to: local, options: .atomic)
        XCTAssertEqual(try text(remote), "played")
        XCTAssertEqual(try inode(local), try inode(remote))
        sandbox.write("slot", to: user.appendingPathComponent(low + "/Saves/slot.sav"))
        XCTAssertEqual(try text(steam.appendingPathComponent(low + "/Saves/slot.sav")), "slot")
        // Restart without running any shutdown code. No replay of the migration backup.
        try launch()
        XCTAssertEqual(try text(local), "played")
        try Data("downloaded".utf8).write(to: remote, options: .atomic)
        XCTAssertEqual(try text(local), "downloaded")
        try fm.removeItem(at: remote)
        try launch()
        XCTAssertFalse(fm.fileExists(atPath: local.path))
        XCTAssertEqual(try text(backup), "original")
    }

    func testFirstSaveWithoutCloudFilesSurvivesSteamRemovingCompatdata() throws {
        try launch()
        let local = user.appendingPathComponent(low + "/first"), remote = steam.appendingPathComponent(low + "/first")
        sandbox.write("progress", to: local)
        XCTAssertEqual(try inode(remote), try inode(local))
        try fm.removeItem(at: compat)
        XCTAssertEqual(try text(local), "progress")
        try launch()
        XCTAssertEqual(try text(remote), "progress")
        try fm.removeItem(at: local)
        XCTAssertFalse(fm.fileExists(atPath: remote.path))
    }

    func testLegacyAndModernPathsShareEachRootButLocalAndLocalLowStaySeparate() throws {
        let pairs = [("Local Settings/Application Data", "AppData/Local"), ("Application Data", "AppData/Roaming"),
                     ("My Documents", "Documents"), ("Saved Games", "Saved Games"), ("AppData/LocalLow", "AppData/LocalLow")]
        for (old, _) in pairs { sandbox.write(old, to: steam.appendingPathComponent(old + "/Game/slot")) }
        sandbox.write("local", to: user.appendingPathComponent("My Documents/Game/local"))
        try launch()
        for (old, modern) in pairs {
            let canonical = user.appendingPathComponent(modern + "/Game/slot")
            XCTAssertEqual(try text(canonical), old)
            for root in [user, steam] {
                for spelling in [old, modern] {
                    XCTAssertEqual(try inode(root.appendingPathComponent(spelling + "/Game/slot")), try inode(canonical))
                }
            }
        }
        XCTAssertEqual(try text(steam.appendingPathComponent("Documents/Game/local")), "local")
    }

    func testCanResumePartialMigrationWithoutReplacingIdenticalFiles() throws {
        let docs = user.appendingPathComponent("Documents"), local = docs.appendingPathComponent("Game/slot")
        sandbox.write("one", to: local)
        let existing = try inode(local)
        sandbox.write("one", to: steam.appendingPathComponent("My Documents/Game/slot"))
        sandbox.write("two", to: steam.appendingPathComponent("My Documents/Game/slot2"))
        try fm.createSymbolicLink(at: steam.appendingPathComponent("Documents"), withDestinationURL: docs)
        try launch()
        XCTAssertEqual(try inode(local), existing)
        XCTAssertEqual(try text(docs.appendingPathComponent("Game/slot2")), "two")
        XCTAssertEqual(try inode(steam.appendingPathComponent("My Documents/Game/slot")), existing)
    }

    func testRefusesConflictsBetweenLegacyAndModernSpellingsIncludingAccountMarkers() throws {
        let legacy = steam.appendingPathComponent("My Documents/Game/steam_autocloud.vdf")
        let modern = steam.appendingPathComponent("Documents/Game/steam_autocloud.vdf")
        sandbox.write("account 42", to: legacy)
        sandbox.write("account 77", to: modern)
        XCTAssertThrowsError(try launch()) { error in
            XCTAssertTrue(error.localizedDescription.contains(legacy.path))
            XCTAssertTrue(error.localizedDescription.contains(modern.path))
        }
        XCTAssertEqual(try text(legacy), "account 42")
        XCTAssertEqual(try text(modern), "account 77")
        XCTAssertFalse(fm.fileExists(atPath: user.appendingPathComponent("Documents/Game/steam_autocloud.vdf").path))
    }

    func testInstallScriptsMissingOrMismatchedCompatPathsAreLeftAlone() throws {
        let remote = steam.appendingPathComponent(low + "/main")
        sandbox.write("cloud", to: remote)
        try SteamAutoCloud.prepare(for: request("run"), in: prefix)
        try SteamAutoCloud.prepare(for: request(exe: "legacycompat/iscriptevaluator.exe"), in: prefix)
        var run = try request()
        run.environment.removeValue(forKey: "STEAM_COMPAT_DATA_PATH")
        try SteamAutoCloud.prepare(for: run, in: prefix)
        run.environment["STEAM_COMPAT_DATA_PATH"] = compat.path
        run.appID = "7"
        try SteamAutoCloud.prepare(for: run, in: prefix)
        var wrong = prefix
        wrong.metadata.steamAppID = "7"
        try SteamAutoCloud.prepare(for: run, in: wrong)
        XCTAssertFalse(fm.fileExists(atPath: user.appendingPathComponent(low).path))
        XCTAssertEqual(try text(remote), "cloud")
    }

    func testDoesNotTakeOverAnotherToolsWinePrefixOrPointTwoLibrariesAtOneSave() throws {
        let registry = compat.appendingPathComponent("pfx/system.reg")
        sandbox.write("foreign", to: registry)
        XCTAssertThrowsError(try launch())
        XCTAssertEqual(try text(registry), "foreign")
        XCTAssertFalse(fm.fileExists(atPath: steam.path))
        try fm.removeItem(at: registry)
        try launch()
        let other = sandbox.root.appendingPathComponent("Second/compatdata/\(appID)")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        var run = try request()
        run.environment["STEAM_COMPAT_DATA_PATH"] = other.path
        XCTAssertThrowsError(try SteamAutoCloud.prepare(for: run, in: prefix))
        try fm.removeItem(at: compat)
        try SteamAutoCloud.prepare(for: run, in: prefix)
        sandbox.write("first", to: user.appendingPathComponent("Saved Games/save"))
        XCTAssertEqual(try text(other.appendingPathComponent("pfx/drive_c/users/steamuser/Saved Games/save")), "first")
    }

    func testDoesNotReplaceDirectoriesOrFollowLinkedProfilesAndSaveFiles() throws {
        let outside = sandbox.root.appendingPathComponent("Mac Documents"), original = outside.appendingPathComponent("private")
        sandbox.write("private", to: original)
        let docs = user.appendingPathComponent("Documents"), remote = steam.appendingPathComponent("My Documents/Game/slot")
        sandbox.write("cloud", to: remote)
        try fm.createSymbolicLink(at: docs, withDestinationURL: outside)
        XCTAssertThrowsError(try launch())
        try fm.removeItem(at: docs)
        let slot = docs.appendingPathComponent("Game/slot")
        sandbox.write("local", to: slot.appendingPathComponent("data"))
        XCTAssertThrowsError(try launch())
        XCTAssertEqual(try text(slot.appendingPathComponent("data")), "local")
        try fm.removeItem(at: slot)
        try fm.createSymbolicLink(at: slot, withDestinationURL: original)
        XCTAssertThrowsError(try launch())
        try fm.removeItem(at: slot)
        try fm.removeItem(at: remote)
        try fm.createSymbolicLink(at: remote, withDestinationURL: original)
        XCTAssertThrowsError(try launch())
        XCTAssertEqual(try text(original), "private")
        XCTAssertFalse(fm.fileExists(atPath: slot.path))
    }
}
