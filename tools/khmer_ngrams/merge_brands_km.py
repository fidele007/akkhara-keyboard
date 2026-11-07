#!/usr/bin/env python3
"""Add the Khmer brands of brands_km.tsv to akkhara.sqlite and KhmerWords.txt.

    python3 tools/khmer_ngrams/merge_brands_km.py

Each line is `khmer<TAB>romans<TAB>count`. The ngram row (lang 0) is inserted
or raised to the count, its typed spellings merged into `other`; the word also
joins KhmerWords.txt and khmer-keep.txt so auto-correction leaves it alone. Safe to run twice.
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


def merge(db_path, words_path, tsv_path):
    """Returns (added, updated) ngram rows; appends missing words to `words_path`."""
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
    db.commit()
    db.close()
    # khmer-keep.txt feeds grow_vocab.py, so a regenerated KhmerWords.txt keeps them.
    for path in (words_path, os.path.join(HERE, "khmer-keep.txt")):
        with open(path, encoding="utf-8") as f:
            known = {line.split("#")[0].strip() for line in f}
        with open(path, "a", encoding="utf-8") as f:
            f.writelines(k + "\n" for k, _, _ in brands if k not in known)
    return added, updated


if __name__ == "__main__":
    print("added %d, updated %d" % merge(os.path.join(ROOT, "akkhara.sqlite"), os.path.join(ROOT, "KhmerWords.txt"),
                                        os.path.join(HERE, "brands_km.tsv")))
