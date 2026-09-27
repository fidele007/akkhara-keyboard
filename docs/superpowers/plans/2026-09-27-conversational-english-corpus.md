# Conversational English Corpus Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the keyboard's English word counts (built from news articles) with counts built from conversational text, so autocorrect and predictions favour everyday words ("hello", "hey", "thanks") over news words ("he", "trump").

**Architecture:** A stdlib-only Python tool in `tools/english_ngrams/` reads plain-text corpus files, counts 1-, 2- and 3-word sequences, keeps the top 30,000 of each, scales the counts to the old total, and rewrites only the English rows (`lang = 1`) of `AkkharaKeyboardExtension/akkhara.sqlite`. A second script scores any database on two fixed case sets, typo corrections and next-word predictions, so each candidate database is judged against the current one before it ships. No Swift code changes.

**Tech Stack:** Python 3 standard library only (`re`, `sqlite3`, `gzip`, `bz2`, `argparse`, `unittest`); `sqlite3` command-line tool; Xcode `xcodebuild` for the Swift test suite.

**Spec:** No separate spec document. This plan is the spec; its background is the "Background" section below.

## Background (read first)

The keyboard is an iOS keyboard extension for Khmer and English. English autocorrect works like this (all already implemented, do not change it):

1. `AkkharaKeyboardExtension/SuggestionProvider.swift` → `autocorrection(for:prevOne:prevTwo:)` asks iOS's spell checker if the typed word is misspelled, then takes the first candidate from `AkkharaCorrector.englishCorrections`, which calls `CorrectionRanker.rank` in `AkkharaKit/CorrectionRanker.swift`.
2. `CorrectionRanker.rank` finds dictionary words within 2 keyboard-aware edits (`AkkharaKit/Levenshtein.swift`: a neighbouring-key substitution costs 1, other substitutions 2, insert/delete 1; adjacent-letter swaps are added as 1 edit), and scores each by "stupid backoff":
   - trigram `"<prevOne> <prevTwo> <word>"` count ÷ count of `"<prevOne> <prevTwo>"`, else
   - 0.4 × bigram `"<prevTwo> <word>"` count ÷ count of `"<prevTwo>"`, else
   - 0.16 × unigram `"<word>"` count ÷ count of `"<s>"`,
   times a weight per edit distance (1 edit 0.95, 2 edits 0.1).
3. All of those counts come from one SQLite table in `AkkharaKeyboardExtension/akkhara.sqlite`:

   ```sql
   CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT);
   ```

   `lang = 0` is Khmer (never touch it), `lang = 1` is English. `gram` is 1, 2 or 3 (words in `keyword`). `keyword` is lowercase, words separated by one space. `"<s>"` marks a sentence start, `"<num>"` any number. `other` holds the usual capitalisation of a word when it isn't lowercase (`i` → `I`, `tv` → `TV`), else `''`.

The English rows came from news text (inherited from the upstream Khmerlang project; no build script exists). Today they hold 29,981 unigrams, 29,865 bigrams and 29,678 trigrams. News text rarely contains everyday phrases, so on the current database (measured with the eval tool from Task 1):

- **Typos: 34/39.** "helo" → "he", "heyy" → "he", "thanls" → "than", "tru" → "try", "tirde" → "fire".
- **Next-word predictions: 12/25.** After "where are" the bar offers "not / the / a", not "you". After "on my" it offers "own / phone / life", not "way". After "happy" it offers "to / with / and", not "birthday".

The second number is the main thing this plan should move.

Three facts about the data that the new build must respect:

- **Absolute count thresholds.** `AkkharaKit/TypingRules.swift` → `isEnglishContext` treats a previous word as English only if its unigram count is ≥ 100, or ≥ 2000 when the word is also a romanised Khmer spelling (e.g. "you", "do"). The current total of all English unigram counts is 5,592,506. The builder therefore scales every count so the total is 5,600,000 (`TARGET_TOTAL`).
- **Memory.** The keyboard extension builds an in-memory search tree over every English unigram and has a small memory limit. Keep at most 30,000 rows per n-gram order (`--max-rows 30000`, the default).
- **Sentence-start rows.** In today's data, `"<s>"`, `"<s> <s>"` and `"<s> <s> <s>"` all hold the total word count (5,609,995). The builder keeps `"<s>"` as the total word count (the unigram denominator) but sets `"<s> <s>"` and `"<s> <s> <s>"` to the **sentence count**. That's the correct denominator for "word at a sentence start" in `CorrectionRanker.rank`, so sentence-start corrections will lean more on context than they do today. This change is intended. `evaluate.py` models it, so its scores already include the effect.

## Global Constraints

