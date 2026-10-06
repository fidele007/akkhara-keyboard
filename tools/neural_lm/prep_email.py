"""Held-out English from a source no model trained on: SpamAssassin ham emails
(2002 mailing lists and personal mail). Bodies only, quotes/signatures/URLs dropped."""
import glob, json, email, re, sys, os, random
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../latin_ngrams"))
from lm import W
from text_tokens import sentences
D = f"{W}/corpus/datasets-spam-assassin-0.2.3/package/data"
seen = set(l.split("\t", 1)[1].strip().lower() for f in ("train", "valid", "test") for l in open(f"{W}/data/{f}.txt"))
out = []; dup = set()
for f in sorted(glob.glob(f"{D}/*ham*/*.json")):
    msg = email.message_from_string(json.load(open(f))["text"])
    body = ""
    for part in msg.walk():
        if part.get_content_type() == "text/plain":
            p = part.get_payload(decode=True)
            if p: body = p.decode("utf-8", "replace"); break
    keep = []
    for line in body.splitlines():
        s = line.strip()
        if s.startswith((">", "|", "--", "__")) or re.search(r"https?:|www\.|@|[{}<>=\\/#*\[\]_]", s): 
            if s.startswith("--"): break   # signature
            continue
        if re.match(r"^(On|At) .* wrote:?$", s): continue
        keep.append(s)
    text = " ".join(keep)
    for toks in sentences(text, "en"):
        if not 4 <= len(toks) <= 30: continue
        if sum(t[0].isupper() for t in toks[1:]) > len(toks) // 3: continue  # headings, names lists
        key = " ".join(toks).lower()
        if key in seen or key in dup: continue
        dup.add(key); out.append("email\t" + " ".join(toks))
random.Random(3).shuffle(out)
open(f"{W}/email.txt", "w").write("\n".join(out) + "\n")
print(len(out), "sentences", sum(len(l.split()) - 1 for l in out), "words")
for l in out[:12]: print(l)
