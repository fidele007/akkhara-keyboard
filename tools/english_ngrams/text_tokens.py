"""Split raw English text into sentences of n-gram tokens.

Tokens follow the keyboard's n-gram conventions (AkkharaKit/CorrectionRanker.swift
`tokenize`): words keep their case here (build.py lowercases them and records
the usual capitalisation), internal apostrophes and hyphens are kept (don't,
long-term), curly apostrophes fold to ', and any token starting with a digit
(5th, 1990s, 3.5) collapses to "<num>". Everything else is dropped, as are
sentences whose contractions lost their apostrophe ("don t").
"""
import re

NUM = "<num>"

# A word: letters, optionally joined by ' or - to more letters. Digits start a
# number token that swallows trailing letters (5th) and inner . , (3.5, 1,000).
_TOKEN = re.compile(r"[0-9][0-9.,]*[^\W_]*|[^\W\d_]+(?:['-][^\W\d_]+)*")
_SENTENCE_END = re.compile(r"(?<=[.!?])\s+")
# Subtitle markup: HTML tags (<i>) and SSA override blocks ({\an8}).
_MARKUP = re.compile(r"<[^>]*>|\{[^}]*\}")
_CURLY = str.maketrans({"’": "'", "‘": "'"})

# What's left of a contraction whose apostrophe was lost at the source
# ("don t", "he s", "I m"), or of a line cut mid-word ("'t laugh"): such a
# sentence is skipped, not guessed at. Lone initials ("S.") go with them.
_CONTRACTION_TAILS = {"t", "s", "m", "d", "ll", "ve", "re"}


def sentences(line):
    """Yield each sentence of `line` as a list of surface tokens (case kept)."""
    line = _MARKUP.sub(" ", line).translate(_CURLY)
    for part in _SENTENCE_END.split(line):
        tokens = [NUM if t[0].isdigit() else t for t in _TOKEN.findall(part)]
        if tokens and not any(t.lower() in _CONTRACTION_TAILS for t in tokens):
            yield tokens
