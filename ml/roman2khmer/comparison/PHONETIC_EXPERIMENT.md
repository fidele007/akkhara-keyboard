# Phonetic matching experiment

Decision: retain the Python prototype for evaluation; do not enable it in
the shared Swift engine yet. It improves some typo suggestions, but the
held-out chat and authored phonetic test cases show no measurable gain.

## Method

`phonetic_ranker.py` augments existing candidates only when the input has
no stored spelling. It uses a consonant-skeleton index with similar-sound
folds, followed by full-spelling weighted edit distance. Dropping a vowel or
`h` is cheaper than changing another consonant. This independently written
prototype explores the phonetic-distance idea seen in Typer; it imports
no Typer code or uncredited data.

Parameters were fixed before evaluating the test splits: inputs of 3–20
ASCII letters, at least two consonants in the skeleton, a maximum of 64
spellings per bucket, distance <= 1.5, and a channel weight of
`0.05 * 0.5 ** distance`. Literal-only aliases are excluded from this
retrieval path. Known stored spellings keep their original ranking. New
phonetic candidates cannot auto-commit.

Run from `ml/roman2khmer/`:

```sh
python -m unittest comparison.test_phonetic_ranker
python -m comparison.chat_benchmark --ranker comparison/phonetic_ranker.py --split dev --split phonetic-dev --out /tmp/phonetic-dev.json
python -m comparison.chat_benchmark --ranker comparison/phonetic_ranker.py --out /tmp/phonetic-current.json
python -m comparison.compare_chat_spellings --before-db /path/to/expanded-before.sqlite --before-ranker /path/to/before_dictionary_ranker.py --after-ranker comparison/phonetic_ranker.py
```

`chat_baseline.json` and `chat_phonetic_experiment.json` preserve the before
and after cases. Observed log groups, supplied mappings, authored ambiguity
checks, and Latin safety summaries are unchanged. All 103 auto-commit
decisions are identical, including the recorded pre-existing `ban` failure.

## Results, 2026-10-31

| Group | Baseline top 1 / top 2 | Phonetic top 1 / top 2 |
| --- | --- | --- |
| Observed dev (18 positive) | 15 / 18 | 15 / 18 |
| Observed test (50 positive) | 40 / 45 | 40 / 45 |
| Authored phonetic dev (6) | 4 / 4 | 4 / 6 |
| Authored phonetic test (6) | 5 / 5 | 5 / 5 |
| Fixed full spellings (1000) | 986 / 999 | 986 / 999 |
| Fixed prefixes (876) | 651 / 706 | 647 / 706 |
| Fixed typos (860) | 706 / 734 | 716 / 741 |

The corpus comparison draws both systems' inputs from the same expanded
database. Its sample differs from the earlier import comparison; counts
should only be compared within each table row.

`chmoy` → ជាមួយ moves from unavailable to first, and `ssdei` → សួស្ដី
from sixth to second. `koon` → កូន falls from first to second. The broader
typo gains come with several individual regressions and slightly worse
first-choice prefix ranking. This is mixed evidence, not enough to justify
changing everyday typing behavior on a small chat sample.

Five focused Python tests pass: recovery outside fuzzy results, preservation
of known spellings and their auto-commit, alias/short-input exclusions,
distance rejection, and bounded frequent-candidate retrieval. A local Python
measurement built the index in about 42 ms, with median lookup 0.19 ms and
p95 0.90 ms over repeated fixture inputs. These are desktop prototype
measurements, not mobile or end-to-end keyboard latency.
