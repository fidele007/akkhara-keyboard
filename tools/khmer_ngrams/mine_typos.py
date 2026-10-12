#!/usr/bin/env python3
"""Mine real Khmer typos from the held-out documents of build.py.

    python3 tools/khmer_ngrams/mine_typos.py --db AkkharaKeyboardExtension/akkhara.sqlite \\
        --out build/khmer-real-typos.tsv \\
        ~/.cache/akkhara-khmer-corpus/kmwiki-latest-pages-articles.xml.bz2 \\
        ~/.cache/akkhara-khmer-corpus/fineweb2-khm.parquet

Same inputs, in the same order, as build.py: its held-out documents (every
`--holdout-every`th) are the ones its counts never saw. In them, a chunk the
dictionary segmenter can't read, joined with up to two neighbouring segments,
is taken for a typo of a dictionary word when exactly one word is one typo
away -- a substituted, missing, extra or swapped scalar, marks in the wrong
order (ស្រី្ត for ស្ត្រី, as normalize mends them), or a vowel typed before its
consonant (េខត្ត for ខេត្ត) -- that word is common, and the
misspelling is rare next to it in the same documents (not a variant spelling
or a name). Unique and rare make the label trustworthy; they also leave out
the hard, ambiguous typos, so the share fixed on these is an upper bound.

Output (TSV, one typo per line): typed run, intended run, typed span,
intended word, typo kind, prev_one, prev_two (the n-gram context before the
run, "<s>" at a sentence start). compare_khmer_autocorrect.py --real reads it.
"""
import argparse
import multiprocessing
import os
import random
import sqlite3
import sys
from collections import Counter

from build import (KHMER, SENTENCE_ENDERS, START, Segmenter, batches, is_boundary, is_khmer_letter,
                   normalize, split_script)

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../ml/roman2khmer"))
from comparison.compare_khmer_autocorrect import NEIGHBORS, fold  # noqa: E402

ALPHABET = [chr(c) for c in range(0x1780, 0x17D4)] + ["៝"]
COENG = "្"
DEPENDENT_VOWELS = {chr(c) for c in range(0x17B6, 0x17C6)}
MIN_WORD_COUNT = 50          # KhmerAutocorrect.Thresholds.minCount
MAX_SHARE = 0.02             # misspelling occurrences / word occurrences
MAX_SPAN_SEGMENTS = 3        # KhmerAutocorrect.maxMerged


def base_end(word):
    """The index after the first base consonant and its subscripts."""
    i = 1
    while i + 1 < len(word) and word[i] == COENG:
        i += 2
    return i


def one_typo(span, words):
    """{word: kind} for the dictionary words one typo from `span`."""
    out = {}

    def hit(candidate, kind):
        if candidate in words and candidate != span:
            out.setdefault(candidate, kind)

    # Marks in the wrong order (ប្រឆំាង, ស្រី្ត), which KhmerAutocorrect.normalize mends.
    hit(normalize(span), "mark order")

    for i in range(len(span) + 1):
        for c in ALPHABET:
            hit(span[:i] + c + span[i:], "missing coeng" if c == COENG else "missing")
    for i in range(len(span)):
        hit(span[:i] + span[i + 1:], "extra")
        for c in ALPHABET:
            if c != span[i]:
                hit(span[:i] + c + span[i + 1:],
                    "adjacent key" if c in NEIGHBORS.get(span[i], ()) else "substitution")
        if i + 1 < len(span):
            hit(span[:i] + span[i + 1] + span[i] + span[i + 2:], "swap")
    # A vowel typed before its consonant: put it back after the consonant
    # and its subscripts.
    if span[0] in DEPENDENT_VOWELS and len(span) > 1:
        rest = span[1:]
        k = base_end(rest)
        hit(rest[:k] + span[0] + rest[k:], "vowel before consonant")
    return out


_segmenter = _words = _counts = None


def _init(counts):
    global _segmenter, _words, _counts
    _segmenter = Segmenter(counts)
    _words = set(counts)
    _counts = counts


