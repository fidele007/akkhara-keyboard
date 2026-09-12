# Akkhara Keyboard Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fork `khmerlang/Khmerlang-Keyboard-IOS` into this repository and replace its Khmer alphabetic layout with the standard NiDA layout, rebranded as Akkhara.

**Architecture:** A fork, not a rewrite. The entire Khmerlang suggestion engine (SQLite n-grams, dictionary/CoreML word segmentation, BK-tree fuzzy correction, shortcut + CoreML roman→Khmer) is retained unchanged. Two layout literals are rewritten, user-visible identifiers are changed, and the cloud spell-check path is neutralised because it points at servers we do not own.

**Tech Stack:** Swift, UIKit, XCTest, Xcode 26.6 (file-system synchronized groups), iOS 16.0 deployment target, SQLite3, CoreML.

**Spec:** `docs/superpowers/specs/2026-09-12-akkhara-keyboard-design.md`

## Global Constraints

- Licence is **GPL-3.0**. Never delete `LICENSE`, never strip upstream copyright headers from retained files.
- iOS deployment target stays **16.0**. Do not raise it.
- **Do not rename Xcode targets, source folders, or Swift modules.** They stay `Khmerlang-Keyboard-IOS`, `Khmerlang`, `KhmerlangTests`. Only user-visible identity changes. See "Deviations from the spec" below.
- The app group identifier `group.com.akkhara.keyboard` must appear in exactly three files and be byte-identical in all three.
- No new third-party dependencies.
- Every task ends with a commit. Never commit `.ipa` files.

## Deviations from the spec (deliberate, decided during planning)

1. **Spec §6 renames Xcode targets and the test module; this plan does not.** Renaming targets changes `project.pbxproj` structurally and rewrites the test module name, which maximises merge conflicts against upstream forever. The whole value of the fork approach is cheap upstream merges. Only the scheme is renamed (cosmetic, one file, no target surgery). Bundle IDs, app group, and display names still change, so the installed product is fully distinct.
2. **Spec §9 test 3 (app-group consistency) becomes a grep check, not an XCTest.** Entitlements files are not present in the test bundle at runtime, and a same-process `UserDefaults` round-trip succeeds even when the App Groups entitlement is wrong — so an XCTest cannot actually detect the failure it is meant to catch. A source-level grep can, and does.
3. **`RequestsOpenAccess` is set to `false`** (spec did not mention it). Full Access existed solely for cloud spell-check. With that path disabled, requesting it is unjustified and costs users a scary permission prompt.

---

### Task 1: Fork upstream into this repository

**Files:**
- Modify: git history (merge commit only)

**Interfaces:**
- Consumes: nothing
- Produces: the full upstream tree at repository root — `Khmerlang/`, `Khmerlang-Keyboard-IOS/`, `KhmerlangTests/`, `Khmerlang-Keyboard-IOS.xcodeproj/`, `LICENSE`, `ml/`, `tools/`, `docs/`

- [ ] **Step 1: Add upstream as a remote and fetch**

```bash
cd /Users/fidele007/Projects/akkhara-keyboard
git remote add upstream https://github.com/khmerlang/Khmerlang-Keyboard-IOS.git
git fetch upstream
```

- [ ] **Step 2: Merge upstream history into this repo**

The repo already has one commit (the design spec) with unrelated history, so the merge needs `--allow-unrelated-histories`. Preserving upstream's history — rather than squashing or copying files in — is a GPL-3.0 attribution requirement per spec §7.

```bash
git merge upstream/master --allow-unrelated-histories -m "Fork khmerlang/Khmerlang-Keyboard-IOS at upstream/master

GPL-3.0. Upstream history preserved for attribution."
```

- [ ] **Step 3: Verify the tree arrived intact**

```bash
ls LICENSE Khmerlang/KeyboardLayouts.swift Khmerlang/khmerlang.sqlite KhmerlangTests/KeyboardLogicTests.swift
```
Expected: all four paths exist. `khmerlang.sqlite` should be ~15.6 MB.

- [ ] **Step 4: Verify the unmodified project builds**

Establishing a green baseline before changing anything is what makes a later failure attributable.

```bash
xcodebuild -scheme Khmerlang -destination 'platform=iOS Simulator,name=iPhone 17' build 2>&1 | tail -5
```
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 5: Verify the baseline tests pass**

```bash
xcodebuild -scheme Khmerlang -destination 'platform=iOS Simulator,name=iPhone 17' test 2>&1 | tail -15
```
Expected: `** TEST SUCCEEDED **`, 2 tests from `KeyboardLogicTests`.

