# Swipe Typing — Design

**Date:** 2026-09-13
**Status:** Approved
**Approach:** Template scoring (SHARK²-style) over a key-sequence lexicon. No ML.

---

## 1. Goal

Let users type a whole word with one continuous finger path, on both the Khmer
NiDA page and the English QWERTY page, decoded entirely on-device.

## 2. Background

### Why not a neural decoder

[FUTO Swipe](https://swipe.futo.tech/) is the strongest open system available:
a layout-agnostic encoder, a per-language ContextLM, and a per-layout decoder,
~2.5M parameters total. Only **English QWERTY has a trained decoder**; a new
language needs a crowdsourced swipe corpus (theirs was 1M swipes collected in
August 2024). No such corpus exists for Khmer and collecting one is out of
scope. The models also ship under the FUTO Model License and the inference
library under GPL.

### Why Khmer's "74 characters, 27 keys" problem is not a blocker

The obvious objection to swipe on Khmer is that a single path cannot reach
SHIFT-page characters (គ ព ណ ី ែ ូ …), which are common. But on the NiDA
layout **every character key is exactly `{main, sub}`**, so a path yields a
*key* sequence and the lexicon resolves which character was meant — T9
disambiguation, not machine learning.

Measured over the 22,588 Khmer unigrams in `khmerlang.sqlite`:

| Metric | Value |
| --- | --- |
| Words typeable on the alphabet pages | 82.4% (88.2% frequency-weighted) |
| Words with a **unique** key sequence | 88.5% |
| Worst-case collision on one key sequence | 5 words |
| Candidates per (firstKey, lastKey, length) bucket | 5.6 average, 94 worst |
| Median / p95 key-sequence length | 6 / 11 |

Ambiguity is small enough to ignore as a design risk.

### The layout gap found while measuring

Eight common Khmer characters are on **no page** of the current keyboard:

| Char | NiDA key | Char | NiDA key |
| --- | --- | --- | --- |
| ើ | `;` | ៍ | Shift+6 |
| ៀ | `[` | ័ | Shift+7 |
| ឿ | Shift+`[` | ៗ | Shift+2 |
| ៊ | `/` | ៈ | `'` layer |

Single cause: the fork narrowed NiDA's desktop rows (12/11/10 plus a number
row) to 10/9/8 to fit a phone, dropping the `[ ] ; ' /` keys and the
number-row shift layer. `ើ` alone appears in 1,093 lexicon words, which are
untypeable today. This is a pre-existing bug, not one swipe introduces.

Restoring them as a third character layer was measured:

| | Coverage | Unique key-seq | Worst collision |
| --- | --- | --- | --- |
| Current (2 chars/key) | 82.4% | 88.5% | 5 |
| +8 as a third layer | **96.5%** | **89.4%** | 5 |

Disambiguation *improves*, because the added words are mostly unambiguous.
Placement barely moves the numbers, so the characters can be placed
ergonomically (ើ near ល, ៀ/ឿ near ផ, ៊ near ់, following NiDA geography)
rather than by decoder math.

## 3. Scope

### In

- Swipe decoding on the Khmer `.normal` page and the English `.normal` page.
- Gesture promotion in `KeyButton`, preserving the existing vertical flick.
- Auto-insert of the top candidate, with alternates in the suggestion bar.
- A `SharedStore` toggle, off by default until decode accuracy is measured.
- A synthetic round-trip accuracy test that the ranking weights are tuned against.

### Out (explicitly deferred)

- **The third character layer** (§8). Separable: swipe ships at 82.4%
  coverage, the layer lifts it to 96.5% later without touching the decoder.
- Swipe on the symbol, symbolShift, and number pages. Words there are rare and
  the lexicon does not cover them.
- Swipe on the `.shift` page. Unnecessary by construction — SHIFT characters
  are reachable from the `.normal` page via key-sequence ambiguity.
- Any neural component, any new dependency, any model file.
- Roman-swipe→Khmer (swipe on QWERTY, decode romanised, run through
  `Roman2KhmerModel`). Two lossy stages compound: roman→Khmer is ~61% top-1
  even on cleanly typed input.

## 4. Components

