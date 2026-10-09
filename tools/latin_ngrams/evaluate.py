#!/usr/bin/env python3
"""Score an akkhara.sqlite's English or French data, without Xcode.

    python3 tools/latin_ngrams/evaluate.py AkkharaKeyboardExtension/akkhara.sqlite [--lang fr]

Two scores, each a Python port of the keyboard's Swift code. If that code
changes, change the port to match; the Swift tests (CorrectionRankerTests)
remain the authority.

  typos        typo_cases[_fr].tsv: is the auto-correction the expected word?
               Port of LatinRanker.corrections + Levenshtein.typoDistance and
               CorrectionRanker.realWordCorrection, as used by
               SuggestionProvider.autocorrection for a word the spell checker
               rejects.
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


# LatinRanker's constants.
WEIGHT_PER_TYPO = 0.02
WEIGHT_PER_LENGTH_CHANGE = 0.5
BACKOFF = 0.4
ACCENT_BAND = 0.9
VARIANT_LEAD = 2.0
REAL_WORD_MIN_COUNT = 50


def typo_distance(typed, word):
    """Levenshtein.typoDistance: `distance`, with swapped neighbours one typo."""
    if typed == word:
        return 0
    rows = [[0] * (len(word) + 1) for _ in range(len(typed) + 1)]
    for i in range(len(typed) + 1):
        rows[i][0] = i
    for j in range(len(word) + 1):
        rows[0][j] = j
    for i in range(1, len(typed) + 1):
        for j in range(1, len(word) + 1):
            a, b = typed[i - 1], word[j - 1]
            sub = 0 if a == b else 1 if b in NEIGHBOURS.get(a, ()) else 2
            best = min(rows[i - 1][j] + 1, rows[i][j - 1] + 1, rows[i - 1][j - 1] + sub)
            if i > 1 and j > 1 and a == word[j - 2] and typed[i - 2] == b and a != typed[i - 2]:
                best = min(best, rows[i - 2][j - 2] + 1)
            rows[i][j] = best
    return rows[-1][-1]


def plain(word):
    """LatinRanker.plain: without accents, case or apostrophes."""
    return fold(word).replace("'", "")


def probability(model, word, one, two):
    """LatinRanker.probability: stupid backoff, each tier over its own context."""
    if (c := model.count(f"{one} {two} {word}")) and (ctx := model.count(f"{one} {two}")):
        return c / ctx
    if (c := model.count(f"{two} {word}")) and (ctx := model.count(two)):
        return BACKOFF * c / ctx
    if (c := model.count(word)) and (total := model.count("<s>")):
        return BACKOFF * BACKOFF * c / total
    return 0.0


# LatinRanker.autocorrectMargin.
MARGIN = 1.0


def max_typos_for(typed):
    """LatinRanker.autocorrectMaxTypos."""
    return 1 if len(typed) <= 2 else 2 if len(typed) <= 8 else 3


def score_candidates(model, one, two, typed, words):
    """LatinRanker.rank: [(score, word, typos)] for dictionary `words`, best
    first, ties alphabetical."""
    typed_p = probability(model, typed, one, two) if typed in words else None
    scored = []
    for word in words:
        p = probability(model, word, one, two)
        if word == typed:
            score, typos = 1 + p, 0
        elif plain(word) == plain(typed):
            leads = typed_p is None or p >= VARIANT_LEAD * typed_p
            score, typos = (1 + p if leads else ACCENT_BAND + (1 - ACCENT_BAND) * 0.99 * p), 0
        else:
            typos = typo_distance(typed, word)
            score = WEIGHT_PER_TYPO ** typos * WEIGHT_PER_LENGTH_CHANGE ** abs(len(word) - len(typed)) * p
        scored.append((score, word, typos))
    scored.sort(key=lambda s: (-s[0], s[1]))
    return scored


def candidate_words(model, typed):
    """What LatinRanker.corrections searches: the tree within `tolerance`,
    plus swapped letters that are words."""
    tolerance = min(1 if len(typed) <= 2 else 2 if len(typed) <= 4 else 3, 2)
    words = {w for w in model.unigrams
             if abs(len(w) - len(typed)) <= tolerance and distance(w, typed) <= tolerance}
    return words | {w for w in adjacent_swaps(typed) if w in model.unigrams}


def top_correction(model, one, two, typed, max_typos=None, margin=MARGIN, words=None):
    """The keyboard's auto-correction of the misspelled `typed` after `one two`,
    or None: LatinRanker.corrections' first candidate within `max_typos`
    (default: the keyboard's cap) when it beats the runner-up `margin` times
    over, else, or when it's `typed` itself, the real-word correction."""
    max_typos = max_typos_for(typed) if max_typos is None else max_typos
    scored = [s for s in score_candidates(model, one, two, typed,
                                          candidate_words(model, typed) if words is None else words)
              if s[2] <= max_typos]
    if not scored:
        return None
    top = scored[0][1]
    unsure = len(scored) > 1 and scored[0][0] < 1 and scored[0][0] < margin * scored[1][0]
    if top == typed or unsure:
        return real_word_correction(model, one, two, typed)
    return model.unigrams[top] or top


def real_word_correction(model, one, two, word):
    """CorrectionRanker.realWordCorrection: a one-slip word the context
    strongly predicts, when `word` never follows `one two`."""
    # TypingRules.commonEnglishCount: a missing pair means rare, not never,
    # so a common word (an) is never replaced.
    if (model.count(word) or 0) >= 2000 or model.count(f"{two} {word}") or model.count(f"{one} {two} {word}"):
        return None
    alternatives = {w for w in model.unigrams if w != word and distance(w, word) <= 1} | \
        ({w for w in adjacent_swaps(word) if w in model.unigrams} - {word})
    best = max(((model.count(f"{one} {two} {w}") or 0, w) for w in alternatives), default=(0, None))
    return (model.unigrams[best[1]] or best[1]) if best[0] >= REAL_WORD_MIN_COUNT else None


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
