"""Dictionary-first roman->Khmer ranking: the Python reference for
AkkharaKeyboardExtension/RomanRanker.swift, kept in lockstep with it so
comparison/compare_ranker.py measures exactly what the keyboard ships.

For the typed roman text, candidates come from the full akkhara.sqlite
unigram table (every Khmer word with a romanization, not just the model's
6,782-word vocabulary):

  * exact   -- a romanization equal to the input
  * fuzzy   -- a romanization within the keyboard-aware edit-distance
               tolerance (same Levenshtein and tolerance as AkkharaCorrector)
  * prefix  -- a romanization that starts with the input (the word is still
               being typed)
  * generated -- exact or fuzzy match on a likely spelling nobody stored,
               from the spelling model (spelling/g2p.py), weighted by
               GENERATED_WEIGHT * P(roman | word)

and each is scored as  channel(match) * P(word | previous two words), the
second factor a stupid-backoff estimate from the bundled bi-/tri-gram
counts.
"""

import bisect
import json
import sqlite3
import sys
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import config
from data.typo import QWERTY_NEIGHBORS

# Channel weights: how much less likely the user meant a word they didn't
# spell exactly. Tuned by comparison/compare_ranker.py on its dev sample;
# mirror any change in RomanRanker.swift.
FUZZY_WEIGHT_PER_EDIT = 0.05
PREFIX_WEIGHT = 0.1
# A generated spelling (spelling/g2p.py) scores GENERATED_WEIGHT * P(roman | word).
GENERATED_WEIGHT = 0.3
ALIAS_WEIGHT = 0.5  # suggestion-only literal aliases, never auto-committed
# Stupid-backoff discount per dropped context word.
BACKOFF = 0.4
# How many of the most frequent prefix completions are scored per keystroke
# (short prefixes can match thousands of words).
PREFIX_CANDIDATES = 40
# With the Khmer LSTM (compare_ranker --lstm): its share of P(word | context),
# and the prefix completions scored (RomanRanker.neuralWeight / neuralPrefixCandidates).
NEURAL_WEIGHT = 0.8
NEURAL_PREFIX_CANDIDATES = 400

# Space auto-commit: the top exact match is committed silently only when it
# out-scores every other candidate by this factor.
AUTO_COMMIT_MARGIN = 20.0
ALIAS_COMMIT_MARGIN = 9.0  # against a suggestion-only alias


def keyboard_distance(a, b):
    """Port of Levenshtein.distance (roman half): adjacent-key substitution
    costs 1, any other 2, insert/delete 1."""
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
            sub = 0 if ca == cb else (1 if cb in QWERTY_NEIGHBORS.get(ca, ()) else 2)
            new[j] = min(cost[j] + 1, new[j - 1] + 1, cost[j - 1] + sub)
        cost = new
    return cost[len(a)]


def tolerance(text):
    """AkkharaCorrector.latinTolerance: by length, at most two typos."""
    return 1 if len(text) <= 2 else 2


