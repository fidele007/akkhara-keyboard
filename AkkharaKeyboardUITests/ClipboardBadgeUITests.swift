import XCTest
import UIKit

/// Opt-in visual check of the actual keyboard extension; exports screenshots through xcresult.
final class ClipboardBadgeUITests: XCTestCase {
    func testTextAndLinkBadges() throws {
        guard ProcessInfo.processInfo.environment["CLIPBOARD_BADGE_VISUAL"] == "1" else {
            throw XCTSkip("Set TEST_RUNNER_CLIPBOARD_BADGE_VISUAL=1 to capture the clipboard badges")
        }
        continueAfterFailure = false
        // Run with TEST_RUNNER_CLIPBOARD_BADGE_LANG=km after setting appLanguage=km in the App Group.
        let pasteLabel = ProcessInfo.processInfo.environment["CLIPBOARD_BADGE_LANG"] == "km" ? "បិទភ្ជាប់" : "Paste"
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let general = settings.staticTexts["General"]
        XCTAssertTrue(general.waitForExistence(timeout: 10))
        general.tap()
        settings.staticTexts["Keyboard"].tap()
        let keyboardRows = settings.staticTexts.matching(identifier: "Keyboards")
        // The navigation title and the row have the same label on iOS 26.
        keyboardRows.element(boundBy: keyboardRows.count - 1).tap()
        let keyboard = settings.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Akkhara'")).firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        keyboard.tap()
        let access = settings.switches["Allow Full Access"]
        XCTAssertTrue(access.waitForExistence(timeout: 5))
        if access.value as? String == "0" {
            access.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            let allow = settings.alerts.buttons["Allow"]
            if allow.waitForExistence(timeout: 2) { allow.tap() }
        }
        XCTAssertEqual(access.value as? String, "1")
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        let field = app.textViews["tryOut"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // Seed a copy without reading the pasteboard from the keyboard.
        UIPasteboard.general.string = "Akkhara clipboard badge test"
        field.tap()
        let ours = app.keys.matching(NSPredicate(format: "label IN %@", ["Next Layout", "ប្ដូរភាសា"])).firstMatch
        for _ in 0..<5 where !ours.waitForExistence(timeout: 2) {
            let globe = app.buttons["Next keyboard"]
            XCTAssertTrue(globe.exists, "Enable Akkhara in the simulator keyboard settings")
            globe.tap()
        }
        XCTAssertTrue(ours.exists)
        let paste = app.buttons[pasteLabel].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 10), "Paste requires Full Access for Akkhara")
        Thread.sleep(forTimeInterval: 1)
        let text = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        text.name = "clipboard-text-badge"
        text.lifetime = .keepAlways
        add(text)

        UIPasteboard.general.url = URL(string: "https://example.com/akkhara")!
        // The extension observes pasteboard metadata and switches to the link badge.
        XCTAssertTrue(app.buttons[pasteLabel].firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        let link = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        link.name = "clipboard-link-badge"
        link.lifetime = .keepAlways
        add(link)

        // Mid-sentence, the copy waits in the last free slot beside the suggestions.
        field.typeText("bypass ")
        XCTAssertTrue(app.buttons[pasteLabel].firstMatch.waitForExistence(timeout: 5), "Inline paste chip missing")
        Thread.sleep(forTimeInterval: 1)
        let inline = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        inline.name = "clipboard-inline-chip"
        inline.lifetime = .keepAlways
        add(inline)
    }
}
