import XCTest
@testable import FineWineCore

final class PrefixHealthTests: XCTestCase {
    private let plenty: (URL) -> Int64? = { _ in 50_000_000_000 }

    /// A prefix as wineboot leaves it, with Wine's own vcruntime140 in system32.
    private func healthyPrefix(in sandbox: Sandbox) throws -> Prefix {
        let fm = FileManager.default
        let dir = sandbox.root.appendingPathComponent("pfx")
        let system32 = dir.appendingPathComponent("drive_c/windows/system32")
        try fm.createDirectory(at: system32, withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("dosdevices"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: dir.appendingPathComponent("dosdevices/c:").path, withDestinationPath: "../drive_c")
        try Data().write(to: dir.appendingPathComponent("system.reg"))
        try dll(marker: "Wine builtin DLL").write(to: system32.appendingPathComponent("vcruntime140.dll"))
        return Prefix(metadata: PrefixMetadata(name: "P", runtimeID: "r"), directory: dir)
    }

    /// The start of a DLL: "MZ", and `marker` where Wine puts its own at 0x40.
    private func dll(marker: String) -> Data {
        var data = Data("MZ".utf8) + Data(count: 0x40 - 2)
        data += Data(marker.utf8) + Data(count: 64)
        return data
    }

    func testAHealthyPrefixHasNoFindings() throws {
        let sandbox = Sandbox()
        XCTAssertEqual(PrefixHealth(freeBytes: plenty).check(try healthyPrefix(in: sandbox)), [])
    }

    func testEachBrokenStateIsFound() throws {
        let fm = FileManager.default
        let cases: [(name: String, expected: PrefixHealth.Kind, breakIt: (Prefix) throws -> Void)] = [
            ("wineboot never ran", .notInitialized, { try fm.removeItem(at: $0.directory.appendingPathComponent("system.reg")) }),
            ("drive_c gone", .missingDriveC, { try fm.removeItem(at: $0.driveC) }),
            ("c: link dropped by a copy", .driveCLink, { try fm.removeItem(at: $0.directory.appendingPathComponent("dosdevices/c:")) }),
            ("c: link elsewhere", .driveCLink, { p in
                let link = p.directory.appendingPathComponent("dosdevices/c:")
                try fm.removeItem(at: link)
                try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "/tmp")
            }),
            ("Microsoft's vcruntime140", .microsoftVisualCpp, { p in
                try self.dll(marker: "This program cannot be run in DOS mode")
                    .write(to: p.driveC.appendingPathComponent("windows/system32/msvcp140.dll"))
            }),
        ]
        for c in cases {
            let sandbox = Sandbox()
            let prefix = try healthyPrefix(in: sandbox)
            try c.breakIt(prefix)
            XCTAssertEqual(PrefixHealth(freeBytes: plenty).check(prefix).map(\.kind), [c.expected], c.name)
        }
    }

    func testMicrosoftsLibrariesAreNamedAndACutOffFileIsNotTakenForOne() throws {
        let sandbox = Sandbox()
        let prefix = try healthyPrefix(in: sandbox)
        let system32 = prefix.driveC.appendingPathComponent("windows/system32")
        try dll(marker: "Rich").write(to: system32.appendingPathComponent("vcruntime140_1.dll"))
        try Data("MZ".utf8).write(to: system32.appendingPathComponent("concrt140.dll"))
        let findings = PrefixHealth(freeBytes: plenty).check(prefix)
        XCTAssertEqual(findings.map(\.severity), [.notice])
        XCTAssertTrue(findings[0].detail.contains("(vcruntime140_1)"), findings[0].detail)
    }

    func testMicrosoftsLibrariesMatterOnlyOnARuntimeWithoutPatch0155() throws {
        let sandbox = Sandbox()
        let prefix = try healthyPrefix(in: sandbox)
        try dll(marker: "Rich").write(to: prefix.driveC.appendingPathComponent("windows/system32/vcruntime140.dll"))
        func runtime(_ source: String?) -> WineRuntime {
            var manifest = RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "12.0")
            manifest.source = source
            return WineRuntime(manifest: manifest, root: sandbox.root, kind: .managed)
        }
        let cases: [(source: String?, notice: String?)] = [
            ("FineWine fe95b58, runtime patches to 0154", "this runtime's patches end at 0154"),
            ("FineWine 1234567, runtime patches to 0155", nil),
            ("FineWine 1234567, runtime patches to 0201", nil),
            (nil, "whether this runtime has it is not recorded"),
            ("FineWine 1234567, runtime patches to none", "whether this runtime has it is not recorded"),
        ]
        for c in cases {
            let findings = PrefixHealth(freeBytes: plenty).check(prefix, runtime: runtime(c.source))
            if let notice = c.notice {
                XCTAssertEqual(findings.map(\.kind), [.microsoftVisualCpp], c.source ?? "nil")
                XCTAssertTrue(findings.first?.detail.contains(notice) == true, findings.first?.detail ?? "")
            } else {
                XCTAssertEqual(findings, [], c.source ?? "nil")
            }
        }
    }

    func testLowDiskSpaceIsAProblem() throws {
        let sandbox = Sandbox()
        let findings = PrefixHealth(freeBytes: { _ in 200_000_000 }).check(try healthyPrefix(in: sandbox))
        XCTAssertEqual(findings.map(\.kind), [.lowDiskSpace])
        XCTAssertEqual(findings.first?.detail, "200 MB free on the prefix's volume, under 1500 MB.")
    }

    func testTheSummaryListsTheFindings() throws {
        let sandbox = Sandbox()
        let prefix = try healthyPrefix(in: sandbox)
        try FileManager.default.removeItem(at: prefix.directory.appendingPathComponent("system.reg"))
        var collector = LogCollector(paths: sandbox.paths, userName: "someone", diagnosticReports: nil)
        collector.unifiedLog = false
        collector.health = PrefixHealth(freeBytes: plenty)
        let summary = collector.summary(for: prefix, runtime: nil, appVersion: "1", files: [])
        XCTAssertTrue(summary.contains("Prefix health:\n  problem: Wine has not set the prefix up"), summary)
    }
}
