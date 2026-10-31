"""Append reviewed roman spellings to Khmer unigrams.

Run from ml/roman2khmer/: python -m data.merge_chat_spellings [--apply]
Dry-run by default. Existing counts, spellings and other languages are preserved.
An optional count column explicitly supplies the weight for a missing word.
An optional literal_only column lists aliases that must not create prefix or
fuzzy matches; full spellings remain exact dictionary matches.
See chat_spellings.md for provenance and the evaluation of this batch.
"""

import argparse
import csv
import re
import sqlite3
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
ROWS = Path(__file__).with_name("chat_spellings.tsv")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path,
                        default=ROOT / "AkkharaKeyboardExtension/akkhara.sqlite")
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--rows", type=Path, default=ROWS)
    args = parser.parse_args()
    # Refuse a missing database rather than creating an empty one.
    with sqlite3.connect(args.db.resolve().as_uri() + "?mode=rw", uri=True) as conn:
        changes = []
        additions = []
        literal_aliases = []
        seen = set()
        with args.rows.open(encoding="utf-8") as source:
            for row in csv.DictReader(source, delimiter="\t"):
                word = row["khmer"]
                if not word or word in seen:
                    raise ValueError(f"Empty or duplicate word: {word}")
                seen.add(word)
                variants = row["roman"].split(",")
                if not variants or any(not re.fullmatch("[a-z]+", r) for r in variants):
                    raise ValueError(f"Invalid spellings for {word}")
                literal = set(filter(None, (row.get("literal_only") or "").split(",")))
                if not literal <= set(variants):
                    raise ValueError(f"Literal aliases must be listed spellings for {word}")
                suggestions = set(filter(None, (row.get("suggest_only") or "").split(",")))
                if not suggestions <= literal:
                    raise ValueError(f"Suggestion-only aliases must also be literal-only for {word}")
                literal_aliases.extend((roman, word, int(roman in suggestions)) for roman in sorted(literal))
                hits = conn.execute(
                    "SELECT rowid, other FROM ngram WHERE keyword=? AND lang=0 AND gram=1",
                    (word,)).fetchall()
                if not hits:
                    count = int(row.get("count") or 0)
                    if count <= 0:
                        raise ValueError(f"Missing word needs an explicit positive count: {word}")
                    additions.append((word, count, ",".join(dict.fromkeys(variants))))
                    print(f"{word}\t{','.join(variants)}\tnew word, weight {count}")
                    continue
                if len(hits) != 1:
                    raise ValueError(f"Expected one existing Khmer unigram for {word}")
                rowid, other = hits[0]
                have = (other or "").split(",") if other else []
                added = [r for r in dict.fromkeys(variants) if r not in have]
                if added:
                    changes.append((",".join(have + added), rowid))
                    print(f"{word}\t{','.join(added)}")
        if args.apply:
            if literal_aliases:
                conn.execute("CREATE TABLE IF NOT EXISTS roman_literal_alias "
                             "(roman TEXT NOT NULL, word TEXT NOT NULL, suggest_only INTEGER NOT NULL DEFAULT 0, "
                             "PRIMARY KEY (roman,word))")
                if "suggest_only" not in {r[1] for r in conn.execute("PRAGMA table_info(roman_literal_alias)")}:
                    conn.execute("ALTER TABLE roman_literal_alias ADD COLUMN suggest_only INTEGER NOT NULL DEFAULT 0")
                conn.executemany("INSERT INTO roman_literal_alias (roman,word,suggest_only) VALUES (?,?,?) "
                                 "ON CONFLICT(roman,word) DO UPDATE SET suggest_only=excluded.suggest_only "
                                 "WHERE suggest_only!=excluded.suggest_only",
                                 literal_aliases)
            conn.executemany("UPDATE ngram SET other=? WHERE rowid=?", changes)
            conn.executemany(
                "INSERT INTO ngram (keyword,count,gram,lang,other) VALUES (?,?,1,0,?)", additions)
        print(f"{'Updated' if args.apply else 'Would update'} {len(changes)} words")
        print(f"{'Added' if args.apply else 'Would add'} {len(additions)} words")


if __name__ == "__main__":
    main()
