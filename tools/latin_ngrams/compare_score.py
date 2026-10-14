#!/usr/bin/env python3
"""Score compare_ios.sh's runs: Apple's keyboard against Akkhara's.

    python3 tools/latin_ngrams/compare_score.py build/compare

Reads <keyboard>_<lang>.tsv (kind, typed, expected, got, text). A typo is
fixed (got the expected word), wrong (another word) or missed (left as
typed); a keep case is changed when the right word was replaced. Case and
curly apostrophes are ignored. Also lists the typos only one keyboard fixed.

Only cases whose context and typed word are plain a-z are scored: the UI test
types other characters (accents, apostrophes) with typeText, which garbles
Akkhara's view of the word (aujourd'hui → aaujourd'hui). Rows follow
cases_<lang>.tsv line by line.
"""
import os
import re
import sys

PLAIN = re.compile(r"[a-z ]*")


def norm(word):
    return word.lower().replace("’", "'")


def plain_cases(path):
    """Per line of the cases file: whether its context and typed word are plain a-z."""
    with open(path, encoding="utf-8") as f:
        return [bool(PLAIN.fullmatch(p[1])) and bool(PLAIN.fullmatch(p[2]))
                for p in (line.rstrip("\n").split("\t") for line in f)]


def load(path, keep):
    rows = []
    with open(path, encoding="utf-8") as f:
        for line, plain in zip(f, keep):
            parts = line.rstrip("\n").split("\t")
            if plain and len(parts) >= 4:
                kind, typed, expected, got = (norm(p) for p in parts[:4])
                rows.append((kind, typed, expected, got))
    return rows


def score(rows):
    typos = [r for r in rows if r[0] == "typo"]
    keeps = [r for r in rows if r[0] == "keep"]
    fixed = sum(got == expected for _, _, expected, got in typos)
    missed = sum(got == typed for _, typed, expected, got in typos if got != expected)
    changed = sum(got != expected for *_, expected, got in keeps)
    right = fixed + len(keeps) - changed
    return {"typos": len(typos), "fixed": fixed, "wrong": len(typos) - fixed - missed, "missed": missed,
            "keeps": len(keeps), "changed": changed, "words right": right / len(rows)}


def main(folder):
    for lang in ("en", "fr"):
        keep = plain_cases(os.path.join(folder, f"cases_{lang}.tsv"))
        runs = {kb: load(p, keep) for kb in ("apple", "akkhara")
                if os.path.exists(p := os.path.join(folder, f"{kb}_{lang}.tsv")) and os.path.getsize(p)}
        if not runs:
            continue
        print(f"\n{lang}: {sum(keep)} of {len(keep)} cases plain a-z")
        print(f"{'keyboard':10} {'fixed':>12} {'wrong':>12} {'missed':>12} {'changed':>12} {'words right':>12}")
        for kb, rows in runs.items():
            s = score(rows)
            pct = lambda n, d: f"{n}/{d} {n / d:4.0%}" if d else "-"
            print(f"{kb:10} {pct(s['fixed'], s['typos']):>12} {pct(s['wrong'], s['typos']):>12} "
                  f"{pct(s['missed'], s['typos']):>12} {pct(s['changed'], s['keeps']):>12} {s['words right']:12.1%}")
        if len(runs) == 2:
            apple = {(r[0], r[1], r[2]): r[3] for r in runs["apple"]}
            for kb, other in (("akkhara", "apple"), ("apple", "akkhara")):
                mine = {(r[0], r[1], r[2]): r[3] for r in runs[kb]}
                theirs = apple if other == "apple" else {(r[0], r[1], r[2]): r[3] for r in runs["akkhara"]}
                only = [f"{k[1]}→{k[2]} ({other}: {theirs[k]})" for k, got in mine.items()
                        if k[0] == "typo" and k in theirs and got == k[2] and theirs[k] != k[2]]
                print(f"  only {kb} fixed ({len(only)}): " + ", ".join(only[:12]))
            for kb in runs:
                bad = [f"{r[2]}→{r[3]}" for r in runs[kb] if r[0] == "keep" and r[3] != r[2]]
                print(f"  {kb} changed right words ({len(bad)}): " + ", ".join(bad[:12]))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "build/compare")
