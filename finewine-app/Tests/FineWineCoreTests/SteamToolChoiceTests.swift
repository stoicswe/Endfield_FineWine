import XCTest
@testable import FineWineCore

/// Shaped like the Mac client's `config/config.vdf`: tabs, the tool list four levels deep, and
/// another block keyed by a game's id that is not the tool list.
private let config = """
"InstallConfigStore"
{
\t"Software"
\t{
\t\t"Valve"
\t\t{
\t\t\t"Steam"
\t\t\t{
\t\t\t\t"apps"
\t\t\t\t{
\t\t\t\t\t"1971650"
\t\t\t\t\t{
\t\t\t\t\t\t"name"\t\t"not-a-tool"
\t\t\t\t\t}
\t\t\t\t}
\t\t\t\t"CompatToolMapping"
\t\t\t\t{
\t\t\t\t\t"1971650"
\t\t\t\t\t{
\t\t\t\t\t\t"name"\t\t"mullionab-26.3"
\t\t\t\t\t\t"config"\t\t""
\t\t\t\t\t\t"priority"\t\t"250"
\t\t\t\t\t}
\t\t\t\t\t"4732690"
\t\t\t\t\t{
\t\t\t\t\t\t"name"\t\t"notproton-finewine-rosetta"
\t\t\t\t\t\t"config"\t\t""
\t\t\t\t\t\t"priority"\t\t"250"
\t\t\t\t\t}
\t\t\t\t}
\t\t\t\t"cip"\t\t"secret-stays-as-is"
\t\t\t}
\t\t}
\t}
}

"""

final class SteamToolChoiceTests: XCTestCase {
    private func lines(_ text: String) -> [String] { text.components(separatedBy: "\n") }

    func testReadsEachGamesToolFromTheToolListOnly() {
        XCTAssertEqual(SteamToolChoice.tool(for: "1971650", in: config), "mullionab-26.3")
        XCTAssertEqual(SteamToolChoice.tool(for: "4732690", in: config), "notproton-finewine-rosetta")
        XCTAssertNil(SteamToolChoice.tool(for: "553850", in: config))
        XCTAssertNil(SteamToolChoice.tool(for: "1971650", in: "\"InstallConfigStore\"\n{\n}\n"))
    }

    func testChangesOnlyTheGamesEntry() throws {
        // (tool, game, lines removed, lines added)
        let cases: [(String?, String, [String], [String])] = [
            ("finewine-proton", "1971650",
             ["\t\t\t\t\t\t\"name\"\t\t\"mullionab-26.3\""], ["\t\t\t\t\t\t\"name\"\t\t\"finewine-proton\""]),
            ("finewine-proton", "553850", [],
             ["\t\t\t\t\t\"553850\"", "\t\t\t\t\t{", "\t\t\t\t\t\t\"name\"\t\t\"finewine-proton\"",
              "\t\t\t\t\t\t\"config\"\t\t\"\"", "\t\t\t\t\t\t\"priority\"\t\t\"250\"", "\t\t\t\t\t}"]),
            (nil, "1971650",
             ["\t\t\t\t\t\"1971650\"", "\t\t\t\t\t{", "\t\t\t\t\t\t\"name\"\t\t\"mullionab-26.3\"",
              "\t\t\t\t\t\t\"config\"\t\t\"\"", "\t\t\t\t\t\t\"priority\"\t\t\"250\"", "\t\t\t\t\t}"], []),
            (nil, "553850", [], []),
            ("notproton-finewine-rosetta", "4732690", [], []),
        ]
        for (tool, game, removed, added) in cases {
            let out = try SteamToolChoice.choosing(tool, for: game, in: config)
            let diff = lines(out).difference(from: lines(config))
            let gone = diff.compactMap { if case .remove(let at, let line, _) = $0 { return (at, line) } else { return nil } }
                .sorted { $0.0 < $1.0 }.map(\.1)
            let new = diff.compactMap { if case .insert(_, let line, _) = $0 { return line } else { return nil } }
            XCTAssertEqual(gone, removed, "\(tool ?? "default") for \(game)")
            XCTAssertEqual(new, added, "\(tool ?? "default") for \(game)")
            XCTAssertEqual(SteamToolChoice.tool(for: game, in: out), tool)
            XCTAssertEqual(SteamToolChoice.tool(for: "4732690", in: out), game == "4732690" ? tool : "notproton-finewine-rosetta")
        }
    }

