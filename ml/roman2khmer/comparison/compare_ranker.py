"""Head-to-head: the shipped roman->Khmer path (exact-match shortcut, then
the v3 model) against the dictionary-first ranker
(comparison/dictionary_ranker.py, mirrored by RomanRanker.swift), with and
without the model filling in behind it.

Test inputs are drawn from real usage: trigrams from akkhara.sqlite
(prev_one, prev_two, word), sampled in proportion to their corpus count,
typed with one of the word's romanizations. Four conditions:

  full    -- the whole romanization, as typed before pressing space
  prefix  -- a partial romanization (2..len-1 letters), mid-word
  typo    -- the whole romanization with one keyboard-aware typo
  unseen  -- a romanization missing from the dictionary (removed for the
             query) that the model also never trained on: the model's own
             held-out variant from data/export_dataset.split_examples

Reported per condition: top-1, and top-2 (the two Khmer slots the bar
shows before interleaving English). For `full`, also Space auto-commit
coverage and precision.

`--tune` grid-searches dictionary_ranker's channel weights on a separate
dev sample instead.

Results, 2026-09-23 (--n 2000; top-1/top-2 %, auto-commit coverage/precision %):

                      full       prefix     typo       unseen     commit full  commit typo
  shipped (model)     84.5/89.0  28.3/45.9  42.2/54.0  22.0/32.2  67.2/99.9    11.7/35.2
  dictionary          99.0/99.5  83.6/91.5  92.0/96.9  62.9/69.6  92.8/99.9     0.1/ 0.0
  dictionary + model  99.0/99.5  83.6/91.5  92.0/96.9  62.9/69.7  92.8/99.9     0.1/ 0.0

The model behind the dictionary changes nothing measurable; "commit typo"
is how often Space would silently commit a word for a mistyped input.

Results, 2026-09-24, after adding the spelling model's generated spellings
(spelling/g2p.py --eval, which never saw the `unseen` spellings) -- the
keyboard now ships "dictionary + spellings" and no CoreML model:

                          full       prefix     typo       unseen     commit full  commit typo
  dictionary              99.0/99.5  83.6/91.5  92.0/96.9  62.9/69.6  97.5/99.9     0.8/ 0.0
  dictionary + spellings  99.0/99.5  83.6/91.6  92.0/96.9  81.5/85.1  97.5/99.9     0.8/ 0.0

Results, 2026-10-12, on held-out text (--text: sentences from documents the
new counts never saw, so both databases face the same unseen inputs) after
recounting the Khmer n-grams from Wikipedia + FineWeb-2
(tools/khmer_ngrams/build.py, 100k bigrams/trigrams), dictionary + spellings,
--n 2000:

                          full       prefix     typo       unseen     commit full  commit typo
  old counts              89.5/94.2  53.3/66.1  76.6/85.4  71.3/79.3  87.3/98.7     0.9/ 0.0
  recounted (ships)       93.8/97.8  65.2/76.3  83.7/91.6  75.4/82.3  90.9/99.8     0.8/ 0.0

(The trigram-table samples above flatter whichever database they come from.)

Usage: python -m spelling.g2p --eval   (once, first)
       python -m comparison.compare_ranker [--tune] [--n N] [--no-model] [--db DB] [--text HELDOUT] [--real [TSV]]
       (needs `pip install rapidfuzz`, plus ai-edge-litert unless --no-model)
"""

import argparse
import csv
import json
import random
from types import SimpleNamespace
import sqlite3
import sys
from pathlib import Path

from collections import defaultdict

import numpy as np
from rapidfuzz import process
from rapidfuzz.distance import Levenshtein

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import config
import comparison.dictionary_ranker as dr
from data.export_dataset import load_words, split_examples
from data.typo import apply_typo

DIST = config.ROOT / "dist"
SPELLINGS_EVAL = config.ARTIFACTS_DIR / "spelling_variants_eval.json"   # python -m spelling.g2p --eval