| Unit | Home | Responsibility | Depends on |
| --- | --- | --- | --- |
| `SwipePath` | `AkkharaKit/` | Arc-length resampling; shape and location distance between two polylines | CoreGraphics |
| `SwipeLexicon` | `AkkharaKit/` | char→key map for a page; word→key-sequence index bucketed by (firstKey, lastKey, length) | injected `[(word, count)]` |
| `SwipeDecoder` | `AkkharaKit/` | prune → build templates → score → rank | the two above |
| `SwipeEngine` | `Khmerlang/` | Glue: feeds the dictionary's unigrams into `SwipeLexicon` on the background build thread | `KhmerlangDictionary`, `SwipeLexicon` |
| gesture plumbing | `KeyButton`, `KeyboardView` | promote a drag to a swipe, collect the path | — |

**Placement is forced by the test target.** `KhmerlangTests` synchronizes only
`KhmerlangTests/` and `AkkharaKit/` — the `Khmerlang/` extension sources are
not importable from tests, which is why the existing endpoint test in
`KeyboardLogicTests` reads `SpellCheckClient.swift` as *text* rather than
importing it. So every unit that needs real test coverage lives in
`AkkharaKit/`, and `SwipeLexicon` takes its words as an injected
`[(word: String, count: Int)]` sequence instead of owning a
`KhmerlangDictionary`. That keeps it testable without SQLite and confines the
untestable glue to `SwipeEngine`.

`AkkharaKit/` is a `PBXFileSystemSynchronizedRootGroup` belonging to all three
targets, so new files there need **no `project.pbxproj` edit** and are visible
to tests with no `import` statement — exactly how `KeyboardLayoutTests` already
reaches `KeyboardLayouts`.

`SwipeEngine` builds on the background thread that already builds the
corrector's BK-trees, reusing `KhmerlangCorrector.notifyWhenReady`; no new
scheduling is introduced.

### `SwipeLexicon` construction

Built per language from `KhmerlangDictionary.forEachUnigram(lang:)`:

1. Build `charToKey: [String: Int]` from the `.normal` grid of that language,
   including every key's `subLabel`. Matching is **longest-first**: `ាំ` and
   `េះ` are multi-scalar sub-labels and must not be split into their parts.
2. Map each word to its key sequence; **skip** any word containing a character
   absent from the map (this is what produces the 82.4% coverage figure).
3. Bucket entries by `(firstKey, lastKey, keySequenceLength)`.

For English there are no sub-labels, so key sequence equals character sequence
and the ambiguity map is degenerate. The same decoder runs unchanged.

## 5. Gesture arbitration

No `UIPanGestureRecognizer`. UIKit delivers an entire touch sequence to the
view that received `touchesBegan`, so the originating `KeyButton` already sees
the full path — it simply is not retaining it today. This avoids any conflict
with `KeyboardView.hitTest` and the retired-button machinery that keeps touches
alive across page switches.

One new delegate method on `KeyButtonDelegate`:

```swift
func keyButton(_ button: KeyButton, didSwipe path: [CGPoint])  // keyboard coordinates
```

**Promotion rule**, evaluated in `KeyButton.touchesMoved`:

> Promote to a swipe when the point leaves the start key's bounds **and**
> `!Key.isFlick(dx:dy:keyHeight:)`.

`Key.isFlick` already requires `abs(dy) > abs(dx)`, so a dominant-vertical drag
stays a flick and everything else exiting the key becomes a swipe. The flick
behaviour shipped in 22d6ada is preserved exactly.

On promotion the button cancels its long-press timer, hides its preview, and
stops tracking as a tap.

### Retracting the touch-down commit

Character keys without a `subLabel` commit on touch-**down**
(`KeyButton.swift:147`) — a deliberate latency fix, per that file's header
comment, for keys silently dropped when a touch was cancelled. Reverting it for
swipe's sake would regress ordinary typing.

Instead, promotion issues a single `deleteBackward()` to retract the character
already inserted. Taps keep their latency win; only the rare promoted drag pays
the retraction. This path is **English-only**: every Khmer character key has a
`subLabel` and so already commits on touch-up.

## 6. Data flow

```
KeyButton path
  → KeyboardView (supplies key centres for the live layout)
  → KeyboardViewController
  → suggestionQueue          (existing serial queue, existing generation guard)
  → SwipeDecoder.decode(...)
  → main thread: insert top candidate, alternates into the suggestion bar
```

Decoding runs behind the existing generation/cancellation machinery in
`scheduleSuggestions`, so a swipe superseded by newer input abandons
mid-pipeline like any other candidate lookup. Document context is captured on
the main thread before dispatch, because `textDocumentProxy` is main-thread-only.

The commit reuses `commit(suggestion:)`. A swipe appends a *new* word rather
than replacing the composing one, which is exactly the existing
`suggestionsAreNextWords == true` branch: it already inserts a zero-width space
before Khmer words and a trailing space after English ones.