- [ ] **Step 6: Commit**

The merge in Step 2 already created the commit. Confirm it is present and that no `.ipa` was captured:

```bash
git log --oneline -3
git ls-files '*.ipa'
```
Expected: merge commit present; `git ls-files '*.ipa'` prints nothing.

---

### Task 2: Extract the layout into a shared, testable folder

**Why:** `KeyboardLayouts.swift` currently lives in `Khmerlang/`, which the Xcode project maps to the keyboard-extension target via a `PBXFileSystemSynchronizedRootGroup`. The test target compiles only `KhmerlangTests/` and imports the *app* module, so it cannot see `KeyboardLayouts` at all. Task 3's layout tests cannot compile until this is fixed.

`KeyboardLayouts.swift` depends only on `KeyboardModels.swift` and UIKit, and no file in the app target references either — so the pair extracts cleanly.

**Files:**
- Create: `AkkharaKit/` (folder)
- Move: `Khmerlang/KeyboardModels.swift` → `AkkharaKit/KeyboardModels.swift`
- Move: `Khmerlang/KeyboardLayouts.swift` → `AkkharaKit/KeyboardLayouts.swift`
- Modify: `Khmerlang-Keyboard-IOS.xcodeproj/project.pbxproj`

**Interfaces:**
- Consumes: the upstream tree from Task 1
- Produces: `KeyboardLayouts`, `Key`, `KeyAction`, `KeyRow`, `KeyboardGrid`, `KeyboardPage`, `KeyboardLanguage`, `KeyboardTheme` visible to **both** the `Khmerlang` extension target and the `KhmerlangTests` test target. `KeyboardLayouts.grid(language:page:) -> KeyboardGrid` is the entry point Task 3 tests.

- [ ] **Step 1: Move the two files**

```bash
cd /Users/fidele007/Projects/akkhara-keyboard
mkdir -p AkkharaKit
git mv Khmerlang/KeyboardModels.swift AkkharaKit/KeyboardModels.swift
git mv Khmerlang/KeyboardLayouts.swift AkkharaKit/KeyboardLayouts.swift
```

- [ ] **Step 2: Register `AkkharaKit/` as a synchronized group on both targets**

Add one `PBXFileSystemSynchronizedRootGroup`, reference it from the project's main group, and add it to the `fileSystemSynchronizedGroups` of the extension target (`D9CDBB8C300280F900B82913`) and the test target (`E1A0A005300280F900B82913`'s owning target).

```bash
python3 - <<'PY'
import re
p = "Khmerlang-Keyboard-IOS.xcodeproj/project.pbxproj"
s = open(p, encoding="utf-8").read()
GID = "AAAA0001AAAA0001AAAA0001"

# 1. Declare the synchronized root group.
anchor = "/* End PBXFileSystemSynchronizedRootGroup section */"
decl = ("\t\t%s /* AkkharaKit */ = {\n"
        "\t\t\tisa = PBXFileSystemSynchronizedRootGroup;\n"
        "\t\t\tpath = AkkharaKit;\n"
        "\t\t\tsourceTree = \"<group>\";\n"
        "\t\t};\n" % GID)
assert anchor in s and GID not in s
s = s.replace(anchor, decl + anchor)

# 2. Add to the main group's children, next to the existing Khmerlang group.
m = re.search(r'(\t\t\t\tD9CDBB8E300280F900B82913 /\* Khmerlang \*/,\n)', s)
assert m, "main-group child entry for Khmerlang not found"
s = s[:m.end(1)] + "\t\t\t\t%s /* AkkharaKit */,\n" % GID + s[m.end(1):]

# 3. Attach to the extension target and the test target.
def attach(target_name, text):
    pat = re.compile(r'(fileSystemSynchronizedGroups = \(\n)((?:\t*[0-9A-F]{24} /\* .+? \*/,\n)+)(\t*\);\n(?:.*?\n)*?\t\t\tname = %s;)' % re.escape(target_name))
    mm = pat.search(text)
    assert mm, "fileSystemSynchronizedGroups for %s not found" % target_name
    ins = "\t\t\t\t%s /* AkkharaKit */,\n" % GID
    return text[:mm.end(2)] + ins + text[mm.end(2):]

for t in ("Khmerlang", "KhmerlangTests"):
    s = attach(t, s)

open(p, "w", encoding="utf-8").write(s)
print("pbxproj patched")
PY
```

- [ ] **Step 3: Verify the project still parses and builds**

