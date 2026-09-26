"""Offline gate for Khmer auto-correction (AkkharaKit/KhmerAutocorrect.swift).

Mirrors the keyboard's decision exactly: the dictionary DP segmenter
(KhmerSegmenter.dictionarySegments), the keyboard-aware distance
(Levenshtein.swift, whose neighbour table is parsed from the Swift source so
the two can't drift) and KhmerAutocorrect.decide. Runs are glued trigrams from
akkhara.sqlite (prev_one + prev_two + word, no spaces, as Khmer is typed),
sampled in proportion to their count. Three conditions:

  clean    -- the word typed correctly                 -> must stay unchanged
  heldout  -- a rare word (count <= 20) removed from    -> must stay unchanged
              the lexicon, typed correctly (a name / new word the keyboard
              doesn't know)
  typo     -- the word with one Khmer typo (adjacent    -> fixed / wrong / left
              key, dropped/extra/swapped scalar, dropped coeng, split vowel);
              typos that form another dictionary word are real-word errors,
              out of scope, and skipped

Ship gate ("very cautious"): clean changed <= 0.1%, heldout changed <= 2%,
typo wrong <= 1%; maximise typo fixed. `--tune` grid-searches the thresholds
on a dev sample and reports the best setting that passes on a test sample.

Results, 2026-09-26. `--tune --n 2000` picked margin 10 / min_count 20 with
0.7x headroom on dev, but it only just passed on test (heldout 1.90%). The
shipped setting is stricter, checked on 6000 fresh samples (seed 3, then 2):

                                   clean   heldout  typo fixed  typo wrong
  margin 10, min_count 20          0.00%    1.63%     36.2%       0.81%
  margin 20, min_count 50 (ships)  0.00%    1.10%     33.8%       0.60%
  margin 50, min_count 50          0.00%    0.77%     28.1%       0.56%

About a third of one-typo words are fixed. Most of the rest are left as
typed and still offered in the bar: typos that split into known words,
ambiguous ones, and ones next to a frequent word.

Usage: python -m comparison.compare_khmer_autocorrect [--tune] [--n N]
       (needs `pip install rapidfuzz`)
"""

import argparse
import itertools
import json
import math
import random
import re
import sqlite3
import sys
from pathlib import Path

from rapidfuzz import process
from rapidfuzz.distance import Levenshtein as PlainLevenshtein

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import config

REPO = config.ROOT.parent.parent
LEVENSHTEIN_SWIFT = REPO / "AkkharaKit" / "Levenshtein.swift"
if not LEVENSHTEIN_SWIFT.exists():
    LEVENSHTEIN_SWIFT = REPO / "AkkharaKeyboardExtension" / "Levenshtein.swift"

KHMER = 0
WINDOW_SCALARS = 48      # KhmerSegmenter.windowScalars
MAX_MERGED = 3           # KhmerAutocorrect: a span joins at most 3 trailing segments
UNKNOWN_WITHIN = 2       # ... and one of the last 2 must be unknown
SEARCH_TOLERANCE = 2     # KhmerAutocorrect.searchTolerance

# Shipped thresholds (KhmerAutocorrect.Thresholds.shipped); --tune explores.
SHIPPED = dict(min_scalars=2, min_count=50, margin=20.0, d2_min_scalars=99,
               edit_penalty=0.1, ill_margin=10.0)


# MARK: - Mirrors of the Swift code

def load_neighbors():
    text = LEVENSHTEIN_SWIFT.read_text(encoding="utf-8")
    body = text[text.index("build(["):text.index("])")]
    neighbors = {}
    for key, chars in re.findall(r'\("(.)", "([^"]*)"\)', body):
        neighbors.setdefault(key, set()).update(chars)
    for key, chars in list(neighbors.items()):
        for other in chars:
            neighbors.setdefault(other, set()).add(key)
    return neighbors


NEIGHBORS = load_neighbors()


