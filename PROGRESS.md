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
| 3 | Next-word predictions at the start of a sentence (dictionary `<s> X` bigrams, filtered to the keyboard's language) | todo |
| 2 | One-gesture subscript consonants (្ + consonant) | todo |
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
