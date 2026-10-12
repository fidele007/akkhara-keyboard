import XCTest

final class KeyTargetingTests: XCTestCase {

    /// QWERTY at iPhone size: 36pt pitch, 7pt gaps, rows offset like iOS.
    private let pitch: CGFloat = 36
    private lazy var keys: [Unicode.Scalar: CGRect] = {
        var keys: [Unicode.Scalar: CGRect] = [:]
        for (row, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            let indent = CGFloat(row) * pitch / 2 + (row == 2 ? pitch : 0)
            for (column, letter) in letters.unicodeScalars.enumerated() {
                let x = indent + CGFloat(column) * pitch
                keys[letter] = CGRect(x: x + 3.5, y: CGFloat(row) * 54 + 5.5, width: pitch - 7, height: 43)
            }
        }
        return keys
    }()

    private func letter(at point: CGPoint, counts: [Unicode.Scalar: Int]) -> Unicode.Scalar? {
        KeyTargeting.letter(at: point, keys: keys, counts: counts, pitch: pitch)
    }

    func testAnEdgeTapGoesToTheLikelyLetter() throws {
        // On w, just short of the w|e edge, after "th".
        let w = try XCTUnwrap(keys["w"]), e = try XCTUnwrap(keys["e"])
        let edge = CGPoint(x: w.maxX - 3, y: w.midY)
        XCTAssertEqual(letter(at: edge, counts: [:]), "w", "without odds the drawn key wins")
        XCTAssertEqual(letter(at: edge, counts: ["e": 900, "r": 50, "w": 1]), "e")
        XCTAssertLessThan(edge.x, e.minX)
    }

    func testATapInsideAKeyStaysOnItWhateverTheOdds() throws {
        let w = try XCTUnwrap(keys["w"])
        XCTAssertEqual(letter(at: CGPoint(x: w.midX, y: w.midY), counts: ["e": 1_000_000]), "w")
        XCTAssertEqual(letter(at: CGPoint(x: w.midX + 0.15 * pitch, y: w.midY), counts: ["e": 1_000_000]), "w")
    }

    func testATapOutOfEveryKeysReachIsNoLetter() {
        XCTAssertNil(letter(at: CGPoint(x: -40, y: 20), counts: ["q": 1]))
    }

    /// Words typed with taps scattered around each key's centre, read with
    /// and without the word's odds; the characters after the first are
    /// scored. Dictionary words should come out with fewer wrong letters, and
    /// words it lacks with not many more.
    func testTargetingCutsTypos() throws {
        let results = try benchmark(lang: AkkharaDictionary.langEnglish, pages: [keys], pitch: pitch, rareFrom: 20_000)
        for result in results {
            XCTAssertLessThan(result.common.after, result.common.before * 0.8)
            XCTAssertLessThan(result.rare.after, result.rare.before)
            XCTAssertLessThan(result.unknown.after - result.unknown.before, 0.015)
        }
    }

    /// The same on Khmer NiDA at iPhone width, each character tapped on the
    /// page that holds it (a SHIFT character by flick, on its key).
    func testTargetingOnKhmer() throws {
        let layout = KhmerLayout.nida
        let width: CGFloat = 393
        var base: [Unicode.Scalar: CGRect] = [:], shift: [Unicode.Scalar: CGRect] = [:]
        for (r, row) in layout.rows.enumerated() {
            let keyWidth = width * (r == layout.rows.count - 1 ? layout.lastRowKeyWidth : layout.keyWidth) / 100
            let start = (width - CGFloat(row.count) * keyWidth) / 2
            for (j, spec) in row.enumerated() {
                let frame = CGRect(x: start + CGFloat(j) * keyWidth + 3.7, y: CGFloat(r) * 54 + 5.5,
                                   width: keyWidth - 7.4, height: 43)
                for (page, text) in [(0, spec.label), (1, spec.shift ?? spec.label)]
                where text.unicodeScalars.count == 1 {
                    if page == 0 { base[text.unicodeScalars.first!] = frame } else { shift[text.unicodeScalars.first!] = frame }
                }
            }
        }
        let pitch = width * layout.keyWidth / 100
        _ = try benchmark(lang: AkkharaDictionary.langKhmer, pages: [base, shift], pitch: pitch, rareFrom: 10_000)
    }

