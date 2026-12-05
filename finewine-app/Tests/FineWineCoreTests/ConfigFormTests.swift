import XCTest
@testable import FineWineCore

/// Settings files as native settings screens (`ConfigForm`), Lua tables, and settings files in
/// games' own folders.
final class ConfigFormTests: XCTestCase {

    // MARK: Lua tables (The Division's "graphic settings.cfg")

    let lua = """
    {
    \tallowedTearingFast = 0,
    \t["anisotropy quality"] = 0,
    \tbloom = true,
    \t["custom frame rate"] = 60,
    \tname = "Agent", -- who
    \tnested = {
    \t\tdepth = 2,
    \t},
    \tsharpen2 = 0.7,
    }

    """

    func testLuaTablesAreReadAndChangedInPlace() throws {
        XCTAssertEqual(ConfigFormat.guess(fileName: "graphic settings.cfg", text: lua), .lua)
        XCTAssertEqual(ConfigFormat.guess(fileName: "x.cfg", text: "{\"a\": 1}"), .json)
        let document = try XCTUnwrap(ConfigDocument.parse(lua, format: .lua))
        XCTAssertEqual(document.entries.map(\.key), ["allowedTearingFast", "anisotropy quality", "bloom", "custom frame rate",
                                                     "name", "depth", "sharpen2"])
        XCTAssertEqual(document.entries.map(\.value), ["0", "0", "true", "60", "Agent", "2", "0.7"])
        XCTAssertEqual(document.entries[5].section, "nested")
        XCTAssertEqual(document.entries[6].section, "")
        let changed = try document.applying([2: "false", 3: "120", 4: "Rogue", 6: "0.8"])
        XCTAssertEqual(changed, lua.replacingOccurrences(of: "bloom = true", with: "bloom = false")
            .replacingOccurrences(of: "= 60,", with: "= 120,")
            .replacingOccurrences(of: "\"Agent\"", with: "\"Rogue\"")
            .replacingOccurrences(of: "0.7", with: "0.8"))
    }

    // MARK: The settings screen

    func testControlsComeFromTheValues() throws {
        let document = try XCTUnwrap(ConfigDocument.parse(lua, format: .lua))
        let sections = ConfigForm.sections(for: document)
        XCTAssertEqual(sections.map(\.title), ["", "Nested"])
        let settings = Dictionary(uniqueKeysWithValues: sections.flatMap(\.settings).map { ($0.key, $0) })
        XCTAssertEqual(settings["bloom"]?.control, .toggle(on: "true", off: "false"))
        XCTAssertEqual(settings["custom frame rate"]?.control, .integer)
        XCTAssertEqual(settings["custom frame rate"]?.label, "Custom Frame Rate")
        XCTAssertEqual(settings["sharpen2"]?.control, .decimal(places: 1))
        XCTAssertEqual(settings["name"]?.control, .text)
        XCTAssertEqual(settings["allowedTearingFast"]?.label, "Allowed Tearing Fast")
    }

