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

    /// Khmer as the keyboard sees it: TypingBenchmarkText's sentences typed
    /// without spaces on NiDA's base page, SHIFT characters flicked on their
    /// key, so each key weighs both its characters. The odds are those of
    /// the word being typed (`nextCharacterCounts(unspaced:)`), the segmenter
    /// assumed to find where it began; at each word's first character that is
    /// still the previous word, which may have ended. Also printed for the
    /// same text with each word's second character swapped for its nearest
    /// key: words the dictionary lacks.
    func testTargetingOnKhmerText() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let dictionary = try XCTUnwrap(AkkharaDictionary(
            path: root.appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path))
        let sentences = try String(contentsOf: root.appendingPathComponent("AkkharaKeyboardTests/TypingBenchmarkText.txt"),
                                   encoding: .utf8)
            .split(separator: "\n").filter { !$0.hasPrefix("#") }
            .map { $0.split(separator: " ").map(String.init) }

        let layout = KhmerLayout.nida, width: CGFloat = 393
        let pitch = width * layout.keyWidth / 100
        var frames: [Unicode.Scalar: CGRect] = [:]
        // Each single-scalar character's key (by label), and whether it's flicked.
        var keyOf: [Unicode.Scalar: (key: Unicode.Scalar, flick: Bool)] = [:]
        var shiftOf: [Unicode.Scalar: Unicode.Scalar] = [:]
        for (r, row) in layout.rows.enumerated() {
            let keyWidth = width * (r == layout.rows.count - 1 ? layout.lastRowKeyWidth : layout.keyWidth) / 100
            let start = (width - CGFloat(row.count) * keyWidth) / 2
            for (j, spec) in row.enumerated() {
                guard spec.label.unicodeScalars.count == 1, let label = spec.label.unicodeScalars.first else { continue }
                frames[label] = CGRect(x: start + CGFloat(j) * keyWidth + 3.7, y: CGFloat(r) * 54 + 5.5,
                                       width: keyWidth - 7.4, height: 43)
                keyOf[label] = (label, false)
                if let shift = spec.shift, shift.unicodeScalars.count == 1, let s = shift.unicodeScalars.first {
                    shiftOf[label] = s
                    if keyOf[s] == nil { keyOf[s] = (label, true) }
                }
            }
        }
        func nearestKey(to point: CGPoint) -> Unicode.Scalar {
            frames.min { distance($0.value, point) < distance($1.value, point) }!.key
        }
        let unknown = sentences.map { words in
            words.map { word -> String in
                var scalars = Array(word.unicodeScalars)
                guard scalars.count >= 3, let key = keyOf[scalars[1]], !key.flick, let frame = frames[key.key],
                      let near = frames.filter({ $0.key != key.key })
                        .min(by: { distance($0.value, CGPoint(x: frame.midX, y: frame.midY))
                                    < distance($1.value, CGPoint(x: frame.midX, y: frame.midY)) })?.key
                else { return word }
                scalars[1] = near
                return String(String.UnicodeScalarView(scalars))
            }
        }

        var cache: [String: [Unicode.Scalar: Int]] = [:]
        func keyCounts(after prefix: String) -> [Unicode.Scalar: Int] {
            if let hit = cache[prefix] { return hit }
            let counts = dictionary.nextCharacterCounts(unspaced: prefix, lang: AkkharaDictionary.langKhmer)
            var keys: [Unicode.Scalar: Int] = [:]
            for label in frames.keys {
                keys[label] = (counts[label] ?? 0) + (shiftOf[label].flatMap { counts[$0] } ?? 0)
            }
            cache[prefix] = keys
            return keys
        }
        func errors(_ sentences: [[String]], spread: Double, targeted: Bool) -> Double {
            var random = SplitMix(seed: 7)
            var wrong = 0, total = 0
            for _ in 0..<20 {
                for words in sentences {
                    var previous = ""
                    for word in words {
                        var typed = ""
                        for intended in word.unicodeScalars {
                            guard let (key, flick) = keyOf[intended], let frame = frames[key] else {
                                typed.unicodeScalars.append(intended)  // held for, not scored
                                continue
                            }
                            let point = CGPoint(x: frame.midX + random.gaussian() * spread * pitch,
                                                y: frame.midY + random.gaussian() * spread * pitch)
                            let counts = targeted ? keyCounts(after: typed.isEmpty ? previous : typed) : [:]
                            let hit = KeyTargeting.letter(at: point, keys: frames, counts: counts, pitch: pitch)
                                ?? nearestKey(to: point)
                            typed.unicodeScalars.append(flick ? shiftOf[hit] ?? hit : hit)
                            total += 1
                            if hit != key { wrong += 1 }
                        }
                        previous = typed
                    }
                }
            }
            return Double(wrong) / Double(total)
        }

        for spread in [0.2, 0.3] {
            let before = errors(sentences, spread: spread, targeted: false)
            let after = errors(sentences, spread: spread, targeted: true)
            let unknownBefore = errors(unknown, spread: spread, targeted: false)
            let unknownAfter = errors(unknown, spread: spread, targeted: true)
            print(String(format: "KeyTargeting Khmer text spread %.1f: %.1f%% → %.1f%% wrong keys, with unknown words %.1f%% → %.1f%%",
                         spread, before * 100, after * 100, unknownBefore * 100, unknownAfter * 100))
            XCTAssertLessThan(after, before * 0.8)
            XCTAssertLessThan(unknownAfter - unknownBefore, 0.015)
        }

        // A typist tapping low and right of every key: wrong keys with the
        // drawn keys, then with keys moved by a TouchModel learned, as the
        // keyboard learns it, from runs that came out as meant (other taps
        // of the same text). Base-page keys only: flicks teach nothing.
        func biased(_ bias: CGVector, model: TouchModel?, learn: inout TouchModel?, seed: UInt64) -> Double {
            var random = SplitMix(seed: seed)
            var wrong = 0, total = 0
            let moved = Dictionary(uniqueKeysWithValues: frames.map { label, frame in
                let shift = model?.shift(of: label, pitch: pitch) ?? .zero
                return (label, frame.offsetBy(dx: shift.dx, dy: shift.dy))
            })
            for _ in 0..<5 {
                for words in sentences {
                    var previous = ""
                    for word in words {
                        var typed = "", taps: [(Unicode.Scalar, CGPoint)] = [], asMeant = true
                        for intended in word.unicodeScalars {
                            guard let (key, flick) = keyOf[intended], let frame = frames[key] else {
                                typed.unicodeScalars.append(intended)
                                continue
                            }
                            let point = CGPoint(x: frame.midX + (bias.dx + random.gaussian() * 0.2) * pitch,
                                                y: frame.midY + (bias.dy + random.gaussian() * 0.2) * pitch)
                            let hit = KeyTargeting.letter(at: point, keys: moved,
                                                          counts: keyCounts(after: typed.isEmpty ? previous : typed),
                                                          pitch: pitch) ?? nearestKey(to: point)
                            typed.unicodeScalars.append(flick ? shiftOf[hit] ?? hit : hit)
                            if !flick { taps.append((hit, point)) }
                            total += 1
                            if hit != key { wrong += 1; asMeant = false }
                        }
                        if asMeant {
                            for (label, point) in taps {
                                let frame = frames[label]!
                                learn?.record(label, tap: point, centre: CGPoint(x: frame.midX, y: frame.midY), pitch: pitch)
                            }
                        }
                        previous = typed
                    }
                }
            }
            return Double(wrong) / Double(total)
        }
        for (name, bias) in [("biased", CGVector(dx: 0.2, dy: 0.3)), ("unbiased", CGVector.zero)] {
            var none: TouchModel? = nil, learned: TouchModel? = TouchModel()
            let drawn = biased(bias, model: nil, learn: &none, seed: 11)
            _ = biased(bias, model: nil, learn: &learned, seed: 3)
            let after = biased(bias, model: learned, learn: &none, seed: 11)
            print(String(format: "TouchModel Khmer %@ typist: %.1f%% → %.1f%% wrong keys", name, drawn * 100, after * 100))
            if name == "biased" { XCTAssertLessThan(after, drawn * 0.7) } else { XCTAssertLessThan(after, drawn + 0.005) }
        }
    }

    /// A typist whose taps land low and right of every key (thumb on the
    /// right): words typed with the drawn keys, then with the keys moved by
    /// a TouchModel learned from earlier words that came out right, as the
    /// keyboard learns it. Also a typist with no bias, whom the model must
    /// not hurt.
    func testPersonalTouchModelFollowsABiasedTypist() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let dictionary = try XCTUnwrap(AkkharaDictionary(
            path: root.appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path))
        var words: [String] = []
        dictionary.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, _, _ in
            if word.unicodeScalars.count >= 3, word.unicodeScalars.allSatisfy({ self.keys[$0] != nil }) { words.append(word) }
        }
        let training = Array(words.prefix(1500)), test = Array(words.dropFirst(1500).prefix(1000))
        var cache: [String: [Unicode.Scalar: Int]] = [:]
        func counts(_ prefix: String) -> [Unicode.Scalar: Int] {
            if let hit = cache[prefix] { return hit }
            let counts = dictionary.nextCharacterCounts(prefix: prefix, langs: [AkkharaDictionary.langEnglish])
            cache[prefix] = counts
            return counts
        }
        /// Each word's taps and the letters read from them, with keys moved by `model`.
        func type(_ words: [String], bias: CGVector, model: TouchModel?, learn: inout TouchModel?,
                  random: inout SplitMix) -> (wrong: Int, total: Int) {
            var wrong = 0, total = 0
            for word in words {
                var typed = "", taps: [(Unicode.Scalar, CGPoint)] = []
                for (index, intended) in word.unicodeScalars.enumerated() {
                    let key = keys[intended]!
                    let point = CGPoint(x: key.midX + bias.dx * pitch + random.gaussian() * 0.2 * pitch,
                                        y: key.midY + bias.dy * pitch + random.gaussian() * 0.2 * pitch)
                    let moved = Dictionary(uniqueKeysWithValues: keys.map { letter, frame in
                        let shift = model?.shift(of: letter, pitch: pitch) ?? .zero
                        return (letter, frame.offsetBy(dx: shift.dx, dy: shift.dy))
                    })
                    let hit = KeyTargeting.letter(at: point, keys: moved, counts: index > 0 ? counts(typed) : [:], pitch: pitch)
                        ?? moved.min { distance($0.value, point) < distance($1.value, point) }!.key
                    typed.unicodeScalars.append(hit)
                    taps.append((hit, point))
                    total += 1
                    if hit != intended { wrong += 1 }
                }
                // The keyboard learns only from words committed as tapped and known.
                if typed == word {
                    for (letter, point) in taps {
                        let key = keys[letter]!
                        learn?.record(letter, tap: point, centre: CGPoint(x: key.midX, y: key.midY), pitch: pitch)
                    }
                }
            }
            return (wrong, total)
        }
        for (name, bias) in [("biased", CGVector(dx: 0.2, dy: 0.3)), ("unbiased", CGVector.zero)] {
            var random = SplitMix(seed: 11), none: TouchModel? = nil, learned: TouchModel? = TouchModel()
            let drawn = type(test, bias: bias, model: nil, learn: &none, random: &random)
            random = SplitMix(seed: 3)
            _ = type(training, bias: bias, model: nil, learn: &learned, random: &random)
            random = SplitMix(seed: 11)
            let moved = type(test, bias: bias, model: learned, learn: &none, random: &random)
            let before = Double(drawn.wrong) / Double(drawn.total), after = Double(moved.wrong) / Double(moved.total)
            print(String(format: "TouchModel %@ typist: %.1f%% → %.1f%% wrong letters", name, before * 100, after * 100))
            if name == "biased" { XCTAssertLessThan(after, before * 0.7) } else { XCTAssertLessThan(after, before + 0.003) }
        }
    }

    func testTouchModelShrinksFewTapsAndClampsItsShift() {
        var model = TouchModel()
        let centre = CGPoint(x: 100, y: 100)
        model.record("a", tap: CGPoint(x: 110, y: 100), centre: centre, pitch: 40)
        XCTAssertEqual(model.shift(of: "a", pitch: 40).dx, 10 / 21, accuracy: 0.01, "one tap counts 1/21")
        model.record("a", tap: CGPoint(x: 140, y: 100), centre: centre, pitch: 40)
        XCTAssertEqual(model.offsets["a"]?.count, 1, "a tap a whole key away teaches nothing")
        for _ in 0..<500 { model.record("b", tap: CGPoint(x: 120, y: 100), centre: centre, pitch: 40) }
        XCTAssertEqual(model.shift(of: "b", pitch: 40).dx, 14, accuracy: 0.01, "clamped at 0.35 pitch")
        XCTAssertEqual(model.shift(of: "c", pitch: 40), .zero)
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
