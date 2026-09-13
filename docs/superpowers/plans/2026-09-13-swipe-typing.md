# Swipe Typing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a user type a whole word with one continuous finger path on the Khmer NiDA page and the English QWERTY page, decoded entirely on-device.

**Architecture:** A touch path is resampled to 32 points and compared against ideal paths ("templates") built from the key centres of candidate words. Candidates come from a key-sequence index: because every Khmer key is exactly `{main, sub}`, a path yields a *key* sequence and the lexicon resolves which character was meant, so SHIFT-page characters need no separate gesture. Ranking blends path distance with unigram frequency and the existing bigram context signal. No ML, no new dependency.

**Tech Stack:** Swift, UIKit, XCTest, SQLite (existing `khmerlang.sqlite`), CoreGraphics.

**Spec:** `docs/superpowers/specs/2026-09-13-swipe-typing-design.md`

## Global Constraints

- **New testable code goes in `AkkharaKit/`.** The `KhmerlangTests` target synchronizes only `KhmerlangTests/` and `AkkharaKit/`; `Khmerlang/` extension sources are **not** importable from tests.
- **`AkkharaKit/` and `KhmerlangTests/` are `PBXFileSystemSynchronizedRootGroup`s.** New files there need **no `project.pbxproj` edit**. Never hand-edit the pbxproj in this plan.
- **Tests need no `import` for `AkkharaKit` types** — they compile into the test target directly. Follow `KhmerlangTests/KeyboardLayoutTests.swift`, which uses `KeyboardLayouts` with only `import XCTest`.
- **`SharedStore` exists twice** — `Khmerlang/SharedStore.swift` and `Khmerlang-Keyboard-IOS/SharedStore.swift`. Any change goes in **both**, as that file's header note requires.
- **Swipe applies only to `page == .normal`**, for both languages.
- **`SharedStore.swipeEnabled` defaults to `false`** until Task 8 measures accuracy.
- Build: `xcodebuild -scheme Akkhara -configuration Release -sdk iphonesimulator build`
- Test: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test`

---

### Task 1: SwipePath — polyline geometry

**Files:**
- Create: `AkkharaKit/SwipePath.swift`
- Test: `KhmerlangTests/SwipePathTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `enum SwipePath`
  - `static let sampleCount: Int` (= 32)
  - `static func resample(_ points: [CGPoint], to count: Int = sampleCount) -> [CGPoint]`
  - `static func length(of points: [CGPoint]) -> CGFloat`
  - `static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat`
  - `static func locationDistance(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat`
  - `static func normalized(_ points: [CGPoint]) -> [CGPoint]`
  - `static func shapeDistance(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat`

- [ ] **Step 1: Write the failing test**

Create `KhmerlangTests/SwipePathTests.swift`:

```swift
import XCTest

final class SwipePathTests: XCTestCase {

    private let accuracy: CGFloat = 0.0001

    // MARK: - resample

    func testResampleReturnsExactlyTheRequestedPointCount() {
        let line = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]
        XCTAssertEqual(SwipePath.resample(line, to: 32).count, 32)
        XCTAssertEqual(SwipePath.resample(line, to: 2).count, 2)
    }

    func testResamplePreservesEndpoints() {
        let path = [CGPoint(x: 3, y: 7), CGPoint(x: 40, y: 2), CGPoint(x: 90, y: 55)]
        let out = SwipePath.resample(path, to: 16)
        XCTAssertEqual(out.first!.x, 3, accuracy: accuracy)
        XCTAssertEqual(out.first!.y, 7, accuracy: accuracy)
        XCTAssertEqual(out.last!.x, 90, accuracy: accuracy)
        XCTAssertEqual(out.last!.y, 55, accuracy: accuracy)
    }

    func testResampleSpacesPointsUniformlyAlongAStraightLine() {
        let out = SwipePath.resample([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)], to: 11)
        for (index, point) in out.enumerated() {
            XCTAssertEqual(point.x, CGFloat(index) * 10, accuracy: 0.001, "point \(index)")
            XCTAssertEqual(point.y, 0, accuracy: 0.001)
        }
    }

    func testResampleOfAnLShapedPathPutsTheMidSampleAtTheCorner() {
        // Two equal 50-unit legs; the 3rd of 5 samples lands exactly on the bend.
        let out = SwipePath.resample([CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 50, y: 50)], to: 5)
        XCTAssertEqual(out[2].x, 50, accuracy: 0.001)
        XCTAssertEqual(out[2].y, 0, accuracy: 0.001)
    }

    func testResampleHandlesDegenerateInput() {
        XCTAssertTrue(SwipePath.resample([], to: 8).isEmpty)
        let single = SwipePath.resample([CGPoint(x: 5, y: 5)], to: 8)
        XCTAssertEqual(single.count, 8)
        XCTAssertTrue(single.allSatisfy { $0 == CGPoint(x: 5, y: 5) })
        // A zero-length path (all points identical) must not divide by zero.
        let stationary = SwipePath.resample(Array(repeating: CGPoint(x: 2, y: 2), count: 4), to: 8)
        XCTAssertEqual(stationary.count, 8)
    }

    // MARK: - distances

    func testLocationDistanceIsZeroForIdenticalPathsAndPositiveOtherwise() {
        let a = SwipePath.resample([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)], to: 32)
        let b = SwipePath.resample([CGPoint(x: 0, y: 20), CGPoint(x: 100, y: 20)], to: 32)
        XCTAssertEqual(SwipePath.locationDistance(a, a), 0, accuracy: accuracy)
        XCTAssertEqual(SwipePath.locationDistance(a, b), 20, accuracy: 0.001)
    }

    func testShapeDistanceIgnoresTranslationAndScale() {
        let small = SwipePath.resample([CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10)], to: 32)
        let large = SwipePath.resample([CGPoint(x: 500, y: 300), CGPoint(x: 600, y: 300), CGPoint(x: 600, y: 400)], to: 32)
        XCTAssertEqual(SwipePath.shapeDistance(small, large), 0, accuracy: 0.001)
        // …but location distance must still see them as far apart.
        XCTAssertGreaterThan(SwipePath.locationDistance(small, large), 100)
    }

    func testDistanceBetweenMismatchedLengthsIsRejectedNotCrashing() {
        let a = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)]
        let b = [CGPoint(x: 0, y: 0)]
        XCTAssertEqual(SwipePath.locationDistance(a, b), .greatestFiniteMagnitude)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:KhmerlangTests/SwipePathTests`
Expected: FAIL to compile — "cannot find 'SwipePath' in scope".

- [ ] **Step 3: Write the implementation**

Create `AkkharaKit/SwipePath.swift`:

