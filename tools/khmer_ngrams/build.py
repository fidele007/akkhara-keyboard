#!/usr/bin/env python3
"""Recount the Khmer n-grams of akkhara.sqlite from plain Khmer text.

    python3 tools/khmer_ngrams/build.py --db build/akkhara.sqlite \\
        --heldout build/khmer-heldout.txt.gz \\
        ~/.cache/akkhara-khmer-corpus/kmwiki-latest-pages-articles.xml.bz2 \\
        ~/.cache/akkhara-khmer-corpus/fineweb2-khm.parquet

Inputs: a Wikipedia XML dump (.xml.bz2), FineWeb-2 parquet files (a `text`
column), or plain text (.txt, .txt.gz). Needs pyarrow for parquet.

The vocabulary is the dictionary already in the database: its Khmer words and
their roman spellings (`other`) stay as they are, only the counts change, so
the segmenter, the BK-trees and the roman spellings keep working as before
and web text can't add junk words. Text is cut as the keyboard cuts it
(KeyboardViewController.currentSentence / isBoundary), and each Khmer run is
split by the keyboard's dictionary segmenter (KhmerSegmenter.segmentPieces,
without its 48-scalar window). A chunk no dictionary word covers breaks the
n-grams around it. Every `--holdout-every`th document isn't counted; its
segmented sentences go to `--heldout` for evaluate.py.

Row conventions the keyboard relies on (lang = 0), kept from the old table:
  - keywords are words joined by one space; "<num>" stands for a number and
    "<oth>" for a non-Khmer word, as context only (never predicted);
  - "<s> <s>" (gram 2) and "<s> <s> <s>" (gram 3) are the sentence count;
    "<s> w" and "<s> <s> w" a word at a sentence start;
  - "<s>" (gram 1) is the commonest word's count, the unigram denominator
    of CorrectionRanker and KhmerAutocorrect (not the total, as for Latin);
  - counts are scaled so the words total TARGET_TOTAL, the old table's
    total, because thresholds compare raw counts (KhmerAutocorrect.minCount).

The shipped table, 2026-10-12: Khmer Wikipedia + FineWeb-2 khm_Khmr (1.6M
documents, 673M words, 1 in 50 held out), built with --max-rows 1000000 and
cut to the top 100k bigrams and trigrams (64 MB database, 46 MB before).
On held-out text (evaluate.py) the next word is first 22.5% of the time
(13.4% before) and in the top 3 33.3% (21.4%); 50k rows give 31.7%, 200k
34.4%, all 1M 36.4%. The roman ranker and auto-correction gains are in
ml/roman2khmer/comparison/compare_ranker.py and compare_khmer_autocorrect.py.
"""
import argparse
import bz2
import gzip
import math
import multiprocessing
import os
import re
import sqlite3
import sys
import unicodedata
import xml.etree.ElementTree as ET
from collections import Counter

KHMER = 0
START, NUM, OTH = "<s>", "<num>", "<oth>"
# The old table's word total (sum of lang 0 unigrams but "<s>").
TARGET_TOTAL = 5_955_611
MAX_WORD_SCALARS = 24            # KhmerSegmenter.maxWordScalars' cap
SENTENCE_ENDERS = set(".?!។៕៘៚\n")
ZWSP = "​"
BATCH = 500                      # documents per worker task


# MARK: - Reading

def wiki_texts(path):
    """Article wikitext from a MediaWiki XML dump, markup stripped."""
    with bz2.open(path, "rb") as f:
        ns = None
        for _, elem in ET.iterparse(f, events=("end",)):
            tag = elem.tag.rsplit("}", 1)[-1]
            if tag == "page":
                if ns == "0":
                    text = elem.find(".//{*}revision/{*}text")
                    if text is not None and text.text:
                        yield strip_wikitext(text.text)
                elem.clear()
            elif tag == "ns":
                ns = elem.text


def strip_wikitext(text):
    """Rough plain text: templates, refs, tables, files and markup removed,
    links kept as their label. Leftovers are mostly ASCII, which becomes
    <oth> or a boundary anyway."""
    text = re.sub(r"<!--.*?-->|<ref[^>]*/>|<ref.*?</ref>", "", text, flags=re.S)
    for _ in range(5):                       # nested templates, innermost first
        text, n = re.subn(r"\{\{[^{}]*\}\}", "", text)
        if not n:
            break
    text = re.sub(r"^\s*[{|!].*$", "", text, flags=re.M)          # table rows
    text = re.sub(r"\[\[[^\[\]|]*:[^\[\]]*\]\]", "", text)          # files, categories
    text = re.sub(r"\[\[(?:[^\[\]|]*\|)?([^\[\]]*)\]\]", r"\1", text)
    text = re.sub(r"\[https?://\S*\s*([^\]]*)\]", r"\1", text)
    text = re.sub(r"<[^>]+>|'{2,}|={2,}", "", text)
    return text