```bash
plutil -lint Khmerlang-Keyboard-IOS.xcodeproj/project.pbxproj
xcodebuild -scheme Khmerlang -destination 'platform=iOS Simulator,name=iPhone 17' build 2>&1 | tail -5
```
Expected: `OK` from plutil, then `** BUILD SUCCEEDED **`.

If the build fails with "invalid redeclaration" of `Key`/`KeyAction`, the `AkkharaKit` group was attached to the app target as well as the extension — remove it from the app target's `fileSystemSynchronizedGroups`.

- [ ] **Step 4: Prove the test target can now see the layout**

Add a throwaway compile probe to confirm visibility before writing real tests.

```bash
cat > KhmerlangTests/LayoutVisibilityProbe.swift <<'SWIFT'
import XCTest

final class LayoutVisibilityProbe: XCTestCase {
    func testLayoutTypesAreVisibleToTestTarget() {
        let grid = KeyboardLayouts.grid(language: .khmer, page: .normal)
        XCTAssertFalse(grid.isEmpty)
    }
}
SWIFT
xcodebuild -scheme Khmerlang -destination 'platform=iOS Simulator,name=iPhone 17' test 2>&1 | tail -15
```
Expected: `** TEST SUCCEEDED **` with 3 tests. If it fails with "cannot find 'KeyboardLayouts' in scope", Step 2's attachment to the test target did not take.

- [ ] **Step 5: Remove the probe**

```bash
rm KhmerlangTests/LayoutVisibilityProbe.swift
```

- [ ] **Step 6: Commit**

```bash
git add -A
git commit -m "Extract keyboard layout into shared AkkharaKit folder

KeyboardLayouts and KeyboardModels move out of the extension-only
synchronized group so the test target can compile them. No behaviour
change; both files are byte-identical apart from their location."
```

---

### Task 3: Replace the Khmer layout with NiDA (TDD)

**Files:**
- Create: `KhmerlangTests/KeyboardLayoutTests.swift`
- Modify: `AkkharaKit/KeyboardLayouts.swift` (the `khmerNormal` and `khmerShift` computed properties, and the shared function-key helpers)

**Interfaces:**
- Consumes: `KeyboardLayouts.grid(language:page:) -> KeyboardGrid` from Task 2; `Key.label: String`, `Key.subLabel: String?`, `Key.width: CGFloat`, `Key.isSpecial: Bool` from `AkkharaKit/KeyboardModels.swift`
- Produces: the NiDA Khmer layout. Nothing downstream consumes this programmatically.

The NiDA table, confirmed from two independent sources (spec §2):

| Row | Unshifted | Shifted |
|---|---|---|
| 1 | ឆ ឹ េ រ ត យ ុ ិ ោ ផ | ឈ ឺ ែ ឬ ទ ួ ូ ី ៅ ភ |
| 2 | ា ស ដ ថ ង ហ ្ ក ល | ាំ ៃ ឌ ធ អ ះ ញ គ ឡ |
| 3 | ឋ ខ ច វ ប ន ម ់ | ឍ ឃ ជ េះ ព ណ ំ ៉ |

- [ ] **Step 1: Write the failing tests**

