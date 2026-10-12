#!/usr/bin/env python3
"""Next-word prediction on held-out Khmer text, for comparing databases.

    python3 tools/khmer_ngrams/evaluate.py --heldout build/khmer-heldout.txt.gz \\
        AkkharaKeyboardExtension/akkhara.sqlite build/akkhara.sqlite

The held-out file is build.py's: one segmented sentence per line. At sampled
positions whose word is in the dictionary, the keyboard's next-word tiers
(AkkharaDictionary.nextWords: after both words, then after the last one)
give the top 3; reports how often the word is first and in the top 3.
"""
import argparse
import gzip
import random
import sqlite3

START = "<s>"


def positions(path, n, seed):
    """Up to `n` sampled (prev_one, prev_two, word) from the held-out file."""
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
                item = (tokens[i - 2], tokens[i - 1], tokens[i])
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


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--heldout", required=True)
    parser.add_argument("--n", type=int, default=20_000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("dbs", nargs="+")
    args = parser.parse_args()
    sample = positions(args.heldout, args.n, args.seed)
    for path in args.dbs:
        db = sqlite3.connect(path)
        first = top = 0
        for one, two, word in sample:
            guesses = top3(db, one, two)
            first += bool(guesses) and guesses[0] == word
            top += word in guesses
        db.close()
        print(f"{path}: next word first {100 * first / len(sample):.1f}%, "
              f"top 3 {100 * top / len(sample):.1f}% (n={len(sample)})")


if __name__ == "__main__":
    main()