def keyboard_distance(a, b):
    """Levenshtein.distance: adjacent-key substitution 1, other 2, indel 1."""
    if a == b:
        return 0
    if not a:
        return len(b)
    if not b:
        return len(a)
    cost = list(range(len(a) + 1))
    for i in range(1, len(b) + 1):
        new = [i] + [0] * len(a)
        for j in range(1, len(a) + 1):
            ca, cb = a[j - 1], b[i - 1]
            sub = 0 if ca == cb else (1 if cb in NEIGHBORS.get(ca, ()) else 2)
            new[j] = min(cost[j] + 1, new[j - 1] + 1, cost[j - 1] + sub)
        cost = new
    return cost[len(a)]


def normalize(text):
    """KhmerAutocorrect.normalize: vowel-order typos typed as two scalars."""
    return text.replace("េី", "ើ").replace("េា", "ោ")


# One orthographic syllable: a base (consonant or independent vowel), up to
# two subscripts, a register shifter / robat, one dependent vowel, then
# signs; ៗ and trailing punctuation are allowed. 98% of dictionary words
# match; a third of typos don't, and those can't be a word we don't know.
SYLLABLE = (r"[\u1780-\u17B3](?:\u17D2[\u1780-\u17B3]){0,2}[\u17C9\u17CA\u17CC]?"
            r"[\u17B6-\u17C5]?[\u17C6-\u17D1\u17DD]*")
WELL_FORMED = re.compile(f"(?:{SYLLABLE})+[\u17D7]*")


def is_well_formed(text):
    """KhmerAutocorrect.isWellFormed."""
    return WELL_FORMED.fullmatch(text) is not None


def splits_subscript(run, span):
    """KhmerAutocorrect.splitsSubscript: the span would cut a consonant from
    its subscript (ល|្មុត must not become ល|មុត)."""
    before = run[:len(run) - len(span)]
    return span.startswith("\u17D2") or before.endswith("\u17D2")


def syllable_start(run, index):
    """KhmerAutocorrect.syllableStart: the start of the syllable containing
    run[index] (back to a base character that isn't a subscript)."""
    while index > 0 and not ("\u1780" <= run[index] <= "\u17B3" and run[index - 1] != "\u17D2"):
        index -= 1
    return index


def fold(text):
    """KhmerAutocorrect.fold: spelling variants that are both correct."""
    return normalize(text).replace("្ដ", "្ត")


class Lexicon:
    def __init__(self):
        conn = sqlite3.connect(str(config.SQLITE_PATH))
        rows = conn.execute("SELECT keyword, count, gram FROM ngram WHERE lang = ?", (KHMER,))
        self.grams = {1: {}, 2: {}, 3: {}}
        for keyword, count, gram in rows:
            self.grams[gram][keyword] = count
        conn.close()
        self.counts = {w: c for w, c in self.grams[1].items() if w != "<s>"}
        self.words = list(self.counts)
        self.max_word = min(max(len(w) for w in self.words), 24)
        self.log_total = math.log(max(sum(self.counts.values()), 1))
        self.folded = {}
        for w in self.words:
            self.folded.setdefault(fold(w), set()).add(w)

    def count(self, word, exclude):
        return 0 if word == exclude else self.counts.get(word, 0)

    def search(self, query, exclude):
        """BKTree.search(query, tolerance: SEARCH_TOLERANCE). Plain Levenshtein
        never exceeds the keyboard-aware distance, so it's a safe prefilter."""
        hits = process.extract(query, self.words, scorer=PlainLevenshtein.distance,
                               score_cutoff=SEARCH_TOLERANCE, limit=None)
        out = []
        for word, _, _ in hits:
            if word == exclude:
                continue
            d = keyboard_distance(word, query)
            if d <= SEARCH_TOLERANCE:
                out.append((word, d))
        return out

    def is_variant_of_known(self, span, exclude):
        return bool(self.folded.get(fold(span), set()) - {exclude})


