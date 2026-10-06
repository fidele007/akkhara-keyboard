import sys, os, pickle, time, statistics, torch
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
torch.set_num_threads(1)
from neural_bench import *
torch.set_num_threads(1)
vocab, slips, keeps = pickle.load(open(f"{W}/cases.pkl", "rb"))
ncands = [len(edits1(t) & vocab) + 1 for _, _, t, _, _ in slips + keeps]
print("candidates per check: mean %.1f median %d p95 %d max %d" % (statistics.mean(ncands), statistics.median(ncands), sorted(ncands)[int(.95*len(ncands))], max(ncands)))
H = 512
for B in (8, 16, 32):
    tok = torch.zeros(B, 1, dtype=torch.long); st = (torch.zeros(1, B, H), torch.zeros(1, B, H))
    with torch.no_grad():
        for _ in range(5): model(tok, st)
        t0 = time.perf_counter(); n = 200
        for _ in range(n): o, _ = model(tok, st); torch.log_softmax(o[:, -1], -1)
    print(f"B={B}: one step {1000*(time.perf_counter()-t0)/n:.2f} ms (1 thread); a check is 1 shared step + {AHEAD} batched steps")