```bash
cat > KhmerlangTests/KeyboardLayoutTests.swift <<'SWIFT'
import XCTest

/// The NiDA Khmer layout, per docs/superpowers/specs/2026-09-12-akkhara-keyboard-design.md §5.
final class KeyboardLayoutTests: XCTestCase {

    private static let nidaNormal = [
        ["ឆ", "ឹ", "េ", "រ", "ត", "យ", "ុ", "ិ", "ោ", "ផ"],
        ["ា", "ស", "ដ", "ថ", "ង", "ហ", "្", "ក", "ល"],
        ["ឋ", "ខ", "ច", "វ", "ប", "ន", "ម", "់"],
    ]

    private static let nidaShift = [
        ["ឈ", "ឺ", "ែ", "ឬ", "ទ", "ួ", "ូ", "ី", "ៅ", "ភ"],
        ["ាំ", "ៃ", "ឌ", "ធ", "អ", "ះ", "ញ", "គ", "ឡ"],
        ["ឍ", "ឃ", "ជ", "េះ", "ព", "ណ", "ំ", "៉"],
    ]

    /// Character (non-function) key labels in one row.
    private func characterKeys(_ grid: KeyboardGrid, row: Int) -> [Key] {
        grid[row].filter { !$0.isSpecial }
    }

    private func labels(_ grid: KeyboardGrid, row: Int) -> [String] {
        characterKeys(grid, row: row).map(\.label)
    }

    // MARK: - Content

    func testKhmerNormalRowsMatchNiDA() {
        let grid = KeyboardLayouts.grid(language: .khmer, page: .normal)
        for (row, expected) in Self.nidaNormal.enumerated() {
            XCTAssertEqual(labels(grid, row: row), expected, "unshifted row \(row)")
        }
    }

    func testKhmerShiftRowsMatchNiDA() {
        let grid = KeyboardLayouts.grid(language: .khmer, page: .shift)
        for (row, expected) in Self.nidaShift.enumerated() {
            XCTAssertEqual(labels(grid, row: row), expected, "shifted row \(row)")
        }
    }

    // MARK: - Invariants

    /// A row summing over 100 overflows the keyboard bounds: KeyboardView treats
    /// Key.width as a percentage of 100 and clamps its centring margin at zero.
    func testEveryRowFitsWithinTheKeyboardWidth() {
        for language in [KeyboardLanguage.khmer, .english] {
            for page in [KeyboardPage.normal, .shift, .symbol, .symbolShift, .number] {
                let grid = KeyboardLayouts.grid(language: language, page: page)
                for (index, row) in grid.enumerated() {
                    let total = row.reduce(CGFloat(0)) { $0 + $1.width }
                    XCTAssertLessThanOrEqual(
                        total, 100,
                        "\(language)/\(page) row \(index) sums to \(total)"
                    )
                }
            }
        }
    }

    /// Long-press on an unshifted key must insert exactly what the shift page
    /// produces at the same position, or the two pages disagree about the layout.
    func testEveryUnshiftedKeyLongPressesToItsShiftCounterpart() {
        let normal = KeyboardLayouts.grid(language: .khmer, page: .normal)
        let shifted = KeyboardLayouts.grid(language: .khmer, page: .shift)

        for row in 0..<Self.nidaNormal.count {
            let normalKeys = characterKeys(normal, row: row)
            let shiftLabels = labels(shifted, row: row)
            XCTAssertEqual(normalKeys.count, shiftLabels.count, "row \(row) key counts differ")

            for (index, key) in normalKeys.enumerated() where index < shiftLabels.count {
                XCTAssertEqual(
                    key.subLabel, shiftLabels[index],
                    "row \(row) key \(index) (\(key.label)) sub-label"
                )
            }
        }
    }
}
SWIFT
```

- [ ] **Step 2: Run the tests to verify they fail**

```bash
xcodebuild -scheme Khmerlang -destination 'platform=iOS Simulator,name=iPhone 17' test 2>&1 | tail -25
```
Expected: FAIL. `testKhmerNormalRowsMatchNiDA` reports the current upstream row 0 (`ំ េ ែ រ ត យ ុ ិ ី ់`) instead of the NiDA row. `testEveryRowFitsWithinTheKeyboardWidth` should PASS already — upstream rows are well-formed — which confirms the invariant test is measuring the right thing rather than trivially failing.

- [ ] **Step 3: Add narrow function-key variants**

NiDA row 3 carries 8 character keys instead of upstream's 7. At upstream's `w: 15` for shift and delete the row would sum to 110 and overflow. Narrowing both specials to 10 makes the row exactly 100.

In `AkkharaKit/KeyboardLayouts.swift`, immediately after the existing `deleteKey` declaration, add:

```swift
    // Narrow variants for the Khmer rows, which carry one more character key
    // than the English rows: 10 + 8 × 10 + 10 = 100.
    private static var narrowShiftKey: Key { fn(.shift, icon: "shift", w: 10) }
    private static var narrowUnshiftKey: Key { fn(.unshift, icon: "shift.fill", w: 10) }
    private static var narrowDeleteKey: Key {
        Key(label: "", action: .backspace, width: 10, icon: "delete.left",
            isSpecial: true, isRepeatable: true)
    }
```

- [ ] **Step 4: Replace `khmerNormal` with the NiDA layout**

Replace the whole `khmerNormal` computed property. Note the `// MARK:` comment above it changes from `khmer_qwerty.xml` to `old_khmer_qwerty.xml`, which is the upstream Android file this table actually comes from.

