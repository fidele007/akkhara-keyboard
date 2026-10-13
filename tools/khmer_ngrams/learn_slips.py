#!/usr/bin/env python3
"""Learn how often each Khmer typing slip happens, for auto-correction.

    python3 tools/khmer_ngrams/learn_slips.py build/khmer-real-typos.tsv

From real typos mined from web text (mine_typos.py), each distinct typo
aligned with its word (slips: Damerau-Levenshtein edits on scalars), writes
AkkharaKeyboardExtension/KhmerSlips.tsv: one slip per line, as
intended<TAB>typed<TAB>factor, where a substitution is one scalar each, a
scalar left out has typed "", one added has intended "", and two swapped are
two each. Only slips seen in at least --min-count distinct typos; factor is
(count / median count) ** --beta: how much likelier than an ordinary slip.
KhmerAutocorrect.SlipModel turns it into a weight (editPenalty x factor).

Typos with marks in the wrong order are left out: mend fixes those.
Each distinct typo counts once, so one common misspelling (សិទ្ឋិ, seen 37
times) doesn't outweigh many rarer ones.
"""
import argparse
import os
import sys
from collections import Counter

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../ml/roman2khmer"))
from comparison.compare_khmer_autocorrect import normalize, slips  # noqa: E402


def main():
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../..")
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("typos", help="khmer-real-typos.tsv from mine_typos.py")
    parser.add_argument("--out", default=os.path.join(root, "AkkharaKeyboardExtension/KhmerSlips.tsv"))
    parser.add_argument("--min-count", type=int, default=5)
    parser.add_argument("--beta", type=float, default=0.5)
    args = parser.parse_args()

    pairs = set()
    for line in open(args.typos, encoding="utf-8"):
        typed, intended, span, word, kind, *_ = line.rstrip("\n").split("\t")
        if kind != "mark order":
            pairs.add((normalize(span), word))
    count = Counter(s for typed, word in pairs for s in slips(typed, word))
    kept = {s: n for s, n in count.items() if n >= args.min_count}
    median = sorted(kept.values())[len(kept) // 2]
    with open(args.out, "w", encoding="utf-8") as f:
        for (intended, typed), n in sorted(kept.items(), key=lambda kv: (-kv[1], kv[0])):
            f.write(f"{intended}\t{typed}\t{(n / median) ** args.beta:.4f}\n")
    print(f"{len(pairs):,} typos, {len(count):,} slips, {len(kept):,} written (median {median})", file=sys.stderr)


if __name__ == "__main__":
    main()
