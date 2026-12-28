# Neural language model for real-word auto-correction (prototype)

Can a small on-device neural language model fix real-word slips (form → from,
ate → are) more safely than n-gram sentence scoring? This folder trains a word
LSTM, scores it against n-gram baselines on held-out English, and converts it
to Core ML. The keyboard can use it for English (see "In the keyboard").

## Run

```bash
python3 -m venv .venv && .venv/bin/pip install torch numpy coremltools
tools/neural_lm/fetch_corpus.sh                 # -> build/neural_lm/corpus
.venv/bin/python tools/neural_lm/prep.py        # -> build/neural_lm/data/{train,valid,test}.txt
.venv/bin/python tools/neural_lm/train.py epochs=3 tag=lstm512   # ~1 h on 4 CPU cores, resumable
.venv/bin/python tools/neural_lm/run_ngram.py   # draws the cases, scores the n-gram baselines
.venv/bin/python tools/neural_lm/neural_bench.py tag=lstm512     # fp32 and 8-bit
.venv/bin/python tools/neural_lm/to_coreml.py tag=lstm512        # -> build/neural_lm/coreml/*.mlpackage
THREADS=1 .venv/bin/python tools/neural_lm/latency.py tag=lstm512
.venv/bin/python tools/neural_lm/prep_email.py  # unseen-source test text -> build/neural_lm/email.txt
.venv/bin/python tools/neural_lm/bench_email.py ngram && .venv/bin/python tools/neural_lm/bench_email.py neural
.venv/bin/python tools/neural_lm/bench_ahead.py # 0 or 1 words ahead instead of 2
.venv/bin/python tools/neural_lm/to_coreml.py tag=lstm512 ship=1 # -> AkkharaKit/NeuralLM, what the keyboard bundles
```

Set `NEURAL_LM_DIR` to keep data and models somewhere other than `build/neural_lm`.

## Data

4.35M training words from four npm-packaged corpora: Brown (1M, edited prose),
State of the Union addresses (1.6M), nlp-corpus (1.3M, reviews and web
text), Tatoeba English (0.45M, short everyday sentences). 5% of each is held
out for testing, split by document (Brown, speeches) or by unique sentence,
and deduplicated across splits. Tokens follow `tools/latin_ngrams/text_tokens.py`.

The licences are mixed (Tatoeba CC BY, the Brown corpus's terms are
unclear), so a model trained here is for measurement only. A shipping model
needs text licensed for the App Store build.

## Benchmark (`bench.py`)

Same method as the sentence-scoring benchmark: each system sees the whole
sentence to the left and up to 2 words ahead, and replaces a word only when a
one-slip neighbour (wrong neighbouring key, dropped, extra or swapped letter)
scores `threshold`× better over that window.

- **slip**: 2,000 held-out sentences with one word replaced by a one-slip
  edit that is itself a dictionary word. *Fixed* = changed back to the
  original, *wrong* = changed to some other word.
- **keep**: every eligible word of 600 untouched held-out sentences (8,531
  words). *Changed* = any replacement. Capitalised words mid-sentence are
  never touched.

All systems use the same 15.7k-word candidate vocabulary (the LSTM's
vocabulary ∩ the shipped English unigrams). With 8.5k keep words, one
changed word is 0.012%; read the low false-change rates as ±0.03%.

## Results

Fix rate at a matched false-change rate, read off each system's threshold
sweep (full tables below):

| System | Size | Fixed @ ~0.06% changed | Fixed @ ~0.12% changed |
|---|---|---|---|
| Shipped English tables (30k/30k/30k, stupid backoff) | 90k rows | ~17% (between 13% at 0.04% and 22% at 0.12%) | 22% |
| Kneser-Ney trigram on the same text, 30k bigrams / 30k trigrams | 60k rows | 25% | 31% |
| Kneser-Ney, 100k bigrams / 50k trigrams | 150k rows (~4 MB, estimated) | 30% | 35% |
| Kneser-Ney, 250k bigrams / 100k trigrams | 350k rows | 33% | 39% |
| Kneser-Ney, unpruned (1.1M bigrams / 2.6M trigrams) | 3.7M rows | 39% | 44% |
| **LSTM, 4M params, 8-bit** | **3.9 MB** | **37%** | **43%** |
| LSTM + unpruned Kneser-Ney (mean of log scores) | 3.9 MB + 3.7M rows | 42% (at 0.04%) | 47% (at 0.07%) |

At the strictest settings the gap widens: the LSTM still fixes 32% of slips
while changing 1 correct word in 8,531 (3000×); the 150k-row n-gram fixes 24%
while changing 2 (10000×).

8-bit weights (per-channel, symmetric) change nothing measurable: every row
of the sweep is within 0.1 point of fp32.

By source, at 1000× (shipped) and 300× (LSTM): on Tatoeba, the closest to
chat, the shipped tables fix 37.6% and change 0.33%; the LSTM fixes 45.5% and
changes 0.11%. Tatoeba is probably in the shipped tables' training text, so
that comparison flatters the shipped tables.

