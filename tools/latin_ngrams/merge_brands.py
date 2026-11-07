#!/usr/bin/env python3
"""Add the brands of brands.tsv to the English unigrams of akkhara.sqlite.

    python3 tools/latin_ngrams/merge_brands.py AkkharaKeyboardExtension/akkhara.sqlite

Each line is `Name<TAB>floor`. A brand the corpus lacks is inserted at the
floor count; one it has is raised to the floor if rarer. Either way `other`
becomes the brand's spelling (iPhone, YouTube). Safe to run twice; build.py
runs it after a rebuild with --brands. Android reads the same sqlite file.
"""
import sqlite3
import sys

ENGLISH = 1
COMMON = 100  # a lowercase word this frequent is more often the plain word than the brand


def read_brands(path):
    with open(path, encoding="utf-8") as f:
        return [tuple(line.rstrip("\n").split("\t")) for line in f if line.strip() and not line.startswith("#")]


def merge(db_path, tsv_path):
    """Insert or raise each brand; returns (added, raised)."""
    db = sqlite3.connect(db_path)
    added = raised = 0
    for name, floor in read_brands(tsv_path):
        lower, floor = name.lower(), int(floor)
        other = name if name != lower else ""
        row = db.execute("SELECT count FROM ngram WHERE gram = 1 AND lang = ? AND keyword = ?",
                         (ENGLISH, lower)).fetchone()
        if row and row[0] >= COMMON and not db.execute(
                "SELECT other FROM ngram WHERE gram = 1 AND lang = ? AND keyword = ?", (ENGLISH, lower)).fetchone()[0]:
            continue  # an everyday word (windows, apple) stays lowercase
        if row is None:
            db.execute("INSERT INTO ngram (keyword, count, gram, lang, other) VALUES (?, ?, 1, ?, ?)",
                       (lower, floor, ENGLISH, other))
            added += 1
        else:
            raised += row[0] < floor
            db.execute("UPDATE ngram SET count = MAX(count, ?), other = ? WHERE gram = 1 AND lang = ? AND keyword = ?",
                       (floor, other, ENGLISH, lower))
    db.commit()
    db.close()
    return added, raised


if __name__ == "__main__":
    import os
    here = os.path.dirname(os.path.abspath(__file__))
    print("added %d, raised %d" % merge(sys.argv[1], os.path.join(here, "brands.tsv")))
