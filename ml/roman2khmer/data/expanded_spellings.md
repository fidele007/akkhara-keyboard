# Expanded source spellings

This batch adds 802 aliases for 509 existing Khmer words. The source is
Chrea Chanchhunneng's MIT-licensed `eng_khm_data.txt` at commit
`fe8028f10296ba6299bebec5cea42b471a56dc0f` of
https://github.com/Chhunneng/khmer-text-transliteration. Attribution and the
licence are in `NOTICE`. The exporter verifies the file's SHA-256.

Selection is deterministic: existing Khmer unigrams with count >= 1000,
source spellings of 2–20 lowercase ASCII letters, excluding pairs already
stored before this batch. This verifies provenance and structure, not a
human linguistic review of all pairs. No words or counts are imported.

All aliases are literal-only and suggestion-only. They have half the channel
weight of an established exact spelling, remain selectable in the expanded
list, and cannot initiate an auto-commit. They also count as competitors
when checking whether an established spelling is unambiguous, by a lower
margin than another established spelling (9 instead of 20 since 2026-12-30:
`te` → តែ had stopped Space from converting `te` to ទេ). A user can
teach a personal mapping to make a preferred spelling authoritative.

Run from `ml/roman2khmer/`, saving the database before importing:

```sh
python -m data.expand_source_spellings --source /path/to/eng_khm_data.txt --db /path/to/before.sqlite
python -m data.merge_chat_spellings --rows data/expanded_spellings.tsv --apply
python -m comparison.compare_chat_spellings --before-db /path/to/before.sqlite --before-ranker /path/to/before_dictionary_ranker.py --rows data/expanded_spellings.tsv
```

## Results, 2026-10-31

On the 802 added pairs at a sentence start, intended targets in first place
increase from 254 to 686; targets in the first two increase from 325 to 747.
These queries measure coverage of the imported data, not held-out accuracy.

On identical baseline corpus inputs:

| Condition | Before top 1 / top 2 | After top 1 / top 2 |
| --- | --- | --- |
| Full spelling (1000) | 990 / 999 | 986 / 999 |
| Prefix (925) | 809 / 872 | 812 / 874 |
| Typo (910) | 858 / 891 | 859 / 891 |

The 70-row typing log changes from 46/68 to 45/68 accepted targets first,
with 53/68 in the top two in both versions. Some added forms share existing
spellings, so first-choice ranking can change; broader coverage is not a
uniform accuracy improvement. There are no additional incorrect auto-commits
in these checks. The two previously declined/undone examples still do not
auto-commit. Existing kept auto-commits reproduced remain 24/42.

Counts, unrelated rows, source membership, literal policies, and database
integrity were verified. The common-spelling tests now expect `ka` to offer
ការ first and `yg` to require selection when its added alias is ambiguous.
