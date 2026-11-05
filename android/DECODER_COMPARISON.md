# Offline dictation decoder comparison — 2026-11-01

The existing Khmer neural model helps select better speech hypotheses, but this
experiment does not establish that automatic correction is ready to ship.
No application code, model assets, downloads, or installed builds were changed.

Follow-up: [conservative calibration](DECODER_CALIBRATION.md) evaluated 200
separate conversational recordings. No tested gate met the preset criteria;
automatic integration remains deferred and fresh-speaker validation is pending.

## Method

`tools/compare-decoders.py` runs the shipped ONNX int8 recognizer with the same
Khmer-only filter, 16 kHz complete recordings, 30-second chunking, four CPU
threads, and character scoring as `MODEL_COMPARISON.md`. It evaluates:

- Existing greedy decoding.
- CTC prefix beam search, width 16, top 12 allowed tokens per frame plus blank.
- The same candidates rescored with the **shipped** KhmerWordLSTM Core ML
  package, CPU only, using the existing Python training-text segmenter.

Blank and nonblank paths are tracked separately. Search is approximate because
of pruning; every surviving candidate receives an exact CTC forward probability.
Greedy is also included as a candidate. Distinct token sequences producing the
same whitespace-normalized text have their acoustic probabilities summed.
The language model scores all words in each sentence, so a changed word also
affects how well subsequent words fit. It restarts at sentence boundaries and
uses the dictionary's existing spelling normalization and unknown-token mapping.
This is full-sentence offline scoring, not the keyboard's bounded lookback rule.

The combined score is:

```text
CTC log probability + weight × summed LM log probability
                    − 0.5 × character edits from the greedy transcript
```

Weights 0.1, 0.3 and 1.0, the edit penalty, and search limits were fixed before
the run. All three results are reported; there is no parameter search against
references. References are used only for scoring and the explicitly labeled
oracle diagnostic, never to generate or rank hypotheses.

The test sets are the same 50 `own_voice3` messages and 100 unique FLEURS
sentences selected by SHA-256 with seed `20261029` in the previous comparison.
FLEURS references overlapping the local ASR training manifest are excluded.
This does not establish upstream ASR or language-model training independence.
The personal set has one speaker and does not establish accent generalization.

## Results

Results and per-recording candidates are in
`evaluation/decoder-comparison-2026-11-01.json`.

| Decoder | Personal messages, 50 clips | FLEURS, 100 clips |
| --- | ---: | ---: |
| Greedy | 7.17% (125 edits) | 11.47% (1,540 edits) |
| Beam, acoustic only | 7.17% (125) | 11.47% (1,540) |
| Beam + LM, weight 0.1 | 7.05% (123) | 11.37% (1,527) |
| Beam + LM, weight 0.3 | **6.42% (112)** | **11.24% (1,509)** |
| Beam + LM, weight 1.0 | 6.82% (119) | **11.24% (1,509)** |
| Oracle diagnostic, not deployable | 4.13% (72) | 10.41% (1,398) |

Reference totals are 1,744 and 13,428 characters. Greedy edit totals exactly
reproduce the earlier benchmark. Weight 0.3 improves 35 FLEURS clips and worsens
18, damaging none of its previously correct clips; weight 1.0 damages one.
Beam search alone changes a few FLEURS phrases but has no aggregate gain.
Weight 0.3 is the most promising of these three fixed settings, not a validated
production parameter. These sets should now be treated as development evidence
for future decoder changes, with fresh recordings reserved for acceptance.

On the personal messages, weight 0.3 reduces edits from 125 to 112 (10.4%
relative), improving 12 clips and worsening 5. One of the 16 previously correct
clips becomes incorrect: clip 26 changes `ឆាត` (chat) to `ឆាប់`. This is a
concrete reason to add conversational text and calibrate a stricter acceptance
rule on separate development recordings before automatic correction is shipped.
An aggregate gain alone does not make every individual replacement trustworthy.

In clip 11, context selects `មេឃ` instead of `មែឃ`, but the selected umbrella
word is still wrong. Even the best candidate in this search has one character
error. Increasing context strength cannot choose a spelling absent from the
candidate list; that calls for richer acoustic/phonetic candidate generation or
speech-model adaptation.

The oracle is the lowest character error among retained candidates **using the
reference**. It measures candidate coverage, not an available decoder, and is
not a general lower bound on recognition error. It also shows how much room
remains for better ranking within this particular candidate list.

Character scoring deliberately matches the prior strict benchmark: punctuation
and spaces are ignored, but accepted spelling variants are not folded. Some
reported regressions are spelling-variant changes rather than meaning changes
(for example, `ចាប់ផ្តើម` → `ចាប់ផ្ដើម` in personal clip 42).

## Reproduce and verify

From the repository root, with the existing sibling ASR environment and data:

```sh
../akkhara-asr/build/khmer_asr/coreml-venv/bin/python \
  -m unittest discover -s android/tools -p test_compare_decoders.py
../akkhara-asr/build/khmer_asr/coreml-venv/bin/python \
  android/tools/compare-decoders.py \
  --output android/evaluation/decoder-comparison-2026-11-01.json
```

Use `--limit 1 --output build/decoder-smoke.json` for a smoke run. `--asr` and
`--own` override local data paths. Requires macOS, Core ML tools, NumPy,
ONNX Runtime and SoundFile from the existing environment. Logits are cached in
`build/decoder-comparison`, keyed by audio bytes and ONNX model SHA-256.
The result records model, vocabulary, dictionary, script and audio hashes.

Five targeted tests cover exact CTC probabilities against exhaustive alignment
enumeration, repeated-token blanks, token filtering, stable log probabilities,
and batched neural scoring with sentence resets. Mac timings are diagnostic;
they are not Android/iPhone latency or real-microphone measurements.
