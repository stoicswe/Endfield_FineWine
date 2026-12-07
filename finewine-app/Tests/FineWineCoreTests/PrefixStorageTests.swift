import XCTest
@testable import FineWineCore

final class PrefixStorageTests: XCTestCase {
    private func write(_ url: URL, bytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
    }

    func testOverviewSplitsDriveCAndPrefixDataAndSkipsLinks() throws {
        let prefix = FileManager.default.temporaryDirectory.appendingPathComponent("storage-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: prefix) }
        let c = prefix.appendingPathComponent("drive_c")
        try write(c.appendingPathComponent("Program Files/Game/game.pak"), bytes: 400_000)
        try write(c.appendingPathComponent("Program Files/Game/game.exe"), bytes: 50_000)
        try write(c.appendingPathComponent("users/me/Documents/save.dat"), bytes: 20_000)
        try write(c.appendingPathComponent("windows/system32/a.dll"), bytes: 100_000)
        try write(prefix.appendingPathComponent("system.reg"), bytes: 30_000)
        // dosdevices links the whole Mac in; a link inside drive_c too. Neither may be counted.
        let dos = prefix.appendingPathComponent("dosdevices")
        try FileManager.default.createDirectory(at: dos, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dos.appendingPathComponent("z:"), withDestinationURL: URL(fileURLWithPath: "/"))
        try FileManager.default.createSymbolicLink(at: c.appendingPathComponent("users/me/Desktop"),
                                                   withDestinationURL: FileManager.default.homeDirectoryForCurrentUser)

        let report = PrefixStorage.overview(of: prefix)
        XCTAssertEqual(report.entries.map(\.name), ["Program Files", "windows", "", "users"])
        XCTAssertEqual(report.entries.first?.files, 2)
        XCTAssertEqual(report.entries.first { $0.kind == .prefixData }?.files, 1)
        XCTAssertEqual(report.files, 5)
        XCTAssertEqual(report.largestFiles.first?.name, "game.pak")
        XCTAssertGreaterThanOrEqual(report.entries.first!.bytes, 450_000)
        // well under a whole Mac: the links were not followed
        XCTAssertLessThan(report.total, 10_000_000)

        let game = PrefixStorage.breakdown(of: c.appendingPathComponent("Program Files/Game"))
        XCTAssertEqual(game.entries.map(\.name), ["game.pak", "game.exe"])
        XCTAssertEqual(game.entries.map(\.kind), [.file, .file])
    }
}