def segments(lex, run, exclude):
    """KhmerSegmenter.dictionarySegments: the DP with allowTrailingPrefix
    false, as (text, is_unknown)."""
    truncated = len(run) > WINDOW_SCALARS
    s = run[-WINDOW_SCALARS:]
    n = len(s)
    # (covered, log_sum, segments, back, unknown)
    dp = [(-1, 0.0, 0, 0, False)] * (n + 1)
    dp[0] = (0, 0.0, 0, 0, False)

    def relax(i, j, coverage, log_prob, unknown):
        cov, ls, segs, _, _ = dp[i]
        cand = (cov + coverage, ls + log_prob, segs + 1, i, unknown)
        cur = dp[j]
        if (cand[0] > cur[0] or (cand[0] == cur[0] and cand[1] > cur[1])
                or (cand[0] == cur[0] and cand[1] == cur[1] and cand[2] < cur[2])):
            dp[j] = cand

    for i in range(n):
        if dp[i][0] < 0:
            continue
        relax(i, i + 1, 0, -2 * lex.log_total, True)
        for length in range(1, min(lex.max_word, n - i) + 1):
            c = lex.count(s[i:i + length], exclude)
            if c:
                relax(i, i + length, length, math.log(c + 1) - lex.log_total, False)

    pieces = []
    index = n
    while index > 0:
        _, _, _, back, unknown = dp[index]
        pieces.append((s[back:index], unknown))
        index = back
    pieces.reverse()
    out = []
    for text, unknown in pieces:
        if unknown and out and out[-1][1]:
            out[-1] = (out[-1][0] + text, True)
        else:
            out.append((text, unknown))
    if truncated and len(out) > 1:
        out.pop(0)
    return out


def context_probability(lex, word, prev_one, prev_two):
    """KhmerAutocorrect.contextProbability: stupid-backoff P(word | context)
    (trigram, then 0.4 x bigram, then 0.16 x unigram)."""
    tri = lex.grams[3].get(f"{prev_one} {prev_two} {word}")
    pair = lex.grams[2].get(f"{prev_one} {prev_two}")
    if tri and pair:
        return tri / pair
    bi = lex.grams[2].get(f"{prev_two} {word}")
    single = lex.grams[1].get(prev_two)
    if bi and single:
        return 0.4 * bi / single
    return 0.16 * lex.counts.get(word, 0) / lex.grams[1]["<s>"]


def candidates(lex, run, prev_one, prev_two, exclude=None):
    """KhmerAutocorrect.candidates: None when the run's tail is fine,
    else (ill_formed, [(span, word, distance, count, context_probability)]).
    Well-formedness is judged on the whole tail the spans are drawn from:
    a chunk alone (a dangling ិ) can be ill-formed inside a fine word."""
    segs = segments(lex, run, exclude)
    # A typo inside a word often leaves a known fragment after the unknown
    # chunk (ម|នា for មាន), so the unknown chunk may sit one segment back.
    tail = segs[-UNKNOWN_WITHIN:]
    if not any(unknown for _, unknown in tail):
        return None
    first_unknown = len(segs) - len(tail) + next(i for i, (_, u) in enumerate(tail) if u)
    context = [prev_one, prev_two] + [t for t, _ in segs]
    out = []
    span = ""
    for k in range(1, min(MAX_MERGED, len(segs)) + 1):
        span = segs[-k][0] + span
        if len(span) > lex.max_word + 1:
            break
        if len(segs) - k > first_unknown:
            continue   # the span must cover the unknown chunk
        if lex.is_variant_of_known(span, exclude):
            return None
        if splits_subscript(run, span):
            continue
        before = context[:len(context) - k]
        p1, p2 = before[-2], before[-1]
        for word, d in lex.search(normalize(span), exclude):
            out.append((span, word, d, lex.count(word, exclude), context_probability(lex, word, p1, p2)))
    tail_len = sum(len(t) for t, _ in segs[-MAX_MERGED:])
    tail_text = run[syllable_start(run, len(run) - tail_len):]
    return not is_well_formed(tail_text), out


