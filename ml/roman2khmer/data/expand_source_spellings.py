"""Extract additional aliases for existing common words from the pinned MIT source.

Run before importing: python -m data.expand_source_spellings --source eng_khm_data.txt
Pass --db with the pre-import database to reproduce the checked-in TSV.
New aliases are literal-only: a source pair verifies a full spelling, not its
prefixes or possible typos. No words or corpus counts are added by this batch.
"""

import argparse
import csv
import hashlib
import re
import sqlite3
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SOURCE_SHA256 = "20158d40982b4860c2072038f751610b22815983d7be445021e2bcbe04501550"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--db", type=Path, default=ROOT / "AkkharaKeyboardExtension/akkhara.sqlite")
    parser.add_argument("--out", type=Path, default=Path(__file__).with_name("expanded_spellings.tsv"))
    args = parser.parse_args()
    raw = args.source.read_bytes()
    if hashlib.sha256(raw).hexdigest() != SOURCE_SHA256:
        raise ValueError("Source differs from the reviewed upstream commit; review it before importing")
    with sqlite3.connect(args.db.resolve().as_uri() + "?mode=ro", uri=True) as conn:
        words = {w: (count, set((other or "").split(","))) for w, count, other in conn.execute(
            "SELECT keyword,count,other FROM ngram WHERE lang=0 AND gram=1")}
    additions = defaultdict(set)
    for line in raw.decode("utf-8").splitlines():
        word, separator, variants = line.partition(":")
        word = word.strip()
        if not separator or word not in words or words[word][0] < 1000:
            continue
        for roman in variants.split(","):
            roman = roman.strip()
            if re.fullmatch("[a-z]{2,20}", roman) and roman not in words[word][1]:
                additions[word].add(roman)
    with args.out.open("w", encoding="utf-8", newline="") as target:
        writer = csv.writer(target, delimiter="\t", lineterminator="\n")
        writer.writerow(["khmer", "roman", "literal_only", "suggest_only"])
        for word in sorted(additions, key=lambda w: (-words[w][0], w)):
            variants = ",".join(sorted(additions[word]))
            writer.writerow([word, variants, variants, variants])
    print(f"{sum(map(len, additions.values()))} aliases for {len(additions)} existing words")


if __name__ == "__main__":
    main()
