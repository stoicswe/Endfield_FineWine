import XCTest
@testable import FineWineCore

final class LanguageManagerTests: XCTestCase {

    override func tearDown() {
        super.tearDown()
        LanguageManager.shared.selectedLanguage = .en
    }

    func testSupportedLanguagesAreDefined() {
        let cases = AppLanguage.allCases
        XCTAssertTrue(cases.contains(.system))
        XCTAssertTrue(cases.contains(.en))
        XCTAssertTrue(cases.contains(.zhHans))
        XCTAssertTrue(cases.contains(.zhHant))
        XCTAssertTrue(cases.contains(.ko))
        XCTAssertTrue(cases.contains(.ja))
        XCTAssertTrue(cases.contains(.ar))
        XCTAssertTrue(cases.contains(.es))
    }


    // A language with no strings folder must come back as "none" so callers fall back to
    // English; FineWine 3.5.1 stopped instead (Bundle.module), e.g. on "Install in Steam" with
    // Steam set to Latin American Spanish, German or French.
    func testLanguageWithoutStringsFolderIsMissingNotFatal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("en.lproj"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertNotNil(LanguageManager.bundle(for: "en", in: [root]))
        for code in ["es-419", "de", "fr", "pt-BR", "ru", ""] {
            XCTAssertNil(LanguageManager.bundle(for: code, in: [root]), code)
        }
        XCTAssertNil(LanguageManager.bundle(for: "en", in: []))
    }

    func testShippedLanguagesAreFoundAndOthersAreNot() {
        for code in ["en", "zh-Hans", "zh-Hant", "ko", "ja", "ar", "es"] {
            XCTAssertNotNil(LanguageManager.bundle(for: code), code)
        }
        for code in ["es-419", "de", "fr", "pt-BR"] {
            XCTAssertNil(LanguageManager.bundle(for: code), code)
        }
    }

    func testSystemDetectionFallbackToEnglish() {
        let detected = LanguageManager.detectSystemLanguageCode()
        XCTAssertTrue(["en", "zh-Hans", "zh-Hant", "ko", "ja", "ar", "es"].contains(detected))
    }

    func testEnglishTranslationKeys() {
        let manager = LanguageManager.shared
        manager.selectedLanguage = .en

        let name = manager.tr("app.name")
        XCTAssertEqual(name, "FineWine")

        let manage = manager.tr("menu.manage_prefixes")
        XCTAssertEqual(manage, "Manage Prefixes")

        let count = manager.tr("main.program_count_multiple", 5)
        XCTAssertEqual(count, "5 programs")
    }

    func testSimplifiedChineseTranslation() {
        let manager = LanguageManager.shared
        manager.selectedLanguage = .zhHans

        let name = manager.tr("app.name")
        XCTAssertEqual(name, "FineWine")

        let manage = manager.tr("menu.manage_prefixes")
        XCTAssertEqual(manage, "管理容器")

        let count = manager.tr("main.program_count_multiple", 5)
        XCTAssertEqual(count, "5 个程序")
    }

    func testTraditionalChineseTranslation() {
        let manager = LanguageManager.shared
        manager.selectedLanguage = .zhHant

        let name = manager.tr("app.name")
        XCTAssertEqual(name, "FineWine")

        let manage = manager.tr("menu.manage_prefixes")
        XCTAssertEqual(manage, "管理容器")

        let count = manager.tr("main.program_count_multiple", 5)
        XCTAssertEqual(count, "5 個程式")
    }

    func testKoreanTranslation() {
        let manager = LanguageManager.shared
        manager.selectedLanguage = .ko

        let name = manager.tr("app.name")
        XCTAssertEqual(name, "FineWine")

        let manage = manager.tr("menu.manage_prefixes")
        XCTAssertEqual(manage, "프리픽스 관리")

        let count = manager.tr("main.program_count_multiple", 5)
        XCTAssertEqual(count, "프로그램 5개")
    }

    func testJapaneseTranslation() {
        let manager = LanguageManager.shared
        manager.selectedLanguage = .ja

        let name = manager.tr("app.name")
        XCTAssertEqual(name, "FineWine")

        let manage = manager.tr("menu.manage_prefixes")
        XCTAssertEqual(manage, "プレフィックスを管理")

        let count = manager.tr("main.program_count_multiple", 5)
        XCTAssertEqual(count, "5 個のアプリ")
    }