class Model:
    """The shipped model + shortcut + confidence gate (dist/), run via TFLite
    exactly as Roman2KhmerModel.swift runs the CoreML copy."""

    def __init__(self):
        from ai_edge_litert.interpreter import Interpreter
        self.it = Interpreter(model_path=str(DIST / "Roman2Khmer.tflite"))
        self.it.allocate_tensors()
        inputs = self.it.get_input_details()
        self.chars_in = next(d["index"] for d in inputs if "chars" in d["name"])
        self.prev_in = next(d["index"] for d in inputs if "prev" in d["name"])
        self.out = self.it.get_output_details()[0]["index"]
        self.char_vocab = json.load(open(DIST / "char_vocab.json"))
        self.vocab = json.load(open(DIST / "vocab.json"))
        self.context = {w: i for i, w in enumerate(json.load(open(DIST / "context_vocab.json")))}
        self.shortcut = json.load(open(DIST / "shortcut.json"))
        self.threshold = json.load(open(DIST / "confidence.json"))["recommendations"]["0.99"]["threshold"]
        self.cache = {}

    def predict(self, typed, prev, limit=6):
        key = (typed, prev)
        if key not in self.cache:
            chars = np.zeros((1, self.char_vocab["max_len"]), np.int32)
            for i, ch in enumerate(typed[: self.char_vocab["max_len"]]):
                chars[0, i] = self.char_vocab["chars"].get(ch, self.char_vocab["unk_index"])
            prev_index = self.context["<s>"] if prev == "<s>" else self.context.get(prev, 0)
            self.it.set_tensor(self.chars_in, chars)
            self.it.set_tensor(self.prev_in, np.array([prev_index], np.int32))
            self.it.invoke()
            p = self.it.get_tensor(self.out)[0]
            top = np.argsort(-p)[:limit]
            self.cache[key] = [(self.vocab[i], float(p[i])) for i in top]
        return self.cache[key]

    def shipped(self, typed, prev, known, limit=6):
        """Roman2KhmerModel.suggestions + isSafeAutoCommit of the top.
        `known` is False for an unseen spelling, which the shortcut (built
        from the same dictionary) can't contain either."""
        shortcut = self.shortcut.get(typed) if known else None
        out = [shortcut] if shortcut else []
        preds = self.predict(typed, prev, limit)
        for word, _ in preds:
            if word not in out:
                out.append(word)
        out = out[:limit]
        safe = bool(out) and (shortcut == out[0]
                              or (preds[0][0] == out[0] and preds[0][1] >= self.threshold))
        return out, safe


def fuzzy(d, typed, romans=None):
    tol = dr.tolerance(typed)
    # Plain Levenshtein never exceeds the keyboard-aware distance, so it's a
    # safe prefilter.
    hits = process.extract(typed, d.romans if romans is None else romans,
                           scorer=Levenshtein.distance,
                           score_cutoff=tol, limit=None)
    out = []
    for roman, _, _ in hits:
        dist = dr.keyboard_distance(roman, typed)
        if dist <= tol:
            out.append((roman, dist))
    return out


def dictionary_system(d, typed, prev_one, prev_two, model=None, spellings=False):
    generated = fuzzy(d, typed, d.generated_romans) if spellings else ()
    ranked = dr.rank(d, typed, prev_one, prev_two, fuzzy(d, typed), limit=None,
                     generated_matches=generated)
    words = [w for w, _, _ in ranked[:6]]
    safe = dr.safe_auto_commit(ranked)
    if len(words) < 6 and model is not None:
        words += [w for w, _ in model.predict(typed, prev_two) if w not in words]
    return words, safe


