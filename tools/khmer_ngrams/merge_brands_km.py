#!/usr/bin/env python3
"""Add the Khmer brands of brands_km.tsv to akkhara.sqlite and KhmerWords.txt.

    python3 tools/khmer_ngrams/merge_brands_km.py

Each line is `khmer<TAB>romans<TAB>count`. The ngram row (lang 0) is inserted
or raised to the count, its typed spellings merged into `other`; the word also
joins KhmerWords.txt and khmer-keep.txt so auto-correction leaves it alone. Safe to run twice.
Every brand here and in latin_ngrams/brands.tsv stays Latin on Space: its Khmer
is marked suggest_only in roman_literal_alias, offered in the bar but never auto-committed.
build.py does not rerun it: run it after a Khmer rebuild. Android reads the
same files.
"""
import os
import sqlite3

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..", "AkkharaKeyboardExtension")


def read_brands(path):
    with open(path, encoding="utf-8") as f:
        return [line.rstrip("\n").split("\t") for line in f if line.strip() and not line.startswith("#")]


def keep_latin(db, names):
    """Mark every Khmer word spelled exactly by a brand name as suggestion-only."""
    names = {n.lower() for n in names}
    pairs = [(roman, word) for word, other in
             db.execute("SELECT keyword, other FROM ngram WHERE gram = 1 AND lang = 0 AND other != ''")
             for roman in {r.strip().lower() for r in other.split(",")} & names]
    db.executemany("INSERT INTO roman_literal_alias (roman, word, suggest_only) VALUES (?, ?, 1) "
                   "ON CONFLICT (roman, word) DO UPDATE SET suggest_only = 1", pairs)
    return sorted(pairs)


def merge(db_path, words_path, tsv_path):
    """Returns (added, updated) ngram rows and the (roman, word) pairs kept Latin; appends missing words to `words_path`."""
    brands = read_brands(tsv_path)
    db = sqlite3.connect(db_path)
    added = updated = 0
    for khmer, romans, count in brands:
        row = db.execute("SELECT count, other FROM ngram WHERE gram = 1 AND lang = 0 AND keyword = ?",
                         (khmer,)).fetchone()
        if row is None:
            db.execute("INSERT INTO ngram (keyword, count, gram, lang, other) VALUES (?, ?, 1, 0, ?)",
                       (khmer, int(count), romans))
            added += 1
        else:
            have = [r for r in (row[1] or "").split(",") if r]
            merged = have + [r for r in romans.split(",") if r not in have]
            db.execute("UPDATE ngram SET count = MAX(count, ?), other = ? WHERE gram = 1 AND lang = 0 AND keyword = ?",
                       (int(count), ",".join(merged), khmer))
            updated += merged != have or row[0] < int(count)
    latin = read_brands(os.path.join(HERE, "..", "latin_ngrams", "brands.tsv"))
    kept = keep_latin(db, [b[0] for b in latin] + [r for _, romans, _ in brands for r in romans.split(",")])
    db.commit()
    db.close()
    # khmer-keep.txt feeds grow_vocab.py, so a regenerated KhmerWords.txt keeps them.
    for path in (words_path, os.path.join(HERE, "khmer-keep.txt")):
        with open(path, encoding="utf-8") as f:
            known = {line.split("#")[0].strip() for line in f}
        with open(path, "a", encoding="utf-8") as f:
            f.writelines(k + "\n" for k, _, _ in brands if k not in known)
    return added, updated, kept


if __name__ == "__main__":
    added, updated, kept = merge(os.path.join(ROOT, "akkhara.sqlite"), os.path.join(ROOT, "KhmerWords.txt"),
                                 os.path.join(HERE, "brands_km.tsv"))
    print("added %d, updated %d, kept Latin %d" % (added, updated, len(kept)))
    print(*("%s\t%s" % pair for pair in kept), sep="\n")
