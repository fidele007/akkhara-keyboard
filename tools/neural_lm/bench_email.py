import sys, os, pickle, json, random, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bench
from bench import *
from lm import load_split
vocab, _, _ = pickle.load(open(f"{W}/cases.pkl", "rb"))
# same case drawing as bench.make_cases, from the email text
def cases(path, n_slip=2000, n_keep=1500, seed=1):
    rng = random.Random(seed)
    test = [l.rstrip("\n").split("\t") for l in open(path) if "\t" in l]
    test = [(s, t.split(" ")) for s, t in test]
    keepset, slipset = test[:n_keep], test[n_keep:]
    slips, keeps = [], []
    for src, toks in slipset:
        if len(slips) >= n_slip: break
        spots = [j for j, t in enumerate(toks) if eligible(t, j, vocab) and edits1(t.lower()) & vocab]
        if not spots: continue
        j = rng.choice(spots); w = toks[j].lower()
        typed = rng.choice(sorted(edits1(w) & vocab)); low = [t.lower() for t in toks]
        slips.append((src, low[:j], typed, w, low[j+1:j+1+AHEAD]))
    for src, toks in keepset:
        low = [t.lower() for t in toks]
        for j, t in enumerate(toks):
            if eligible(t, j, vocab): keeps.append((src, low[:j], low[j], low[j], low[j+1:j+1+AHEAD]))
    return slips, keeps
slips, keeps = cases(f"{W}/email.txt")
print(len(slips), "slips", len(keeps), "keep words", flush=True)
pickle.dump((vocab, slips, keeps), open(f"{W}/cases_email.pkl", "wb"))
which = sys.argv[1]
out = []
if which == "ngram":
    train = [[t.lower() for t in toks] for _, toks in load_split("train")]
    kn = KneserNey(train)
    systems = [("shipped tables", StupidBackoff(shipped_counts())),
               ("KN 30k/30k", PrunedKN(kn, 30000, 30000)),
               ("KN 100k/50k", PrunedKN(kn, 100000, 50000)),
               ("KN unpruned", kn)]
elif which == "coreml":
    import coreml_bench as nb  # the shipped model, no PyTorch weights needed
    systems = [("LSTM 8-bit", nb.Neural())]
else:
    sys.argv = [sys.argv[0], "tag=lstm512"]
    import neural_bench as nb
    nb.fake_quant(nb.model, 8)
    systems = [("LSTM 8-bit", nb.Neural())]
for name, sc in systems:
    sr, kr = score_cases(sc, slips, vocab), score_cases(sc, keeps, vocab)
    pickle.dump((sr, kr), open((f"{W}/email_res_{name.replace(' ', '_').replace('/', '-')}.pkl"), "wb"))
    table(name, sr, kr, out)
json.dump(out, open(f"{W}/email_{which}_results.json", "w"), indent=1)
