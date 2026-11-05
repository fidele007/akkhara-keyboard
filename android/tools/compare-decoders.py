#!/usr/bin/env python3
"""Offline CTC beam + shipped Khmer Core ML LM experiment; never changes app assets.

Uses the same 50 personal clips and fixed 100 unique FLEURS sentences as
compare-dictation.py. Weights are fixed before evaluation, not tuned on references.
Caches ONNX logits under build/ so subsequent decoder experiments need no ASR run.
"""
import argparse
from collections import defaultdict
import hashlib
import importlib.util
import itertools
import json
from pathlib import Path
import sys
import time

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
NEG = -float("inf")


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


check = module("check_dictation", Path(__file__).with_name("check-dictation.py"))


def sha(path):
    h = hashlib.sha256()
    with Path(path).open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def log_probs(logits):
    x = logits.astype(np.float64)
    x -= x.max(axis=1, keepdims=True)
    return x - np.log(np.exp(x).sum(axis=1, keepdims=True))


def collapse(ids):
    return tuple(t for i, t in enumerate(ids) if t and (i == 0 or t != ids[i - 1]))


def beam_search(lp, allowed, width=16, topk=12):
    """CTC prefix beam, separate blank/nonblank probabilities; blank always kept.

    Frame token pruning and beam pruning make search approximate. Final candidate
    probabilities are recomputed using exact CTC forward over ALL frames/tokens.
    """
    beam = {(): (0.0, NEG)}
    valid = np.flatnonzero(allowed)
    for frame in lp:
        k = min(topk, len(valid))
        chosen = valid[np.argsort(-frame[valid], kind="stable")[:k]]
        chosen = [int(t) for t in chosen if t != 0]
        nxt = defaultdict(lambda: [NEG, NEG])
        for prefix, (pb, pn) in beam.items():
            total = np.logaddexp(pb, pn)
            nxt[prefix][0] = np.logaddexp(nxt[prefix][0], total + frame[0])
            for token in chosen:
                if prefix and token == prefix[-1]:
                    nxt[prefix][1] = np.logaddexp(nxt[prefix][1], pn + frame[token])
                    source = pb
                else:
                    source = total
                extended = prefix + (token,)
                nxt[extended][1] = np.logaddexp(nxt[extended][1], source + frame[token])
        beam = dict(sorted(nxt.items(), key=lambda p: (-np.logaddexp(*p[1]), p[0]))[:width])
    return list(beam)


def ctc_score(lp, tokens):
    """Exact log P(tokens | audio), summing CTC alignments, blank id 0."""
    states = np.zeros(2 * len(tokens) + 1, dtype=int)
    states[1::2] = tokens
    previous = np.full(len(states), NEG)
    previous[0] = 0
    skip = np.zeros(len(states), dtype=bool)
    skip[2:] = (states[2:] != 0) & (states[2:] != states[:-2])
    for frame in lp:
        one = np.concatenate(([NEG], previous[:-1]))
        two = np.full(len(states), NEG)
        two[2:] = previous[:-2]
        previous = np.logaddexp(np.logaddexp(previous, one), np.where(skip, two, NEG)) + frame[states]
    return float(np.logaddexp(previous[-1], previous[-2])) if tokens else float(previous[0])


class KhmerLM:
    def __init__(self):
        import coremltools as ct
        kit = ROOT / "AkkharaKit/NeuralLM"
        self.model = ct.models.MLModel(str(kit / "KhmerWordLSTM.mlpackage"),
                                      compute_units=ct.ComputeUnit.CPU_ONLY)
        self.words = (kit / "KhmerWordLSTM_vocab.txt").read_text().splitlines()
        self.ids = {w: i for i, w in enumerate(self.words)}
        self.seg = module("khmer_build", ROOT / "tools/khmer_ngrams/build.py")
        _, counts = self.seg.read_vocab(str(ROOT / "AkkharaKeyboardExtension/akkhara.sqlite"))
        self.seg._init_worker(counts)

    def tokenize(self, text):
        return [[self.ids.get(w, 2) for w in sentence]
                for sentence in self.seg.sentences(text, self.seg._segmenter)]

    def scores(self, texts):
        # Each sentence starts at <s>, as training does; no invented EOS token.
        sequences, owners = [], []
        unknowns = []
        for i, text in enumerate(texts):
            sentences = self.tokenize(text)
            unknowns.append(sum(t == 2 for s in sentences for t in s))
            sequences.extend(sentences)
            owners.extend([i] * len(sentences))
        totals = np.zeros(len(texts), np.float64)
        for start in range(0, len(sequences), 64):
            seqs = sequences[start:start + 64]
            batch = len(seqs)
            h = np.zeros((1, batch, 512), np.float32)
            c = h.copy()
            for pos in range(max(map(len, seqs), default=0)):
                inp = [1 if pos == 0 else (s[pos - 1] if pos <= len(s) else 0) for s in seqs]
                out = self.model.predict({"token": np.array(inp, np.int32)[:, None], "h": h, "c": c})
                h, c = out["h_out"], out["c_out"]
                for j, s in enumerate(seqs):
                    if pos < len(s):
                        totals[owners[start + j]] += float(out["logprobs"][j, s[pos]])
        return totals.tolist(), unknowns


