#!/usr/bin/env python3
"""Compare Android's Khmer-only CTC decoder with unrestricted ONNX decoding.

Requires numpy and onnxruntime. Accepts a 16 kHz mono PCM16 WAV and/or a corpus
folder containing sentences.txt ("01. reference") and numbered WAV files.
Prints JSON lines, followed by corpus character error rates ignoring punctuation
and whitespace. These scores measure recognition, not microphone capture.
"""
import argparse
import json
from pathlib import Path
import re
import wave

import numpy as np
import onnxruntime as ort


def audio(path):
    with wave.open(str(path), "rb") as wav:
        if (wav.getframerate(), wav.getnchannels(), wav.getsampwidth()) != (16000, 1, 2):
            raise ValueError(f"{path}: expected 16 kHz mono PCM16")
        return np.frombuffer(wav.readframes(wav.getnframes()), dtype="<i2").astype(np.float32) / 32768


def greedy(logits, vocab, allowed=None):
    ids = (np.where(allowed, logits, -np.inf) if allowed is not None else logits).argmax(-1)
    return " ".join("".join(vocab[i] for n, i in enumerate(ids)
        if i != 0 and (n == 0 or i != ids[n - 1]) and not vocab[i].startswith("<")).split())


def clean(text):
    # Match akkhara-asr's common.cer(..., punct=False).
    return re.sub(r"[\s\u200b\u200c\u200d\ufeff\u17d4\u17d5\u17d6\u17d8\u17d9\u17da!-/:-@\[-`{-~«»“”‘’…–—]", "", text)


def edits(a, b):
    previous = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        current = [i]
        for j, cb in enumerate(b, 1):
            current.append(min(previous[j] + 1, current[-1] + 1, previous[j - 1] + (ca != cb)))
        previous = current
    return previous[-1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path, help="folder with model.onnx and vocab.json")
    parser.add_argument("--wav", type=Path)
    parser.add_argument("--corpus", type=Path)
    args = parser.parse_args()
    if not (args.wav or args.corpus):
        parser.error("supply --wav and/or --corpus")
    mapping = json.loads((args.model / "vocab.json").read_text())
    vocab = [""] * len(mapping)
    for text, index in mapping.items():
        vocab[index] = text
    allowed = np.array([i == 0 or (not text.startswith("<") and not any(
        ord(c) < 128 and c.isalpha() for c in text)) for i, text in enumerate(vocab)])
    options = ort.SessionOptions()
    options.intra_op_num_threads = 4
    session = ort.InferenceSession(str(args.model / "model.onnx"), sess_options=options,
                                   providers=["CPUExecutionProvider"])
    rows = []
    if args.wav:
        rows.append((args.wav, None))
    if args.corpus:
        for line in (args.corpus / "sentences.txt").read_text().splitlines():
            if line.strip():
                number, reference = line.split(". ", 1)
                rows.append((args.corpus / f"{number.zfill(2)}.wav", reference))
    errors = {"khmer_only": 0, "unrestricted": 0}
    characters = count = 0
    for path, reference in rows:
        samples = audio(path)
        texts = {key: [] for key in errors}
        for start in range(0, len(samples), 30 * 16000):
            chunk = samples[start:start + 30 * 16000]
            if len(chunk) < 8000:
                chunk = np.pad(chunk, (0, 8000 - len(chunk)))
            logits = session.run(["logits"], {"audio": chunk[None]})[0][0]
            texts["khmer_only"].append(greedy(logits, vocab, allowed))
            texts["unrestricted"].append(greedy(logits, vocab))
        result = {key: " ".join("".join(parts).split()) for key, parts in texts.items()}
        print(json.dumps({"file": str(path), "seconds": len(samples) / 16000,
                          "reference": reference, **result}, ensure_ascii=False), flush=True)
        if reference is not None:
            count += 1
            characters += len(clean(reference))
            for key, text in result.items():
                errors[key] += edits(clean(reference), clean(text))
    if count:
        print(json.dumps({"clips": count, "reference_characters": characters,
                          "cer_percent": {key: 100 * value / max(characters, 1)
                                          for key, value in errors.items()}}))


if __name__ == "__main__":
    main()
