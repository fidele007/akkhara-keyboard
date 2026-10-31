"""Evaluate the frozen chat fixture with runtime normalization and Latin guard.

python -m comparison.chat_benchmark --out /tmp/chat-results.json
No personal learning or neural model; English and French guards are enabled.
Observed log dev/test, supplied coverage, and authored checks remain separate.
"""

import argparse
from collections import defaultdict
import importlib.util
import json
from pathlib import Path
import sqlite3

from comparison import compare_ranker as cr
from comparison import dictionary_ranker as dr

FIXTURE = Path(__file__).with_name("chat_benchmark.jsonl")


def load_dictionary(path):
    d = dr.Dictionary(sqlite_path=path)
    for line in (cr.config.ROOT.parents[1] / "AkkharaKeyboardExtension/RomanSpellings.tsv").read_text().splitlines():
        roman, word, probability = line.split("\t")
        d.generated[roman][word] = float(probability)
    d.generated_romans = sorted(d.generated)
    with sqlite3.connect(Path(path).resolve().as_uri() + "?mode=ro", uri=True) as conn:
        d.latin_counts = dict(conn.execute(
            "SELECT keyword,MAX(count) FROM ngram WHERE gram=1 AND lang IN (1,2) GROUP BY keyword"))
        d.latin_by_language = {
            lang: {gram: dict(conn.execute(
                "SELECT keyword,count FROM ngram WHERE lang=? AND gram=?", (lang, gram)))
                   for gram in (1, 2)} for lang in (1, 2)
        }
    return d


def is_khmer(word):
    return bool(word) and "ក" <= word[0] <= "ឳ"


def context_token(word):
    if word in ("<s>", "<num>", "<oth>"):
        return word
    if word and word[0].isnumeric():
        return "<num>"
    return word if is_khmer(word) else "<oth>"


def latin_word_key(word):
    word = word.lower().replace("’", "'")
    while word and not (word[0].isalpha() or word[0] == "'"):
        word = word[1:]
    while word and not (word[-1].isalpha() or word[-1] == "'"):
        word = word[:-1]
    return word


def preserves_latin_word(d, word, previous):
    """Mirror TypingRules.preservesLatinWord with English and French enabled."""
    if any(is_khmer(p) for p in previous):
        return False
    word = latin_word_key(word)
    if d.latin_counts.get(word, 0) >= 2000:
        return True
    words = [latin_word_key(p) for p in previous if p != "<s>"]
    words = [p for p in words if p]
    if not words or any(not any(c.isalpha() for c in p) or any(
            c not in "'-" and not (0x41 <= ord(c) <= 0x24f and c.isalpha()) for c in p) for p in words):
        return False
    fits = []
    for lang, grams in d.latin_by_language.items():
        if all(grams[1].get(p, 0) >= 100 and (grams[1][p] >= 2000 or
               (p not in d.roman_to_words and p not in d.generated)) for p in words):
            fits.append((sum(grams[1][p] for p in words), -lang, lang))
    if not fits:
        return False
    grams = d.latin_by_language[max(fits)[2]]
    return grams[1].get(word, 0) > 0 and grams[2].get(f"{latin_word_key(previous[-1])} {word}", 0) > 0


def evaluate(d, rows, ranker=dr):
    summaries = defaultdict(lambda: dict(n=0, positives=0, top1=0, top2=0, available=0,
                                        correct_commits=0, wrong_commits=0, safety=0, violations=0))
    results = []
    for row in rows:
        typed = row["typed"].lower().replace("'", "").replace("’", "")
        p1, p2 = row["prev_one"], row["prev_two"]
        one, two = (("<s>", "<s>") if not p2 or p2 == "<s>"
                    else (context_token(p1) if p1 else "<s>", context_token(p2)))
        ranked = ranker.rank(d, typed, one, two, cr.fuzzy(d, typed), limit=None,
                             generated_matches=cr.fuzzy(d, typed, d.generated_romans))
        words = [w for w, *_ in ranked]
        protected = preserves_latin_word(d, row["typed"], [p1, p2])
        commit = (words[0] if words and ranker.safe_auto_commit(ranked) and not protected
                  and row.get("phase", "complete") == "complete" else None)
        expected, forbidden = row["expected"], row["forbidden"]
        position = words.index(expected) + 1 if expected in words else None
        s = summaries[row["split"]]
        s["n"] += 1
        if expected:
            s["positives"] += 1
            s["top1"] += position == 1
            s["top2"] += position is not None and position <= 2
            s["available"] += position is not None and (position <= 6 or ranked[position - 1][2] in (1.0, 0.5))
            s["correct_commits"] += commit == expected
            s["wrong_commits"] += commit is not None and commit != expected
        if forbidden:
            s["safety"] += 1
            s["violations"] += commit is not None and (forbidden == "*" or commit == forbidden)
        results.append(dict(**row, top=words[:6], rank=position, commit=commit, latin_guard=protected))
    return dict(summaries), results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, default=cr.config.SQLITE_PATH)
    parser.add_argument("--ranker", type=Path, help="optional reference implementation snapshot")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--split", action="append", help="evaluate only named split(s)")
    args = parser.parse_args()
    ranker = dr
    if args.ranker:
        spec = importlib.util.spec_from_file_location("benchmark_ranker", args.ranker)
        ranker = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(ranker)
    rows = [json.loads(line) for line in FIXTURE.read_text().splitlines()]
    if args.split:
        rows = [row for row in rows if row["split"] in args.split]
    summaries, results = evaluate(load_dictionary(args.db), rows, ranker)
    report = dict(config=dict(neural=False, personal=False, latin_languages=[1, 2], latin_guard="context+phrase"),
                  summary=summaries, cases=results)
    print(json.dumps(summaries, ensure_ascii=False, indent=2))
    if args.out:
        args.out.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
