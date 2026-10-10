"""Merges the reviewed rows of missing_words.tsv into akkhara.sqlite.

A row counts as reviewed once its `roman` column is filled. A word already
in the lexicon gets the new romanizations added to its `other`; a new word
becomes a Khmer unigram counted by `wiki_count`, or by DEFAULT_COUNT for the
hand-added rows. Safe to re-run. Re-run `python -m spelling.g2p` afterwards.

Usage: python -m data.merge_missing_words   (run from ml/roman2khmer/)
"""

import re
import sqlite3
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import config

TSV_PATH = Path(__file__).resolve().parent / "missing_words.tsv"
# ponytail: flat guesses for rows with no corpus count; tune if they rank badly.
DEFAULT_COUNT = {"manual": 1000, "lexicon": 100, "name": 50}


def romans(cell):
    """'cape verde,cap-vert' -> ['capeverde', 'capvert']: letters only, like the stored ones."""
    out = []
    for r in cell.split(","):
        r = re.sub(r"[^a-z]", "", r.lower())
        if r and r not in out:
            out.append(r)
    return out


def main():
    rows = [l.rstrip("\n").split("\t") for l in TSV_PATH.open(encoding="utf-8")][1:]
    conn = sqlite3.connect(str(config.SQLITE_PATH))
    added = updated = 0
    for word, source, roman, *_ in rows:
        new = romans(roman)
        if not new:
            continue
        hit = conn.execute("SELECT other FROM ngram WHERE lang = 0 AND gram = 1 AND keyword = ?",
                           (word,)).fetchone()
        if hit is None:
            count = int(source) if source.isdigit() else DEFAULT_COUNT[source]
            conn.execute("INSERT INTO ngram (keyword, count, gram, lang, other) VALUES (?, ?, 1, 0, ?)",
                         (word, count, ",".join(new)))
            added += 1
            continue
        have = [r for r in (hit[0] or "").split(",") if r]
        merged = have + [r for r in new if r not in have]
        if merged != have:
            conn.execute("UPDATE ngram SET other = ? WHERE lang = 0 AND gram = 1 AND keyword = ?",
                         (",".join(merged), word))
            updated += 1
    conn.commit()
    print(f"added {added} words, gave {updated} existing words new romanizations")


if __name__ == "__main__":
    main()
