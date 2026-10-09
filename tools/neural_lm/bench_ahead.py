"""How many words after a slip the LSTM needs: the email benchmark
(bench_email.py, run it first) with 0 and 1 words ahead instead of 2, and the
keyboard's rule of judging a word once the next is typed, optionally also at
space with none ahead."""
import sys, os, pickle, json, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
if "coreml=1" in sys.argv:
    import coreml_bench as nb  # the shipped model, no PyTorch weights needed
else:
    sys.argv = [sys.argv[0], "tag=lstm512"]
    import neural_bench as nb
    nb.fake_quant(nb.model, 8)
from bench import *
vocab, slips, keeps = pickle.load(open(f"{W}/cases_email.pkl", "rb"))
systems = [("LSTM 8-bit", nb.Neural()), ("shipped tables", StupidBackoff(shipped_counts()))]
out, res = [], {}
for k in (0, 1):
    s2 = [c[:4] + (c[4][:k],) for c in slips]; k2 = [c[:4] + (c[4][:k],) for c in keeps]
    for name, sc in systems:
        res[name, k] = score_cases(sc, s2, vocab), score_cases(sc, k2, vocab)
        table(f"{name} ahead={k}", *res[name, k], out)
json.dump(out, open(f"{W}/email_ahead_results.json", "w"), indent=1)
# At space with none ahead (t0), then again once the next word is typed (t1).
(s0, k0), (s1, k1) = res["LSTM 8-bit", 0], res["LSTM 8-bit", 1]
for t0 in (None, 3000, 30000):
    for t1 in (1000, 3000):
        l0, l1 = math.log(t0) if t0 else float("inf"), math.log(t1)
        picks = [a[1] if a[0] > l0 else b[1] if b[0] > l1 else None for a, b in zip(s0, s1)]
        fixed = sum(p == a[2] for p, a in zip(picks, s0)) / len(s0)
        changed = sum(a[0] > l0 or b[0] > l1 for a, b in zip(k0, k1)) / len(k0)
        print(f"space {str(t0) + 'x' if t0 else 'never'}, next word {t1}x: fixed {fixed*100:.1f}%  changed {changed*100:.3f}%")