Caveat: the test text comes from the same four sources as the training text,
while the shipped tables were built from other text, so the first row is
disadvantaged by domain. The next section repeats the comparison on text
from a source none of them saw.

### Text from a source no model trained on

The test text above shares its sources with the training text. To check
what that flatters, `prep_email.py` takes 16.5k sentences (250k words) from
the SpamAssassin ham emails: 2002 mailing-list and personal mail, informal,
and in neither the training text nor, as far as is known, the shipped
tables. Sentences seen in training are dropped. Same rule and vocabulary;
2,000 slip cases and 18,573 keep words (one changed word is 0.005%).

| System | Fixed @ ~0.02% changed | Fixed @ ~0.08% changed | Fixed @ ~0.2% changed |
|---|---|---|---|
| Shipped English tables | ~10% (at 0.03%) | ~17% | 25% |
| KN, 100k bigrams / 50k trigrams (~4 MB) | ~8% | ~21% | 27% |
| KN, unpruned (3.7M rows) | ~15% | ~25% | 33% |
| **LSTM, 8-bit (3.9 MB)** | **27%** | **31%** | **36%** |

On unseen text every trained model loses ground and the shipped tables hold
steady, but the LSTM loses the least: at a 0.08% false-change rate it fixes
31% of slips against 17% for the shipped tables and 21% for a same-size
n-gram, and at its strictest setting it fixes 27% while changing 4 correct
words in 18,573. The n-grams' advantage on the earlier test came mostly from
sharing a source with their training text; the LSTM's did not.

| threshold | shipped fixed / wrong / changed | KN 100k/50k | KN unpruned | LSTM 8-bit |
|---|---|---|---|---|
| 100× | 37.5 / 13.4 / 1.49 | 37.8 / 9.6 / 0.69 | 42.0 / 10.0 / 0.74 | 40.2 / 9.7 / 0.43 |
| 300× | 34.2 / 10.7 / 0.71 | 33.3 / 6.3 / 0.38 | 38.5 / 6.8 / 0.44 | 36.4 / 7.3 / 0.20 |
| 1000× | 29.7 / 7.8 / 0.33 | 27.4 / 3.8 / 0.19 | 33.1 / 3.9 / 0.20 | 31.1 / 5.0 / 0.08 |
| 3000× | 24.5 / 4.1 / 0.19 | 22.0 / 2.2 / 0.09 | 28.4 / 2.5 / 0.12 | 26.7 / 3.0 / 0.02 |
| 10000× | 19.1 / 1.9 / 0.10 | 16.8 / 1.1 / 0.05 | 23.0 / 1.6 / 0.06 | 21.1 / 1.5 / 0.01 |
| 100000× | 10.2 / 0.3 / 0.03 | 8.2 / 0.2 / 0.02 | 12.6 / 0.2 / 0.01 | 10.8 / 0.3 / 0.00 |

### Side by side with Apple's keyboard

`side_by_side/keyboard_cases.tsv`: 300 email sentences with one real-word
slip (common words only) and 300 clean ones (3,491 words), from a part of the
email text no benchmark above drew from. Apple's keyboard was driven in an
iPhone 17 simulator (iOS 26.5, English US, Auto-Correction and Predictive on)
by tapping the keys, since `typeText` skips auto-correction. The keyboard's
learned words were wiped before every sentence, so this is Apple's keyboard
with nothing learned. Ours is `side_by_side/score_ours.py`, offline, judging
every dictionary word with 2 words ahead.

| | Slips fixed | Slip changed to a third word | Other words broken in slip sentences | Clean words changed |
|---|---|---|---|---|
| Apple keyboard | 90 / 300 | 11 | 65 | 47 / 3,491 |
| Shipped tables, 1000× | 90 / 300 | | 5 | 5 / 3,491 |
| LSTM 8-bit, 1000× | 96 / 300 | | 3 | 4 / 3,491 |
| LSTM 8-bit, 3000× | 81 / 300 | | 1 | 0 / 3,491 |

