# Corrections restricted by acoustic confidence — 2026-11-01

**Confidence helps locate errors, but the tested rule still makes harmful
replacements. No app code or model assets were changed.** The rule passed
calibration, but on separate recordings it improved 24 clips and worsened eight,
missing the preset 4:1 requirement. It also damaged one previously correct
personal message. It is not accepted for automatic integration.

Follow-up: [strong neural preference over original and rivals](NEURAL_CONFIDENCE_DECODER.md)
reduces harmful changes and preserves all 16 correct personal messages in this
regression set. Fresh-speaker acceptance is still pending.

## Method

`tools/confidence-decoder.py` reuses cached ONNX logits, acoustic N-best candidates
and the shipped Khmer neural model's recorded scores. No inference or training
was repeated. Each audio SHA-256 is checked, and cached logits must reproduce the
recorded greedy transcript exactly.

Two confidence scores are compared:

- **Peak:** maximum chosen-token probability over its consecutive emitting
  frames, matching the apps' current CTC confidence calculation.
- **Entropy certainty:** `1 − H(p)/log(vocabulary size)`, averaged over the token's
  emitting frames, using the full vocabulary distribution. Blank-only frames are
  excluded. Larger values mean less uncertainty.

A source word takes the weakest overlapping token score. These are heuristics,
not calibrated probabilities that a word is correct. Long words can have more
opportunities for a weak token. Words here mean dictionary segments and unknown
runs; the segmenter can split a natural word into multiple pieces.

Candidates may change **only uncertain source words**. An insertion at a word
boundary requires both adjacent words to be uncertain. Confident spans stay
fixed. Eligible candidates are ranked using `CTC + 0.3 × LM − 0.5 × character
edits`; a lower-ranked candidate respecting the locks can beat an unrestricted
winner that changes confident text. At most two characters may change, digit
strings must stay identical, and acoustic loss cannot exceed four log-probability
units per edit.

The calibration grid contains 12 settings: two confidence metrics × lowest 10%,
20% or 30% of calibration word scores × minimum combined-score gain per edit of
zero or two. Eligibility retains the prior criteria: positive net error
reduction, no previously correct clips damaged, and at least four improved clips
per worsened clip. Ties favor fewer regressions, a smaller uncertain fraction,
and a larger required gain; otherwise use greedy.

The selected rule was frozen before applying it to the other recordings:
**peak confidence ≤ 0.558265**, the calibration 20th percentile, with positive
combined-score gain. Implementation, model and input hashes are in
`evaluation/confidence-policy-2026-11-01.json`. No replacements are hardcoded.

## Error localization

A word is labeled erroneous when touched by a deterministic minimum-character-edit
alignment from greedy to reference. Reference insertions are assigned to adjacent
source segments, including both neighbors at a boundary. This is a localization
proxy, not a manually segmented word-error-rate benchmark. References and labels
never enter the runtime candidate-choice function.

| Set | Segments | Flagged by frozen threshold | Flagged segments with errors | Error segments captured |
| --- | ---: | ---: | ---: | ---: |
| Calibration, 100 clips | 979 | 20.0% | 80.6% | 39.2% |
| Separate recordings, 100 clips | 1,066 | 18.9% | 78.2% | 43.3% |
| Personal regression, 50 clips | 496 | 8.9% | 52.3% | 30.7% |

The frozen threshold concentrates errors but **does not catch most errors**.
The calibration 30th-percentile threshold flags 27.7% of separate-set segments
and catches 57.3% of error segments, with precision falling to 70.8%. This is a
diagnostic comparison, not post-validation tuning.

Peak error-detection AUROC is 0.786, 0.808 and 0.822 on the three sets. Entropy
gives 0.791, 0.804 and 0.821: no consistent advantage here. AUROC measures ranking,
not probability calibration.

## Correction results

