# Typing-speed work: progress log

Handoff file for whoever continues this work. Goal: help users type Khmer
words as fast as possible. Commit to `main` after each feature is implemented
and tested (no feature branches, don't push unless asked). Diverging from
upstream Khmerlang is fine; list each divergence in `NOTICE`.

Test command:

```bash
xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17e' test
```

The test target compiles `AkkharaKit/` + `AkkharaKeyboardTests/` only, not
`AkkharaKeyboardExtension/`. Put logic that needs tests in `AkkharaKit`.

## Plan (in commit order)

| # | Feature | Status |
|---|---------|--------|
| 0 | Stop inserting ZWSP between Khmer words; backspace removes a stray ZWSP together with the character before it | done |
| 4 | Keystroke benchmark: replay a Khmer text through completion + next-word prediction, report keystrokes per character | done |
| 3 | Next-word predictions at the start of a sentence (dictionary `<s> X` bigrams, filtered to the keyboard's language) | done (pays off with #1) |
| 2 | One-gesture subscript consonants (្ + consonant) | done |
| 1 | Learn from the user's typing: personal word and word-pair counts merged into dictionary ranking | todo |
| 5a | Suggestion bar: best candidates in the visible slots | todo |
| 5b | Verify tapping a prediction chains into the next prediction (after ZWSP removal) | todo |

## Notes and decisions

- ZWSP: *reading* it stays (text from other keyboards contains it); only
  insertion is removed. See `commit(suggestion:)` in
  `AkkharaKeyboardExtension/KeyboardViewController.swift`.

## Log

(newest last)

- Step 0 done: `commit(suggestion:)` inserts no ZWSP; backspace deletes a
  trailing ZWSP plus the character before it. NOTICE updated. Tapped
  predictions now chain via the segmenter (the run is re-split to find the
  committed word) instead of the ZWSP boundary.
- Step #4 done: `AkkharaKeyboardTests/TypingBenchmarkTests.swift` +
  `TypingBenchmarkText.txt` (30 original everyday sentences, pre-split into
  the dictionary's word units). `AkkharaDictionary` moved to `AkkharaKit/`
  (init takes an optional path) so tests can open the real database.
  Numbers print as `TypingBenchmark <name>: ...` in the test log.
  **Baseline: 656 gestures vs 954 without the bar, 31.2% saved.**
  The model's bar is ideal (top-3 prefix completions + next-word
  predictions); the real bar interleaves corrections into those slots.
- Step #3 done: `AkkharaDictionary.nextWords` takes an optional `lang`;
  `computeSuggestions` shows Khmer sentence openers on the Khmer keyboard
  (English left out: openers would need capitalising). `viewWillAppear`
  now refreshes the bar so an empty field shows them. Benchmark: **no gain
  (656 → 656)**: the dictionary's `<s>` openers are news clause starters
  (និង, ដែល, ដោយ), not chat openers (ខ្ញុំ, សូម, តើ). Expected to pay off
  once #1 learns the user's own `<s> X` pairs; re-measure then.
- Step #2 done: a downward flick on a consonant key types ្ + consonant
  (`Key.flickText(downward:subscripts:)` in `AkkharaKit/KeyboardModels.swift`);
  upward keeps the SHIFT character. Setting `SharedStore.subscriptFlickEnabled`
  (default on), toggle "Flick down for subscripts" in the container app's
  Khmer keyboard section (km translation added). `didLongPress` delegate
  method removed: flick and long-press both go through `didSelect`.
  Benchmark: **656 → 630 gestures** (without bar 954 → 882).
  Not yet tried on a device/simulator keyboard: only unit-tested.