class LSTM:
    """A word LSTM from tools/neural_lm/train.py (NEURAL_LM_DIR/<tag>.pt):
    P(word | the whole sentence to its left)."""

    def __init__(self, path):
        import torch
        sys.path.insert(0, str(config.ROOT.parent.parent / "tools/neural_lm"))
        from lm import LSTMLM
        self.torch = torch
        self.words = words = json.load(open(f"{path}_vocab.json"))
        self.ids = {w: i for i, w in enumerate(words)}
        state = torch.load(f"{path}.pt")
        hidden = state["rnn.weight_hh_l0"].shape[1]
        self.model = LSTMLM(len(words), state["emb.weight"].shape[1], hidden)
        self.model.load_state_dict(state)
        self.model.eval()
        self.cache = {}

    def probabilities(self, left):
        """Next-word distribution after `left` (tokens), indexed by id."""
        key = tuple(left[-48:])
        if key not in self.cache:
            x = self.torch.tensor([[1] + [self.ids.get(t, 2) for t in key]])
            with self.torch.no_grad():
                out, _ = self.model(x)
            self.cache[key] = self.torch.softmax(out[0, -1], -1).numpy()
        return self.cache[key]

    def p(self, word, left):
        i = self.ids.get(word)
        return float(self.probabilities(left)[i]) if i is not None else 0.0


def lstm_system(d, typed, p1, p2, left, lm, weight, completions=dr.PREFIX_CANDIDATES):
    """dictionary + spellings, its P(word | previous two) mixed with the
    LSTM's P(word | sentence): `weight` LSTM, 1 - `weight` n-gram. Scores
    the `completions` most frequent prefix completions."""
    shipped, dr.PREFIX_CANDIDATES = dr.PREFIX_CANDIDATES, completions
    cands = dr.candidates(d, typed, fuzzy(d, typed), fuzzy(d, typed, d.generated_romans))
    dr.PREFIX_CANDIDATES = shipped
    ranked = sorted(((w, ch * (weight * lm.p(w, left) + (1 - weight) * d.lm(w, p1, p2)), ch)
                     for w, ch in cands.items()),
                    key=lambda s: (-s[1], -d.unigram.get(s[0], 0), s[0]))
    return [w for w, _, _ in ranked[:6]], dr.safe_auto_commit(ranked)


def text_positions(words_meta, path, n, seed):
    """compare_khmer_autocorrect.text_trigrams (the same draws), with the
    whole sentence left of each word."""
    from comparison.compare_khmer_autocorrect import is_word
    import gzip
    rng = random.Random(seed)
    out, seen = [], 0
    with gzip.open(path, "rt", encoding="utf-8") as f:
        for line in f:
            tokens = ["<s>", "<s>"] + line.split()
            for i in range(2, len(tokens)):
                if not is_word(tokens[i]) or tokens[i] not in words_meta:
                    continue
                seen += 1
                item = (tokens[i - 2], tokens[i - 1], tokens[i], tuple(tokens[2:i]))
                if len(out) < n:
                    out.append(item)
                elif (j := rng.randrange(seen)) < n:
                    out[j] = item
    return out


def build_samples(d, n, seed, words_meta, text=None):
    """Trigram-weighted (prev_one, prev_two, word, roman, condition, typed,
    left), or drawn from the positions of held-out `text` (as
    compare_khmer_autocorrect.text_trigrams), which compares databases
    fairly; only there is `left`, the sentence before the word, known."""
    rng = random.Random(seed)
    if text:
        picks = text_positions(words_meta, text, n, seed)
    else:
        tris = []
        for key, count in d.trigram.items():
            parts = key.split(" ")
            if len(parts) == 3 and parts[2] in words_meta and parts[2] != "<s>":
                tris.append((parts[0], parts[1], parts[2], None, count))
        weights = [t[4] for t in tris]
        picks = [t[:4] for t in rng.choices(tris, weights=weights, k=n)]
    samples = []
    for p1, p2, word, left in picks:
        variants, held_out = words_meta[word]
        roman = rng.choice(variants)
        samples.append((p1, p2, word, roman, "full", roman, left))
        if len(roman) >= 3:
            k = rng.randint(2, len(roman) - 1)
            samples.append((p1, p2, word, roman, "prefix", roman[:k], left))
        noisy = apply_typo(roman, rng)
        if noisy != roman and word not in d.roman_to_words.get(noisy, ()):
            samples.append((p1, p2, word, roman, "typo", noisy, left))
        if held_out:
            samples.append((p1, p2, word, held_out, "unseen", held_out, left))
    return samples