- Python: standard library only. No `pip install`. Run tests with `python3 -m unittest discover -s tools/english_ngrams -v` from the repository root.
- Never name a Python module after a standard-library module (`tokenize.py`, `token.py`, `string.py`, `types.py`, …): it breaks `unittest`. This plan uses `text_tokens.py` for that reason.
- Never modify rows with `lang = 0` (Khmer). Every task that writes the database verifies this.
- At most 30,000 rows per `gram` for `lang = 1`, plus the three `<s>` rows.
- `TARGET_TOTAL = 5_600_000`.
- Do not change any Swift file. If a Swift test fails after the rebuild, stop and report to the human; do not edit tests or Swift code to make it pass.
- Downloading any file needs the human's explicit approval first (name, source URL, size). Corpus files live in `build/corpus/`, which `.gitignore` already ignores; never commit them.
- Ship gate: `evaluate.py` must pass at least 36/39 typos **and** 20/25 next words (baseline 34/39 and 12/25), **no typo case that passes today may fail**, and the full Swift test suite must pass. The human set these; the agent may not change them.
- Profanity (decided by the human, 2026-09-27): **never predict, don't punish typing.** Words on the LDNOOBW English list stay in the dictionary, so typing one is never "corrected" and its typos still get fixed, but no n-gram that *predicts* one is kept, so the bar never volunteers one. This is `build.py --never-predict`.
- Commit directly on `main` (the project's convention). Commit messages: short imperative subject, no attribution trailer lines.
- The database is a 15 MB binary tracked in git; commit it only in Task 6, once, after every gate passes.

## Review Focus

1. **Subtitle markup and dialogue dashes** (`<i>`, `{\an8}`, `- Hey`) must not become words; an `<i>` tag once turned into the word "i". Pinned by `test_drops_markup_dashes_and_quotes` in Task 2.
2. **Pre-tokenised corpora** ("don 't", "it 's"): if the downloaded text has spaces before apostrophes, contractions split into junk words ("don", "t"). Task 5 checks the smoke-build unigrams for `'t'`, `'s'`, `'ll'`, `'ve'`, `'re'`, `'nt'` and requires `don't` in the top 200.
3. **Profanity and slurs** in subtitle text would become next-word predictions ("what the …"). `--never-predict` (tested in Task 3 by `test_never_predict_keeps_the_word_but_drops_ngrams_that_predict_it`) drops every n-gram that ends in a listed word and keeps the word itself.
4. **Scale drift**: a corpus of a different size changes absolute counts, which silently changes `isEnglishContext`. Pinned by the `TARGET_TOTAL` tests in Task 3 and the threshold report in Tasks 5–6 (you, do, to, me, is, it, so, be, can must each be ≥ 2000).
5. **A capped build that only reads the start of the corpus**: subtitle dumps are ordered by film, so `--max-sentences` alone would sample a few decades of cinema. Task 4 Step 6 samples OpenSubtitles evenly with `awk` before any build, and Task 5 uses `--sample-every` (pinned by `test_every_nth_line_samples_the_whole_file` in Task 3). The full build reads the sample and Tatoeba completely.

Also checked by a task but less likely: non-English lines (under 2% non-ASCII unigrams, Task 5), and the n-gram table growing without bound on a huge corpus (`test_prune_halves_the_tables_dropping_the_rarest`, Task 3).

---

## File Structure

- Create `tools/english_ngrams/evaluate.py`: scores a database on typo corrections and next-word predictions. Python ports of the Swift ranking.
- Create `tools/english_ngrams/typo_cases.tsv`: 39 typos (context, typed, expected).
- Create `tools/english_ngrams/next_word_cases.tsv`: 25 contexts with their acceptable next words.
- Create `tools/english_ngrams/test_evaluate.py`
- Create `tools/english_ngrams/text_tokens.py`: raw text → sentences of tokens.
- Create `tools/english_ngrams/test_text_tokens.py`
- Create `tools/english_ngrams/build.py`: counts n-grams and rewrites the English rows.
- Create `tools/english_ngrams/test_build.py`
- Delete `tools/clean_english_ngrams.py` in Task 6. It removed junk from the old news data, and the new tokenizer never produces that junk.
- Modify `AkkharaKeyboardExtension/akkhara.sqlite` (English rows only) in Task 6.
- Modify `NOTICE` in Task 6: credit the corpus.

---

### Task 1: Evaluation harness

**Files:**
- Create: `tools/english_ngrams/evaluate.py`
- Create: `tools/english_ngrams/typo_cases.tsv`
- Create: `tools/english_ngrams/next_word_cases.tsv`
- Test: `tools/english_ngrams/test_evaluate.py`

**Interfaces:**
- Produces: `python3 tools/english_ngrams/evaluate.py <db> [--min-typos N] [--min-next-words M]`. It prints `TYPO FAIL …` and `NEXT FAIL …` lines, then `typos: X/39 pass`, `next words: Y/25 pass`, then the isEnglishContext counts. It exits 1 when X < N or Y < M.

- [ ] **Step 1: Write the test file** `tools/english_ngrams/test_evaluate.py`:

```python
import os
import sqlite3
import tempfile
import unittest

import evaluate as ev


def make_db(tmp, rows):
    path = os.path.join(tmp, "test.sqlite")
    db = sqlite3.connect(path)
    db.execute("CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT)")
    db.executemany("INSERT INTO ngram VALUES (?, ?, ?, 1, ?)", rows)
    db.commit()
    db.close()
    return path


class EvaluateTests(unittest.TestCase):

    def test_distance_is_keyboard_aware(self):
        self.assertEqual(ev.distance("yui", "yui"), 0)
        self.assertEqual(ev.distance("tp", "to"), 1)    # p and o are neighbours
        self.assertEqual(ev.distance("tq", "to"), 2)    # q and o are not
        self.assertEqual(ev.distance("dont", "don't"), 1)
        self.assertEqual(ev.distance("thsi", "this"), 2)  # a swap is two edits here…

    def test_swaps_are_offered_as_one_edit(self):
        self.assertIn("this", ev.adjacent_swaps("thsi"))  # …and one edit here
        self.assertNotIn("thsi", ev.adjacent_swaps("thsi"))

    def test_context_decides_between_corrections(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = make_db(tmp, [
                ("<s>", 1000, 1, ""), ("<s> <s>", 100, 2, ""),
                ("i", 300, 1, "I"), ("you", 200, 1, ""), ("do", 50, 1, ""),
                ("<s> do", 40, 2, ""), ("<s> do you", 30, 3, ""), ("<s> do i", 5, 3, ""),
            ])
            model = ev.Model(path)
            self.assertEqual(ev.top_correction(model, "<s>", "do", "yui"), "you")
            # Without a known context the commoner "I" wins.
            self.assertEqual(ev.top_correction(model, "x", "y", "yui"), "I")

    def test_next_words_take_trigrams_then_bigrams(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = make_db(tmp, [
                ("thank you", 50, 2, ""), ("thank god", 60, 2, ""), ("thank goodness", 5, 2, ""),
                ("<s> thank you", 40, 3, ""), ("<s> thank u", 1, 3, ""),
                ("thank you very", 9, 3, ""),  # longer continuations are ignored
            ])
            model = ev.Model(path)
            self.assertEqual(ev.top_next_words(model, "<s>", "thank"), ["you", "u", "god"])
            self.assertEqual(ev.top_next_words(model, "x", "thank"), ["god", "you", "goodness"])

    def test_scores_count_passes_and_report_failures(self):
        with tempfile.TemporaryDirectory() as tmp:
            model = ev.Model(make_db(tmp, [("<s>", 1000, 1, ""), ("you", 200, 1, ""), ("thank you", 5, 2, "")]))
            passed, failures = ev.evaluate_typos(model, [("x", "y", "yuo", "you"), ("x", "y", "zzzz", "the")])
            self.assertEqual((passed, failures), (1, [(("x", "y", "zzzz", "the"), None)]))
            passed, failures = ev.evaluate_next_words(model, [("<s>", "thank", "you|u"), ("how", "are", "you")])
            self.assertEqual((passed, failures), (1, [(("how", "are", "you"), [])]))

    def test_the_shipped_case_files_parse(self):
        typos = ev.load_cases(ev.TYPO_CASES)
        nexts = ev.load_cases(ev.NEXT_WORD_CASES)
        self.assertGreaterEqual(len(typos), 30)
        self.assertTrue(all(len(c) == 4 for c in typos))
        self.assertGreaterEqual(len(nexts), 20)
        self.assertTrue(all(len(c) == 3 for c in nexts))


if __name__ == "__main__":
    unittest.main()
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `python3 -m unittest discover -s tools/english_ngrams -v`
Expected: `ModuleNotFoundError: No module named 'evaluate'`.

- [ ] **Step 3: Create the two case files.** Columns are separated by one TAB character, not spaces; copy-pasting can silently turn tabs into spaces.

`tools/english_ngrams/typo_cases.tsv`:

```
# prevOne	prevTwo	typed	expected   (context words lowercase, "<s>" = sentence start)
<s>	do	yui	you
<s>	i	dont	don't
<s>	<s>	teh	the
i	saw	teh	the
do	you	wnat	want
<s>	<s>	helo	hello
<s>	you	tbjnk	think
<s>	<s>	thsi	this
is	it	tru	true
i	want	ot	to
<s>	i	cant	can't
<s>	<s>	im	i'm
want	me	tp	to
<s>	<s>	whay	what
see	you	tomorow	tomorrow
<s>	i	hve	have
<s>	<s>	waht	what
i	love	yuo	you
<s>	how	aer	are
<s>	i	thnik	think
it	was	goood	good
<s>	<s>	thanls	thanks
<s>	we	shoudl	should
<s>	i	ahve	have
<s>	<s>	becuase	because
in	the	mornign	morning
<s>	<s>	pleae	please
<s>	i	woudl	would
can	you	hlep	help
<s>	<s>	heyy	hey
<s>	i	kbow	know
<s>	this	si	is
one	of	teh	the
<s>	<s>	gppd	good
<s>	<s>	thabks	thanks
how	are	uou	you
<s>	see	yoy	you
<s>	i'm	tirde	tired
<s>	<s>	sorru	sorry
```

`tools/english_ngrams/next_word_cases.tsv`:

```
# prevOne	prevTwo	expected (any of the |-separated words among the bar's first 3 predictions)
<s>	thank	you
how	are	you
see	you	later|soon|tomorrow|there
i	don't	know
what	are	you
<s>	good	morning|night|luck
let	me	know
i	love	you
talk	to	you
on	my	way
<s>	happy	birthday
i'm	so	sorry
nice	to	meet|see
i	miss	you
<s>	no	problem|way
are	you	okay|sure|ok|going
where	are	you
i	don't	think|want|have
<s>	what's	up|going|wrong|the
can	you	help|please|tell|come
<s>	see	you
<s>	sounds	good|great
i'll	be	there|back|fine
have	a	good|nice|great
call	me	back|when|later
```

Check: `grep -c $'\t' tools/english_ngrams/typo_cases.tsv tools/english_ngrams/next_word_cases.tsv` must print `…typo_cases.tsv:40` and `…next_word_cases.tsv:26`.

- [ ] **Step 4: Create** `tools/english_ngrams/evaluate.py`:

```python
#!/usr/bin/env python3
"""Score an akkhara.sqlite's English data, without Xcode.

    python3 tools/english_ngrams/evaluate.py AkkharaKeyboardExtension/akkhara.sqlite

Two scores, each a Python port of the keyboard's Swift code. If that code
changes, change the port to match; the Swift tests (CorrectionRankerTests)
remain the authority.

  typos        typo_cases.tsv: is the auto-correction the expected word?
               Port of CorrectionRanker.rank + Levenshtein.distance, as used
               by SuggestionProvider.autocorrection.
  next words   next_word_cases.tsv: is an expected word among the bar's first
               3 predictions after two context words? Port of
               AkkharaDictionary.nextWords (trigram tier, then bigram tier,
               each by count).

Prints each failing case, both pass counts, and the counts
TypingRules.isEnglishContext compares with its 100 / 2000 thresholds. With
--min-typos / --min-next-words, exits 1 when a score is below the minimum.
"""
import argparse
import os
import sqlite3
import sys

ENGLISH = 1
HERE = os.path.dirname(os.path.abspath(__file__))
TYPO_CASES = os.path.join(HERE, "typo_cases.tsv")
NEXT_WORD_CASES = os.path.join(HERE, "next_word_cases.tsv")
BAR_SLOTS = 3

# AkkharaKit/Levenshtein.swift's QWERTY neighbours (symmetrised there too).
_ROWS = {"q": "wa", "w": "esaq", "e": "rdsw", "r": "tfde", "t": "ygfr", "y": "uhgti", "u": "ijhy",
         "i": "okjuy", "o": "plki", "p": "lo", "a": "qwsz", "s": "wedxza", "d": "erfcxs",
         "f": "rtgvcd", "g": "tyhbvf", "h": "yujnbg", "j": "uikmnh", "k": "iolmj", "l": "opk",
         "z": "asx", "x": "sdcz", "c": "dfvx", "v": "fgbc", "b": "ghnv", "n": "hjmb", "m": "jkn"}
NEIGHBOURS = {k: set(v) for k, v in _ROWS.items()}
for _k, _v in _ROWS.items():
    for _c in _v:
        NEIGHBOURS.setdefault(_c, set()).add(_k)

# Words isEnglishContext needs >= 2000 (also roman Khmer) or >= 100 (English only).
THRESHOLD_WORDS = ["you", "do", "to", "me", "is", "it", "so", "be", "can", "mean", "ban", "want"]


def distance(a, b):
    """Levenshtein.distance: substitution 1 for neighbouring keys, else 2."""
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            sub = 0 if ca == cb else 1 if cb in NEIGHBOURS.get(ca, ()) else 2
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + sub))
        prev = cur
    return prev[-1]


