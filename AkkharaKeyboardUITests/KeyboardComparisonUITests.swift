import XCTest

/// Apple's keyboard against Akkhara's on the same typos, in the simulator.
/// Not part of the normal run: it does nothing without COMPARE_CASES.
///
///     TEST_RUNNER_COMPARE_CASES=/abs/cases_en.tsv TEST_RUNNER_COMPARE_KEYBOARD=apple|akkhara \
///         xcodebuild test-without-building ... -only-testing:AkkharaKeyboardUITests/KeyboardComparisonUITests
///
/// Cases come from `typo_bench.py --export` (kind, context, typed, expected).
/// For each, the context and word are tapped key by key (characters off the
/// letter page with typeText, on both keyboards alike), then space; one line
/// per case is printed as `COMPARE<TAB>kind<TAB>typed<TAB>expected<TAB>got<TAB>text`. The simulator's keyboard
/// list should hold only the keyboards to compare, and Akkhara's Latin
/// languages only the language under test (see tools/latin_ngrams/compare_ios.sh).
final class KeyboardComparisonUITests: XCTestCase {

    func testCompare() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["COMPARE_CASES"] else { throw XCTSkip("COMPARE_CASES not set") }
        let akkhara = env["COMPARE_KEYBOARD"] == "akkhara"
        let cases = try String(contentsOfFile: path, encoding: .utf8)
            .split(separator: "\n").map { $0.components(separatedBy: "\t") }

        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        let field = app.textViews["tryOut"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()

        // Globe until the wanted keyboard shows: Akkhara's has Next Layout.
        let ours = app.keys["Next Layout"]
        for _ in 0..<5 where ours.waitForExistence(timeout: 2) != akkhara {
            app.buttons["Next keyboard"].tap()
        }
        XCTAssertEqual(ours.exists, akkhara, "wrong keyboard; keys: \(app.keys.allElementsBoundByIndex.map(\.label))")
        if akkhara {
            for _ in 0..<3 where !(app.keys["q"].exists || app.keys["Q"].exists) { ours.tap() }
            sleep(3)  // first launch builds the correction trees
        }
        let space = app.keys.matching(NSPredicate(format: "label IN {' ', 'space', 'Space', 'espace'}")).firstMatch
        XCTAssertTrue(space.exists, "no space key; keys: \(app.keys.allElementsBoundByIndex.map(\.label))")

        var text: String { field.value as? String ?? "" }
        for row in cases where row.count == 4 {
            let (kind, context, typed, expected) = (row[0], row[1], row[2], row[3])
            if !text.isEmpty { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count + 2)) }
            // Tapped, context too: text typeText inserts doesn't reach the
            // keyboard's state (it still capitalises as at a sentence start).
            for character in context.isEmpty ? typed : context + " " + typed {
                let lower = app.keys[String(character).lowercased()], upper = app.keys[String(character).uppercased()]
                if character == " " { space.tap() } else if lower.exists { lower.tap() }
                else if upper.exists { upper.tap() } else { field.typeText(String(character)) }
            }
            Thread.sleep(forTimeInterval: 0.4)  // let the bar's lookup land
            space.tap()
            Thread.sleep(forTimeInterval: 0.3)
            let final = text  // one read: a correction may still be landing
            let got = final.split(separator: " ").last.map(String.init) ?? ""
            print("COMPARE\t\(kind)\t\(typed)\t\(expected)\t\(got)\t\(final)")
        }
    }
}
