import torch, torch.nn as nn, random, time, math, sys, json
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__)))
from lm import *
torch.manual_seed(0); random.seed(0)
torch.set_num_threads(int(__import__("os").environ.get("THREADS", 4)))
args = dict(a.split("=") for a in sys.argv[1:])
V = int(args.get("vocab", 20000)); H = int(args.get("hidden", 512)); E = int(args.get("emb", 128))
L = int(args.get("layers", 1)); EP = int(args.get("epochs", 4)); tag = args.get("tag", "lstm")
words = build_vocab(V); idx = {w: i for i, w in enumerate(words)}
json.dump(words, open(f"{W}/{tag}_vocab.json", "w"))
def enc(toks): return [1] + [idx.get(t.lower(), 2) for t in toks][:48]
train = [enc(t) for _, t in load_split("train")]
valid = [enc(t) for _, t in load_split("valid")]
model = LSTMLM(len(words), E, H, L)
print(sum(p.numel() for p in model.parameters()), "params", flush=True)
opt = torch.optim.Adam(model.parameters(), lr=2e-3)
lossf = nn.CrossEntropyLoss(ignore_index=0, reduction="sum")
def batches(data, bs, shuffle):
    order = sorted(range(len(data)), key=lambda i: len(data[i]))
    chunks = [order[i:i + bs] for i in range(0, len(order), bs)]
    if shuffle: random.shuffle(chunks)
    for ch in chunks:
        m = max(len(data[i]) for i in ch) + 1
        x = torch.zeros(len(ch), m, dtype=torch.long)
        for r, i in enumerate(ch):
            s = data[i] + [1]  # <s> doubles as end-of-sentence
            x[r, :len(s)] = torch.tensor(s)
        yield x[:, :-1], x[:, 1:]
def evaluate():
    model.eval(); tot = n = 0
    with torch.no_grad():
        for x, y in batches(valid, 256, False):
            out, _ = model(x); tot += lossf(out.reshape(-1, out.size(-1)), y.reshape(-1)).item(); n += (y != 0).sum().item()
    model.train(); return math.exp(tot / n)
steps = EP * (len(train) // 64 + 1); sched = torch.optim.lr_scheduler.OneCycleLR(opt, 2e-3, total_steps=steps, pct_start=0.05)
best = 1e9; t0 = time.time(); step = 0; start = 0
import os
CK = f"{W}/{tag}_ckpt.pt"
if os.path.exists(CK):
    ck = torch.load(CK); model.load_state_dict(ck["model"]); opt.load_state_dict(ck["opt"]); sched.load_state_dict(ck["sched"]); start = ck["step"]; best = ck["best"]
    print("resumed at", start, flush=True)
for ep in range(EP):
    random.seed(1000 + ep)
    for x, y in batches(train, 64, True):
        if step < start: step += 1; continue
        out, _ = model(x)
        loss = lossf(out.reshape(-1, out.size(-1)), y.reshape(-1)) / (y != 0).sum()
        opt.zero_grad(); loss.backward(); nn.utils.clip_grad_norm_(model.parameters(), 1.0); opt.step(); sched.step(); step += 1
        if step % 1000 == 0: torch.save(dict(model=model.state_dict(), opt=opt.state_dict(), sched=sched.state_dict(), step=step, best=best), CK)
        if step % 500 == 0: print(f"ep {ep} step {step}/{steps} loss {loss.item():.3f} {time.time()-t0:.0f}s", flush=True)
    if step <= start: continue
    ppl = evaluate(); print(f"epoch {ep} valid ppl {ppl:.1f}", flush=True)
    if ppl < best: best = ppl; torch.save(model.state_dict(), f"{W}/{tag}.pt")
    torch.save(dict(model=model.state_dict(), opt=opt.state_dict(), sched=sched.state_dict(), step=step, best=best), CK)
print("best", best)