def adjacent_swaps(word):
    return {word[:i] + word[i + 1] + word[i] + word[i + 2:]
            for i in range(len(word) - 1) if word[i] != word[i + 1]}


class Model:
    def __init__(self, db_path):
        self.db = sqlite3.connect(db_path)
        self.unigrams = {k: o for k, o in self.db.execute(
            "SELECT keyword, other FROM ngram WHERE lang = ? AND gram = 1 AND keyword != '<s>'", (ENGLISH,))}
        self._counts = {}

    def count(self, key):
        if key not in self._counts:
            row = self.db.execute("SELECT count FROM ngram WHERE lang = ? AND keyword = ?",
                                  (ENGLISH, key)).fetchone()
            self._counts[key] = row[0] if row else None
        return self._counts[key]

    def continuations(self, context, gram, limit):
        """(word, count) after `context` in `gram`-word rows, most frequent first."""
        prefix = context + " "
        rows = self.db.execute(
            "SELECT keyword, count FROM ngram WHERE lang = ? AND gram = ? AND keyword >= ? AND keyword < ? "
            "ORDER BY count DESC LIMIT ?", (ENGLISH, gram, prefix, prefix + "￿", limit))
        return [(k[len(prefix):], c) for k, c in rows]


def top_correction(model, one, two, typed):
    """The keyboard's auto-correction of `typed` after `one two`, or None."""
    tolerance = min(1 if len(typed) <= 2 else 2 if len(typed) <= 4 else 3, 2)
    candidates = {w: d for w in model.unigrams
                  if abs(len(w) - len(typed)) <= tolerance and (d := distance(w, typed)) <= tolerance}
    for swap in adjacent_swaps(typed):
        if swap in model.unigrams:
            candidates[swap] = 1
    tri_context, bi_context, uni_context = model.count(f"{one} {two}"), model.count(two), model.count("<s>")
    scored = []
    for word, d in candidates.items():
        weight = [1.0, 0.95, 0.1, 0.01][min(d, 3)]
        if d == 0 or ("'" in word and word.replace("'", "") == typed):
            score = 1.0
        elif tri_context and (c := model.count(f"{one} {two} {word}")):
            score = weight * c / tri_context
        elif bi_context and (c := model.count(f"{two} {word}")):
            score = 0.4 * weight * c / bi_context
        elif uni_context and (c := model.count(word)):
            score = 0.16 * weight * c / uni_context
        else:
            score = 0.0
        scored.append((score, model.unigrams[word] or word))
    scored.sort(key=lambda s: -s[0])
    return next((w for _, w in scored if w.lower() != typed.lower()), None)


def top_next_words(model, one, two, limit=BAR_SLOTS):
    """The keyboard's first `limit` next-word predictions after `one two`."""
    results, seen = [], set()
    for gram, context in ((3, f"{one} {two}"), (2, two)):
        for word, _ in model.continuations(context, gram, limit * 3):
            if len(results) < limit and word and word != "<s>" and " " not in word \
                    and word.lower() not in seen:
                seen.add(word.lower())
                results.append(word)
    return results


def load_cases(path):
    with open(path, encoding="utf-8") as f:
        return [tuple(line.rstrip("\n").split("\t")) for line in f
                if line.strip() and not line.startswith("#")]


def evaluate_typos(model, cases):
    """(number passing, [(case, got)] for the failures)."""
    failures = []
    for one, two, typed, expected in cases:
        got = top_correction(model, one, two, typed)
        if (got or "").lower() != expected.lower():
            failures.append(((one, two, typed, expected), got))
    return len(cases) - len(failures), failures