def words_metadata(d):
    """word -> (romanizations, model-held-out variant or None)."""
    conn = sqlite3.connect(str(config.SQLITE_PATH))
    model_words = load_words(conn)
    conn.close()
    model_words.sort(key=lambda w: -w[1])
    rng = random.Random(config.VAL_SEED)
    held = {}
    for word, _count, variants in model_words:
        _train, val = split_examples(rng, variants)
        full_val = [text for text, is_full, _ in val if is_full]
        if full_val:
            held[word] = full_val[0]
    meta = {}
    for roman, words in d.roman_to_words.items():
        if not config.ROMAN_RE.match(roman):
            continue
        for word in words:
            meta.setdefault(word, ([], held.get(word)))[0].append(roman)
    for word in meta:
        meta[word][0].sort()
    return meta


def evaluate(d, samples, systems):
    stats = {}
    for p1, p2, word, roman, cond, typed, left in samples:
        query_d = d.without(roman, word) if cond == "unseen" else d
        for name, system in systems.items():
            words, safe = system(query_d, typed, p1, p2, left)
            s = stats.setdefault((name, cond), [0, 0, 0, 0, 0])
            s[0] += 1
            s[1] += bool(words) and words[0] == word
            s[2] += word in words[:2]
            if safe:
                s[3] += 1
                s[4] += words[0] == word
    return stats


def report(stats, systems):
    conds = ["full", "prefix", "typo", "unseen"]
    print(f"{'system':<22}" + "".join(f"{c + ' top1/top2':>22}" for c in conds)
          + f"{'commit full cov/prec':>24}{'commit typo cov/prec':>24}")
    for name in systems:
        row = f"{name:<22}"
        for c in conds:
            n, t1, t2, _, _ = stats.get((name, c), [0] * 5)
            row += f"{100 * t1 / max(n, 1):>13.1f}/{100 * t2 / max(n, 1):5.1f} %"
        for c in ("full", "typo"):
            n, _, _, commits, correct = stats[(name, c)]
            row += f"{100 * commits / n:>14.1f}/{100 * correct / max(commits, 1):5.1f} %"
        print(row)
    n = stats[(next(iter(systems)), "full")][0]
    print(f"\n{n} trigram draws; conditions sized: "
          + ", ".join(f"{c}={stats[(next(iter(systems)), c)][0]}" for c in conds))


