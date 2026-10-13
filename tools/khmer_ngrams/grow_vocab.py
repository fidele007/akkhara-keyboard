#!/usr/bin/env python3
"""Write AkkharaKeyboardExtension/KhmerWords.txt: Khmer words auto-correction
leaves alone though the dictionary lacks them.

    python3 tools/khmer_ngrams/grow_vocab.py \\
        --names ~/.cache/akkhara-khmer-names \\
        --dictionary New.Khmer.Dictionary.2022.sqlite --dictionary chuonnath.sqlite \\
        --max-docs 500000 \\
        ~/.cache/akkhara-khmer-corpus/kmwiki-latest-pages-articles.xml.bz2 \\
        ~/.cache/akkhara-khmer-corpus/fineweb2-khm.parquet

6.7% of real Khmer text is chunks the dictionary segmenter can't read:
mostly names, loanwords, variant spellings and words it simply lacks, rarely
typos. To auto-correction each looks like a typo. Words from:

  dictionary  every headword of the reference dictionaries, variants
              (ម.ព. entries) too: the Khmer Dictionary 2022 (អនុម័តិ beside
              អនុម័ត) and Chuon Nath's (ទូរស័ព្ទ, where the 2022 one has
              ទូរសព្ទ);
  names       the Cambodia Gazetteer (provinces to villages, NCDD 2024, via
              Open Development Cambodia), Khmer Wikipedia titles Wikidata
              calls a person or a place, and kname's given names and
              surnames (MIT);
  common      chunks the segmenter can't read that come up at least
              --min-count times in the training documents (never the
              held-out ones, so evaluation stays fair), and stand alone
              between spaces in at least --standalone of them: a word missing
              from the dictionary does now and then; the leftover of a longer
              unknown word (ក់, ភិ, ធិបតេយ្យ) never does;
  keep        khmer-keep.txt, spellings checked by hand (ទូរស័ព្ទ beside
              ទូរសព្ទ).

Only well-formed, normalized Khmer the dictionary can't already read is
written. The dictionaries are the reference spelling: their headwords and
the kept words are always written; a name or common word one typo from one
of their headwords, or from a dictionary word --typo-ratio times as
common, is dropped: a typo listed as a word would never be corrected again.

The words don't join the dictionary itself: as words the segmenter would
cut typos with them (ម៉ាស|ុីន for ម៉ាសុីន), costing more fixes than they save
(ml/roman2khmer/comparison/compare_khmer_autocorrect.py). Instead a span
that is one of them is never corrected.
"""
import argparse
import json
import multiprocessing
import os
import re
import sqlite3
import sys
from collections import Counter

from build import KHMER, START, Segmenter, batches, is_khmer_letter, normalize, split_script
from mine_typos import one_typo, runs_of, split_sentences  # noqa: F401  (runs_of uses the worker's segmenter)
import mine_typos

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../ml/roman2khmer"))
from comparison.compare_khmer_autocorrect import fold, is_well_formed  # noqa: E402


def khmer_words(text):
    """The Khmer runs of a name: ហ៊ុន សែន -> [ហ៊ុន, សែន]; brackets dropped."""
    text = re.sub(r"\(.*?\)", " ", text)
    return [run for piece in re.split(r"[\s\-–,./]+", text) for khmer, run in split_script(piece) if khmer]


def names(folder):
    """(word, source) for every Khmer name word in the three sources."""
    out = []
    import openpyxl
    book = openpyxl.load_workbook(os.path.join(folder, "gazetteer-2024.xlsx"), read_only=True)
    for sheet in book.worksheets:
        for row in sheet.iter_rows(values_only=True):
            if row and row[0] in ("ខេត្ត", "រាជធានី", "ស្រុក", "ក្រុង", "ខណ្ឌ", "ឃុំ", "សង្កាត់", "ភូមិ") and row[2]:
                out += [(w, "gazetteer") for w in khmer_words(str(row[2]))]
    for title, _, kind in json.load(open(os.path.join(folder, "kmwiki-titles.json"), encoding="utf-8")):
        if kind in ("person", "place"):
            out += [(w, f"wikipedia {kind}") for w in khmer_words(title)]
    for entry in json.load(open(os.path.join(folder, "kname.json"), encoding="utf-8")):
        out += [(w, "kname") for w in khmer_words(entry["givenName"]) + khmer_words(entry["surname"])]
    return out


