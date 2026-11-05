# Experimental dictation review suggestions

Available in the iOS and Android **keyboard review**, off by default. Open the
app's dictation page and enable **Experimental dictation suggestions**. Finish
dictating, tap an underlined word, and tap a proposed alternative to accept it.
**Undo** restores the last accepted replacement and its original highlights;
repeat it to step back through accepted choices. **Insert** commits the draft.
Cancelling discards it. Suggestions never replace text automatically.

The original transcript remains the draft until a choice is tapped. Undo also
restores iOS phrase boundaries and correction markers, so a reverted correction
does not count as an accepted edit for optional donation. Android determines
donations from the final edited text as before. Donation remains a separate opt-in.
The host app's standalone record/edit/copy screen keeps its existing workflow;
the setting describes suggestions in the keyboard review specifically.

## Implementation

- `DictationReviewBeam` is one shared Swift CTC decoder for both platforms.
  With the option enabled, Omnilingual adds up to 17 audio-supported candidates
  and token peak probabilities for each phrase, keeping greedy text unchanged.
  Android passes float logits directly through JNI, avoiding large JSON matrices.
- `Transcript` preserves phrase evidence through live commits and shifts UTF-16
  offsets when phrases join. iOS transfers the bounded evidence with the existing
  App Group result. Edited host transcripts discard stale evidence.
- The keyboard segments the original words, scores candidate sentences with the
  bundled Khmer neural model, and applies the frozen combined gate from
  [the experiment](android/NEURAL_CONFIDENCE_DECODER.md). Every edited word must
  have peak confidence at most 0.558265; at most two characters may change;
  digit strings and confident word spans are protected; acoustic loss is bounded.
  The combined-score winner must lead the original LM score by eight and every
  distinct eligible replacement by two. A distinct rival is required.
- Accepted candidates become highlighted review choices, alongside the existing
  review behavior. Overlapping ordinary guesses are replaced by the gated choice;
  unfiltered completions are not added to that experimental choice.
- Unknown spans explicitly use reserved LM token ID 2, matching the experiment.
  The vocabulary also has a second literal `<unk>` entry; generic lookup would
  use that other ID and change the scores. Experimental sentence segmentation
  also reads full phrases rather than the typing engine’s 48-scalar window.
  Existing typing scoring is unchanged.
- Review edits are applied to explicit UTF-16 units. This preserves a Khmer base
  consonant when only its vowel mark changes, including on Android corelibs
  Foundation.
- iOS waits for dictionary readiness before deciding whether a finished phrase
  needs review. Cancelling clears the pending draft. If initialization takes more
  than 30 seconds, an editable review is shown instead of silently skipping it.

No audio leaves the device for this feature. There are no new models, downloads,
microphone permissions, automatic replacements, or training jobs. Evidence is
generated only while opted in. The extra candidate search supports Omnilingual
phrases up to 30 seconds; normal live phrase commits cap at 25 seconds. Missing
models, invalid/stale evidence or failed scoring contribute no experimental
suggestions, leaving ordinary dictation review available. Whisper keeps its
existing review behavior.

## Verification

- Shared Swift gate decisions match all **250** saved Python recording cases.
- Shared CTC candidate texts and exact acoustic scores match three real cached
  recordings, including the sky/umbrella and casual-chat examples.
- iOS unit tests cover CTC alignment sums, repeat/blank behavior, cancellation,
  word locks, rival margins, insertion boundaries, supplementary Unicode offsets,
  malformed evidence, default-off settings and one-shot evidence delivery.
- Core ML tests check batched sentence scores against individual readings,
  sentence resets and reserved unknown-token handling.
- iOS UI tests exercise explicit acceptance, Undo, restored original text and
  highlights, and final insertion. Captured screenshots verify the controls.
- Android JVM tests exercise review and live phrase behavior, default-off settings,
  shifted evidence offsets, two-step Undo and no insertion before confirmation.
- The Android emulator check exercises the actual JNI CTC decoder, shipped native
  Khmer LM, setting gate, suggestion-only behavior, Undo and light/dark review.

Focused test commands (from the repository root):

```sh
xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=KBTest-17' \
  -only-testing:AkkharaKeyboardTests/DictationReviewGateTests \
  -only-testing:AkkharaKeyboardTests/LiveDictationTests \
  -only-testing:AkkharaKeyboardUITests/DictationKeyboardUITests/testReviewCanUndoCorrectionBeforeInsertion test
```

On Android, build the shared library with `android/build-core.sh`, then run
`testDebugUnitTest` for `DictationReviewTest` and `PhraseSessionTest`. Robolectric
API 36 requires Java 21; Android Studio's bundled JBR satisfies that requirement.
`ExperimentalDictationReviewTest` exercises the native bridge on an emulator with
the existing `tools/unshrunk-tests.gradle` init script. When the Mac is locked,
run the emulator headlessly with software rendering for reliable device access.

This is experimental review assistance. The repeatedly evaluated recording sets
are not fresh speaker-disjoint acceptance data. Strong neural margins still made
some wrong proposals; the option therefore remains off by default, with each
change requiring a tap. Physical-device latency and fresh-speaker accuracy remain
to be measured before considering automatic correction.