def evaluate_next_words(model, cases):
    """(number passing, [(case, predictions)] for the failures)."""
    failures = []
    for one, two, expected in cases:
        got = top_next_words(model, one, two)
        if not set(expected.split("|")) & {w.lower() for w in got}:
            failures.append(((one, two, expected), got))
    return len(cases) - len(failures), failures


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("db")
    parser.add_argument("--min-typos", type=int, default=0)
    parser.add_argument("--min-next-words", type=int, default=0)
    args = parser.parse_args(argv)

    model = Model(args.db)
    typo_cases, next_cases = load_cases(TYPO_CASES), load_cases(NEXT_WORD_CASES)
    typos, typo_failures = evaluate_typos(model, typo_cases)
    nexts, next_failures = evaluate_next_words(model, next_cases)
    for (one, two, typed, expected), got in typo_failures:
        print(f"TYPO FAIL  {one} {two} {typed!r}: got {got!r}, want {expected!r}")
    for (one, two, expected), got in next_failures:
        print(f"NEXT FAIL  {one} {two} …: got {got}, want one of {expected.split('|')}")
    print(f"typos: {typos}/{len(typo_cases)} pass")
    print(f"next words: {nexts}/{len(next_cases)} pass")
    print("isEnglishContext counts (>= 2000 if also roman Khmer, else >= 100):")
    print("  " + ", ".join(f"{w}={model.count(w)}" for w in THRESHOLD_WORDS))
    if typos < args.min_typos or nexts < args.min_next_words:
        sys.exit(f"below the minimum: typos {typos} (need {args.min_typos}), "
                 f"next words {nexts} (need {args.min_next_words})")


if __name__ == "__main__":
    main()
```

- [ ] **Step 5: Run the tests**

Run: `python3 -m unittest discover -s tools/english_ngrams -v`
Expected: `Ran 6 tests` … `OK`.

- [ ] **Step 6: Record the baseline on the current database**

Run: `python3 tools/english_ngrams/evaluate.py AkkharaKeyboardExtension/akkhara.sqlite`
Expected: 5 `TYPO FAIL` lines (helo, tru, thanls, heyy, tirde), 13 `NEXT FAIL` lines, then

```
typos: 34/39 pass
next words: 12/25 pass
isEnglishContext counts (>= 2000 if also roman Khmer, else >= 100):
  you=18168, do=6283, to=162200, me=4543, is=55735, it=39441, so=10418, be=27924, can=12678, mean=799, ban=341, want=3348
```

If the numbers differ, stop and report: either the port has drifted from the Swift code, or the database isn't the one this plan was written against (commit `d25179e`).

- [ ] **Step 7: Commit**

```bash
git add tools/english_ngrams/evaluate.py tools/english_ngrams/typo_cases.tsv tools/english_ngrams/next_word_cases.tsv tools/english_ngrams/test_evaluate.py
git commit -m "Add an eval of English corrections and predictions for n-gram databases"
```

---

### Task 2: Tokenizer

**Files:**
- Create: `tools/english_ngrams/text_tokens.py`
- Test: `tools/english_ngrams/test_text_tokens.py`

**Interfaces:**
- Produces: `NUM = "<num>"` and `sentences(line: str) -> Iterator[list[str]]`. It yields each sentence of a raw text line as a list of tokens. Tokens keep their case; numbers become `"<num>"`.

- [ ] **Step 1: Write the test file** `tools/english_ngrams/test_text_tokens.py`:

```python
import unittest

from text_tokens import sentences


class TokenizeTests(unittest.TestCase):

    def test_keeps_apostrophes_and_hyphens_inside_words(self):
        self.assertEqual(list(sentences("I don't want a long-term plan")),
                         [["I", "don't", "want", "a", "long-term", "plan"]])

    def test_folds_curly_apostrophes(self):
        self.assertEqual(list(sentences("It’s fine")), [["It's", "fine"]])

    def test_numbers_become_one_token_with_their_suffix(self):
        # The old corpus split "5th" into "5" + "th", and "th" then beat "the".
        self.assertEqual(list(sentences("On the 5th, 1,000 people paid 3.5")),
                         [["On", "the", "<num>", "<num>", "people", "paid", "<num>"]])

    def test_splits_sentences_on_terminal_punctuation(self):
        self.assertEqual(list(sentences("Hello there. How are you? Fine!")),
                         [["Hello", "there"], ["How", "are", "you"], ["Fine"]])

    def test_drops_markup_dashes_and_quotes(self):
        self.assertEqual(list(sentences('- <i>"Hey," she said.</i> {\\an8}')),
                         [["Hey", "she", "said"]])

    def test_leading_and_trailing_apostrophes_are_not_part_of_words(self):
        self.assertEqual(list(sentences("'Cause we're rockin'")),
                         [["Cause", "we're", "rockin"]])

    def test_blank_lines_yield_nothing(self):
        self.assertEqual(list(sentences("  ... ")), [])


if __name__ == "__main__":
    unittest.main()
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `python3 -m unittest discover -s tools/english_ngrams -v`
Expected: `ModuleNotFoundError: No module named 'text_tokens'`.

- [ ] **Step 3: Create** `tools/english_ngrams/text_tokens.py`:

```python
"""Split raw English text into sentences of n-gram tokens.

Tokens follow the keyboard's n-gram conventions (AkkharaKit/CorrectionRanker.swift
`tokenize`): words keep their case here (build.py lowercases them and records
the usual capitalisation), internal apostrophes and hyphens are kept (don't,
long-term), curly apostrophes fold to ', and any token starting with a digit
(5th, 1990s, 3.5) collapses to "<num>". Everything else is dropped.
"""
import re

NUM = "<num>"

# A word: letters, optionally joined by ' or - to more letters. Digits start a
# number token that swallows trailing letters (5th) and inner . , (3.5, 1,000).
_TOKEN = re.compile(r"[0-9][0-9.,]*[^\W_]*|[^\W\d_]+(?:['-][^\W\d_]+)*")
_SENTENCE_END = re.compile(r"(?<=[.!?])\s+")
# Subtitle markup: HTML tags (<i>) and SSA override blocks ({\an8}).
_MARKUP = re.compile(r"<[^>]*>|\{[^}]*\}")
_CURLY = str.maketrans({"’": "'", "‘": "'"})


def sentences(line):
    """Yield each sentence of `line` as a list of surface tokens (case kept)."""
    line = _MARKUP.sub(" ", line).translate(_CURLY)
    for part in _SENTENCE_END.split(line):
        tokens = [NUM if t[0].isdigit() else t for t in _TOKEN.findall(part)]
        if tokens:
            yield tokens
```

- [ ] **Step 4: Run the tests**

Run: `python3 -m unittest discover -s tools/english_ngrams -v`
Expected: `Ran 13 tests` … `OK`.

- [ ] **Step 5: Commit**

```bash
git add tools/english_ngrams/text_tokens.py tools/english_ngrams/test_text_tokens.py
git commit -m "Add an English corpus tokenizer for the n-gram build"
```

---

### Task 3: Builder

**Files:**
- Create: `tools/english_ngrams/build.py`
- Test: `tools/english_ngrams/test_build.py`

**Interfaces:**
- Consumes: `text_tokens.NUM` and `text_tokens.sentences` from Task 2.
- Produces: `python3 tools/english_ngrams/build.py --db <sqlite> [--max-rows 30000] [--max-sentences N] [--sample-every K] [--never-predict words.txt] <corpus files…>`. It rewrites the English rows of `<sqlite>` in place and prints `S sentences, W words -> U unigrams, B bigrams, T trigrams`.

- [ ] **Step 1: Write the test file** `tools/english_ngrams/test_build.py`:

```python
import os
import sqlite3
import tempfile
import unittest
from collections import Counter

import build
from text_tokens import sentences

CORPUS = [
    "I don't know. Do you want me to go?",
    "Do you want tea? I do.",
    "We watched TV in London. Then I went home at 5.",
]

NUMBERS = "zero one two three four five six seven eight nine".split()


def corpus():
    return (tokens for line in CORPUS for tokens in sentences(line))


class BuildTests(unittest.TestCase):

    def rows(self, max_rows=100):
        words, forms, total, sentence_count = build.count_words(corpus())
        vocab = {w for w in words if w != "<num>"}
        bigrams, trigrams = build.count_ngrams(corpus(), vocab)
        rows = build.build_rows(words, forms, total, sentence_count, bigrams, trigrams, max_rows)
        return {(k, g): (c, o) for k, c, g, o in rows}, total

    def test_sentence_start_rows_hold_the_totals(self):
        rows, total = self.rows()
        scale = build.TARGET_TOTAL / total
        self.assertEqual(rows[("<s>", 1)][0], build.TARGET_TOTAL)
        self.assertEqual(rows[("<s> <s>", 2)][0], round(6 * scale))  # six sentences
        self.assertEqual(rows[("<s> <s> <s>", 3)][0], round(6 * scale))

    def test_counts_are_scaled_to_the_target_total(self):
        rows, total = self.rows()
        scale = build.TARGET_TOTAL / total
        self.assertEqual(rows[("you", 1)][0], round(2 * scale))
        self.assertEqual(rows[("do you", 2)][0], round(2 * scale))
        self.assertEqual(rows[("<s> do you", 3)][0], round(2 * scale))
        self.assertEqual(rows[("<s> <s> do", 3)][0], round(2 * scale))

    def test_keywords_are_lowercase_with_the_usual_form_in_other(self):
        rows, _ = self.rows()
        self.assertEqual(rows[("i", 1)][1], "I")
        self.assertEqual(rows[("tv", 1)][1], "TV")
        self.assertEqual(rows[("london", 1)][1], "London")
        self.assertEqual(rows[("want", 1)][1], "")
        # Only ever seen first in a sentence: no evidence it's capitalised.
        self.assertEqual(rows[("then", 1)][1], "")

    def test_numbers_are_context_but_never_predicted(self):
        rows, _ = self.rows()
        self.assertNotIn(("<num>", 1), rows)
        self.assertNotIn(("at <num>", 2), rows)

    def test_ngrams_outside_the_vocabulary_are_skipped(self):
        words, forms, total, sentence_count = build.count_words(corpus())
        bigrams, trigrams = build.count_ngrams(corpus(), {"do", "you", "want"})
        self.assertEqual(set(bigrams), {"<s> do", "do you", "you want"})
        self.assertEqual(set(trigrams), {"<s> <s> do", "<s> do you", "do you want"})

    def test_max_rows_keeps_the_most_frequent(self):
        rows, _ = self.rows(max_rows=2)
        unigrams = {k for k, g in rows if g == 1 and k != "<s>"}
        self.assertEqual(unigrams, {"i", "do"})  # 3× each; every other word ≤ 2×

    def test_prune_halves_the_tables_dropping_the_rarest(self):
        # Entries seen twice fill the cap: dropping only singletons would leave
        # it full and re-scan all of it after every sentence.
        bigrams = Counter({f"b{i}": 2 for i in range(30)} | {"do you": 9})
        trigrams = Counter({f"t{i}": 1 for i in range(30)} | {"<s> do you": 7})
        build.prune([bigrams, trigrams], max_entries=40)
        self.assertLessEqual(len(bigrams) + len(trigrams), 20)
        self.assertEqual(bigrams["do you"], 9)
        self.assertEqual(trigrams["<s> do you"], 7)

    def test_memory_bound_keeps_the_frequent_and_stays_under_the_cap(self):
        sents = [["do", "you", "want"]] * 50 + [[f"a{i}", f"b{i}"] for i in range(200)]
        vocab = {w for s in sents for w in s}
        bigrams, trigrams = build.count_ngrams(iter(sents), vocab, max_entries=40)
        self.assertLessEqual(len(bigrams) + len(trigrams), 40)
        self.assertEqual(bigrams["do you"], 50)
        self.assertEqual(trigrams["<s> do you"], 50)

    def test_every_nth_line_samples_the_whole_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            text = os.path.join(tmp, "corpus.txt")
            with open(text, "w") as f:
                f.write("\n".join(f"{w} here" for w in NUMBERS))
            got = [s[0] for s in build.corpus_sentences([text], sample_every=3)]
            self.assertEqual(got, ["zero", "three", "six", "nine"])
            got = [s[0] for s in build.corpus_sentences([text], max_sentences=2, sample_every=3)]
            self.assertEqual(got, ["zero", "three"])

    def test_write_replaces_english_and_keeps_khmer(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "test.sqlite")
            db = sqlite3.connect(path)
            db.execute("CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT)")
            db.executemany("INSERT INTO ngram VALUES (?, ?, ?, ?, ?)",
                           [("ខ្ញុំ", 5, 1, 0, ""), ("old", 9, 1, 1, "")])
            db.commit()
            db.close()
            build.write_english(path, [("new", 3, 1, "New")])
            db = sqlite3.connect(path)
            self.assertEqual(sorted(db.execute("SELECT keyword, count, gram, lang, other FROM ngram")),
                             [("new", 3, 1, 1, "New"), ("ខ្ញុំ", 5, 1, 0, "")])
            db.close()

    def test_main_builds_from_a_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            text = os.path.join(tmp, "corpus.txt")
            with open(text, "w") as f:
                f.write("\n".join(CORPUS))
            path = os.path.join(tmp, "test.sqlite")
            db = sqlite3.connect(path)
            db.execute("CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT)")
            db.close()
            build.main(["--db", path, text])
            db = sqlite3.connect(path)
            self.assertEqual(db.execute("SELECT count FROM ngram WHERE keyword = '<s>'").fetchone(),
                             (build.TARGET_TOTAL,))
            db.close()

    def test_never_predict_keeps_the_word_but_drops_ngrams_that_predict_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            text = os.path.join(tmp, "corpus.txt")
            with open(text, "w") as f:
                f.write("\n".join(CORPUS + ["Tea is good."]))
            excluded = os.path.join(tmp, "exclude.txt")
            with open(excluded, "w") as f:
                f.write("Tea\n\nlong phrase\n")
            path = os.path.join(tmp, "test.sqlite")
            db = sqlite3.connect(path)
            db.execute("CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT)")
            db.close()
            build.main(["--db", path, "--never-predict", excluded, text])
            db = sqlite3.connect(path)
            # Still a word: typing it isn't "corrected", and its typos are fixed.
            self.assertEqual(db.execute("SELECT COUNT(*) FROM ngram WHERE keyword = 'tea'").fetchone(), (1,))
            # Never offered after other words ("want tea", "you want tea")…
            self.assertEqual(db.execute("SELECT COUNT(*) FROM ngram WHERE keyword LIKE '% tea'").fetchone(), (0,))
            # …but still usable as context for the words after it.
            self.assertEqual(db.execute("SELECT COUNT(*) FROM ngram WHERE keyword = 'tea is'").fetchone(), (1,))
            db.close()

if __name__ == "__main__":
    unittest.main()
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `python3 -m unittest discover -s tools/english_ngrams -v`
Expected: `ModuleNotFoundError: No module named 'build'`.

- [ ] **Step 3: Create** `tools/english_ngrams/build.py`:

```python
#!/usr/bin/env python3
"""Rebuild the English (lang = 1) n-grams of akkhara.sqlite from plain text.

    python3 tools/english_ngrams/build.py --db AkkharaKeyboardExtension/akkhara.sqlite \
        build/corpus/*.txt.gz

Input files hold raw English text (.txt, .txt.gz or .txt.bz2), any number of
sentences per line. Two passes: the first counts words and picks the
vocabulary, the second counts bigrams and trigrams made only of vocabulary
words. Khmer rows (lang = 0) are never touched.

Row conventions the keyboard relies on (AkkharaKit/CorrectionRanker.swift):
  - keywords are lowercase, words joined by one space, "<num>" for numbers;
  - `other` holds a word's usual capitalisation when it isn't lowercase (I, TV);
  - "<s>" (gram 1) is the total word count, the unigram denominator;
  - "<s> <s>" (gram 2) and "<s> <s> <s>" (gram 3) are the sentence count, the
    denominator for "<s> w" and "<s> <s> w" (a word at a sentence start);
  - counts are scaled so the total is TARGET_TOTAL, because
    TypingRules.isEnglishContext compares raw counts with 100 and 2000.
"""
import argparse
import bz2
import gzip
import sqlite3
import sys
from collections import Counter
from itertools import islice

