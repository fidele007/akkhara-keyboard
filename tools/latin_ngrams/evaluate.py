#!/usr/bin/env python3
"""Score an akkhara.sqlite's English or French data, without Xcode.

    python3 tools/latin_ngrams/evaluate.py AkkharaKeyboardExtension/akkhara.sqlite [--lang fr]

Two scores, each a Python port of the keyboard's Swift code. If that code
changes, change the port to match; the Swift tests (CorrectionRankerTests)
remain the authority.

  typos        typo_cases[_fr].tsv: is the auto-correction the expected word?
               Port of CorrectionRanker.rank + Levenshtein.distance, as used
               by SuggestionProvider.autocorrection.
  next words   next_word_cases[_fr].tsv: is an expected word among the bar's first
               3 predictions after two context words? Port of
               AkkharaDictionary.nextWords (trigram tier, then bigram tier,
               each by count).

Prints each failing case, both pass counts, and the counts
TypingRules.contextLanguage compares with its 100 / 2000 thresholds. With
--min-typos / --min-next-words, exits 1 when a score is below the minimum.
"""
import argparse
import os
import sqlite3
import sys
import unicodedata

LANGS = {"en": 1, "fr": 2}
HERE = os.path.dirname(os.path.abspath(__file__))
BAR_SLOTS = 3


def case_files(lang):
    suffix = "" if lang == "en" else f"_{lang}"
    return (os.path.join(HERE, f"typo_cases{suffix}.tsv"), os.path.join(HERE, f"next_word_cases{suffix}.tsv"))

# AkkharaKit/Levenshtein.swift's QWERTY neighbours (symmetrised there too).
_ROWS = {"q": "wa", "w": "esaq", "e": "rdsw", "r": "tfde", "t": "ygfr", "y": "uhgti", "u": "ijhy",
         "i": "okjuy", "o": "plki", "p": "lo", "a": "qwsz", "s": "wedxza", "d": "erfcxs",
         "f": "rtgvcd", "g": "tyhbvf", "h": "yujnbg", "j": "uikmnh", "k": "iolmj", "l": "opk",
         "z": "asx", "x": "sdcz", "c": "dfvx", "v": "fgbc", "b": "ghnv", "n": "hjmb", "m": "jkn"}
# An accented letter is one slip from its base letter (Levenshtein.swift too).
_ROWS.update({"é": "eèêë", "è": "eéêë", "ê": "eéèë", "ë": "eéèê", "à": "aâä", "â": "aàä", "ä": "aàâ",
              "ç": "c", "ù": "uûü", "û": "uùü", "ü": "uùû", "î": "iï", "ï": "iî", "ô": "oö", "ö": "oô",
              "ÿ": "y", "ñ": "n"})
NEIGHBOURS = {k: set(v) for k, v in _ROWS.items()}
for _k, _v in _ROWS.items():
    for _c in _v:
        NEIGHBOURS.setdefault(_c, set()).add(_k)

# Words contextLanguage needs >= 2000 (also roman Khmer) or >= 100 (not roman).
THRESHOLD_WORDS = {"en": ["you", "do", "to", "me", "is", "it", "so", "be", "can", "mean", "ban", "want"],
                   "fr": ["je", "tu", "de", "le", "la", "et", "est", "pas", "on", "bon", "dire", "mon"]}


def fold(word):
    """LatinText.fold: without accents, lowercase."""
    return "".join(c for c in unicodedata.normalize("NFD", word) if not unicodedata.combining(c)).lower()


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
    def __init__(self, db_path, lang="en"):
        self.db = sqlite3.connect(db_path)
        self.lang = LANGS[lang]
        self.unigrams = {k: o for k, o in self.db.execute(
            "SELECT keyword, other FROM ngram WHERE lang = ? AND gram = 1 AND keyword != '<s>'", (self.lang,))}
        self._counts = {}

    def count(self, key):
        if key not in self._counts:
            row = self.db.execute("SELECT count FROM ngram WHERE lang = ? AND keyword = ?",
                                  (self.lang, key)).fetchone()
            self._counts[key] = row[0] if row else None
        return self._counts[key]

    def continuations(self, context, gram, limit):
        """(word, count) after `context` in `gram`-word rows, most frequent first."""
        prefix = context + " "
        rows = self.db.execute(
            "SELECT keyword, count FROM ngram WHERE lang = ? AND gram = ? AND keyword >= ? AND keyword < ? "
            "ORDER BY count DESC LIMIT ?", (self.lang, gram, prefix, prefix + "￿", limit))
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
        if fold(word) == fold(typed):
            weight = 1.0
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
        # Only accents differ (etait, ca): a top band, ordered by context.
        if score < 1.0 and fold(word) == fold(typed):
            score = 0.9 + 0.09 * score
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
    parser.add_argument("--lang", choices=sorted(LANGS), default="en")
    parser.add_argument("--min-typos", type=int, default=0)
    parser.add_argument("--min-next-words", type=int, default=0)
    args = parser.parse_args(argv)

    model = Model(args.db, args.lang)
    typo_path, next_path = case_files(args.lang)
    typo_cases, next_cases = load_cases(typo_path), load_cases(next_path)
    typos, typo_failures = evaluate_typos(model, typo_cases)
    nexts, next_failures = evaluate_next_words(model, next_cases)
    for (one, two, typed, expected), got in typo_failures:
        print(f"TYPO FAIL  {one} {two} {typed!r}: got {got!r}, want {expected!r}")
    for (one, two, expected), got in next_failures:
        print(f"NEXT FAIL  {one} {two} …: got {got}, want one of {expected.split('|')}")
    print(f"typos: {typos}/{len(typo_cases)} pass")
    print(f"next words: {nexts}/{len(next_cases)} pass")
    print("contextLanguage counts (>= 2000 if also roman Khmer, else >= 100):")
    print("  " + ", ".join(f"{w}={model.count(w)}" for w in THRESHOLD_WORDS[args.lang]))
    if typos < args.min_typos or nexts < args.min_next_words:
        sys.exit(f"below the minimum: typos {typos} (need {args.min_typos}), "
                 f"next words {nexts} (need {args.min_next_words})")


if __name__ == "__main__":
    main()
