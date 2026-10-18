#!/usr/bin/env python3
"""Next-word prediction on held-out Khmer text, for comparing databases.

    python3 tools/khmer_ngrams/evaluate.py --heldout build/khmer-heldout.txt.gz \\
        AkkharaKeyboardExtension/akkhara.sqlite build/akkhara.sqlite

The held-out file is build.py's: one segmented sentence per line. At sampled
positions whose word is in the dictionary, the keyboard's next-word tiers
(AkkharaDictionary.nextWords: after both words, then after the last one)
give the top 3; reports how often the word is first and in the top 3.

--keystrokes N types N held-out sentences out a scalar at a time and counts
the scalars the bar saves (keystrokes_saved): a next word before the word's
first scalar, a completion after. Each database splits the raw text with its
own words, so it compares vocabularies too. 2026-10-13, 2000 sentences:
shipped 72.0% (next word 29.8%, completing 42.3%); with 191 compounds whose
piece seldom stands alone (ឧស្សាហកម្ម) 72.1%; with all 2,260 dictionary
compounds of known words 71.8% (next word 27.5%, completing 44.3%). An upper
bound: picking a suggestion counts as free.
"""
import argparse
import gzip
import random
import sqlite3

START = "<s>"


def positions(path, n, seed):
    """Up to `n` sampled (prev_one, prev_two, word, sentence before it) from
    the held-out file."""
    rng = random.Random(seed)
    out = []
    seen = 0
    with gzip.open(path, "rt", encoding="utf-8") as f:
        for line in f:
            tokens = [START, START] + line.split()
            for i in range(2, len(tokens)):
                if tokens[i].startswith("<"):
                    continue
                seen += 1
                item = (tokens[i - 2], tokens[i - 1], tokens[i], tokens[2:i])
                # Reservoir sampling: uniform over every position.
                if len(out) < n:
                    out.append(item)
                elif (j := rng.randrange(seen)) < n:
                    out[j] = item
    return out


def top3(db, prev_one, prev_two):
    out = []
    for context in (f"{prev_one} {prev_two} ", f"{prev_two} "):
        if context.startswith("<unk>") or "<unk> " in context:
            continue
        gram = context.count(" ") + 1
        rows = db.execute("SELECT keyword FROM ngram WHERE lang = 0 AND gram = ? AND keyword >= ? AND keyword < ? "
                          "ORDER BY count DESC LIMIT 6", (gram, context, context + "\U0010ffff")).fetchall()
        for (keyword,) in rows:
            word = keyword[len(context):]
            if word not in out and not word.startswith("<"):
                out.append(word)
        if len(out) >= 3:
            break
    return out[:3]


def completions(db, prefix, prev_one, prev_two, limit=3):
    """AkkharaDictionary.completions (without the user's own counts): words
    starting with `prefix` seen after both words, then after the last one,
    then by frequency."""
    out = []
    for gram, context in ((3, f"{prev_one} {prev_two} "), (2, f"{prev_two} "), (1, "")):
        if "<unk>" in context:
            continue
        key = context + prefix
        rows = db.execute("SELECT keyword FROM ngram WHERE lang = 0 AND gram = ? AND keyword >= ? AND keyword < ? "
                          "ORDER BY count DESC LIMIT ?", (gram, key, key + "\U0010ffff", limit * 3)).fetchall()
        for (keyword,) in rows:
            word = keyword[len(context):]
            if word != prefix and " " not in word and not word.startswith("<") and word not in out:
                out.append(word)
        if len(out) >= limit:
            break
    return out[:limit]


def keystrokes_saved(db, texts):
    """Share of Khmer scalars the bar saves on `texts` (raw, spaceless): each
    word is typed a scalar at a time until it shows among the top 3, next
    words before its first scalar, completions after. Each database splits
    the text with its own words, so different vocabularies compare fairly."""
    from build import Segmenter
    seg = Segmenter(dict(db.execute("SELECT keyword, count FROM ngram WHERE lang = 0 AND gram = 1 AND keyword != ?",
                                    (START,))))
    next_saved = typed_saved = total = 0
    for text in texts:
        one, two = START, START
        for word, unknown in seg.segments(text):
            total += len(word)
            if not unknown:
                if word in top3(db, one, two):
                    next_saved += len(word)
                else:
                    for k in range(1, len(word)):
                        if word in completions(db, word[:k], one, two):
                            typed_saved += len(word) - k
                            break
            one, two = two, "<unk>" if unknown else word
    return 100 * next_saved / total, 100 * typed_saved / total


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--heldout", required=True)
    parser.add_argument("--n", type=int, default=20_000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--keystrokes", type=int, default=0,
                        help="also score keystrokes saved on this many held-out sentences (next word + completion)")
    parser.add_argument("--lstm", help="also score this word LSTM (tools/khmer_lm; path without .pt) "
                                       "on the whole sentence before the word")
    parser.add_argument("dbs", nargs="+")
    args = parser.parse_args()
    texts = []
    if args.keystrokes:
        with gzip.open(args.heldout, "rt", encoding="utf-8") as f:
            lines = [line.split() for line in f]
        texts = random.Random(args.seed).sample(
            ["".join(t) for t in lines if len(t) >= 3 and not any(x.startswith("<") for x in t)], args.keystrokes)
    sample = positions(args.heldout, args.n, args.seed)
    for path in args.dbs:
        db = sqlite3.connect(path)
        first = top = 0
        for one, two, word, _ in sample:
            guesses = top3(db, one, two)
            first += bool(guesses) and guesses[0] == word
            top += word in guesses
        if texts:
            nxt, comp = keystrokes_saved(db, texts)
            print(f"{path}: keystrokes saved {nxt + comp:.1f}% (next word {nxt:.1f}%, completing the word {comp:.1f}%)")
        db.close()
        print(f"{path}: next word first {100 * first / len(sample):.1f}%, "
              f"top 3 {100 * top / len(sample):.1f}% (n={len(sample)})")
    if args.lstm:
        import os
        import sys
        import numpy as np
        sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../ml/roman2khmer"))
        from comparison.compare_ranker import LSTM
        lm = LSTM(args.lstm)
        words = lm.words
        first = top = 0
        for _, _, word, left in sample:
            guesses = [words[i] for i in np.argsort(-lm.probabilities(left))[:8]
                       if not words[i].startswith("<")][:3]
            first += bool(guesses) and guesses[0] == word
            top += word in guesses
        print(f"{args.lstm}: next word first {100 * first / len(sample):.1f}%, "
              f"top 3 {100 * top / len(sample):.1f}% (n={len(sample)})")

if __name__ == "__main__":
    main()