```swift
    // MARK: - Khmer: normal (NiDA — Android old_khmer_qwerty.xml)

    private static var khmerNormal: KeyboardGrid {
        [
            [c("ឆ", sub: "ឈ"), c("ឹ", sub: "ឺ"), c("េ", sub: "ែ"), c("រ", sub: "ឬ"),
             c("ត", sub: "ទ"), c("យ", sub: "ួ"), c("ុ", sub: "ូ"), c("ិ", sub: "ី"),
             c("ោ", sub: "ៅ"), c("ផ", sub: "ភ")],
            [c("ា", sub: "ាំ"), c("ស", sub: "ៃ"), c("ដ", sub: "ឌ"), c("ថ", sub: "ធ"),
             c("ង", sub: "អ"), c("ហ", sub: "ះ"), c("្", sub: "ញ"), c("ក", sub: "គ"),
             c("ល", sub: "ឡ")],
            [narrowShiftKey,
             c("ឋ", sub: "ឍ"), c("ខ", sub: "ឃ"), c("ច", sub: "ជ"), c("វ", sub: "េះ"),
             c("ប", sub: "ព"), c("ន", sub: "ណ"), c("ម", sub: "ំ"), c("់", sub: "៉"),
             narrowDeleteKey],
            [fn(.symbols, label: "១២៣", w: 15, fontScale: 0.6), modeChangeKey, globeKey,
             spaceKey(.khmer), c("។", sub: "៕", w: 10), returnKey]
        ]
    }
```

- [ ] **Step 5: Replace `khmerShift` with the NiDA layout**

```swift
    // MARK: - Khmer: shift (NiDA — Android old_khmer_qwerty_shift.xml)

    private static var khmerShift: KeyboardGrid {
        [
            [c("ឈ"), c("ឺ"), c("ែ"), c("ឬ"), c("ទ"), c("ួ"), c("ូ"), c("ី"), c("ៅ"), c("ភ")],
            [c("ាំ"), c("ៃ"), c("ឌ"), c("ធ"), c("អ"), c("ះ"), c("ញ"), c("គ"), c("ឡ")],
            [narrowUnshiftKey,
             c("ឍ"), c("ឃ"), c("ជ"), c("េះ"), c("ព"), c("ណ"), c("ំ"), c("៉"),
             narrowDeleteKey],
            [fn(.symbols, label: "១២៣", w: 15, fontScale: 0.6), modeChangeKey, globeKey,
             spaceKey(.khmer), c("?", w: 10), returnKey]
        ]
    }
```

- [ ] **Step 6: Run the tests to verify they pass**

```bash
xcodebuild -scheme Khmerlang -destination 'platform=iOS Simulator,name=iPhone 17' test 2>&1 | tail -15
```
Expected: `** TEST SUCCEEDED **`, 6 tests (2 upstream + 4 new).

- [ ] **Step 7: Commit**

```bash
git add AkkharaKit/KeyboardLayouts.swift KhmerlangTests/KeyboardLayoutTests.swift
git commit -m "Replace Khmer layout with NiDA

Adopts the standard NiDA layout used by the Romdoul keyboard, matching
the Android repo's old_khmer_qwerty.xml. Row 3 gains a eighth character
key so shift and delete narrow to 10% to keep the row at 100.

Tests cover the full table, row-width invariants, and agreement between
long-press sub-labels and the shift page."
```

---

### Task 4: Rebrand to Akkhara

**Files:**
- Modify: `Khmerlang-Keyboard-IOS.xcodeproj/project.pbxproj` (3 × `PRODUCT_BUNDLE_IDENTIFIER`)
- Modify: `Khmerlang/SharedStore.swift:29` (app group)
- Modify: `Khmerlang-Keyboard-IOS/SharedStore.swift` (app group — duplicated file)
- Modify: `Khmerlang-Keyboard-IOS/Khmerlang-Keyboard-IOS.entitlements`
- Modify: `Khmerlang/Khmerlang.entitlements`
- Modify: `Khmerlang-Keyboard-IOS/Info.plist`, `Khmerlang/Info.plist` (display names)
- Rename: `Khmerlang-Keyboard-IOS.xcodeproj/xcshareddata/xcschemes/Khmerlang.xcscheme` → `Akkhara.xcscheme`

**Interfaces:**
- Consumes: the working tree from Task 3
- Produces: a product installable alongside Khmerlang. Build commands change from `-scheme Khmerlang` to `-scheme Akkhara` for all later tasks.

- [ ] **Step 1: Change bundle identifiers and the app group**

```bash
cd /Users/fidele007/Projects/akkhara-keyboard
sed -i '' 's/com\.nexoft\.khmerlang-keyboard/com.akkhara.keyboard/g' \
  Khmerlang-Keyboard-IOS.xcodeproj/project.pbxproj \
  Khmerlang/SharedStore.swift \
  Khmerlang-Keyboard-IOS/SharedStore.swift \
  Khmerlang/Khmerlang.entitlements \
  Khmerlang-Keyboard-IOS/Khmerlang-Keyboard-IOS.entitlements
```

