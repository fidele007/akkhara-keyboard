"""Run our scorers over whole typed sentences, as the keyboard would: every
eligible word judged with the full left context and up to 2 words ahead."""
import sys, os, math, pickle, json, csv
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
sys.argv = [sys.argv[0], "tag=lstm512"]
import neural_bench as nb
from bench import *
nb.fake_quant(nb.model, 8)
vocab, _, _ = pickle.load(open(f"{W}/cases.pkl", "rb"))
rows = list(csv.DictReader(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "keyboard_cases.tsv")), delimiter="\t"))
systems = {"LSTM 8-bit": nb.Neural(), "shipped tables": StupidBackoff(shipped_counts())}
out = {}
for name, sc in systems.items():
    gains = []
    for r in rows:
        toks = r["typed"].split(" "); low = [t.lower() for t in toks]; g = []
        for j, t in enumerate(toks):
            w = eligible(t, j, vocab)
            if not w: g.append(None); continue
            cands = sorted(edits1(w) & vocab)
            if not cands: g.append(None); continue
            s = sc.window(low[:j], [w] + cands, low[j+1:j+1+AHEAD])
            k = max(range(1, len(s)), key=lambda i: s[i])
            g.append((s[k] - s[0], cands[k-1]))
        gains.append(g)
    out[name] = gains
pickle.dump(out, open(f"{W}/side_by_side_ours.pkl", "wb"))
def apply(r, g, th):
    toks = r["typed"].split(" ")
    return [ (x[1].capitalize() if j == 0 else x[1]) if x and x[0] > math.log(th) else toks[j] for j, x in enumerate(g)]
for name, gains in out.items():
    for th in (300, 1000, 3000, 10000):
        fixed = broke = changed = kw = 0
        for r, g in zip(rows, gains):
            res, exp, typed = apply(r, g, th), r["expected"].split(" "), r["typed"].split(" ")
            if r["kind"] == "slip":
                j = int(r["slip_index"]); fixed += res[j].lower() == exp[j].lower()
                broke += sum(a.lower() != b.lower() for i, (a, b) in enumerate(zip(res, exp)) if i != j)
            else:
                kw += len(exp); changed += sum(a.lower() != b.lower() for a, b in zip(res, exp))
        print(f"{name:15s} {th:>6}x  slips fixed {fixed}/300  other words broken in slip sentences {broke}  clean words changed {changed}/{kw}")