def decide(cands, min_scalars, min_count, margin, d2_min_scalars, edit_penalty, ill_margin):
    """KhmerAutocorrect.decide: (span, word) or None. A candidate scores
    P(word | context) x edit_penalty^distance (a noisy channel). A span that
    isn't well-formed Khmer can't be an unknown word, so it needs only
    `ill_margin` and may be two edits away."""
    if not cands:
        return None
    ill, cands = cands
    if not cands:
        return None
    best = {}
    for span, word, d, count, ctx in cands:
        s = ctx * edit_penalty ** d
        if word not in best or s > best[word][0]:
            best[word] = (s, span, d, count)
    ranked = sorted(best.items(), key=lambda kv: -kv[1][0])
    word, (s, span, d, count) = ranked[0]
    # Truncating the span is how an unknown compound (តិណ|ជាតិ), a
    # reduplication (នៅៗ) or the next word's first letters look, not a typo.
    if span.startswith(word) or span.endswith(word):
        return None
    if count < min_count or len(span) < min_scalars:
        return None
    if d > 1 and not ill and len(span) < d2_min_scalars:
        return None
    if len(ranked) > 1 and s < (ill_margin if ill else margin) * ranked[1][1][0]:
        return None
    return span, word


# MARK: - Test data

COENG = "្"
VOWEL_SPLITS = {"ោ": "េា", "ើ": "េី"}


def khmer_typo(word, rng):
    ops = ["sub", "del", "ins", "swap"]
    if COENG in word:
        ops.append("coeng")
    if any(v in word for v in VOWEL_SPLITS):
        ops.append("vowel")
    op = rng.choice(ops)
    i = rng.randrange(len(word))
    if op == "sub":
        near = sorted(NEIGHBORS.get(word[i], ()))
        return word[:i] + rng.choice(near) + word[i + 1:] if near else word
    if op == "del":
        return word[:i] + word[i + 1:]
    if op == "ins":
        near = sorted(NEIGHBORS.get(word[i], ()))
        return word[:i] + rng.choice(near) + word[i:] if near else word
    if op == "swap":
        if len(word) < 2:
            return word
        i = min(i, len(word) - 2)
        return word[:i] + word[i + 1] + word[i] + word[i + 2:]
    if op == "coeng":
        at = [j for j, ch in enumerate(word) if ch == COENG]
        j = rng.choice(at)
        return word[:j] + word[j + 1:]
    vowel = rng.choice([v for v in VOWEL_SPLITS if v in word])
    return word.replace(vowel, VOWEL_SPLITS[vowel], 1)


def is_word(token):
    return not token.startswith("<")


def build_samples(lex, n, seed):
    """[(condition, run, intended_text, prev_one, prev_two, exclude)]."""
    rng = random.Random(seed)
    tris = [(k.split(" "), c) for k, c in lex.grams[3].items()]
    tris = [(p, c) for p, c in tris if len(p) == 3 and is_word(p[2]) and p[2] in lex.counts]
    picks = rng.choices(tris, weights=[c for _, c in tris], k=n)
    rare = [w for w, c in lex.counts.items() if c <= 20 and len(w) >= 2]
    samples = []
    for (p1, p2, word), _ in picks:
        glued = "".join(p for p in (p1, p2) if is_word(p))
        # Context outside the run: the n-gram tokens for what precedes it.
        o1, o2 = ("<s>", "<s>")
        samples.append(("clean", glued + word, glued + word, o1, o2, None))
        noisy = khmer_typo(word, rng)
        if noisy != word and noisy not in lex.counts and fold(noisy) not in lex.folded:
            samples.append(("typo", glued + noisy, glued + word, o1, o2, None))
        held = rng.choice(rare)
        samples.append(("heldout", glued + held, glued + held, o1, o2, held))
    return samples


def precompute(lex, samples):
    return [(cond, run, intended, candidates(lex, run, o1, o2, exclude))
            for cond, run, intended, o1, o2, exclude in samples]


def evaluate(pre, params):
    stats = {c: {"n": 0, "changed": 0, "fixed": 0, "wrong": 0} for c in ("clean", "heldout", "typo")}
    for cond, run, intended, cands in pre:
        s = stats[cond]
        s["n"] += 1
        result = decide(cands, **params)
        if result is None:
            continue
        span, word = result
        text = run[:len(run) - len(span)] + word
        s["changed"] += 1
        if fold(text) == fold(intended):
            s["fixed"] += 1
        else:
            s["wrong"] += 1
    return stats


