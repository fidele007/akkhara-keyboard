#!/usr/bin/env python3
"""Rebuild one Latin language's n-grams of akkhara.sqlite from plain text.

    python3 tools/latin_ngrams/build.py --db AkkharaKeyboardExtension/akkhara.sqlite \
        [--lang fr] build/corpus/*.txt.gz

Input files hold raw text in that language (.txt, .txt.gz or .txt.bz2), any
number of sentences per line. Two passes: the first counts words and picks the
vocabulary, the second counts bigrams and trigrams made only of vocabulary
words. Only that language's rows are replaced (English lang = 1, French
lang = 2); Khmer (lang = 0) and the other languages are never touched.

Row conventions the keyboard relies on (AkkharaKit/CorrectionRanker.swift):
  - keywords are lowercase, words joined by one space, "<num>" for numbers;
  - `other` holds a word's usual capitalisation when it isn't lowercase (I, TV);
  - "<s>" (gram 1) is the total word count, the unigram denominator;
  - "<s> <s>" (gram 2) and "<s> <s> <s>" (gram 3) are the sentence count, the
    denominator for "<s> w" and "<s> <s> w" (a word at a sentence start);
  - counts are scaled so the total is TARGET_TOTAL, because
    TypingRules.contextLanguage compares raw counts with 100 and 2000, the
    same thresholds for every language.
"""
import argparse
import bz2
import gzip
import os
import sqlite3
import subprocess
import sys
import unicodedata
from collections import Counter

from text_tokens import NUM, sentences

LANGS = {"en": 1, "fr": 2}
START = "<s>"
# The old news corpus's total; keeps contextLanguage's thresholds meaning the same.
TARGET_TOTAL = 5_600_000


def read_lines(paths):
    for path in paths:
        opener = gzip.open if path.endswith(".gz") else bz2.open if path.endswith(".bz2") else open
        with opener(path, "rt", encoding="utf-8", errors="replace") as f:
            yield from f


def corpus_sentences(paths, max_sentences=None, sample_every=1, lang="en"):
    """The sentences of every `sample_every`-th line of `paths`, up to `max_sentences`.

    Sampling lines across the whole corpus, rather than stopping at its head,
    keeps a capped build representative: subtitle dumps are ordered by film.
    """
    n = 0
    for index, line in enumerate(read_lines(paths)):
        if index % sample_every:
            continue
        for tokens in sentences(line, lang):
            yield tokens
            n += 1
            if max_sentences is not None and n >= max_sentences:
                return
            if n % 1_000_000 == 0:
                print(f"  {n:,} sentences", file=sys.stderr)


def count_words(sentence_iter):
    """Pass 1: (word counts, capitalisation counts, total words, sentences).

    Capitalisation is only counted away from a sentence's first word, where
    every word is capitalised whatever it usually looks like.
    """
    words, forms = Counter(), {}
    total = sentence_count = 0
    for tokens in sentence_iter:
        sentence_count += 1
        for i, token in enumerate(tokens):
            lower = token if token == NUM else token.lower()
            words[lower] += 1
            total += 1
            if i > 0 and token != NUM:
                forms.setdefault(lower, Counter())[token] += 1
    return words, forms, total, sentence_count


def fold(word):
    """LatinText.fold: without accents."""
    return "".join(c for c in unicodedata.normalize("NFD", word) if not unicodedata.combining(c))


# Subtitles misplace accents (ètait, dejà, desolé, yöu). A spelling under this
# share of its commonest accent variant is taken for a typo and left out; real
# pairs sit well above it (là 13% of la, dû 10% of du, dès 2.3% of des).
ACCENT_VARIANT_MIN_SHARE = 0.02

# The only one-letter words each language has — French counts h, which it
# writes times and speeds with (20 h 30, km/h). The rest of the alphabet turns
# up in subtitle rips as initials and stray marks (l 842, b 339 in English,
# where L.A. and F.B.I. are spelled out a letter at a time).
ONE_LETTER_WORDS = {"en": {"a", "i"}, "fr": {"a", "y", "à", "h"}}

