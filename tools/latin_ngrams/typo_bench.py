#!/usr/bin/env python3
"""Measure English or French auto-correction both ways, without Xcode.

    python3 tools/latin_ngrams/typo_bench.py AkkharaKeyboardExtension/akkhara.sqlite \\
        --lang fr --text build/corpus/tatoeba_fr.txt.gz [--cases 500]

Draws `--cases` sentences from `--text` (seeded, so runs compare) and picks
one dictionary word from each, with the two words before it as context.
Each word makes two cases:

  typo   the word with realistic slips (a neighbouring key, a dropped or
         doubled letter, swapped letters; a dropped apostrophe or missing
         accents, which the keyboard can't type without extra steps), kept
         only when the system spell checker rejects it. Scored as fixed
         (corrected to the word), wrong (to another word) or missed.
  keep   the word typed correctly. Scored as changed when auto-correction
         replaces it: the harm a too-eager rule does.

Decisions follow SuggestionProvider.autocorrection for one enabled language:
a word the spell checker (spellcheck.swift, NSSpellChecker, the same
dictionaries as UITextChecker) accepts only meets real-word correction; a
rejected one gets LatinRanker's top candidate within the typo cap when it
beats the runner-up by the margin (see evaluate.py). Prints one row per
setting: the keyboard's current one first, then the alternatives in RULES
and MARGINS.
"""
import argparse
import gzip
import os
import random
import re
import subprocess
import unicodedata

import evaluate as ev
from text_tokens import sentences

HERE = os.path.dirname(os.path.abspath(__file__))
# Keys and their physical neighbours only (NEIGHBOURS also pairs accents).
KEYS = {k: sorted(c for c in v if c.isascii()) for k, v in ev.NEIGHBOURS.items() if k.isascii()}

# Typo caps: the fewest letters a word needs before two typos are allowed.
RULES = {"2 typos from 3 letters (current)": 3, "2 typos from 4 letters": 4, "2 typos from 5 letters": 5}
# Confidence margins: the top candidate must score this many times the next.
MARGINS = [1, 2, 3, 5]  # current (LatinRanker.autocorrectMargin) first
# Three typos: the fewest letters a word needs before three are allowed
# (None: never, the keyboard's current rule), measured on long words only.
THREE_TYPOS = [None, 8, 9, 10, 12]


def unaccent(word):
    return unicodedata.normalize("NFC", "".join(
        c for c in unicodedata.normalize("NFD", word) if not unicodedata.combining(c)))


def slip(word, rng):
    """One keyboard slip, or `word` itself when none applies."""
    kind = rng.choices(["sub", "del", "ins", "swap"], [0.4, 0.25, 0.15, 0.2])[0]
    spots = [i for i, c in enumerate(word) if c in KEYS]
    if not spots:
        return word
    i = rng.choice(spots)
    if kind == "sub":
        return word[:i] + rng.choice(KEYS[word[i]]) + word[i + 1:]
    if kind == "del" and len(word) > 2:
        return word[:i] + word[i + 1:]
    if kind == "ins":
        return word[:i + 1] + rng.choice(KEYS[word[i]]) + word[i + 1:]
    swaps = [j for j in range(len(word) - 1) if word[j] != word[j + 1]]
    if swaps:
        j = rng.choice(swaps)
        return word[:j] + word[j + 1] + word[j] + word[j + 2:]
    return word


def make_typo(word, rng, slips=None):
    """`word` as a hurried thumb types it: accents or apostrophe left out half
    the time they're there, else one slip, and a second a quarter of the time.
    `slips` fixes the number of slips instead."""
    if slips is None and ("'" in word or unaccent(word) != word) and rng.random() < 0.5:
        return unaccent(word).replace("'", "")
    if slips is None:
        slips = 2 if rng.random() < 0.25 else 1
    for _ in range(slips):
        word = slip(word, rng)
    return word


def pick_cases(model, text, count, rng, min_len=2):
    """[(one, two, word)] from `count` random sentences of `text`."""
    with gzip.open(text, "rt", encoding="utf-8") as f:
        lines = f.read().splitlines()
    lang = {1: "en", 2: "fr"}[model.lang]
    cases = []
    for line in rng.sample(lines, min(len(lines), count * 3)):
        for tokens in sentences(line, lang):
            padded = ["<s>", "<s>"] + [t.lower() for t in tokens]
            spots = [i for i in range(2, len(padded))
                     if len(padded[i]) >= min_len and padded[i] in model.unigrams and padded[i][0].isalpha()]
            if spots:
                i = rng.choice(spots)
                cases.append((padded[i - 2], padded[i - 1], padded[i]))
            break
        if len(cases) == count:
            break
    return cases


