import XCTest
@testable import FineWineCore

/// Games' Documents kept in the prefix (the new-prefix default and copying over from the Mac's
/// Documents), listing games' files, and editing settings files in place with backups.
final class GameFilesTests: XCTestCase {

    // MARK: New prefixes

    func testANewPrefixKeepsItsDocumentsInsideIt() throws {
        let sandbox = Sandbox()
        let runner = RecordingRunner()
        let service = PrefixService(paths: sandbox.paths, runner: runner)
        let source = sandbox.makeRuntime(manifest: RuntimeManifest(id: "fw", name: "FineWine", version: "1", wineVersion: "11.21"))
        let runtime = try service.runtimes.installManaged(from: source)
        let macDocuments = sandbox.root.appendingPathComponent("home/Documents", isDirectory: true)
        sandbox.write(Data("mine".utf8), to: macDocuments.appendingPathComponent("letter.txt"))
        // wineboot links the user folders to the Mac's, as Wine does
        runner.onRun = { plan in
            guard plan.arguments.first == "wineboot", let dir = plan.environment["WINEPREFIX"] else { return }
            let user = URL(fileURLWithPath: dir).appendingPathComponent("drive_c/users/tester")
            try? FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
            try? FileManager.default.createSymbolicLink(at: user.appendingPathComponent("Documents"), withDestinationURL: macDocuments)
        }

        let prefix = try service.createPrefix(name: "Division", runtime: runtime)
        XCTAssertEqual(prefix.metadata.settings.foldersKeptInPrefix, [.documents])
        XCTAssertEqual(prefix.metadata.appliedSettings?.foldersKeptInPrefix, [.documents])
        let documents = prefix.directory.appendingPathComponent("drive_c/users/tester/Documents")
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: documents.path), "a folder of its own, not a link")
        var isFolder: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: documents.path, isDirectory: &isFolder) && isFolder.boolValue)
        XCTAssertEqual(try String(contentsOf: macDocuments.appendingPathComponent("letter.txt"), encoding: .utf8), "mine",
                       "the Mac's Documents is untouched")
    }

    func testDocumentsIsAlwaysKeptAndOtherChoicesStay() {
        var settings = PrefixSettings()
        settings.foldersKeptInPrefix = [.downloads]
        XCTAssertEqual(settings.foldersKeptInPrefix, [.documents, .downloads], "Documents can't be turned off")
        XCTAssertEqual(PrefixService.keepingDocuments(settings).foldersKeptInPrefix, [.documents, .downloads])
        settings.foldersKeptInPrefix = []
        XCTAssertEqual(settings.foldersKeptInPrefix, [.documents])
        // a prefix stored before this reads as keeping Documents too
        let old = try! JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(old.foldersKeptInPrefix, [.documents])
    }

    // MARK: Prefixes made before

    func testAnOlderPrefixMovesOntoItsOwnDocumentsWithItsGamesFolders() throws {
        let sandbox = Sandbox()
        var service = PrefixService(paths: sandbox.paths, runner: RecordingRunner())
        let source = sandbox.makeRuntime(manifest: RuntimeManifest(id: "fw", name: "FineWine", version: "1", wineVersion: "11.21"))
        let runtime = try service.runtimes.installManaged(from: source)
        let prefix = try service.createPrefix(name: "Tom-Clancy-s-The-Division", runtime: runtime)
        let home = sandbox.root.appendingPathComponent("home", isDirectory: true)
        let mac = home.appendingPathComponent("Documents", isDirectory: true)
        let game = "My Games/Tom Clancy's The Division"
        sandbox.write(Data("a=1".utf8), to: mac.appendingPathComponent("\(game)/GFXSettings.xml"))
        sandbox.write(Data("tax".utf8), to: mac.appendingPathComponent("Taxes/2026.pdf"))
        // as Wine made it before: Documents is the Mac's
        let user = prefix.directory.appendingPathComponent("drive_c/users/tester", isDirectory: true)
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        let documents = user.appendingPathComponent("Documents")
        try? FileManager.default.removeItem(at: documents)
        try FileManager.default.createSymbolicLink(at: documents, withDestinationURL: mac)
        XCTAssertTrue(GameFiles.documentsLinkedToMac(in: prefix.directory, home: home))

        // not while something runs in it
        service.findProcesses = { _ in [42] }
        XCTAssertNil(service.keepDocumentsInPrefix(prefix, home: home))
        XCTAssertTrue(GameFiles.documentsLinkedToMac(in: prefix.directory, home: home))

        service.findProcesses = { _ in [] }
        let result = try XCTUnwrap(service.keepDocumentsInPrefix(prefix, home: home))
        XCTAssertEqual(result.copied, 1)
        XCTAssertFalse(GameFiles.documentsLinkedToMac(in: prefix.directory, home: home))
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: documents.path))
        XCTAssertEqual(try String(contentsOf: documents.appendingPathComponent("\(game)/GFXSettings.xml"), encoding: .utf8), "a=1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: documents.appendingPathComponent("Taxes").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: mac.appendingPathComponent("\(game)/GFXSettings.xml").path), "copied, not moved")
        // done once
        XCTAssertNil(service.keepDocumentsInPrefix(prefix, home: home))
    }

    // MARK: Copying from the Mac's Documents

    func testCopyingFromMacDocumentsMergesAndNeverTouchesTheOriginals() throws {
        let sandbox = Sandbox()
        let mac = sandbox.root.appendingPathComponent("Documents", isDirectory: true)
        let mine = sandbox.root.appendingPathComponent("prefix/drive_c/users/me/Documents", isDirectory: true)
        let game = "My Games/Tom Clancy's The Division"
        sandbox.write(Data("a=1".utf8), to: mac.appendingPathComponent("\(game)/GFXSettings.xml"))
        sandbox.write(Data("save".utf8), to: mac.appendingPathComponent("\(game)/Saves/1.sav"))
        sandbox.write(Data("other".utf8), to: mac.appendingPathComponent("My Games/Other/x.ini"))
        sandbox.write(Data("tax".utf8), to: mac.appendingPathComponent("Taxes/2026.pdf"))
        // already in the prefix: kept as it is there
        sandbox.write(Data("prefix's".utf8), to: mine.appendingPathComponent("\(game)/GFXSettings.xml"))

        let candidates = DocumentsCopy.candidates(in: mac, matching: ["Tom-Clancy-s-The-Division", "TheDivision.exe"])
        XCTAssertEqual(candidates.map(\.relativePath), [game, "My Games/Other", "Taxes"])
        XCTAssertEqual(candidates.filter(\.suggested).map(\.relativePath), [game])

        let result = try DocumentsCopy.copy([game], from: mac, into: mine)
        XCTAssertEqual(result.copied, 1)
        XCTAssertEqual(result.skipped, ["\(game)/GFXSettings.xml"])
        XCTAssertEqual(try String(contentsOf: mine.appendingPathComponent("\(game)/GFXSettings.xml"), encoding: .utf8), "prefix's")
        XCTAssertEqual(try String(contentsOf: mine.appendingPathComponent("\(game)/Saves/1.sav"), encoding: .utf8), "save")
        XCTAssertFalse(FileManager.default.fileExists(atPath: mine.appendingPathComponent("Taxes").path))
        // the originals are all still there
        for path in ["\(game)/GFXSettings.xml", "\(game)/Saves/1.sav", "My Games/Other/x.ini", "Taxes/2026.pdf"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: mac.appendingPathComponent(path).path), path)
        }

        // a folder that is not in the prefix yet is copied whole
        let second = try DocumentsCopy.copy(["My Games/Other"], from: mac, into: mine)
        XCTAssertEqual(second, DocumentsCopy.Result(copied: 1, skipped: []))
    }

    func testCopyingIntoALinkedDocumentsIsRefused() throws {
        let sandbox = Sandbox()
        let mac = sandbox.root.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: mac, withIntermediateDirectories: true)
        let link = sandbox.root.appendingPathComponent("prefix-docs")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: mac)
        XCTAssertThrowsError(try DocumentsCopy.copy(["x"], from: mac, into: link))
    }

    func testNameMatching() {
        XCTAssertTrue(DocumentsCopy.matches("Tom Clancy's The Division", ["Tom-Clancy-s-The-Division"]))
        XCTAssertTrue(DocumentsCopy.matches("Arknights Endfield", ["Endfield"]))
        XCTAssertFalse(DocumentsCopy.matches("The Witcher 3", ["The Division"]), "common words do not count")
        XCTAssertFalse(DocumentsCopy.matches("Taxes", ["Genshin Impact"]))
    }

    // MARK: Listing

    func testTheTabShowsOnlyOnceAGameWroteASettingsFile() throws {
        let sandbox = Sandbox()
        let prefix = sandbox.root.appendingPathComponent("prefix", isDirectory: true)
        let user = prefix.appendingPathComponent("drive_c/users/\(NSUserName())", isDirectory: true)
        let mac = sandbox.root.appendingPathComponent("mac-docs", isDirectory: true)
        sandbox.write(Data("x".utf8), to: mac.appendingPathComponent("My Games/G/settings.ini"))
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: user.appendingPathComponent("Documents"), withDestinationURL: mac)
        XCTAssertFalse(GameFiles.hasSettingsFiles(in: prefix), "a linked Documents is not looked into")
        sandbox.write(Data("x".utf8), to: user.appendingPathComponent("AppData/Local/Microsoft/junk.ini"))
        sandbox.write(Data([0]).self, to: user.appendingPathComponent("Saved Games/G/1.sav"))
        XCTAssertFalse(GameFiles.hasSettingsFiles(in: prefix), "Windows' own folders and saves alone do not count")
        sandbox.write(Data("{}".utf8), to: user.appendingPathComponent("AppData/LocalLow/Studio/Game/prefs.json"))
        XCTAssertTrue(GameFiles.hasSettingsFiles(in: prefix))
    }

    func testFilesAreGroupedByGameAndLinksAreNotFollowed() throws {
        let sandbox = Sandbox()
        let prefix = sandbox.root.appendingPathComponent("prefix", isDirectory: true)
        let user = prefix.appendingPathComponent("drive_c/users/\(NSUserName())", isDirectory: true)
        let docs = user.appendingPathComponent("Documents")
        sandbox.write(Data("[A]\nx=1\n".utf8), to: docs.appendingPathComponent("My Games/Game A/settings.ini"))
        sandbox.write(Data([0, 1, 2]), to: docs.appendingPathComponent("My Games/Game A/save/1.sav"))
        sandbox.write(Data("{}".utf8), to: docs.appendingPathComponent("Studio/config.json"))
        sandbox.write(Data("x".utf8), to: docs.appendingPathComponent("loose.txt"))
        sandbox.write(Data("x".utf8), to: user.appendingPathComponent("AppData/Local/Microsoft/junk.ini"))
        sandbox.write(Data("x".utf8), to: user.appendingPathComponent("AppData/Local/Game B/Saved/Config/Engine.ini"))
        try FileManager.default.createDirectory(at: sandbox.root.appendingPathComponent("elsewhere"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: docs.appendingPathComponent("Linked"),
                                                   withDestinationURL: sandbox.root.appendingPathComponent("elsewhere"))

        let groups = GameFiles.scan(.documents, in: prefix)
        XCTAssertEqual(Set(groups.map(\.name)), ["My Games/Game A", "Studio", ""])
        XCTAssertEqual(groups.last?.name, "", "loose files last")
        let gameA = try XCTUnwrap(groups.first { $0.name == "My Games/Game A" })
        XCTAssertEqual(gameA.files.map(\.name), ["settings.ini", "save/1.sav"], "settings files first")
        XCTAssertTrue(gameA.files[0].isSettingsFile)
        XCTAssertFalse(gameA.files[1].isSettingsFile)

        XCTAssertEqual(GameFiles.scan(.local, in: prefix).map(\.name), ["Game B"], "Windows' own folders are left out")

        // Documents linked to the Mac's is not listed at all
        try FileManager.default.removeItem(at: docs)
        try FileManager.default.createSymbolicLink(at: docs, withDestinationURL: sandbox.root.appendingPathComponent("elsewhere"))
        XCTAssertEqual(GameFiles.scan(.documents, in: prefix), [])
    }

    // MARK: Backups

    func testWritingBacksUpAndKeepsTheLastTen() throws {
        let sandbox = Sandbox()
        let prefix = sandbox.root.appendingPathComponent("prefix", isDirectory: true)
        let file = prefix.appendingPathComponent("drive_c/users/me/Documents/My Games/G/a.ini")
        sandbox.write(Data("v=0".utf8), to: file)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for n in 1...12 {
            try GameFileBackups.write(Data("v=\(n)".utf8), to: file, prefix: prefix, now: start.addingTimeInterval(Double(n)))
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "v=12")
        let backups = GameFileBackups.backups(of: file, prefix: prefix)
        XCTAssertEqual(backups.count, GameFileBackups.kept)
        XCTAssertEqual(try String(contentsOf: backups[0].url, encoding: .utf8), "v=11", "newest first")
        XCTAssertTrue(backups[0].url.path.contains("/.finewine-backups/drive_c/users/me/Documents/My Games/G/a.ini/"))
        XCTAssertEqual(backups[0].url.pathExtension, "ini")

        try GameFileBackups.restore(backups[0], to: file, prefix: prefix, now: start.addingTimeInterval(100))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "v=11")
        XCTAssertEqual(try String(contentsOf: GameFileBackups.backups(of: file, prefix: prefix)[0].url, encoding: .utf8), "v=12",
                       "the version replaced by a restore is backed up too")

        // two saves in the same second do not overwrite each other's backup
        try GameFileBackups.write(Data("x".utf8), to: file, prefix: prefix, now: start.addingTimeInterval(200))
        try GameFileBackups.write(Data("y".utf8), to: file, prefix: prefix, now: start.addingTimeInterval(200))
        XCTAssertEqual(try String(contentsOf: GameFileBackups.backups(of: file, prefix: prefix)[0].url, encoding: .utf8), "x")

        XCTAssertThrowsError(try GameFileBackups.backUp(sandbox.root.appendingPathComponent("outside.ini"), prefix: prefix))
    }

    // MARK: Text files

    func testTextEncodingsRoundTrip() throws {
        let text = "[Section]\r\nName=Café\r\n"
        for encoding in [TextFileContents.Encoding.utf8, .utf8BOM, .utf16LE, .utf16BE, .windows1252] {
            let data = TextFileContents(text: text, encoding: encoding).encoded()
            XCTAssertEqual(TextFileContents.decode(data), TextFileContents(text: text, encoding: encoding), encoding.rawValue)
        }
        // UTF-16 without a byte order mark
        let bare = text.data(using: .utf16LittleEndian)!
        XCTAssertEqual(TextFileContents.decode(bare)?.encoding, .utf16LE)
        // a saved game is not text
        XCTAssertNil(TextFileContents.decode(Data([0x53, 0x41, 0x56, 0x00, 0x01, 0x02, 0xFF, 0x00, 0x10])))
        XCTAssertNil(TextFileContents.decode(Data((0..<64).map { UInt8($0 % 8) })))
    }

    // MARK: INI

    func testINIValuesChangeInPlace() throws {
        let text = """
        ; written by the game\r
        [Display]\r
        Width = 1920\r
        Height=1080\r
        Fullscreen=True\r
        Name="Player One"\r
        \r
        [/Script/Engine.GameUserSettings]\r
        +Paths=../../Content\r
        bUseVSync=False\r

        """
        XCTAssertEqual(ConfigFormat.guess(fileName: "GameUserSettings.ini", text: text), .ini)
        let doc = try XCTUnwrap(ConfigDocument.parse(text, format: .ini))
        XCTAssertEqual(doc.entries.map { "\($0.section)|\($0.key)|\($0.value)" }, [
            "Display|Width|1920", "Display|Height|1080", "Display|Fullscreen|True", "Display|Name|Player One",
            "/Script/Engine.GameUserSettings|+Paths|../../Content", "/Script/Engine.GameUserSettings|bUseVSync|False",
        ])
        XCTAssertEqual(doc.entries[0].kind, .number)
        XCTAssertEqual(doc.entries[2].kind, .bool)
        let changed = try doc.applying([0: "2560", 3: "Player Two", 5: "True"])
        XCTAssertEqual(changed, text.replacingOccurrences(of: "Width = 1920", with: "Width = 2560")
            .replacingOccurrences(of: "\"Player One\"", with: "\"Player Two\"")
            .replacingOccurrences(of: "bUseVSync=False", with: "bUseVSync=True"))
        XCTAssertThrowsError(try doc.applying([0: "1\n2"]))
        XCTAssertEqual(try doc.applying([:]), text)
    }

    func testCFGLinesWithSpaces() throws {
        let text = "// config\ncl_showfps 1\nname \"My Name\"\nbind \"w\" \"+forward\"\nvolume=0.5\n"
        XCTAssertEqual(ConfigFormat.guess(fileName: "config.cfg", text: text), .keyValue)
        let doc = try XCTUnwrap(ConfigDocument.parse(text, format: .keyValue))
        XCTAssertEqual(doc.entries.map { "\($0.key)=\($0.value)" },
                       ["cl_showfps=1", "name=My Name", "bind=\"w\" \"+forward\"", "volume=0.5"])
        XCTAssertEqual(try doc.applying([1: "Other"]), text.replacingOccurrences(of: "My Name", with: "Other"))
    }

    // MARK: JSON

    func testJSONValuesChangeInPlace() throws {
        let text = """
        {
          // comment
          "graphics": { "width": 1920, "hdr": false, "name": "caf\\u00e9 \\"x\\"", "preset": null },
          "keys": [ "W", "A" ],
          "volume": -0.5e1,
        }
        """
        XCTAssertEqual(ConfigFormat.guess(fileName: "settings.json", text: text), .json)
        let doc = try XCTUnwrap(ConfigDocument.parse(text, format: .json))
        XCTAssertEqual(doc.entries.map { "\($0.section)|\($0.key)|\($0.value)|\($0.kind)" }, [
            "graphics|width|1920|number", "graphics|hdr|false|bool", "graphics|name|café \"x\"|text",
            "graphics|preset|null|null", "keys|[0]|W|text", "keys|[1]|A|text", "|volume|-0.5e1|number",
        ])
        let changed = try doc.applying([0: "2560", 1: "true", 2: "new \"name\"\n", 3: "High", 4: "Z"])
        XCTAssertTrue(changed.contains(#""width": 2560, "hdr": true, "name": "new \"name\"\n", "preset": "High""#), changed)
        XCTAssertTrue(changed.contains(#"[ "Z", "A" ]"#))
        XCTAssertTrue(changed.contains("// comment"))
        XCTAssertNotNil(ConfigDocument.parse(changed, format: .json))
        XCTAssertThrowsError(try doc.applying([0: "wide"]))
        XCTAssertThrowsError(try doc.applying([1: "yes"]))
        XCTAssertNil(ConfigDocument.parse("{ \"a\": }", format: .json))
    }

    // MARK: XML

    func testXMLAttributesAndTextChangeInPlace() throws {
        let text = """
        <?xml version="1.0" encoding="utf-8"?>
        <!-- written by the game -->
        <Settings>
          <RenderSettings Resolution="1920x1080" VSync='1' Name="A &amp; B"/>
          <Audio><Volume>80</Volume><Volume>40</Volume></Audio>
          <Empty></Empty>
          <Script><![CDATA[x < y]]></Script>
        </Settings>
        """
        XCTAssertEqual(ConfigFormat.guess(fileName: "GFXSettings.Tom Clancy's The Division.xml", text: text), .xml)
        let doc = try XCTUnwrap(ConfigDocument.parse(text, format: .xml))
        XCTAssertEqual(doc.entries.map { "\($0.section)|\($0.key)|\($0.value)" }, [
            "Settings/RenderSettings|Resolution|1920x1080", "Settings/RenderSettings|VSync|1",
            "Settings/RenderSettings|Name|A & B", "Settings/Audio|Volume|80", "Settings/Audio|Volume[2]|40",
            "Settings|Empty|",
        ])
        let changed = try doc.applying([0: "2560x1440", 1: "0", 2: "C < D", 4: "50", 5: "set"])
        XCTAssertTrue(changed.contains(#"<RenderSettings Resolution="2560x1440" VSync='0' Name="C &lt; D"/>"#), changed)
        XCTAssertTrue(changed.contains("<Volume>80</Volume><Volume>50</Volume>"))
        XCTAssertTrue(changed.contains("<Empty>set</Empty>"))
        XCTAssertTrue(changed.contains("<![CDATA[x < y]]>"))
        XCTAssertTrue(changed.hasPrefix("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<!-- written by the game -->"))
        XCTAssertNil(ConfigDocument.parse("<a><b></a>", format: .xml))
        XCTAssertNil(ConfigDocument.parse("plain text", format: .xml))
    }
}
