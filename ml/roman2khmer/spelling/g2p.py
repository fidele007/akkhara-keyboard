"""Khmer-script -> roman spelling model, P(roman | Khmer word).

The keyboard ranks roman input as channel(typed | word) * P(word | context)
(comparison/dictionary_ranker.py). Its channel only knows the romanizations
stored in akkhara.sqlite, so a spelling nobody wrote down (``jea`` when only
``chea`` is stored) can't reach the right word. This learns how Khmer
letters get romanized and generates the likely unstored spellings of every
lexicon word, each with its probability, so the ranker can match them like
stored ones.

A joint-sequence n-gram model (Bisani & Ney 2008, trimmed down):
  1. EM aligns each (Khmer, roman) pair into joint units -- 1..MAX_K Khmer
     code points paired with 0..MAX_R roman letters (ខ្ញុំ = ខ/kh ្ញ/nh ុំ/oam).
  2. A Witten-Bell interpolated n-gram over the Viterbi-aligned unit
     sequences.
  3. Beam search turns each lexicon word into its n-best romanizations.

Everything runs offline; the phone only ever sees the generated table.

Usage: python -m spelling.g2p [--eval]   (run from ml/roman2khmer/)
  writes artifacts/spelling_variants.json and the keyboard's
  AkkharaKeyboardExtension/RomanSpellings.tsv (roman, word, P(roman | word)).
  --eval  trains without each word's held-out spelling (the one
          comparison/compare_ranker.py's `unseen` condition removes), so the
          comparison measures generalization, not memorization.
"""

import argparse
import json
import math
import sqlite3
import sys
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import config

MAX_K = 2           # Khmer code points per joint unit
MAX_R = 4           # roman letters per joint unit
ORDER = 2           # n-gram order over joint units; higher orders memorize whole words
EM_ITERATIONS = 6
UNITS_PER_GRAPHEME = 12   # decoding considers this many romanizations per Khmer chunk
BEAM = 48
N_BEST = 8          # generated spellings kept per word
MIN_PROB = 0.02     # ... if at least this likely

BOS, EOS = ("<s>", ""), ("</s>", "")

OUT_PATH = config.ARTIFACTS_DIR / "spelling_variants.json"
# What the keyboard bundles: the generated spellings not already stored.
BUNDLE_PATH = config.ROOT.parent.parent / "AkkharaKeyboardExtension" / "RomanSpellings.tsv"
EVAL_OUT_PATH = config.ARTIFACTS_DIR / "spelling_variants_eval.json"


def load_pairs(exclude=frozenset()):
    """[(khmer, roman)] from every Khmer unigram's romanizations."""
    conn = sqlite3.connect(str(config.SQLITE_PATH))
    rows = conn.execute("SELECT keyword, other FROM ngram "
                        "WHERE gram = 1 AND lang = 0 AND other != '' AND keyword != '<s>'")
    pairs = []
    for word, other in rows:
        for v in sorted({x.strip().lower() for x in other.split(",")}):
            # Vowelless chat abbreviations (knh, nv, pm) would teach the
            # model that Khmer vowels can go unwritten.
            if (config.ROMAN_RE.match(v) and any(c in "aeiouy" for c in v)
                    and (word, v) not in exclude):
                pairs.append((word, v))
    conn.close()
    return pairs


def _steps(k, r, i, j):
    """Joint units ending at Khmer position i, roman position j."""
    for a in range(1, min(MAX_K, i) + 1):
        g = k[i - a:i]
        for b in range(0, min(MAX_R, j) + 1):
            yield a, b, (g, r[j - b:j])


def train_alignment(pairs):
    """EM over all segmentations; returns {unit: probability}."""
    prob = None
    for it in range(EM_ITERATIONS):
        counts = defaultdict(float)
        loglik = 0.0
        p = (lambda u: 1.0) if prob is None else (lambda u: prob.get(u, 0.0))
        for k, r in pairs:
            n, m = len(k), len(r)
            fwd = [[0.0] * (m + 1) for _ in range(n + 1)]
            fwd[0][0] = 1.0
            for i in range(1, n + 1):
                for j in range(m + 1):
                    fwd[i][j] = sum(fwd[i - a][j - b] * p(u) for a, b, u in _steps(k, r, i, j))
            z = fwd[n][m]
            if z <= 0.0:
                continue
            loglik += math.log(z)
            bwd = [[0.0] * (m + 1) for _ in range(n + 1)]
            bwd[n][m] = 1.0
            for i in range(n, 0, -1):
                for j in range(m, -1, -1):
                    if bwd[i][j] == 0.0:
                        continue
                    for a, b, u in _steps(k, r, i, j):
                        pu = p(u)
                        if pu:
                            bwd[i - a][j - b] += pu * bwd[i][j]
                            counts[u] += fwd[i - a][j - b] * pu * bwd[i][j] / z
        total = sum(counts.values())
        prob = {u: c / total for u, c in counts.items() if c / total > 1e-7}
        print(f"  EM {it + 1}: log-likelihood {loglik:,.0f}, {len(prob)} units", flush=True)
    return prob


def viterbi(k, r, prob):
    """Best joint-unit segmentation of one pair, or None."""
    n, m = len(k), len(r)
    best = [[(-math.inf, None)] * (m + 1) for _ in range(n + 1)]
    best[0][0] = (0.0, None)
    for i in range(1, n + 1):
        for j in range(m + 1):
            for a, b, u in _steps(k, r, i, j):
                pu = prob.get(u)
                prev = best[i - a][j - b][0]
                if pu and prev > -math.inf and prev + math.log(pu) > best[i][j][0]:
                    best[i][j] = (prev + math.log(pu), (a, b, u))
    if best[n][m][0] == -math.inf:
        return None
    units, i, j = [], n, m
    while i or j:
        a, b, u = best[i][j][1]
        units.append(u)
        i, j = i - a, j - b
    return units[::-1]