from text_tokens import NUM, sentences

ENGLISH = 1
START = "<s>"
# The old news corpus's total; keeps isEnglishContext's thresholds meaning the same.
TARGET_TOTAL = 5_600_000


def read_lines(paths):
    for path in paths:
        opener = gzip.open if path.endswith(".gz") else bz2.open if path.endswith(".bz2") else open
        with opener(path, "rt", encoding="utf-8", errors="replace") as f:
            yield from f


def corpus_sentences(paths, max_sentences=None, sample_every=1):
    """The sentences of every `sample_every`-th line of `paths`, up to `max_sentences`.

    Sampling lines across the whole corpus, rather than stopping at its head,
    keeps a capped build representative: subtitle dumps are ordered by film.
    """
    n = 0
    for index, line in enumerate(read_lines(paths)):
        if index % sample_every:
            continue
        for tokens in sentences(line):
            yield tokens
            n += 1
            if max_sentences is not None and n >= max_sentences:
                return
            if n % 1_000_000 == 0:
                print(f"  {n:,} sentences", file=sys.stderr)


def count_words(sentence_iter):
    """Pass 1: (word counts, capitalisation counts, total words, sentences).

    Capitalisation is only counted away from a sentence's first word, where
    every word is capitalised whatever it usually looks like.
    """
    words, forms = Counter(), {}
    total = sentence_count = 0
    for tokens in sentence_iter:
        sentence_count += 1
        for i, token in enumerate(tokens):
            lower = token if token == NUM else token.lower()
            words[lower] += 1
            total += 1
            if i > 0 and token != NUM:
                forms.setdefault(lower, Counter())[token] += 1
    return words, forms, total, sentence_count


def usual_form(lower, form_counts):
    """The capitalisation to store in `other`, or "" when lowercase is usual."""
    if lower == "i":
        return "I"
    if not form_counts:
        return ""
    form, n = form_counts.most_common(1)[0]
    return form if form != lower and n * 2 >= sum(form_counts.values()) else ""


def count_ngrams(sentence_iter, vocab, never_predict=frozenset(), max_entries=20_000_000):
    """Pass 2: bigram and trigram counts over `vocab`, padded with "<s>".

    An n-gram with a word outside the vocabulary is skipped, as is one that
    predicts a number or a `never_predict` word (it may still be context). When the tables pass `max_entries`, `prune` drops the
    rarest to bound memory.
    """
    known = vocab | {START, NUM}
    bigrams, trigrams = Counter(), Counter()
    for tokens in sentence_iter:
        padded = [START, START] + [t if t == NUM else t.lower() for t in tokens]
        for i in range(2, len(padded)):
            w = padded[i]
            if w == NUM or w not in known or w in never_predict:
                continue
            a, b = padded[i - 2], padded[i - 1]
            if b in known:
                bigrams[f"{b} {w}"] += 1
                if a in known:
                    trigrams[f"{a} {b} {w}"] += 1
        if len(bigrams) + len(trigrams) > max_entries:
            prune([bigrams, trigrams], max_entries)
    return bigrams, trigrams


def prune(tables, max_entries):
    """Drop the rarest entries until `tables` hold at most half of `max_entries`.

    Seen-once entries go first, then seen-twice, and so on. Halving (not just
    getting under the cap) keeps prunes rare: each one scans every entry.
    Kept counts are slight undercounts of n-grams that were dropped and seen
    again, which only matters far below the top rows the build keeps.
    """
    floor = 1
    while sum(len(t) for t in tables) > max_entries // 2:
        for table in tables:
            for key in [k for k, c in table.items() if c <= floor]:
                del table[key]
        floor += 1


def build_rows(words, forms, total, sentence_count, bigrams, trigrams, max_rows):
    """(keyword, count, gram, other) rows, counts scaled to TARGET_TOTAL."""
    scale = TARGET_TOTAL / total

    def scaled(c):
        return round(c * scale)

    rows = [(START, scaled(total), 1, ""),
            (f"{START} {START}", scaled(sentence_count), 2, ""),
            (f"{START} {START} {START}", scaled(sentence_count), 3, "")]
    top_words = [(w, c) for w, c in words.most_common() if w != NUM][:max_rows]
    rows += [(w, scaled(c), 1, usual_form(w, forms.get(w))) for w, c in top_words]
    rows += [(k, scaled(c), 2, "") for k, c in bigrams.most_common(max_rows)]
    rows += [(k, scaled(c), 3, "") for k, c in trigrams.most_common(max_rows)]
    return [r for r in rows if r[1] >= 1]


def write_english(db_path, rows):
    """Replace every English row of `db_path` with `rows`; Khmer rows stay."""
    db = sqlite3.connect(db_path)
    db.execute("DELETE FROM ngram WHERE lang = ?", (ENGLISH,))
    db.executemany("INSERT INTO ngram (keyword, count, gram, lang, other) VALUES (?, ?, ?, ?, ?)",
                   [(k, c, g, ENGLISH, o) for k, c, g, o in rows])
    db.commit()
    db.execute("VACUUM")
    db.close()


def read_word_list(path):
    """Lowercase single words from `path`, ignoring blank lines and phrases."""
    if path is None:
        return set()
    with open(path, encoding="utf-8") as f:
        return {w for w in (line.strip().lower() for line in f) if w and " " not in w}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--db", required=True, help="akkhara.sqlite to update in place")
    parser.add_argument("--max-rows", type=int, default=30_000,
                        help="rows kept per n-gram order; the keyboard's memory is sized for 30000")
    parser.add_argument("--max-sentences", type=int, default=None,
                        help="stop after this many sentences (per pass)")
    parser.add_argument("--sample-every", type=int, default=1,
                        help="read only every Nth line, to spread --max-sentences over the whole corpus")
    parser.add_argument("--never-predict",
                        help="file of words (one per line), e.g. profanity, that stay in the dictionary "
                             "but are never offered as the next word")
    parser.add_argument("corpus", nargs="+")
    args = parser.parse_args(argv)

    print("pass 1: words", file=sys.stderr)
    words, forms, total, sentence_count = count_words(corpus_sentences(args.corpus, args.max_sentences, args.sample_every))
    if total == 0:
        sys.exit("no words found in the corpus")
    vocab = set(islice((w for w, _ in words.most_common() if w != NUM), args.max_rows))
    print("pass 2: bigrams and trigrams", file=sys.stderr)
    bigrams, trigrams = count_ngrams(corpus_sentences(args.corpus, args.max_sentences, args.sample_every), vocab,
                                     read_word_list(args.never_predict))
    rows = build_rows(words, forms, total, sentence_count, bigrams, trigrams, args.max_rows)
    write_english(args.db, rows)
    per_gram = Counter(g for _, _, g, _ in rows)
    print(f"{sentence_count:,} sentences, {total:,} words -> "
          f"{per_gram[1]:,} unigrams, {per_gram[2]:,} bigrams, {per_gram[3]:,} trigrams")


