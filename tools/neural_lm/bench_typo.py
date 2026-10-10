"""Non-word typo benchmark: neural vs n-gram ranking of one-slip candidates.

    .venv/bin/python tools/neural_lm/bench_typo.py [tag=lstm512] [ahead=0]

Same held-out sentences as bench.py, but the typed word is a one-slip edit that is
NOT a word (tesy, thr), the case SuggestionProvider hands to LatinRanker. Candidates
are the typed word's one-slip neighbours in the model vocabulary; each system picks
its best and is correct when that is the original. A correction is only made when the
best beats the runner-up by `margin`x (the keyboard's rule), so the table shows
fixed / wrong at each margin. `ahead` words of right context are scored (0 = what the
keyboard has at the space after a typo). `nobigram=1` keeps only cases where the
original has no shipped bigram with the word before it: the n-gram falls back to unigram frequency. There is no keep side: a word the dictionary
accepts never reaches this path.

``coreml=1` scores with the shipped Core ML model (AkkharaKit/NeuralLM, via
coreml_bench.py) instead of the PyTorch weights: no training needed, macOS only.

`full=1` ranks as the keyboard does instead: every shipped word within the
typo cap (LatinRanker.autocorrectMaxTypos), scored weightPerTypo^typos x
weightPerLengthChange^length change x P(word), where P is the n-gram
estimate, or the LSTM's for the words it knows (SuggestionProvider with the
neural model chosen); fixed / wrong at the keyboard's margin (evaluate.MARGIN).
"""
import sys, os, math, random, json
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bench import *
args = dict(a.split("=") for a in sys.argv[1:] if "=" in a)
if args.get("coreml") == "1":
    import coreml_bench as nb
else:
    import neural_bench as nb
ahead = int(args.get("ahead", 0))
nobigram = args.get("nobigram") == "1"  # only cases whose original word has no shipped bigram with the word before it
shipped = shipped_counts()
vocab = set(w for w in (nb.words if args.get("coreml") == "1" else json.load(open(f"{W}/lstm512_vocab.json")))[3:]
            if w in shipped and w.isalpha())  # as run_ngram.py

def make_typo_cases(n=2000, seed=1):
    rng = random.Random(seed)
    test = [(s, t.split(" ")) for s, t in (l.rstrip("\n").split("\t") for l in open(f"{W}/data/test.txt"))]
    rng.shuffle(test)
    cases = []
    for src, toks in test:
        if len(cases) >= n: break
        low = [t.lower() for t in toks]
        spots = []
        for j, t in enumerate(toks):
            w = eligible(t, j, vocab)
            if w and len(w) > 1 and any(e not in vocab and e not in shipped and e.isalpha() for e in edits1(w)):
                spots.append(j)
        if not spots: continue
        j = rng.choice(spots)
        if nobigram and j and f"{low[j-1]} {low[j]}" in shipped: continue
        typed = rng.choice(sorted(e for e in edits1(low[j]) if e not in vocab and e not in shipped and e.isalpha()))
        cases.append((src, low[:j], typed, low[j], low[j+1:j+1+ahead]))
    return cases

def run(scorer, cases):
    """[(margin of best over runner-up in log, best, original)]"""
    out = []
    for src, left, typed, orig, right in cases:
        cands = sorted(edits1(typed) & vocab)
        if not cands: out.append((-1e9, typed, orig)); continue
        s = scorer.window(left, cands, right)
        order = sorted(range(len(s)), key=lambda i: -s[i])
        gap = s[order[0]] - s[order[1]] if len(s) > 1 else 1e9
        out.append((gap, cands[order[0]], orig))
    return out

