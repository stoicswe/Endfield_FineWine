import CryptoKit
import XCTest
@testable import FineWineCore

/// Settings > About: the licence list scripts/collect-licenses.py writes, the runtime details
/// read from runtime.json, and the app's own build details.
final class AboutAndLicensesTests: XCTestCase {

    // MARK: The list shipped with the app

    private var repoRoot: URL {
        LicenseCatalog.sourceFolder.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private func shippedCatalog() throws -> LicenseCatalog {
        try LicenseCatalog.load(from: LicenseCatalog.sourceFolder)
    }

    private func lock() throws -> [String: String] {
        let text = try String(contentsOf: repoRoot.appendingPathComponent("finewine-sources.lock"), encoding: .utf8)
        var values: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let content = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let parts = content.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            values[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        return values
    }

    func testShippedListIsMadeFromTheCurrentLockFile() throws {
        let catalog = try shippedCatalog()
        XCTAssertEqual(catalog.format, LicenseCatalog.currentFormat)
        let lockData = try Data(contentsOf: repoRoot.appendingPathComponent("finewine-sources.lock"))
        let digest = SHA256.hash(data: lockData).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(catalog.lockSHA256, digest,
                       "finewine-sources.lock changed since the licences were collected: run scripts/collect-licenses.py")
    }

    func testShippedListNamesEveryPinnedSourceThatShips() throws {
        let catalog = try shippedCatalog()
        let commits = Set(catalog.projects.compactMap(\.commit))
        let lock = try lock()
        // Every commit the lock pins for something that ends up in the app or its runtime.
        // (MESA_SPIRV_LLVM_TRANSLATOR is a build tool only.)
        for key in ["WINE_COMMIT", "FEX_COMMIT", "DXMT_COMMIT", "DXMT_LLVM_COMMIT", "MTLD3D_COMMIT", "MVK_COMMIT",
                    "MESA_COMMIT", "MESA_SPIRV_TOOLS_COMMIT", "MESA_SPIRV_HEADERS_COMMIT", "VKD3D_PROTON_COMMIT",
                    "GLDIRECT_COMMIT", "STEAM_BRIDGE_PROTON_COMMIT", "STEAM_BRIDGE_OPENVR_COMMIT",
                    "STEAM_BRIDGE_VALVE_WINE_COMMIT"] {
            let commit = try XCTUnwrap(lock[key], key)
            XCTAssertTrue(commits.contains(commit), "\(key) \(commit) has no entry in licenses.json")
        }
        let ids = Set(catalog.projects.map(\.id))
        for id in ["finewine", "wine", "wine-mono", "fex", "llvm-mingw", "dxmt", "moltenvk", "kosmickrisp",
                   "vkd3d-proton", "dxvk", "mtld3d", "gldirect", "ffmpeg", "gstreamer", "gnutls", "freetype",
                   "sdl2", "nettle", "gmp", "lsteamclient", "steam-helper"] {
            XCTAssertTrue(ids.contains(id), "no licence entry for \(id)")
        }
        let versions = Set(catalog.projects.compactMap(\.version))
        for key in ["FFMPEG_VERSION", "SDL2_VERSION", "NETTLE_VERSION", "WINE_MONO_VERSION", "MINGW_VERSION", "MVK_TAG"] {
            XCTAssertTrue(versions.contains(try XCTUnwrap(lock[key])), "\(key) is not recorded in licenses.json")
        }
    }

    func testEveryShippedTextIsThereAndEveryGapIsExplained() throws {
        let catalog = try shippedCatalog()
        XCTAssertEqual(catalog.projects.first?.id, "finewine")
        XCTAssertEqual(Set(catalog.projects.map(\.id)).count, catalog.projects.count, "ids must be unique")
        for project in catalog.projects {
            XCTAssertFalse(project.license.isEmpty, project.id)
            XCTAssertNotEqual(project.licenseGroup, .other, "\(project.id) has an unknown group \(project.group)")
            if project.files.isEmpty {
                XCTAssertNotNil(project.note, "\(project.id) has no text and does not say why")
            }
            for file in project.files {
                let text = try XCTUnwrap(catalog.text(of: file), "\(project.id): \(file.path)")
                XCTAssertGreaterThan(text.count, 20, "\(project.id): \(file.path)")
                XCTAssertFalse(file.origin.isEmpty, "\(project.id): \(file.title) has no origin")
            }
        }
        // FineWine's own licence is the repository's.
        let own = try XCTUnwrap(catalog.projects.first { $0.id == "finewine" }?.files.first)
        let repoLicense = try String(contentsOf: repoRoot.appendingPathComponent("LICENSE"), encoding: .utf8)
        XCTAssertEqual(catalog.text(of: own), repoLicense)
    }

    // MARK: The model

    private func write(_ json: String, texts: [String: String] = [:], in sandbox: Sandbox) -> URL {
        let folder = sandbox.root.appendingPathComponent("Licenses", isDirectory: true)
        sandbox.write(json, to: folder.appendingPathComponent(LicenseCatalog.listName))
        for (path, text) in texts { sandbox.write(text, to: folder.appendingPathComponent(path)) }
        return folder
    }

    func testGroupsSearchAndTexts() throws {
        let sandbox = Sandbox()
        let folder = write("""
        { "format": 1, "lockSHA256": "abc", "projects": [
          { "id": "zlib", "name": "zlib", "group": "wine", "license": "Zlib", "commit": "0123456789abcdef",
            "files": [ { "title": "LICENSE", "path": "texts/zlib.txt", "origin": "https://example.org/blob/0123/LICENSE" } ] },
          { "id": "finewine", "name": "FineWine", "group": "app", "license": "GPL-3.0-or-later", "version": "3.5.0",
            "files": [ { "title": "LICENSE", "path": "texts/fw.txt", "origin": "FineWine repository: LICENSE" } ] },
          { "id": "sqlite", "name": "SQLite", "group": "wine", "license": "blessing", "note": "Public domain." },
          { "id": "odd", "name": "Odd", "group": "newgroup", "license": "MIT",
            "files": [ { "title": "x", "path": "../outside.txt", "origin": "here" } ] }
        ] }
        """, texts: ["texts/zlib.txt": "zlib licence", "texts/fw.txt": "GPL"], in: sandbox)
        sandbox.write("secret", to: sandbox.root.appendingPathComponent("outside.txt"))
        let catalog = try LicenseCatalog.load(from: folder)

        let groups = catalog.grouped()
        XCTAssertEqual(groups.map(\.group), [.app, .wine, .other])
        XCTAssertEqual(groups[1].projects.map(\.id), ["zlib", "sqlite"], "the list's order is kept in a group")
        XCTAssertEqual(catalog.grouped(matching: "zlib").flatMap { $0.projects.map(\.id) }, ["zlib"])
        XCTAssertEqual(catalog.grouped(matching: "GPL").flatMap { $0.projects.map(\.id) }, ["finewine"])
        XCTAssertEqual(catalog.grouped(matching: "01234567").flatMap { $0.projects.map(\.id) }, ["zlib"])
        XCTAssertTrue(catalog.grouped(matching: "nothing like it").isEmpty)
        XCTAssertEqual(catalog.projectsWithoutText.map(\.id), ["sqlite"])

        let zlib = catalog.projects[0]
        XCTAssertEqual(catalog.text(of: zlib.files[0]), "zlib licence")
        XCTAssertEqual(zlib.versionSummary, "01234567")
        XCTAssertEqual(zlib.files[0].originURL?.host, "example.org")
        XCTAssertNil(catalog.projects[1].files[0].originURL, "a repository path is not a link")
        XCTAssertEqual(catalog.projects[1].versionSummary, "3.5.0")
        XCTAssertNil(catalog.text(of: catalog.projects[3].files[0]), "a path out of the folder is not read")
    }

    func testOriginURLDropsTheMemberName() {
        let file = LicenseFile(title: "LICENSE", path: "texts/x.txt",
                               origin: "https://media.example.org/crossover-sources-26.3.0.tar.gz: sources/dxvk/LICENSE")
        XCTAssertEqual(file.originURL?.lastPathComponent, "crossover-sources-26.3.0.tar.gz")
    }

    func testMissingOrNewerListIsRefused() {
        let sandbox = Sandbox()
        XCTAssertThrowsError(try LicenseCatalog.load(from: sandbox.root)) {
            XCTAssertEqual($0 as? LicenseCatalog.LoadError, .missing)
        }
        let folder = write(#"{ "format": 9, "projects": [] }"#, in: sandbox)
        XCTAssertThrowsError(try LicenseCatalog.load(from: folder)) {
            XCTAssertEqual($0 as? LicenseCatalog.LoadError, .newerFormat(9))
        }
    }

    func testDefaultFolderPrefersTheAppBundle() throws {
        let sandbox = Sandbox()
        let app = sandbox.root.appendingPathComponent("Test.app", isDirectory: true)
        sandbox.write(#"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.about</string></dict></plist>"#,
                      to: app.appendingPathComponent("Contents/Info.plist"))
        let bundle = try XCTUnwrap(Bundle(url: app))
        // Without a Licenses folder in the bundle, the source tree's.
        XCTAssertEqual(LicenseCatalog.defaultFolder(bundle: bundle)?.standardizedFileURL, LicenseCatalog.sourceFolder.standardizedFileURL)
        sandbox.write(#"{ "format": 1, "projects": [] }"#,
                      to: app.appendingPathComponent("Contents/Resources/Licenses/licenses.json"))
        XCTAssertEqual(LicenseCatalog.defaultFolder(bundle: bundle)?.resolvingSymlinksInPath().path,
                       app.appendingPathComponent("Contents/Resources/Licenses").resolvingSymlinksInPath().path)
    }

    // MARK: Runtimes

    func testRuntimeInfoReadsComponentsAndMatchesGraphics() throws {
        let sandbox = Sandbox()
        let dir = sandbox.makeRuntime()
        sandbox.write("""
        { "id": "finewine-12.0-rc1-1", "name": "FineWine 12.0-rc1", "version": "1", "wineVersion": "12.0-rc1",
          "architecture": "arm64", "built": "2026-12-10T20:54:44Z", "source": "FineWine f278667, runtime patches to 0147",
          "graphics": { "dxmt": { "dllPath": "lib/dxmt", "overrides": {} },
                        "vulkan-kosmickrisp": { "dllPath": "lib/kosmickrisp", "overrides": {} },
                        "something-new": { "dllPath": "lib/new", "overrides": {} } },
          "components": {
            "llvm-mingw": { "name": "llvm-mingw", "version": "20261202" },
            "kosmickrisp": { "name": "KosmicKrisp (Mesa)", "version": "27.0.0-devel", "commit": "8212596db45d97ba2c330788d89d606408fe3e96" },
            "wine": { "name": "Wine", "version": "wine-12.0-rc1", "commit": "42c95e676ec8d00245af5839d39ba330dc6576d0" },
            "zzz-extra": { "name": "Extra" },
            "dxmt": { "name": "DXMT", "commit": "0060b56d03e841f345dd6c261342b43a8cf8ad4a" }
          } }
        """, to: dir.appendingPathComponent(RuntimeStore.manifestName))
        let manifest = try XCTUnwrap(RuntimeStore.readManifest(in: dir))
        let info = RuntimeBuildInfo.of(WineRuntime(manifest: manifest, root: dir, kind: .managed))

        XCTAssertEqual(info.kind, .wine)
        XCTAssertEqual(info.source, "FineWine f278667, runtime patches to 0147")
        XCTAssertNotNil(info.built)
        XCTAssertEqual(info.components.map(\.id), ["wine", "kosmickrisp", "dxmt", "llvm-mingw", "zzz-extra"])
        XCTAssertEqual(info.components[0].summary, "wine-12.0-rc1 · 42c95e67")
        XCTAssertEqual(info.components[4].summary, "")
        XCTAssertEqual(info.graphics.map(\.id), ["dxmt", "something-new", "vulkan-kosmickrisp"])
        XCTAssertEqual(info.graphics[0].component?.commit, "0060b56d03e841f345dd6c261342b43a8cf8ad4a")
        XCTAssertNil(info.graphics[1].component, "a graphics key the app does not know has no component")
        XCTAssertEqual(info.graphics[2].component?.version, "27.0.0-devel")
    }

    func testOlderRuntimeWithoutComponents() throws {
        let manifest = RuntimeManifest(id: "old", name: "Old", version: "1", wineVersion: "11.21",
                                       graphics: ["dxmt": GraphicsBackendSpec(dllPath: "lib/dxmt", overrides: [:])])
        let info = RuntimeBuildInfo.make(manifest: manifest, raw: [:])
        XCTAssertTrue(info.components.isEmpty)
        XCTAssertEqual(info.graphics.map(\.id), ["dxmt"])
        XCTAssertNil(info.graphics[0].component)
        XCTAssertNil(info.built)
        XCTAssertNil(info.source)
        XCTAssertEqual(info.kind, .wine)
    }

    func testRunnerAndUnknownKinds() {
        let manifest = RuntimeManifest(id: "vm", name: "VM", version: "1", wineVersion: "")
        XCTAssertEqual(RuntimeBuildInfo.make(manifest: manifest, raw: ["kind": "runner"]).kind, .runner)
        XCTAssertEqual(RuntimeBuildInfo.make(manifest: manifest, raw: ["kind": "wine"]).kind, .wine)
        let odd = RuntimeBuildInfo.make(manifest: manifest, raw: ["kind": "teleporter", "components": ["x": "not an object"]])
        XCTAssertEqual(odd.kind, .unknown)
        XCTAssertEqual(odd.kindText, "teleporter")
        XCTAssertTrue(odd.components.isEmpty, "malformed entries are left out")
    }

    func testRuntimeLicenseFolder() {
        let sandbox = Sandbox()
        let dir = sandbox.makeRuntime()
        let runtime = WineRuntime(manifest: RuntimeManifest(id: "r", name: "R", version: "1", wineVersion: "12"),
                                  root: dir, kind: .managed)
        XCTAssertNil(RuntimeBuildInfo.licenseFolder(in: runtime))
        sandbox.write("sources", to: dir.appendingPathComponent("share/finewine/licenses/SOURCES.txt"))
        XCTAssertEqual(RuntimeBuildInfo.licenseFolder(in: runtime)?.lastPathComponent, "licenses")
    }

    // MARK: The app's build

    func testMachOVersionEncoding() {
        XCTAssertEqual(MachOBuildInfo.versionString(0x001A_0000), "26.0")
        XCTAssertEqual(MachOBuildInfo.versionString(0x000F_0401), "15.4.1")
    }

    func testParsesBuildVersionLoadCommand() throws {
        func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)] }
        // mach_header_64: magic, cputype arm64, subtype, filetype, ncmds 2, sizeofcmds, flags, reserved
        var bytes = le32(0xFEEDFACF) + le32(0x0100000C) + le32(0) + le32(2) + le32(2) + le32(24 + 16) + le32(0) + le32(0)
        bytes += le32(0x1B) + le32(16) + [UInt8](repeating: 0, count: 8)                    // LC_UUID-ish filler (truncated)
        bytes += le32(0x32) + le32(24) + le32(1) + le32(0x001A_0000) + le32(0x001A_0200) + le32(0)  // LC_BUILD_VERSION
        let info = try XCTUnwrap(MachOBuildInfo.parse(Data(bytes)))
        XCTAssertEqual(info.slices, [.init(architecture: "arm64", minimumOS: "26.0", sdk: "26.2")])
        XCTAssertNil(MachOBuildInfo.parse(Data("#!/bin/sh\n".utf8)))
    }