class JointNgram:
    """Witten-Bell interpolated n-gram over joint units."""

    def __init__(self, sequences):
        self.counts = defaultdict(lambda: defaultdict(int))
        for seq in sequences:
            seq = [BOS] * (ORDER - 1) + seq + [EOS]
            for i in range(ORDER - 1, len(seq)):
                for h in range(ORDER):
                    self.counts[tuple(seq[i - h:i])][seq[i]] += 1
        self.totals = {h: sum(c.values()) for h, c in self.counts.items()}
        self.vocab = len(self.counts[()])
        self.cache = {}
        # Romanizations seen for each Khmer chunk, most frequent first.
        by_g = defaultdict(list)
        for u, c in self.counts[()].items():
            by_g[u[0]].append((c, u))
        self.units = {g: [u for _, u in sorted(us, reverse=True)[:UNITS_PER_GRAPHEME]]
                      for g, us in by_g.items()}

    def logp(self, u, hist):
        key = (u, hist)
        if key not in self.cache:
            self.cache[key] = math.log(self._p(u, hist))
        return self.cache[key]

    def _p(self, u, hist):
        if not hist:
            return (self.counts[()].get(u, 0) + 1) / (self.totals[()] + self.vocab + 1)
        lower = self._p(u, hist[1:])
        c = self.counts.get(hist)
        if not c:
            return lower
        types = len(c)
        return (c.get(u, 0) + types * lower) / (self.totals[hist] + types)

    def nbest(self, k):
        """[(roman, P(roman | k))] best first, normalized over the beam."""
        # frontier[i] = {(history, roman): logp}; equal keys share a future,
        # so their probabilities add.
        frontier = [dict() for _ in range(len(k) + 1)]
        frontier[0][((BOS,) * (ORDER - 1), "")] = 0.0
        finals = defaultdict(lambda: -math.inf)
        for i in range(len(k) + 1):
            beam = sorted(frontier[i].items(), key=lambda kv: -kv[1])[:BEAM]
            for (hist, roman), lp in beam:
                if i == len(k):
                    finals[roman] = _logaddexp(finals[roman], lp + self.logp(EOS, hist))
                    continue
                for a in range(1, min(MAX_K, len(k) - i) + 1):
                    for u in self.units.get(k[i:i + a], ()):
                        key = (hist[1:] + (u,), roman + u[1])
                        nxt = frontier[i + a]
                        nxt[key] = _logaddexp(nxt.get(key, -math.inf), lp + self.logp(u, hist))
        if not finals:
            return []
        z = -math.inf
        for lp in finals.values():
            z = _logaddexp(z, lp)
        return sorted(((r, math.exp(lp - z)) for r, lp in finals.items()), key=lambda x: -x[1])


def _logaddexp(a, b):
    if a == -math.inf:
        return b
    if b == -math.inf:
        return a
    hi, lo = (a, b) if a > b else (b, a)
    return hi + math.log1p(math.exp(lo - hi))


def train(pairs):
    print(f"aligning {len(pairs):,} spellings", flush=True)
    prob = train_alignment(pairs)
    sequences = [s for s in (viterbi(k, r, prob) for k, r in pairs) if s]
    print(f"  {len(sequences):,} aligned", flush=True)
    return JointNgram(sequences)


def held_out_pairs():
    """The (word, spelling) pairs compare_ranker's `unseen` condition hides."""
    import comparison.dictionary_ranker as dr
    from comparison.compare_ranker import words_metadata
    meta = words_metadata(dr.Dictionary())
    return {(w, held) for w, (_, held) in meta.items() if held}


def generate(model, words):
    """{word: [[roman, p], ...]} -- the n-best, stored spellings included
    (the ranker decides what to do with those)."""
    out = {}
    for n, word in enumerate(words):
        best = [[r, round(p, 4)] for r, p in model.nbest(word)[:N_BEST]
                if p >= MIN_PROB and config.ROMAN_RE.match(r)]
        if best:
            out[word] = best
        if n % 5000 == 0:
            print(f"  generated {n:,}/{len(words):,}", flush=True)
    return out


def main():
    global ORDER
    parser = argparse.ArgumentParser()
    parser.add_argument("--eval", action="store_true")
    parser.add_argument("--order", type=int, default=ORDER)
    args = parser.parse_args()
    ORDER = args.order
    exclude = held_out_pairs() if args.eval else frozenset()
    pairs = load_pairs(exclude)
    model = train(pairs)
    conn = sqlite3.connect(str(config.SQLITE_PATH))
    words = [w for (w,) in conn.execute(
        "SELECT keyword FROM ngram WHERE gram = 1 AND lang = 0 AND keyword != '<s>' ORDER BY keyword")]
    conn.close()
    out = generate(model, words)
    path = EVAL_OUT_PATH if args.eval else OUT_PATH
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(out, ensure_ascii=False))
    print(f"wrote {path} ({len(out):,} words)")
    if not args.eval:
        stored = set(load_pairs())
        rows = sorted((r, w, p) for w, spellings in out.items()
                      for r, p in spellings if (w, r) not in stored)
        BUNDLE_PATH.write_text("".join(f"{r}\t{w}\t{p}\n" for r, w, p in rows))
        print(f"wrote {BUNDLE_PATH} ({len(rows):,} spellings)")


if __name__ == "__main__":
    main()