def runs_of(text):
    """(sentence tokens before the run, run) for every Khmer run of `text`."""
    # Raw text: normalizing would mend the mark-order typos before they're seen.
    for sentence in split_sentences(text):
        before = []
        for piece in split_words(sentence):
            for khmer, run in split_script(piece):
                if khmer:
                    segs = _segmenter.segments(run)
                    yield before[-2:], run, segs
                    before += ["<unk>" if u else t for t, u in segs]
                else:
                    before.append("<num>" if run.isdigit() else "<oth>")


def split_sentences(text):
    start = 0
    for i, ch in enumerate(text):
        if ch in SENTENCE_ENDERS:
            yield text[start:i]
            start = i + 1
    yield text[start:]


def split_words(sentence):
    word = []
    for ch in sentence:
        if is_boundary(ch):
            if word:
                yield "".join(word)
                word = []
        else:
            word.append(ch)
    if word:
        yield "".join(word)


def _mine_batch(batch):
    """(candidates, word occurrences, unknown-span occurrences) of the held-out documents."""
    found, word_occ, span_occ = [], Counter(), Counter()
    for _, text, held_out in batch:
        if not held_out:
            continue
        for before, run, segs in runs_of(text):
            for t, u in segs:
                if not u:
                    word_occ[t] += 1
            ends = []
            pos = 0
            for t, _ in segs:
                pos += len(t)
                ends.append(pos)
            for u, (_, unknown) in enumerate(segs):
                if not unknown:
                    continue
                hits = {}
                for a in range(max(0, u - MAX_SPAN_SEGMENTS + 1), u + 1):
                    for b in range(u, min(len(segs), a + MAX_SPAN_SEGMENTS)):
                        start, end = ends[a] - len(segs[a][0]), ends[b]
                        span = run[start:end]
                        if fold(span) in _folded:
                            continue
                        spans = [(start, span)]
                        # The vowel may sit at the end of the segment before.
                        if start > 0 and run[start - 1] in DEPENDENT_VOWELS:
                            spans.append((start - 1, run[start - 1:end]))
                        for s, text_span in spans:
                            for word, kind in one_typo(text_span, _words).items():
                                if s < start and kind != "vowel before consonant":
                                    continue
                                hits.setdefault(word, (s, end, text_span, kind))
                if len(hits) != 1:
                    continue
                word, (s, e, span, kind) = next(iter(hits.items()))
                if _counts.get(word, 0) < MIN_WORD_COUNT:
                    continue
                span_occ[span] += 1
                prev = ([START, START] + before)[-2:]
                found.append((run, run[:s] + word + run[e:], span, word, kind, prev[0], prev[1]))
    return found, word_occ, span_occ


_folded = set()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--db", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--holdout-every", type=int, default=50)
    parser.add_argument("--workers", type=int, default=max(1, multiprocessing.cpu_count() - 1))
    parser.add_argument("--sample", type=int, default=40, help="print this many mined typos to check by eye")
    parser.add_argument("corpus", nargs="+")
    args = parser.parse_args()

    db = sqlite3.connect(args.db)
    counts = dict(db.execute("SELECT keyword, count FROM ngram WHERE lang = ? AND gram = 1 AND keyword != ?",
                             (KHMER, START)))
    db.close()
    global _folded
    _folded = {fold(w) for w in counts}
    found, word_occ, span_occ = [], Counter(), Counter()
    with multiprocessing.Pool(args.workers, _init_folded, (counts, _folded)) as pool:
        for f, w, s in pool.imap_unordered(_mine_batch, batches(args.corpus, args.holdout_every, None)):
            found += f
            word_occ.update(w)
            span_occ.update(s)
    kept = [r for r in found if span_occ[r[2]] <= MAX_SHARE * max(word_occ[r[3]], 1)]
    with open(args.out, "w", encoding="utf-8") as f:
        f.writelines("\t".join(r) + "\n" for r in kept)
    kinds = Counter(r[4] for r in kept)
    print(f"{len(found):,} candidates, {len(kept):,} kept after the rarity check -> {args.out}")
    for kind, n in kinds.most_common():
        print(f"  {kind:<24} {n:>7,}  {100 * n / len(kept):5.1f}%")
    for r in random.Random(1).sample(kept, min(args.sample, len(kept))):
        print(f"  {r[2]} -> {r[3]}  ({r[4]})")


def _init_folded(counts, folded):
    global _folded
    _init(counts)
    _folded = folded


if __name__ == "__main__":
    main()
