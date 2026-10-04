#!/usr/bin/env python3
"""Compare ways to stop auto-correction hijacking a word still being typed.

    python3 tools/latin_ngrams/prefix_bench.py AkkharaKeyboardExtension/akkhara.sqlite \\
        --text build/corpus/tatoeba_en.txt.gz [--cases 300]

Variants (all replay SuggestionProvider's bar + autocorrection):
  base   today: the top fuzzy pick (<= 2 typos, margin 3x) is highlighted
  opt1   base, but no highlight when the typed word starts longer dictionary
         words and the pick is 2 typos away (the pick must be a 1-typo fix)
  opt2   completions join the noisy channel: a word that extends the typed
         one scores WEIGHT**extra_letters * P(word | context), no typo
         penalty, ranked together with the fuzzy picks (bar and highlight)

Three kinds of case, so a gain on one can't hide a loss on another:
  prefix  a word cut off mid-typing; top1/top2 = the word is the first /
          one of the first two candidates after the typed text, hijack =
          the highlighted pick is some other word (space would swap it in)
  typo    as typo_bench.py: fixed / wrong
  keep    the word typed in full: changed
"""
import argparse
import bisect
import math
import random

import evaluate as ev
import typo_bench as tb

BAR_TOLERANCE = 3        # AkkharaCorrector.tolerance for 5+ letters
MAX_EXTRA = 6            # option 2 ignores completions longer than this many extra letters


class Variant:
    def __init__(self, name, model, bench, weight=None, prefix_guard=False):
        self.name, self.model, self.bench = name, model, bench
        self.weight, self.prefix_guard = weight, prefix_guard
        self.sorted_words = sorted(model.unigrams)

    # -- candidate pools ---------------------------------------------------
    def extensions(self, typed):
        i = bisect.bisect_left(self.sorted_words, typed)
        out = []
        while i < len(self.sorted_words) and self.sorted_words[i].startswith(typed):
            w = self.sorted_words[i]
            if w != typed:
                out.append(w)
            i += 1
        return out

    def completions(self, one, two, typed):
        """SuggestionProvider's prefix completions: trigram tier, bigram tier, then unigrams."""
        def tier(w):
            if self.model.count(f"{one} {two} {w}"):
                return 3
            return 2 if self.model.count(f"{two} {w}") else 1
        words = self.extensions(typed)
        words.sort(key=lambda w: (-tier(w), -(self.model.count(w) or 0), w))
        return words[:8]

    def wide(self, one, two, typed, tolerance):
        """ev.score_candidates over the tree's results for `tolerance`."""
        words = {w for n in range(len(typed) - tolerance, len(typed) + tolerance + 1)
                 for w in self.bench.by_length.get(n, []) if ev.distance(w, typed) <= tolerance}
        words |= {w for w in ev.adjacent_swaps(typed) if w in self.model.unigrams}
        key = (one, two, typed, tolerance)
        if key not in self.bench._scored:
            self.bench._scored[key] = ev.score_candidates(self.model, one, two, typed, words)
        return self.bench._scored[key]

    def unified(self, one, two, typed, tolerance):
        """[(score, word, typos)] best first. Option 2 adds the extensions of `typed`."""
        scored = list(self.wide(one, two, typed, tolerance))
        if self.weight is not None and len(typed) >= 3:
            have = {w for _, w, _ in scored}
            for w in self.extensions(typed):
                extra = len(w) - len(typed)
                if extra > MAX_EXTRA:
                    continue
                score = self.weight ** extra * ev.probability(self.model, w, one, two)
                if w in have:
                    scored = [(max(s, score), x, t) if x == w else (s, x, t) for s, x, t in scored]
                else:
                    scored.append((score, w, 0))
            scored.sort(key=lambda s: (-s[0], s[1]))
        return scored

    # -- decisions ---------------------------------------------------------
    def decide(self, one, two, typed, accepted):
        """Autocorrection of `typed` (what space would do), or None."""
        b = self.bench
        if b.is_word(typed, accepted):
            return ev.real_word_correction(self.model, one, two, typed)
        cap = 1 if len(typed) < 3 else 2
        pool = self.unified(one, two, typed, min(BAR_TOLERANCE, 2))
        scored = [s for s in pool if s[2] <= cap]
        if not scored:
            return None
        top = scored[0]
        unsure = top[0] < 1 and len(scored) > 1 and top[0] < ev.MARGIN * scored[1][0]
        if top[1] == typed or unsure:
            return ev.real_word_correction(self.model, one, two, typed)
        if self.prefix_guard and top[2] >= 2 and self.extensions(typed):
            return None
        return self.model.unigrams[top[1]] or top[1]

    def bar(self, one, two, typed, accepted):
        """(candidates shown after the typed text, highlighted autocorrection)."""
        auto = self.decide(one, two, typed, accepted)
        if self.weight is not None:
            cands = [w for _, w, _ in self.unified(one, two, typed, BAR_TOLERANCE)][:10]
        else:
            fuzzy = [w for _, w, _ in self.wide(one, two, typed, BAR_TOLERANCE)][:10]
            cands = interleave(self.completions(one, two, typed), fuzzy)
        cands = [c for c in dict.fromkeys(cands) if c != typed]
        if auto:
            cands = [auto] + [c for c in cands if c != auto]
        return cands, auto