def parquet_texts(path):
    import pyarrow.parquet as pq
    f = pq.ParquetFile(path)
    for i in range(f.metadata.num_row_groups):
        yield from f.read_row_group(i, columns=["text"]).column("text").to_pylist()


def plain_texts(path):
    opener = gzip.open if path.endswith(".gz") else open
    with opener(path, "rt", encoding="utf-8", errors="replace") as f:
        yield from f


def documents(paths):
    for path in paths:
        print(f"reading {path}", file=sys.stderr)
        if path.endswith(".xml.bz2"):
            yield from wiki_texts(path)
        elif path.endswith(".parquet"):
            yield from parquet_texts(path)
        else:
            yield from plain_texts(path)


# MARK: - Segmenting (KhmerSegmenter twin)

class Segmenter:
    def __init__(self, counts):
        self.counts = counts
        self.max_word = min(max(len(w) for w in counts), MAX_WORD_SCALARS)
        self.log_total = math.log(max(sum(counts.values()), 1))
        self.prefixes = {w[:i] for w in counts for i in range(1, len(w) + 1)}
        self.log_prob = {w: math.log(c + 1) - self.log_total for w, c in counts.items()}

    def segments(self, s):
        """KhmerSegmenter.dictionarySegments over the whole of `s`: (text,
        is_unknown) pieces, adjacent unknown scalars merged. Ties break as in
        Swift: more scalars covered, then higher log-probability, then fewer
        segments. Stops extending a candidate once no word has it as prefix."""
        n = len(s)
        covered = [-1] * (n + 1)
        log_sum = [0.0] * (n + 1)
        segs = [0] * (n + 1)
        back = [0] * (n + 1)
        unknown = [False] * (n + 1)
        covered[0] = 0
        unknown_cost = -2 * self.log_total

        def relax(i, j, coverage, lp, unk):
            cov, ls, sg = covered[i] + coverage, log_sum[i] + lp, segs[i] + 1
            if (cov > covered[j] or (cov == covered[j] and ls > log_sum[j])
                    or (cov == covered[j] and ls == log_sum[j] and sg < segs[j])):
                covered[j], log_sum[j], segs[j], back[j], unknown[j] = cov, ls, sg, i, unk

        prefixes, log_prob, max_word = self.prefixes, self.log_prob, self.max_word
        for i in range(n):
            if covered[i] < 0:
                continue
            relax(i, i + 1, 0, unknown_cost, True)
            for length in range(1, min(max_word, n - i) + 1):
                piece = s[i:i + length]
                if piece not in prefixes:
                    break
                lp = log_prob.get(piece)
                if lp is not None:
                    relax(i, i + length, length, lp, False)

        pieces = []
        j = n
        while j > 0:
            pieces.append((s[back[j]:j], unknown[j]))
            j = back[j]
        pieces.reverse()
        out = []
        for text, unk in pieces:
            if unk and out and out[-1][1]:
                out[-1] = (out[-1][0] + text, True)
            else:
                out.append((text, unk))
        return out


# MARK: - Tokenizing

def is_khmer_letter(ch):
    # The Khmer block but its digits (០-៩) and punctuation (។ ៖ ...), which
    # are numbers and boundaries; ៗ (U+17D7) belongs to the word.
    o = ord(ch)
    return 0x1780 <= o <= 0x17D3 or o == 0x17D7 or o == 0x17DC or o == 0x17DD


def is_boundary(ch):
    """KeyboardViewController.isBoundary: whitespace, punctuation, symbols, ZWSP."""
    return ch.isspace() or ch == ZWSP or unicodedata.category(ch)[0] in "PS"


VOWEL_BEFORE_SUBSCRIPT = re.compile("([\u17B6-\u17C5\u17D0])((?:\u17D2[\u1780-\u17A2])+)")
SHIFTER_AFTER_VOWEL = re.compile("([\u17B6-\u17C5])([\u17C9\u17CA])")
RO_FIRST = re.compile("\u17D2\u179A(\u17D2[\u1780-\u1799\u179B-\u17A2])")


