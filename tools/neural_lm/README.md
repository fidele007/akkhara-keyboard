# Neural language model for real-word auto-correction (prototype)

Can a small on-device neural language model fix real-word slips (form → from,
ate → are) more safely than n-gram sentence scoring? This folder trains a word
LSTM, scores it against n-gram baselines on held-out English, and converts it
to Core ML. Nothing here is wired into the keyboard yet.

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
disadvantaged by domain. The rows below it share training text and are a
fair comparison with each other.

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

## Not done

- Khmer: there is no running Khmer text in the repo (`akkhara.sqlite` holds
  pruned n-gram counts only), so no Khmer model was trained.
- Measuring the Core ML model on a device, and wiring it into
  `SuggestionProvider` behind the spell checker.