def spellcheck(words, lang):
    """{word: accepted} from the system spell checker."""
    words = sorted(set(words))
    result = subprocess.run(["swift", os.path.join(HERE, "spellcheck.swift"), lang],
                            input="\n".join(words) + "\n", capture_output=True, text=True, check=True)
    return dict(zip(words, (line == "1" for line in result.stdout.splitlines())))


class Bench:
    def __init__(self, model):
        self.model = model
        self.by_length = {}
        for w in model.unigrams:
            self.by_length.setdefault(len(w), []).append(w)
        self._scored = {}

    def candidates(self, typed):
        """evaluate.candidate_words, scanning only plausible lengths. Long
        words search three typos out, for the THREE_TYPOS rules."""
        tolerance = 3 if len(typed) >= min(n for n in THREE_TYPOS if n) else min(1 if len(typed) <= 2 else 2 if len(typed) <= 4 else 3, 2)
        words = {w for n in range(len(typed) - tolerance, len(typed) + tolerance + 1)
                 for w in self.by_length.get(n, []) if ev.distance(w, typed) <= tolerance}
        return words | {w for w in ev.adjacent_swaps(typed) if w in self.model.unigrams}

    def scored(self, one, two, typed):
        key = (one, two, typed)
        if key not in self._scored:
            self._scored[key] = ev.score_candidates(self.model, one, two, typed, self.candidates(typed))
        return self._scored[key]

    def is_word(self, typed, accepted):
        """SuggestionProvider.isValid for the sentence's language: the checker
        accepts it, and the dictionary knows it or no apostrophe/accent twin
        of it (heres is a misspelling of here's)."""
        if not accepted:
            return False
        if typed in self.model.unigrams:
            return True
        return not any(w != typed and ev.plain(w) == ev.plain(typed) for w in self.candidates(typed))

    def decide(self, one, two, typed, accepted, two_typos_from, margin, three_typos_from=None, same_length=None):
        """What auto-correction turns `typed` into, or None to leave it."""
        if self.is_word(typed, accepted):
            return ev.real_word_correction(self.model, one, two, typed)
        cap = 1 if len(typed) < two_typos_from else 2
        if three_typos_from and len(typed) >= three_typos_from:
            cap = 3
        scored = [s for s in self.scored(one, two, typed) if s[2] <= cap]
        if not scored:
            return None
        # Same-length words first: "all" whatever their typos, "fewer" only
        # those no more typos away than the top pick, "strict" only fewer.
        # "-off": only when the top pick changes the typed length (thq is
        # the, not tha; tesy is still test, not try).
        if same_length and scored[0][0] < 1 and (not same_length.endswith("-off") or len(scored[0][1]) != len(typed)):
            first = [x for x in scored if len(x[1]) == len(typed) and x[0] > 0
                     and (same_length == "all" or x[2] <= scored[0][2])
                     and (not same_length.startswith("strict") or x[2] < scored[0][2])]
            if first:
                scored = first + [x for x in scored if x not in first]
                # strict-sure: the promoted word needs the margin only over
                # rivals no more typos away than itself.
                if same_length.startswith("strict-sure"):
                    scored = scored[:1] + [x for x in scored[1:] if x[2] <= scored[0][2]]
        top = scored[0]
        # Not sure enough, or the typed word itself: only real-word correction
        # may change it. Variants (score over 1) are sure.
        unsure = top[0] < 1 and len(scored) > 1 and top[0] < margin * scored[1][0]
        if top[1] == typed or unsure:
            return ev.real_word_correction(self.model, one, two, typed)
        return self.model.unigrams[top[1]] or top[1]


