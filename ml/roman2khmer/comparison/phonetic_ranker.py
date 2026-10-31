"""Suggestion-only phonetic experiment; production ranking remains unchanged.

Candidate retrieval uses a consonant skeleton index, then bounded weighted
edit distance. Full known spellings and literal-only aliases are protected.
Weights were fixed before evaluating the phonetic test split.
"""

from collections import defaultdict
from comparison import dictionary_ranker as dr

VOWELS = frozenset("aeiouy")
GROUPS = (frozenset("kg"), frozenset("cjx"), frozenset("pb"), frozenset("td"),
          frozenset("ou"), frozenset("eiy"), frozenset("ae"))
FOLD = str.maketrans({"g": "k", "j": "c", "x": "c", "b": "p", "d": "t"})
MAX_DISTANCE = 1.5
BUCKET_LIMIT = 64
BASE_WEIGHT = 0.05


def skeleton(text):
    return "".join(c for c in text.translate(FOLD) if c not in VOWELS and c != "h")


def distance(typed, spelling):
    """Full-spelling distance: no early stopping or prefix completion."""
    def deletion(c):
        return 0.4 if c in VOWELS or c == "h" else 1.2
    def insertion(c):
        return 0.5 if c in VOWELS or c == "h" else 1.2
    def substitution(a, b):
        if a == b:
            return 0.0
        if any(a in group and b in group for group in GROUPS):
            return 0.4
        return 0.6 if a in VOWELS and b in VOWELS else 1.5
    previous = [0.0]
    for c in spelling:
        previous.append(previous[-1] + deletion(c))
    for a in typed:
        current = [previous[0] + insertion(a)]
        for j, b in enumerate(spelling):
            current.append(min(previous[j] + substitution(a, b),
                               previous[j + 1] + insertion(a), current[j] + deletion(b)))
        if min(current) > MAX_DISTANCE:
            return float("inf")
        previous = current
    return previous[-1]


class Index:
    def __init__(self, dictionary):
        buckets = defaultdict(list)
        for roman, words in dictionary.roman_to_words.items():
            if not roman.isascii() or not roman.isalpha() or not 3 <= len(roman) <= 20:
                continue
            key = skeleton(roman)
            if len(key) < 2:
                continue
            for word in words:
                if (roman, word) not in dictionary.literal_only:
                    buckets[key].append((roman, word))
        self.buckets = {key: sorted(pairs, key=lambda p: (-dictionary.unigram[p[1]], p))[:BUCKET_LIMIT]
                        for key, pairs in buckets.items()}

    def candidates(self, typed):
        if not typed.isascii() or not typed.isalpha() or not 3 <= len(typed) <= 20:
            return {}
        out = {}
        for roman, word in self.buckets.get(skeleton(typed), ()):
            cost = distance(typed, roman)
            if cost <= MAX_DISTANCE:
                weight = BASE_WEIGHT * 0.5 ** cost
                out[word] = max(out.get(word, 0.0), weight)
        return out


def rank(d, typed, prev_one, prev_two, fuzzy_matches, limit=6, generated_matches=()):
    channel = dr.candidates(d, typed, fuzzy_matches, generated_matches)
    if typed not in d.roman_to_words:
        if not hasattr(d, "_phonetic_index"):
            d._phonetic_index = Index(d)
        for word, weight in d._phonetic_index.candidates(typed).items():
            channel[word] = max(channel.get(word, 0.0), weight)
    scored = [(w, weight * d.lm(w, prev_one, prev_two), weight) for w, weight in channel.items()]
    scored.sort(key=lambda s: (-s[1], -d.unigram.get(s[0], 0), s[0]))
    return scored if limit is None else scored[:limit]


safe_auto_commit = dr.safe_auto_commit
