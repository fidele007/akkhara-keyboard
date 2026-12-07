import XCTest

/// Types the promo video's demos on the real keyboard at a human pace.
/// Not a regression test: tools/promo/record.sh runs one of these while
/// `simctl io recordVideo` films the simulator, and trims to the marks each
/// test writes (just before typing, and at teardown). Every tap is logged
/// with its time and screen position, so the video can draw a touch ripple
/// and play a click on it.
final class PromoDemoUITests: XCTestCase {

    private var app: XCUIApplication!
    private var taps: [String] = []

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        sleep(2)
    }

    /// The take ends here, while the app is still up: the script trims the
    /// home screen that follows the app closing.
    override func tearDownWithError() throws {
        try? "\(Date().timeIntervalSince1970)\n".write(toFile: "/tmp/promo-end.txt", atomically: true, encoding: .utf8)
        try? taps.joined(separator: "\n").write(toFile: "/tmp/promo-taps.txt", atomically: true, encoding: .utf8)
    }

    /// The Akkhara keyboard's Latin layout, in the try-out box.
    private func openKeyboard() {
        let field = app.textViews["tryOut"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        let ours = app.keys["Next Layout"]
        for _ in 0..<4 where !ours.waitForExistence(timeout: 3) {
            let globe = app.buttons["Next keyboard"]
            guard globe.exists else { break }
            globe.tap()
        }
        for _ in 0..<3 where !(app.keys["q"].exists || app.keys["Q"].exists) { ours.tap() }
        sleep(3)
    }

    /// Seconds since the epoch, written to a file the script reads to trim the take.
    private func markStart() {
        try? "\(Date().timeIntervalSince1970)\n".write(toFile: "/tmp/promo-mark.txt", atomically: true, encoding: .utf8)
    }

    /// Log where and when a tap lands (screen points), then make it.
    private func tap(_ element: XCUIElement) {
        let frame = element.frame
        taps.append("\(Date().timeIntervalSince1970) \(frame.midX) \(frame.midY)")
        element.tap()
    }

    private func type(_ text: String, pause: TimeInterval = 0.22) {
        for character in text {
            if character == " " {
                tap(app.keys["Space"])
            } else {
                let lower = app.keys[String(character).lowercased()], upper = app.keys[String(character).uppercased()]
                tap(lower.exists ? lower : upper)
            }
            Thread.sleep(forTimeInterval: pause)
        }
    }

    /// Roman letters become Khmer as you press Space.
    func testRoman() {
        openKeyboard()
        markStart()
        type("sneha ")
        sleep(2)
        // A fresh field: the verified sentence converts whole only without a word before it.
        while !((app.textViews["tryOut"].value as? String) ?? "").isEmpty { tap(app.keys["Delete"]) }
        type("kom chhlaeuy tha te ")
        sleep(2)
    }

    /// ក្ដារចុច on the Khmer layout, the subscript ្ដ typed by flicking up on ដ.
    func testFlick() {
        openKeyboard()
        let next = app.keys["Next Layout"]
        for _ in 0..<3 where !app.keys["ក"].exists { next.tap() }
        markStart()
        func press(_ key: String) { tap(app.keys[key]); Thread.sleep(forTimeInterval: 0.5) }
        func flickUp(_ key: String) {
            let k = app.keys[key]
            let frame = k.frame
            taps.append("\(Date().timeIntervalSince1970) \(frame.midX) \(frame.midY)")
            k.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: k.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.3)))
            Thread.sleep(forTimeInterval: 0.9)
        }
        press("ក"); flickUp("ដ"); press("ា"); press("រ"); press("ច"); press("ុ"); press("ច")
        sleep(3)
    }

    /// An emoji offered in the bar for a word, tapped in.
    func testEmoji() throws {
        openKeyboard()
        markStart()
        type("I love my cat")
        sleep(2)
        // One snapshot: walking live elements is slow and races the bar's redraws.
        var label: String?
        func walk(_ node: XCUIElementSnapshot) {
            if label == nil, node.elementType == .button,
               node.label.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) { label = node.label }
            node.children.forEach(walk)
        }
        walk(try! app.snapshot())
        let emoji = try XCTUnwrap(label, "no emoji in the bar")
        tap(app.buttons[emoji].firstMatch)
        sleep(3)
    }

    /// A slip fixed as you go, in English.
    func testCorrection() {
        openKeyboard()
        markStart()
        type("How should I tesy ")
        sleep(2)
        type("I went to thr ")
        sleep(2)
    }
}
