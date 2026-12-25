import XCTest

/// Swipe-deletes learned words, with and without a search, which crashed the
/// list on iOS 27. Needs learned words seeded into the App Group (English UI):
///   G=$(xcrun simctl get_app_container booted com.forcefidele.akkhara-keyboard \
///       group.com.forcefidele.akkhara-keyboard)/Library/Preferences/group.com.forcefidele.akkhara-keyboard
///   xcrun simctl spawn booted defaults write $G appLanguage en
///   xcrun simctl spawn booted defaults write $G key_learned_words -data \
///       $(printf '{"apple":3,"apply":2,"banana":1}' | xxd -p | tr -d '\n')
///   xcrun simctl spawn booted defaults write $G key_learned_corrections -dict tesy rest thsi this
final class LearnedWordsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-onboardingSeen", "YES"]
        app.launch()
        let learning = app.buttons["Learning & dictionary"]
        for _ in 0..<4 where !learning.isHittable { app.swipeUp() }
        learning.tap()
        let learned = app.buttons["Learned words"]
        for _ in 0..<4 where !learned.isHittable { app.swipeUp() }
        learned.tap()
    }

    private func delete(_ word: String) {
        let row = app.staticTexts[word]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "\(word) not listed")
        row.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 3), "\(word) still listed")
    }

    private func search(_ text: String) {
        let field = app.searchFields.firstMatch
        if !field.exists { app.swipeDown() }
        field.tap()
        field.typeText(text)
    }

    func testSearchThenDelete() {
        search("app")
        delete("apply")
        delete("apple")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testDeleteACorrection() {
        XCTAssertTrue(app.staticTexts["Learned corrections"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        delete("tesy → rest")
        XCTAssertTrue(app.staticTexts["thsi → this"].exists)
        XCTAssertTrue(app.staticTexts["apple"].exists)
    }

    func testDeleteThenSearch() {
        delete("banana")
        search("app")
        XCTAssertTrue(app.staticTexts["apple"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.state, .runningForeground)
    }
}
