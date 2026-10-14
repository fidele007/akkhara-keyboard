#!/usr/bin/env python3
"""Turn a log exported from the app (Settings › Learning & Dictionary ›
Record corrections) into rows of ml/roman2khmer/comparison/khmer_typo_review.tsv.

    python3 tools/khmer_ngrams/import_typing_log.py typing-log.jsonl >> \\
        ml/roman2khmer/comparison/khmer_typo_review.tsv

Each event is the keyboard's (TypingLog.swift). An auto-correction the user
kept is a right one (verdict yes); one they undid, or declined by picking the
text as typed, a wrong one (no, "not a typo"); a word they picked from the
bar for what they typed, the right fix (yes). Khmer only, unless --all.
Rows already in --existing (the review file, by default) are skipped.

    python3 tools/khmer_ngrams/import_typing_log.py --roman typing-log.jsonl >> \
        ml/roman2khmer/comparison/roman_typing.tsv

--roman writes the roman words turned Khmer instead, for compare_ranker.py
--real: the roman typed, the Khmer committed or picked, the two words
before, the verdict, and the Khmer the bar offered with the pick's place
among them (rank, 0 first).
"""
import argparse
import csv
import json
import os
import sys

FIELDS = ["run", "prev_one", "prev_two", "typed", "proposed", "kind", "verdict", "right", "note"]
ROMAN_FIELDS = ["typed", "khmer", "prev_one", "prev_two", "verdict", "kind", "rank", "offered", "time"]


def rows(events, languages=("km",)):
    """Review rows for `events` (dicts, oldest first)."""
    applied = []   # [event, undone]
    out = []
    for e in events:
        if e["language"] not in languages:
            continue
        if e["kind"] == "applied":
            applied.append([e, False])
        elif e["kind"] == "undone":
            for item in reversed(applied):
                if (item[0]["typed"], item[0]["correction"]) == (e["typed"], e["correction"]) and not item[1]:
                    item[1] = True
                    break
        elif e["kind"] == "declined":
            out.append(row(e, "log: declined", "no", "not a typo"))
        elif e["kind"] == "picked":
            out.append(row(e, "log: picked", "yes", ""))
    for e, undone in applied:
        mode = "as you type" if e.get("asYouType") else "on space"
        out.append(row(e, f"log: undone {mode}" if undone else f"log: kept {mode}",
                       "no" if undone else "yes", "not a typo" if undone else ""))
    return out


def row(e, kind, verdict, right):
    return {"run": e["run"], "prev_one": e["prevOne"], "prev_two": e["prevTwo"], "typed": e["typed"],
            "proposed": e["correction"], "kind": kind, "verdict": verdict, "right": right, "note": e["time"],
            "rank": "" if e.get("rank") is None else e["rank"], "offered": " ".join(e.get("offered") or [])}


def roman_rows(events):
    """compare_ranker --real rows for the roman words in `events`."""
    return [{"typed": r["typed"], "khmer": r["proposed"], "prev_one": r["prev_one"], "prev_two": r["prev_two"],
             "verdict": r["verdict"], "kind": r["kind"], "rank": r["rank"], "offered": r["offered"], "time": r["note"]}
            for r in rows(events, ("roman",))]


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("log", help="typing-log.jsonl exported from the app")
    parser.add_argument("--all", action="store_true", help="every language, not only Khmer")
    parser.add_argument("--roman", action="store_true", help="roman words turned Khmer, for compare_ranker --real")
    parser.add_argument("--existing", default=os.path.join(here, "../../ml/roman2khmer/comparison/khmer_typo_review.tsv"))
    args = parser.parse_args()
    events = [json.loads(line) for line in open(args.log, encoding="utf-8") if line.strip()]
    if args.roman:
        out = csv.DictWriter(sys.stdout, ROMAN_FIELDS, delimiter="\t", lineterminator="\n")
        found = roman_rows(events)
        out.writerows(found)
        print(f"{len(events)} events, {len(found)} roman rows", file=sys.stderr)
        return
    seen = set()
    if os.path.exists(args.existing):
        seen = {(r["run"], r["typed"], r["proposed"]) for r in csv.DictReader(open(args.existing, encoding="utf-8"),
                                                                             delimiter="\t")}
    out = csv.DictWriter(sys.stdout, FIELDS, delimiter="\t", lineterminator="\n", extrasaction="ignore")
    n = 0
    for r in rows(events, ("km", "roman", "latin") if args.all else ("km",)):
        if (r["run"], r["typed"], r["proposed"]) not in seen:
            seen.add((r["run"], r["typed"], r["proposed"]))
            out.writerow(r)
            n += 1
    print(f"{len(events)} events, {n} new rows", file=sys.stderr)


if __name__ == "__main__":
    main()