Not a like-for-like comparison: most of Apple's changes to clean words are
fixes it attempts on words outside its dictionary (distro → distributed,
bugtraq → bug trap, Fitzsimons → Fritz Simon's), which this real-word test
never asks ours to judge. On the real-word slips themselves, the LSTM fixes
about as many as Apple's keyboard with nothing learned.

### Size, latency, memory

- Word LSTM: embedding 128 (tied input/output), 1 layer of 512, projection
  to 128, 20k-word vocabulary. 3.96M parameters. Validation perplexity 218.
- Core ML (`to_coreml.py`, iOS 17, one step for a batch of hypotheses with
  explicit state): 7.6 MB fp16, 3.9 MB with 8-bit weights.
- One check costs 3 steps: one shared step for the word itself, then 2
  batched over the candidates (mean 3.9, p95 8). One step for 8–16
  hypotheses takes about 4.5 ms on one Linux container core in PyTorch, so
  about 13 ms per check. The keyboard runs it once per finished word, not per
  keystroke, and keeps the LSTM state as the sentence grows. Not yet measured
  on an iPhone.
- Memory: the weights plus a 2×512 state per hypothesis, well under 10 MB.

### Full tables

| threshold | shipped fixed / wrong / changed | KN 100k/50k | LSTM 8-bit |
|---|---|---|---|
| 10× | 48.8 / 19.1 / 4.45 | 53.1 / 15.1 / 2.15 | 55.7 / 14.9 / 1.36 |
| 30× | 45.6 / 16.2 / 2.19 | 49.8 / 12.4 / 0.96 | 52.1 / 11.8 / 0.55 |
| 100× | 41.4 / 13.0 / 1.23 | 45.2 / 8.6 / 0.45 | 47.3 / 8.1 / 0.23 |
| 300× | 36.9 / 10.8 / 0.69 | 41.2 / 6.1 / 0.22 | 43.0 / 5.9 / 0.13 |
| 1000× | 32.1 / 8.2 / 0.33 | 35.4 / 3.9 / 0.15 | 37.2 / 4.4 / 0.06 |
| 3000× | 27.8 / 4.8 / 0.21 | 30.1 / 2.4 / 0.06 | 31.9 / 2.9 / 0.01 |
| 10000× | 22.2 / 2.4 / 0.12 | 23.9 / 1.3 / 0.02 | 26.3 / 1.8 / 0.01 |

(percent of slip cases fixed / wrongly changed, percent of correct words changed)

### How many words ahead

When the user presses space there is no word after the one just typed. On the
email cases, with fewer words ahead (`bench_ahead.py`):

| threshold | LSTM, 0 ahead | LSTM, 1 ahead | LSTM, 2 ahead | shipped, 0 ahead |
|---|---|---|---|---|
| 1000× | 22.7 / 5.8 / 0.08 | 29.9 / 4.8 / 0.09 | 31.1 / 5.0 / 0.08 | 19.7 / 8.5 / 0.16 |
| 3000× | 16.4 / 3.4 / 0.04 | 25.8 / 3.0 / 0.04 | 26.7 / 3.0 / 0.02 | 14.3 / 4.6 / 0.08 |
| 10000× | 11.2 / 1.4 / 0.01 | 19.9 / 1.3 / 0.01 | 21.1 / 1.5 / 0.01 | 9.7 / 2.0 / 0.03 |

One word ahead gets nearly all of the gain. Judging at space as well (at
3000× or 30000×) adds no fixes over judging only once the next word is typed.
On the 600 side-by-side sentences, judged that way (the last word of a
sentence is never judged), the LSTM fixes 78 of 300 slips at 3000× and
changes no correct word; at 1000×, 90 slips and 1 correct word; at 300×,
what the keyboard uses, 109 slips, 3 other words in slip sentences and 7
correct words (Apple's keyboard: 90, 65 and 47).

The shipped Core ML model, scored with `bench_ahead.py coreml=1` on the same
email cases (`coreml_bench.py` stands in for the PyTorch weights), one word
ahead:

| threshold | fixed / wrong / changed |
|---|---|
| 100× | 42.4 / 9.4 / 0.42 |
| 300× | 38.1 / 6.7 / 0.19 |
| 1000× | 32.8 / 4.5 / 0.09 |
| 3000× | 27.6 / 2.9 / 0.04 |

## In the keyboard

Settings → Typing → Real-word correction picks the model: *Word statistics*
(the n-gram rule, `CorrectionRanker.realWordCorrection`) or *Neural model*
(the default since the simulator comparison, `tools/latin_ngrams/compare_ios.sh`:
82/103 English typos fixed and 0/128 right words changed, against 79/103
and 1/128 for word statistics). With the neural model, an English word the spell checker
accepts is no longer judged at space; once the next word is typed, the word
before it is (`SuggestionProvider.neuralLookbackCorrection`) and replaced
when a one-slip neighbour and the next word are 300× likelier, the way a
dropped apostrophe is fixed a word late ("Dont know" → "Don't know").
As with other corrections, backspace then offers the words as typed in the
bar, and picking them keeps them.

- `AkkharaKit/NeuralLM/NeuralLM.swift` loads the model CPU-only on first use
  and keeps the LSTM state of the sentence, so each word costs one step plus
  one batched step for the candidates, reused while the next word is typed.
- The model and its vocabulary are bundled with the keyboard extension (and
  the tests), not the app.
- Left alone, as by the n-gram rule: capitalised words mid-sentence, acronyms,
  kept words, possible roman Khmer outside an English sentence, and words
  of another enabled language (100 uses there, unless ten times commoner in
  English: French holds 170 of go). Candidates are words the model and
  the English dictionary both know.
- `NeuralLMTests` replays the 600 side-by-side sentences through the Swift
  path and expects the Python numbers above.

## Not done

- Khmer: there is no running Khmer text in the repo (`akkhara.sqlite` holds
  pruned n-gram counts only), so no Khmer model was trained.
- Measuring speed and memory on a device.
- A model trained on text licensed for the App Store build; the bundled one
  is the measurement model.