def normalize(text):
    """KhmerAutocorrect.normalize: canonical encodings (ស្ត្រ for ស្រ្ត, អ for
    ឣ), vowels typed as two scalars, marks typed in the other order, a
    shifter after its vowel, a vowel typed before its subscript."""
    text = RO_FIRST.sub("\\1\u17D2\u179A", text).replace("\u17A3", "\u17A2").replace("\u17A4", "\u17A2\u17B6")
    text = (text.replace("េី", "ើ").replace("េា", "ោ")
            .replace("ំា", "ាំ").replace("ំុ", "ុំ"))
    text = SHIFTER_AFTER_VOWEL.sub(r"\2\1", text)
    return VOWEL_BEFORE_SUBSCRIPT.sub(r"\2\1", text)


def known_misspellings():
    """KhmerAutocorrect.knownMisspellings, read from the Swift source."""
    src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../AkkharaKit/KhmerAutocorrect.swift"),
               encoding="utf-8").read()
    block = src[src.index("static let knownMisspellings"):]
    block = block[block.index("= [") + 3:]
    return dict(re.findall(r'"([^"]+)": "([^"]+)"', block[:block.index("]")]))


KNOWN_MISSPELLINGS = known_misspellings()


UNK = None   # a chunk no dictionary word covers: breaks the n-grams around it


def sentences(text, segmenter):
    """Token lists, one per sentence: dictionary words, NUM, OTH or UNK."""
    sentence = []
    word = []

    def flush_word():
        if not word:
            return
        piece = "".join(word)
        word.clear()
        # Split into runs of one script: Khmer letters vs anything else.
        for khmer, run in split_script(piece):
            if khmer:
                for text, unk in segmenter.segments(run):
                    # As the keyboard: a known misspelling counts as its standard form.
                    sentence.append(UNK if unk else KNOWN_MISSPELLINGS.get(text, text))
            elif all(c.isdigit() for c in run):
                sentence.append(NUM)
            else:
                sentence.append(OTH)

    for ch in normalize(text):
        if ch in SENTENCE_ENDERS:
            flush_word()
            if sentence:
                yield sentence
                sentence = []
        elif is_boundary(ch):
            flush_word()
        else:
            word.append(ch)
    flush_word()
    if sentence:
        yield sentence


def split_script(piece):
    runs = []
    for ch in piece:
        khmer = is_khmer_letter(ch)
        if runs and runs[-1][0] == khmer:
            runs[-1][1].append(ch)
        else:
            runs.append((khmer, [ch]))
    return [(k, "".join(cs)) for k, cs in runs]


# MARK: - Counting

def count(token_lists):
    """(words, bigrams, trigrams, word total, sentences) of `token_lists`,
    padded with "<s>". NUM/OTH are context only; UNK breaks n-grams."""
    words, bigrams, trigrams = Counter(), Counter(), Counter()
    total = n_sentences = 0
    for tokens in token_lists:
        n_sentences += 1
        padded = [START, START] + tokens
        for i in range(2, len(padded)):
            w = padded[i]
            if w is UNK or w == NUM or w == OTH:
                continue
            words[w] += 1
            total += 1
            a, b = padded[i - 2], padded[i - 1]
            if b is not UNK:
                bigrams[f"{b} {w}"] += 1
                if a is not UNK:
                    trigrams[f"{a} {b} {w}"] += 1
    return words, bigrams, trigrams, total, n_sentences


_segmenter = None


def _init_worker(counts):
    global _segmenter
    # As AkkharaCorrector's segmenter: known misspellings read as words, so
    # they're found whole and counted as their standard form (sentences).
    counts = dict(counts)
    for misspelling, standard in KNOWN_MISSPELLINGS.items():
        counts.setdefault(misspelling, counts.get(standard, 1))
    _segmenter = Segmenter(counts)


def _count_batch(batch):
    """(counts..., held-out lines) for a batch of (index, text, held_out)."""
    counted, held = [], []
    for _, text, held_out in batch:
        for tokens in sentences(text, _segmenter):
            if held_out:
                held.append(" ".join("<unk>" if t is UNK else t for t in tokens))
            else:
                counted.append(tokens)
    return count(counted) + (held,)


def batches(paths, holdout_every, max_docs):
    batch = []
    for index, text in enumerate(documents(paths)):
        if max_docs is not None and index >= max_docs:
            break
        batch.append((index, text, holdout_every and index % holdout_every == holdout_every - 1))
        if len(batch) == BATCH:
            yield batch
            batch = []
    if batch:
        yield batch