This rewrites `group.com.nexoft.khmerlang-keyboard` → `group.com.akkhara.keyboard` in the same pass, because the group string embeds the bundle ID.

- [ ] **Step 2: Verify the app group is consistent across all three files**

This replaces spec §9's test 3. An XCTest cannot detect a mismatched App Groups entitlement — the entitlements files are absent from the test bundle, and a same-process `UserDefaults` round-trip succeeds regardless. A source-level check does detect it.

```bash
count=$(grep -rho 'group\.com\.akkhara\.keyboard' \
  Khmerlang/SharedStore.swift \
  Khmerlang-Keyboard-IOS/SharedStore.swift \
  Khmerlang/Khmerlang.entitlements \
  Khmerlang-Keyboard-IOS/Khmerlang-Keyboard-IOS.entitlements | wc -l | tr -d ' ')
echo "occurrences: $count"
test "$count" -eq 4 && echo OK || echo "MISMATCH — container app and keyboard will silently stop sharing the custom dictionary"
```
Expected: `occurrences: 4` then `OK`.

- [ ] **Step 3: Verify no stale identifiers remain**

```bash
grep -rn "nexoft" --include='*.swift' --include='*.plist' --include='*.entitlements' --include='*.pbxproj' . || echo "clean"
```
Expected: `clean`.

- [ ] **Step 4: Change the user-visible display names**

```bash
plutil -replace CFBundleDisplayName -string "អក្ខរា-Akkhara" Khmerlang-Keyboard-IOS/Info.plist
plutil -replace CFBundleDisplayName -string "អក្ខរា-Akkhara" Khmerlang/Info.plist
plutil -p Khmerlang/Info.plist | grep CFBundleDisplayName
```
Expected: both print `អក្ខរា-Akkhara`.

If `plutil -replace` reports the key does not exist, use `-insert` instead of `-replace` for that file.

- [ ] **Step 5: Rename the scheme**

```bash
cd Khmerlang-Keyboard-IOS.xcodeproj/xcshareddata/xcschemes
git mv Khmerlang.xcscheme Akkhara.xcscheme
cd /Users/fidele007/Projects/akkhara-keyboard
```

The scheme's internal `BuildableName`/`BlueprintName` entries reference target names, which this plan deliberately does not change — so they need no edit.

- [ ] **Step 6: Verify the renamed scheme builds and tests pass**

```bash
xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test 2>&1 | tail -15
```
Expected: `** TEST SUCCEEDED **`, 6 tests.

- [ ] **Step 7: Commit**

```bash
git add -A
git commit -m "Rebrand to Akkhara

Bundle identifiers, app group, display names, and the shared scheme.
Xcode target, folder, and module names deliberately keep upstream's
naming to keep the merge surface against upstream small."
```

---

### Task 5: Neutralise the cloud spell-check path

**Why:** `Khmerlang/SpellCheckClient.swift:54` hardcodes `https://api.khmerlang.com`. Those are Khmerlang's servers; a fork must not send its users' keystrokes there. Both consent gates already default to `false` (`SharedStore.spellCheckEnabled`, `SharedStore.spellCheckConsentGranted`), so nothing is sent today — but a user who toggles both in Settings would start transmitting. The endpoint itself must go.

**Files:**
- Modify: `Khmerlang/SpellCheckClient.swift:54`
- Modify: `Khmerlang/Info.plist` (`RequestsOpenAccess`)
- Test: `KhmerlangTests/KeyboardLogicTests.swift`

**Interfaces:**
- Consumes: `SharedStore.spellCheckEnabled: Bool`, `SharedStore.spellCheckConsentGranted: Bool`
- Produces: nothing new; `SpellCheckClient` becomes inert.

- [ ] **Step 1: Write the failing test**

Append inside `final class KeyboardLogicTests: XCTestCase` in `KhmerlangTests/KeyboardLogicTests.swift`, before its closing brace:

```swift
    /// A fork must not transmit keystrokes to Khmerlang's servers.
    func testNoKhmerlangEndpointRemainsInTheKeyboardSource() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // KhmerlangTests/
            .deletingLastPathComponent()      // repo root
            .appendingPathComponent("Khmerlang/SpellCheckClient.swift")

        let text = try String(contentsOf: source, encoding: .utf8)
        XCTAssertFalse(
            text.contains("api.khmerlang.com"),
            "SpellCheckClient still points at Khmerlang's servers"
        )
    }
```

