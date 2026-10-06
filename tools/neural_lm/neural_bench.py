import sys, os, json, pickle, torch, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bench import *
from lm import LSTMLM
torch.set_num_threads(int(os.environ.get("THREADS", 4)))
args = dict(a.split("=") for a in sys.argv[1:] if "=" in a)
tag = args.get("tag", "lstm512"); H = int(args.get("hidden", 512)); E = int(args.get("emb", 128)); L = int(args.get("layers", 1))
words = json.load(open(f"{W}/{tag}_vocab.json")); idx = {w: i for i, w in enumerate(words)}
model = LSTMLM(len(words), E, H, L); model.load_state_dict(torch.load(f"{W}/{tag}.pt")); model.eval()

def fake_quant(model, bits=8):
    with torch.no_grad():
        for name, p in model.named_parameters():
            if p.dim() == 2:
                s = p.abs().amax(dim=1, keepdim=True) / (2 ** (bits - 1) - 1)
                p.copy_(torch.round(p / s.clamp_min(1e-12)) * s)

class Neural:
    def window(self, left, cands, right):
        with torch.no_grad():
            x = torch.tensor([[1] + [idx.get(w, 2) for w in left]])
            out, (h, c) = model(x)
            lp0 = torch.log_softmax(out[0, -1], -1)
            ids = torch.tensor([idx.get(w, 2) for w in cands])
            score = lp0[ids].clone()
            B = len(cands); state = (h.repeat(1, B, 1), c.repeat(1, B, 1)); inp = ids[:, None]
            for w in right:
                out, state = model(inp, state)
                t = idx.get(w, 2)
                score += torch.log_softmax(out[:, -1], -1)[:, t]
                inp = torch.full((B, 1), t)
            return score.tolist()

if __name__ == "__main__":
    vocab, slips, keeps = pickle.load(open(f"{W}/cases.pkl", "rb"))
    out = []
    variants = [("fp32", None)] + ([("int8", 8)] if args.get("quant", "1") == "1" else [])
    for qname, bits in variants:
        if bits: fake_quant(model, bits)
        t0 = time.time(); sr = score_cases(Neural(), slips, vocab); kr = score_cases(Neural(), keeps, vocab)
        dt = (time.time() - t0) / (len(slips) + len(keeps))
        name = f"{tag} {qname}"
        pickle.dump((sr, kr), open(f"{W}/res_{tag}_{qname}.pkl", "wb"))
        table(name, sr, kr, out); print(f"{dt*1000:.1f} ms per word check (python, {torch.get_num_threads()} threads)")
    json.dump(out, open(f"{W}/{tag}_results.json", "w"), indent=1)

