#!/usr/bin/env python3
"""Offline acoustic-confidence localization and word-restricted neural rescoring.

Reuses recorded N-best hypotheses and cached ONNX logits. Never runs inference,
changes app behavior, or trains on validation references.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re

import numpy as np

import importlib.util

spec = importlib.util.spec_from_file_location("calibrate", Path(__file__).with_name("calibrate-decoder.py"))
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)
d = base.d
METRICS = ("peak", "entropy")
QUANTILES = (0.1, 0.2, 0.3)


def alignment(source, target):
    """Minimum character edits as (source start, end); insertions have start=end.

    Deterministic ties: exact match, substitution, deletion, insertion. Source
    coordinates are Python codepoints in the same cleaned text used by CER.
    """
    n, m = len(source), len(target)
    costs = np.zeros((n + 1, m + 1), dtype=np.int32)
    costs[:, 0], costs[0, :] = np.arange(n + 1), np.arange(m + 1)
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            costs[i, j] = min(costs[i - 1, j - 1] + (source[i - 1] != target[j - 1]),
                              costs[i - 1, j] + 1, costs[i, j - 1] + 1)
    spans, i, j = [], n, m
    while i or j:
        if i and j and source[i - 1] == target[j - 1] and costs[i, j] == costs[i - 1, j - 1]:
            i -= 1
            j -= 1
        elif i and j and costs[i, j] == costs[i - 1, j - 1] + 1:
            spans.append((i - 1, i))
            i -= 1
            j -= 1
        elif i and costs[i, j] == costs[i - 1, j] + 1:
            spans.append((i - 1, i))
            i -= 1
        else:
            spans.append((i, i))
            j -= 1
    return list(reversed(spans))


def affected(words, spans):
    """Insertions at word boundaries require BOTH neighboring words uncertain."""
    indices = set()
    for start, end in spans:
        hits = {i for i, w in enumerate(words) if
                (w["start"] < end and start < w["end"] if start < end
                 else w["start"] <= start <= w["end"])}
        if not hits:
            raise ValueError("edit falls outside confidence word coverage")
        indices.update(hits)
    return sorted(indices)


def token_confidence(chunks, pieces, allowed):
    """Mirror greedy CTC collapse; peak matches the apps, entropy uses full vocab.

    Entropy certainty = 1 - H(p)/log(vocabulary size), averaged over nonblank
    frames of an emitted token. Word scores take the weakest overlapping token.
    Blank-only frames do not become words or contribute to token certainty.
    """
    text, features = [], []
    for logits in chunks:
        emitted = []
        lp = d.log_probs(logits)
        probabilities = np.exp(lp)
        certainty = 1 + np.sum(probabilities * lp, axis=1) / np.log(lp.shape[1])
        ids = np.where(allowed, logits, -np.inf).argmax(-1)
        start = 0
        while start < len(ids):
            end = start + 1
            while end < len(ids) and ids[end] == ids[start]:
                end += 1
            token = int(ids[start])
            if token and not pieces[token].startswith("<"):
                piece = pieces[token]
                values = {"peak": float(probabilities[start:end, token].max()),
                          "entropy": float(np.clip(certainty[start:end].mean(), 0, 1))}
                emitted.append(piece)
                for ch in piece:
                    features.extend([values] * len(d.check.clean(ch)))
            start = end
        text.append(" ".join("".join(emitted).split()))
    return " ".join("".join(text).split()), features


def word_spans(text, seg):
    """Dictionary words/unknown runs; original boundaries and offsets preserved."""
    words, offset, run, kind = [], 0, "", None

    def flush():
        nonlocal offset, run
        if not run:
            return
        parts = seg._segmenter.segments(run) if kind else [(run, False)]
        for word, unknown in parts:
            words.append({"text": word, "start": offset, "end": offset + len(word), "unknown": unknown})
            offset += len(word)
        run = ""

    for ch in text:
        if not d.check.clean(ch):
            flush()
            kind = None
            continue
        next_kind = seg.is_khmer_letter(ch)
        if kind != next_kind:
            flush()
            kind = next_kind
        run += ch
    flush()
    assert "".join(w["text"] for w in words) == d.check.clean(text)
    return words


def annotate(rows, config, manifest, cache, asr):
    source = {Path(r["audio"]).name: r for r in
              (json.loads(s) for s in manifest.read_text().splitlines())}
    if len(source) != len(rows):
        raise ValueError("manifest needs unique filenames matching the N-best set")
    model_dir = asr / "build/khmer_asr/onnx/omni-khm-onnx-int8"
    if d.sha(model_dir / "vocab.json") != config["vocab_sha256"]:
        raise ValueError("vocabulary differs from N-best run")
    vocab = base.read(model_dir / "vocab.json")
    pieces = [""] * len(vocab)
    for piece, i in vocab.items():
        pieces[i] = piece
    allowed = np.array([i == 0 or (not s.startswith("<") and not any(ord(c) < 128 and c.isalpha() for c in s))
                        for i, s in enumerate(pieces)])
    db = d.ROOT / "AkkharaKeyboardExtension/akkhara.sqlite"
    if d.sha(db) != config["dictionary_sha256"]:
        raise ValueError("dictionary differs from N-best run")
    seg = d.module("confidence_segmenter", d.ROOT / "tools/khmer_ngrams/build.py")
    _, counts = seg.read_vocab(str(db))
    seg._init_worker(counts)
    output = []
    for row in rows:
        original = source[row["file"]]
        if original["text"] != row["reference"] or d.sha(original["audio"]) != row["audio_sha256"]:
            raise ValueError("audio or reference mismatch")
        key = hashlib.sha256((row["audio_sha256"] + config["asr_sha256"]).encode()).hexdigest()
        with np.load(cache / f"{key}.npz") as values:
            chunks = [values[k] for k in values.files]
        greedy, features = token_confidence(chunks, pieces, allowed)
        if greedy != row["hypotheses"]["greedy"]:
            raise ValueError("cached logits do not reproduce the recorded greedy transcript")
        words = word_spans(greedy, seg)
        for word in words:
            for metric in METRICS:
                word[metric] = min(f[metric] for f in features[word["start"]:word["end"]])
        reference_spans = alignment(d.check.clean(greedy), d.check.clean(row["reference"]))
        bad = set(affected(words, reference_spans))
        for i, word in enumerate(words):
            word["error"] = i in bad
        candidates = []
        for candidate in row["nbest"]:
            spans = alignment(d.check.clean(greedy), d.check.clean(candidate["text"]))
            assert len(spans) == candidate["edits_from_greedy"]
            candidates.append({**candidate, "affected_words": affected(words, spans)})
        output.append({**row, "words": words, "nbest": candidates,
                       "reference_insertion_edits": sum(a == b for a, b in reference_spans)})
    return output


def auc(labels, confidence):
    """Rank AUROC for error detection; low confidence predicts an error."""
    positives, negatives = sum(labels), len(labels) - sum(labels)
    if not positives or not negatives:
        return None
    order = np.argsort(-np.asarray(confidence), kind="stable")
    rank_sum, i = 0., 0
    while i < len(order):
        j = i + 1
        while j < len(order) and confidence[order[j]] == confidence[order[i]]:
            j += 1
        rank_sum += ((i + 1 + j) / 2) * sum(labels[k] for k in order[i:j])
        i = j
    return (rank_sum - positives * (positives + 1) / 2) / (positives * negatives)


def diagnose(rows, thresholds):
    words = [w for r in rows for w in r["words"]]
    labels = [w["error"] for w in words]
    errors = sum(labels)
    result = {"words": len(words), "error_words": errors, "error_word_rate": errors / max(1, len(words)),
              "reference_insertion_edits": sum(r["reference_insertion_edits"] for r in rows), "metrics": {}}
    for metric in METRICS:
        points = []
        for threshold in thresholds[metric]:
            flagged = [w for w in words if w[metric] <= threshold]
            hits = sum(w["error"] for w in flagged)
            points.append({"threshold": threshold, "flagged_words": len(flagged),
                           "flagged_fraction": len(flagged) / max(1, len(words)),
                           "error_precision": hits / max(1, len(flagged)),
                           "error_recall": hits / max(1, errors)})
        result["metrics"][metric] = {"error_detection_auc": auc(labels, [w[metric] for w in words]), "thresholds": points}
    return result


def choose(row, policy):
    """Eligibility uses only audio features, source word spans and candidate scores."""
    greedy = row["hypotheses"]["greedy"]
    if policy["mode"] == "greedy":
        return greedy
    metric, threshold = policy["metric"], policy["threshold"]
    score = lambda c: c["ctc"] + .3 * c["lm"] - .5 * c["edits_from_greedy"]
    baseline = next(c for c in row["nbest"] if c["text"] == greedy)
    eligible = [baseline]
    for candidate in row["nbest"]:
        edits = candidate["edits_from_greedy"]
        if not 0 < edits <= 2:
            continue
        if re.findall(r"\d+", greedy) != re.findall(r"\d+", candidate["text"]):
            continue
        if not candidate["affected_words"] or any(row["words"][i][metric] > threshold
                                                 for i in candidate["affected_words"]):
            continue
        if (baseline["ctc"] - candidate["ctc"]) / edits > 4:
            continue
        if (score(candidate) - score(baseline)) / edits <= policy["min_gain_per_edit"]:
            continue
        eligible.append(candidate)
    return max(eligible, key=score)["text"]


def evaluate(rows, policy):
    scored, correct_words_touched = [], 0
    for row in rows:
        text = choose(row, policy)
        candidate = next(c for c in row["nbest"] if c["text"] == text)
        correct_words_touched += sum(not row["words"][i]["error"] for i in candidate["affected_words"])
        reference = d.check.clean(row["reference"])
        scored.append({"file": row["file"], "audio_sha256": row["audio_sha256"], "reference": row["reference"],
                       "greedy": row["hypotheses"]["greedy"], "selected": text,
                       "errors": {"greedy": d.check.edits(reference, d.check.clean(row["hypotheses"]["greedy"])),
                                  "restricted": d.check.edits(reference, d.check.clean(text))}})
    return {"summary": {**{k: d.metrics(scored, k) for k in ("greedy", "restricted")},
                        "changed_clips": sum(r["greedy"] != r["selected"] for r in scored),
                        "correct_reference_aligned_words_touched": correct_words_touched}, "rows": scored}


def calibrate(rows):
    thresholds = {m: [float(np.quantile([w[m] for r in rows for w in r["words"]], q)) for q in QUANTILES]
                  for m in METRICS}
    grid = []
    for metric in METRICS:
        for q, threshold in zip(QUANTILES, thresholds[metric]):
            for margin in (0., 2.):
                policy = {"mode": "restricted", "metric": metric, "quantile": q,
                          "threshold": threshold, "min_gain_per_edit": margin}
                summary = evaluate(rows, policy)["summary"]
                m = summary["restricted"]
                eligible = (m["correct_clips_damaged"] == 0 and m["edits"] < summary["greedy"]["edits"]
                            and m["improved_clips"] >= 4 * m["worsened_clips"])
                grid.append({"policy": policy, "summary": summary, "eligible": eligible})
    eligible = [g for g in grid if g["eligible"]]
    best = min(eligible, key=lambda g: (g["summary"]["restricted"]["edits"],
               g["summary"]["restricted"]["worsened_clips"], g["policy"]["quantile"],
               -g["policy"]["min_gain_per_edit"], g["policy"]["metric"])) if eligible else {"policy": {"mode": "greedy"}}
    return best["policy"], thresholds, grid


def implementation():
    return {p.name: d.sha(p) for p in (Path(__file__), Path(__file__).with_name("compare-decoders.py"),
                                     d.ROOT / "tools/khmer_ngrams/build.py")}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("extract", "calibrate", "validate"))
    parser.add_argument("--input", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--policy", type=Path)
    parser.add_argument("--cache", type=Path, default=d.ROOT / "build/decoder-comparison")
    parser.add_argument("--asr", type=Path, default=d.ROOT.parent / "akkhara-asr")
    args = parser.parse_args()
    if args.command == "extract":
        if not args.manifest:
            parser.error("extract requires --manifest")
        rows, config = base.rows_from(args.input)
        rows = annotate(rows, config, args.manifest, args.cache, args.asr)
        base.write(args.output, {"config": {**config, "confidence_implementation": implementation(),
                   "nbest_sha256": d.sha(args.input), "confidence_manifest_sha256": d.sha(args.manifest)},
                   "sets": {"confidence": {"rows": rows}}})
        print("Extracted", len(rows), "clips without ASR/LM inference", flush=True)
        return
    if not args.policy:
        parser.error("calibrate/validate require --policy")
    rows, config = base.rows_from(args.input)
    if config["confidence_implementation"] != implementation():
        parser.error("confidence implementation changed since extraction")
    if args.command == "calibrate":
        if args.policy.exists():
            parser.error("refusing to overwrite frozen policy")
        policy, thresholds, grid = calibrate(rows)
        frozen = {"policy": policy, "diagnostic_thresholds": thresholds, "implementation": implementation(),
                  "model_signature": base.signature(config), "input_sha256": d.sha(args.input),
                  "audio": [r["audio_sha256"] for r in rows],
                  "texts": [hashlib.sha256(d.check.clean(r["reference"]).encode()).hexdigest() for r in rows],
                  "fixed": {"lm_weight": .3, "edit_penalty": .5, "max_edits": 2,
                            "max_acoustic_loss_per_edit": 4, "preserve_digit_strings": True},
                  "eligibility": "positive net gain, zero damaged correct clips, at least 4 improved per worsened clip"}
        base.write(args.policy, frozen)
        report = {"grid": grid}
    else:
        frozen = base.read(args.policy)
        if frozen["implementation"] != implementation() or frozen["model_signature"] != base.signature(config):
            parser.error("implementation/model differs from frozen calibration")
        audio = {r["audio_sha256"] for r in rows}
        texts = {hashlib.sha256(d.check.clean(r["reference"]).encode()).hexdigest() for r in rows}
        if audio & set(frozen["audio"]) or texts & set(frozen["texts"]):
            parser.error("validation overlaps calibration")
        report = {"audio_overlaps": 0, "normalized_text_overlaps": 0,
                  "limitation": "previously evaluated recording split; speaker-disjoint validation unavailable"}
    report.update({"input_sha256": d.sha(args.input), "policy_sha256": d.sha(args.policy),
                   "diagnostics": diagnose(rows, frozen["diagnostic_thresholds"]),
                   **evaluate(rows, frozen["policy"])})
    base.write(args.output, report)
    print(json.dumps({"policy": frozen["policy"], "diagnostics": report["diagnostics"],
                      "summary": report["summary"]}, indent=2), flush=True)


if __name__ == "__main__":
    main()
