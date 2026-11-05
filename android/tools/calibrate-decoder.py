#!/usr/bin/env python3
"""Select a conservative offline decoder on calibration data; freeze before validation."""
import argparse
import hashlib
import json
from pathlib import Path
import re

import importlib.util

spec = importlib.util.spec_from_file_location("decoders", Path(__file__).with_name("compare-decoders.py"))
d = importlib.util.module_from_spec(spec)
spec.loader.exec_module(d)


def read(path):
    return json.loads(Path(path).read_text())


def write(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False))


def choose(row, policy):
    """No reference access: gate the existing weight-0.3 winner against greedy.

    Margin is a heuristic score gain per changed character, not a probability.
    A rejected winner leaves the whole phrase unchanged.
    """
    greedy = row["hypotheses"]["greedy"]
    if policy["mode"] == "greedy":
        return greedy
    candidates = row["nbest"]
    score = lambda c: c["ctc"] + 0.3 * c["lm"] - 0.5 * c["edits_from_greedy"]
    baseline = next(c for c in candidates if c["text"] == greedy)
    best = max(candidates, key=score)
    edits = best["edits_from_greedy"]
    if not 0 < edits <= policy["max_edits"]:
        return greedy
    if re.findall(r"\d+", greedy) != re.findall(r"\d+", best["text"]):
        return greedy
    if (baseline["ctc"] - best["ctc"]) / edits > 4.0:
        return greedy
    if (score(best) - score(baseline)) / edits < policy["min_gain_per_edit"]:
        return greedy
    return best["text"]


def evaluate(rows, policy):
    scored = []
    for row in rows:
        hypothesis = choose(row, policy)
        greedy = row["hypotheses"]["greedy"]
        ref = d.check.clean(row["reference"])
        scored.append({"file": row["file"], "audio_sha256": row["audio_sha256"],
                       "reference": row["reference"], "greedy": greedy, "selected": hypothesis,
                       "errors": {"greedy": d.check.edits(ref, d.check.clean(greedy)),
                                  "strict": d.check.edits(ref, d.check.clean(hypothesis))}})
    summary = {k: d.metrics(scored, k) for k in ("greedy", "strict")}
    summary["changed_clips"] = sum(d.check.clean(r["greedy"]) != d.check.clean(r["selected"]) for r in scored)
    summary["unchanged_error_clips"] = sum(r["errors"]["greedy"] == r["errors"]["strict"] and
                                         d.check.clean(r["greedy"]) != d.check.clean(r["selected"]) for r in scored)
    return {"summary": summary, "rows": scored}


def select(rows):
    grid = []
    for max_edits in (1, 2):
        for margin in (0.0, 1.0, 2.0, 4.0, 8.0):
            policy = {"mode": "gated", "max_edits": max_edits, "min_gain_per_edit": margin}
            summary = evaluate(rows, policy)["summary"]
            m = summary["strict"]
            eligible = (m["correct_clips_damaged"] == 0 and m["edits"] < summary["greedy"]["edits"]
                        and m["improved_clips"] >= 4 * m["worsened_clips"])
            grid.append({"policy": policy, "summary": summary, "eligible": eligible})
    eligible = [g for g in grid if g["eligible"]]
    # Prefer fewest errors, then fewer regressions, then the stricter gate.
    best = min(eligible, key=lambda g: (g["summary"]["strict"]["edits"],
               g["summary"]["strict"]["worsened_clips"], -g["policy"]["min_gain_per_edit"],
               g["policy"]["max_edits"])) if eligible else {"policy": {"mode": "greedy"}}
    return best["policy"], grid


def rows_from(path):
    result = read(path)
    return [r for value in result["sets"].values() for r in value["rows"]], result["config"]


def signature(config):
    return {k: config[k] for k in ("asr_sha256", "vocab_sha256", "lm_weights_sha256",
                                  "lm_vocab_sha256", "dictionary_sha256", "beam", "frame_topk")}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("calibrate", "validate"))
    parser.add_argument("--input", type=Path, required=True)
    parser.add_argument("--policy", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    rows, config = rows_from(args.input)
    if args.command == "calibrate":
        if args.policy.exists():
            parser.error("policy already exists; choose a new path to preserve the frozen artifact")
        policy, grid = select(rows)
        frozen = {"policy": policy, "fixed": {"lm_weight": 0.3, "edit_penalty": 0.5,
                  "max_acoustic_loss_per_edit": 4.0, "preserve_digit_strings": True},
                  "selection_rule": "zero damaged correct clips; positive net gain; at least 4 improved clips per worsened clip; otherwise greedy",
                  "input_sha256": d.sha(args.input), "script_sha256": d.sha(__file__),
                  "model_signature": signature(config),
                  "calibration_audio": [r["audio_sha256"] for r in rows],
                  "calibration_text_sha256": [hashlib.sha256(d.check.clean(r["reference"]).encode()).hexdigest() for r in rows]}
        write(args.policy, frozen)
        result = {"policy_sha256": d.sha(args.policy), "grid": grid, **evaluate(rows, policy)}
    else:
        frozen = read(args.policy)
        if frozen["script_sha256"] != d.sha(__file__) or frozen["model_signature"] != signature(config):
            parser.error("implementation or model changed since calibration")
        audio_overlap = set(frozen["calibration_audio"]) & {r["audio_sha256"] for r in rows}
        text_overlap = set(frozen["calibration_text_sha256"]) & {
            hashlib.sha256(d.check.clean(r["reference"]).encode()).hexdigest() for r in rows}
        if audio_overlap or text_overlap:
            parser.error("validation overlaps calibration audio or normalized reference text")
        result = {"policy_sha256": d.sha(args.policy), "input_sha256": d.sha(args.input),
                  "audio_overlaps": 0, "normalized_text_overlaps": 0,
                  "speaker_validation": "not established: source lacks speaker IDs",
                  **evaluate(rows, frozen["policy"])}
    write(args.output, result)
    print(json.dumps({"policy": frozen["policy"], "summary": result["summary"]}, indent=2))


if __name__ == "__main__":
    main()