def interleave(a, b):
    out = []
    for i in range(max(len(a), len(b))):
        out += a[i:i + 1] + b[i:i + 1]
    return out


def make_prefix(word, rng):
    low = max(3, math.ceil(len(word) * 0.5))
    high = len(word) - 2
    return word[:rng.randint(low, high)] if high >= low else None


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("db")
    p.add_argument("--lang", default="en", choices=sorted(ev.LANGS))
    p.add_argument("--text", required=True)
    p.add_argument("--cases", type=int, default=300)
    p.add_argument("--seed", type=int, default=1)
    p.add_argument("--only", help="run just the variants whose name contains this")
    args = p.parse_args()

    rng = random.Random(args.seed)
    model = ev.Model(args.db, args.lang)
    bench = tb.Bench(model)
    keep = tb.pick_cases(model, args.text, args.cases, rng)
    typos = [(o, t, w, tb.make_typo(w, rng)) for o, t, w in keep]
    long_words = [c for c in tb.pick_cases(model, args.text, args.cases * 4, rng) if len(c[2]) >= 7][:args.cases]
    prefixes = [(o, t, w, pre) for o, t, w in long_words if (pre := make_prefix(w, rng))]
    accepted = tb.spellcheck([w for *_, w in keep] + [c[3] for c in typos] + [c[3] for c in prefixes], args.lang)
    typo_cases = [c for c in typos if c[3] != c[2] and not accepted[c[3]]]
    prefix_cases = [c for c in prefixes if not accepted[c[3]]]
    print(f"{len(prefix_cases)} prefix, {len(typo_cases)} typo, {len(keep)} keep cases")

    variants = [Variant("base", model, bench),
                Variant("opt1 guard", model, bench, prefix_guard=True)]
    variants += [Variant(f"opt2 w={w}", model, bench, weight=w) for w in (0.5, 0.7, 0.9)]
    variants += [Variant(f"opt1+opt2 w={w}", model, bench, weight=w, prefix_guard=True) for w in (0.5, 0.7)]

    variants = [v for v in variants if not args.only or args.only in v.name]
    print(f"{'variant':20} {'top1':>6} {'top2':>6} {'hijack':>7} | {'fixed':>6} {'wrong':>6} | {'changed':>7}")
    for v in variants:
        top1 = top2 = hijack = 0
        for o, t, w, pre in prefix_cases:
            cands, auto = v.bar(o, t, pre, accepted[pre])
            top1 += bool(cands) and cands[0] == w
            top2 += w in cands[:2]
            hijack += bool(auto) and auto.lower() != w
        fixed = wrong = 0
        for o, t, w, typo in typo_cases:
            out = v.decide(o, t, typo, accepted[typo])
            if out is not None and out.lower() == w:
                fixed += 1
            elif out is not None and out.lower() != typo:
                wrong += 1
        changed = sum(1 for o, t, w in keep
                      if (out := v.decide(o, t, w, accepted[w])) is not None and out.lower() != w)
        n, m, k = len(prefix_cases), len(typo_cases), len(keep)
        print(f"{v.name:20} {top1/n:6.1%} {top2/n:6.1%} {hijack/n:7.1%} | {fixed/m:6.1%} {wrong/m:6.1%} | {changed/k:7.1%}")


if __name__ == "__main__":
    main()
