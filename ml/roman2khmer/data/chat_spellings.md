# Reviewed roman spellings

`chat_spellings.tsv` adds twelve variants for six existing Khmer words. This
is the first small spelling-coverage experiment prompted by
[Typer](https://github.com/Nel-sokchhunly/typer). All accepted pairs were
checked directly against
[Chhunneng's eng_khm_data.txt](https://github.com/Chhunneng/khmer-text-transliteration/blob/fe8028f10296ba6299bebec5cea42b471a56dc0f/khmer_text_transliteration/data/raw/eng_khm_data.txt),
at commit `fe8028f10296ba6299bebec5cea42b471a56dc0f`, under MIT, copyright
2025 Chrea Chanchhunneng. The full licence is reproduced in `NOTICE`.

| Word | Added spellings |
| --- | --- |
| ខ្ញុំ | knhom, khnom, nh |
| ផ្ទះ | pteas, ptah, teas |
| គាត់ | koat |
| និយាយ | niyey, yy |
| ជាមួយ | jmouy |
| យើង | yerng, yg |

Existing counts, spellings, and other languages are preserved. Both platforms
use this database: Android's asset is a symlink to the iOS resource. The
generated spelling table is held fixed to isolate the effect of the additions;
this batch does not retrain the spelling model or change ranking weights.
These spellings become exact dictionary matches, so the existing dominance
and language checks determine whether Space can commit them.

Two aliases are marked in the TSV's `literal_only` column:

- `teas` → ផ្ទះ works when typed in full, without creating a new completion
  of `te` that displaces ទេ after ចង់ នៅ.
- `yy` → និយាយ works when typed exactly, without turning a fuzzy match to
  `yu` into និយាយ and displacing យប់ after ម៉ោង <num>.

The importer stores this policy per word–spelling pair in
`roman_literal_alias`. Swift, the Python reference, and the startup fallback
all honor it. Normal alternative spellings of either word, and other words
sharing an alias, retain their existing behavior. Older databases without
the policy table have no restricted aliases. Ranking weights are unchanged.

`jg` → ចង់ was deferred: the upstream file checked here does not confirm
that pair. Typer's unattributed datasets were not imported.

## Reproduce

Run from `ml/roman2khmer/`, with the existing ranking dependencies installed:

```sh
git show HEAD:AkkharaKeyboardExtension/akkhara.sqlite > /tmp/akkhara-before-chat-spellings.sqlite
python -m data.merge_chat_spellings          # preview
python -m data.merge_chat_spellings --apply  # append; safe to repeat
python -m comparison.compare_chat_spellings --before-db /tmp/akkhara-before-chat-spellings.sqlite
```

Capture the baseline before applying the batch. After committing the batch,
use its parent revision in the `git show` command instead of `HEAD`.
When comparing a code change as well, pass `--before-ranker` with a snapshot
of the previous `comparison/dictionary_ranker.py`.
The comparison uses identical inputs sampled from the baseline dictionary,
the same shipped generated spellings for both runs, and the existing typing
log. It measures n-gram ranking; neural scoring and device latency are not
evaluated. The curated queries are coverage checks, not held-out accuracy.

## Results (2026-10-31)

The restored `teas` → ផ្ទះ and `yy` → និយាយ both rank first at a sentence
start. The regression queries keep ទេ in the top two for `te`, and
យូរ / យប់ first and second for `yu` in their respective contexts.

Comparing the previous ranker/database (including the separately supplied
user mappings) against the restored aliases and their policy, top-1/top-2
results on 1,000 fixed trigram draws are unchanged:

| Input | Top 1 before and after | Top 2 before and after |
| --- | --- | --- |
| Full spelling | 990/1000 | 999/1000 |
| Prefix | 809/925 | 872/925 |
| Typo | 858/910 | 891/910 |

Auto-commit counts are unchanged across all three conditions. These
are the ranker's decisions, before the keyboard's additional language checks.
The 70-row typing log is unchanged: 46/68 accepted targets first, 53/68
in the top two, 24/42 kept auto-commits reproduced, and neither of the two
declined/undone examples auto-committed. These small checks do not establish
an overall accuracy improvement.

The ranker tests include exact alias matching, prefix/fuzzy exclusions,
normal alternatives sharing an alias, neural fit, and the two regression
queries against the shipped database. Database integrity,
preservation of all counts and unrelated rows, upstream pair membership,
and a second import making zero updates were also checked.
