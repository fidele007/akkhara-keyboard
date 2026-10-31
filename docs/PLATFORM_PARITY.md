# Platform parity

Scope: port the gaps identified in the 2026-10-31 source comparison, validating each feature before proceeding. Preserve the existing platform-specific microphone and keyboard lifecycle.

- [x] Character-based, reversible backspace dragging on both platforms.
- [x] Android voice-model update check and install action.
- [x] Standalone Android dictation: record, edit, copy.
- [x] Android pause-aware dictation and silence suppression.
- [x] Android confidence marks and word alternatives in dictation review.
- [x] Android ML Khmer segmentation.
- [x] Android system spelling and personal dictionary integration (user dictionary, spell checker and opt-in contact names).
- [x] Android opt-in dictation contributions, matching iOS's explicit consent.
- [x] Android diagnostics: corrections, timings, dictation and swipe logs.

Verification records will be added per milestone. Builds and simulator/emulator checks use local debug builds; no publishing or uploads of user content are part of validation.

## Character drag deletion

- Shared Swift character-boundary tests: 16 TypingRules tests passed on iPhone 17 / iOS 26.5.
- iOS UI: real key taps followed by two three-character drags passed.
- Android: gesture unit test passed; Pixel 7 Pro API 34 real IME test passed, including left/right restoration, family emoji, and Khmer combining sequences.
- A tap commits on release; holding for 400 ms starts repeat. Drag steps are 12 pt/dp. Existing ordinary backspace remains available for precise mark deletion.

## Voice-model updates

- Version/artifact comparison and metadata unit test passed.
- API 34 emulator: actual update button, resumed 379 MB download, SHA-256 verification, installation and version metadata passed (7.3 seconds on final resumed run).
- Earlier windowed emulator runs stalled. Headless AVD with 2 GB RAM, two cores, SwiftShader and screen kept awake resolved validation startup/download stalls.

## Standalone dictation

- API 34 emulator, real ONNX model, own_voice3/14.wav through the app's Dictation page: record, finish, editable transcript, edit, copy (clipboard verified). Screenshot `artifacts/platform-parity/standalone-dictation.png`.
- The model renders រឿង as រឹង on this clip; the test checks the start, middle and end instead of the exact sentence.

## Pause-aware live dictation

- `PhraseSession` (testable, no Android deps) ports iOS's LiveDictationSession: previews decode only the phrase being spoken, a pause (0.6 s) commits it, silence is never decoded. Used by both the Dictation page and the keyboard's mic panel.
- `SpeechPauses` is an energy detector, not Silero (none bundled on Android); a loud steady background reads as speech.
- Verified: 4 JVM tests; emulator with the real model: clip + 1.5 s silence + clip yields both phrases in order. The keyboard mic panel compiles on the shared session but has no emulator test yet.

## Confidence marks and alternatives

- The ONNX decode now returns `Transcript` (text plus characters under 0.5 probability, as iOS). New engine op `doubtful` runs the shared `AkkharaCorrector.doubtfulWords` plus the bar's own suggestions; `DictationReview` underlines those words in amber and a tap offers them as chips that replace the word.
- Verified: JVM tests (transcript offsets, underline, tap-to-replace); emulator `DoubtfulWordsEmulatorTest` on the native engine: ជូនកើល is doubted and ជួនកាល offered, an unsure character in a real word is flagged, clean text has no doubts.
- Keyboard mic panel end to end (`KeyboardDictationEmulatorTest`, real IME and model): mic, Done, review shows the transcript with the model's រឹង underlined, tapping it offers chips including រឿង, Insert puts the text in the host field. Screenshots `artifacts/platform-parity/keyboard-dictation-*.png`.
- iOS also lets you tap any word for suggestions; Android only offers them for underlined words.

## ML Khmer segmentation

- `tools/export_wordseg_for_android.py` reads the weights out of the shipped `WordSegModel.mlmodelc` (no TensorFlow needed) into `android/app/src/main/assets/WordSegModel.akws` (956 KB); its numpy copy of the network matches Core ML to 8e-7.
- `android/core/.../WordSegNet.swift` replaces the nil stand-in `MLWordSegmenter`: the same BiLSTM in plain Swift over the full 328 padded positions, so `KhmerSegmenter` now prefers it on Android as on iOS.
- Verified: `WordSegmentationEmulatorTest` cuts 5 runs (one 162 characters) into exactly Core ML's words; the doubtful-words test still passes with it. About 40 ms per uncached run on the slow headless emulator (iOS: 13 ms); ponytail: layer 1's input projection could be cached per character if a phone feels it.
- The character table is copied from `MLWordSegmenter.swift`; change both together.

