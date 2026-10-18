#!/usr/bin/env python3
"""Segmented Khmer training text for a word LSTM (tools/neural_lm/train.py).

    .venv/bin/python tools/khmer_lm/prep.py [stride=30] \\
        ~/.cache/akkhara-khmer-corpus/kmwiki-latest-pages-articles.xml.bz2 \\
        ~/.cache/akkhara-khmer-corpus/fineweb2-khm.parquet

Reads the corpus in tools/khmer_ngrams/build.py's document order and skips
its held-out documents (every 50th), so build/khmer-heldout.txt.gz stays
unseen; of the rest, keeps every `stride`th. Writes
$NEURAL_LM_DIR/data/{train,valid}.txt (default build/khmer_lm) in
neural_lm's "source<TAB>tokens" format, segmented as the keyboard segments.
"""
import multiprocessing
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../khmer_ngrams"))
import build

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../..")
OUT = os.environ.get("NEURAL_LM_DIR", os.path.join(ROOT, "build/khmer_lm"))
HOLDOUT_EVERY = 50
VALID_EVERY = 100        # of the kept documents


def _segment(batch):
    return [(valid, [" ".join("<unk>" if t is build.UNK else t for t in tokens)
                     for tokens in build.sentences(text, build._segmenter)])
            for valid, text in batch]


def kept(paths, stride):
    batch, n = [], 0
    for index, text in enumerate(build.documents(paths)):
        if index % HOLDOUT_EVERY == HOLDOUT_EVERY - 1 or index % stride:
            continue
        batch.append((n % VALID_EVERY == 0, text))
        n += 1
        if len(batch) == build.BATCH:
            yield batch
            batch = []
    if batch:
        yield batch


def main():
    args = [a for a in sys.argv[1:] if "=" not in a]
    opts = dict(a.split("=") for a in sys.argv[1:] if "=" in a)
    stride = int(opts.get("stride", 30))
    _, counts = build.read_vocab(os.path.join(ROOT, "AkkharaKeyboardExtension/akkhara.sqlite"))
    os.makedirs(f"{OUT}/data", exist_ok=True)
    train = open(f"{OUT}/data/train.txt", "w", encoding="utf-8")
    valid = open(f"{OUT}/data/valid.txt", "w", encoding="utf-8")
    words = 0
    with multiprocessing.Pool(max(1, multiprocessing.cpu_count() - 1), build._init_worker, (counts,)) as pool:
        for n, docs in enumerate(pool.imap(_segment, kept(args, stride)), 1):
            for is_valid, lines in docs:
                out = valid if is_valid else train
                for line in lines:
                    # A sentence of nothing but numbers, foreign words or unknown chunks teaches nothing.
                    if any(t not in ("<num>", "<oth>", "<unk>") for t in line.split(" ")):
                        out.write(f"km\t{line}\n")
                        words += line.count(" ") + 1
            if n % 20 == 0:
                print(f"  {n * build.BATCH:,} documents, {words:,} words", file=sys.stderr, flush=True)
    train.close()
    valid.close()
    print(f"{words:,} words", file=sys.stderr)


if __name__ == "__main__":
    main()