```swift
//
//  SwipePath.swift
//  Khmerlang
//
//  Polyline geometry for swipe decoding: resampling a touch path to a fixed
//  number of points and measuring how far two such paths are from each other.
//
//  Deliberately free of UIKit and of any state — every function here is a
//  function of its arguments, so the decoder's geometry is unit-testable
//  without a keyboard, a simulator, or a database.
//

import CoreGraphics
import Foundation

enum SwipePath {

    /// Points every path is reduced to before comparison. Two paths can only
    /// be compared once both are resampled to this count.
    static let sampleCount = 32

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    /// Total arc length walked along `points`.
    static func length(of points: [CGPoint]) -> CGFloat {
        guard points.count > 1 else { return 0 }
        return zip(points, points.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
    }

    /// Resample to exactly `count` points spaced uniformly along the path's arc
    /// length. Both endpoints are preserved exactly, so a decoded word's first
    /// and last key stay anchored to where the finger actually started and
    /// stopped — which is what the decoder's pruning relies on.
    static func resample(_ points: [CGPoint], to count: Int = sampleCount) -> [CGPoint] {
        guard count > 0, let first = points.first, let last = points.last else { return [] }
        guard count > 1 else { return [first] }

        let total = length(of: points)
        // A stationary touch has no arc length to walk; every sample is the
        // same point. Guards the division below.
        guard total > 0 else { return Array(repeating: first, count: count) }

        let step = total / CGFloat(count - 1)
        var output: [CGPoint] = [first]
        var current = first
        var index = 1
        var carried: CGFloat = 0   // arc length banked toward the next sample

        while index < points.count && output.count < count {
            let next = points[index]
            let segment = distance(current, next)
            if carried + segment >= step {
                let t = (step - carried) / segment
                let sample = CGPoint(x: current.x + t * (next.x - current.x),
                                     y: current.y + t * (next.y - current.y))
                output.append(sample)
                current = sample
                carried = 0
            } else {
                carried += segment
                current = next
                index += 1
            }
        }

        // Floating-point drift can leave the output a sample or two short.
        while output.count < count { output.append(last) }
        // Pin the final sample: the drift above must never move the endpoint.
        output[count - 1] = last
        return output
    }

    /// Mean point-to-point distance between two equal-length resampled paths,
    /// in whatever coordinate space they were sampled in.
    ///
    /// Mismatched lengths return `.greatestFiniteMagnitude` rather than
    /// trapping: the decoder scores this against every candidate, and one
    /// malformed template must lose, not crash the keyboard.
    static func locationDistance(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat {
        guard a.count == b.count, !a.isEmpty else { return .greatestFiniteMagnitude }
        return zip(a, b).reduce(0) { $0 + distance($1.0, $1.1) } / CGFloat(a.count)
    }

    /// Translate the centroid to the origin and scale to unit RMS radius, so
    /// two paths of the same shape drawn at different places and sizes compare
    /// equal.
    static func normalized(_ points: [CGPoint]) -> [CGPoint] {
        guard !points.isEmpty else { return [] }
        let n = CGFloat(points.count)
        let cx = points.reduce(0) { $0 + $1.x } / n
        let cy = points.reduce(0) { $0 + $1.y } / n
        let centred = points.map { CGPoint(x: $0.x - cx, y: $0.y - cy) }
        let rms = sqrt(centred.reduce(0) { $0 + $1.x * $1.x + $1.y * $1.y } / n)
        guard rms > 0 else { return centred }
        return centred.map { CGPoint(x: $0.x / rms, y: $0.y / rms) }
    }

    /// Location distance after normalising both paths: a scale- and
    /// translation-invariant comparison of shape alone.
    static func shapeDistance(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat {
        locationDistance(normalized(a), normalized(b))
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:KhmerlangTests/SwipePathTests`
Expected: PASS, 8 tests.

- [ ] **Step 5: Commit**

```bash
git add AkkharaKit/SwipePath.swift KhmerlangTests/SwipePathTests.swift
git commit -m "Add SwipePath polyline geometry for swipe decoding"
```

---

### Task 2: SwipeLexicon — key-sequence index

**Files:**
- Create: `AkkharaKit/SwipeLexicon.swift`
- Test: `KhmerlangTests/SwipeLexiconTests.swift`

**Interfaces:**
- Consumes: `Key`, `KeyboardGrid`, `KeyboardLayouts` (existing, `AkkharaKit/`).
- Produces:
  - `struct SwipeLexicon`
  - `struct SwipeLexicon.Entry { let word: String; let keys: [Int]; let count: Int }`
  - `struct SwipeLexicon.Bucket: Hashable { let first: Int; let last: Int; let length: Int }`
  - `static func isCharacterKey(_ key: Key) -> Bool`
  - `static func characterKeys(in grid: KeyboardGrid) -> [Key]`
  - `init(grid: KeyboardGrid)`
  - `var keyCount: Int`
  - `var charToKey: [String: Int]`
  - `func keySequence(of word: String) -> [Int]?`
  - `mutating func insert(word: String, count: Int)`
  - `func candidates(firstKeys: Set<Int>, lastKeys: Set<Int>, lengths: ClosedRange<Int>) -> [Entry]`

**Why `insert` rather than an array-taking initialiser:** `KhmerlangDictionary.forEachUnigram` streams 22,588 rows. Streaming them in avoids materialising a 22k-element array inside a memory-constrained keyboard extension.

- [ ] **Step 1: Write the failing test**

Create `KhmerlangTests/SwipeLexiconTests.swift`:

```swift
import XCTest

final class SwipeLexiconTests: XCTestCase {

    private var khmer: SwipeLexicon { SwipeLexicon(grid: KeyboardLayouts.grid(language: .khmer, page: .normal)) }
    private var english: SwipeLexicon { SwipeLexicon(grid: KeyboardLayouts.grid(language: .english, page: .normal)) }

    // MARK: - Key identification

    func testOnlyCharacterKeysCount() {
        let grid = KeyboardLayouts.grid(language: .khmer, page: .normal)
        let keys = SwipeLexicon.characterKeys(in: grid)
        // The space bar has a non-empty label ("ខ្មែរ") and isSpecial == false,
        // so a label-based filter would wrongly include it.
        XCTAssertFalse(keys.contains { $0.action == .space }, "space bar must not be a character key")
        XCTAssertFalse(keys.contains { $0.isSpecial })
        // 27 Khmer character keys (10 + 9 + 8) plus the ។ key on the bottom row.
        XCTAssertEqual(keys.count, 28)
    }

    func testKeyIndexIsRowMajorOrder() {
        let keys = SwipeLexicon.characterKeys(in: KeyboardLayouts.grid(language: .khmer, page: .normal))
        XCTAssertEqual(keys.first?.label, "ឆ")
        XCTAssertEqual(keys[10].label, "ា")   // first key of row 2
    }

    // MARK: - Character mapping

    func testMainAndSubLabelShareOneKeyIndex() {
        let lexicon = khmer
        XCTAssertEqual(lexicon.charToKey["ក"], lexicon.charToKey["គ"])
        XCTAssertEqual(lexicon.charToKey["ត"], lexicon.charToKey["ទ"])
        XCTAssertNotEqual(lexicon.charToKey["ក"], lexicon.charToKey["ត"])
    }

    func testMultiScalarSubLabelsMapAsOneTokenAndAreNeverSplit() {
        let lexicon = khmer
        // ាំ is U+17B6 U+17C6 and េះ is U+17C1 U+17C7 — each is ONE key, and
        // must win over matching its first scalar (ា / េ) as a separate key.
        XCTAssertNotNil(lexicon.charToKey["ាំ"])
        XCTAssertNotNil(lexicon.charToKey["េះ"])
        XCTAssertEqual(lexicon.keySequence(of: "ាំ")?.count, 1)
        XCTAssertEqual(lexicon.keySequence(of: "េះ")?.count, 1)
        XCTAssertEqual(lexicon.keySequence(of: "ាំ"), [lexicon.charToKey["ាំ"]!])
    }

    func testKeySequenceOfAKnownWord() {
        let lexicon = khmer
        // សួស្ដី = ស ួ ស ្ ដ ី — six keys, none of them adjacent duplicates.
        let keys = lexicon.keySequence(of: "សួស្ដី")
        XCTAssertEqual(keys?.count, 6)
        XCTAssertEqual(keys?[0], lexicon.charToKey["ស"])
        XCTAssertEqual(keys?[2], lexicon.charToKey["ស"])
    }

    func testWordsWithUnreachableCharactersAreRejected() {
        // ើ is on no page of this keyboard (see the spec's layout-gap section).
        XCTAssertNil(khmer.keySequence(of: "ជើង"))
        XCTAssertNil(khmer.keySequence(of: ""))
    }

    func testEnglishKeySequenceIsTheCharacterSequence() {
        let lexicon = english
        let keys = lexicon.keySequence(of: "hello")
        XCTAssertEqual(keys?.count, 5)
        XCTAssertEqual(keys?[2], keys?[3], "the two l's are the same key")
    }

    // MARK: - Bucketed retrieval

    func testInsertedWordsAreRetrievableByTheirEndpointsAndLength() {
        var lexicon = khmer
        lexicon.insert(word: "សួស្ដី", count: 100)
        lexicon.insert(word: "ជើង", count: 50)   // unreachable, must be dropped

        let keys = lexicon.keySequence(of: "សួស្ដី")!
        let hits = lexicon.candidates(firstKeys: [keys.first!],
                                      lastKeys: [keys.last!],
                                      lengths: keys.count...keys.count)
        XCTAssertEqual(hits.map(\.word), ["សួស្ដី"])
        XCTAssertEqual(hits.first?.count, 100)
    }

    func testCandidatesMissOnWrongEndpointsOrLength() {
        var lexicon = khmer
        lexicon.insert(word: "សួស្ដី", count: 100)
        let keys = lexicon.keySequence(of: "សួស្ដី")!
        XCTAssertTrue(lexicon.candidates(firstKeys: [keys.first!], lastKeys: [keys.last!],
                                         lengths: 99...99).isEmpty)
        XCTAssertTrue(lexicon.candidates(firstKeys: [99], lastKeys: [keys.last!],
                                         lengths: keys.count...keys.count).isEmpty)
    }

    func testCandidatesUnionsEveryRequestedBucket() {
        var lexicon = english
        lexicon.insert(word: "cat", count: 10)
        lexicon.insert(word: "cot", count: 5)
        let c = lexicon.charToKey["c"]!, t = lexicon.charToKey["t"]!
        let hits = lexicon.candidates(firstKeys: [c], lastKeys: [t], lengths: 3...3)
        XCTAssertEqual(Set(hits.map(\.word)), ["cat", "cot"])
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:KhmerlangTests/SwipeLexiconTests`
Expected: FAIL to compile — "cannot find 'SwipeLexicon' in scope".

