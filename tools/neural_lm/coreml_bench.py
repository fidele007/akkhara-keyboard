"""The shipped Core ML model (AkkharaKit/NeuralLM) behind neural_bench's
`Neural` interface, so the benchmarks can score what the keyboard runs
without the PyTorch weights: `bench_typo.py coreml=1`. macOS only (Core ML
predictions). Context is cut to the last 48 words, as NeuralLM.swift does.
"""
import os
import numpy as np
import coremltools as ct

KIT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../AkkharaKit/NeuralLM")
model = ct.models.MLModel(f"{KIT}/EnglishWordLSTM.mlpackage", compute_units=ct.ComputeUnit.CPU_ONLY)
words = open(f"{KIT}/EnglishWordLSTM_vocab.txt", encoding="utf-8").read().split("\n")[:-1]
idx = {w: i for i, w in enumerate(words)}
H, MAX_CONTEXT = 512, 48


def step(tokens, h, c):
    out = model.predict({"token": np.array(tokens, np.int32)[:, None], "h": h, "c": c})
    return out["logprobs"], out["h_out"], out["c_out"]


class Neural:
    def __init__(self):
        self._prefix = {}  # context tuple -> (logprobs, h, c), as NeuralLM.swift keeps the sentence's state

    def _advance(self, left):
        key = tuple([1] + [idx.get(w, 2) for w in left[-MAX_CONTEXT:]])
        if key not in self._prefix:
            h = c = np.zeros((1, 1, H), np.float32)
            for t in key:
                lp, h, c = step([t], h, c)
            self._prefix = {key: (lp[0], h, c)}
        return self._prefix[key]

    def window(self, left, cands, right):
        lp0, h, c = self._advance(left)
        ids = [idx.get(w, 2) for w in cands]
        score = np.array([lp0[i] for i in ids], np.float64)
        if right:
            hb, cb, inp = np.repeat(h, len(ids), axis=1), np.repeat(c, len(ids), axis=1), ids
            for w in right:
                lp, hb, cb = step(inp, hb, cb)
                t = idx.get(w, 2)
                score += lp[:, t]
                inp = [t] * len(ids)
        return score.tolist()


def fake_quant(model, bits=8):
    """No-op: the shipped model is already 8-bit."""
