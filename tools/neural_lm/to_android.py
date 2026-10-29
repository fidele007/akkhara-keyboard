"""Writes a word LSTM (lm.LSTMLM) for the Android engine, which runs it in
Swift without Core ML (NeuralLM.swift's LSTMStep): AKLM, then vocabulary,
embedding, hidden sizes (int32), then each matrix as int8 rows with one
float32 scale per row (as to_coreml.py's per-channel 8-bit weights) and each
bias as float32. PyTorch's gate order: input, forget, cell, output.

  python to_android.py ckpt=build/khmer_lm10/km512.pt name=KhmerWordLSTM
  python to_android.py ckpt=.../lstm512.pt name=EnglishWordLSTM
"""
import sys, os, struct, torch, numpy as np
args = dict(a.split("=") for a in sys.argv[1:])
state = torch.load(args["ckpt"], map_location="cpu")
here = os.path.dirname(os.path.abspath(__file__))
out = args.get("out", os.path.join(here, f"../../android/app/src/main/assets/{args['name']}.aklm"))

def matrix(f, w):
    w = w.float().numpy()
    scale = np.maximum(np.abs(w).max(axis=1), 1e-12) / 127
    q = np.clip(np.round(w / scale[:, None]), -127, 127).astype(np.int8)
    f.write(scale.astype("<f4").tobytes()); f.write(q.tobytes())

def vector(f, v): f.write(v.float().numpy().astype("<f4").tobytes())

emb = state["emb.weight"]; V, E = emb.shape; H = state["rnn.weight_hh_l0"].shape[1]
with open(out, "wb") as f:
    f.write(b"AKLM"); f.write(struct.pack("<3i", V, E, H))
    matrix(f, emb)
    matrix(f, state["rnn.weight_ih_l0"]); matrix(f, state["rnn.weight_hh_l0"])
    vector(f, state["rnn.bias_ih_l0"] + state["rnn.bias_hh_l0"])
    matrix(f, state["proj.weight"]); vector(f, state["proj.bias"])
    vector(f, state["bias"])
print(out, V, E, H, os.path.getsize(out))
