#!/usr/bin/env python3
"""Remove tokenizer debris from the English n-grams in akkhara.sqlite.

The English tables (inherited from Khmerlang, no build script) were counted
from news text split on apostrophes, digits and accents, leaving fragments
that out-rank real words as spelling corrections: "th" (5th, 3064×) beat
"the" for "teh", "caf" is café, "ve" is I've. Deletes each junk token's
unigram and every bigram/trigram containing it. Idempotent.

    python3 tools/clean_english_ngrams.py [path/to/akkhara.sqlite]
"""
import sqlite3
import sys

ENGLISH = 1

JUNK = {
    # Ordinal suffixes of numbers (5th, 1st, 2nd, 3rd).
    "th", "st", "nd", "rd",
    # Contraction tails split at the apostrophe (I've, we'll, we're).
    "ve", "ll", "re",
    # Words cut at an accented letter (café, Pokémon).
    "caf", "pok",
    # Stray single letters (a and i are words; capitalised ones are initials).
    "s", "m", "p", "n", "t", "o", "y",
    # Contractions missing their apostrophe that aren't words themselves.
    "dont", "thats", "im",
}


def main(path):
    db = sqlite3.connect(path)
    before = db.execute("SELECT COUNT(*) FROM ngram WHERE lang = ?", (ENGLISH,)).fetchone()[0]
    for word in sorted(JUNK):
        db.execute(
            """DELETE FROM ngram WHERE lang = ? AND (
                   keyword = ? OR keyword LIKE ? OR keyword LIKE ? OR keyword LIKE ?)""",
            (ENGLISH, word, f"{word} %", f"% {word}", f"% {word} %"))
    db.commit()
    after = db.execute("SELECT COUNT(*) FROM ngram WHERE lang = ?", (ENGLISH,)).fetchone()[0]
    db.execute("VACUUM")
    db.close()
    print(f"removed {before - after} English rows ({before} → {after})")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "AkkharaKeyboardExtension/akkhara.sqlite")