if __name__ == "__main__":
    main()
```

- [ ] **Step 4: Run the tests**

Run: `python3 -m unittest discover -s tools/english_ngrams -v`
Expected: `Ran 25 tests` … `OK`. The build tests also print `pass 1: words` / `pass 2: …` progress lines; that's normal.

- [ ] **Step 5: Check it leaves Khmer alone on the real database (throwaway copy)**

```bash
mkdir -p build/corpus
python3 -c "
import random
random.seed(1)
words = 'i you the a to what do know it is that we me this want go no here okay'.split()
with open('build/corpus/synthetic.txt', 'w') as f:
    for _ in range(100000):
        f.write(' '.join(random.choice(words) for _ in range(random.randint(3, 12))).capitalize() + '.\n')
"
cp AkkharaKeyboardExtension/akkhara.sqlite build/check.sqlite
python3 tools/english_ngrams/build.py --db build/check.sqlite build/corpus/synthetic.txt
sqlite3 build/check.sqlite "SELECT lang, COUNT(*) FROM ngram GROUP BY lang"
rm build/check.sqlite build/corpus/synthetic.txt
```

Expected: the last command prints `0|84295` (Khmer unchanged) and a small `1|…` count.

- [ ] **Step 6: Commit**

```bash
git add tools/english_ngrams/build.py tools/english_ngrams/test_build.py
git commit -m "Add a builder for the English n-grams from a text corpus"
```

---

### Task 4: Choose and download the corpus (human decision gate)

No code in this task. **Do not download anything before the human answers.**

- [ ] **Step 1: Check the candidate files exist and get their sizes** (HEAD requests only, nothing is downloaded):

```bash
curl -sIL https://downloads.tatoeba.org/exports/per_language/eng/eng_sentences.tsv.bz2 | grep -iE "^HTTP|content-length"
curl -sIL https://object.pouta.csc.fi/OPUS-OpenSubtitles/v2018/mono/en.txt.gz | grep -iE "^HTTP|content-length"
curl -sIL https://raw.githubusercontent.com/LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words/master/en | grep -iE "^HTTP|content-length"
```

If the OpenSubtitles URL doesn't return `200`, find the current English monolingual ("mono") plain-text download on https://opus.nlpl.eu/OpenSubtitles/corpus/version/OpenSubtitles and use that URL instead. Do not guess other URLs.

- [ ] **Step 2: Check free disk space**

Run: `df -h .`
The free space must be at least 3 times the total size of the files you'll download, since Tatoeba is decompressed once. If it isn't, include that in the question to the human.

- [ ] **Step 3: Ask the human** this question, filling in the sizes from Step 1. Wait for the answer.

**The corpus is already decided (by the human, 2026-09-27): use both OpenSubtitles 2018 English and Tatoeba English**, passed to the builder together. OpenSubtitles supplies volume and casual phrasing; Tatoeba supplies cleanly licensed everyday sentences (CC BY 2.0 FR). The human accepted OpenSubtitles' unclear licence (OPUS asks only for a citation) for this GPL-3.0 app. Don't ask about the corpus again. The never-predict list is also decided: the LDNOOBW English list (CC BY 4.0); see Global Constraints.

**May I download these three files?** List each file's name, URL and size: OpenSubtitles, Tatoeba and the LDNOOBW list.


- [ ] **Step 4: Download what was approved** into `build/corpus/`.

```bash
mkdir -p build/corpus
# OpenSubtitles: keep it compressed, the builder reads .gz directly
curl -L -o build/corpus/opensubtitles_en.txt.gz https://object.pouta.csc.fi/OPUS-OpenSubtitles/v2018/mono/en.txt.gz
# Tatoeba: the file is TSV (id, lang, text); keep only the text column
curl -L -o build/corpus/eng_sentences.tsv.bz2 https://downloads.tatoeba.org/exports/per_language/eng/eng_sentences.tsv.bz2
bzcat build/corpus/eng_sentences.tsv.bz2 | cut -f3 | gzip > build/corpus/tatoeba_en.txt.gz
# Never-predict list
curl -L -o build/corpus/never_predict_en.txt https://raw.githubusercontent.com/LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words/master/en
```

For the OpenSubtitles URL, use the one confirmed in Step 1.

- [ ] **Step 5: Look at the text**

```bash
gzip -dc build/corpus/opensubtitles_en.txt.gz | head -20
gzip -dc build/corpus/tatoeba_en.txt.gz | head -20
```

Expected: ordinary English sentences, one or more per line. If you see `don 't` or `it 's` (a space before the apostrophe), the text is pre-tokenised. Stop and tell the human; the tokenizer would split contractions.

- [ ] **Step 6: Sample OpenSubtitles down to about 20 million lines, spread across the whole file.** OpenSubtitles is ordered by film, so taking its first lines would skew the counts. Reading all of it would take many hours. Don't use `--sample-every` for this: it counts lines across *all* input files together, so it would also throw away most of Tatoeba.

```bash
gzip -dc build/corpus/opensubtitles_en.txt.gz | wc -l
```

That prints L; it takes a few minutes. Set K = max(1, L ÷ 20,000,000), rounded down, then:

```bash
gzip -dc build/corpus/opensubtitles_en.txt.gz | awk -v k=K '(NR - 1) % k == 0' | gzip > build/corpus/opensubtitles_sample.txt.gz
gzip -dc build/corpus/opensubtitles_sample.txt.gz | wc -l
gzip -dc build/corpus/tatoeba_en.txt.gz | wc -l
```

Expected: about 20 million lines in the sample (L ÷ K), and about 1.9 million for Tatoeba. Write down T = the sum of the two; Task 5 uses it. From here on, the corpus is exactly these two files: `build/corpus/opensubtitles_sample.txt.gz build/corpus/tatoeba_en.txt.gz`.

---

### Task 5: Smoke build on a copy

**Files:** none committed. Everything goes into `build/`.

- [ ] **Step 1: Build about 1,000,000 sentences into a copy and time it.** Set K = max(1, T ÷ 1,000,000), rounded down, using T from Task 4 Step 6. Here `--sample-every` counting across both files is what you want: it takes every Kth line of the pair, so the smoke build draws from both corpora in proportion.

```bash
cp AkkharaKeyboardExtension/akkhara.sqlite build/smoke.sqlite
time python3 tools/english_ngrams/build.py --db build/smoke.sqlite --max-sentences 1000000 --sample-every K \
    --never-predict build/corpus/never_predict_en.txt build/corpus/opensubtitles_sample.txt.gz build/corpus/tatoeba_en.txt.gz
