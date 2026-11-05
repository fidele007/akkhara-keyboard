#!/usr/bin/env python3
"""Deterministically select new conversational recordings without reading ASR outputs."""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path

spec = importlib.util.spec_from_file_location("decoders", Path(__file__).with_name("compare-decoders.py"))
d = importlib.util.module_from_spec(spec)
spec.loader.exec_module(d)


def load(path):
    return [json.loads(line) for line in path.read_text().splitlines() if line.strip()]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--asr", type=Path, default=d.ROOT.parent / "akkhara-asr")
    parser.add_argument("--output-dir", type=Path, default=d.ROOT / "build/decoder-calibration")
    parser.add_argument("--audit", type=Path, required=True)
    args = parser.parse_args()
    data = args.asr / "build/khmer_asr"
    old = json.loads((d.ROOT / "android/evaluation/decoder-comparison-2026-11-01.json").read_text())
    seen_text = {d.check.clean(r["reference"]) for v in old["sets"].values() for r in v["rows"]}
    seen_audio = {r["audio_sha256"] for v in old["sets"].values() for r in v["rows"]}
    for path in (data / "manifest/train.jsonl", data / "manifest/valid.jsonl", data / "manifest/test.jsonl",
                 data / "raw/donated/metadata.jsonl"):
        seen_text.update(d.check.clean(r["text"]) for r in load(path))
    source = data / "manifest/conv.jsonl"
    rows = [r for r in load(source) if r["src"] == "kmcorpus"]
    rows.sort(key=lambda r: hashlib.sha256(("strict-decoder-20261101:" + Path(r["audio"]).name).encode()).hexdigest())
    selected = []
    for row in rows:
        text = d.check.clean(row["text"])
        path = Path(row["audio"]).resolve()
        if text in seen_text or not path.exists():
            continue
        digest = d.sha(path)
        if digest in seen_audio:
            continue
        seen_text.add(text)
        seen_audio.add(digest)
        selected.append({**row, "audio": str(path), "audio_sha256": digest, "speaker": None})
        if len(selected) == 200:
            break
    if len(selected) != 200:
        raise ValueError("need 200 eligible unique recordings")
    args.output_dir.mkdir(parents=True, exist_ok=True)
    splits = {"calibration": selected[:100], "validation": selected[100:]}
    for name, rows in splits.items():
        (args.output_dir / f"{name}.jsonl").write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows))
    audit = {"seed": "strict-decoder-20261101",
             "source": "manifest/conv.jsonl; kmcorpus only; preexisting Whisper-filtered subset",
             "source_sha256": d.sha(source),
             "split": "first 100 eligible clips calibration, next 100 provisional validation, hash ordered before any new decoding",
             "speaker_disjoint": False, "speaker_metadata": "unavailable; recording-level split only",
             "excluded": "normalized texts from local ASR train/valid/test, donations, previous 150 evaluation clips; audio hashes deduplicated within selected clips and against previous 150",
             "counts": {k: len(v) for k, v in splits.items()},
             "files": {k: [{"file": Path(r["audio"]).name, "audio_sha256": r["audio_sha256"]} for r in v]
                       for k, v in splits.items()}}
    args.audit.parent.mkdir(parents=True, exist_ok=True)
    args.audit.write_text(json.dumps(audit, indent=2))
    print("Selected 100 calibration and 100 provisional validation recordings; speaker identities unavailable.")


if __name__ == "__main__":
    main()
