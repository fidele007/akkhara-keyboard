"""Real-word slip benchmark: n-gram vs neural sentence scoring, on held-out text.

slip cases: one word of a held-out sentence replaced by a one-slip edit that is
another dictionary word (form -> from, ate -> are). A scorer fixes it when the
original word beats what was typed by `threshold`x over the window (the word plus
up to 2 words ahead, full left context).
keep cases: every eligible word of untouched held-out sentences; changed when
some one-slip neighbour beats it by `threshold`x.
"""
import sys, os, math, random, sqlite3, collections, json
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../latin_ngrams"))
W = os.environ.get("NEURAL_LM_DIR", os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../build/neural_lm"))
from evaluate import NEIGHBOURS
AHEAD = 2
# AKKHARA_DB: score another build of the tables (tools/latin_ngrams/build.py) instead.
DB = os.environ.get("AKKHARA_DB") or os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../AkkharaKeyboardExtension/akkhara.sqlite")
LETTERS = "abcdefghijklmnopqrstuvwxyz"

def edits1(w):
    out = set()
    for i, ch in enumerate(w):
        for n in NEIGHBOURS.get(ch, ()):
            if n in LETTERS: out.add(w[:i] + n + w[i+1:])          # wrong key
        if len(w) > 1: out.add(w[:i] + w[i+1:])                    # dropped letter
        for n in set(NEIGHBOURS.get(ch, ())) | {ch}:
            if n in LETTERS: out.add(w[:i+1] + n + w[i+1:]); out.add(w[:i] + n + w[i:])  # extra letter
        if i + 1 < len(w) and w[i] != w[i+1]: out.add(w[:i] + w[i+1] + w[i] + w[i+2:])  # swapped
    out.discard(w); return out

def shipped_counts():
    db = sqlite3.connect(DB)
    return {k: c for k, c in db.execute("SELECT keyword, count FROM ngram WHERE lang = 1")}

class StupidBackoff:
    """LatinRanker.probability over a counts dict (unigram total at '<s>')."""
    def __init__(self, counts, total=None):
        self.c = counts; self.total = total or counts["<s>"]
        self.ctx = {}
    def p(self, w, a, b):  # P(w | a b), b nearer
        c = self.c
        t, ab = c.get(f"{a} {b} {w}"), c.get(f"{a} {b}")
        if t and ab: return t / ab
        bi, bb = c.get(f"{b} {w}"), c.get(b)
        if bi and bb: return 0.4 * bi / bb
        u = c.get(w)
        return 0.16 * u / self.total if u else 1e-12
    def window(self, left, cands, right):
        a, b = (["<s>", "<s>"] + left)[-2:]
        out = []
        for cand in cands:
            seq = [a, b, cand] + right
            out.append(sum(math.log(self.p(seq[j], seq[j-2], seq[j-1])) for j in range(2, len(seq))))
        return out

def train_counts(sentences):
    c = collections.Counter()
    for toks in sentences:
        s = ["<s>", "<s>"] + toks
        for j in range(2, len(s)):
            c[s[j]] += 1; c[f"{s[j-1]} {s[j]}"] += 1; c[f"{s[j-2]} {s[j-1]} {s[j]}"] += 1
        c["<s> <s>"] += 1
    c["<s>"] = sum(len(t) for t in sentences)  # unigram total, like the keyboard (also counts as '<s>' bigram ctx)
    return c

class KneserNey:
    """Interpolated Kneser-Ney trigram, discount 0.75."""
    def __init__(self, sentences, D=0.75):
        self.D = D
        tri = collections.Counter(); 
        for toks in sentences:
            s = ["<s>", "<s>"] + toks
            for j in range(2, len(s)): tri[(s[j-2], s[j-1], s[j])] += 1
        self.tri = tri
        self.ctx2 = collections.Counter(); self.ctx2_types = collections.Counter()
        cont2 = collections.Counter()  # N1+(. b w)
        for (a, b, w), n in tri.items():
            self.ctx2[(a, b)] += n; self.ctx2_types[(a, b)] += 1; cont2[(b, w)] += 1
        self.cont2 = cont2
        self.ctx1 = collections.Counter(); self.ctx1_types = collections.Counter(); cont1 = collections.Counter()
        for (b, w), n in cont2.items():
            self.ctx1[b] += n; self.ctx1_types[b] += 1; cont1[w] += 1
        self.cont1 = cont1; self.cont1_total = sum(cont1.values()); self.V = len(cont1)
    def p1(self, w): return (self.cont1.get(w, 0) + 0.01) / (self.cont1_total + 0.01 * (self.V + 1))
    def p2(self, w, b):
        n = self.ctx1.get(b, 0)
        if not n: return self.p1(w)
        return max(self.cont2.get((b, w), 0) - self.D, 0) / n + self.D * self.ctx1_types[b] / n * self.p1(w)
    def p(self, w, a, b):
        n = self.ctx2.get((a, b), 0)
        if not n: return self.p2(w, b)
        return max(self.tri.get((a, b, w), 0) - self.D, 0) / n + self.D * self.ctx2_types[(a, b)] / n * self.p2(w, b)
    def window(self, left, cands, right):
        a, b = (["<s>", "<s>"] + left)[-2:]
        out = []
        for cand in cands:
            seq = [a, b, cand] + right
            out.append(sum(math.log(self.p(seq[j], seq[j-2], seq[j-1])) for j in range(2, len(seq))))
        return out

class PrunedKN:
    """KN with only the top-n bigram and trigram entries kept; a pruned entry's
    discounted mass goes to the lower order (context counts stay full)."""
    def __init__(s, kn, n2, n3):
        s.kn = kn
        s.tri = dict(collections.Counter(kn.tri).most_common(n3))
        s.bi = dict(collections.Counter(kn.cont2).most_common(n2))
        s.k3 = collections.Counter(); s.k2 = collections.Counter()
        for (a, b, w), n in s.tri.items(): s.k3[(a, b)] += n - kn.D
        for (b, w), n in s.bi.items(): s.k2[b] += n - kn.D
    def p2(s, w, b):
        n = s.kn.ctx1.get(b, 0)
        if not n: return s.kn.p1(w)
        t = s.bi.get((b, w), 0)
        return (max(t - s.kn.D, 0) + (n - s.k2[b]) * s.kn.p1(w)) / n
    def p(s, w, a, b):
        n = s.kn.ctx2.get((a, b), 0)
        if not n: return s.p2(w, b)
        t = s.tri.get((a, b, w), 0)
        return (max(t - s.kn.D, 0) + (n - s.k3[(a, b)]) * s.p2(w, b)) / n
    window = KneserNey.window

def eligible(tok, j, vocab):
    w = tok.lower()
    if j > 0 and tok != w: return None   # names, I: never touched
    return w if w in vocab and w.isalpha() else None

def make_cases(vocab, n_slip=2000, n_keep=600, seed=1):
    rng = random.Random(seed)
    test = [(s, t.split(" ")) for s, t in (l.rstrip("\n").split("\t") for l in open(f"{W}/data/test.txt"))]
    rng.shuffle(test)
    slips, keeps = [], []
    for src, toks in test:
        if len(slips) >= n_slip: break
        spots = [j for j, t in enumerate(toks) if eligible(t, j, vocab) and edits1(t.lower()) & vocab]
        if not spots: continue
        j = rng.choice(spots); w = toks[j].lower()
        typed = rng.choice(sorted(edits1(w) & vocab))
        low = [t.lower() for t in toks]
        slips.append((src, low[:j], typed, w, low[j+1:j+1+AHEAD]))
    for src, toks in test[-n_keep:]:
        low = [t.lower() for t in toks]
        for j, t in enumerate(toks):
            if eligible(t, j, vocab):
                keeps.append((src, low[:j], low[j], low[j], low[j+1:j+1+AHEAD]))
    return slips, keeps

def score_cases(scorer, cases, vocab):
    """[(gain of best alternative over typed in log, best alternative, original)]"""
    res = []
    for src, left, typed, orig, right in cases:
        cands = sorted(edits1(typed) & vocab)
        s = scorer.window(left, [typed] + cands, right)
        k = max(range(1, len(s)), key=lambda i: s[i]) if len(s) > 1 else 0
        res.append((s[k] - s[0] if k else -1e9, cands[k-1] if k else typed, orig, src))
    return res

THRESHOLDS = [10, 30, 100, 300, 1000, 3000, 10000, 1e5]
def table(name, slip_res, keep_res, out):
    for th in THRESHOLDS:
        lt = math.log(th)
        fixed = sum(g > lt and b == o for g, b, o, _ in slip_res) / len(slip_res)
        wrong = sum(g > lt and b != o for g, b, o, _ in slip_res) / len(slip_res)
        changed = sum(g > lt for g, b, o, _ in keep_res) / len(keep_res)
        out.append(dict(model=name, threshold=th, fixed=fixed, wrong=wrong, changed=changed))
        print(f"{name:28s} {th:>8g}x  fixed {fixed*100:5.1f}%  wrong {wrong*100:4.1f}%  changed {changed*100:5.2f}%", flush=True)