## 7. Ranking

```
score = w₁·shapeDistance + w₂·locationDistance − w₃·log(count) − w₄·contextBonus
```

- `shapeDistance` — distance between the two polylines after scale and
  translation normalisation.
- `locationDistance` — distance between them in raw keyboard coordinates,
  un-normalised.
- `count` — the unigram frequency already in the `ngram` table.
- `contextBonus` — `log(1 + bigramCount)` from
  `KhmerlangDictionary.counts(for:lang:)` on the `(previousWord, candidate)`
  bigram, the same signal `KhmerlangCorrector` uses for correction ranking.
  Zero when the bigram is absent, so an unseen pairing is neutral rather than
  penalised.

`count` enters as `log(1 + count)` for the same reason: raw frequencies span
several orders of magnitude and would otherwise swamp both distance terms.

Both paths are resampled to 32 points before comparison.

**Pruning** admits the **4 key centres nearest each endpoint** of the path, so
a sloppy finger does not lose the word outright. Length is matched within ±1 to
absorb a key skimmed or missed. Nearest-by-distance is used rather than grid
adjacency because it needs no row/column topology and degrades gracefully
across the layout's variable key widths. 4 × 4 × 3 buckets takes the average
from 5.6 candidates to roughly 50 — still microseconds to score.

The four weights are tuned against the accuracy harness in §9, not fixed by
guesswork.

## 8. The third character layer — implemented 2026-09-18

Restoring the 18 characters that were on no page took coverage from 82.4% to
**99.3%** of the lexicon (100% frequency-weighted). Every Khmer character in
the shipped dictionary is now typeable, enforced by
`testEveryKhmerCharacterInTheLexiconIsTypeable`.

The obvious mechanism — horizontal flick — **collides with swipe promotion**
(§5) and was not used. Instead a key with `alternates` opens a popup on hold;
`SwipeLexicon` maps each alternate to its host key, so a character reached by
holding ផ is still swipeable by passing over ផ. Typing reachability and swipe
reachability stay independent, which is why the decoder needed no changes.

### Why not Apple's layout

Apple's own Khmer keyboard puts 12 keys per row on an iPhone and so has room
for ៀ ឪ ើ ់ ៊ as real keys. Copying it was considered and rejected: 12 keys
across 402pt is ~30pt each, and the user reports the native keyboard as slow
and error-prone to type on. Measured alternatives:

| | Key width | Words typeable |
| --- | --- | --- |
| Before | ~40pt | 82.4% |
| Apple-style 12 per row | ~30pt | 91.1% |
| Popups, keys unchanged | ~40pt | **99.3%** |

Popups beat Apple's own coverage while keeping the larger targets, so speed
and accuracy are not traded away for completeness.

### Placement

