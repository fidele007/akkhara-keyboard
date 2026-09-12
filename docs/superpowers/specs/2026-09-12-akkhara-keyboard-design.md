# Akkhara Keyboard — Design

**Date:** 2026-09-12
**Status:** Approved
**Approach:** Fork of `khmerlang/Khmerlang-Keyboard-IOS` (GPL-3.0) with the NiDA keyboard layout

---

## 1. Goal

An iOS keyboard that lets users type Khmer as fast as possible with as few
mistakes as possible: the Khmerlang suggestion engine (n-gram prediction, fuzzy
correction, roman→Khmer transliteration) driving the standard **NiDA** key
layout used by the Romdoul keyboard.

## 2. Background

Two reference apps were analysed from their shipped IPAs:

- **Khmerlang** (`com.nexoft.khmerlang-keyboard`) — the engine. Bundles a
  15.6 MB SQLite n-gram database and a CoreML word segmenter. Its own Khmer
  layout is a port of the Android app's `khmer_qwerty.xml`, which is *not* NiDA.
- **Romdoul** (`com.lumasystem.keyboard`) — the layout. Built on open-source
  KeyboardKit; its Khmer layout is standard NiDA.

Khmerlang's full source is published at
`github.com/khmerlang/Khmerlang-Keyboard-IOS` under **GPL-3.0**, including the
SQLite database, both CoreML models, and the `ml/roman2khmer/` training
pipeline. This makes a fork dramatically cheaper than a reimplementation, and
it is the decisive fact behind this design.

The NiDA layout was independently confirmed from two sources that agree
exactly: a UTF-8 scan of Romdoul's `RomduolKeyboard` binary, and
`app/src/main/res/xml/old_khmer_qwerty.xml` in the Khmerlang **Android** repo —
a layout upstream shipped and later replaced.

## 3. Scope

### In

- Fork the upstream iOS project, preserving git history and the GPL licence.
- Replace the Khmer alphabetic layout (normal + shift) with NiDA.
- Rebrand: app name, bundle identifiers, app group, display names.
- Disable the cloud spell-check endpoint by default (it points at Khmerlang's
  servers, which are not ours to call).
- Keep every engine component unchanged.

### Out (explicitly deferred)

- Retraining or regenerating the n-gram database or the roman→Khmer model. Both
  are reproducible from `ml/roman2khmer/` if ever needed.
- A user-selectable layout setting (NiDA vs. Khmerlang). ~20 lines; add only if
  typing-speed measurement justifies it. See §8.
- Our own cloud spell-check service.
- Contributing the NiDA layout back upstream. Worth doing later; not a
  precondition for this work.

## 4. What is kept from upstream

Unchanged, in `Khmerlang/`:

| Component | Role |
|---|---|
| `KhmerlangDictionary` | SQLite reader; prefix completion and bi-/tri-gram next-word prediction via index-friendly range queries |
| `KhmerSegmenter` | Khmer word segmentation — dictionary DP over log-probabilities, with `MLWordSegmenter` (CoreML BiLSTM) preferred when loadable |
| `KhmerlangCorrector` | Fuzzy spelling correction: BK-tree + Levenshtein, context-ranked |
| `Roman2KhmerModel` | Roman→Khmer: `shortcut.json` exact match (27,751 unambiguous romanizations, gated on full-word) then a char-BiLSTM with previous-word context |
| `SuggestionProvider` | Coordinates the above plus `UITextChecker` / `UILexicon`, with cancellation between stages |
| `KeyboardViewController`, `KeyboardView`, `KeyButton` | Keyboard UI and gesture handling |
| Container app | Setup walkthrough, try-it field, settings, custom mappings, privacy policy |

## 5. The layout change

Rewrite `khmerNormal` and `khmerShift` in `Khmerlang/KeyboardLayouts.swift`.

### NiDA table

| Row | Unshifted | Shifted |
|---|---|---|
| 1 | ឆ ឹ េ រ ត យ ុ ិ ោ ផ | ឈ ឺ ែ ឬ ទ ួ ូ ី ៅ ភ |
| 2 | ា ស ដ ថ ង ហ ្ ក ល | ាំ ៃ ឌ ធ អ ះ ញ គ ឡ |
| 3 | ឋ ខ ច វ ប ន ម ់ | ឍ ឃ ជ េះ ព ណ ំ ៉ |

Each unshifted key takes its shift counterpart at the same index as its
long-press sub-label, matching upstream's existing convention.

### Row widths

`KeyboardView.swift:122-131` treats `Key.width` as a percentage of 100 and
centres rows summing to less than 100; a row exceeding 100 overflows the
bounds. Row 3 grows from upstream's 7 character keys to 8, so its specials
narrow from `w: 15` to `w: 10`:

