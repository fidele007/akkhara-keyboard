# Android dictation accuracy investigation — 2026-10-29

The `មែឃ` recognition error comes from the model, not Android's WAV reader,
text insertion, or ONNX int8 quantization. The damaged ending in the original
8-second debug fixture also has a separate cause: that fixture truncates speech.
No production transcription behavior was changed during this investigation.

## Evidence

- The fixture's PCM decoded with Python's WAV reader equals Android's existing
  PCM16 conversion sample for sample (128,000 samples at 16 kHz).
- Running the shipped ONNX model on the Mac reproduces `មែឃ` and `ឆាត`.
  Repeating the same inference gives identical text.
- Running the original float32 `hf/omni-khm.safetensors` through `OmniCTC`
  with the matching config/vocabulary gives the same text as int8 on the full
  fixture and its two four-second halves. This isolates these particular
  recognition errors from quantization. It does not establish numerical parity
  for every recording or platform.
- Full source clip `own_voice3/11.wav` (4.32 seconds):
  - Reference: `កុំភ្លេចយកឆ័ត្រ ព្រោះមេឃហាក់ដូចជាចង់ភ្លៀង។`
  - Android-style decoding: `កុំភ្លេចយកឆាត ព្រោះមែឃហាក់ដូចជាចង់ភ្លៀង។`
  - Unrestricted decoding emits Latin `Cht` in place of `ឆ័ត្រ`.
- At the relevant ONNX frame (104 in the combined fixture), `មែ` has logit
  10.50 and `មេ` 9.77. The decoder selects the higher-scoring model token;
  it is not confusing the two vowel characters when displaying/inserting them.
- The fixture contains source clip 11 starting at 0 and source clip 14 starting
  at 5.195 seconds (exact PCM matches over the overlap). Clip 14 lasts 3.84
  seconds, but the fixture ends at 8.0 seconds, dropping its final 1.035 seconds.
- Full source clip `14.wav` correctly decodes to:
  `តើបងនៅទំនេរទេ ខ្ញុំចង់សួរបងរឿងមួយ។`
  This was also verified through the Android emulator’s mic → ✓ insertion flow.
  The original eight-second fixture was restored afterward.

## Complete-recording benchmark

ONNX CPU on the Mac, four inference threads, the shipped model and vocabulary,
50 complete `own_voice3` clips, 1,744 reference characters after removing
punctuation, whitespace and zero-width separators. Corpus character error rate
uses total edit distance divided by total reference characters.

| Decoder | Character error rate |
| --- | ---: |
| Current Android Khmer-only CTC greedy | 7.17% (125 edits) |
| Unrestricted CTC greedy | 7.57% (132 edits) |

Keep the current Khmer-only filter. Removing it does not fix the vowel and
introduces Latin substitutions. These results cover one speaker's local corpus;
they do not establish real-microphone quality or generalization to other speakers.

## Reproduce

From the repository root, using the existing akkhara-asr environment:

```sh
ASR=../akkhara-asr
"$ASR/build/khmer_asr/coreml-venv/bin/python" android/tools/check-dictation.py \
  "$ASR/build/khmer_asr/onnx/omni-khm-onnx-int8" \
  --wav /tmp/dictation-test.wav \
  --corpus "$HOME/Sync/Projects/Akkhara Keyboard/gboard_manual/own_voice3"
```

The script needs NumPy and ONNX Runtime and prints per-clip JSON followed by
aggregate scores. It mirrors the app's 30-second chunks, half-second minimum,
CTC repeat/blank handling, and Khmer-only token filter. The original model
comparison used `tools/khmer_asr/omni_ctc.py` at akkhara-asr commit `40b1fe3`,
with `hf/omni-khm-config.json` and `hf/omni-khm.safetensors`; its vocabulary
matches the ONNX vocabulary. The shipped archive checksum remains documented
in `HANDOFF.md`.

## Next accuracy work

Evaluate an improved checkpoint or a decoder with language context against both
these complete recordings and a separate held-out corpus before replacing the
model. A hardcoded vowel/word replacement would hide this example without
establishing a general accuracy improvement. Use full recordings for device
accuracy checks; the original truncated fixture remains useful only for testing
panel/insertion mechanics.

## Replacement comparison completed

See [MODEL_COMPARISON.md](MODEL_COMPARISON.md): fresh `omni1` evaluation regresses
on the 50 complete recordings and offers no gain on 100 separate FLEURS
sentences. Broader cached candidates also show tradeoffs. Keep the current model.
