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
    /// and without the word's odds; the letters after the first are scored.
    /// Dictionary words should come out with fewer wrong letters, and words
    /// it lacks with not many more.
    func testTargetingCutsTypos() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let dictionary = try XCTUnwrap(AkkharaDictionary(
            path: root.appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path))
        var words: [String] = []
        dictionary.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, _, _ in
            if word.count >= 3, word.unicodeScalars.allSatisfy({ keys[$0] != nil }) { words.append(word) }
        }
        let common = Array(words.prefix(1000)), rare = Array(words.dropFirst(20_000).prefix(1000))
        // Names and slang the dictionary lacks: a common word with its third
        // letter swapped for the next one along the row, where not a word.
        let known = Set(words), row = Array("qwertyuiopasdfghjklzxcvbnm".unicodeScalars)
        let unknown = common.compactMap { word -> String? in
            var scalars = Array(word.unicodeScalars)
            guard let at = row.firstIndex(of: scalars[2]), at + 1 < row.count else { return nil }
            scalars[2] = row[at + 1]
            let made = String(String.UnicodeScalarView(scalars))
            return known.contains(made) ? nil : made
        }

        var cache: [String: [Unicode.Scalar: Int]] = [:]
        func counts(_ prefix: String) -> [Unicode.Scalar: Int] {
            if let hit = cache[prefix] { return hit }
            let counts = dictionary.nextCharacterCounts(prefix: prefix, langs: [AkkharaDictionary.langEnglish])
            cache[prefix] = counts
            return counts
        }
        func errors(_ words: [String], spread: Double, targeted: Bool) -> Double {
            var random = SplitMix(seed: 7)
            var wrong = 0, total = 0
            for word in words {
                var typed = ""
                for (index, intended) in word.unicodeScalars.enumerated() {
                    let key = keys[intended]!
                    let point = CGPoint(x: key.midX + random.gaussian() * spread * pitch,
                                        y: key.midY + random.gaussian() * spread * pitch)
                    let counts = targeted && index > 0 ? counts(typed) : [:]
                    let hit = letter(at: point, counts: counts)
                        ?? keys.min { distance($0.value, point) < distance($1.value, point) }!.key
                    typed.unicodeScalars.append(hit)
                    if index > 0 { total += 1; if hit != intended { wrong += 1 } }
                }
            }
            return Double(wrong) / Double(total)
        }

        for spread in [0.2, 0.3] {
            let commonBefore = errors(common, spread: spread, targeted: false)
            let commonAfter = errors(common, spread: spread, targeted: true)
            let rareBefore = errors(rare, spread: spread, targeted: false)
            let rareAfter = errors(rare, spread: spread, targeted: true)
            let unknownBefore = errors(unknown, spread: spread, targeted: false)
            let unknownAfter = errors(unknown, spread: spread, targeted: true)
            print(String(format: "KeyTargeting spread %.1f: common words %.1f%% → %.1f%% wrong letters, rare %.1f%% → %.1f%%, unknown %.1f%% → %.1f%%",
                         spread, commonBefore * 100, commonAfter * 100, rareBefore * 100, rareAfter * 100,
                         unknownBefore * 100, unknownAfter * 100))
            XCTAssertLessThan(commonAfter, commonBefore * 0.8)
            XCTAssertLessThan(rareAfter, rareBefore)
            XCTAssertLessThan(unknownAfter - unknownBefore, 0.015)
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
