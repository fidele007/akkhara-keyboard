"""Split raw English or French text into sentences of n-gram tokens.

Tokens follow the keyboard's n-gram conventions (AkkharaKit/CorrectionRanker.swift
`tokenize`): words keep their case here (build.py lowercases them and records
the usual capitalisation), internal apostrophes and hyphens are kept (don't,
long-term), curly apostrophes fold to ', and any token starting with a digit
(5th, 1990s, 3.5) collapses to "<num>". Everything else is dropped, as are
sentences whose contractions lost their apostrophe ("don t", "l homme").

French elisions split after the apostrophe (l'homme → l' homme, qu'il →
qu' il), as the keyboard does: it composes the word after the apostrophe and
takes "l'" as the word before it (AkkharaKit/LatinText.swift `contextWords`).
Words whose apostrophe isn't an elision stay whole (aujourd'hui).
"""
import re
import unicodedata

NUM = "<num>"

# A word: letters, optionally joined by ' or - to more letters. Digits start a
# number token that swallows trailing letters (5th) and inner . , (3.5, 1,000).
_TOKEN = re.compile(r"[0-9][0-9.,]*[^\W_]*|[^\W\d_]+(?:['-][^\W\d_]+)*")
_SENTENCE_END = re.compile(r"(?<=[.!?])\s+")
# Subtitle markup: HTML tags (<i>) and SSA override blocks ({\an8}).
_MARKUP = re.compile(r"<[^>]*>|\{[^}]*\}")
_CURLY = str.maketrans({"’": "'", "‘": "'"})

# What's left of a contraction whose apostrophe was lost at the source
# ("don t", "he s", "I m", "l homme"), or of a line cut mid-word ("'t laugh"):
# such a sentence is skipped, not guessed at. Lone initials ("S.") go with them.
_CONTRACTION_TAILS = {
    "en": {"t", "s", "m", "d", "ll", "ve", "re"},
    "fr": {"l", "d", "j", "m", "n", "s", "t", "c", "qu"},
}

# Keep in sync with LatinText.elisions (Swift).
ELISIONS = ("l", "d", "j", "m", "n", "s", "t", "c", "qu", "jusqu", "lorsqu", "puisqu", "quoiqu", "presqu")
_ELISION = re.compile(r"(?i)((?:%s)')(.+)" % "|".join(ELISIONS))


def _split_elision(token):
    match = _ELISION.fullmatch(token)
    return [match.group(1), match.group(2)] if match else [token]


def sentences(line, lang="en"):
    """Yield each sentence of `line` as a list of surface tokens (case kept)."""
    # NFC: é is one scalar, as the keyboard types it.
    line = unicodedata.normalize("NFC", _MARKUP.sub(" ", line).translate(_CURLY))
    tails = _CONTRACTION_TAILS[lang]
    for part in _SENTENCE_END.split(line):
        tokens = [NUM if t[0].isdigit() else t for t in _TOKEN.findall(part)]
        if lang == "fr":
            tokens = [piece for t in tokens for piece in _split_elision(t)]
        if tokens and not any(t.lower() in tails for t in tokens):
            yield tokens