    func testReadsARealExecutable() throws {
        // The test runner itself is a Mach-O built for this Mac.
        let executable = try XCTUnwrap(Bundle.main.executableURL)
        let info = try XCTUnwrap(MachOBuildInfo.read(from: executable))
        XCTAssertTrue(info.slices.contains { $0.architecture == AppBuildDetails.runningArchitecture })
        XCTAssertNotNil(info.slices.first?.minimumOS)
    }

    func testAppBuildDetailsFromInfoPlist() throws {
        let sandbox = Sandbox()
        let app = sandbox.root.appendingPathComponent("FineWine.app", isDirectory: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "com.example.finewine", "CFBundleShortVersionString": "3.5.0",
                                    "CFBundleVersion": "3.5.0", "FineWineChannel": "beta",
                                    "FineWineCommit": "F02C9C6ABCDEF", "FineWineBuildDate": "2026-12-17T10:00:00Z",
                                    "LSMinimumSystemVersion": "26.0"]
        sandbox.write(try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
                      to: app.appendingPathComponent("Contents/Info.plist"))
        let details = AppBuildDetails.of(bundle: try XCTUnwrap(Bundle(url: app)))
        XCTAssertEqual(details.identity.version, "3.5.0")
        XCTAssertEqual(details.identity.channel, "beta")
        XCTAssertEqual(details.identity.commit, "f02c9c6abcdef")
        XCTAssertEqual(details.minimumSystem, "26.0")
        XCTAssertEqual(details.bundleIdentifier, "com.example.finewine")
        XCTAssertNil(details.sdk, "no executable, so no SDK")
        XCTAssertTrue(details.architectures.isEmpty)
    }
}
