import XCTest
@testable import AkkharaKeyboard

final class KeyboardLogicTests: XCTestCase {

    override func setUp() {
        super.setUp()
        SharedStore.spellCheckEnabled = false
        SharedStore.spellCheckConsentGranted = false
        SharedStore.swipeEnabled = false
    }

    override func tearDown() {
        SharedStore.spellCheckEnabled = false
        SharedStore.spellCheckConsentGranted = false
        SharedStore.swipeEnabled = false
        super.tearDown()
    }

    func testSwipeIsOffByDefault() {
        SharedStore.defaults?.removeObject(forKey: "key_swipe_mode")
        XCTAssertFalse(SharedStore.swipeEnabled,
                       "swipe changes what every drag does; it must not ship on before it is measured")
    }

    func testSwipeSettingPersists() {
        SharedStore.swipeEnabled = true
        XCTAssertTrue(SharedStore.swipeEnabled)
        SharedStore.swipeEnabled = false
        XCTAssertFalse(SharedStore.swipeEnabled)
    }

    func testCloudSpellCheckDefaultsAreOff() {
        XCTAssertFalse(SharedStore.spellCheckEnabled)
        XCTAssertFalse(SharedStore.spellCheckConsentGranted)
    }

    func testCloudSpellCheckConsentAndFeatureFlagsPersist() {
        SharedStore.spellCheckConsentGranted = true
        SharedStore.spellCheckEnabled = true

        XCTAssertTrue(SharedStore.spellCheckConsentGranted)
        XCTAssertTrue(SharedStore.spellCheckEnabled)
    }

    /// A fork must not transmit keystrokes to Khmerlang's servers.
    func testNoKhmerlangEndpointRemainsInTheKeyboardSource() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // AkkharaKeyboardTests/
            .deletingLastPathComponent()      // repo root
            .appendingPathComponent("AkkharaKeyboardExtension/SpellCheckClient.swift")

        let text = try String(contentsOf: source, encoding: .utf8)
        XCTAssertFalse(
            text.contains("api.khmerlang.com"),
            "SpellCheckClient still points at Khmerlang's servers"
        )
    }
}