# Scanned subtitles confuse capital I with lowercase l, which survives as a
# whole family of elisions no such language has: English l'm, l'll, l've for
# I'm, I'll, I've; French i'ai, i'eau, i'heure for l'ai, l'eau, l'heure.
OCR_ELISION = {"en": "l'", "fr": "i'"}


def is_junk(word, lang):
    """Whether `word` is noise of the corpus rather than a word of `lang`.

    Letters of another script inside a Latin word (yοu with a Greek omicron,
    ãªtre from mis-decoded UTF-8) never come from a keyboard, so they can only
    lose the real word a slot or a correction.
    """
    if any(not c.isascii() and not unicodedata.name(c, "").startswith("LATIN") for c in word):
        return True
    if len(word) == 1 and word not in ONE_LETTER_WORDS[lang]:
        return True
    return word.startswith(OCR_ELISION[lang])


def drop_junk(words, lang):
    """Remove every `is_junk` spelling from `words`."""
    for word in [w for w in words if is_junk(w, lang)]:
        del words[word]


def drop_rare_accent_variants(words):
    """Remove from `words` each spelling far rarer than an accent variant of it."""
    top = {}
    for word, count in words.items():
        key = fold(word)
        top[key] = max(top.get(key, 0), count)
    for word in [w for w, c in words.items() if c < ACCENT_VARIANT_MIN_SHARE * top[fold(w)]]:
        del words[word]


def usual_form(lower, form_counts):
    """The capitalisation to store in `other`, or "" when lowercase is usual."""
    if lower == "i":
        return "I"
    if not form_counts:
        return ""
    form, n = form_counts.most_common(1)[0]
    return form if form != lower and n * 2 >= sum(form_counts.values()) else ""


def count_ngrams(sentence_iter, vocab, never_predict=frozenset(), max_entries=20_000_000):
    """Pass 2: bigram and trigram counts over `vocab`, padded with "<s>".

    An n-gram with a word outside the vocabulary is skipped, as is one that
    predicts a number or a `never_predict` word (it may still be context). When the tables pass `max_entries`, `prune` drops the
    rarest to bound memory.
    """
    known = vocab | {START, NUM}
    bigrams, trigrams = Counter(), Counter()
    for tokens in sentence_iter:
        padded = [START, START] + [t if t == NUM else t.lower() for t in tokens]
        for i in range(2, len(padded)):
            w = padded[i]
            if w == NUM or w not in known or w in never_predict:
                continue
            a, b = padded[i - 2], padded[i - 1]
            if b in known:
                bigrams[f"{b} {w}"] += 1
                if a in known:
                    trigrams[f"{a} {b} {w}"] += 1
        if len(bigrams) + len(trigrams) > max_entries:
            prune([bigrams, trigrams], max_entries)
    return bigrams, trigrams


def prune(tables, max_entries):
    """Drop the rarest entries until `tables` hold at most half of `max_entries`.

    Seen-once entries go first, then seen-twice, and so on. Halving (not just
    getting under the cap) keeps prunes rare: each one scans every entry.
    Kept counts are slight undercounts of n-grams that were dropped and seen
    again, which only matters far below the top rows the build keeps.
    """
    floor = 1
    while sum(len(t) for t in tables) > max_entries // 2:
        for table in tables:
            for key in [k for k, c in table.items() if c <= floor]:
                del table[key]
        floor += 1


def select_vocab(words, max_words, checked_beyond=None, accepts=None):
    """The `max_words` commonest words, commonest first. Past the first
    `checked_beyond`, only words `accepts` (the system spell checker) takes:
    rare corpus forms are as often typos and run-together words (thr,
    thisis) as real words, and a typo in the dictionary is never corrected."""
    ranked = [w for w, _ in words.most_common() if w != NUM]
    if checked_beyond is None or accepts is None:
        return ranked[:max_words]
    head = ranked[:checked_beyond]
    tail = ranked[checked_beyond:checked_beyond + 3 * (max_words - len(head))]
    ok = accepts(tail)
    return head + [w for w in tail if ok[w]][:max_words - len(head)]


def spell_checker(lang):
    """accepts(words) -> {word: bool}, from macOS's spell checker (spellcheck.swift)."""
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "spellcheck.swift")

    def accepts(words):
        out = subprocess.run(["swift", script, lang], input="\n".join(words) + "\n",
                             capture_output=True, text=True, check=True).stdout.splitlines()
        return dict(zip(words, (line == "1" for line in out)))
    return accepts


