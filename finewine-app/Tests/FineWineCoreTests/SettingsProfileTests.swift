import XCTest
@testable import FineWineCore

final class SettingsProfileTests: XCTestCase {
    private func settings(dpi: Int) -> PrefixSettings {
        var settings = PrefixSettings()
        settings.automaticDPI = false
        settings.dpi = dpi
        return settings
    }

    func testSaveListRenameAndDelete() throws {
        let store = ProfileStore(paths: Sandbox().paths)
        XCTAssertEqual(store.list(), [])

        let b = try store.save(SettingsProfile(name: "  Big Text ", settings: settings(dpi: 144)))
        let a = try store.save(SettingsProfile(name: "a game", settings: settings(dpi: 96)))
        XCTAssertEqual(b.name, "Big Text", "the name is trimmed")
        XCTAssertEqual(store.list().map(\.name), ["a game", "Big Text"], "listed by name")
        XCTAssertEqual(store.profile(id: b.id)?.settings.dpi, 144)
        XCTAssertNil(store.profile(id: nil))

        // Names are unique, ignoring case; a profile may keep its own.
        XCTAssertThrowsError(try store.save(SettingsProfile(name: "BIG TEXT", settings: PrefixSettings())))
        XCTAssertThrowsError(try store.save(SettingsProfile(name: "   ", settings: PrefixSettings())))
        var renamed = a
        renamed.name = "A Game"
        try store.save(renamed)
        XCTAssertEqual(store.profile(id: a.id)?.name, "A Game")
        XCTAssertEqual(store.list().count, 2, "saved over its own file")

        try store.delete(id: a.id)
        XCTAssertEqual(store.list().map(\.id), [b.id])
    }

    func testProfilesFromOlderVersionsStillLoad() throws {
        let sandbox = Sandbox()
        sandbox.write(#"{"id":"my-game","name":"My Game","summary":"x","executables":["Game.exe"],"launchArguments":["-dx11"],"settings":{"dpi":120,"automaticDPI":false}}"#,
                      to: sandbox.paths.profiles.appendingPathComponent("my-game.json"))
        sandbox.write("{ nope", to: sandbox.paths.profiles.appendingPathComponent("broken.json"))
        sandbox.write("ignored", to: sandbox.paths.profiles.appendingPathComponent("notes.txt"))
        let store = ProfileStore(paths: sandbox.paths)
        XCTAssertEqual(store.list().map(\.id), ["my-game"])
        XCTAssertEqual(store.profile(id: "my-game")?.settings.dpi, 120)
        // It is saved back into the file it came from.
        var profile = try XCTUnwrap(store.profile(id: "my-game"))
        profile.name = "Mine"
        try store.save(profile)
        XCTAssertEqual(store.list().map(\.name), ["Mine"])
        try store.delete(id: "my-game")
        XCTAssertEqual(store.list(), [])
    }

    func testExportAndImportAFineWineFile() throws {
        let sandbox = Sandbox()
        let store = ProfileStore(paths: sandbox.paths)
        let original = try store.save(SettingsProfile(name: "Shared", settings: settings(dpi: 168)))
        let file = sandbox.root.appendingPathComponent("Shared.finewine")
        try store.export(original, to: file)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains(#""kind" : "finewine-profile""#), text)
        XCTAssertTrue(text.contains(#""version" : 1"#), text)

        // Importing gives a new id and, as the name is taken, a name of its own.
        let first = try store.importProfile(from: file)
        XCTAssertNotEqual(first.id, original.id)
        XCTAssertEqual(first.name, "Shared 2")
        XCTAssertEqual(first.settings, original.settings)
        XCTAssertEqual(try store.importProfile(from: file).name, "Shared 3")

        // Into someone else's FineWine: the name as it was.
        let other = ProfileStore(paths: Sandbox().paths)
        XCTAssertEqual(try other.importProfile(from: file).name, "Shared")
    }

    func testImportRefusesWhatIsNotAProfile() {
        let sandbox = Sandbox()
        let store = ProfileStore(paths: sandbox.paths)
        let json = sandbox.root.appendingPathComponent("other.finewine")
        sandbox.write(#"{"id":"x","name":"y"}"#, to: json)
        XCTAssertThrowsError(try store.importProfile(from: json))
        let newer = sandbox.root.appendingPathComponent("newer.finewine")
        sandbox.write(#"{"kind":"finewine-profile","version":99,"profile":{"id":"x","name":"y","settings":{}}}"#, to: newer)
        XCTAssertThrowsError(try store.importProfile(from: newer))
        XCTAssertThrowsError(try store.importProfile(from: sandbox.root.appendingPathComponent("missing.finewine")))
        XCTAssertEqual(store.list(), [])
    }
}