def evaluate_real(d, path, systems):
    """Roman words the user typed (roman_typing.tsv, from the keyboard's
    typing log via tools/khmer_ngrams/import_typing_log.py --roman): for
    the Khmer they kept or picked, how often each system has it first and
    in the top 2; for Space's auto-commits, how many of those kept it would
    still commit, and how many of those undone or declined."""
    rows = list(csv.DictReader(open(path, encoding="utf-8"), delimiter="\t"))
    print(f"{len(rows)} logged roman words ({path})")
    for name, system in systems.items():
        right = top1 = top2 = kept = kept_still = undone = undone_still = 0
        for r in rows:
            words, safe = system(d, r["typed"], r["prev_one"], r["prev_two"])
            commits = bool(safe) and bool(words) and words[0] == r["khmer"]
            if r["verdict"] == "yes":
                right += 1
                top1 += bool(words) and words[0] == r["khmer"]
                top2 += r["khmer"] in words[:2]
            if r["kind"].startswith("log: kept"):
                kept += 1
                kept_still += commits
            elif r["verdict"] == "no":
                undone += 1
                undone_still += commits
        print(f"{name:<24} wanted Khmer first {top1}/{right}, top 2 {top2}/{right} | "
              f"auto-commits kept still made {kept_still}/{kept}, undone or declined still made {undone_still}/{undone}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--n", type=int, default=3000)
    parser.add_argument("--tune", action="store_true")
    parser.add_argument("--no-model", action="store_true")
    parser.add_argument("--db", help="akkhara.sqlite to evaluate (default: the keyboard's)")
    parser.add_argument("--lstm", help="also rank with this word LSTM (path without .pt; needs --text and torch)")
    parser.add_argument("--text", help="draw the words from this held-out file, not the trigram table")
    parser.add_argument("--real", nargs="?", const=str(Path(__file__).with_name("roman_typing.tsv")),
                        help="score the user's own roman typing (roman_typing.tsv) instead")
    args = parser.parse_args()

    # The spelling model trained without the `unseen` spellings, so it can't
    # have memorized them.
    d = dr.Dictionary(**({"sqlite_path": args.db} if args.db else {}), spellings_path=SPELLINGS_EVAL)
    meta = words_metadata(d)

    if args.tune:
        samples = build_samples(d, args.n, seed=7, words_meta=meta)
        # Fuzzy matches don't depend on the weights: search once per sample.
        prepared = []
        for p1, p2, word, roman, cond, typed, _ in samples:
            q = d.without(roman, word) if cond == "unseen" else d
            prepared.append((q, typed, p1, p2, word, cond, fuzzy(q, typed), fuzzy(q, typed, q.generated_romans)))
        best = None
        for fw in (0.02, 0.05, 0.1):
            for pw in (0.05, 0.1, 0.15):
                for gw in (0.01, 0.03, 0.1, 0.3):
                    dr.FUZZY_WEIGHT_PER_EDIT, dr.PREFIX_WEIGHT, dr.GENERATED_WEIGHT = fw, pw, gw
                    hits = defaultdict(lambda: [0, 0])
                    for q, typed, p1, p2, word, cond, fz, gz in prepared:
                        ranked = dr.rank(q, typed, p1, p2, fz, limit=2, generated_matches=gz)
                        hits[cond][0] += 1
                        hits[cond][1] += word in [w for w, _, _ in ranked]
                    # Equal weight on the four conditions' top-2 (what the bar shows).
                    score = sum(t / n for n, t in hits.values())
                    print(f"fuzzy={fw:<6} prefix={pw:<5} generated={gw:<5} score={score:.4f}  "
                          + " ".join(f"{c}={100 * t / n:.1f}" for c, (n, t) in hits.items()), flush=True)
                    if best is None or score > best[0]:
                        best = (score, fw, pw, gw)
        print("best:", best)
        return

    systems = {
        "dictionary": lambda d_, t, p1, p2, *_: dictionary_system(d_, t, p1, p2),
        "dictionary + spellings": lambda d_, t, p1, p2, *_: dictionary_system(d_, t, p1, p2, spellings=True),
    }
    if args.lstm:
        lm = LSTM(args.lstm)
        for weight in (0.5, 0.8, 1.0):
            systems[f"+ lstm {weight}"] = (lambda w: lambda d_, t, p1, p2, left=(), *_:
                                          lstm_system(d_, t, p1, p2, left, lm, w))(weight)
        systems["+ lstm (ships)"] = lambda d_, t, p1, p2, left=(), *_: \
            lstm_system(d_, t, p1, p2, left, lm, dr.NEURAL_WEIGHT, completions=dr.NEURAL_PREFIX_CANDIDATES)
    if not args.no_model:
        model = Model()
        systems["shipped (model)"] = lambda d_, t, p1, p2, *_: model.shipped(t, p2, t in d_.roman_to_words)
        systems["dictionary + model"] = lambda d_, t, p1, p2, *_: dictionary_system(d_, t, p1, p2, model)
    if args.real:
        evaluate_real(d, args.real, systems)
        return
    samples = build_samples(d, args.n, seed=2026, words_meta=meta, text=args.text)
    report(evaluate(d, samples, systems), systems)


if __name__ == "__main__":
    main()
