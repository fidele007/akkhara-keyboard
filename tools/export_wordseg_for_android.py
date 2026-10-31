"""Exports the Khmer word-segmentation weights from the shipped Core ML model to the flat file Android loads.

Reads AkkharaKeyboardExtension/WordSegModel.mlmodelc (model.mil names each constant's shape and blob offset;
weights/weight.bin holds the float32 data) and writes android/app/src/main/assets/WordSegModel.akws:
"AKWS", then float32 little-endian arrays in a fixed order. Layout in android/core/.../WordSegNet.swift.
Also runs a numpy copy of the network and, if coremltools is importable, checks it against Core ML.

  python3 tools/export_wordseg_for_android.py [--check]
"""
import re, struct, sys
from pathlib import Path
import numpy as np

root = Path(__file__).resolve().parent.parent
model = root / "AkkharaKeyboardExtension/WordSegModel.mlmodelc"
out = root / "android/app/src/main/assets/WordSegModel.akws"

mil = (model / "model.mil").read_text()
blob = (model / "weights/weight.bin").read_bytes()

def const(name):
    line = next(l for l in mil.splitlines() if f'= const()[name = tensor<string, []>("{name}")' in l)
    shape = [int(n) for n in re.search(r"tensor<fp32, \[([\d, ]*)\]>\(", line.split("val =")[1]).group(1).split(",")]
    offset = re.search(r"offset = tensor<uint64, \[\]>\((\d+)\)", line)
    if offset:
        base = int(offset.group(1))
        magic, = struct.unpack_from("<I", blob, base)
        assert magic == 0xDEADBEEF, hex(magic)
        size, start = struct.unpack_from("<QQ", blob, base + 8)
        data = np.frombuffer(blob, "<f4", count=size // 4, offset=start)
    else:  # inline literal, e.g. the output bias
        data = np.array([float.fromhex(v) for v in re.search(r"\(\[([^\]]*)\]\)", line.split("val =")[1]).group(1).split(",")], "<f4")
    return data.reshape(shape).astype(np.float32)

P = "Func_model_%s_PartitionedCall_input__%d"
layers = {"fw1": (14, 15, 16, 12, 13), "bw1": (3, 4, 5, 1, 2), "fw2": (36, 37, 38, 34, 35), "bw2": (25, 26, 27, 23, 24)}
emb = const("model_emb_embedding_lookup_4179")
lstm = {k: [const(P % (k, i)) for i in ids] for k, ids in layers.items()}   # W, U, b, h0, c0
d1w, d1b = const("model_d1_Tensordot_ReadVariableOp"), const("model_d1_BiasAdd_ReadVariableOp")
d2w, d2b = const("model_d2_Tensordot_ReadVariableOp"), const("model_d2_BiasAdd_ReadVariableOp")
for k, v in lstm.items():
    assert not v[3].any() and not v[4].any(), f"{k}: initial state is not zero"

sig = lambda x: 1 / (1 + np.exp(-x))
def run(W, U, b, xs):
    h = np.zeros(U.shape[0], np.float32); c = h.copy(); ys = []
    for x in xs:
        z = x @ W + h @ U + b
        i, f, g, o = np.split(z, 4)
        c = sig(f) * c + sig(i) * np.tanh(g)
        h = sig(o) * np.tanh(c)
        ys.append(h)
    return np.array(ys)

def logits(ids):
    x = emb[ids]
    def bi(name, x):
        f = run(*lstm["fw" + name][:3], x)
        r = run(*lstm["bw" + name][:3], x[::-1])[::-1]
        return np.concatenate([f, r], axis=1)
    x = bi("2", bi("1", x))
    x = np.maximum(x @ d1w + d1b, 0)
    return (x @ d2w + d2b).reshape(-1)

order = [emb] + [a for k in ("fw1", "bw1", "fw2", "bw2") for a in lstm[k][:3]] + [d1w, d1b, d2w, d2b]
out.parent.mkdir(parents=True, exist_ok=True)
out.write_bytes(b"AKWS" + b"".join(a.astype("<f4").tobytes() for a in order))
print(f"wrote {out} ({out.stat().st_size} bytes)")

if "--check" in sys.argv:
    import coremltools as ct
    m = ct.models.CompiledMLModel(str(model))
    rng = np.random.default_rng(7)
    worst = 0
    for ids in [np.zeros(328, np.int64)] + [rng.integers(0, 114, 328) for _ in range(5)]:
        ref = np.array(m.predict({"chars": ids.reshape(1, 328).astype(np.int32)})["Identity"]).reshape(328)
        worst = max(worst, np.abs(ref - logits(ids)).max())
    print(f"numpy vs Core ML, max abs logit difference: {worst:.2e}")
    assert worst < 1e-3
