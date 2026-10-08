#!/usr/bin/env python3
"""Does knowing where each tap landed improve English or French auto-correction?

    python3 tools/latin_ngrams/tap_bench.py AkkharaKeyboardExtension/akkhara.sqlite \\
        --text build/corpus/tatoeba_en.txt.gz [--lang fr] [--cases 400]

Simulates typing: each letter of a word is a tap scattered around its key's
centre (Gaussian, `--spread` key widths), and the letter typed is the key the
tap lands in; a quarter of the words also get a slip no tap position explains
(a dropped, doubled or swapped letter), and `--aimed` of them a tap aimed at a
neighbouring key, landing as squarely on it as any tap on its own key. Words that come out as non-words are
auto-corrected twice: by the keyboard's ranker as it is (every slip costs
LatinRanker.weightPerTypo), and with the taps (a substitution costs what the
tap's distance from the intended key makes it unlikely; other slips cost as
before). Prints fixed / wrong for each, at the keyboard's margin.
"""
import argparse
import math
import random

import evaluate as ev
import typo_bench as tb

ROWS = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
ROW_OFFSET = [0, 0.5, 1.5]
# Row pitch over key pitch on an iPhone (54 pt rows, ~39 pt keys).
ROW_PITCH = 1.37
CENTRES = {c: (ROW_OFFSET[r] + i + 0.5, r * ROW_PITCH) for r, row in enumerate(ROWS) for i, c in enumerate(row)}
SLIP = -math.log(ev.WEIGHT_PER_TYPO)


def key_at(x, y):
    """The key whose centre is nearest (x, y)."""
    return min(CENTRES, key=lambda c: (CENTRES[c][0] - x) ** 2 + (CENTRES[c][1] - y) ** 2)


def d2(p, c):
    return (p[0] - CENTRES[c][0]) ** 2 + (p[1] - CENTRES[c][1]) ** 2


def type_word(word, spread, rng, aimed=0.0):
    """(typed, taps) for `word`, or None when it has a letter off the keys."""
    if not all(c in CENTRES for c in word):
        return None
    keys = list(word)
    if rng.random() < aimed:
        i = rng.randrange(len(keys))
        keys[i] = rng.choice([k for k in tb.KEYS.get(keys[i], []) if k in CENTRES] or [keys[i]])
    if rng.random() < 0.25:
        kind = rng.choice(["drop", "double", "swap"])
        i = rng.randrange(len(keys))
        if kind == "drop" and len(keys) > 2:
            del keys[i]
        elif kind == "double":
            keys.insert(i, keys[i])
        elif kind == "swap" and i + 1 < len(keys) and keys[i] != keys[i + 1]:
            keys[i], keys[i + 1] = keys[i + 1], keys[i]
    taps = [(CENTRES[k][0] + rng.gauss(0, spread), CENTRES[k][1] + rng.gauss(0, spread)) for k in keys]
    return "".join(key_at(*p) for p in taps), taps


def tap_channel(typed, taps, word, sigma, floor=False):
    """P(taps | word) over P(taps | typed): the best alignment, where a tap
    read as another letter costs its extra squared distance over 2 sigma²
    and every other slip costs as LatinRanker's weightPerTypo."""
    n, m = len(typed), len(word)
    inf = float("inf")
    cost = [[inf] * (m + 1) for _ in range(n + 1)]
    cost[0][0] = 0
    for i in range(n + 1):
        for j in range(m + 1):
            if i and cost[i - 1][j] + SLIP < cost[i][j]:
                cost[i][j] = cost[i - 1][j] + SLIP  # an extra tap
            if j and cost[i][j - 1] + SLIP < cost[i][j]:
                cost[i][j] = cost[i][j - 1] + SLIP  # a missed letter
            if i and j:
                p, w = taps[i - 1], word[j - 1]
                sub = 0 if w == typed[i - 1] else SLIP if ev.fold(w) == typed[i - 1] else \
                    max(0, (d2(p, w) - d2(p, typed[i - 1])) / (2 * sigma ** 2)) if w in CENTRES else 2 * SLIP
                if floor:
                    sub = min(sub, SLIP)  # a tap aimed at the wrong key: no worse than a typo
                cost[i][j] = min(cost[i][j], cost[i - 1][j - 1] + sub)
            if i > 1 and j > 1 and typed[i - 1] == word[j - 2] and typed[i - 2] == word[j - 1] \
                    and typed[i - 1] != typed[i - 2]:
                cost[i][j] = min(cost[i][j], cost[i - 2][j - 2] + SLIP)  # swapped letters
    return math.exp(-cost[n][m])


def decide(bench, one, two, typed, taps, sigma, margin=ev.MARGIN, floor=False):
    """SuggestionProvider.autocorrection for a non-word, as typo_bench's
    Bench.decide, with the tap channel in place of weightPerTypo when
    `sigma` is given."""
    scored = [s for s in bench.scored(one, two, typed) if s[2] <= ev.max_typos_for(typed)]
    if sigma:
        scored = sorted(((tap_channel(typed, taps, w, sigma, floor) * ev.WEIGHT_PER_LENGTH_CHANGE ** abs(len(w) - len(typed))
                          * ev.probability(bench.model, w, one, two) if s < 1 else s, w, t) for s, w, t in scored),
                        key=lambda s: (-s[0], s[1]))
    if not scored:
        return None
    unsure = len(scored) > 1 and scored[0][0] < 1 and scored[0][0] < margin * scored[1][0]
    if scored[0][1] == typed or unsure:
        return ev.real_word_correction(bench.model, one, two, typed)
    return scored[0][1]


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("db")
    parser.add_argument("--text", required=True)
    parser.add_argument("--lang", choices=sorted(ev.LANGS), default="en")
    parser.add_argument("--cases", type=int, default=400)
    parser.add_argument("--spread", type=float, nargs="+", default=[0.25, 0.35],
                        help="tap scatter to simulate, in key widths")
    parser.add_argument("--sigma", type=float, nargs="+", default=[0.2, 0.3, 0.4],
                        help="tap scatter the ranker assumes")
    parser.add_argument("--aimed", type=float, nargs="+", default=[0.0, 0.25],
                        help="share of words with a tap aimed at a neighbouring key")
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args(argv)

    model = ev.Model(args.db, args.lang)
    bench = tb.Bench(model)
    contexts = tb.pick_cases(model, args.text, args.cases * 4, random.Random(args.seed))
    for spread, aimed in [(s, a) for a in args.aimed for s in args.spread]:
        rng = random.Random(args.seed)
        cases = []
        for one, two, word in contexts:
            typed = type_word(word, spread, rng, aimed)
            if typed and typed[0] != word and typed[0] not in model.unigrams:
                cases.append((one, two, word) + typed)
            if len(cases) == args.cases:
                break
        print(f"\ntaps scattered {spread} key widths, {aimed:.0%} aimed at a neighbour: {len(cases)} typo cases")
        for sigma, floor in [(None, False)] + [(s, f) for s in args.sigma for f in (False, True)]:
            out = [decide(bench, one, two, typed, taps, sigma, floor=floor) for one, two, word, typed, taps in cases]
            fixed = sum(o is not None and o.lower() == c[2] for o, c in zip(out, cases)) / len(cases)
            wrong = sum(o is not None and o.lower() not in (c[2], c[3]) for o, c in zip(out, cases)) / len(cases)
            label = "letters only" if sigma is None else f"taps, sigma {sigma}" + (", floored" if floor else "")
            print(f"  {label:28} fixed {fixed:6.1%}  wrong {wrong:5.1%}")


if __name__ == "__main__":
    main()