```

Expected: a summary line with roughly 30,000 unigrams (fewer if the text is small), and a wall time. Throughput on this Mac was about 58,000 sentences per second over both passes on synthetic text; real text is slower. Use the measured time to estimate Task 6.

- [ ] **Step 2: Sanity queries**

```bash
sqlite3 build/smoke.sqlite "SELECT lang, gram, COUNT(*) FROM ngram GROUP BY lang, gram"
sqlite3 build/smoke.sqlite "SELECT keyword FROM ngram WHERE lang = 1 AND gram = 1 AND keyword IN ('t','s','ll','ve','re','nt','don')"
sqlite3 build/smoke.sqlite "SELECT COUNT(*) FROM (SELECT keyword FROM ngram WHERE lang = 1 AND gram = 1 ORDER BY count DESC LIMIT 200) WHERE keyword = 'don''t'"
python3 -c "
import sqlite3
rows = sqlite3.connect('build/smoke.sqlite').execute('SELECT keyword FROM ngram WHERE lang = 1 AND gram = 1').fetchall()
print(f'{sum(any(ord(ch) > 127 for ch in k) for (k,) in rows) / len(rows):.1%} non-ASCII')
"
sqlite3 build/smoke.sqlite "SELECT keyword, count, other FROM ngram WHERE lang = 1 AND gram = 1 ORDER BY count DESC LIMIT 30"
```

Expected:
- First query: the `lang = 0` rows are exactly `0|1|22589`, `0|2|31802`, `0|3|29904`; each English gram has ≤ 30,001 rows.
- Second query: prints nothing. `don` may appear only if it's a real word in the text ("Don" as a name). Any of `t`, `s`, `ll`, `ve`, `re`, `nt` means contractions are being split; stop and report.
- Third query: `1`.
- Non-ASCII: below `2.0%`.
- Top 30: everyday words (you, i, the, to, a, it, …) with `i` → `I` in the `other` column.

- [ ] **Step 3: Evaluate the smoke build**

Run: `python3 tools/english_ngrams/evaluate.py build/smoke.sqlite`
Expected: both pass counts and the failures. The threshold counts `you, do, to, me, is, it, so, be, can` must each be ≥ 2000. A 1M-sentence build may score below the Task 6 gate; that's why Task 6 uses more text. If typos score below 30 or next words below 12 (the baseline), stop and report: the corpus isn't helping.

- [ ] **Step 4: Show the human which common words will never be predicted.** They stay typeable and correctable; they just never appear as a next-word prediction.

```bash
python3 -c "
import sqlite3
top = [k for (k,) in sqlite3.connect('build/smoke.sqlite').execute(
    'SELECT keyword FROM ngram WHERE lang = 1 AND gram = 1 ORDER BY count DESC LIMIT 5000')]
listed = {w.strip().lower() for w in open('build/corpus/never_predict_en.txt') if w.strip()}
print([w for w in top if w in listed])
"
```

Send the printed list to the human and ask whether any of those words should still be predicted. Delete any they name from `build/corpus/never_predict_en.txt` (one word per line) before Task 6.

- [ ] **Step 5: Report** the timing, both scores, the threshold counts and any surprises to the human. Ask for approval to run the full build (Task 6), including its expected duration.

---

### Task 6: Full build, gates, and ship

**Files:**
- Modify: `AkkharaKeyboardExtension/akkhara.sqlite`
- Modify: `NOTICE`
- Delete: `tools/clean_english_ngrams.py`

- [ ] **Step 1: Full build into a copy.** It reads both files completely, with no sampling flags. Estimate the time as (Task 5 time) × T ÷ 1,000,000. If that's over 2 hours, tell the human and ask whether to go ahead or redo Task 4 Step 6 with a smaller sample.

```bash
cp AkkharaKeyboardExtension/akkhara.sqlite build/full.sqlite
time python3 tools/english_ngrams/build.py --db build/full.sqlite \
    --never-predict build/corpus/never_predict_en.txt build/corpus/opensubtitles_sample.txt.gz build/corpus/tatoeba_en.txt.gz
```

Peak memory can reach a few GB (the n-gram tables are capped at 20 million entries).

- [ ] **Step 2: Gates.** Every check must pass; otherwise stop and report to the human with the numbers.

```bash
python3 tools/english_ngrams/evaluate.py build/full.sqlite --min-typos 36 --min-next-words 20
sqlite3 build/full.sqlite "SELECT lang, gram, COUNT(*) FROM ngram GROUP BY lang, gram"
ls -la build/full.sqlite
```

- The eval must pass at least 36/39 typos and 20/25 next words (baseline 34/39 and 12/25), with no exit error.
- No new typo regression: every `TYPO FAIL` line must be one of the five baseline failures (helo, tru, thanls, heyy, tirde). A different `TYPO FAIL` means a correction that works today would break. Stop and report it even if the totals pass.
- Threshold counts: `you, do, to, me, is, it, so, be, can` each ≥ 2000.
- Khmer rows exactly `0|1|22589`, `0|2|31802`, `0|3|29904`; each English gram ≤ 30,001 rows.
- File size ≤ 20 MB (today it's about 15 MB).
- Re-run the Task 5 Step 2 queries on `build/full.sqlite`, with the same expectations.

- [ ] **Step 3: Install it and run the Swift test suite**

```bash
cp build/full.sqlite AkkharaKeyboardExtension/akkhara.sqlite
xcrun simctl list devices available | grep -m1 iPhone
xcodebuild test -scheme Akkhara -destination 'platform=iOS Simulator,name=<iPhone name from the line above>' 2>&1 | grep -E "error:|XCTAssert|Executed [0-9]+ tests|TEST (SUCCEEDED|FAILED)" | tail -20
```

Expected: `** TEST SUCCEEDED **`. `AkkharaKeyboardTests/CorrectionRankerTests.swift` checks real corrections against this database. If any test fails, restore the old database with `git checkout AkkharaKeyboardExtension/akkhara.sqlite`, then stop and report the failing assertion to the human. Don't edit tests.

- [ ] **Step 4: Remove the superseded cleanup script**

```bash
git rm tools/clean_english_ngrams.py
```

- [ ] **Step 5: Credit the corpus in `NOTICE`.** Add this block after the paragraph that starts "- The keyboard learns from typing":

```
- The English n-gram counts were rebuilt from conversational text with
  tools/english_ngrams/build.py, replacing upstream's news-based counts:
  - OpenSubtitles2018 English (OPUS, https://opus.nlpl.eu/OpenSubtitles):
    P. Lison and J. Tiedemann, "OpenSubtitles2016: Extracting Large
    Parallel Corpora from Movie and TV Subtitles", LREC 2016.
  - Tatoeba English sentences (https://tatoeba.org), CC BY 2.0 FR.
  Words on the LDNOOBW English list (CC BY 4.0) are never predicted as
  the next word; they can still be typed and corrected.
```

Then change the last paragraph of `NOTICE`, "The rest of the suggestion engine -- the n-gram database, …", to "The rest of the suggestion engine -- the Khmer n-gram database, …".

- [ ] **Step 6: Commit**

```bash
git add AkkharaKeyboardExtension/akkhara.sqlite NOTICE
git commit -m "Rebuild the English n-grams from conversational text"
```

Put both eval results (e.g. `typos 37/39, next words 22/25, up from 34/39 and 12/25`), the sources and the OpenSubtitles sampling (every Kth of L lines) in the commit body.

- [ ] **Step 7: Rollback, if needed later.** If the human reports bad suggestions after this ships, undo with `git revert <this commit>`. That restores the news database, `NOTICE` and `tools/clean_english_ngrams.py` together. Tell the human this command in the final report.

---

### Task 7: On-device check (human)

- [ ] **Step 1: Ask the human** to install a build on their iPhone and type these in any text field with the Akkhara English layout, pressing space after each typo. Report what each became:

| Type | Expect |
|---|---|
| `helo ` | hello |
| `Heyy ` | Hey |
| `thanls ` | thanks |
| `Do yui want ` | Do you want |
| `I dont know ` | I don't know |
| `thsi is ` | this is |
| `See you tomorow ` | See you tomorrow |
| `Thank ` (then look at the bar) | "you" among the predictions |
| `Where are ` (then look at the bar) | "you" among the predictions |
| `I'm on my ` (then look at the bar) | "way" among the predictions |
| `Happy ` (then look at the bar) | "birthday" among the predictions |

Record the answers in the final report. A wrong one isn't a blocker; list it for follow-up.
