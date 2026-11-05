# Acoustic uncertainty plus strong neural preference — 2026-11-01

The combined gate makes fewer harmful changes on the available regression sets.
It **does not establish production safety**: one clip still worsens in each
evaluation set. No app behavior or model assets were changed.

## Gate

The audio rule is fixed from the previous experiment: every affected source word
must have peak confidence at most 0.558265. Keep digit strings unchanged, change
at most two characters, and allow no more than four units of acoustic log-score
loss per edit. Confidence word spans and insertion protections are unchanged.

Among these eligible audio-supported candidates, choose the highest combined
score: `CTC + 0.3 × LM − 0.5 × character edits`. Replace only if its **neural
sentence log score** exceeds both:

- The original transcript's LM score by the selected original margin.
- Every other eligible replacement's LM score by the selected rival margin.

Thus the combined acoustic+LM winner must also be the neural winner. A distinct
non-original rival must be present; otherwise abstain. Candidates equivalent
after ignoring punctuation/whitespace are grouped before assessing competition,
so alternate spacing is not mistaken for a different replacement.

These are summed word-LSTM scores for the full sentence, **not calibrated word
correctness probabilities**. The margins are conditional on the finite beam
candidate set. They do not account for missing alternatives. Different word
segmentations and unknown tokens can influence sentence likelihoods.

## Calibration and frozen policy

Only the existing 100-clip calibration set selects thresholds. The grid is
original margins 2, 4 or 8 × rival margins 1, 2 or 4: nine settings, fixed before
the new evaluation. Retain the previous eligibility requirements: positive net
error reduction, zero previously correct clips damaged, and at least four improved
clips per worsened clip. Require at least five changed calibration clips to avoid
selecting a threshold on one or two cases. Equal-error changes are reported
separately and are not counted as improvements.

Choose the eligible setting with fewest character errors, breaking ties toward
fewer regressions and larger margins. Otherwise use greedy. The selected margins
are **8 over the original and 2 over rivals**. The policy, code/input/model hashes,
audio-policy hash and calibration identities are frozen in
`evaluation/neural-confidence-policy-2026-11-01.json` before evaluating the remaining
recordings. No retuning follows their results.

## Results

| Set | Greedy CER | Audio-confidence gate | Combined gate | Improved / worsened / equal-error changes |
| --- | ---: | ---: | ---: | ---: |
| Calibration, 100 clips | 25.44% (889 edits) | 25.01% (874) | 25.24% (882) | 8 / 2 / 5 |
| Separate recordings, 100 clips | 20.49% (774) | 19.90% (752) | 20.09% (759) | 12 / 1 / 2 |
| Personal regression, 50 clips | 7.17% (125) | 6.88% (120) | 6.94% (121) | 4 / 1 / 1 |

Character totals are 3,495, 3,778 and 1,744; strict scoring matches prior reports.
The combined gate trades some total error reduction for fewer harmful changes:
it changes 15, 15 and six clips respectively. Of changed clips, 53.3%, 80.0% and
66.7% strictly improve. Equal total error does not establish that the replacement
is harmless; it may fix one character while damaging another.

No previously correct whole phrase was damaged in these runs, including all 16
correct personal messages. The original casual `ឆាត` (chat) message now stays
unchanged. The conversational sets contain only two and four entirely correct
greedy clips, so they offer little evidence about preserving correct speech.

Strong LM margins can still be wrong. In personal clip 10, a replacement has an
LM gap of about 10.04 over the original and 10.58 over the best distinct eligible
rival, yet increases the phrase's character errors from six to seven. The sky
example improves from four to three errors but still misses the umbrella word.

The calibration setting meets the preset 4:1 ratio; the separate recordings and
personal regression have ratios 12:1 and 4:1. This is better selectivity than the
previous audio-only gate on these recordings, not proof of a high probability
that any individual replacement is correct.

## Limits and next milestone

These recording sets have been evaluated in earlier experiments. They are
development/regression evidence, not fresh blinded acceptance. Only calibration
was used to select the new margins, but prior exposure still limits the strength
of generalization claims. Conversational speaker IDs and manually rechecked
transcripts are unavailable. Fresh unscripted recordings from other speakers are
still pending. No model was trained or inference rerun for this experiment.

This gate is a promising candidate for a fresh-speaker pilot. The next milestone
is to evaluate the frozen policy on the checked development/acceptance collection
described in [DECODER_CALIBRATION.md](DECODER_CALIBRATION.md#next-recording-brief).
Automatic integration remains deferred until that evidence exists.

## Reproduce and verify

Inputs are the saved confidence feature files from the previous experiment.
Calibration refuses policy overwrite; validation refuses code/model changes and
calibration audio or normalized-reference overlap.

```sh
PY=../akkhara-asr/build/khmer_asr/coreml-venv/bin/python
$PY android/tools/neural-confidence-decoder.py calibrate \
  --input android/evaluation/confidence-calibration-features-2026-11-01.json \
  --policy build/decoder-calibration/reproduced-neural-confidence-policy.json \
  --output build/decoder-calibration/reproduced-neural-confidence-calibration.json
$PY android/tools/neural-confidence-decoder.py validate \
  --input android/evaluation/confidence-validation-features-2026-11-01.json \
  --policy build/decoder-calibration/reproduced-neural-confidence-policy.json \
  --output build/decoder-calibration/reproduced-neural-confidence-validation.json
$PY android/tools/neural-confidence-decoder.py validate \
  --input android/evaluation/confidence-personal-features-2026-11-01.json \
  --policy build/decoder-calibration/reproduced-neural-confidence-policy.json \
  --output build/decoder-calibration/reproduced-neural-confidence-personal.json
$PY -m unittest discover -s android/tools -p 'test_*decoder*.py'
```

Reports in `evaluation/` are `neural-confidence-calibration-2026-11-01.json`
(all nine settings), `neural-confidence-validation-2026-11-01.json` and
`neural-confidence-personal-regression-2026-11-01.json`. Each row retains its
chosen phrase, error counts, available-alternative count and neural margins.
Twenty-four targeted tests pass, including the new original/rival gates, required
winner agreement, punctuation deduplication, absent-rival abstention, word locks,
digit preservation and acoustic limits. No phone latency claims are made.