- [ ] **Step 2: Run the test to verify it fails**

```bash
xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test 2>&1 | tail -20
```
Expected: FAIL — `SpellCheckClient still points at Khmerlang's servers`.

- [ ] **Step 3: Make the endpoint optional and inert**

In `Khmerlang/SpellCheckClient.swift`, replace line 54:

```swift
    private let base = URL(string: "https://api.khmerlang.com")!
```

with:

```swift
    /// No cloud spell-check backend is configured for this fork. Upstream
    /// pointed this at Khmerlang's servers, which are not ours to call.
    /// Set a URL here to re-enable the feature against your own service.
    private let base: URL? = nil
```

- [ ] **Step 4: Short-circuit every request path**

Each method that builds a request from `base` must now return empty rather than force-unwrap. Find them:

```bash
grep -n "base" Khmerlang/SpellCheckClient.swift
```

For every use, add a guard at the top of the enclosing method. For a method returning an array:

```swift
        guard let base else { return [] }
```

For one returning an optional:

```swift
        guard let base else { return nil }
```

For an `async throws` method whose caller expects suggestions, return the empty collection rather than throwing — the suggestion bar treats a throw as an error state, and "no backend configured" is not an error.

- [ ] **Step 5: Drop the Full Access request**

Full Access existed only for cloud spell-check. With no backend, requesting it costs users a permission prompt for nothing.

```bash
plutil -replace NSExtension.NSExtensionAttributes.RequestsOpenAccess -bool false Khmerlang/Info.plist
plutil -p Khmerlang/Info.plist | grep -A1 RequestsOpenAccess
```
Expected: `"RequestsOpenAccess" => 0`.

- [ ] **Step 6: Run the tests to verify they pass**

```bash
xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test 2>&1 | tail -15
```
Expected: `** TEST SUCCEEDED **`, 7 tests.

- [ ] **Step 7: Commit**

```bash
git add -A
git commit -m "Disable cloud spell-check and drop Full Access

The endpoint pointed at api.khmerlang.com, which this fork must not call.
base becomes nil and every request path short-circuits. Full Access
existed solely for this feature, so RequestsOpenAccess is now false."
```

---

### Task 6: GPL-3.0 attribution

**Files:**
- Create: `NOTICE`
- Modify: `README.md`

**Interfaces:**
- Consumes: nothing
- Produces: nothing

- [ ] **Step 1: Write the NOTICE file**

```bash
cd /Users/fidele007/Projects/akkhara-keyboard
cat > NOTICE <<'EOF'
Akkhara Keyboard
================

This program is a modified version of Khmerlang Keyboard iOS:

    https://github.com/khmerlang/Khmerlang-Keyboard-IOS

Copyright (C) Khmerlang contributors.

Licensed under the GNU General Public License v3.0. See LICENSE for the
full text. As a derivative work, Akkhara Keyboard is also licensed under
GPL-3.0.

Modifications made in this fork
-------------------------------

- The Khmer alphabetic layout (normal and shift pages) was replaced with
  the standard NiDA layout, as used by the Romdoul Khmer keyboard and as
  previously shipped by Khmerlang's own Android app in
  res/xml/old_khmer_qwerty.xml.
- KeyboardLayouts.swift and KeyboardModels.swift were moved from
  Khmerlang/ to AkkharaKit/ so the test target can compile them.
- Bundle identifiers, App Group identifier, display names, and the Xcode
  scheme were renamed to Akkhara.
- Cloud spell-check was disabled: the api.khmerlang.com endpoint was
  removed and the keyboard no longer requests Full Access.

The suggestion engine — the n-gram database, word segmentation, BK-tree
fuzzy correction, and roman-to-Khmer transliteration — is upstream's work,
used unmodified.
EOF
```

- [ ] **Step 2: Add attribution to the README**

Upstream's `README.md` describes the Khmerlang project. Replace its title and opening, and add a licence section, leaving the Build/Test sections intact:

```bash
python3 - <<'PY'
p = "README.md"
s = open(p, encoding="utf-8").read()

old_title = "# Khmerlang Keyboard iOS\n\nKhmerlang is an iOS app plus custom keyboard extension for Khmer + English typing.\n"
new_title = (
    "# Akkhara Keyboard\n\n"
    "An iOS app plus custom keyboard extension for Khmer + English typing, using\n"
    "the standard NiDA Khmer layout.\n\n"
    "Akkhara is a fork of [Khmerlang Keyboard iOS](https://github.com/khmerlang/Khmerlang-Keyboard-IOS),\n"
    "whose suggestion engine it uses unmodified. See [NOTICE](NOTICE) for the full\n"
    "list of modifications.\n"
)
assert old_title in s, "README opening not found — upstream README changed"
s = s.replace(old_title, new_title)
s = s.replace("xcodebuild -scheme Khmerlang-Keyboard-IOS", "xcodebuild -scheme Akkhara")
s = s.replace("-scheme Khmerlang ", "-scheme Akkhara ")
open(p, "w", encoding="utf-8").write(s)
print("README updated")
PY
```

