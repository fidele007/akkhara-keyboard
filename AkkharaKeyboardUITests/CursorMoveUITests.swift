import XCTest

final class CursorMoveUITests: XCTestCase {
    func testSpaceDragMovesInsideFullySelectedPhrase() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        let field = app.textViews["tryOut"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        // A previous dictation session can leave its panel open in the extension.
        if app.buttons["Finish dictation"].waitForExistence(timeout: 1) {
            app.buttons["Cancel"].tap()
            field.tap()
        }
        let ours = app.keys["Next Layout"]
        for _ in 0..<5 where !ours.waitForExistence(timeout: 2) { app.buttons["Next keyboard"].tap() }
        XCTAssertTrue(ours.exists)
        for _ in 0..<3 where !(app.keys["q"].exists || app.keys["Q"].exists) { ours.tap() }
        // No spaces: avoid corrections or roman-to-Khmer conversion while setting up.
        for c in "abcdef" {
            let lower = app.keys[String(c)], upper = app.keys[String(c).uppercased()]
            (lower.exists ? lower : upper).tap()
        }
        field.press(forDuration: 1.2)
        let selectAll = app.menuItems["Select All"]
        XCTAssertTrue(selectAll.waitForExistence(timeout: 3), app.debugDescription)
        selectAll.tap()
        let space = app.keys["Space"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        space.press(forDuration: 0.6, thenDragTo: space.withOffset(CGVector(dx: -27, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0)
        (app.keys["x"].exists ? app.keys["x"] : app.keys["X"]).tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), "abcxdef")
    }
}