def datasets(asr, own):
    personal = []
    for line in (own / "sentences.txt").read_text().splitlines():
        if line.strip():
            number, text = line.split(". ", 1)
            personal.append({"file": str(own / f"{number.zfill(2)}.wav"), "reference": text})
    manifest = asr / "build/khmer_asr/manifest"
    train = {check.clean(json.loads(s)["text"]) for s in (manifest / "train.jsonl").read_text().splitlines()}
    unique = {}
    for line in (manifest / "test.jsonl").read_text().splitlines():
        row = json.loads(line)
        normalized = check.clean(row["text"])
        if normalized not in train:
            unique.setdefault(normalized, {"file": row["audio"], "reference": row["text"]})
    ordered = sorted(unique, key=lambda s: hashlib.sha256(("20261029:" + s).encode()).hexdigest())
    return {"own_voice3": personal, "fleurs_unique": [unique[s] for s in ordered[:100]]}, train


def metrics(rows, method):
    errors = [r["errors"][method] for r in rows]
    base = [r["errors"]["greedy"] for r in rows]
    chars = sum(len(check.clean(r["reference"])) for r in rows)
    return {"clips": len(rows), "characters": chars, "edits": sum(errors),
            "cer_percent": 100 * sum(errors) / max(chars, 1),
            "improved_clips": sum(e < b for e, b in zip(errors, base)),
            "worsened_clips": sum(e > b for e, b in zip(errors, base)),
            "correct_clips_damaged": sum(b == 0 and e > 0 for e, b in zip(errors, base))}


