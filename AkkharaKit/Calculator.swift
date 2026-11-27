import Foundation

/// Nintype-style sums in the suggestion bar: "12+3×4" before the cursor
/// offers "=24", "12+3=" offers "15". The offer is exactly the text a pick adds.
enum Calculator {
    private static let khmerDigits = Array("០១២៣៤៥៦៧៨៩")
    private static let allowed = Set("0123456789០១២៣៤៥៦៧៨៩+-−*×/÷^%()., ")

    static func suggestion(before: String) -> String? {
        var text = Substring(before.suffix(80))
        while text.last == " " { text.removeLast() }
        let equals = text.last == "="
        if equals { text.removeLast() }
        var run = Substring(text.reversed().prefix { allowed.contains($0) }.reversed())
        // The longest part that is a sum: "in 2024 5+5" is 5+5.
        while !run.isEmpty {
            if let value = evaluate(run) {
                let khmer = run.contains { khmerDigits.contains($0) }
                guard var result = format(value) else { return nil }
                if khmer { result = String(result.map { $0.wholeNumberValue.map { khmerDigits[$0] } ?? $0 }) }
                return equals ? result : "=" + result
            }
            guard let space = run.firstIndex(of: " ") else { return nil }
            run = run[run.index(after: space)...]
        }
        return nil
    }

    private static func format(_ value: Double) -> String? {
        guard value.isFinite, abs(value) < 1e15 else { return nil }
        var text = String(format: "%.10f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    /// nil unless all of `text` is a sum with at least one operation.
    private static func evaluate(_ text: Substring) -> Double? {
        var parser = Parser(chars: text.map { c in
            if let digit = khmerDigits.firstIndex(of: c) { return Character(String(digit)) }
            return c == "×" ? "*" : c == "÷" ? "/" : c == "−" ? "-" : c
        })
        guard let value = parser.sum(), parser.peek() == nil, parser.operations > 0 else { return nil }
        return value
    }

    private struct Parser {
        let chars: [Character]
        var index = 0
        var operations = 0
        var depth = 0

        mutating func peek() -> Character? {
            while index < chars.count, chars[index] == " " { index += 1 }
            return index < chars.count ? chars[index] : nil
        }

        mutating func take(_ options: String) -> Character? {
            guard let c = peek(), options.contains(c) else { return nil }
            index += 1
            return c
        }

        mutating func sum() -> Double? {
            guard var value = product() else { return nil }
            while let op = take("+-") {
                guard let next = product() else { return nil }
                value = op == "+" ? value + next : value - next
                operations += 1
            }
            return value
        }

        mutating func product() -> Double? {
            guard var value = signed() else { return nil }
            while let op = take("*/(") {
                if op == "(" { index -= 1 } // 2(3+4)
                guard let next = signed() else { return nil }
                value = op == "/" ? value / next : value * next
                operations += 1
            }
            return value
        }

        mutating func signed() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 20 else { return nil }
            if let sign = take("+-") { return signed().map { sign == "-" ? -$0 : $0 } }
            guard let base = percent() else { return nil }
            guard take("^") != nil else { return base }
            guard let exponent = signed() else { return nil }
            operations += 1
            return pow(base, exponent)
        }

        mutating func percent() -> Double? {
            guard var value = primary() else { return nil }
            while take("%") != nil {
                value /= 100
                operations += 1
            }
            return value
        }

        mutating func primary() -> Double? {
            if take("(") != nil {
                guard let value = sum(), take(")") != nil else { return nil }
                return value
            }
            guard peek() != nil else { return nil }
            var digits = ""
            while index < chars.count {
                let c = chars[index]
                if c.isASCII, c.isNumber || c == "." {
                    digits.append(c)
                } else if c != "," || !isThousandsComma(at: index) {
                    break
                }
                index += 1
            }
            // A leading zero is a date or a phone number (012-345-678), not a sum.
            if digits.count > 1, digits.first == "0", digits.dropFirst().first != "." { return nil }
            return Double(digits)
        }

        /// 1,000 — a comma followed by exactly three digits.
        func isThousandsComma(at i: Int) -> Bool {
            func isDigit(_ j: Int) -> Bool { j >= 0 && j < chars.count && chars[j].isASCII && chars[j].isNumber }
            return isDigit(i - 1) && (1...3).allSatisfy { isDigit(i + $0) } && !isDigit(i + 4)
        }
    }
}