- [ ] **Step 3: Verify the licence files are intact**

```bash
test -f LICENSE && head -2 LICENSE
grep -c "GNU GENERAL PUBLIC LICENSE" LICENSE
```
Expected: `LICENSE` exists and contains the GPL text.

- [ ] **Step 4: Commit**

```bash
git add NOTICE README.md
git commit -m "Add GPL-3.0 attribution and fork NOTICE"
```

---

### Task 7: Verify in the simulator

**Why:** The layout is a visual artifact. Tasks 3's tests prove the *data* is the NiDA table; they cannot prove the 8-key row 3 is comfortable to type on, which spec §10 flags as the primary risk.

**Files:** none modified unless a defect is found.

**Interfaces:**
- Consumes: everything from Tasks 1-6
- Produces: a screenshot and a go/no-go on the row-3 width decision

- [ ] **Step 1: Build and install to the simulator**

```bash
cd /Users/fidele007/Projects/akkhara-keyboard
xcodebuild -scheme Akkhara -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath /tmp/akkhara-dd build 2>&1 | tail -5
xcrun simctl boot "iPhone 17" 2>/dev/null || true
xcrun simctl install booted /tmp/akkhara-dd/Build/Products/Debug-iphonesimulator/Khmerlang-Keyboard-IOS.app
```
Expected: `** BUILD SUCCEEDED **` then a silent install.

- [ ] **Step 2: Enable the keyboard**

The keyboard extension must be enabled in Settings before any app will show it. Open the simulator UI, then Settings › General › Keyboard › Keyboards › Add New Keyboard › អក្ខរា-Akkhara.

- [ ] **Step 3: Open the container app and use its "try it out" field**

Launch the app, tap the test field, and switch to the Akkhara keyboard with the globe key.

- [ ] **Step 4: Verify the layout visually**

Check each, against spec §5:

- Row 1 unshifted reads ឆ ឹ េ រ ត យ ុ ិ ោ ផ
- Row 2 has 9 keys and is **centred**, not left-aligned
- Row 3 has 8 character keys between shift and delete, and the row does not overflow the screen edge
- Shift and delete are still comfortable to hit at the narrowed width — this is the §10 risk and the reason for this task
- Long-pressing ឆ inserts ឈ; long-pressing ់ inserts ៉
- Tapping shift shows ឈ ឺ ែ ឬ ទ ួ ូ ី ៅ ភ

- [ ] **Step 5: Verify the suggestion engine still works**

Type ស ួ ស ្ ដ ី and confirm Khmer suggestions appear in the bar. Switch to English with ⇄, type `songsa`, and confirm a Khmer suggestion appears — this exercises the shortcut + CoreML roman→Khmer path end to end, which is the main thing the fork exists to inherit.

- [ ] **Step 6: Capture a screenshot**

```bash
xcrun simctl io booted screenshot /tmp/akkhara-nida-layout.png
```

- [ ] **Step 7: Record the outcome**

If row 3 is uncomfortable, apply spec §5's documented fallback — drop ់ to a long-press sub-label on ម, restore shift and delete to `w: 15`, update `nidaNormal`/`nidaShift` in `KeyboardLayoutTests.swift` to 7 keys, and re-run Task 3 Step 6. Commit that as its own change.

If everything passes, no commit is needed — this task is verification only.

---

## Self-review notes

**Spec coverage:** §3 in-scope items map to Tasks 1 (fork), 3 (layout), 4 (rebrand), 5 (cloud endpoint), 6 (licence); §5 → Task 3; §6 → Task 4; §7 → Tasks 1 and 6; §9 → Tasks 3 and 7; §10 → Task 7. §4 (components kept unchanged) requires no task by construction. §8 records a decision, not work.

**Gap found and closed during review:** the spec assumed layout tests could be written directly, but the test target cannot see `KeyboardLayouts` under Xcode's synchronized groups. Task 2 was added to make the spec's §9 tests possible at all.

**Deviations** are listed at the top of this plan with rationale.
