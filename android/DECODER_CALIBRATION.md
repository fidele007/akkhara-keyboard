# Conservative decoder calibration — 2026-11-01

**Keep automatic neural replacements disabled.** None of the ten stricter rules
met the calibration criteria fixed before examining the new results. Neural
rescoring still reduces aggregate character errors, but the score margin does
not reliably distinguish helpful changes from harmful ones. No app code or
shipped model assets were changed.

Follow-up: [confidence-restricted corrections](CONFIDENCE_DECODER.md) passed
calibration but still damaged a correct personal message and missed the preset
ratio on separate recordings. Acoustic confidence helps locate errors; automatic
integration remains deferred.

## Separate conversational recordings

Selected 200 clips from the existing `kmcorpus` conversational subset, ordered
by SHA-256 of `strict-decoder-20261101:<filename>` before decoding. The first 100
are calibration; the next 100 are provisional validation. Normalized reference
texts overlapping local ASR train/valid/test, donations or the earlier 150-clip
experiment are excluded. Selected clips have unique normalized references and
audio hashes, with no audio-hash overlap with the earlier experiment.

The selection is reproducible with `tools/prepare-decoder-calibration.py`.
The audit is `evaluation/decoder-calibration-selection-2026-11-01.json`.
This is the preexisting Whisper-filtered subset, so selection has already favored
agreement with another recognizer. Transcripts were not manually rechecked in
this task; subtitle/spelling conventions can affect strict character scoring.
No claim is made about upstream pretrained models' exposure to the corpus.

There are **no speaker IDs** in this source. These sets are disjoint recordings,
not verified disjoint speakers. Fresh unscripted recordings from other speakers
with checked transcripts are not yet available, as confirmed by the user.
Fresh-speaker acceptance therefore remains pending.

## Rule fixed before calibration

Keep the existing acoustic beam, weight 0.3 for the shipped neural model, and
0.5 character-edit penalty. First pick the combined-score winner. Accept it only
if all of these checks pass; otherwise retain the complete greedy transcript:

- At most one or two changed characters, as specified by the grid setting.
- Combined-score gain per changed character at least 0, 1, 2, 4 or 8.
- Acoustic log-probability loss no greater than 4 per changed character.
- ASCII/Khmer digit strings preserved exactly.

The ten grid settings are evaluated only on calibration references. Eligibility
requires zero previously correct phrases damaged, fewer total errors, and at
least four improved clips per worsened clip. Select the eligible rule with the
fewest errors, breaking ties toward fewer regressions and stricter gates. If no
rule qualifies, freeze greedy as the fallback. These are project acceptance
criteria, not a statistical guarantee or a calibrated confidence probability.

The selected policy and its implementation/input/model hashes are frozen in
`evaluation/decoder-policy-2026-11-01.json` **before** decoding the separate
validation recordings. Validation rejects calibration audio/text overlap and
implementation/model changes. The criteria were not relaxed after seeing the
results, and validation was not used to retune them.

## Results

| Method | Calibration: 100 clips | Provisional validation: 100 clips |
| --- | ---: | ---: |
| Greedy | 25.44% (889 edits / 3,495 chars) | 20.49% (774 / 3,778) |
| Ungated neural, weight 0.3 | 24.81% (867) | 19.27% (728) |
| Frozen selected policy: greedy | 25.44% (889) | 20.49% (774) |

The ungated setting improves 25 calibration clips and worsens 10; on provisional
validation it improves 39 and worsens 10. It is included as the previously fixed
comparison, not selected using the validation outcome.

For example, the one-character gate with gain at least 2 improves 13 calibration
clips and worsens 4, saving nine characters overall. It misses the required 4:1
ratio. Raising the gain threshold to 4 reduces this to seven improved and four
worsened clips; raising it to 8 gives one improved and two worsened clips.
Simply demanding a larger score gap does not solve the ranking problem.

Only **two** calibration and **four** validation clips are entirely correct under
strict character scoring. Observing zero damaged correct clips here offers very
little evidence that a rule protects already-correct messages. This corpus is
useful diagnostic evidence, but cannot replace a checked conversational set
with sufficient correct phrases, names, numbers and casual vocabulary.

The frozen fallback changes no phrases by construction. Its validation result
is a consistency check, **not evidence of improved recognition**. There is no
accepted automatic correction rule from this calibration.

Full candidates, all grid outcomes and per-clip validation are recorded in
`evaluation/decoder-{calibration,validation}-nbest-2026-11-01.json`,
`evaluation/decoder-calibration-2026-11-01.json` and
`evaluation/decoder-validation-2026-11-01.json`.

## Reproduce

Use the sibling ASR environment's Python from the repository root:

```sh
PY=../akkhara-asr/build/khmer_asr/coreml-venv/bin/python
$PY android/tools/prepare-decoder-calibration.py \
  --audit build/decoder-calibration/selection.json
$PY android/tools/compare-decoders.py \
  --manifest build/decoder-calibration/calibration.jsonl \
  --output build/decoder-calibration/calibration-nbest.json
$PY android/tools/calibrate-decoder.py calibrate \
  --input build/decoder-calibration/calibration-nbest.json \
  --policy build/decoder-calibration/reproduced-policy.json \
  --output build/decoder-calibration/reproduced-calibration.json
$PY android/tools/compare-decoders.py \
  --manifest build/decoder-calibration/validation.jsonl \
  --output build/decoder-calibration/validation-nbest.json
$PY android/tools/calibrate-decoder.py validate \
  --input build/decoder-calibration/validation-nbest.json \
  --policy build/decoder-calibration/reproduced-policy.json \
  --output build/decoder-calibration/reproduced-validation.json
$PY -m unittest discover -s android/tools -p 'test_*decoder*.py'
```

The calibration command refuses to overwrite a frozen policy. Use a new output
path for subsequent experiments. The ten targeted tests cover CTC and neural
batch scoring, margin/size/acoustic gates, digit preservation, reference-free
decisions and fallback selection. Selection reproduction matched both original
manifests and the audit byte for byte. Timings are from the Mac, not phones.

## Next recording brief

Prepare a small pilot with ten speakers: five reserved for development and five
for acceptance, with different recording sessions. Aim for about 25 spontaneous
messages each, including quick replies, plans, work messages, questions, names,
times, quantities, slang and natural Khmer/English mixing. Speakers should say
what they would normally say rather than read identical prompts. Preserve
pronunciation variation, hesitations and casual phrasing in the checked text;
do not rewrite it into formal prose. Keep complete recordings, including endings.

Store JSONL rows with `audio`, `text`, `speaker_id`, `session_id` and `split`
(`development` or `acceptance`), plus recording consent and provenance separately.
Use pseudonymous stable speaker IDs. Keep each speaker and recording session
entirely in one split, and keep acceptance references out of threshold selection.
This is a practical pilot size, not a guarantee of production-level reliability.
Once this checked set exists, rerun calibration on development speakers and
evaluate the frozen rule on acceptance speakers before considering integration.