def build_rows(vocab, words, forms, total, sentence_count, bigrams, trigrams, max_rows):
    """(keyword, count, gram, other) rows, counts scaled to TARGET_TOTAL;
    `vocab` the words to keep, commonest first."""
    scale = TARGET_TOTAL / total

    def scaled(c):
        return round(c * scale)

    rows = [(START, scaled(total), 1, ""),
            (f"{START} {START}", scaled(sentence_count), 2, ""),
            (f"{START} {START} {START}", scaled(sentence_count), 3, "")]
    rows += [(w, scaled(words[w]), 1, usual_form(w, forms.get(w))) for w in vocab]
    rows += [(k, scaled(c), 2, "") for k, c in bigrams.most_common(max_rows)]
    rows += [(k, scaled(c), 3, "") for k, c in trigrams.most_common(max_rows)]
    return [r for r in rows if r[1] >= 1]


def write_language(db_path, rows, lang=LANGS["en"]):
    """Replace every `lang` row of `db_path` with `rows`; other languages stay."""
    db = sqlite3.connect(db_path)
    db.execute("DELETE FROM ngram WHERE lang = ?", (lang,))
    db.executemany("INSERT INTO ngram (keyword, count, gram, lang, other) VALUES (?, ?, ?, ?, ?)",
                   [(k, c, g, lang, o) for k, c, g, o in rows])
    db.commit()
    db.execute("VACUUM")
    db.close()


def read_word_list(path):
    """Lowercase single words from `path`, ignoring blank lines and phrases."""
    if path is None:
        return set()
    with open(path, encoding="utf-8") as f:
        return {w for w in (line.strip().lower() for line in f) if w and " " not in w}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--db", required=True, help="akkhara.sqlite to update in place")
    parser.add_argument("--lang", choices=sorted(LANGS), default="en", help="language of the corpus")
    parser.add_argument("--max-rows", type=int, default=30_000,
                        help="bigram and trigram rows kept per order (disk only: the keyboard queries them)")
    parser.add_argument("--max-words", type=int, default=None,
                        help="words kept (default --max-rows); the keyboard holds them all in memory")
    parser.add_argument("--checked-beyond", type=int, default=None,
                        help="keep words ranked past this only if the system spell checker accepts them")
    parser.add_argument("--max-sentences", type=int, default=None,
                        help="stop after this many sentences (per pass)")
    parser.add_argument("--sample-every", type=int, default=1,
                        help="read only every Nth line, to spread --max-sentences over the whole corpus")
    parser.add_argument("--never-predict",
                        help="file of words (one per line), e.g. profanity, that stay in the dictionary "
                             "but are never offered as the next word")
    parser.add_argument("--brands", help="brands.tsv to merge into the English unigrams after the build")
    parser.add_argument("corpus", nargs="+")
    args = parser.parse_args(argv)

    print("pass 1: words", file=sys.stderr)
    read = lambda: corpus_sentences(args.corpus, args.max_sentences, args.sample_every, args.lang)
    words, forms, total, sentence_count = count_words(read())
    if total == 0:
        sys.exit("no words found in the corpus")
    drop_junk(words, args.lang)
    drop_rare_accent_variants(words)
    ordered = select_vocab(words, args.max_words or args.max_rows, args.checked_beyond,
                           spell_checker(args.lang) if args.checked_beyond is not None else None)
    print("pass 2: bigrams and trigrams", file=sys.stderr)
    bigrams, trigrams = count_ngrams(read(), set(ordered),
                                     read_word_list(args.never_predict))
    rows = build_rows(ordered, words, forms, total, sentence_count, bigrams, trigrams, args.max_rows)
    write_language(args.db, rows, LANGS[args.lang])
    if args.brands and args.lang == "en":
        from merge_brands import merge
        merge(args.db, args.brands)
    per_gram = Counter(g for _, _, g, _ in rows)
    print(f"{sentence_count:,} sentences, {total:,} words -> "
          f"{per_gram[1]:,} unigrams, {per_gram[2]:,} bigrams, {per_gram[3]:,} trigrams")


if __name__ == "__main__":
    main()