class Dictionary:
    def __init__(self, sqlite_path=config.SQLITE_PATH, spellings_path=None):
        conn = sqlite3.connect(str(sqlite_path))
        self.unigram = {}
        self.roman_to_words = defaultdict(set)
        for word, count, other in conn.execute(
            "SELECT keyword, count, other FROM ngram WHERE gram = 1 AND lang = 0 AND keyword != '<s>'"
        ):
            self.unigram[word] = count
            for variant in (other or "").split(","):
                v = variant.strip().lower()
                if v:
                    self.roman_to_words[v].add(word)
        # "<s>" has a unigram row too; it's the sentence-start context.
        self.unigram_all = dict(conn.execute(
            "SELECT keyword, count FROM ngram WHERE gram = 1 AND lang = 0"))
        self.bigram = dict(conn.execute("SELECT keyword, count FROM ngram WHERE gram = 2 AND lang = 0"))
        self.trigram = dict(conn.execute("SELECT keyword, count FROM ngram WHERE gram = 3 AND lang = 0"))
        self.literal_only = set()
        self.suggest_only = set()
        if conn.execute("SELECT 1 FROM sqlite_master WHERE name='roman_literal_alias'").fetchone():
            self.literal_only = set(conn.execute("SELECT roman,word FROM roman_literal_alias"))
            if "suggest_only" in {r[1] for r in conn.execute("PRAGMA table_info(roman_literal_alias)")}:
                self.suggest_only = set(conn.execute("SELECT roman,word FROM roman_literal_alias WHERE suggest_only=1"))
        conn.close()
        self.total = sum(self.unigram.values())
        self.romans = sorted(self.roman_to_words)
        # Generated spellings (spelling/g2p.py): roman -> {word: P(roman | word)}.
        # One that's also stored scores as stored (candidates keeps the max).
        self.generated = defaultdict(dict)
        if spellings_path:
            for word, spellings in json.load(open(spellings_path)).items():
                for roman, p in spellings:
                    self.generated[roman][word] = p
        self.generated_romans = sorted(self.generated)

    def without(self, roman, word):
        """A copy of the roman index with one (roman, word) pairing removed --
        simulates a spelling the dictionary has never seen."""
        clone = object.__new__(Dictionary)
        clone.__dict__.update(self.__dict__)
        clone.roman_to_words = dict(self.roman_to_words)
        remaining = clone.roman_to_words[roman] - {word}
        if remaining:
            clone.roman_to_words[roman] = remaining
            clone.romans = self.romans
        else:
            del clone.roman_to_words[roman]
            clone.romans = [r for r in self.romans if r != roman]
        return clone

    def lm(self, word, prev_one, prev_two):
        """Stupid-backoff P(word | prev_one prev_two), prev_two being the
        immediately preceding word."""
        tri = self.trigram.get(f"{prev_one} {prev_two} {word}")
        ctx = self.bigram.get(f"{prev_one} {prev_two}")
        if tri and ctx:
            return tri / ctx
        bi = self.bigram.get(f"{prev_two} {word}")
        ctx = self.unigram_all.get(prev_two)
        if bi and ctx:
            return BACKOFF * bi / ctx
        return BACKOFF * BACKOFF * self.unigram.get(word, 0) / self.total


def prefix_completions(d, typed):
    """The most frequent literal completions, matching RomanRanker.swift."""
    lo = bisect.bisect_left(d.romans, typed)
    hi = bisect.bisect_left(d.romans, typed + "\x7f")
    completions = set()
    for roman in d.romans[lo:hi]:
        if roman != typed:
            completions.update(w for w in d.roman_to_words[roman]
                               if (roman, w) not in d.literal_only)
    return sorted(completions, key=lambda w: (-d.unigram.get(w, 0), w))[:PREFIX_CANDIDATES]


def candidates(d, typed, fuzzy_matches, generated_matches=()):
    """{word: channel weight} for `typed`. `fuzzy_matches` is
    [(roman, distance)] within tolerance (distance 0 = exact), over the
    stored romanizations; `generated_matches` the same over d.generated."""
    out = {}

    def offer(word, weight):
        if weight > out.get(word, 0.0):
            out[word] = weight

    for roman, dist in fuzzy_matches:
        weight = 1.0 if dist == 0 else FUZZY_WEIGHT_PER_EDIT ** dist
        for word in d.roman_to_words.get(roman, ()):
            if dist and (roman, word) in d.literal_only:
                continue
            offer(word, ALIAS_WEIGHT if dist == 0 and (roman, word) in d.suggest_only else weight)
    for roman, dist in generated_matches:
        for word, p in d.generated[roman].items():
            if dist and (roman, word) in d.literal_only:
                continue
            offer(word, GENERATED_WEIGHT * p * FUZZY_WEIGHT_PER_EDIT ** dist)

    # Prefix completions, most frequent first.
    for word in prefix_completions(d, typed):
        offer(word, PREFIX_WEIGHT)
    return out


def rank(d, typed, prev_one, prev_two, fuzzy_matches, limit=6, generated_matches=()):
    """Returns [(word, score, channel)] best first."""
    scored = []
    for word, channel in candidates(d, typed, fuzzy_matches, generated_matches).items():
        scored.append((word, channel * d.lm(word, prev_one, prev_two), channel))
    scored.sort(key=lambda s: (-s[1], -d.unigram.get(s[0], 0), s[0]))
    return scored if limit is None else scored[:limit]


def safe_auto_commit(ranked):
    """The top candidate is an established exact match and beats the best
    other exact candidate by AUTO_COMMIT_MARGIN and the best alias by
    ALIAS_COMMIT_MARGIN. Fuzzy and prefix candidates
    don't compete: the user typed a real spelling and pressed space. `ranked`
    must be the full ranking (rank(..., limit=None))."""
    if not ranked or ranked[0][2] != 1.0:
        return False
    margins = {1.0: AUTO_COMMIT_MARGIN, ALIAS_WEIGHT: ALIAS_COMMIT_MARGIN}
    return all(ranked[0][1] >= margins[channel] * score
               for _, score, channel in ranked[1:] if channel in margins)
