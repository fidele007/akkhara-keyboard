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
| 1 | Learn from the user's typing: personal word and word-pair counts merged into dictionary ranking | done |
| 5a | Suggestion bar: best candidates in the visible slots (context-ranked completions) | done |
| 5b | Verify tapping a prediction chains into the next prediction (after ZWSP removal) | done in code; live check pending |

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
- Step #1 done: `AkkharaKit/PersonalNgrams.swift` (thread-safe counts keyed
  like the dictionary, pruned to the top half past 20k entries, keeping the
  keys just learned). `AkkharaDictionary.personal` blends it into
  `completions` and `nextWords` (`blend`: one learned use = half the top
  dictionary candidate in that list) and into `counts(for:)` (fixed
  `learnedWeight` per order, Khmer only), so the corrector, roman ranker
  and swipe see it too. Extension: `AkkharaCorrector` loads/saves
  `learned-words.json` in the extension's own Application Support (no Full
  Access needed), saves every 10 learns and on `viewWillDisappear`, clears
  when `SharedStore.learnedWordsResetCount` changes. Controller learns
  (a) Khmer picks in `commit(suggestion:)` via `learnPick`, and (b) when a
  space/return/punctuation ends a Khmer run (`learnFinishedRun`: dictionary
  segments of the run, minus words already learned as picks, skipping
  unknown chunks). Fields with autocorrection off learn nothing. App:
  "Learn from my typing" toggle + "Forget learned words" (confirmation);
  privacy policy (md, html, in-app) updated; km translations added.
  Benchmark: **630 → 619 as-you-type; returning user 309 (65% saved)**;
  learned openers now help (619 vs 627 without #3).
  Not yet tried in a live keyboard; only unit/benchmark-tested.
- Step #5a done: prefix completions were ranked by global frequency and
  ignored the preceding words, while the bar's visible slots while typing
  are completion, correction, completion. Reordering wouldn't change how
  many completions are visible, so instead `AkkharaDictionary.completions`
  now takes `prevOne`/`prevTwo` and ranks in tiers (after both words, after
  the last word, then frequency), each blended with learned counts;
  `nextWords` is the same query without a prefix (`ranked(...)`).
  `SuggestionProvider` passes the context. Baseline moved 656 → 649: the
  shared query drops the typed word itself after fetching instead of
  inside the SQL limit. Benchmark with everything: **613 → 572 gestures
  (35.1% saved)**; returning user 289 (67.2%); with 2 completion slots
  (≈ the real bar) 646 → 604.
- Step #5b: traced the chain. After a Khmer pick, `commit(suggestion:)`
  schedules next-word predictions (so taps do chain), but it found the
  just-committed word by re-segmenting the joined run, a guess once ZWSP
  was gone. Now `pickContext()` reads the two preceding words before the
  text changes and the follow-up predictions use `nextWords(prevOne:
  context.two, prevTwo: pick)` exactly; the same context feeds
  `learnPick`. **Live check still pending:** the iPhone 17e simulator only
  has the EN/FR system keyboards; enabling Akkhara means changing
  Settings › General › Keyboard, which the user must do. Then in the app's
  try-out field: tap a prediction and confirm the bar refills with
  predictions; flick a consonant down (expect ្ + consonant) and up (SHIFT
  char); an empty field on the Khmer layout should show openers; after
  typing a word 3× it should lead the bar.
- Another session committed `d7d4b32` (។ key's SHIFT alternate) in
  parallel with this work; unrelated to it.

## Possible follow-ups

- Model the real bar in the benchmark (corrections interleaved), which
  needs the Khmer correction ranking (`AkkharaCorrector.correctBy`) moved
  into `AkkharaKit`.
- Learned words aren't added to the segmenter or BK-tree; only dictionary
  and custom-mapping words can be segmented, so a learned word outside
  both can't be split out of a run (rare: learning skips unknown chunks).
- `PersonalNgrams` has no recency decay; prune keeps the most-used half.
- `AkkharaDictionary.learnedWeight` (fixed per n-gram order) is a guess;
  tune if learned words over- or under-rank in corrections.