- [ ] **Step 3: Write the implementation**

Create `AkkharaKit/SwipeLexicon.swift`:

```swift
//
//  SwipeLexicon.swift
//  Khmerlang
//
//  Maps words to KEY sequences rather than character sequences, and indexes
//  them for fast retrieval by a swipe's endpoints.
//
//  This is what makes swipe work on Khmer at all. The NiDA page carries only
//  28 character keys but Khmer needs ~74 characters, so a single path cannot
//  reach SHIFT-page characters. It does not need to: every key is exactly
//  {main, sub}, so a path yields a key sequence and the lexicon says which
//  character was meant. Measured over the 22,588 Khmer unigrams, 88.5% of
//  words have a key sequence no other word shares, and the worst collision is
//  five words — small enough that frequency and context ranking settle it.
//

import CoreGraphics
import Foundation

struct SwipeLexicon {

    struct Entry {
        let word: String
        let keys: [Int]
        let count: Int
    }

    /// Words are bucketed by the two things a swipe reports most reliably —
    /// where it started and where it stopped — plus length.
    struct Bucket: Hashable {
        let first: Int
        let last: Int
        let length: Int
    }

    /// Characters (and multi-scalar sub-labels) to the index of the key that
    /// carries them. Both a key's label and its sub-label map to that key.
    private(set) var charToKey: [String: Int] = [:]

    /// Number of character keys on the grid this lexicon was built for.
    let keyCount: Int

    /// Longest token in `charToKey`, in scalars. Cached because
    /// `keySequence(of:)` runs once per dictionary word at build time.
    private let maxTokenScalars: Int

    private var buckets: [Bucket: [Entry]] = [:]

    // MARK: - Key identification

    /// Whether a key contributes a character a swipe can pass through.
    ///
    /// Tested on the ACTION, not the label: the space bar has a non-empty
    /// label ("ខ្មែរ" / "English") and `isSpecial == false`, so a label-based
    /// filter would wrongly admit it and shift every later key index by one.
    static func isCharacterKey(_ key: Key) -> Bool {
        if case .character = key.action { return true }
        return false
    }

    /// The grid's character keys in row-major order. **A key's position in
    /// this array is its key index** — the unit both this lexicon and the
    /// decoder's key-centre array are indexed by. Both must derive it from
    /// here, or they will silently disagree and decode nonsense.
    static func characterKeys(in grid: KeyboardGrid) -> [Key] {
        grid.flatMap { $0.filter(isCharacterKey) }
    }

    // MARK: - Building

    init(grid: KeyboardGrid) {
        let keys = Self.characterKeys(in: grid)
        keyCount = keys.count

        var map: [String: Int] = [:]
        for (index, key) in keys.enumerated() {
            // First key to claim a character keeps it, so a character that
            // appears twice on a page decodes to one stable key.
            if map[key.label] == nil { map[key.label] = index }
            if let sub = key.subLabel, map[sub] == nil { map[sub] = index }
        }
        charToKey = map
        maxTokenScalars = map.keys.map { $0.unicodeScalars.count }.max() ?? 1
    }

    // MARK: - Mapping

    /// The key sequence a word would be typed as, or nil when any part of it
    /// is unreachable on this grid.
    ///
    /// Matching is longest-token-first: `ាំ` (U+17B6 U+17C6) and `េះ`
    /// (U+17C1 U+17C7) are single sub-labels on single keys, and greedily
    /// matching their first scalar instead would split them into two keys and
    /// put every word containing them in the wrong bucket.
    func keySequence(of word: String) -> [Int]? {
        let scalars = Array(word.unicodeScalars)
        guard !scalars.isEmpty else { return nil }

        var keys: [Int] = []
        var index = 0
        while index < scalars.count {
            var matched = false
            var length = min(maxTokenScalars, scalars.count - index)
            while length > 0 {
                let token = String(String.UnicodeScalarView(scalars[index ..< index + length]))
                if let key = charToKey[token] {
                    keys.append(key)
                    index += length
                    matched = true
                    break
                }
                length -= 1
            }
            guard matched else { return nil }
        }
        return keys
    }

    /// Add a dictionary word. Words containing an unreachable character are
    /// silently dropped — that exclusion is exactly what produces the spec's
    /// 82.4% coverage figure, and is expected, not an error.
    mutating func insert(word: String, count: Int) {
        guard let keys = keySequence(of: word), let first = keys.first, let last = keys.last else { return }
        let bucket = Bucket(first: first, last: last, length: keys.count)
        buckets[bucket, default: []].append(Entry(word: word, keys: keys, count: count))
    }

    // MARK: - Retrieval

    /// Every entry whose key sequence starts in `firstKeys`, ends in
    /// `lastKeys`, and has a length in `lengths`.
    func candidates(firstKeys: Set<Int>, lastKeys: Set<Int>, lengths: ClosedRange<Int>) -> [Entry] {
        var out: [Entry] = []
        for first in firstKeys {
            for last in lastKeys {
                for length in lengths {
                    if let found = buckets[Bucket(first: first, last: last, length: length)] {
                        out.append(contentsOf: found)
                    }
                }
            }
        }
        return out
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:KhmerlangTests/SwipeLexiconTests`
Expected: PASS, 10 tests.

If `testOnlyCharacterKeysCount` fails on the expected count of 28, print the actual labels before changing the production code — the assertion encodes the layout in `AkkharaKit/KeyboardLayouts.swift` (10 + 9 + 8 character keys plus `។`), and a mismatch means the filter is wrong, not the count.

- [ ] **Step 5: Commit**

```bash
git add AkkharaKit/SwipeLexicon.swift KhmerlangTests/SwipeLexiconTests.swift
git commit -m "Add SwipeLexicon key-sequence index"
```

---

### Task 3: SwipeDecoder — prune, score, rank

**Files:**
- Create: `AkkharaKit/SwipeDecoder.swift`
- Test: `KhmerlangTests/SwipeDecoderTests.swift`

**Interfaces:**
- Consumes: `SwipePath` (Task 1), `SwipeLexicon` (Task 2).
- Produces:
  - `struct SwipeDecoder`
  - `struct SwipeDecoder.Weights { var shape, location, frequency, context: CGFloat; static let `default`: Weights }`
  - `init(lexicon: SwipeLexicon, keyCentres: [CGPoint], weights: Weights = .default)`
  - `func template(for keys: [Int]) -> [CGPoint]`
  - `func nearestKeys(to point: CGPoint, count: Int) -> Set<Int>`
  - `func decode(path: [CGPoint], limit: Int = 6, bigramCount: (String) -> Int = { _ in 0 }) -> [String]`