def run(bench, typo_cases, keep_cases, accepted, two_typos_from, margin, three_typos_from=None, same_length=None):
    """(fixed, wrong, changed) as fractions of their cases."""
    fixed = wrong = 0
    for one, two, word, typo in typo_cases:
        out = bench.decide(one, two, typo, accepted[typo], two_typos_from, margin, three_typos_from, same_length)
        if out is not None and out.lower() == word:
            fixed += 1
        elif out is not None and out.lower() != typo:
            wrong += 1
    changed = sum(1 for one, two, word in keep_cases
                  if (out := bench.decide(one, two, word, accepted[word], two_typos_from, margin, three_typos_from, same_length)) is not None
                  and out.lower() != word)
    return fixed / len(typo_cases), wrong / len(typo_cases), changed / len(keep_cases)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("db")
    parser.add_argument("--lang", choices=sorted(ev.LANGS), default="en")
    parser.add_argument("--text", required=True, help="sentences to draw cases from (.txt.gz)")
    parser.add_argument("--cases", type=int, default=500)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--long-only", action="store_true",
                        help="skip the cap/margin table and run only the three-typo rules")
    parser.add_argument("--export", help="write the typo and keep cases to this TSV and stop")
    args = parser.parse_args(argv)

    rng = random.Random(args.seed)
    model = ev.Model(args.db, args.lang)
    keep_cases = pick_cases(model, args.text, args.cases, rng)
    typos = [(one, two, word, make_typo(word, rng)) for one, two, word in keep_cases]
    accepted = spellcheck([w for *_, w in keep_cases] + [t for *_, t in typos], args.lang)
    # A typo the checker accepts is another real word: not this bench's job.
    typo_cases = [c for c in typos if c[3] != c[2] and not accepted[c[3]]]
    if args.export:
        # For KeyboardComparisonUITests: context, typed, expected per line.
        # Plain a-z only: the UI test can tap nothing else, and text typed
        # any other way garbles what the keyboard sees (and learns).
        with open(args.export, "w", encoding="utf-8") as f:
            for kind, cases in (("typo", typo_cases), ("keep", [(*c, c[2]) for c in keep_cases])):
                for one, two, word, typed in cases:
                    context = " ".join(w for w in (one, two) if w != "<s>")
                    if re.fullmatch(r"[a-z ]*", context + typed):
                        f.write(f"{kind}\t{context}\t{typed}\t{word}\n")
        return
    bench = Bench(model)
    if not args.long_only:
        print(f"{args.lang}: {len(typo_cases)} typo cases, {len(keep_cases)} keep cases "
              f"({sum(not accepted[w] for *_, w in keep_cases)} of them rejected by the spell checker)")
        print(f"{'setting':44} {'fixed':>6} {'wrong':>6} {'changed':>8}")
        for name, two_typos_from in RULES.items():
            for margin in MARGINS:
                fixed, wrong, changed = run(bench, typo_cases, keep_cases, accepted, two_typos_from, margin)
                label = f"{name}, margin {margin}x" if margin > 1 else f"{name}, no margin"
                print(f"{label:44} {fixed:6.1%} {wrong:6.1%} {changed:8.1%}")

        for rule in ["strict", "strict-sure", "strict-sure-off", "fewer", "all"]:
            fixed, wrong, changed = run(bench, typo_cases, keep_cases, accepted, 3, MARGINS[0], same_length=rule)
            label = f"current, same length first ({rule})"
            print(f"{label:44} {fixed:6.1%} {wrong:6.1%} {changed:8.1%}")

    # Long words with three slips each (and the same words typed right, for
    # the harm), at the current cap and margin: does allowing a third typo pay?
    long_keep = pick_cases(model, args.text, args.cases, rng, min_len=8)
    long_typos = [(one, two, word, make_typo(word, rng, slips=3)) for one, two, word in long_keep]
    long_accepted = spellcheck([w for *_, w in long_keep] + [t for *_, t in long_typos], args.lang)
    long_cases = [c for c in long_typos if c[3] != c[2] and not long_accepted[c[3]]]
    print(f"\n{args.lang}: {len(long_cases)} three-slip cases on words of 8+ letters, {len(long_keep)} keep cases")
    print(f"{'setting':44} {'fixed':>6} {'wrong':>6} {'changed':>8}")
    for three in THREE_TYPOS:
        fixed, wrong, changed = run(bench, long_cases, long_keep, long_accepted, 3, ev.MARGIN, three)
        label = "2 typos at most (current)" if three is None else f"3 typos from {three} letters"
        print(f"{label:44} {fixed:6.1%} {wrong:6.1%} {changed:8.1%}")


if __name__ == "__main__":
    main()
