import XCTest

final class DictationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        app.buttons["English"].tap()
    }

    private func openDictation() {
        let open = app.buttons["openDictation"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(app.buttons["closeDictation"].waitForExistence(timeout: 5))
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testDownloadAndCancel() throws {
        openDictation()
        let download = app.buttons["downloadDictationModel"]
        try XCTSkipUnless(download.waitForExistence(timeout: 5), "Run setup coverage without an installed dictation model.")
        XCTAssertTrue(download.isHittable)
        capture("Dictation setup")
        download.tap()
        let cancel = app.buttons["Cancel download"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        capture("Download progress")
        cancel.tap()
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        app.buttons["closeDictation"].tap()
        XCTAssertTrue(app.buttons["openDictation"].waitForExistence(timeout: 5))
    }

    /// Run with the real Khmer model installed in the simulator's Documents folder.
    func testRecordingAndEditableTranscript() throws {
        openDictation()
        let record = app.buttons["dictationRecord"]
        try XCTSkipUnless(record.waitForExistence(timeout: 10), "Install the real Khmer model in the simulator to exercise recording.")
        XCTAssertEqual(record.label, "Start recording")
        let transcript = app.textViews["dictationTranscript"]
        XCTAssertTrue(transcript.isHittable)
        transcript.tap()
        transcript.typeText("Hello")
        app.buttons["finishEditingTranscript"].tap()
        let copy = app.buttons["dictationUseText"]
        XCTAssertTrue(copy.isHittable)
        copy.tap()
        XCTAssertEqual(copy.label, "Copied")
        capture("Editable transcript")
        record.tap()
        let allow = app.alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.staticTexts["Listening…"].waitForExistence(timeout: 10))
        XCTAssertEqual(record.label, "Finish dictation")
        XCTAssertTrue(copy.isEnabled)
        capture("Listening")
        // Copy is a single finishing action: no separate Stop tap is needed.
        copy.tap()
        let copied = NSPredicate(format: "label == %@", "Copied")
        expectation(for: copied, evaluatedWith: copy)
        waitForExpectations(timeout: 60)
        XCTAssertEqual(record.label, "Record again")
        record.tap()
        XCTAssertTrue(app.staticTexts["Listening…"].waitForExistence(timeout: 10))
        // Closing must release the microphone and leave the next session idle.
        app.buttons["closeDictation"].tap()
        openDictation()
        XCTAssertEqual(record.label, "Record again")
        XCTAssertTrue(copy.isEnabled)
    }

    func testKeyboardActionsStayInsideBar() {
        let field = app.textViews["tryOut"]
        field.tap()
        field.typeText("a")
        let action = app.buttons["suggestionBarAction"]
        for _ in 0..<4 where !action.waitForExistence(timeout: 2) {
            let globe = app.buttons["Next keyboard"]
            if globe.exists { globe.tap() }
        }
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertEqual(action.label, "Dictation")
        capture("Toolbar before interaction")
        XCTAssertTrue(action.isHittable)
        let screen = app.frame
        XCTAssertLessThanOrEqual(action.frame.maxX, screen.maxX)
        app.buttons["Quick settings"].tap()
        XCTAssertEqual(action.label, "Settings")
        XCTAssertTrue(action.isHittable)
        XCTAssertLessThanOrEqual(action.frame.maxX, screen.maxX)
        capture("Pinned settings")
        app.buttons["Quick settings"].tap()
        XCTAssertEqual(action.label, "Dictation")
        capture("Suggestion bar microphone")
        action.tap()
        let open = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if open.waitForExistence(timeout: 3) { open.tap() }
        XCTAssertTrue(app.buttons["closeDictation"].waitForExistence(timeout: 10))
    }
}