- [ ] **Step 1: Write the failing test**

Create `KhmerlangTests/SwipeDecoderTests.swift`:

```swift
import XCTest

/// Decoding is verified by SYNTHETIC ROUND-TRIP: build the ideal path for a
/// known word from its key centres, perturb it the way a finger would, and
/// assert the word comes back. This gives an actual accuracy number to tune
/// the ranking weights against, rather than asserting hand-picked outputs.
final class SwipeDecoderTests: XCTestCase {

    // A 10 x 3 grid on 40pt pitch, standing in for the key layout.
    private static let pitch: CGFloat = 40

    private func centres(_ count: Int) -> [CGPoint] {
        (0 ..< count).map { index in
            CGPoint(x: CGFloat(index % 10) * Self.pitch + Self.pitch / 2,
                    y: CGFloat(index / 10) * Self.pitch + Self.pitch / 2)
        }
    }

    private func makeDecoder(words: [(String, Int)]) -> SwipeDecoder {
        var lexicon = SwipeLexicon(grid: KeyboardLayouts.grid(language: .english, page: .normal))
        for (word, count) in words { lexicon.insert(word: word, count: count) }
        return SwipeDecoder(lexicon: lexicon, keyCentres: centres(lexicon.keyCount))
    }

    /// A deterministic normal-ish deviate, so the suite never flakes.
    private struct Jitter {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let unit = CGFloat((state >> 33) % 10_000) / 10_000 - 0.5     // −0.5 ..< 0.5
            return unit * 2
        }
    }

    private func perturb(_ path: [CGPoint], amplitude: CGFloat, seed: UInt64) -> [CGPoint] {
        var jitter = Jitter(seed: seed)
        return path.map { point in
            CGPoint(x: point.x + jitter.next() * amplitude * Self.pitch,
                    y: point.y + jitter.next() * amplitude * Self.pitch)
        }
    }

    // MARK: - Building blocks

    func testTemplateWalksTheKeyCentresInOrder() {
        let decoder = makeDecoder(words: [("cat", 1)])
        let keys = [0, 1, 2]
        let template = decoder.template(for: keys)
        XCTAssertEqual(template.count, SwipePath.sampleCount)
        XCTAssertEqual(template.first!.x, centres(30)[0].x, accuracy: 0.001)
        XCTAssertEqual(template.last!.x, centres(30)[2].x, accuracy: 0.001)
    }

    func testNearestKeysReturnsTheKeyUnderThePointFirst() {
        let decoder = makeDecoder(words: [("cat", 1)])
        let near = decoder.nearestKeys(to: centres(30)[11], count: 4)
        XCTAssertTrue(near.contains(11))
        XCTAssertEqual(near.count, 4)
    }

    // MARK: - Round trip

    func testExactPathDecodesToItsOwnWord() {
        let decoder = makeDecoder(words: [("cat", 100), ("cot", 100), ("dog", 100)])
        let keys = decoder.lexicon.keySequence(of: "cat")!
        XCTAssertEqual(decoder.decode(path: decoder.template(for: keys)).first, "cat")
    }

    func testJitteredPathsStillDecodeAcrossAnAmplitudeSweep() {
        let words = [("cat", 90), ("cot", 40), ("cut", 30), ("dog", 80),
                     ("did", 20), ("date", 60), ("tea", 50), ("toast", 25)]
        let decoder = makeDecoder(words: words)

        for amplitude: CGFloat in [0.1, 0.25, 0.4] {
            var topOne = 0
            var seed: UInt64 = 1
            for (word, _) in words {
                let ideal = decoder.template(for: decoder.lexicon.keySequence(of: word)!)
                let noisy = perturb(ideal, amplitude: amplitude, seed: seed)
                seed += 1
                if decoder.decode(path: noisy).first == word { topOne += 1 }
            }
            // A floor, not a target: the point is that the harness reports a
            // number Task 8 tunes against, and that ranking never collapses.
            XCTAssertGreaterThanOrEqual(topOne, words.count / 2,
                                        "top-1 collapsed at amplitude \(amplitude): \(topOne)/\(words.count)")
            print("swipe top-1 @ jitter \(amplitude): \(topOne)/\(words.count)")
        }
    }

    // MARK: - Ranking signals

    func testFrequencyBreaksTiesBetweenIdenticalKeySequences() {
        // "cat" and "cot" differ only in a middle key; with a path that splits
        // the difference, the commoner word must win.
        let decoder = makeDecoder(words: [("cat", 1000), ("cot", 2)])
        let a = decoder.template(for: decoder.lexicon.keySequence(of: "cat")!)
        let b = decoder.template(for: decoder.lexicon.keySequence(of: "cot")!)
        let midway = zip(a, b).map { CGPoint(x: ($0.x + $1.x) / 2, y: ($0.y + $1.y) / 2) }
        XCTAssertEqual(decoder.decode(path: midway).first, "cat")
    }

    func testContextOverridesFrequency() {
        let decoder = makeDecoder(words: [("cat", 1000), ("cot", 2)])
        let a = decoder.template(for: decoder.lexicon.keySequence(of: "cat")!)
        let b = decoder.template(for: decoder.lexicon.keySequence(of: "cot")!)
        let midway = zip(a, b).map { CGPoint(x: ($0.x + $1.x) / 2, y: ($0.y + $1.y) / 2) }
        let ranked = decoder.decode(path: midway) { $0 == "cot" ? 100_000 : 0 }
        XCTAssertEqual(ranked.first, "cot")
    }

    func testDecodeReturnsAtMostTheRequestedNumberOfResults() {
        let decoder = makeDecoder(words: [("cat", 9), ("cot", 8), ("cut", 7)])
        XCTAssertLessThanOrEqual(decoder.decode(path: decoder.template(for: [2, 0, 4]), limit: 2).count, 2)
    }

    func testDegenerateInputsReturnNothingRatherThanCrashing() {
        let decoder = makeDecoder(words: [("cat", 1)])
        XCTAssertTrue(decoder.decode(path: []).isEmpty)
        XCTAssertTrue(decoder.decode(path: [CGPoint(x: 5, y: 5)]).isEmpty)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:KhmerlangTests/SwipeDecoderTests`
Expected: FAIL to compile — "cannot find 'SwipeDecoder' in scope".

- [ ] **Step 3: Write the implementation**

Create `AkkharaKit/SwipeDecoder.swift`:

```swift
//
//  SwipeDecoder.swift
//  Khmerlang
//
//  Turns a finger path into ranked words.
//
//  The approach is template scoring: build the ideal path each candidate word
//  would trace through the key centres, resample both to the same point count,
//  and measure how far apart they are. There is deliberately no corner or
//  velocity-minimum detection — inferring "intended keys" from the path is the
//  fragile part of gesture decoding (a word whose keys fall in a straight line
//  has no corners to find), and skipping it is both more robust and less code.
//

import CoreGraphics
import Foundation

struct SwipeDecoder {

    struct Weights {
        var shape: CGFloat
        var location: CGFloat
        var frequency: CGFloat
        var context: CGFloat

        /// Starting point only. Task 8 tunes these against the round-trip
        /// harness in SwipeDecoderTests; do not treat them as tuned.
        static let `default` = Weights(shape: 1.0, location: 1.0, frequency: 0.3, context: 0.5)
    }

    let lexicon: SwipeLexicon
    let keyCentres: [CGPoint]
    var weights: Weights

    /// Typical distance between neighbouring key centres, used to express
    /// location distance in key widths so the weights stay meaningful across
    /// device sizes and orientations.
    private let keyPitch: CGFloat

    init(lexicon: SwipeLexicon, keyCentres: [CGPoint], weights: Weights = .default) {
        self.lexicon = lexicon
        self.keyCentres = keyCentres
        self.weights = weights
        self.keyPitch = Self.pitch(of: keyCentres)
    }

    /// Median nearest-neighbour distance among the key centres. Median, not
    /// mean: row ends and the wide keys would drag a mean around.
    private static func pitch(of centres: [CGPoint]) -> CGFloat {
        guard centres.count > 1 else { return 1 }
        let nearest = centres.map { point in
            centres.filter { $0 != point }
                .map { SwipePath.distance(point, $0) }
                .min() ?? 1
        }
        return nearest.sorted()[nearest.count / 2]
    }

    // MARK: - Geometry

    /// The ideal path for a key sequence: straight lines through the key
    /// centres, resampled like any real path so the two are comparable.
    func template(for keys: [Int]) -> [CGPoint] {
        let points = keys.compactMap { keyCentres.indices.contains($0) ? keyCentres[$0] : nil }
        return SwipePath.resample(points)
    }

    /// The `count` key indices whose centres sit closest to `point`.
    ///
    /// Nearest-by-distance rather than grid adjacency: it needs no row/column
    /// topology and copes with the layout's variable key widths and the
    /// centred rows that do not fill the full width.
    func nearestKeys(to point: CGPoint, count: Int) -> Set<Int> {
        let ranked = keyCentres.indices.sorted {
            SwipePath.distance(keyCentres[$0], point) < SwipePath.distance(keyCentres[$1], point)
        }
        return Set(ranked.prefix(count))
    }

    // MARK: - Decoding

    /// Ranked words for a finger path, best first.
    ///
    /// `bigramCount` supplies the frequency of `(previous word, candidate)` so
    /// context can outrank raw popularity; it defaults to no context, which
    /// makes the decoder usable in tests and before the database is ready.
    func decode(path: [CGPoint],
                limit: Int = 6,
                bigramCount: (String) -> Int = { _ in 0 }) -> [String] {
        // A path needs real extent: a tap or a stationary touch is not a swipe.
        guard path.count > 1, SwipePath.length(of: path) > keyPitch / 2 else { return [] }
        guard let start = path.first, let end = path.last else { return [] }

        let resampled = SwipePath.resample(path)
        let normalised = SwipePath.normalized(resampled)

        // Endpoints are the most reliable thing a swipe reports, so they drive
        // pruning — with their three nearest neighbours each to forgive a
        // sloppy finger, and ±1 on length to forgive a key skimmed or missed.
        let firstKeys = nearestKeys(to: start, count: 4)
        let lastKeys = nearestKeys(to: end, count: 4)
        let candidates = lexicon.candidates(firstKeys: firstKeys,
                                            lastKeys: lastKeys,
                                            lengths: 1 ... 24)

        let scored = candidates.map { entry -> (word: String, score: CGFloat) in
            let template = template(for: entry.keys)
            let location = SwipePath.locationDistance(resampled, template) / keyPitch
            let shape = SwipePath.locationDistance(normalised, SwipePath.normalized(template))
            // log(1 + n) on both counts: raw frequencies span several orders
            // of magnitude and would otherwise swamp the distance terms, and an
            // unseen bigram scores 0 — neutral, not penalised.
            let frequency = log(1 + CGFloat(entry.count))
            let context = log(1 + CGFloat(bigramCount(entry.word)))
            return (entry.word,
                    weights.shape * shape
                    + weights.location * location
                    - weights.frequency * frequency
                    - weights.context * context)
        }

        var seen = Set<String>()
        return scored.sorted { $0.score < $1.score }
            .filter { seen.insert($0.word).inserted }
            .prefix(limit)
            .map(\.word)
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:KhmerlangTests/SwipeDecoderTests`
Expected: PASS, 8 tests. The sweep prints three `swipe top-1 @ jitter …` lines — record them, Task 8 improves on them.

Note the `lengths: 1 ... 24` range: the longest Khmer unigram is 24 scalars, so this admits every bucket for the given endpoints. Task 8 revisits narrowing it if profiling shows it matters; correctness first.

- [ ] **Step 5: Commit**

```bash
git add AkkharaKit/SwipeDecoder.swift KhmerlangTests/SwipeDecoderTests.swift
git commit -m "Add SwipeDecoder template scoring and ranking"
```

---

### Task 4: SwipeEngine — build lexicons from the dictionary

**Files:**
- Create: `Khmerlang/SwipeEngine.swift`
- Modify: `Khmerlang/KeyboardViewController.swift` (add the build trigger in `viewDidLoad`, around line 62)

**Interfaces:**
- Consumes: `SwipeLexicon` (Task 2), `KhmerlangDictionary`, `KhmerlangCorrector.shared`.
- Produces:
  - `final class SwipeEngine`
  - `static let shared: SwipeEngine`
  - `func buildIfNeeded()`
  - `func lexicon(for language: KeyboardLanguage) -> SwipeLexicon?`

**This task has no unit test.** `Khmerlang/` is not reachable from the test target (see Global Constraints); the logic worth testing already lives in `SwipeLexicon`, and this file is glue. Verification is the build plus the manual check in Step 3.

- [ ] **Step 1: Write the implementation**

Create `Khmerlang/SwipeEngine.swift`:

```swift
//
//  SwipeEngine.swift
//  Khmerlang
//
//  Feeds the bundled dictionary's unigrams into a SwipeLexicon per language.
//
//  Glue only: every decision worth testing lives in AkkharaKit/SwipeLexicon,
//  which this file keeps free of any SQLite dependency. Mirrors
//  KhmerlangCorrector's build pattern — background thread, published under a
//  lock once complete — because the suggestion queue reads it.
//

import Foundation

final class SwipeEngine {

    static let shared = SwipeEngine()

    private let lock = NSLock()
    private var khmer: SwipeLexicon?
    private var english: SwipeLexicon?
    private var building = false

    private init() {}

    /// Lexicon for a language, or nil while the build is still running.
    func lexicon(for language: KeyboardLanguage) -> SwipeLexicon? {
        lock.lock(); defer { lock.unlock() }
        return language == .khmer ? khmer : english
    }

    /// Build both lexicons off the main thread. Safe to call repeatedly; the
    /// second call is a no-op.
    func buildIfNeeded() {
        lock.lock()
        guard !building, khmer == nil else { lock.unlock(); return }
        building = true
        lock.unlock()

        guard let dictionary = KhmerlangCorrector.shared.dictionary else { return }

        // .utility, matching the suggestion queue: the extension's CPU budget
        // is small and index building must never starve touch handling.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }

            var khmerLexicon = SwipeLexicon(grid: KeyboardLayouts.grid(language: .khmer, page: .normal))
            dictionary.forEachUnigram(lang: KhmerlangDictionary.langKhmer) { word, _, count in
                khmerLexicon.insert(word: word, count: count)
            }

            var englishLexicon = SwipeLexicon(grid: KeyboardLayouts.grid(language: .english, page: .normal))
            dictionary.forEachUnigram(lang: KhmerlangDictionary.langEnglish) { word, _, count in
                englishLexicon.insert(word: word, count: count)
            }

            self.lock.lock()
            self.khmer = khmerLexicon
            self.english = englishLexicon
            self.building = false
            self.lock.unlock()
        }
    }
}
```

- [ ] **Step 2: Trigger the build**

In `Khmerlang/KeyboardViewController.swift`, inside `viewDidLoad()`, immediately after the `KhmerlangCorrector.shared.notifyWhenReady { … }` block (currently ending near line 64), add:

```swift
        if SharedStore.swipeEnabled {
            SwipeEngine.shared.buildIfNeeded()
        }
```

This depends on `SharedStore.swipeEnabled` from Task 5. If executing tasks strictly in order, add the line in Task 5 instead and note it here as done.

- [ ] **Step 3: Verify it builds and the index populates**

Run: `xcodebuild -scheme Akkhara -configuration Debug -sdk iphonesimulator build`
Expected: BUILD SUCCEEDED.

Then temporarily add to the end of `buildIfNeeded`'s async block, run the keyboard in the simulator, and confirm the console reports a non-zero count before removing it:

```swift
            print("swipe lexicons built: khmer keyCount \(khmerLexicon.keyCount), english keyCount \(englishLexicon.keyCount)")
```

- [ ] **Step 4: Commit**

