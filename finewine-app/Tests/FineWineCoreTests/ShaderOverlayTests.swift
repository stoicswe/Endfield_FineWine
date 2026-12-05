import XCTest
@testable import FineWineCore

final class ShaderOverlayTests: XCTestCase {
    private var suite: UserDefaults!
    private var saved: UserDefaults!

    override func setUp() {
        saved = ShaderOverlay.defaults
        suite = UserDefaults(suiteName: "ShaderOverlayTests-\(UUID().uuidString)")
        ShaderOverlay.defaults = suite
    }

    override func tearDown() {
        ShaderOverlay.defaults = saved
    }

    func testCompactUntilChosen() {
        XCTAssertEqual(ShaderOverlay.detail, .compact)
        XCTAssertEqual(ShaderOverlay.environment, ["FINEWINE_SHADER_OVERLAY": "compact"])
    }

    func testChoiceIsKeptAndStartsPrograms() {
        ShaderOverlay.detail = .detailed
        XCTAssertEqual(ShaderOverlay.detail, .detailed)
        XCTAssertEqual(ShaderOverlay.environment["FINEWINE_SHADER_OVERLAY"], "detailed")
        ShaderOverlay.detail = .off
        XCTAssertEqual(ShaderOverlay.environment["FINEWINE_SHADER_OVERLAY"], "off")
    }

    func testUnknownStoredValueMeansCompact() {
        suite.set("loud", forKey: ShaderOverlay.defaultsKey)
        XCTAssertEqual(ShaderOverlay.detail, .compact)
    }

    /// The values the overlay in winemac reads (cocoa_shaderoverlay.m: 1 off, 2 compact, 3 detailed).
    func testLiveSwitchStates() {
        XCTAssertEqual(ShaderOverlayDetail.off.notifyState, 1)
        XCTAssertEqual(ShaderOverlayDetail.compact.notifyState, 2)
        XCTAssertEqual(ShaderOverlayDetail.detailed.notifyState, 3)
    }

    func testPublishReachesTheNotification() {
        ShaderOverlay.detail = .detailed
        XCTAssertTrue(ShaderOverlay.publish())
        XCTAssertEqual(ShaderOverlay.publishedState(), 3)
        ShaderOverlay.detail = .off
        XCTAssertTrue(ShaderOverlay.publish())
        XCTAssertEqual(ShaderOverlay.publishedState(), 1)
        ShaderOverlay.detail = .compact
        ShaderOverlay.publish()
    }

    func testTurningItOnAgainKeepsTheLastLevel() {
        let suite = UserDefaults(suiteName: "overlay-last-\(UUID().uuidString)")!
        let saved = ShaderOverlay.defaults
        ShaderOverlay.defaults = suite
        defer { ShaderOverlay.defaults = saved }
        XCTAssertEqual(ShaderOverlay.lastShown, .compact)
        ShaderOverlay.detail = .detailed
        ShaderOverlay.detail = .off
        XCTAssertEqual(ShaderOverlay.lastShown, .detailed)
    }
}
