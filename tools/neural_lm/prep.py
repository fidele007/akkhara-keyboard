"""Build train/valid/test sentence files from the npm-packaged corpora.
Splits by document (Brown, SOTU) or by unique sentence (Tatoeba, nlp-corpus)."""
import glob, json, random, re, sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../latin_ngrams"))
from text_tokens import sentences
from lm import W
C = os.path.join(W, "corpus")
rng = random.Random(7)
docs = {}  # source -> list of docs (list of raw lines)
# Brown
b = []
for f in sorted(glob.glob(f"{C}/corpus-brown-1.9.80/package/c[a-r][0-9][0-9]")):
    lines = []
    for line in open(f, encoding="utf-8", errors="replace"):
        toks = [t.rsplit("/", 1)[0] for t in line.split()]
        if toks:
            s = " ".join(toks).replace("``", "").replace("''", "")
            s = re.sub(r" ([.,!?;:'])", r"\1", s)
            lines.append(s)
    b.append(lines)
docs["brown"] = b
# SOTU
s = []
for f in sorted(glob.glob(f"{C}/datasets-sotu-0.2.3/package/data/*.txt")):
    s.append([l for l in open(f, encoding="utf-8") if l.strip()])
docs["sotu"] = s
# nlp-corpus: each string one doc
n = []
for f in sorted(glob.glob(f"{C}/nlp-corpus-4.4.0/package/builds/*.json")):
    n += [[x] for x in json.load(open(f))]
docs["nlpcorpus"] = n
t = sorted(set(x[3] for x in json.load(open(glob.glob(f"{C}/tatoeba*/package/sentences.json")[0]))))
docs["tatoeba"] = [[x] for x in t]
os.makedirs(f"{W}/data", exist_ok=True)
out = {k: open(f"{W}/data/{k}.txt", "w") for k in ("train", "valid", "test")}
seen = set()
for src, ds in docs.items():
    rng.shuffle(ds)
    cnt = {"train": 0, "valid": 0, "test": 0}
    for i, d in enumerate(ds):
        r = i / len(ds)
        split = "test" if r < 0.05 else "valid" if r < 0.08 else "train"
        for line in d:
            for toks in sentences(line, "en"):
                if len(toks) < 3: continue
                key = " ".join(toks).lower()
                if key in seen: continue
                seen.add(key)
                out[split].write(src + "\t" + " ".join(toks) + "\n")
                cnt[split] += len(toks)
    print(src, cnt)
