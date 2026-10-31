# User-supplied spellings

`user_spellings.tsv` records the ten mappings supplied by the project owner
on 2026-10-31, separately from the MIT-sourced `chat_spellings.tsv` batch.
All ten pairs are appended as exact dictionary spellings. Existing mappings
are retained, including `tor` → ទរ.

Six target words already existed; their counts are unchanged. Four new
unigrams (ត, រ៉ោក, រ៉ាក, លីន) use the existing manual-import default weight
of 1000 from `merge_missing_words.py`. This weight is not a measured corpus
frequency. No bigram/trigram counts or generated spellings are changed.

Run from `ml/roman2khmer/`:

```sh
python -m data.merge_chat_spellings --rows data/user_spellings.tsv
python -m data.merge_chat_spellings --rows data/user_spellings.tsv --apply
python -m comparison.compare_chat_spellings --before-db /tmp/akkhara-before-user-spellings.sqlite --rows data/user_spellings.tsv
```

Capture the baseline DB before applying this batch; imports are idempotent.
The ten mappings are available to both iOS and Android through their shared
database. They participate in contextual ranking, rather than overriding it
as an in-app personal mapping does.

The fixed n-gram comparison has unchanged top-1/top-2 and auto-commit results
on 1000 full spellings, 925 prefixes, 910 typos, and the existing 70-row
typing log. At a sentence start, seven supplied targets rank first, រ៉ាក
and បង្ខំ rank second, and អេះ remains below the first two due to its low
corpus count. It stays selectable in the expanded list as an exact match.
Neural scoring and keyboard language checks may change ordering or whether
a word commits automatically; this comparison does not evaluate them.
