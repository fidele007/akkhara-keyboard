import XCTest
@testable import AkkharaKeyboard

final class CalculatorTests: XCTestCase {
    func testSums() {
        let cases: [(String, String?)] = [
            ("12+3", "=15"), ("12+3=", "15"), ("I owe 2 + 3 * 4 =", "14"), ("in 2024 5+5", "=10"),
            ("1,000×2", "=2000"), ("7÷2", "=3.5"), ("0.1+0.2", "=0.3"), ("2^10", "=1024"),
            ("2(3+4)", "=14"), ("200*15%", "=30"), ("-5+3", "=-2"), ("១២+៣", "=១៥"), ("តម្លៃ5-8", "=-3"),
            ("12", nil), ("12+", nil), ("-5", nil), ("1/0", nil), ("012-345-678", nil),
            ("42,84+3", "=45,84"), ("0,5×3=", "1,5"), ("1,5,3+1", nil),
            ("12+3=15", nil), ("hello", nil), ("(2+3", nil), ("", nil),
        ]
        for (before, expected) in cases {
            XCTAssertEqual(Calculator.suggestion(before: before), expected, before)
        }
    }

    func testReplacement() {
        let cases = [("42,84+3", 7, "45,84"), ("I owe 2+3", 3, "5"), ("12+3 = ", 7, "15")]
        for (before, scalars, result) in cases {
            let edit = Calculator.replacement(before: before)
            XCTAssertEqual(edit?.scalars, scalars, before)
            XCTAssertEqual(edit?.result, result, before)
        }
    }
}
