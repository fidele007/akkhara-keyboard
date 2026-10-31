"""Compare a spelling batch against a baseline DB on identical inputs.

Run from ml/roman2khmer/: python -m comparison.compare_chat_spellings --before-db DB
Uses the shipped generated spellings, n-gram ranking, and the existing typing log.
Corpus samples check regressions; the curated inputs are coverage checks, not
an independent estimate of accuracy. Neural scoring is not evaluated here.
"""

import argparse
import csv
import importlib.util
from pathlib import Path

from comparison import compare_ranker as cr
from comparison import dictionary_ranker as dr


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--before-db", type=Path, required=True)
    parser.add_argument("--n", type=int, default=1000)
    parser.add_argument("--rows", type=Path, default=cr.config.ROOT / "data/chat_spellings.tsv")
    parser.add_argument("--before-ranker", type=Path,
                        help="Python ranker snapshot, when comparing a ranking change too")
    parser.add_argument("--after-ranker", type=Path, help="optional experimental reference ranker")
    args = parser.parse_args()
    before = dr.Dictionary(sqlite_path=args.before_db)
    after = dr.Dictionary()
    before_ranker = dr
    after_ranker = dr
    if args.before_ranker:
        spec = importlib.util.spec_from_file_location("before_ranker", args.before_ranker)
        before_ranker = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(before_ranker)
    if args.after_ranker:
        spec = importlib.util.spec_from_file_location("after_ranker", args.after_ranker)
        after_ranker = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(after_ranker)

    def suggest(d, typed, p1, p2, ranker=dr):
        ranked = ranker.rank(d, typed, p1, p2, cr.fuzzy(d, typed), limit=None,
                             generated_matches=cr.fuzzy(d, typed, d.generated_romans))
        return [word for word, *_ in ranked[:6]], ranker.safe_auto_commit(ranked)
    # The same shipped spelling table is used for both dictionaries.
    for d in (before, after):
        d.generated.clear()
        for line in (cr.config.ROOT.parents[1] / "AkkharaKeyboardExtension/RomanSpellings.tsv").read_text().splitlines():
            roman, word, probability = line.split("\t")
            d.generated[roman][word] = float(probability)
        d.generated_romans = sorted(d.generated)
    metadata = {}
    for roman, words in before.roman_to_words.items():
        if cr.config.ROMAN_RE.fullmatch(roman):
            for word in words:
                metadata.setdefault(word, ([], None))[0].append(roman)
    for variants, _ in metadata.values():
        variants.sort()
    samples = cr.build_samples(before, args.n, seed=1234, words_meta=metadata)
    outcomes = {}
    for name, d in (("before", before), ("after", after)):
        results = []
        def system(d, t, p1, p2, *_):
            result = suggest(d, t, p1, p2, before_ranker if name == "before" else after_ranker)
            results.append(result)
            return result
        stats = cr.evaluate(d, samples, {name: system})
        outcomes[name] = list(results)
        print(name)
        for condition in ("full", "prefix", "typo"):
            n, top1, top2, commits, correct = stats[name, condition]
            print(f"  {condition}: top1 {top1}/{n}; top2 {top2}/{n}; "
                  f"auto-commit correct {correct}/{commits}")
        cr.evaluate_real(d, Path(__file__).with_name("roman_typing.tsv"), {name: system})
    print("\nCorpus inputs losing the intended word from the top two:")
    for sample, old, new in zip(samples, outcomes["before"], outcomes["after"]):
        p1, p2, word, _, condition, typed, _ = sample
        if word in old[0][:2] and word not in new[0][:2]:
            print(f"{condition} {typed!r}, context {p1} {p2}, wanted {word}: "
                  f"{old[0][:2]} → {new[0][:2]}")
    print("\nCurated inputs: before → after top two (sentence start)")
    with args.rows.open(encoding="utf-8") as source:
        for row in csv.DictReader(source, delimiter="\t"):
            for roman in row["roman"].split(","):
                old, _ = suggest(before, roman, "<s>", "<s>", before_ranker)
                new, _ = suggest(after, roman, "<s>", "<s>", after_ranker)
                print(f"{roman} → {row['khmer']}: {old[:2]} → {new[:2]}")


if __name__ == "__main__":
    main()