    func testNamedXMLOptionsBecomeOneSettingEach() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-16" standalone="no"?>
        <GSA_SDK Version="1.0.2.0">
        \t<GAMESETTINGS>
        \t\t<RESOLUTION Width="3024" Height="1898" RefreshRate="60" />
        \t\t<OPTION Name="DirectX 12" Registered="True" Type="Bool" Value="false" />
        \t\t<OPTION Name="DisplayMode" Registered="True" Type="Enum" Value="Undefined">
        \t\t\t<ENUM EnumValue="FullScreen" />
        \t\t\t<ENUM EnumValue="Windowed" />
        \t\t\t<ENUM EnumValue="Undefined" />
        \t\t</OPTION>
        \t</GAMESETTINGS>
        </GSA_SDK>
        """
        let document = try XCTUnwrap(ConfigDocument.parse(xml, format: .xml))
        let sections = ConfigForm.sections(for: document)
        let all = sections.flatMap(\.settings)
        XCTAssertEqual(all.map(\.label), ["Version", "Width", "Height", "Refresh Rate", "DirectX 12", "DisplayMode"])
        let dx12 = try XCTUnwrap(all.first { $0.label == "DirectX 12" })
        XCTAssertEqual(dx12.control, .toggle(on: "true", off: "false"))
        XCTAssertEqual(sections.first { $0.settings.contains(dx12) }?.title, "GAMESETTINGS".capitalized)
        let mode = try XCTUnwrap(all.first { $0.label == "DisplayMode" })
        XCTAssertEqual(mode.control, .choice(["FullScreen", "Windowed", "Undefined"]))
        // switching it on writes the Value attribute only
        let changed = try document.applying([dx12.id: "true", mode.id: "Windowed"])
        XCTAssertTrue(changed.contains(#"<OPTION Name="DirectX 12" Registered="True" Type="Bool" Value="true" />"#))
        XCTAssertTrue(changed.contains(#"Type="Enum" Value="Windowed">"#))
    }

    func testLabelsAndTitles() {
        XCTAssertEqual(ConfigForm.label(for: "ShadowQuality"), "Shadow Quality")
        XCTAssertEqual(ConfigForm.label(for: "shadow_quality"), "Shadow Quality")
        XCTAssertEqual(ConfigForm.label(for: "r.ShadowQuality"), "Shadow Quality")
        XCTAssertEqual(ConfigForm.label(for: "bUseVSync", isBool: true), "Use V Sync")
        XCTAssertEqual(ConfigForm.label(for: "bloom", isBool: true), "Bloom")
        XCTAssertEqual(ConfigForm.label(for: "SSAOQuality"), "SSAO Quality")
        XCTAssertEqual(ConfigForm.title(for: "/Script/Engine.GameUserSettings"), "Game User Settings")
        XCTAssertEqual(ConfigForm.title(for: "settings.graphics[2]"), "Graphics 2")
    }

    func testTogglesKeepTheFilesWordsAndNumbersStepLikeTheyAreWritten() {
        XCTAssertEqual(ConfigForm.toggle(for: "True"), .toggle(on: "True", off: "False"))
        XCTAssertEqual(ConfigForm.toggle(for: "OFF"), .toggle(on: "ON", off: "OFF"))
        XCTAssertNil(ConfigForm.toggle(for: "1"))
        XCTAssertEqual(ConfigForm.stepped("60", by: 1, control: .integer), "61")
        XCTAssertEqual(ConfigForm.stepped("0.75", by: -1, control: .decimal(places: 2)), "0.74")
        XCTAssertEqual(ConfigForm.stepped("1.0", by: 1, control: .decimal(places: 1)), "1.1")
    }

    // MARK: Game folders

    func testSettingsFilesInGameFoldersAreFound() throws {
        let sandbox = Sandbox()
        let prefixDir = sandbox.root.appendingPathComponent("prefix", isDirectory: true)
        let drive = prefixDir.appendingPathComponent("drive_c", isDirectory: true)
        try FileManager.default.createDirectory(at: prefixDir.appendingPathComponent("dosdevices"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: prefixDir.appendingPathComponent("dosdevices/c:").path, withDestinationPath: "../drive_c")
        let steamGame = drive.appendingPathComponent("Steam/steamapps/common/Portal 2", isDirectory: true)
        sandbox.write(Data("x".utf8), to: steamGame.appendingPathComponent("portal2.exe"))
        sandbox.write(Data("bind w +forward".utf8), to: steamGame.appendingPathComponent("portal2/cfg/config.cfg"))
        sandbox.write(Data("legal".utf8), to: steamGame.appendingPathComponent("_CommonRedist/vcredist/x.xml"))
        sandbox.write(Data("text".utf8), to: steamGame.appendingPathComponent("readme.txt"))
        let other = drive.appendingPathComponent("Games/Studio/Game/Binaries/Win64", isDirectory: true)
        sandbox.write(Data("x".utf8), to: other.appendingPathComponent("game.exe"))
        sandbox.write(Data("[A]\nb=1".utf8), to: drive.appendingPathComponent("Games/Studio/Game/Config/Default.ini"))
        var metadata = PrefixMetadata(name: "Games")
        metadata.programs = [Program(name: "Portal 2", windowsPath: #"C:\Steam\steamapps\common\Portal 2\portal2.exe"#),
                             Program(name: "Game", windowsPath: #"C:\Games\Studio\Game\Binaries\Win64\game.exe"#),
                             Program(name: "Windows tool", windowsPath: #"C:\windows\system32\notepad.exe"#)]
        let prefix = Prefix(metadata: metadata, directory: prefixDir)

        XCTAssertEqual(GameFiles.installFolders(for: prefix).map(\.lastPathComponent), ["Portal 2", "Game"])
        let groups = GameFiles.scanInstallFolders(for: prefix)
        XCTAssertEqual(Set(groups.map(\.name)), ["Portal 2/portal2/cfg", "Game/Config"])
        XCTAssertEqual(groups.flatMap(\.files).map(\.name).sorted(), ["Default.ini", "config.cfg"])
        XCTAssertTrue(GameFiles.hasSettingsFiles(for: prefix))
        XCTAssertNil(GameFiles.folder(.gameFolder, in: prefixDir))
    }
}