| Set | Greedy CER | Unrestricted neural, weight 0.3 | Confidence-restricted neural | Improved / worsened clips |
| --- | ---: | ---: | ---: | ---: |
| Calibration, 100 clips | 25.44% (889 edits) | 24.81% (867) | 25.01% (874) | 18 / 4 |
| Separate recordings, 100 clips | 20.49% (774) | 19.27% (728) | 19.90% (752) | 24 / 8 |
| Personal regression, 50 clips | 7.17% (125) | 6.42% (112) | 6.88% (120) | 7 / 4 |

Reference character totals are 3,495, 3,778 and 1,744. Punctuation and whitespace
are ignored; accepted spelling variants are not folded, matching previous runs.
The rule changes 31, 37 and 13 clips; some changes leave total errors unchanged.

No entirely correct clips were damaged in the first two sets, which contain only
two and four entirely correct greedy transcripts. The personal set contains 16;
one is damaged. Four, four and three source segments respectively that were
correct under reference alignment were touched by replacements.

In personal clip 26, the correct casual word `ឆាត` (chat) is segmented as `ឆា|ត`.
The final segment has confidence about 0.485 and is editable. The selected
candidate changes it to `ឆាប`, introducing one error. The unrestricted winner had
changed it to `ឆាប់`. Confidence preserves surrounding text, but cannot guarantee
that the neural model ranks alternatives correctly within the uncertain span.
The sky-word example still improves `មែឃ` to `មេឃ`; its umbrella word stays wrong.

## Limits and next milestone

The 100/100 conversational split was previously evaluated in the earlier task,
and personal messages have been used repeatedly. These are development and
regression results, **not fresh blinded acceptance tests**. Only calibration was
used to select this rule, which was not retuned after the remaining results.
The corpus lacks speaker IDs and manually rechecked transcripts. Fresh unscripted
recordings from other speakers are not yet available, as confirmed by the user.

Confidence is useful for prioritizing review and narrowing candidates. These
results do not justify silent automatic replacement. The next milestone is the
checked conversational dataset in
[DECODER_CALIBRATION.md](DECODER_CALIBRATION.md#next-recording-brief), containing
naturally correct speech and ambiguous casual vocabulary, with separate speakers
for development and acceptance.

## Artifacts and reproduction

`evaluation/confidence-{calibration,validation,personal}-features-2026-11-01.json`
preserves word scores, source offsets and affected-word indices for all candidates.
Reports in the same directory are `confidence-calibration-2026-11-01.json`
(including all 12 settings), `confidence-validation-2026-11-01.json` and
`confidence-personal-regression-2026-11-01.json`.

With the existing manifests and logit cache, from the repository root:

```sh
PY=../akkhara-asr/build/khmer_asr/coreml-venv/bin/python
$PY android/tools/confidence-decoder.py extract \
  --input android/evaluation/decoder-calibration-nbest-2026-11-01.json \
  --manifest build/decoder-calibration/calibration.jsonl \
  --output build/decoder-calibration/reproduced-calibration-confidence.json
$PY android/tools/confidence-decoder.py calibrate \
  --input build/decoder-calibration/reproduced-calibration-confidence.json \
  --policy build/decoder-calibration/reproduced-confidence-policy.json \
  --output build/decoder-calibration/reproduced-confidence-calibration.json
$PY android/tools/confidence-decoder.py extract \
  --input android/evaluation/decoder-validation-nbest-2026-11-01.json \
  --manifest build/decoder-calibration/validation.jsonl \
  --output build/decoder-calibration/reproduced-validation-confidence.json
$PY android/tools/confidence-decoder.py validate \
  --input build/decoder-calibration/reproduced-validation-confidence.json \
  --policy build/decoder-calibration/reproduced-confidence-policy.json \
  --output build/decoder-calibration/reproduced-confidence-validation.json
$PY -m unittest discover -s android/tools -p 'test_*decoder*.py'
```

Policy overwrite, implementation/model changes and calibration/validation overlap
are rejected. Eighteen tests pass, covering confidence collapse, entropy, offsets,
insertion boundaries, AUROC direction/ties, word locks, digits and score gates.
All 250 clips were checked for consistent metrics, edit mapping, confidence
bounds, locked spans, hashes and reference-free decisions. A contaminated
validation input was correctly rejected. Tests and reports make no phone latency
or real-microphone claims.
