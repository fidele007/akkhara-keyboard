import XCTest

/// The colour editor on the keyboard: open it from Quick settings, drag Red to zero (white keys
/// become cyan), tap Done, and the rebuilt keys are cyan. Start with no colours set in the App Group.
final class ColorEditorUITests: XCTestCase {

    func testEditingOnTheKeyboardRecolorsTheKeys() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        app.textViews["tryOut"].tap()
        let ours = app.keys["Next Layout"]
        for _ in 0..<5 where !ours.waitForExistence(timeout: 2) { app.buttons["Next keyboard"].tap() }
        for _ in 0..<3 where !(app.keys["q"].exists || app.keys["Q"].exists) { ours.tap() }

        app.buttons["Quick settings"].tap()
        let palette = app.buttons["paletteButton"]
        XCTAssertTrue(palette.waitForExistence(timeout: 5))
        palette.tap()
        let done = app.buttons["colorEditorDone"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let red = app.sliders.element(boundBy: 0)
        XCTAssertTrue(red.waitForExistence(timeout: 5))
        red.adjust(toNormalizedSliderPosition: 0)
        Thread.sleep(forTimeInterval: 0.5)
        add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))
        done.tap()

        let key = app.keys["q"].exists ? app.keys["q"] : app.keys["Q"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        let shot = XCUIScreen.main.screenshot()
        let cg = try XCTUnwrap(shot.image.cgImage)
        let scale = CGFloat(cg.width) / app.frame.width
        let x = Int((key.frame.minX + 4) * scale), y = Int(key.frame.midY * scale)
        let data = try XCTUnwrap(cg.dataProvider?.data) as Data
        let offset = y * cg.bytesPerRow + x * (cg.bitsPerPixel / 8)
        let little = cg.byteOrderInfo == .order32Little
        let r = Int(data[offset + (little ? 2 : 0)]), g = Int(data[offset + 1]), b = Int(data[offset + (little ? 0 : 2)])
        XCTAssertLessThan(r, 60, "pixel \(r),\(g),\(b)")
        XCTAssertGreaterThan(min(g, b), 200, "pixel \(r),\(g),\(b)")
    }
}