```bash
git add Khmerlang/SwipeEngine.swift Khmerlang/KeyboardViewController.swift
git commit -m "Build swipe lexicons from the bundled dictionary"
```

---

### Task 5: The swipeEnabled setting

**Files:**
- Modify: `Khmerlang/SharedStore.swift`
- Modify: `Khmerlang-Keyboard-IOS/SharedStore.swift`
- Modify: `Khmerlang-Keyboard-IOS/ContentView.swift:15` and the toggle `Section` at lines 54-67
- Test: `KhmerlangTests/KeyboardLogicTests.swift` (extend the existing file)

**Interfaces:**
- Consumes: nothing.
- Produces: `SharedStore.swipeEnabled: Bool` (default `false`).

- [ ] **Step 1: Write the failing test**

Append to `KhmerlangTests/KeyboardLogicTests.swift`, inside the existing class:

```swift
    func testSwipeIsOffByDefault() {
        SharedStore.defaults?.removeObject(forKey: "key_swipe_mode")
        XCTAssertFalse(SharedStore.swipeEnabled,
                       "swipe changes what every drag does; it must not ship on before it is measured")
    }

    func testSwipeSettingPersists() {
        SharedStore.swipeEnabled = true
        XCTAssertTrue(SharedStore.swipeEnabled)
        SharedStore.swipeEnabled = false
        XCTAssertFalse(SharedStore.swipeEnabled)
    }
```

Also add `SharedStore.swipeEnabled = false` to both the existing `setUp()` and `tearDown()` so the two tests cannot leak state into each other.

- [ ] **Step 2: Run the test to verify it fails**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:KhmerlangTests/KeyboardLogicTests`
Expected: FAIL to compile — "type 'SharedStore' has no member 'swipeEnabled'".

- [ ] **Step 3: Add the setting to BOTH copies**

Add to `Khmerlang/SharedStore.swift` **and** `Khmerlang-Keyboard-IOS/SharedStore.swift`, next to `romanAutoCommitEnabled`:

```swift
    /// Swipe typing: drag across the keys to type a whole word (default off).
    /// Off by default because promotion changes what every drag on the
    /// keyboard does, and it should not alter ordinary typing until its
    /// decode accuracy has been measured.
    static var swipeEnabled: Bool {
        get { defaults?.object(forKey: swipeKey) as? Bool ?? false }
        set { defaults?.set(newValue, forKey: swipeKey) }
    }
    private static let swipeKey = "key_swipe_mode"
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:KhmerlangTests/KeyboardLogicTests`
Expected: PASS.

- [ ] **Step 5: Add the toggle to the settings screen**

In `Khmerlang-Keyboard-IOS/ContentView.swift`, add alongside the other `@State` declarations near line 15:

```swift
    @State private var swipeEnabled = SharedStore.swipeEnabled
```

and add to the toggle `Section` (after the "English suggestions" toggle, around line 67):

```swift
                    Toggle("Swipe typing", isOn: $swipeEnabled)
                        .onChange(of: swipeEnabled) { value in
                            SharedStore.swipeEnabled = value
                        }
```

- [ ] **Step 6: Verify the build and the toggle**

Run: `xcodebuild -scheme Akkhara -configuration Debug -sdk iphonesimulator build`
Expected: BUILD SUCCEEDED. Launch the app in the simulator and confirm "Swipe typing" appears, starts off, and survives relaunch when switched on.

- [ ] **Step 7: Commit**

```bash
git add Khmerlang/SharedStore.swift Khmerlang-Keyboard-IOS/SharedStore.swift Khmerlang-Keyboard-IOS/ContentView.swift KhmerlangTests/KeyboardLogicTests.swift
git commit -m "Add the swipe typing setting, off by default"
```

---

### Task 6: KeyButton — promote a drag to a swipe

**Files:**
- Modify: `Khmerlang/KeyButton.swift` (protocol at 17-20; `touchesBegan` 119-151; `touchesMoved` 155-161; `touchesEnded` 173-175; `finishTouch` 181-193)
- Test: `KhmerlangTests/SwipeGestureTests.swift`

**Interfaces:**
- Consumes: `Key.isFlick` (existing, `AkkharaKit/KeyboardModels.swift:72`).
- Produces:
  - `Key.shouldPromoteToSwipe(point:start:bounds:hasSubLabel:) -> Bool` in `AkkharaKit/KeyboardModels.swift`
  - `KeyButtonDelegate.keyButton(_:didSwipe:)`
  - `KeyButtonDelegate.keyButtonDidRetractCommit(_:)`
  - `KeyButtonDelegate.isSwipeEnabled: Bool`

**The arbitration rule is extracted into `Key` so it is testable.** `KeyButton` lives in `Khmerlang/` and cannot be reached from tests; `Key` is in `AkkharaKit/` and can.

- [ ] **Step 1: Write the failing test**

Create `KhmerlangTests/SwipeGestureTests.swift`:

```swift
import XCTest

/// The rule that separates a swipe from the vertical flick that types a key's
/// sub-label. Both start as a drag off a key, so this boolean is the whole
/// difference between typing ឈ and starting to swipe a word.
final class SwipeGestureTests: XCTestCase {

    private let bounds = CGRect(x: 0, y: 0, width: 36, height: 48)
    private var start: CGPoint { CGPoint(x: 18, y: 24) }

    private func promote(dx: CGFloat, dy: CGFloat, hasSubLabel: Bool = true) -> Bool {
        Key.shouldPromoteToSwipe(point: CGPoint(x: start.x + dx, y: start.y + dy),
                                 start: start, bounds: bounds, hasSubLabel: hasSubLabel)
    }

    func testSmallWobbleIsNeitherFlickNorSwipe() {
        XCTAssertFalse(promote(dx: 3, dy: 2))
        XCTAssertFalse(Key.isFlick(dx: 3, dy: 2, keyHeight: bounds.height))
    }

    func testDominantVerticalDragStaysAFlick() {
        // Far enough to leave the key, but vertical — the sub-label gesture.
        XCTAssertTrue(Key.isFlick(dx: 2, dy: 30, keyHeight: bounds.height))
        XCTAssertFalse(promote(dx: 2, dy: 30), "a flick must never become a swipe")
    }

    func testHorizontalDragLeavingTheKeyBecomesASwipe() {
        XCTAssertFalse(Key.isFlick(dx: 40, dy: 4, keyHeight: bounds.height))
        XCTAssertTrue(promote(dx: 40, dy: 4))
    }

    func testDragStillInsideTheKeyIsNotYetASwipe() {
        XCTAssertTrue(bounds.contains(CGPoint(x: start.x + 10, y: start.y + 2)))
        XCTAssertFalse(promote(dx: 10, dy: 2))
    }

    func testDiagonalDragLeavingTheKeyBecomesASwipe() {
        // |dx| > |dy| so isFlick is false; it leaves the key, so it swipes.
        XCTAssertTrue(promote(dx: 45, dy: 30))
    }