def prune(tables, max_entries):
    """Drop the rarest entries until `tables` hold at most half of
    `max_entries` (tools/latin_ngrams/build.py's prune)."""
    floor = 1
    while sum(len(t) for t in tables) > max_entries // 2:
        for table in tables:
            for key in [k for k, c in table.items() if c <= floor]:
                del table[key]
        floor += 1


# MARK: - Rows

def build_rows(vocab, words, total, n_sentences, bigrams, trigrams, max_rows):
    """(keyword, count, gram, other) rows for lang 0, counts scaled to
    TARGET_TOTAL. Every dictionary word keeps a row (count at least 1)."""
    scale = TARGET_TOTAL / total

    def scaled(c):
        return round(c * scale)

    rows = [(w, max(1, scaled(words[w])), 1, other) for w, other in vocab.items()]
    rows.append((START, max(c for _, c, _, _ in rows), 1, ""))
    rows.append((f"{START} {START}", scaled(n_sentences), 2, ""))
    rows.append((f"{START} {START} {START}", scaled(n_sentences), 3, ""))
    rows += [(k, scaled(c), 2, "") for k, c in bigrams.most_common(max_rows)]
    rows += [(k, scaled(c), 3, "") for k, c in trigrams.most_common(max_rows)]
    return [r for r in rows if r[1] >= 1]


def read_vocab(db_path):
    """{word: other} and {word: count} of the database's Khmer dictionary."""
    db = sqlite3.connect(db_path)
    rows = db.execute("SELECT keyword, count, other FROM ngram WHERE lang = ? AND gram = 1 AND keyword != ?",
                      (KHMER, START)).fetchall()
    db.close()
    return {w: o or "" for w, _, o in rows}, {w: c for w, c, _ in rows}


def write_khmer(db_path, rows):
    db = sqlite3.connect(db_path)
    db.execute("DELETE FROM ngram WHERE lang = ?", (KHMER,))
    db.executemany("INSERT INTO ngram (keyword, count, gram, lang, other) VALUES (?, ?, ?, ?, ?)",
                   [(k, c, g, KHMER, o) for k, c, g, o in rows])
    db.commit()
    db.execute("VACUUM")
    db.close()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--db", required=True, help="akkhara.sqlite to update in place (use a copy)")
    parser.add_argument("--max-rows", type=int, default=100_000, help="bigram and trigram rows kept per order")
    parser.add_argument("--holdout-every", type=int, default=50, help="every Nth document is held out (0: none)")
    parser.add_argument("--heldout", help="write held-out segmented sentences here (.txt.gz)")
    parser.add_argument("--max-docs", type=int, default=None, help="stop after this many documents")
    parser.add_argument("--max-entries", type=int, default=40_000_000,
                        help="prune the n-gram tables past this many entries (bounds memory)")
    parser.add_argument("--workers", type=int, default=max(1, multiprocessing.cpu_count() - 1))
    parser.add_argument("corpus", nargs="+")
    args = parser.parse_args(argv)

    vocab, old_counts = read_vocab(args.db)
    words, bigrams, trigrams = Counter(), Counter(), Counter()
    total = n_sentences = 0
    held = gzip.open(args.heldout, "wt", encoding="utf-8") if args.heldout else None
    with multiprocessing.Pool(args.workers, _init_worker, (old_counts,)) as pool:
        for n, (w, b, t, tot, ns, lines) in enumerate(
                pool.imap_unordered(_count_batch, batches(args.corpus, args.holdout_every, args.max_docs)), 1):
            words.update(w)
            bigrams.update(b)
            trigrams.update(t)
            total += tot
            n_sentences += ns
            if held:
                held.writelines(line + "\n" for line in lines)
            if len(bigrams) + len(trigrams) > args.max_entries:
                prune([bigrams, trigrams], args.max_entries)
            if n % 100 == 0:
                print(f"  {n * BATCH:,} documents, {total:,} words, {n_sentences:,} sentences", file=sys.stderr)
    if held:
        held.close()
    if total == 0:
        sys.exit("no Khmer words found")
    rows = build_rows(vocab, words, total, n_sentences, bigrams, trigrams, args.max_rows)
    write_khmer(args.db, rows)
    per_gram = Counter(g for _, _, g, _ in rows)
    seen = sum(1 for w in vocab if words[w])
    print(f"{n_sentences:,} sentences, {total:,} words; {seen:,} of {len(vocab):,} dictionary words seen -> "
          f"{per_gram[1]:,} unigrams, {per_gram[2]:,} bigrams, {per_gram[3]:,} trigrams")


if __name__ == "__main__":
    main()
