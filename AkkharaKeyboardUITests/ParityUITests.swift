import XCTest

/// The settings Android had first, on the real app and keyboard. The simulator
/// must have the Akkhara keyboard added (Settings › General › Keyboard › Keyboards).
/// and appLanguage=en in the App Group (see LearnedWordsUITests).
final class ParityUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
    }

    private func reveal(_ element: XCUIElement) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.isHittable, "\(element) is not on screen")
    }

    private func open(_ page: String) {
        let row = app.buttons[page].firstMatch
        reveal(row)
        row.tap()
        XCTAssertTrue(app.navigationBars.buttons.element(boundBy: 0).waitForExistence(timeout: 5))
    }

    private func shot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func set(_ name: String, _ on: Bool) {
        let toggle = app.switches[name].firstMatch
        reveal(toggle)
        if (toggle.value as? String == "1") != on { toggle.switches.firstMatch.tap() }
        XCTAssertEqual(toggle.value as? String, on ? "1" : "0")
    }

    /// Flicks រ up in the try-out box and returns what it typed.
    private func flickUp() -> String {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let box = app.textViews["tryOut"]
        for _ in 0..<8 where !box.isHittable { app.swipeDown() }
        box.tap()
        let next = app.keys["Next Layout"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 10), "the Akkhara keyboard isn't up")
        let key = app.keys["រ"].firstMatch
        if !key.exists { next.tap() }
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        let middle = key.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.02, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -30)))
        sleep(1)
        let typed = box.value as? String ?? ""
        app.keys["Delete"].firstMatch.press(forDuration: 1.5)
        return typed
    }

    func testTheSubscriptFlickCanBeTurnedOff() {
        open("Khmer keyboard")
        set("Flick up for a subscript", false)
        shot("ios-subscript")
        XCTAssertFalse(flickUp().contains("្"))
        app.launch() // the keyboard covers the settings
        open("Khmer keyboard")
        set("Flick up for a subscript", true)
        XCTAssertTrue(flickUp().contains("្រ"))
    }

    func testVibrationTipAndCrashReport() {
        open("Typing")
        set("Vibration", true)
        shot("ios-vibration")
        set("Vibration", false)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        open("Tips")
        let tip = app.staticTexts["Tap Search in the emoji panel to find an emoji."].firstMatch
        reveal(tip)
        tip.tap()
        app.swipeUp()
        sleep(1)
        shot("ios-emoji-tip")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let export = app.buttons["Export crash report"].firstMatch
        reveal(export)
        export.tap()
        XCTAssertTrue(app.staticTexts["Akkhara-crash-report"].waitForExistence(timeout: 10)
                      || app.otherElements["ActivityListView"].waitForExistence(timeout: 5))
        shot("ios-crash-export")
    }
}
