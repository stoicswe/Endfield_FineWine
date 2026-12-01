import XCTest
@testable import FineWineCore

final class UnrealEngineConfigTests: XCTestCase {
    let evict = [(name: "r.pso.evictiontime", value: "0")]

    func testMetalGearSolidDeltaTurnsPipelineEvictionOff() {
        let fixes = GameFixes.fixes(forSteamAppID: "2417610")
        XCTAssertEqual(fixes.unrealEngine, UnrealEngineSettings(project: "MGSDelta", systemSettings: [("r.pso.evictiontime", "0")]))
        XCTAssertFalse(fixes.isEmpty)
        XCTAssertTrue(fixes.environment.isEmpty)
        XCTAssertNil(GameFixes.fixes(forSteamAppID: "553850").unrealEngine)
    }

    func testAnEmptyFileGetsTheSection() {
        XCTAssertEqual(UnrealEngineConfig.updated("", with: evict), "[SystemSettings]\nr.pso.evictiontime=0\n")
    }

    func testASectionIsAddedAfterOthersWithABlankLine() {
        let text = "[Core.System]\nPaths=a\nPaths=b\n"
        XCTAssertEqual(UnrealEngineConfig.updated(text, with: evict),
                       "[Core.System]\nPaths=a\nPaths=b\n\n[SystemSettings]\nr.pso.evictiontime=0\n")
    }

    func testAnExistingValueIsReplacedAndTheRestKept() {
        let text = "[SystemSettings]\nr.Foo=1\nR.PSO.EvictionTime=60\n\n[WindowsApplication.Accessibility]\nStickyKeysHotkey=False\n"
        XCTAssertEqual(UnrealEngineConfig.updated(text, with: evict),
                       "[SystemSettings]\nr.Foo=1\nr.pso.evictiontime=0\n\n[WindowsApplication.Accessibility]\nStickyKeysHotkey=False\n")
    }

    func testAMissingValueGoesAtTheEndOfItsSectionNotAnother() {
        let text = "[SystemSettings]\nr.Foo=1\n\n[Other]\nr.pso.evictiontime=5\n"
        XCTAssertEqual(UnrealEngineConfig.updated(text, with: evict),
                       "[SystemSettings]\nr.Foo=1\nr.pso.evictiontime=0\n\n[Other]\nr.pso.evictiontime=5\n")
    }

    func testWindowsLineEndingsStayAndASecondRunChangesNothing() {
        let text = "[Core.System]\r\nPaths=a\r\n"
        let once = UnrealEngineConfig.updated(text, with: evict)
        XCTAssertEqual(once, "[Core.System]\r\nPaths=a\r\n\r\n[SystemSettings]\r\nr.pso.evictiontime=0\r\n")
        XCTAssertEqual(UnrealEngineConfig.updated(once, with: evict), once)
    }

    func testTheFileOfEachPrefixUserIsWritten() throws {
        let fm = FileManager.default
        let prefix = fm.temporaryDirectory.appendingPathComponent("unreal-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: prefix) }
        try fm.createDirectory(at: prefix.appendingPathComponent("drive_c/users/Public"), withIntermediateDirectories: true)
        try fm.createDirectory(at: prefix.appendingPathComponent("drive_c/users/someone"), withIntermediateDirectories: true)
        let settings = GameFixes.fixes(forSteamAppID: "2417610").unrealEngine!
        let changed = UnrealEngineConfig.apply(settings, inPrefix: prefix)
        let ini = prefix.appendingPathComponent("drive_c/users/someone/AppData/Local/MGSDelta/Saved/Config/Windows/Engine.ini")
        XCTAssertEqual(changed.map(\.path), [ini.path])
        XCTAssertEqual(try String(contentsOf: ini, encoding: .utf8), "[SystemSettings]\nr.pso.evictiontime=0\n")
        XCTAssertTrue(UnrealEngineConfig.apply(settings, inPrefix: prefix).isEmpty)
    }
}
