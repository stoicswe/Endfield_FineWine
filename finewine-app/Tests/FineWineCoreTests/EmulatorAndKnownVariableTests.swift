import XCTest
@testable import FineWineCore

final class EmulatorAndKnownVariableTests: XCTestCase {
    private func env(_ settings: PrefixSettings, _ caps: Set<RuntimeCapability> = Set(RuntimeCapability.allCases)) -> [String: String] {
        Dictionary(settings.environmentVariables(supporting: caps).map { ($0.name, $0.value) },
                   uniquingKeysWith: { _, last in last })
    }

    func testEmulatorChecksAreOffByDefaultAndWriteFEXVariables() throws {
        let plain = PrefixSettings()
        XCTAssertFalse(plain.checkRewrittenCode)
        XCTAssertFalse(plain.translateSingleBlocks)
        XCTAssertNil(env(plain)["FEX_SMCCHECKS"])
        XCTAssertNil(env(plain)["FEX_MULTIBLOCK"])

        var on = PrefixSettings()
        on.checkRewrittenCode = true
        on.translateSingleBlocks = true
        XCTAssertEqual(env(on)["FEX_SMCCHECKS"], "full")
        XCTAssertEqual(env(on)["FEX_MULTIBLOCK"], "0")
        // A runtime without FineWine's emulator gets neither.
        XCTAssertNil(env(on, [])["FEX_SMCCHECKS"])
        XCTAssertNil(env(on, [])["FEX_MULTIBLOCK"])

        let decoded = try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(on))
        XCTAssertTrue(decoded.checkRewrittenCode)
        XCTAssertTrue(decoded.translateSingleBlocks)
        let old = try JSONDecoder().decode(PrefixSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(old.checkRewrittenCode)
        XCTAssertTrue(old.aceKernelCallbacks)
    }

    func testACECallbacksAreOnUnlessTurnedOff() throws {
        XCTAssertTrue(PrefixSettings().aceKernelCallbacks)
        XCTAssertNil(env(PrefixSettings())["FINEWINE_ACE_CALLBACKS"])
        var off = PrefixSettings()
        off.aceKernelCallbacks = false
        XCTAssertEqual(env(off)["FINEWINE_ACE_CALLBACKS"], "0")
        XCTAssertNil(env(off, [.emulator])["FINEWINE_ACE_CALLBACKS"])
        XCTAssertFalse(try JSONDecoder().decode(PrefixSettings.self, from: JSONEncoder().encode(off)).aceKernelCallbacks)
    }

    func testKnownVariablesAreValidUniqueAndDescribed() {
        let names = KnownVariable.all.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
        let english = LanguageManager.shared
        for known in KnownVariable.all {
            XCTAssertTrue(EnvironmentVariable.isValidName(known.name), known.name)
            XCTAssertFalse(known.value.isEmpty, known.name)
            XCTAssertNotEqual(english.tr(known.descriptionKey, language: "en"), known.descriptionKey, known.name)
        }
        for group in KnownVariable.Group.allCases {
            XCTAssertNotEqual(english.tr(group.titleKey, language: "en"), group.titleKey)
            XCTAssertTrue(KnownVariable.all.contains { $0.group == group }, group.rawValue)
        }
        XCTAssertEqual(KnownVariable.named("fex_smcgranule")?.value, "4096")
        XCTAssertNil(KnownVariable.named("MY_FLAG"))
    }

    /// A known variable is only worth listing when no setting writes it: the setting is where
    /// that switch is changed.
    func testNoKnownVariableIsOneASettingWrites() {
        var everything = PrefixSettings()
        everything.checkRewrittenCode = true
        everything.translateSingleBlocks = true
        everything.aceKernelCallbacks = false
        everything.debugLogging = true
        let written = Set(everything.environmentVariables().map(\.name))
            .union(PrefixSettings().environmentVariables().map(\.name))
        for known in KnownVariable.all {
            XCTAssertFalse(written.contains(known.name), known.name)
        }
    }
}