## System spelling and personal dictionary

- `SystemLexicon` reads Android's user dictionary (a keyboard may read it without a permission) and sends it to the engine's new `lexicon` op, which fills the real `UILexicon` that `SuggestionProvider` already uses: a word with a shortcut types as the shortcut and offers the word, a plain word is a name to offer. Refreshed each time a field opens.
- `SystemSpellChecker` asks the system checker (Gboard's on the emulator) about a misspelt English word after the engine answers, and appends up to 3 single-word guesses (Gboard also returns phrases like "recipe vegan"; those are dropped). Never in password/private fields. English only, as no Khmer checker exists.
- Verified on the emulator (`SystemLexiconEmulatorTest`): a shortcut and a name from the lexicon reach the engine's bar and clear again; the app reads a user-dictionary word it inserted; the checker turns accomodate into accommodate. The bar's 3 visible slots mean the extra guesses only show when the engine offers fewer; not asserted end to end because the bar draws its words without accessibility text.
- Contact names: off by default. Settings > Typing > "Contact names" asks Android for READ_CONTACTS when switched on (denying leaves it off; revoking the permission in system settings turns it off next time the app opens). With both, `SystemLexicon.contactNames` adds each first and last name to the lexicon. Names stay in the keyboard's process. Verified on the emulator: toggle off by default, prompt shown, Don't allow keeps it off, Allow turns it on; `contactNamesAreReadOnlyWhenAllowedAndOptedIn` reads a test contact only with the flag and permission. New Khmer strings added (review with a Khmer reader).

## Opt-in dictation contributions

- `DictationDonation.kt` ports iOS's: off by default, hidden unless the build has `android/app/src/main/assets/DonationKey.txt` (gitignored, never printed, kept out of the unpacked engine files). The Dictation page shows "Help improve dictation" with the same consent text as iOS and the deletion code (first 8 characters of a random speaker id).
- The keyboard's session keeps each phrase's audio and text only while donation is on. At Insert, a phrase whose text came out changed in the review (up to a third of its characters; a rewrite is ignored) is saved as WAV plus corrected text and uploaded to the same Worker route with the same headers and `akkhara-app-1` consent. Phrases the model got right and cancelled dictations are never sent. A 2xx–4xx answer drops the clip, a 5xx or no answer keeps it for the next time the keyboard opens, and turning the setting off deletes the queue.
- Difference from iOS: only fixes made in the review count, not edits typed later in the host app.
- Verified without any network (a stand-in transport): `DictationDonationEmulatorTest` (hidden without a key, only the corrected phrase sent with the right key/meta/duration, 5xx kept then dropped when off), a JVM test of the edit matching, and the real keyboard end to end (`aPhraseFixedInTheReviewIsDonated`: dictate, change រឹង to រឿង, Insert, one upload with the fixed text). The toggle rendered with a throwaway key, since removed. No real recording or key was used; nothing was uploaded.

## Diagnostics

- Settings > About > Developer (as iOS's Developer page): "Record corrections" and "Record timing" (both off by default), a dictation log and a swipe log, each with export (the system's save dialog) and delete. Everything stays in the app's `filesDir/diagnostics` until exported.
- Corrections use the shared `TypingLog` in the engine: the `autocorrect` and `pick` ops (and a `logCorrection` op for as-you-type fixes) write applied, undone, declined and picked events in iOS's JSON-lines format, so `tools/khmer_ngrams/import_typing_log.py` reads them. The keyboard sends `log` only for a field it would correct anyway (never a password, address or number). Timing uses the shared `TimingLog` through a `timing` op.
- The dictation trace has times and counts only (listening, decode seconds and ms, unsure and doubtful counts, inserted length), never the words; the swipe log has point counts, decode time and candidate count, never the word. Kept to the newest 200 swipes / 200 KB.
- Verified: `DiagnosticsEmulatorTest` (events written only when asked, exact fields and ISO time, unchanged corrections skipped, declined via pick, timing only while on, trace caps) and the keyboard dictation test checks the trace tells the whole story without any of the spoken text. Not tested: recording through real key taps in the IME (the hooks pass the same requests the engine tests use). The Android privacy page is a web page that I did not change; it should mention "Record corrections" as the iOS one does.
