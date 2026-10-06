"""Whole sentences for a side-by-side test with another keyboard.
slip: one word replaced by a one-slip real word; keep: untouched. Taken from
the end of email.txt, which bench_email.py never drew from (it uses the first
~3,700 lines), lightly filtered to everyday sentences."""
import sys, os, random, pickle, re
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from bench import *
vocab, _, _ = pickle.load(open(f"{W}/cases.pkl", "rb"))
lines = [l.rstrip("\n").split("\t")[1] for l in open(f"{W}/email.txt")][-6000:]
rng = random.Random(11)
rng.shuffle(lines)
def ok(toks):
    return 6 <= len(toks) <= 18 and "<num>" not in toks and all(t.isalpha() or "'" in t for t in toks)
import json
rank = {w: i for i, w in enumerate(json.load(open(f"{W}/lstm512_vocab.json")))}
common = {w for w in vocab if rank.get(w, 1e9) < 10000 and (len(w) >= 3 or w in {"an","as","at","be","by","do","go","he","if","in","is","it","me","my","no","of","on","or","so","to","up","us","we"})}
rows = []
for s in lines:
    toks = s.split(" ")
    if not ok(toks): continue
    if sum(1 for r in rows if r[0] == "slip") < 300:
        spots = [j for j, t in enumerate(toks) if eligible(t, j, vocab) and edits1(t.lower()) & vocab and len(t) >= 2]
        if not spots: continue
        spots = [j for j in spots if edits1(toks[j].lower()) & common]
        if not spots: continue
        j = rng.choice(spots); typed = rng.choice(sorted(edits1(toks[j].lower()) & common))
        if j == 0: typed = typed.capitalize()
        t2 = toks[:j] + [typed] + toks[j+1:]
        rows.append(("slip", j, " ".join(t2), s))
    elif sum(1 for r in rows if r[0] == "keep") < 300:
        rows.append(("keep", -1, s, s))
    else: break
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "keyboard_cases.tsv"), "w") as f:
    f.write("id\tkind\tslip_index\ttyped\texpected\n")
    for i, (k, j, t, e) in enumerate(rows): f.write(f"{i}\t{k}\t{j}\t{t}\t{e}\n")
print(len(rows)); [print(r) for r in rows[:4]]; print([r for r in rows if r[0]=="keep"][:2])
