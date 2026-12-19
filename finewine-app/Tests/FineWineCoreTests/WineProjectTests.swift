import XCTest
@testable import FineWineCore

final class WineProjectTests: XCTestCase {
    func testDonationURLIsWineHQOverHTTPS() {
        let url = WineProject.donationURL
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "www.winehq.org")
        XCTAssertEqual(url.path, "/donate")
        XCTAssertNil(url.query)
    }

    func testDonateStringsExistInEveryLanguage() {
        let keys = ["menu.support_wine", "menu.support_wine_help", "donate.title", "donate.msg", "donate.open_btn"]
        for code in ["en", "ja", "ko", "zh-Hans", "zh-Hant", "ar", "es"] {
            for key in keys {
                let text = LanguageManager.shared.tr(key, language: code)
                XCTAssertNotEqual(text, key, "\(key) missing in \(code)")
                XCTAssertFalse(text.isEmpty, "\(key) empty in \(code)")
                // A key a language lacks comes back in English, so a translation must differ.
                if code != "en" {
                    XCTAssertNotEqual(text, LanguageManager.shared.tr(key, language: "en"), "\(key) untranslated in \(code)")
                }
            }
            XCTAssertTrue(LanguageManager.shared.tr("donate.msg", language: code, args: [WineProject.donationURL.absoluteString])
                .contains(WineProject.donationURL.absoluteString), "donate.msg in \(code) must show the URL")
        }
    }
}
