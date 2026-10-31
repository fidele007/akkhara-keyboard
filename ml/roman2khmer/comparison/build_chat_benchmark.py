"""Freeze logged chat examples, supplied mappings, and labeled constructed checks.

python -m comparison.build_chat_benchmark
Dev/test log groups are split by target word, not by individual occurrence.
Coverage and authored checks are reported separately from observed chat.
"""

import csv
import hashlib
import json
from pathlib import Path

HERE = Path(__file__).parent
OUT = HERE / "chat_benchmark.jsonl"


def build():
    rows = []
    with (HERE / "roman_typing.tsv").open(encoding="utf-8") as source:
        for i, r in enumerate(csv.DictReader(source, delimiter="\t"), 2):
            split = "dev" if int(hashlib.sha256(r["khmer"].encode()).hexdigest()[:8], 16) % 3 == 0 else "test"
            accepted = r["verdict"] == "yes"
            rows.append(dict(id=f"log-{i}", split=split, kind="logged", typed=r["typed"],
                             prev_one=r["prev_one"], prev_two=r["prev_two"],
                             expected=r["khmer"] if accepted else "",
                             forbidden="" if accepted else r["khmer"],
                             source=f"roman_typing.tsv:{i}"))
    with (HERE.parent / "data/user_spellings.tsv").open(encoding="utf-8") as source:
        for i, r in enumerate(csv.DictReader(source, delimiter="\t"), 1):
            rows.append(dict(id=f"user-{i}", split="coverage", kind="user-mapping", typed=r["roman"],
                             prev_one="<s>", prev_two="<s>", expected=r["khmer"], forbidden="",
                             source="project owner, 2026-10-31"))
    checks = [
        ("teas", "<s>", "<s>", "ផ្ទះ"), ("yy", "<s>", "<s>", "និយាយ"),
        ("te", "ចង់", "នៅ", "ទេ"), ("yu", "ម៉ោង", "<num>", "យប់"),
        ("mean", "<s>", "អូន", "មាន"),
    ]
    for i, (typed, p1, p2, expected) in enumerate(checks, 1):
        rows.append(dict(id=f"regression-{i}", split="regression", kind="constructed-context",
                         typed=typed, prev_one=p1, prev_two=p2, expected=expected, forbidden="",
                         source="explicit ambiguity/mixed-context regression"))
    for i, (typed, p1, p2) in enumerate([
        ("mean", "i", "really"), ("please", "<s>", "yes"), ("home", "go", "back"),
        ("yes", "<s>", "<s>"), ("sum", "the", "total"), ("ban", "lift", "the"),
    ], 1):
        rows.append(dict(id=f"latin-{i}", split="safety", kind="constructed-latin",
                         typed=typed, prev_one=p1, prev_two=p2, expected="", forbidden="*",
                         source="authored Latin preservation check"))
    # Authored phonetic challenges are not presented as observed user errors.
    for split, cases in [
        ("phonetic-dev", [("khnm", "ខ្ញុំ"), ("srlanh", "ស្រឡាញ់"), ("chmoy", "ជាមួយ"),
                          ("ssdei", "សួស្ដី"), ("koon", "កូន"), ("pmarn", "ប៉ុន្មាន")]),
        ("phonetic-test", [("nhm", "ញ៉ាំ"), ("salah", "សាលា"), ("krt", "គាត់"),
                           ("nyey", "និយាយ"), ("merle", "មើល"), ("pnneng", "ប៉ុណ្ណឹង")]),
    ]:
        for i, (typed, expected) in enumerate(cases, 1):
            rows.append(dict(id=f"{split}-{i}", split=split, kind="constructed-phonetic", typed=typed,
                             prev_one="<s>", prev_two="<s>", expected=expected, forbidden="",
                             source="authored spelling challenge; no new dictionary mapping"))
    for row in rows:
        row["phase"] = "prefix" if row["id"] == "regression-4" else "complete"
    return rows


if __name__ == "__main__":
    rows = build()
    OUT.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows), encoding="utf-8")
    print(f"Wrote {len(rows)} cases to {OUT}")
