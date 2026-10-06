import sys, os, json, pickle
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bench import *
from lm import load_split
shipped = shipped_counts()
nv = json.load(open(f"{W}/lstm512_vocab.json"))[3:]
vocab = set(w for w in nv if w in shipped and w.isalpha())
print("eval vocab", len(vocab))
slips, keeps = make_cases(vocab)
pickle.dump((vocab, slips, keeps), open(f"{W}/cases.pkl", "wb"))
print(len(slips), "slip cases", len(keeps), "keep words")
train = [[t.lower() for t in toks] for _, toks in load_split("train")]
out = []
kn = KneserNey(train)
for name, sc in [("shipped tables (stupid bo)", StupidBackoff(shipped)),
                 ("same-data trigram (stupid bo)", StupidBackoff(train_counts(train))),
                 ("same-data trigram (KN)", kn)] + [
                 (f"same-data KN {n2//1000}k bi/{n3//1000}k tri", PrunedKN(kn, n2, n3))
                 for n2, n3 in [(30000, 30000), (100000, 50000), (250000, 100000)]]:
    sr, kr = score_cases(sc, slips, vocab), score_cases(sc, keeps, vocab)
    pickle.dump((sr, kr), open(f"{W}/res_{name.replace(' ', '_').replace('/', '-')}.pkl", "wb"))
    table(name, sr, kr, out)
json.dump(out, open(f"{W}/ngram_results.json", "w"), indent=1)
