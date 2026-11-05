#!/usr/bin/env python3
"""Test agreement plus neural margins over original and competing replacements.

Uses saved confidence/N-best features only. Thresholds are log-score differences,
not calibrated probabilities. Never changes applications or model assets.
"""
import argparse
import hashlib
import importlib.util
from pathlib import Path
import re

spec = importlib.util.spec_from_file_location("confidence", Path(__file__).with_name("confidence-decoder.py"))
c = importlib.util.module_from_spec(spec)
spec.loader.exec_module(c)
d, base = c.d, c.base


def score(candidate):
    return candidate["ctc"] + .3 * candidate["lm"] - .5 * candidate["edits_from_greedy"]


def evidence(row, threshold):
    """No reference/diagnostic labels; all plausible eligible alternatives compete.

    Collapse punctuation/spacing equivalents before measuring a rival margin.
    Keep the original exactly, and require a distinct non-original rival.
    """
    greedy = row["hypotheses"]["greedy"]
    original = next(x for x in row["nbest"] if x["text"] == greedy)
    normalized = d.check.clean(greedy)
    groups = {}
    for x in row["nbest"]:
        text = d.check.clean(x["text"])
        edits = x["edits_from_greedy"]
        if text == normalized or not 0 < edits <= 2 or not x["affected_words"]:
            continue
        if any(row["words"][i]["peak"] > threshold for i in x["affected_words"]):
            continue
        if re.findall(r"\d+", x["text"]) != re.findall(r"\d+", greedy):
            continue
        if (original["ctc"] - x["ctc"]) / edits > 4:
            continue
        if text not in groups or score(x) > score(groups[text]):
            groups[text] = x
    alternatives = list(groups.values())
    winner = max([original] + alternatives, key=score)
    if winner is original:
        return {"reason": "original_wins", "alternatives": len(alternatives)}
    rival = [x for x in alternatives if x is not winner]
    if not rival:
        return {"reason": "no_distinct_rival", "alternatives": len(alternatives)}
    return {"reason": "candidate", "alternatives": len(alternatives), "text": winner["text"],
            "lm_original_gap": winner["lm"] - original["lm"],
            "lm_rival_gap": winner["lm"] - max(x["lm"] for x in rival)}


def choose(row, policy):
    original = row["hypotheses"]["greedy"]
    if policy["mode"] == "greedy":
        return original
    e = evidence(row, policy["audio_threshold"])
    if e["reason"] != "candidate":
        return original
    # Positive margins also require the acoustic+LM winner to be the LM winner.
    if e["lm_original_gap"] < policy["original_gap"] or e["lm_rival_gap"] < policy["rival_gap"]:
        return original
    return e["text"]


def evaluate(rows, policy):
    scored = []
    reasons = {}
    for row in rows:
        selected = choose(row, policy)
        original = row["hypotheses"]["greedy"]
        e = evidence(row, policy.get("audio_threshold", .5582651074261096))
        reason = e["reason"]
        if reason == "candidate":
            reason = "accepted" if selected != original else "insufficient_neural_margin"
        reasons[reason] = reasons.get(reason, 0) + 1
        ref = d.check.clean(row["reference"])
        scored.append({"file": row["file"], "audio_sha256": row["audio_sha256"], "reference": row["reference"],
                       "greedy": original, "selected": selected, "evidence": e,
                       "errors": {"greedy": d.check.edits(ref, d.check.clean(original)),
                                  "combined": d.check.edits(ref, d.check.clean(selected))}})
    summary = {k: d.metrics(scored, k) for k in ("greedy", "combined")}
    changed = sum(r["greedy"] != r["selected"] for r in scored)
    summary.update({"changed_clips": changed,
                    "improved_fraction_of_changed": summary["combined"]["improved_clips"] / changed if changed else None,
                    "unchanged_error_changes": sum(r["greedy"] != r["selected"] and
                       r["errors"]["greedy"] == r["errors"]["combined"] for r in scored), "reasons": reasons})
    return {"summary": summary, "rows": scored}


def select(rows, audio_threshold):
    grid = []
    for original_gap in (2., 4., 8.):
        for rival_gap in (1., 2., 4.):
            policy = {"mode": "combined", "audio_threshold": audio_threshold,
                      "original_gap": original_gap, "rival_gap": rival_gap}
            summary = evaluate(rows, policy)["summary"]
            m = summary["combined"]
            eligible = (summary["changed_clips"] >= 5 and m["correct_clips_damaged"] == 0
                        and m["edits"] < summary["greedy"]["edits"]
                        and m["improved_clips"] >= 4 * m["worsened_clips"])
            grid.append({"policy": policy, "summary": summary, "eligible": eligible})
    eligible = [g for g in grid if g["eligible"]]
    best = min(eligible, key=lambda g: (g["summary"]["combined"]["edits"],
               g["summary"]["combined"]["worsened_clips"], -g["policy"]["rival_gap"],
               -g["policy"]["original_gap"])) if eligible else {
                   "policy": {"mode": "greedy", "audio_threshold": audio_threshold}}
    return best["policy"], grid


def implementation():
    return {**c.implementation(), Path(__file__).name: d.sha(__file__)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("calibrate", "validate"))
    parser.add_argument("--input", type=Path, required=True)
    parser.add_argument("--policy", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--audio-policy", type=Path, default=d.ROOT / "android/evaluation/confidence-policy-2026-11-01.json")
    args = parser.parse_args()
    rows, config = base.rows_from(args.input)
    if config["confidence_implementation"] != c.implementation():
        parser.error("confidence implementation differs from extracted features")
    if args.command == "calibrate":
        if args.policy.exists():
            parser.error("refusing to overwrite frozen policy")
        audio = base.read(args.audio_policy)
        if audio["policy"].get("metric") != "peak" or base.signature(config) != audio["model_signature"]:
            parser.error("expected the existing peak-confidence policy and matching models")
        policy, grid = select(rows, audio["policy"]["threshold"])
        frozen = {"policy": policy, "implementation": implementation(), "model_signature": base.signature(config),
                  "input_sha256": d.sha(args.input), "audio_policy_sha256": d.sha(args.audio_policy),
                  "eligibility": "at least 5 changed clips, positive net gain, zero damaged correct clips, at least 4 improved per worsened clip",
                  "audio": [r["audio_sha256"] for r in rows],
                  "texts": [hashlib.sha256(d.check.clean(r["reference"]).encode()).hexdigest() for r in rows],
                  "fixed": {"lm_weight": .3, "edit_penalty": .5, "max_edits": 2,
                            "max_acoustic_loss_per_edit": 4, "preserve_digit_strings": True,
                            "distinct_non_original_rival_required": True}}
        base.write(args.policy, frozen)
        report = {"grid": grid}
    else:
        frozen = base.read(args.policy)
        if frozen["implementation"] != implementation() or frozen["model_signature"] != base.signature(config):
            parser.error("implementation/model changed since calibration")
        if set(frozen["audio"]) & {r["audio_sha256"] for r in rows} or set(frozen["texts"]) & {
                hashlib.sha256(d.check.clean(r["reference"]).encode()).hexdigest() for r in rows}:
            parser.error("validation overlaps calibration")
        report = {"audio_overlaps": 0, "normalized_text_overlaps": 0,
                  "limitation": "reused recording split, not fresh speaker-disjoint acceptance"}
    report.update({"input_sha256": d.sha(args.input), "policy_sha256": d.sha(args.policy),
                   **evaluate(rows, frozen["policy"])})
    base.write(args.output, report)
    print({"policy": frozen["policy"], "summary": report["summary"]}, flush=True)


if __name__ == "__main__":
    main()