    typealias Rates = (before: Double, after: Double)

    /// Wrong-character rates for common, rare and unknown words of `lang` at
    /// two tap spreads, printed. Each character is tapped on the first of
    /// `pages` holding it, and read among that page's keys.
    private func benchmark(lang: Int32, pages: [[Unicode.Scalar: CGRect]], pitch: CGFloat,
                           rareFrom: Int) throws -> [(common: Rates, rare: Rates, unknown: Rates)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let dictionary = try XCTUnwrap(AkkharaDictionary(
            path: root.appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path))
        func page(of scalar: Unicode.Scalar) -> [Unicode.Scalar: CGRect]? { pages.first { $0[scalar] != nil } }
        var words: [String] = []
        dictionary.forEachUnigram(lang: lang) { word, _, _ in
            if word.unicodeScalars.count >= 3, word.unicodeScalars.allSatisfy({ page(of: $0) != nil }) {
                words.append(word)
            }
        }
        let common = Array(words.prefix(1000)), rare = Array(words.dropFirst(rareFrom).prefix(1000))
        // Names and slang the dictionary lacks: a common word with its third
        // character swapped for the nearest other key on its page, where
        // that is not a word.
        let known = Set(words)
        let unknown = common.compactMap { word -> String? in
            var scalars = Array(word.unicodeScalars)
            guard let keys = page(of: scalars[2]), let frame = keys[scalars[2]],
                  let near = keys.filter({ $0.key != scalars[2] })
                    .min(by: { distance($0.value, CGPoint(x: frame.midX, y: frame.midY))
                                < distance($1.value, CGPoint(x: frame.midX, y: frame.midY)) })?.key
            else { return nil }
            scalars[2] = near
            let made = String(String.UnicodeScalarView(scalars))
            return known.contains(made) ? nil : made
        }

        var cache: [String: [Unicode.Scalar: Int]] = [:]
        func counts(_ prefix: String) -> [Unicode.Scalar: Int] {
            if let hit = cache[prefix] { return hit }
            let counts = dictionary.nextCharacterCounts(prefix: prefix, langs: [lang])
            cache[prefix] = counts
            return counts
        }
        func errors(_ words: [String], spread: Double, targeted: Bool) -> Double {
            var random = SplitMix(seed: 7)
            var wrong = 0, total = 0
            for word in words {
                var typed = ""
                for (index, intended) in word.unicodeScalars.enumerated() {
                    let keys = page(of: intended)!, key = keys[intended]!
                    let point = CGPoint(x: key.midX + random.gaussian() * spread * pitch,
                                        y: key.midY + random.gaussian() * spread * pitch)
                    let counts = targeted && index > 0 ? counts(typed) : [:]
                    let hit = KeyTargeting.letter(at: point, keys: keys, counts: counts, pitch: pitch)
                        ?? keys.min { distance($0.value, point) < distance($1.value, point) }!.key
                    typed.unicodeScalars.append(hit)
                    if index > 0 { total += 1; if hit != intended { wrong += 1 } }
                }
            }
            return Double(wrong) / Double(total)
        }

        return [0.2, 0.3].map { spread in
            func rates(_ words: [String]) -> Rates {
                (errors(words, spread: spread, targeted: false), errors(words, spread: spread, targeted: true))
            }
            let result = (common: rates(common), rare: rates(rare), unknown: rates(unknown))
            print(String(format: "KeyTargeting lang %d spread %.1f: common words %.1f%% → %.1f%% wrong, rare %.1f%% → %.1f%%, unknown %.1f%% → %.1f%%",
                         lang, spread, result.common.before * 100, result.common.after * 100,
                         result.rare.before * 100, result.rare.after * 100,
                         result.unknown.before * 100, result.unknown.after * 100))
            return result
        }
    }

    private func distance(_ rect: CGRect, _ point: CGPoint) -> CGFloat {
        hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
    }
}

/// A seeded generator, so the benchmark scatters taps the same way each run.
private struct SplitMix {
    var seed: UInt64
    mutating func next() -> Double {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
    /// Box–Muller: a standard normal sample.
    mutating func gaussian() -> CGFloat {
        CGFloat(sqrt(-2 * log(max(next(), .leastNonzeroMagnitude))) * cos(2 * .pi * next()))
    }
}