    func testKeysWithoutASubLabelSwipeOnAnyDirectionThatLeavesTheKey() {
        // English keys have no sub-label, so nothing is reserved for the flick
        // and a downward drag off the key is a swipe.
        XCTAssertTrue(promote(dx: 2, dy: 40, hasSubLabel: false))
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:KhmerlangTests/SwipeGestureTests`
Expected: FAIL to compile — "type 'Key' has no member 'shouldPromoteToSwipe'".

- [ ] **Step 3: Add the arbitration rule**

Append to the `extension Key` in `AkkharaKit/KeyboardModels.swift`, after `isFlick`:

```swift
    /// Whether a drag has become a swipe rather than a tap or a flick.
    ///
    /// Two gestures start identically — the vertical flick that inserts a
    /// key's sub-label, and the first moments of swiping a word — so the order
    /// here is the whole arbitration: a dominant-vertical drag stays a flick
    /// (`isFlick` already requires `abs(dy) > abs(dx)`), and anything else that
    /// leaves the key's bounds becomes a swipe. A key with no sub-label has no
    /// flick to protect, so any exit swipes.
    static func shouldPromoteToSwipe(point: CGPoint, start: CGPoint,
                                     bounds: CGRect, hasSubLabel: Bool) -> Bool {
        guard !bounds.contains(point) else { return false }
        guard hasSubLabel else { return true }
        return !isFlick(dx: point.x - start.x, dy: point.y - start.y, keyHeight: bounds.height)
    }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:KhmerlangTests/SwipeGestureTests`
Expected: PASS, 6 tests.

- [ ] **Step 5: Wire the rule into KeyButton**

In `Khmerlang/KeyButton.swift`:

**(a)** Extend the protocol at lines 17-20:

```swift
protocol KeyButtonDelegate: AnyObject {
    func keyButton(_ button: KeyButton, didTap key: Key)
    func keyButton(_ button: KeyButton, didLongPress key: Key)
    /// A completed swipe, as points in the KEYBOARD's coordinate space.
    func keyButton(_ button: KeyButton, didSwipe path: [CGPoint])
    /// Undo the character this key already inserted on touch-down, because the
    /// gesture turned out to be a swipe.
    func keyButtonDidRetractCommit(_ button: KeyButton)
    /// Read once per touch rather than per move; the setting lives in the App
    /// Group and must not be hit on every touch event.
    var isSwipeEnabled: Bool { get }
}
```

**(b)** Add state next to the other touch properties (near line 37):

```swift
    private var swipePath: [CGPoint] = []
    private var isSwiping = false
```

**(c)** In `touchesBegan`, reset the state at the top alongside `didFireLongPress = false`:

```swift
        isSwiping = false
        swipePath = []
```

**(d)** Replace `touchesMoved` (lines 155-161) entirely:

```swift
    /// Routes a drag to one of three outcomes: continue an in-progress swipe,
    /// fire the sub-label flick, or promote to a swipe.
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let container = superview else { return }

        if isSwiping {
            swipePath.append(touch.location(in: container))
            return
        }
        guard !didFireLongPress, !key.isRepeatable else { return }

        let point = touch.location(in: self)
        if key.subLabel != nil,
           Key.isFlick(dx: point.x - touchStart.x, dy: point.y - touchStart.y,
                       keyHeight: bounds.height) {
            fireSubLabel()
            return
        }
        guard delegate?.isSwipeEnabled == true,
              Key.shouldPromoteToSwipe(point: point, start: touchStart,
                                       bounds: bounds, hasSubLabel: key.subLabel != nil)
        else { return }
        beginSwipe(at: touch, in: container)
    }

    /// Take over the touch as a word gesture.
    private func beginSwipe(at touch: UITouch, in container: UIView) {
        isSwiping = true
        cancelTimers()
        hidePreview()
        setHighlighted(false)
        if didCommitOnDown {
            // Keys without a sub-label insert on touch-DOWN (see this file's
            // header — it is a deliberate latency fix). Retract that character
            // rather than reverting the optimisation for swipe's sake; only a
            // promoted drag pays for it, never an ordinary tap.
            didCommitOnDown = false
            delegate?.keyButtonDidRetractCommit(self)
        }
        swipePath = [convert(touchStart, to: container), touch.location(in: container)]
    }
```

**(e)** Replace `touchesEnded` (lines 173-175):

```swift
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if isSwiping {
            let path = swipePath
            finishTouch(deliverTap: false)
            delegate?.keyButton(self, didSwipe: path)
            return
        }
        finishTouch(deliverTap: !didFireLongPress && !didCommitOnDown && !key.isRepeatable)
    }
```

**(f)** In `finishTouch`, reset the swipe state alongside the other resets (near line 189):

```swift
        isSwiping = false
        swipePath = []
```

- [ ] **Step 6: Add stub conformances so the build stays green**

Adding three protocol requirements breaks `KeyboardViewController`'s conformance. Task 7 implements them properly; add minimal stubs now so this task ends on a building tree rather than a deliberately broken one.

Add to the `extension KeyboardViewController: KeyButtonDelegate` block in `Khmerlang/KeyboardViewController.swift`:

```swift
    // Stubs: Task 7 replaces these with the real decode-and-commit path.
    var isSwipeEnabled: Bool { false }
    func keyButtonDidRetractCommit(_ button: KeyButton) {}
    func keyButton(_ button: KeyButton, didSwipe path: [CGPoint]) {}
```

With `isSwipeEnabled` returning `false`, `touchesMoved` never promotes, so keyboard behaviour is byte-for-byte unchanged until Task 7.

- [ ] **Step 7: Verify the build and that typing is unaffected**

Run: `xcodebuild -scheme Akkhara -configuration Debug -sdk iphonesimulator build`
Expected: BUILD SUCCEEDED.

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test`
Expected: PASS, whole suite — the flick and tap behaviour must be untouched at this point.

- [ ] **Step 8: Commit**

```bash
git add AkkharaKit/KeyboardModels.swift Khmerlang/KeyButton.swift Khmerlang/KeyboardViewController.swift KhmerlangTests/SwipeGestureTests.swift
git commit -m "Promote a drag off a key to a swipe, preserving the flick"
```

---

### Task 7: Wire the gesture to the decoder

**Files:**
- Modify: `Khmerlang/KeyboardView.swift` (add the key-centre accessor)
- Modify: `Khmerlang/KeyboardViewController.swift` (`KeyButtonDelegate` extension from line 402; `commit(suggestion:)` at 656-692)

**Interfaces:**
- Consumes: `SwipeDecoder` (Task 3), `SwipeEngine` (Task 4), `SharedStore.swipeEnabled` (Task 5), the delegate methods (Task 6).
- Produces:
  - `KeyboardView.characterKeyCentres() -> [CGPoint]`
  - `KeyboardViewController.commit(suggestion:followWithPredictions:)`

- [ ] **Step 1: Expose the key centres**

Add to `Khmerlang/KeyboardView.swift`, after `nearestButton(to:)`:

```swift
    /// Centres of the character keys, in the same row-major order as
    /// `SwipeLexicon.characterKeys(in:)`.
    ///
    /// The two orderings MUST agree — a key's position in this array IS its
    /// key index to the decoder. Both filter with
    /// `SwipeLexicon.isCharacterKey(_:)` for exactly that reason; do not
    /// replace either with a local predicate.
    func characterKeyCentres() -> [CGPoint] {
        buttonRows.flatMap { $0 }
            .filter { SwipeLexicon.isCharacterKey($0.key) }
            .map(\.center)
    }
```

- [ ] **Step 2: Let a commit skip its follow-up lookup**

In `Khmerlang/KeyboardViewController.swift`, change the signature of `commit(suggestion:)` (line 656) to:

```swift
    private func commit(suggestion: String, followWithPredictions: Bool = true) {
```

and wrap the trailing `if isKhmerPick { … } else { … }` block (lines 679-691) so it only runs when asked:

```swift
        guard followWithPredictions else { return }
        if isKhmerPick {
```

The default keeps every existing caller behaving exactly as before. A swipe passes `false` because it fills the bar with its own runners-up, which the prediction lookup would otherwise overwrite.

- [ ] **Step 3: Replace the Task 6 stubs with the real implementation**

In `Khmerlang/KeyboardViewController.swift`, delete the three stub lines added in Task 6 Step 6 and put these in their place:

```swift
    var isSwipeEnabled: Bool { SharedStore.swipeEnabled }

    /// The gesture turned out to be a swipe, so undo the character the key
    /// inserted on touch-down.
    func keyButtonDidRetractCommit(_ button: KeyButton) {
        textDocumentProxy.deleteBackward()
    }

    /// Decode a finished swipe and commit its best word, with the runners-up
    /// left in the suggestion bar so one tap corrects it.
    func keyButton(_ button: KeyButton, didSwipe path: [CGPoint]) {
        guard page == .normal,
              let lexicon = SwipeEngine.shared.lexicon(for: language),
              let keyboardView
        else { return }

        UIDevice.current.playInputClick()

        // Everything touching the proxy or the view hierarchy is read here, on
        // the main thread, before any of it crosses to the suggestion queue.
        let centres = keyboardView.characterKeyCentres()
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let previousWord = composingContext(before: before).prevTwo
        let langCode = (language == .khmer)
            ? KhmerlangDictionary.langKhmer : KhmerlangDictionary.langEnglish
        let dictionary = KhmerlangCorrector.shared.dictionary

        suggestionQueue.async { [weak self] in
            guard let self else { return }
            let decoder = SwipeDecoder(lexicon: lexicon, keyCentres: centres)
            let words = decoder.decode(path: path) { candidate in
                guard !previousWord.isEmpty, previousWord != "<s>" else { return 0 }
                return dictionary?.counts(for: ["\(previousWord) \(candidate)"],
                                          lang: langCode).values.first ?? 0
            }
            DispatchQueue.main.async {
                guard let top = words.first else { return }
                // A swipe always produces a NEW word rather than replacing the
                // one being composed, which is exactly what the next-word
                // branch of commit(suggestion:) does — including the
                // zero-width space before Khmer and the space after English.
                self.suggestionsAreNextWords = true
                self.commit(suggestion: top, followWithPredictions: false)
                self.suggestionBar.setSuggestions(Array(words.dropFirst()), highlighting: nil)
            }
        }
    }
```

- [ ] **Step 4: Verify the build**

Run: `xcodebuild -scheme Akkhara -configuration Debug -sdk iphonesimulator build`
Expected: BUILD SUCCEEDED.

- [ ] **Step 5: Run the full suite**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test`
Expected: PASS — every test from Tasks 1, 2, 3, 5, 6 plus the three pre-existing suites.

- [ ] **Step 6: Verify by hand in the simulator**

Enable "Swipe typing" in the app, open the keyboard in any text field, and check all five:

1. Swiping ស → ួ → ស → ្ → ដ → ី inserts a Khmer word and fills the bar with alternates.
2. A short vertical flick on ក still inserts គ — the flick is not broken.
3. An ordinary tap still inserts one character with no lag.
4. On the English page, swiping from `h` leaves **no** stray `h` in the document (the touch-down retraction works).
5. Turning the setting off restores the pre-swipe behaviour exactly.

- [ ] **Step 7: Commit**

```bash
git add Khmerlang/KeyboardView.swift Khmerlang/KeyboardViewController.swift
git commit -m "Decode swipes and commit the best word with alternates in the bar"
```

---

### Task 8: Tune the ranking weights against the harness

**Files:**
- Modify: `AkkharaKit/SwipeDecoder.swift` (`Weights.default`)
- Modify: `KhmerlangTests/SwipeDecoderTests.swift` (add the length-bucketed report)
- Modify: `docs/superpowers/specs/2026-09-13-swipe-typing-design.md` (record the measured numbers)

**Interfaces:**
- Consumes: everything from Tasks 1-3.
- Produces: tuned `SwipeDecoder.Weights.default`; a measured accuracy figure recorded in the spec.

**Why this is its own task:** the spec's §11 names unmeasured decode accuracy as the primary risk, and specifically flags that long Khmer words (p95 key-sequence length 11, about double an English word) are where template scoring degrades. A number bucketed by length is the artefact that closes that risk.

- [ ] **Step 1: Add the length-bucketed accuracy report**

Add to `KhmerlangTests/SwipeDecoderTests.swift`:

```swift
    /// Reports top-1 and top-3 accuracy bucketed by word length, because the
    /// spec's §11 risk is specifically that LONG words decode badly — an
    /// aggregate number would hide exactly the failure being watched for.
    func testAccuracyByWordLengthIsReported() {
        let words: [(String, Int)] = [
            ("at", 900), ("cat", 800), ("cot", 90), ("dog", 700), ("date", 400),
            ("toast", 300), ("gates", 120), ("hooted", 110), ("sooted", 20),
            ("readers", 100), ("greatest", 80), ("thoughts", 60),
        ]
        let decoder = makeDecoder(words: words)

        var byLength: [Int: (top1: Int, top3: Int, total: Int)] = [:]
        var seed: UInt64 = 42
        for (word, _) in words {
            let keys = decoder.lexicon.keySequence(of: word)!
            let noisy = perturb(decoder.template(for: keys), amplitude: 0.25, seed: seed)
            seed += 1
            let ranked = decoder.decode(path: noisy, limit: 3)
            var bucket = byLength[keys.count] ?? (0, 0, 0)
            bucket.total += 1
            if ranked.first == word { bucket.top1 += 1 }
            if ranked.contains(word) { bucket.top3 += 1 }
            byLength[keys.count] = bucket
        }

        for (length, bucket) in byLength.sorted(by: { $0.key < $1.key }) {
            print("length \(length): top-1 \(bucket.top1)/\(bucket.total), top-3 \(bucket.top3)/\(bucket.total)")
        }
        let total = byLength.values.reduce(0) { $0 + $1.total }
        let top3 = byLength.values.reduce(0) { $0 + $1.top3 }
        XCTAssertGreaterThan(top3 * 2, total, "top-3 below 50% means the ranking is not working")
    }
```

- [ ] **Step 2: Run it and record the baseline**

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:KhmerlangTests/SwipeDecoderTests`
Write down every printed `length N: …` line and the three `swipe top-1 @ jitter …` lines. This is the "before".

- [ ] **Step 3: Sweep the weights**

`SwipeDecoder.Weights.default` currently holds untuned starting values `(shape: 1.0, location: 1.0, frequency: 0.3, context: 0.5)`. Try each of these in turn, re-running the command from Step 2 and recording the aggregate top-1 and top-3 each time:

```swift
Weights(shape: 1.0, location: 1.0, frequency: 0.3, context: 0.5)   // baseline
Weights(shape: 0.5, location: 1.0, frequency: 0.3, context: 0.5)   // trust position more
Weights(shape: 1.5, location: 1.0, frequency: 0.3, context: 0.5)   // trust shape more
Weights(shape: 1.0, location: 1.0, frequency: 0.1, context: 0.5)   // frequency barely matters
Weights(shape: 1.0, location: 1.0, frequency: 0.6, context: 0.5)   // frequency dominates
Weights(shape: 1.0, location: 2.0, frequency: 0.3, context: 0.5)   // position dominates
```

Keep the combination with the best top-3 at jitter 0.25, breaking ties on top-1. If two are within one word of each other, prefer the lower `frequency` weight: a high frequency weight makes the decoder confidently return common words for paths that did not trace them, which is the failure users notice most.

- [ ] **Step 4: Commit the tuned weights**

Update `Weights.default` to the winner and replace its comment with the measurement:

```swift
        /// Tuned against SwipeDecoderTests' round-trip harness on
        /// <DATE>: top-1 <N>/<M>, top-3 <N>/<M> at jitter 0.25.
```

Run: `xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test`
Expected: PASS, whole suite.

- [ ] **Step 5: Record the outcome in the spec**

Add a short subsection to §11 of `docs/superpowers/specs/2026-09-13-swipe-typing-design.md` giving the measured top-1/top-3 by word length and the chosen weights, and state plainly whether the numbers justify flipping `SharedStore.swipeEnabled` to default-on.

If long words (key length ≥ 8) decode materially worse than short ones, **do not** flip the default. Note in the spec that the §11 fallback applies — swipe fills the bar without auto-inserting — and leave it for a follow-up decision.

- [ ] **Step 6: Commit**

```bash
git add AkkharaKit/SwipeDecoder.swift KhmerlangTests/SwipeDecoderTests.swift docs/superpowers/specs/2026-09-13-swipe-typing-design.md
git commit -m "Tune swipe ranking weights against the round-trip harness"
```

---

## Deferred to a follow-up plan

Spec §8 — restoring ើ ៀ ័ ៈ ៍ ៊ ៗ ឿ as a third character layer behind a long-press popup, lifting swipe coverage from 82.4% to 96.5%. It is deliberately out of this plan: it changes no decoder code, only `charToKey`'s inputs, and it should not block shipping swipe.
