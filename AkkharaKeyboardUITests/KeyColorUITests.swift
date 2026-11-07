import XCTest

/// With `key_theme_key_color` set in the App Group to 0x2F7CED (3112173), the keys are painted blue.
/// Seed it first: `simctl spawn <dev> defaults write <group plist> key_theme_key_color -int 3112173`.
final class KeyColorUITests: XCTestCase {

    func testKeysTakeThePickedColour() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        let field = app.textViews["tryOut"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        let ours = app.keys["Next Layout"]
        for _ in 0..<5 where !ours.waitForExistence(timeout: 2) { app.buttons["Next keyboard"].tap() }
        for _ in 0..<3 where !(app.keys["q"].exists || app.keys["Q"].exists) { ours.tap() }
        let key = app.keys["q"].exists ? app.keys["q"] : app.keys["Q"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)

        let shot = XCUIScreen.main.screenshot()
        add(XCTAttachment(screenshot: shot))
        guard let cg = shot.image.cgImage else { return XCTFail("no screenshot") }
        let scale = CGFloat(cg.width) / app.frame.width
        // Just inside the key's left edge, clear of its letter.
        let frame = key.frame
        let x = Int((frame.minX + 4) * scale), y = Int(frame.midY * scale)
        let data = try XCTUnwrap(cg.dataProvider?.data) as Data
        let bytesPerPixel = cg.bitsPerPixel / 8, offset = y * cg.bytesPerRow + x * bytesPerPixel
        // Little-endian 32-bit pixels are BGRA, big-endian ones RGBA.
        let little = cg.byteOrderInfo == .order32Little
        let r = Int(data[offset + (little ? 2 : 0)]), g = Int(data[offset + 1]), b = Int(data[offset + (little ? 0 : 2)])
        // The key reads blue: 0x2F7CED is (47, 124, 237). Default keys are white or grey.
        XCTAssertGreaterThan(b, 180, "pixel \(r),\(g),\(b)")
        XCTAssertLessThan(r, 120, "pixel \(r),\(g),\(b)")
    }

    /// With only `key_plate_color` set to 0x333333 (3355443), the area around the keys is dark grey.
    func testPlateTakesThePickedColour() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        app.textViews["tryOut"].tap()
        let ours = app.keys["Next Layout"]
        for _ in 0..<5 where !ours.waitForExistence(timeout: 2) { app.buttons["Next keyboard"].tap() }
        for _ in 0..<3 where !(app.keys["q"].exists || app.keys["Q"].exists) { ours.tap() }
        let key = app.keys["q"].exists ? app.keys["q"] : app.keys["Q"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        let shot = XCUIScreen.main.screenshot()
        add(XCTAttachment(screenshot: shot))
        let cg = try XCTUnwrap(shot.image.cgImage)
        let scale = CGFloat(cg.width) / app.frame.width
        // The strip of plate left of the first key.
        let x = Int(2 * scale), y = Int(key.frame.midY * scale)
        let data = try XCTUnwrap(cg.dataProvider?.data) as Data
        let offset = y * cg.bytesPerRow + x * (cg.bitsPerPixel / 8)
        let little = cg.byteOrderInfo == .order32Little
        let r = Int(data[offset + (little ? 2 : 0)]), g = Int(data[offset + 1]), b = Int(data[offset + (little ? 0 : 2)])
        XCTAssertLessThan(max(r, g, b), 90, "pixel \(r),\(g),\(b)")
    }
}

/// With a photo seeded in the App Group (`keyboard-background.jpg`, solid 0xE07020, with
/// `key_background_image_color` 14708768 and `key_style` 1 (translucent)), the area around the
/// keys shows the photo and the keys let it through instead of staying solid white.
final class PhotoBackgroundUITests: XCTestCase {

    func testPhotoShowsAroundAndThroughTheKeys() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        app.textViews["tryOut"].tap()
        let ours = app.keys["Next Layout"]
        for _ in 0..<5 where !ours.waitForExistence(timeout: 2) { app.buttons["Next keyboard"].tap() }
        for _ in 0..<3 where !(app.keys["q"].exists || app.keys["Q"].exists) { ours.tap() }
        let key = app.keys["q"].exists ? app.keys["q"] : app.keys["Q"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        let shot = XCUIScreen.main.screenshot()
        add(XCTAttachment(screenshot: shot))
        let cg = try XCTUnwrap(shot.image.cgImage)
        let scale = CGFloat(cg.width) / app.frame.width
        let data = try XCTUnwrap(cg.dataProvider?.data) as Data
        let little = cg.byteOrderInfo == .order32Little
        func pixel(_ px: CGFloat, _ py: CGFloat) -> (r: Int, g: Int, b: Int) {
            let offset = Int(py * scale) * cg.bytesPerRow + Int(px * scale) * (cg.bitsPerPixel / 8)
            return (Int(data[offset + (little ? 2 : 0)]), Int(data[offset + 1]), Int(data[offset + (little ? 0 : 2)]))
        }
        let plate = pixel(2, key.frame.midY)
        XCTAssertLessThan(plate.b, 100, "plate \(plate)")
        XCTAssertGreaterThan(plate.r, 180, "plate \(plate)")
        let inKey = pixel(key.frame.minX + 4, key.frame.midY)
        XCTAssertLessThan(inKey.b, 235, "key \(inKey)")
    }
}