def run_full(cases, neural, same_length=None, margin=None):
    """(fixed, wrong) fractions, ranked as LatinRanker.corrections does."""
    import evaluate as ev
    ngram = StupidBackoff(shipped)
    words = [w for w in shipped if " " not in w and w != "<s>" and w.isalpha()]
    by_length = collections.defaultdict(list)
    for w in words: by_length[len(w)].append(w)
    fixed = wrong = 0
    for src, left, typed, orig, _ in cases:
        cap = ev.max_typos_for(typed)
        cands = [w for n in range(len(typed) - cap, len(typed) + cap + 1) for w in by_length.get(n, [])
                 if (t := ev.typo_distance(typed, w)) <= cap]
        if not cands: continue
        a, b = (["<s>", "<s>"] + left)[-2:]
        p = {w: ngram.p(w, a, b) for w in cands}
        if neural:
            known = [w for w in cands if w in vocab]
            if known: p.update({w: math.exp(s) for w, s in zip(known, nb.Neural().window(left, known, []))})
        scored = sorted(((ev.WEIGHT_PER_TYPO ** ev.typo_distance(typed, w)
                          * ev.WEIGHT_PER_LENGTH_CHANGE ** abs(len(w) - len(typed)) * p[w], w) for w in cands), reverse=True)
        # Same-length words first: "all" whatever their typos, "fewer" only
        # those no more typos away than the top pick, "strict" only fewer.
        if same_length:
            top_typos = ev.typo_distance(typed, scored[0][1])
            first = [x for x in scored if len(x[1]) == len(typed) and x[0] > 0
                     and (same_length == "all" or ev.typo_distance(typed, x[1]) <= top_typos)
                     and (not same_length.startswith("strict") or ev.typo_distance(typed, x[1]) < top_typos)]
            if first:
                scored = first + [x for x in scored if x not in first]
                # strict-sure: the promoted word needs the margin only over
                # rivals no more typos away than itself.
                if same_length == "strict-sure":
                    t = ev.typo_distance(typed, scored[0][1])
                    scored = scored[:1] + [x for x in scored[1:] if ev.typo_distance(typed, x[1]) <= t]
        if len(scored) > 1 and scored[0][0] < (ev.MARGIN if margin is None else margin) * scored[1][0]: continue
        if scored[0][1] == orig: fixed += 1
        else: wrong += 1
    return fixed / len(cases), wrong / len(cases)

if __name__ == "__main__":
    cases = make_typo_cases()
    if args.get("full") == "1":
        import collections
        import evaluate as ev
        nb.fake_quant(nb.model, 8)
        print(len(cases), f"typo cases, ranked as the keyboard does, {ev.MARGIN:g}x margin")
        for name, neural in [("shipped tables", False), ("LSTM 8-bit", True)]:
            variants = [(None, None), ("strict", None), ("strict-sure", None)] + [("strict-sure", m) for m in (3, 2, 1.5)]
            # quick=1: only the keyboard's own rule.
            for rule, margin in [("strict-sure", None)] if args.get("quick") == "1" else variants:
                fixed, wrong = run_full(cases, neural, rule, margin)
                label = name + ("" if rule is None else f", same length first ({rule})") + ("" if margin is None else f", margin {margin}x")
                print(f"{label:44s} fixed {fixed*100:5.1f}%  wrong {wrong*100:4.1f}%", flush=True)
        sys.exit()
    print(len(cases), "typo cases,", ahead, "words ahead")
    nb.fake_quant(nb.model, 8)
    systems = [("shipped tables", StupidBackoff(shipped)), ("LSTM 8-bit", nb.Neural())]
    for name, scorer in systems:
        res = run(scorer, cases)
        for th in [1, 3, 10, 30, 100, 1000]:
            lt = math.log(th)
            fixed = sum(g > lt and b == o for g, b, o in res) / len(res)
            wrong = sum(g > lt and b != o for g, b, o in res) / len(res)
            print(f"{name:16s} margin {th:>5g}x  fixed {fixed*100:5.1f}%  wrong {wrong*100:4.1f}%  missed {(1-fixed-wrong)*100:5.1f}%")