```
shift(10) + 8 × char(10) + delete(10) = 100
```

This is the only layout judgment call in the design. It must be checked
visually — a narrower shift and delete are easier to miss. If it reads badly in
the simulator, the fallback is to drop ់ to a long-press sub-label and restore
`w: 15`, matching what the Android `old_khmer_qwerty.xml` did.

### Unchanged

`khmerSymbol` and `khmerSymbolShift` stay as upstream has them — already Khmer
standard, and Romdoul does not meaningfully differ. The English QWERTY layouts
are untouched.

## 6. Rebranding

| Item | From | To |
|---|---|---|
| App bundle ID | `com.nexoft.khmerlang-keyboard` | `com.akkhara.keyboard` |
| Extension bundle ID | `com.nexoft.khmerlang-keyboard.Khmerlang` | `com.akkhara.keyboard.Akkhara` |
| Test bundle ID | `com.nexoft.khmerlang-keyboard.KhmerlangTests` | `com.akkhara.keyboard.AkkharaTests` |
| App group | `group.com.nexoft.khmerlang-keyboard` | `group.com.akkhara.keyboard` |
| Display name | ខ្មែរឡេង-Khmerlang | អក្ខរា-Akkhara |
| Xcode project / scheme | `Khmerlang-Keyboard-IOS` | `Akkhara` |
| Targets | `Khmerlang-Keyboard-IOS`, `Khmerlang`, `KhmerlangTests` | `Akkhara`, `AkkharaKeyboard`, `AkkharaTests` |

The app group identifier appears in **three** places that must change together:
`Khmerlang/SharedStore.swift:29`, `Khmerlang-Keyboard-IOS/Khmerlang-Keyboard-IOS.entitlements`,
and `Khmerlang/Khmerlang.entitlements`. If they diverge, the container app and
the keyboard extension silently stop sharing the custom dictionary — no crash,
no error, just an empty mapping list. This is the single most likely defect in
the rebrand and deserves a test.

Deployment target stays at iOS 16.0.

## 7. Licence compliance

The derivative is GPL-3.0. Required:

- Keep `LICENSE` unmodified.
- Keep upstream copyright headers in every retained source file.
- Add a `NOTICE` section to the README stating this is a modified fork of
  `khmerlang/Khmerlang-Keyboard-IOS`, summarising what changed, and linking
  upstream.
- Preserve upstream git history by building this repo's history on top of it
  rather than squashing.

Upstream's README notes GPLv3 §6/§7 are widely considered to be in tension with
App Store distribution terms. Upstream distributes on the App Store as sole
copyright holder, which is a position a third-party fork cannot take. **This
design does not resolve that**; App Store release is out of scope and must be
reconsidered before any public distribution.

The two `.ipa` files in the repository root are App Store binaries used for
analysis. They are excluded by `.gitignore` rather than committed.

## 8. Known tension

Upstream deliberately moved *away* from NiDA. Their current layout places
high-frequency marks (ំ េ ែ ា ់) on unshifted keys, which for a
"type as fast as possible" goal is plausibly an ergonomic win — NiDA's
arrangement derives from a physical PC keyboard, not from Khmer letter
frequency.

The counter-argument is judged stronger: NiDA is what Khmer typists already
know, and familiarity dominates theoretical optimality for typing speed. This
is presumably also why Romdoul chose it. Recorded here because if real typing
speed is ever measured, this is the variable to test, and making the layout a
user setting is a small change.

## 9. Testing

Engine logic is upstream's and already exercised by `KhmerlangTests/KeyboardLogicTests.swift`.
New tests cover only what this change introduces:

1. **Layout invariants** — every row in every page sums to ≤ 100; every
   unshifted alphabetic key has a shift counterpart at the same index.
2. **NiDA content** — the three unshifted rows and three shifted rows match the
   table in §5 exactly.
3. **App group consistency** — `SharedStore.appGroupID` matches the string in
   both entitlements files.

Then build and run in the simulator and type, because the layout is a visual
artifact and the 8-key row 3 cannot be verified by reading:

```bash
xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test
```

## 10. Risks

| Risk | Mitigation |
|---|---|
| Narrowed shift/delete keys in row 3 are easy to mis-tap | Verify visually in the simulator; fall back to 7 keys + long-press ់ |
| App group divergence silently breaks the custom dictionary | Test 3 above |
| Keyboard extension memory ceiling (~60 MB) with SQLite + two CoreML models | Unchanged from upstream, which ships this configuration; watch for jetsam in simulator logs |
| GPL-3.0 forecloses App Store distribution | Out of scope; flagged in §7 before any release decision |
| Upstream drift makes future merges painful | Changes confined to two layout literals plus identifiers, keeping the merge surface small |