Hosts follow NiDA adjacency so muscle memory carries over — the dropped
`[`/`]` keys hang off ផ, `;` off ល, `\` off ឋ, and each key's own AltGr layer
stays on that key. The one deliberate exception is ៊, placed on ់ beside ៉:
the two register shifters belong together, which beats its positional home.

A popup's first item is its sub-label, and the popup flips at the right edge
rather than sliding, so item 0 always sits under the finger: holding and
releasing without moving still types the sub-label, exactly as before popups
existed. A touch that wanders off the popup commits nothing rather than the
nearest item.

Swipe accuracy did not regress — key sizes are unchanged, and the harness
reports top-1 89.0% / top-3 99.6% (a different sample than the 86.8% figure
above, since previously-unswipeable common words now qualify).

## 9. Testing

Plain XCTest in `KhmerlangTests/`, matching the existing suite's style.

- **`SwipePathTests`** — resampling invariants: exact output point count,
  endpoints preserved, uniform arc-length spacing, degenerate inputs (one
  point, zero-length path) do not crash.
- **`SwipeLexiconTests`** — `charToKey` longest-match (`ាំ` and `េះ` map to one
  key each and are never split); words containing unmapped characters are
  excluded; bucket keys are computed as specified.
- **`SwipeDecoderTests`** — the load-bearing test. A **synthetic round-trip**:
  for a sample of frequent words, generate the ideal path from key centres, add
  Gaussian jitter of a fixed seed at several amplitudes expressed as a fraction
  of key width (0.1, 0.25, 0.4), and assert the word returns at top-1 and
  top-3. Seeding keeps the test deterministic; the amplitude sweep is what
  makes the result a curve rather than a single number. This yields
  an actual accuracy number, so §7's weights are tuned against evidence, and it
  fails loudly if geometry or ranking regresses.

## 10. Settings

A `SharedStore.swipeEnabled` flag with a toggle in the container app, following
the existing settings pattern. It must be added to **both** copies of the file
— `Khmerlang/SharedStore.swift` and `Khmerlang-Keyboard-IOS/SharedStore.swift`
— which that file's own header note requires be kept in sync, since each
target's synchronized folder needs its own copy. **Off by default** until the §9 harness produces
an accuracy number that justifies flipping it — the gesture changes how every
drag on the keyboard behaves, and shipping it on by default before it is
measured would be a regression risk for ordinary typing.

## 11. Measured outcome

Implemented 2026-09-13. `testAccuracyOverTheShippedKhmerLexicon` decodes a
500-word frequency-weighted sample of the real 18,611-word swipeable lexicon,
on the real NiDA geometry, with seeded jitter at 0.25 of key width:

| key-sequence length | n | top-1 | top-3 |
| --- | --- | --- | --- |
| 2 | 41 | 73.2% | 95.1% |
| 3 | 92 | 75.0% | 97.8% |
| 4 | 71 | 88.7% | 97.2% |
| 5 | 123 | 91.1% | 99.2% |
| 6 | 95 | 90.5% | 98.9% |
| 7 | 25 | 88.0% | 96.0% |
| 8 | 28 | 96.4% | 100% |
| 9+ | 25 | 100% | 100% |
| **overall** | **500** | **86.8%** | **98.2%** |

Tuned weights: `shape 0.5, location 2.0, frequency 0.05, context 0.15`,
up from an untuned `1.0 / 1.0 / 0.3 / 0.5` that scored 45.2% / 73.0%.

### The §11 long-word risk was wrong, in direction

This spec predicted that long Khmer words would decode worst, because p95
key-sequence length is 11 and template scoring degrades on long paths. The
measurement says the **opposite**: accuracy rises monotonically with length,
and the hard case is two- and three-key words at 73-75% top-1.

In hindsight it is obvious. A long path is a distinctive shape that few words
share; a two-key path is a short stroke between two points, and many words
share those endpoints. The prediction confused path *length* with path
*ambiguity*.

Nothing in the design needed to change — the fix was weight tuning, not
architecture — but the bucketing that exposed it was worth building.

### What the tuning revealed

- **`location` was underweighted and `frequency` overweighted** by roughly an
  order of magnitude each. A high frequency weight returns common words
  confidently for paths that did not trace them, which is the failure users
  notice most. This alone accounts for most of the 45% → 87% gain.
- **`shape` matters far less than expected** once location dominates: 0.25 and
  1.0 differ by two words in 500. It stays non-zero because removing it
  entirely costs 60 points of top-1.
- **`context` is unmeasured.** The harness has no preceding word, so its
  bigram lookup always returns 0. Set to 3x `frequency` by reasoning, not
  measurement — enough to matter, short of overriding geometry.

### Defect found by manual verification

A swipe whose finger dwells on the first key past the 0.35s long-press delay
typed the sub-label and lost the entire gesture — a wrong character, silently.
People rest a finger before gliding, so this was not an edge case. Promotion
now survives a fired long-press and retracts what it inserted. That in turn
exposed a second bug: retraction was a single `deleteBackward()`, but a
sub-label can be two scalars (ាំ, េះ), so it now goes through `TextReplacer`
with an explicit scalar count.

Neither was reachable from the unit tests — `KeyButton` lives in `Khmerlang/`,
outside the test target — which is worth remembering as the limit of §9's
coverage.

## 12. Remaining risks

- **The 86.8% is synthetic.** Seeded Gaussian jitter is not a human finger:
  real paths have correlated noise, overshoot, and curvature that this model
  does not reproduce. The number justifies confidence in the *algorithm*, not
  a claim about real-world accuracy. **`SharedStore.swipeEnabled` therefore
  stays off by default** pending real-use feedback; flipping it is a product
  decision, not one the harness can make.
- **Two-key words at 73.2% top-1** are the weak spot. Mitigated by 95.1%
  top-3 and one-tap correction from the bar, and by these being the cheapest
  words to type by tapping anyway.
- **The 17.6% of words swipe cannot reach** stay tap-only, and users will not
  know which. §8 reduces this to 3.5%.
- **Gesture arbitration has no automated coverage.** `Key.shouldPromoteToSwipe`
  is unit-tested, but the `touchesMoved` ordering around it is not, because
  `KeyButton` is outside the test target. Both defects above lived in that gap.