def _count_batch(batch):
    """Unknown-chunk counts in the training (not held-out) documents, and
    how often each is a whole run on its own."""
    unknown, alone, known = Counter(), Counter(), Counter()
    for _, text, held_out in batch:
        if held_out:
            continue
        for _, _, segs in runs_of(normalize(text)):
            unknown.update(t for t, u in segs if u)
            known.update(t for t, u in segs if not u)
            if len(segs) == 1 and segs[0][1]:
                alone[segs[0][0]] += 1
    return unknown, alone, known


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../..")
    parser.add_argument("--db", default=os.path.join(root, "AkkharaKeyboardExtension/akkhara.sqlite"))
    parser.add_argument("--out", default=os.path.join(root, "AkkharaKeyboardExtension/KhmerWords.txt"))
    parser.add_argument("--dictionary", required=True, action="append",
                        help="a reference dictionary sqlite (table entry, column keyword); repeatable")
    parser.add_argument("--keep", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "khmer-keep.txt"))
    parser.add_argument("--names", required=True, help="folder with gazetteer-2024.xlsx, kmwiki-titles.json, kname.json")
    parser.add_argument("--min-count", type=int, default=200, help="occurrences a common chunk needs")
    parser.add_argument("--min-scalars", type=int, default=4,
                        help="shorter additions are mostly syllables of spaced-out names (ម៉ា, សុ)")
    parser.add_argument("--standalone", type=float, default=0.15,
                        help="share of a common chunk's occurrences that must stand alone")
    parser.add_argument("--typo-ratio", type=float, default=20.0)
    parser.add_argument("--max-docs", type=int, default=None)
    parser.add_argument("--holdout-every", type=int, default=50, help="as build.py: these documents aren't read")
    parser.add_argument("--workers", type=int, default=max(1, multiprocessing.cpu_count() - 1))
    parser.add_argument("--report", help="write the added words here (TSV: word, source, corpus count)")
    parser.add_argument("corpus", nargs="+")
    args = parser.parse_args()

    db = sqlite3.connect(args.db)
    counts = dict(db.execute("SELECT keyword, count FROM ngram WHERE lang = ? AND gram = 1 AND keyword != ?",
                             (KHMER, START)))
    words = set(counts)

    # Raw counts on both sides: the table's are scaled to the old total.
    unknown, alone, known = Counter(), Counter(), Counter()
    with multiprocessing.Pool(args.workers, mine_typos._init, (counts,)) as pool:
        for c, a, k in pool.imap_unordered(_count_batch, batches(args.corpus, args.holdout_every, args.max_docs)):
            unknown.update(c)
            alone.update(a)
            known.update(k)
    print(f"{sum(unknown.values()):,} unknown chunks, {len(unknown):,} distinct", file=sys.stderr)

    candidates = {}
    for word, n in unknown.items():
        if n >= args.min_count and alone[word] >= max(10, args.standalone * n):
            candidates.setdefault(word, ("common", n))
    segmenter = Segmenter(counts)
    for word, source in names(args.names):
        if any(u for _, u in segmenter.segments(word)):
            candidates.setdefault(word, (source, unknown.get(word, 0)))

    # The leftover of a known word cut by an unknown neighbour (ង្ស័ of សង្ស័យ).
    folded = [fold(w) for w in words]

    def is_piece(word):
        f = fold(word)
        return any(f in w and f != w for w in folded)

    dictionary = {w.strip() for path in args.dictionary
                  for (w,) in sqlite3.connect(path).execute("SELECT keyword FROM entry")}
    for word in dictionary:
        candidates[word] = ("dictionary", unknown.get(word, 0))
    for line in open(args.keep, encoding="utf-8"):
        if line.strip() and not line.startswith("#"):
            candidates[line.split("#")[0].strip()] = ("keep", 0)

    added, why = [], Counter()
    for word, (source, n) in sorted(candidates.items()):
        if word in words:
            why["already a word"] += 1
        elif not all(is_khmer_letter(c) for c in word) or (
                len(word) < args.min_scalars and source not in ("dictionary", "keep")):
            why["too short or not Khmer letters"] += 1
        elif normalize(word) != word or not is_well_formed(word):
            why["not well-formed"] += 1
        elif source == "common" and is_piece(word):
            why["a piece of a dictionary word"] += 1
        elif source not in ("dictionary", "keep") and any(
                known[w] >= args.typo_ratio * max(n, 1) for w in one_typo(word, words)):
            why["one typo from a much commoner word"] += 1
        elif source not in ("dictionary", "keep") and any(True for _ in one_typo(word, dictionary)):
            why["one typo from a reference dictionary word"] += 1   # its spelling is the reference
        else:
            added.append((word, source, n))
    print(", ".join(f"{k}: {v:,}" for k, v in why.items()), file=sys.stderr)
    db.close()
    with open(args.out, "w", encoding="utf-8") as f:
        f.writelines(w + "\n" for w, _, _ in sorted(added))
    by_source = Counter(s.split()[0] if s.startswith("wikipedia") else s for _, s, _ in added)
    print(f"added {len(added):,} words: " + ", ".join(f"{k} {v:,}" for k, v in by_source.most_common()), file=sys.stderr)
    if args.report:
        with open(args.report, "w", encoding="utf-8") as f:
            f.writelines(f"{w}\t{s}\t{n}\n" for w, s, n in sorted(added, key=lambda r: -r[2]))


if __name__ == "__main__":
    main()