    func testRefusesWhatItDoesNotRecognise() {
        let mapping = "\t\t\t\t\"CompatToolMapping\"\n"
        let cases: [(String, String?, String, SteamToolChoice.Failure)] = [
            ("no tool list", "finewine-proton", "\"InstallConfigStore\"\n{\n}\n", .noToolList),
            ("two tool lists", "finewine-proton", config.replacingOccurrences(of: "\"cip\"", with: "\"CompatToolMapping\"\n\t\t\t\t{\n\t\t\t\t}\n\t\t\t\t\"cip\""), .unreadable),
            ("list never closed", "finewine-proton", "\"Steam\"\n{\n" + mapping + "\t\t\t\t{\n\t\t\t\t\t\"1\"\n", .unreadable),
            ("entry without a name", "finewine-proton", config.replacingOccurrences(of: "\"name\"\t\t\"mullionab-26.3\"", with: "\"other\"\t\t\"x\""), .unreadable),
            ("game id not digits", "finewine-proton", config, .badName),
            ("tool with a quote", "fine\"wine", config, .badName),
            ("empty tool", "", config, .badName),
        ]
        for (label, tool, text, failure) in cases {
            let game = label == "game id not digits" ? "19716x" : (label == "entry without a name" ? "1971650" : "553850")
            XCTAssertThrowsError(try SteamToolChoice.choosing(tool, for: game, in: text), label) {
                XCTAssertEqual($0 as? SteamToolChoice.Failure, failure, label)
            }
        }
    }

    func testWritesOnlyWithSteamClosedAndKeepsABackup() throws {
        let sandbox = Sandbox()
        let support = sandbox.root.appendingPathComponent("AppSupport")
        let client = SteamClient(root: support.appendingPathComponent("Steam"), applicationSupport: support)
        let file = client.root.appendingPathComponent("config/config.vdf")
        sandbox.write(config, to: file)

        let open = SteamToolChoice(client: client, isSteamRunning: { true })
        XCTAssertThrowsError(try open.set("finewine-proton", for: "1971650")) {
            XCTAssertEqual($0 as? SteamToolChoice.Failure, .steamRunning)
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), config)

        let closed = SteamToolChoice(client: client, isSteamRunning: { false })
        try closed.set("finewine-proton", for: "1971650")
        XCTAssertEqual(closed.tool(for: "1971650"), "finewine-proton")
        XCTAssertEqual(try String(contentsOf: closed.backupFile, encoding: .utf8), config)