    func testArabicTranslation() {
        let manager = LanguageManager.shared
        manager.selectedLanguage = .ar

        let name = manager.tr("app.name")
        XCTAssertEqual(name, "FineWine")

        let manage = manager.tr("menu.manage_prefixes")
        XCTAssertEqual(manage, "إدارة الحاويات")

        let count = manager.tr("main.program_count_multiple", 5)
        XCTAssertTrue(count.contains("5") || count.contains("٥"))
        XCTAssertTrue(count.contains("برامج"))
    }

    func testRTLSupport() {
        let manager = LanguageManager.shared
        manager.selectedLanguage = .ar
        XCTAssertTrue(manager.isRTL)
        XCTAssertEqual(LanguageManager.isRightToLeft(languageCode: "ar"), true)
        XCTAssertEqual(LanguageManager.isRightToLeft(languageCode: "en"), false)
        XCTAssertEqual(LanguageManager.isRightToLeft(languageCode: "ja"), false)

        let isolated = LanguageManager.bidiIsolated("C:\\Program Files\\Game")
        XCTAssertTrue(isolated.hasPrefix("\u{2066}"))
        XCTAssertTrue(isolated.hasSuffix("\u{2069}"))
    }

    func testMissingKeyFallback() {
        let manager = LanguageManager.shared
        let nonExistent = manager.tr("non_existent_key_12345")
        XCTAssertEqual(nonExistent, "non_existent_key_12345")
    }

    /// The English strings file, read straight from the source tree.
    private func englishKeys() throws -> Set<String> {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/FineWineCore/Resources/en.lproj/Localizable.strings").standardizedFileURL
        let table = try XCTUnwrap(NSDictionary(contentsOf: file) as? [String: String])
        return Set(table.keys)
    }

    /// Every `tr("key")` written in the app's sources has an English text: a missing one would
    /// show the bare key on screen. Keys built at run time are checked one by one below.
    func testEveryKeyInTheSourcesHasAnEnglishText() throws {
        let english = try englishKeys()
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources").standardizedFileURL
        let pattern = try NSRegularExpression(pattern: #"\btr\("([A-Za-z0-9_.]+)""#)
        var missing: [String] = []
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let key = String(text[Range(match.range(at: 1), in: text)!])
                if !english.contains(key) { missing.append("\(file.lastPathComponent): \(key)") }
            }
        }
        XCTAssertEqual(missing, [], "keys used in the sources but missing from en.lproj")
    }

    func testKeysBuiltAtRunTimeHaveEnglishTexts() throws {
        let english = try englishKeys()
        var wanted: [String] = RuntimeRegenerationMode.allCases.flatMap {
            ["runtime_regen.mode.\($0.rawValue)", "runtime_regen.mode.\($0.rawValue)_desc"]
        }
        wanted += ["bottleSettings", "efmi", "notProton", "metalHUD"].map { "crossover.tool.\($0)" }
        wanted += ProtectedMacFolder.allCases.map { "macfolder.\($0.rawValue)" }
        XCTAssertEqual(wanted.filter { !english.contains($0) }, [])
    }

    /// A translation has the same placeholders (%@, %d, ...) as the English text: a different
    /// one shows the wrong value or crashes when the text is formatted.
    func testTranslationsKeepTheEnglishPlaceholders() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/FineWineCore/Resources").standardizedFileURL
        func table(_ code: String) throws -> [String: String] {
            try XCTUnwrap(NSDictionary(contentsOf: resources.appendingPathComponent("\(code).lproj/Localizable.strings")) as? [String: String])
        }
        let pattern = try NSRegularExpression(pattern: #"%(?:\d+\$)?(l{0,2}[@dfsu])"#)
        func placeholders(_ text: String) -> [String] {
            let text = text.replacingOccurrences(of: "%%", with: "")
            return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
                .map { String(text[Range($0.range(at: 1), in: text)!]) }.sorted()
        }
        let english = try table("en")
        for code in ["zh-Hans", "zh-Hant", "ja", "ko", "ar", "es"] {
            let wrong = try table(code).filter { key, text in
                english[key].map { placeholders($0) != placeholders(text) } ?? false
            }.keys.sorted()
            XCTAssertEqual(wrong, [], "\(code): placeholders differ from English")
        }
    }
}