def main():
    import onnxruntime as ort
    import soundfile as sf
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--asr", type=Path, default=ROOT.parent / "akkhara-asr")
    parser.add_argument("--own", type=Path, default=Path.home() / "Sync/Projects/Akkhara Keyboard/gboard_manual/own_voice3")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--cache", type=Path, default=ROOT / "build/decoder-comparison")
    parser.add_argument("--beam", type=int, default=16)
    parser.add_argument("--topk", type=int, default=12)
    parser.add_argument("--limit", type=int, help="smoke run: first N clips per set")
    parser.add_argument("--manifest", type=Path, help="alternative JSONL audio/text evaluation set; bypasses built-in sets")
    args = parser.parse_args()
    if args.beam < 1 or args.topk < 1 or (args.limit is not None and args.limit < 1):
        parser.error("beam, topk and limit must be positive")
    model_dir = args.asr / "build/khmer_asr/onnx/omni-khm-onnx-int8"
    vocab = json.loads((model_dir / "vocab.json").read_text())
    pieces = [""] * len(vocab)
    for text, i in vocab.items():
        pieces[i] = text
    allowed = np.array([i == 0 or (not s.startswith("<") and not any(ord(c) < 128 and c.isalpha() for c in s))
                        for i, s in enumerate(pieces)])
    options = ort.SessionOptions()
    options.intra_op_num_threads = 4
    session = ort.InferenceSession(str(model_dir / "model.onnx"), sess_options=options,
                                  providers=["CPUExecutionProvider"])
    lm = KhmerLM()
    sets, train = datasets(args.asr, args.own)
    if args.manifest:
        source = [json.loads(line) for line in args.manifest.read_text().splitlines() if line.strip()]
        sets = {args.manifest.stem: [{"file": r["audio"], "reference": r["text"]} for r in source]}
    weights = [0.1, 0.3, 1.0]
    penalty = 0.5
    model_hash = sha(model_dir / "model.onnx")
    kit = ROOT / "AkkharaKit/NeuralLM"
    result = {"config": {"beam": args.beam, "frame_topk": args.topk, "lm_weights": weights,
              "edit_penalty": penalty, "selection_seed": "20261029", "smoke_limit": args.limit,
              "lm": "shipped KhmerWordLSTM Core ML CPU; full sentence scoring",
              "asr_sha256": model_hash, "vocab_sha256": sha(model_dir / "vocab.json"),
              "lm_weights_sha256": sha(kit / "KhmerWordLSTM.mlpackage/Data/com.apple.CoreML/weights/weight.bin"),
              "lm_vocab_sha256": sha(kit / "KhmerWordLSTM_vocab.txt"),
              "dictionary_sha256": sha(ROOT / "AkkharaKeyboardExtension/akkhara.sqlite"),
              "script_sha256": sha(__file__),
              "manifest_sha256": sha(args.manifest) if args.manifest else None,
              "score": "exact CTC log probability + weight * summed LM log probability - 0.5 * character edits from greedy",
              "timing_note": "Mac CPU, warm/cold mixed; cached inference excluded; not phone latency"}, "sets": {}}
    args.cache.mkdir(parents=True, exist_ok=True)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    for label, source in sets.items():
        rows = []
        for row in source[:args.limit]:
            samples, rate = sf.read(row["file"], dtype="float32", always_2d=True)
            if rate != 16000:
                raise ValueError(f"expected 16 kHz: {row['file']}")
            samples = samples.mean(1)
            audio_hash = sha(row["file"])
            key = hashlib.sha256((audio_hash + model_hash).encode()).hexdigest()
            cache = args.cache / (key + ".npz")
            inference = 0.0
            if cache.exists():
                with np.load(cache) as cached:
                    chunks = [cached[k] for k in cached.files]
            else:
                chunks = []
                began = time.monotonic()
                for start in range(0, len(samples), 480000):
                    audio = samples[start:start + 480000]
                    if len(audio) < 8000:
                        audio = np.pad(audio, (0, 8000 - len(audio)))
                    chunks.append(session.run(["logits"], {"audio": audio[None]})[0][0])
                inference = time.monotonic() - began
                np.savez_compressed(cache, *chunks)
            began = time.monotonic()
            greedy = " ".join("".join(check.greedy(x, pieces, allowed) for x in chunks).split())
            # Chunk combinations also use a bounded beam; no reference is used in search.
            hypotheses = [("", 0.0)]
            for logits in chunks:
                lp = log_probs(logits)
                ids = collapse(np.where(allowed, logits, NEG).argmax(-1))
                candidates = set(beam_search(lp, allowed, args.beam, args.topk)) | {ids}
                scored = [("".join(pieces[i] for i in seq), ctc_score(lp, seq)) for seq in sorted(candidates)]
                hypotheses = sorted(((a + b, x + y) for (a, x), (b, y) in itertools.product(hypotheses, scored)),
                                    key=lambda p: (-p[1], p[0]))[:args.beam + 1]
            # Include the complete greedy transcript even for multi-chunk recordings.
            if not any(" ".join(t.split()) == greedy for t, _ in hypotheses):
                acoustic = sum(ctc_score(log_probs(x), collapse(np.where(allowed, x, NEG).argmax(-1))) for x in chunks)
                hypotheses.append((greedy, acoustic))
            grouped = {}
            for text, acoustic in hypotheses:
                text = " ".join(text.split())
                grouped[text] = float(np.logaddexp(grouped.get(text, NEG), acoustic))
            texts = list(grouped)
            acoustics = list(grouped.values())
            beam_seconds = time.monotonic() - began
            began = time.monotonic()
            neural, unknown = lm.scores(texts)
            lm_seconds = time.monotonic() - began
            changes = [check.edits(check.clean(greedy), check.clean(t)) for t in texts]
            outputs = {"greedy": greedy, "beam": texts[int(np.argmax(acoustics))]}
            for weight in weights:
                values = [a + weight * n - penalty * e for a, n, e in zip(acoustics, neural, changes)]
                outputs[f"lm_{weight:g}"] = texts[int(np.argmax(values))]
            reference = check.clean(row["reference"])
            errors = {k: check.edits(reference, check.clean(t)) for k, t in outputs.items()}
            errors["oracle"] = min(check.edits(reference, check.clean(t)) for t in texts)
            rows.append({"file": Path(row["file"]).name, "audio_sha256": audio_hash,
                         "reference": row["reference"], "train_text_overlap": reference in train,
                         "audio_seconds": len(samples) / rate, "inference_seconds_uncached": inference,
                         "beam_seconds": beam_seconds, "lm_seconds": lm_seconds,
                         "hypotheses": outputs, "errors": errors,
                         "nbest": [{"text": t, "ctc": a, "lm": n, "unknown_tokens": u, "edits_from_greedy": e}
                                   for t, a, n, u, e in zip(texts, acoustics, neural, unknown, changes)]})
            result["sets"][label] = {"summary": {k: metrics(rows, k) for k in errors}, "rows": rows}
            args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2, allow_nan=False))
            if len(rows) % 10 == 0 or len(rows) == len(source[:args.limit]):
                print(label, len(rows), json.dumps(result["sets"][label]["summary"]), flush=True)
    print("Saved", args.output, flush=True)


if __name__ == "__main__":
    main()