        // Choosing what the game already has leaves the file (and the backup) alone.
        let before = try Data(contentsOf: file)
        try closed.set("finewine-proton", for: "1971650")
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try String(contentsOf: closed.backupFile, encoding: .utf8), config)
    }

    func testListsInstalledGamesAndTools() {
        let sandbox = Sandbox()
        let support = sandbox.root.appendingPathComponent("AppSupport")
        let client = SteamClient(root: support.appendingPathComponent("Steam"), applicationSupport: support)
        let apps = client.root.appendingPathComponent("steamapps")
        sandbox.write("\"AppState\"\n{\n\t\"appid\"\t\t\"1971650\"\n\t\"name\"\t\t\"OCTOPATH TRAVELER II\"\n}\n",
                      to: apps.appendingPathComponent("appmanifest_1971650.acf"))
        sandbox.write("\"AppState\"\n{\n\t\"appid\"\t\t\"4732690\"\n\t\"name\"\t\t\"Arknights: Endfield\"\n}\n",
                      to: apps.appendingPathComponent("appmanifest_4732690.acf"))
        sandbox.write("\"AppState\"\n{\n\t\"appid\"\t\t\"228980\"\n\t\"name\"\t\t\"Steamworks Common Redistributables\"\n}\n",
                      to: apps.appendingPathComponent("appmanifest_228980.acf"))
        sandbox.write("not a manifest", to: apps.appendingPathComponent("appmanifest_12.acf"))
        XCTAssertEqual(client.installedGames().map(\.appID), ["4732690", "1971650"])

        sandbox.write(SteamTool.declaration, to: client.toolsDirectory.appendingPathComponent("finewine-proton/compatibilitytool.vdf"))
        sandbox.write("""
        "compatibilitytools"
        {
          "compat_tools"
          {
            "notproton-finewine-rosetta"
            {
              "install_path" "."
              "display_name" "CrossOver 26.3 - Endfield FineWine - Rosetta"
            }
          }
        }
        """, to: client.toolsDirectory.appendingPathComponent("notproton-finewine-rosetta/compatibilitytool.vdf"))
        sandbox.write("garbage", to: client.toolsDirectory.appendingPathComponent("broken/compatibilitytool.vdf"))
        XCTAssertEqual(client.compatibilityTools.map(\.name), ["notproton-finewine-rosetta", "finewine-proton"])
        XCTAssertEqual(client.compatibilityTools.map(\.displayName), ["CrossOver 26.3 - Endfield FineWine - Rosetta", "FineWine"])
    }

    private func steamWithOctopath(_ sandbox: Sandbox) -> (SteamToolChoice, URL) {
        let support = sandbox.root.appendingPathComponent("AppSupport")
        let client = SteamClient(root: support.appendingPathComponent("Steam"), applicationSupport: support)
        sandbox.write(config, to: client.root.appendingPathComponent("config/config.vdf"))
        sandbox.write("\"AppState\"\n{\n\t\"appid\"\t\t\"1971650\"\n\t\"name\"\t\t\"OCTOPATH TRAVELER II\"\n}\n",
                      to: client.root.appendingPathComponent("steamapps/appmanifest_1971650.acf"))
        return (SteamToolChoice(client: client, isSteamRunning: { false }),
                client.root.appendingPathComponent("steamapps/compatdata/1971650", isDirectory: true))
    }

    private func has(_ dir: URL, _ file: String) -> Bool {
        FileManager.default.fileExists(atPath: dir.appendingPathComponent(file).path)
    }

    func testSetsAsideAnotherToolsPrefixForFineWineAndGivesItBack() throws {
        let sandbox = Sandbox()
        let (choice, compat) = steamWithOctopath(sandbox)
        sandbox.write("registry", to: compat.appendingPathComponent("pfx/system.reg"))
        sandbox.write("save", to: compat.appendingPathComponent("pfx/drive_c/save.txt"))
        XCTAssertTrue(choice.setsAsideOtherPrefix(for: "1971650", to: SteamTool.name))
        XCTAssertFalse(choice.setsAsideOtherPrefix(for: "1971650", to: "notproton-26.3"))

        try choice.set(SteamTool.name, for: "1971650")
        XCTAssertTrue(has(compat, "pfx.before-finewine/system.reg"))
        XCTAssertTrue(has(compat, "pfx.before-finewine/drive_c/save.txt"))
        XCTAssertFalse(has(compat, "pfx"))

        // FineWine's own layout: links, no registry.
        sandbox.write("", to: compat.appendingPathComponent("pfx/drive_c/users/steamuser/.keep"))
        XCTAssertFalse(choice.setsAsideOtherPrefix(for: "1971650", to: SteamTool.name))
        try choice.set("mullionab-26.3", for: "1971650")
        XCTAssertTrue(has(compat, "pfx/system.reg"))
        XCTAssertTrue(has(compat, "pfx/drive_c/save.txt"))
        XCTAssertTrue(has(compat, "pfx.finewine/drive_c/users/steamuser/.keep"))
        XCTAssertFalse(has(compat, "pfx.before-finewine"))

        try choice.set(SteamTool.name, for: "1971650")
        XCTAssertTrue(has(compat, "pfx/drive_c/users/steamuser/.keep"))
        XCTAssertFalse(has(compat, "pfx/system.reg"))
        XCTAssertTrue(has(compat, "pfx.before-finewine/system.reg"))
        XCTAssertFalse(has(compat, "pfx.finewine"))
    }

    func testLeavesThePrefixAloneBetweenOtherTools() throws {
        let sandbox = Sandbox()
        let (choice, compat) = steamWithOctopath(sandbox)
        sandbox.write("registry", to: compat.appendingPathComponent("pfx/system.reg"))
        try choice.set("notproton-26.3", for: "1971650")
        try choice.set(nil, for: "1971650")
        XCTAssertTrue(has(compat, "pfx/system.reg"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: compat.path), ["pfx"])
    }

    func testChangesNothingWhenTheSetAsideNameIsTaken() throws {
        let sandbox = Sandbox()
        let (choice, compat) = steamWithOctopath(sandbox)
        sandbox.write("registry", to: compat.appendingPathComponent("pfx/system.reg"))
        sandbox.write("older", to: compat.appendingPathComponent("pfx.before-finewine/system.reg"))
        XCTAssertThrowsError(try choice.set(SteamTool.name, for: "1971650")) {
            XCTAssertEqual($0 as? SteamToolChoice.Failure, .prefixInTheWay)
        }
        XCTAssertEqual(choice.tool(for: "1971650"), "mullionab-26.3")
        XCTAssertEqual(try String(contentsOf: compat.appendingPathComponent("pfx/system.reg"), encoding: .utf8), "registry")
        XCTAssertEqual(try String(contentsOf: compat.appendingPathComponent("pfx.before-finewine/system.reg"), encoding: .utf8), "older")
    }
}