def pct(a, b):
    return 100.0 * a / b if b else 0.0


def passes(stats, slack=1.0):
    """The ship gate; tuning uses slack 0.7 so the pick has headroom."""
    return (pct(stats["clean"]["changed"], stats["clean"]["n"]) <= 0.1 * slack
            and pct(stats["heldout"]["changed"], stats["heldout"]["n"]) <= 2.0 * slack
            and pct(stats["typo"]["wrong"], stats["typo"]["n"]) <= 1.0 * slack)


def report(label, stats):
    c, h, t = stats["clean"], stats["heldout"], stats["typo"]
    print(f"{label}: clean changed {pct(c['changed'], c['n']):.2f}% (n={c['n']}) | "
          f"heldout changed {pct(h['changed'], h['n']):.2f}% (n={h['n']}) | "
          f"typo fixed {pct(t['fixed'], t['n']):.1f}% wrong {pct(t['wrong'], t['n']):.2f}% "
          f"(n={t['n']}) | gate {'PASS' if passes(stats) else 'FAIL'}")


PARITY_FIXTURE = REPO / "AkkharaKeyboardTests" / "KhmerAutocorrectParity.json"


def export_parity(lex, n=400, seed=7):
    """Cases the Swift decision must reproduce on the real dictionary: runs
    whose tail needs a decision, with this script's segmentation and answer.
    Held-out rows are skipped (the Swift test can't remove a word)."""
    cases = []
    for cond, run, _, o1, o2, exclude in build_samples(lex, n, seed):
        if exclude is not None:
            continue
        cands = candidates(lex, run, o1, o2)
        if cands is None:
            continue
        result = decide(cands, **SHIPPED)
        cases.append({"run": run, "prevOne": o1, "prevTwo": o2,
                      "segments": [[t, u] for t, u in segments(lex, run, None)],
                      "span": result[0] if result else None,
                      "correction": result[1] if result else None})
    PARITY_FIXTURE.write_text(json.dumps(cases, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    fixed = sum(c["correction"] is not None for c in cases)
    print(f"wrote {len(cases)} cases ({fixed} corrected) to {PARITY_FIXTURE}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--n", type=int, default=3000)
    parser.add_argument("--tune", action="store_true")
    parser.add_argument("--export-parity", action="store_true",
                        help=f"write {PARITY_FIXTURE.relative_to(REPO)} for KhmerAutocorrectTests")
    args = parser.parse_args()

    lex = Lexicon()
    if args.export_parity:
        export_parity(lex)
        return
    test = precompute(lex, build_samples(lex, args.n, seed=2))
    if not args.tune:
        report(f"shipped {SHIPPED}", evaluate(test, SHIPPED))
        return

    dev = precompute(lex, build_samples(lex, args.n, seed=1))
    grid = dict(min_scalars=[2, 3, 4], min_count=[1, 5, 20, 50],
                margin=[3.0, 5.0, 10.0, 20.0, 50.0], d2_min_scalars=[3, 4, 6, 99],
                edit_penalty=[0.01, 0.03, 0.1, 0.3], ill_margin=[2.0, 3.0, 5.0, 10.0, 30.0])
    best = None
    for values in itertools.product(*grid.values()):
        params = dict(zip(grid, values))
        stats = evaluate(dev, params)
        if not passes(stats, slack=0.7):
            continue
        fixed = stats["typo"]["fixed"]
        if best is None or fixed > best[0]:
            best = (fixed, params)
    if best is None:
        print("No setting passes the gate on dev.")
        return
    report(f"dev  {best[1]}", evaluate(dev, best[1]))
    report(f"test {best[1]}", evaluate(test, best[1]))
    report(f"test shipped {SHIPPED}", evaluate(test, SHIPPED))


if __name__ == "__main__":
    main()
