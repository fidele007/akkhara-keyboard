#!/usr/bin/env python3
"""Compare local dictation checkpoints without changing or publishing app models.

Uses the existing akkhara-asr Python environment, checkpoints, audio and cached
hypotheses. Fresh runs use four CPU threads and Android's Khmer-only decoder.
"""
import argparse
import gc
import hashlib
import importlib.util
import json
from pathlib import Path
import sys
import time

import numpy as np
import onnxruntime as ort
import soundfile as sf
import torch

spec = importlib.util.spec_from_file_location("check_dictation", Path(__file__).with_name("check-dictation.py"))
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)


def score(rows):
    errors = sum(check.edits(check.clean(r["reference"]), check.clean(r["hypothesis"])) for r in rows)
    chars = sum(len(check.clean(r["reference"])) for r in rows)
    return {"clips": len(rows), "characters": chars, "edits": errors,
            "cer_percent": 100 * errors / max(chars, 1)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--asr", type=Path, required=True)
    parser.add_argument("--own", type=Path, required=True)
    parser.add_argument("--heldout-count", type=int, default=100)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    root = args.asr.resolve()
    sys.path.insert(0, str(root / "tools/khmer_asr"))
    from omni_ctc import load
    data = root / "build/khmer_asr"
    own = []
    for line in (args.own / "sentences.txt").read_text().splitlines():
        if line.strip():
            number, ref = line.split(". ", 1)
            own.append({"file": str(args.own / f"{number.zfill(2)}.wav"), "reference": ref})
    test = [{"file": r["audio"], "reference": r["text"]} for r in
            map(json.loads, (data / "manifest/test.jsonl").read_text().splitlines())]
    train_texts = {check.clean(r["text"]) for r in map(json.loads,
                   (data / "manifest/train.jsonl").read_text().splitlines())}
    unique = {}
    for row in test:
        text = check.clean(row["reference"])
        if text not in train_texts:
            unique.setdefault(text, row)
    # Fixed selection, one recording per sentence, independent of model errors.
    ordered = sorted(unique, key=lambda text: hashlib.sha256(("20261029:" + text).encode()).hexdigest())
    if not 0 < args.heldout_count <= len(ordered):
        raise ValueError("heldout-count exceeds eligible unique sentences")
    held = [unique[text] for text in ordered[:args.heldout_count]]
    sets = {"own_voice3": own, "fleurs_unique": held}
    own_texts = {check.clean(r["reference"]) for r in own}
    donated = data / "raw/donated/metadata.jsonl"
    donation_overlap = None
    if donated.exists():
        donated_texts = {check.clean(r["text"]) for r in map(json.loads, donated.read_text().splitlines())}
        donation_overlap = len(own_texts & donated_texts)
    result = {"selection": {"seed": "20261029", "eligible_unique_sentences": len(unique),
               "own_train_text_overlaps": len(own_texts & train_texts),
               "own_donation_text_overlaps": donation_overlap,
               "local_train_test_text_overlaps": sum(check.clean(r["reference"]) in train_texts for r in test),
               "heldout_files": [Path(r["file"]).name for r in held]}, "fresh": {}, "cached": {}}
    vocab = json.loads((data / "onnx/omni-khm-onnx-int8/vocab.json").read_text())
    pieces = [""] * len(vocab)
    for text, index in vocab.items(): pieces[index] = text
    allowed = np.array([i == 0 or (not text.startswith("<") and not any(
        ord(c) < 128 and c.isalpha() for c in text)) for i, text in enumerate(pieces)])
    for name in ("current_onnx_int8", "omni1_float32"):
        if name == "current_onnx_int8":
            options = ort.SessionOptions(); options.intra_op_num_threads = 4
            model = ort.InferenceSession(str(data / "onnx/omni-khm-onnx-int8/model.onnx"),
                                        sess_options=options, providers=["CPUExecutionProvider"])
            infer = lambda a: model.run(["logits"], {"audio": a[None]})[0][0]
        else:
            torch.set_num_threads(4)
            model, tokenizer, _ = load(str(root / "tools/khmer_asr/runs/omni1/best"))
            assert tokenizer.vocab == vocab
            model.eval()
            def infer(a):
                with torch.inference_mode():
                    return model(torch.from_numpy(a)[None], None)[0][0].numpy()
        result["fresh"][name] = {}
        for label, rows in sets.items():
            outputs = []; elapsed = duration = 0
            for i, row in enumerate(rows):
                samples, rate = sf.read(row["file"], dtype="float32", always_2d=True)
                if rate != 16000: raise ValueError(f"unexpected sample rate: {row['file']}")
                samples = samples.mean(1); duration += len(samples) / rate
                start_time = time.monotonic(); parts = []
                for start in range(0, len(samples), 30 * rate):
                    chunk = samples[start:start + 30 * rate]
                    if len(chunk) < 8000: chunk = np.pad(chunk, (0, 8000 - len(chunk)))
                    parts.append(check.greedy(infer(chunk), pieces, allowed))
                elapsed += time.monotonic() - start_time
                outputs.append({**row, "hypothesis": " ".join("".join(parts).split())})
                if (i + 1) % 10 == 0: print(name, label, i + 1, "/", len(rows), flush=True)
            result["fresh"][name][label] = {**score(outputs), "inference_seconds": elapsed,
                "audio_seconds": duration, "rows": outputs}
            print(name, label, json.dumps(score(outputs)), flush=True)
            args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2))
        del infer, model
        gc.collect()
    names = ["omnilingual-asr-khm-km", "omni1-km", "omniasr-ctc-1b-km-en-km", "turbo1", "qwen3-asr-0.6b-khmer"]
    for name in names:
        result["cached"][name] = {}
        for label, refs, path in (
            ("own_voice3", own, args.own / f"{name}.tsv"),
            ("fleurs_all", test, root / f"tools/khmer_asr/runs/eval/{name}_test.tsv")):
            lines = path.read_text().splitlines()
            if label == "own_voice3": lines = lines[1:]
            if len(lines) != len(refs): raise ValueError(f"incomplete cache: {path}")
            outputs = []
            for ref, line in zip(refs, lines):
                key, text, hypothesis = line.split("\t", 2)
                expected = Path(ref["file"]).stem if label == "own_voice3" else Path(ref["file"]).name
                if key != expected or text != ref["reference"]:
                    raise ValueError(f"cache/reference mismatch: {path}: {key}")
                outputs.append({**ref, "hypothesis": hypothesis})
            result["cached"][name][label] = {**score(outputs), "source": str(path),
                "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
            if label == "fleurs_all":
                files = {r["file"] for r in held}
                result["cached"][name]["fleurs_unique"] = score([r for r in outputs if r["file"] in files])
    args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2))
    print("Saved", args.output, flush=True)


if __name__ == "__main__":
    main()
