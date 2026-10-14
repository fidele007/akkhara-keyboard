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

Two more conditions, typo_mid and heldout_mid, put the word in the middle
of the run (prev_two). Khmer runs on without spaces, so space usually
comes several words after a typo; the gate covers them too.

Results, 2026-09-26, judging only the run's last word. `--tune --n 2000`
picked margin 10 / min_count 20 with 0.7x headroom on dev, but it only
just passed on test (heldout 1.90%). The shipped setting was stricter,
checked on 6000 fresh samples (seed 3, then 2):

                                   clean   heldout  typo fixed  typo wrong
  margin 10, min_count 20          0.00%    1.63%     36.2%       0.81%
  margin 20, min_count 50 (ships)  0.00%    1.10%     33.8%       0.60%
  margin 50, min_count 50          0.00%    0.77%     28.1%       0.56%

That left typo_mid at ~0%: a typo before the last word was never looked at.

Results, 2026-10-11, judging every unknown chunk in the run (correct_run).
Judged inside the run with the end-of-run margins, unknown words changed
2.1-2.8% (gate fails), mostly names whose pieces were "fixed" one by one.
Judging an unknown cluster once at its last chunk, with margins 3x stricter
inside the run (mid_scale), passes; 6000 fresh samples, seed 4:

             clean  heldout  heldout_mid  typo fixed/wrong  typo_mid fixed/wrong
  mid x3     0.00%   1.62%     1.07%       31.5% / 0.61%      19.0% / 0.74%  (ships)
  mid x5     0.00%   1.48%     0.84%       31.7% / 0.57%      16.2% / 0.71%

`--tune --n 3000` (grid below, slack 0.7) picked margin 10, edit_penalty
0.3, ill_margin 30, mid x2: on test it fixed fewer (29.3% / 18.5%) than the
shipped thresholds with mid x3 (33.6% / 19.6%), so loosening doesn't pay.

A fix far back in a long run changes text the user no longer looks at, so
only unknown chunks in the last MAX_REACH segments are judged. Seed 4:
reach 2 fixes typo_mid 14.4%, reach 3 19.0% (wrong 0.66%, heldout_mid
0.95%), reach 4 and unlimited no more. Reach 3 ships.

Inside the run the word after the typo is already typed, so it scores the
candidates too (next_probability, RIGHT_CONTEXT). Mid typos fixed, 4000
samples, seeds 2 / 4, without -> with: 18.8 -> 21.6%, 17.8 -> 22.0% (wrong
0.62 -> 0.73%, 0.48 -> 0.66%). Relaxing mid_scale fixes more but nears the
gate (x2: 23.8-24.7%, wrong 0.88-0.96%), so x3 stays. Fresh 6000, seed 5:
clean 0.00%, heldout 1.70%, heldout_mid 1.05%, typo 31.8% / 0.58%,
typo_mid 22.6% / 0.73%.

Results, 2026-10-12, on held-out text (--text, tools/khmer_ngrams/build.py
--heldout: documents the counts never saw). The trigram-table samples above
are in-sample and flatter the database; on real text the shipped
thresholds fix fewer typos and miss the gate on "typo wrong" -- partly a
strict metric: a fix that repairs the word but leaves a swapped vowel on
the word before counts as wrong. Fixes that leave the text no closer to
what was meant: old 0.87% / 0.84%, recounted 0.81% / 0.58% (end / mid).
--n 4000, seed 2, shipped thresholds:

                     heldout  heldout_mid  typo fixed/wrong  typo_mid fixed/wrong
  old counts          1.45%     0.87%       21.6% / 1.15%     16.4% / 1.10%
  recounted, 100k     1.30%     0.73%       23.7% / 1.09%     16.2% / 0.74%  (ships)

`--tune` on the recounted table picked min_count 20, margin 50,
edit_penalty 0.03, ill_margin 30, mid x2, which passes on test (typo 21.7%
/ 0.95%, typo_mid 16.9% / 0.61%) with little headroom; not adopted yet.

Results, 2026-10-12, real typos: tools/khmer_ngrams/mine_typos.py found
6,923 in the held-out documents (29% marks in the wrong order, 44%
substitutions -- mostly look-alikes like ្ឋ/្ធ, ិ/ី, ៍/៏ -- 13% missing,
12% extra). `--real` scores the test half (split by misspelling); "fixed"
compares as normalized, and a mend that renders the same (looks_same)
counts as no change. On the same samples, seed 2, --n 4000:

                                 typo fixed/wrong  typo_mid fixed/wrong  real fixed/wrong
  neither                          21.4% / 1.26%     14.5% / 0.56%       15.0% / 1.49%
  mend only                        21.1% / 1.34%     14.3% / 0.47%       22.1% / 1.15%
  look-alikes only                 21.7% / 1.26%     14.5% / 0.56%       19.0% / 1.44%
  both (ships)                     21.5% / 1.34%     14.3% / 0.47%       26.0% / 1.10%

(fold no longer normalizes, which also lets the synthetic vowel-split
typos count; hence n and the "neither" row differ from the table above.)
Of the real mark-order typos, 98.7% are mended (by construction: the miner
labels them with normalize, so this shows coverage, not precision).
heldout changed stays 1.30%, heldout_mid 0.70%.

Neighbouring keys from the layout (2026-10-12): the Khmer table was
Android's, for the Khmerlang layout; it now comes from the layout typed on
(KhmerLayout.neighbours: touching keys, diagonals too, plus each key's
label / shift, a missed shift). Here: NiDA, the default. The synthetic
typos are drawn on NiDA too; seed 2, --n 4000:

                          heldout  typo fixed/wrong  typo_mid fixed/wrong  real fixed/wrong
  Khmerlang table          1.30%    17.5% / 1.35%     11.9% / 0.75%        26.3% / 1.13%
  NiDA neighbours          1.52%    22.2% / 1.45%     14.7% / 0.72%        24.2% / 0.89%
  + shift slips (ships)    1.35%    22.8% / 1.45%     15.0% / 0.66%        26.1% / 0.92%

The real typos come from text typed on many keyboards, so they gain the
least; someone typing on NiDA gains the typo rows.

As you type (2026-10-12, --as-you-type): Khmer is seldom spaced, so a
typo is also fixed before space, once a whole segment follows its span and
the next word is begun (run_choices settled; type_out simulates the typing,
keystroke by keystroke). Waiting for one whole segment after the span beat
acting on the next segment alone, which changed clean text (0.05%) and
doubled the wrong fixes. Same seed, --n 2000, after also refusing spans
that end on or just before a subscript (ដើនម្|បី had become ដើមបី):

                   heldout_mid  typo_mid fixed/wrong  real fixed/wrong
  space only          0.58%       15.1% / 1.12%       26.1% / 0.79%
  as you type         0.58%       15.5% / 1.18%       34.7% / 2.93%

"real wrong" mostly counts runs with a second typo the miner didn't label,
now fixed too. Scored on the labelled typo alone: fixed 52.9% -> 60.8%,
to the wrong word 0.2% -> 0.5%; other spots changed in 2.6% of runs (0.9%
before), most of them right when read (ពន្ឋ -> ពន្ធ, ធ្វេី -> ធ្វើ), a few
not (the place name អូឬស្សី). A stricter margin as you type (5x, 10x)
changed nothing measurable.

Words the dictionary lacks (2026-10-13): KhmerWords.txt (Khmer Dictionary
2022 and Chuon Nath headwords and variants, names...; grow_vocab.py) are
spellings never corrected; and no span starting with a vowel sign or mark
is judged alone (is_dependent: a dictionary word had cut ម៉ាស|ុីន, and ុីន
went to មុន). As you type, on 2000 held-out runs with an unknown chunk
("unknown changed", which also counts real typos in them), and 1500 mined
real typos whose typed form isn't a Khmer Dictionary 2022 word:

                                 unknown changed  real fixed / wrong
  before                              3.8%          40.0% / 0.5%
  dangling rule only                  4.3%          42.1% / 0.1%
  + KhmerWords.txt (ships)            3.0%          41.9% / 0.1%
  words added to the dictionary       3.0%          34.5% / 0.6%  (*)

(*) measured before the labels were cleaned, when "before" scored 39.2%.

The last row is why the words aren't dictionary words: the segmenter cut
typos with them (ម៉ាស|ុីន, អនុម័ត|ិ), leaving chunks too short to fix.
Also dropping a trailing mark (អនុម័ត|ិ -> អនុម័ត) doubled "unknown
changed": it cut សិល្បៈ, លក្ខណៈ, ភាគី the dictionary lacks.

Known misspellings are standardized anywhere in the run (standardize), and
80 spellings merged into their dictionary forms in akkhara.sqlite (ស្រ្ត to
ស្ត្រ, អោយ to ឱ្យ): the segmenter still reads them as words, or an unknown
អោយ merges with a typo beside it (ធ្ចើអោយ) and neither is fixed. Scored
with the standardizations as no change: unknown changed 3.0%, real fixed
41.8% -> 41.3% (typos of a merged form, ប្រសិទ្ឋិ, ដូល្លា, are now two edits
from the standard one), wrong 0.1%. ឧស្សាហ isn't one: the segmenter's piece
of ឧស្សាហកម្ម, not a misspelling of ឧស្សាហ៍.

A native speaker's review of 123 mined typos (khmer_typo_review.tsv,
--review): 86 typos whose proposed fix is right, 23 whose proposal is
wrong. Known misspellings stay in the search tree as their standard form
(ដូល្លា finds ដុល្លា, so ដុល្លារ), a shifter typed after the vowel is mended
(ម្យា៉ង), ឣ is អ, and the look-alikes it confirmed join the table (ឈ/ឍ,
ទ/ឌ, ្ឆ/្ច, រ/វ, ឃ/គ, ផ/ឋ...): reviewed typos fixed 41 -> 48 of 86, none
to a wrong word; 1 of the 23 still changed (បូព៍ា -> បូព៌, for បូព៌ា). Mined
real typos (standardizations as no change) 41.3% -> 44.1%; unknown text
changed 3.0%, clean 0%.

Learned slips (2026-10-13, SlipModel / channel, KhmerSlips.tsv from
tools/khmer_ngrams/learn_slips.py): each slip weighs editPenalty x how
often it happens (factor (count / median) ** 0.5, slips seen in 5+ distinct
typos), others editPenalty per keyboard edit as before; well-formed text is
corrected only within slip_gate ordinary slips. Several slips must each be
learned and add or drop at most one scalar between them (two: ារម្មណ៍ fixed
as ាអារម្មណ៍). Learned on the dev half, scored on the test half (mined real
typos, standardizations as no change) and the review:

                    unknown changed  real fixed / wrong  review fixed  bad proposals changed
  before                 3.0%          44.1% / 0.1%        48/86           1/23
  gate 1.75 (ships)      3.5%          52.2% / 0.2%        59/86           2/23
  gate 2.0               4.3%          65.1% / 0.7%        69/86           6/23

"unknown changed" now also counts typos fixed in them (ពុម្ភ, តម្លើង, រនតគិរី);
the rest are names (ភ្នៀត, សាល់ម៉ាន). The shipped table is learned from all the mined
typos.

The second review, of 100 cases the keyboard was borderline on, said no to
most corrections two slips away (13 yes, 20 no, 7 unsure). On both rounds
(fixed of the right proposals, and wrong proposals still changed):

                    round 1 (sample)   round 2 (borderline)
  before slips        48/86, 1/23         12/53, 1/35
  gate 1.75 (ships)   59/86, 2/23         24/53, 6/35
  gate 2.0            69/86, 6/23         34/53, 8/35

Most of the gain is rivals that need unlearned slips dropping to
editPenalty^3, so the likeliest word wins its margin: scored no lower than
editPenalty^distance, round 2 falls back to 12/53. The wrong ones it lets
through are names one slip from a word (អខាស, ថេដ, យុឹម) and pieces of longer
words (ដ្ឋា of ភោជនីយដ្ឋាន).

Usage: python -m comparison.compare_khmer_autocorrect [--tune] [--n N] [--db DB] [--text HELDOUT] [--real TYPOS]
       (needs `pip install rapidfuzz`)
"""

import argparse
import csv
import gzip
import zlib
from collections import Counter
import itertools
import json
import math
import os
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
KHMER_WORDS = REPO / "AkkharaKeyboardExtension" / "KhmerWords.txt"
KHMER_AUTOCORRECT_SWIFT = REPO / "AkkharaKit" / "KhmerAutocorrect.swift"
LEVENSHTEIN_SWIFT = REPO / "AkkharaKit" / "Levenshtein.swift"
if not LEVENSHTEIN_SWIFT.exists():
    LEVENSHTEIN_SWIFT = REPO / "AkkharaKeyboardExtension" / "Levenshtein.swift"

KHMER = 0
WINDOW_SCALARS = 48      # KhmerSegmenter.windowScalars
MAX_MERGED = 3           # KhmerAutocorrect: a span joins at most 3 trailing segments
UNKNOWN_WITHIN = 2       # ... and one of the last 2 must be unknown
SEARCH_TOLERANCE = 2     # KhmerAutocorrect.searchTolerance
RIGHT_CONTEXT = True     # KhmerAutocorrect: a known next segment scores candidates too
MAX_REACH = 3            # KhmerAutocorrect.maxReach: unknown chunks within the last 3 segments

# Shipped thresholds (KhmerAutocorrect.Thresholds.shipped); --tune explores.
SHIPPED = dict(min_scalars=2, min_count=50, margin=20.0, d2_min_scalars=99,
               edit_penalty=0.1, ill_margin=10.0, mid_scale=3.0, slip_gate=1.75)


# MARK: - Mirrors of the Swift code

KHMER_LAYOUT_SWIFT = REPO / "AkkharaKit" / "KhmerLayout.swift"


def layout_rows(name="NiDA"):
    """[(label, shift or None)] per row of a built-in layout, parsed from
    KhmerLayout.swift so the two can't drift."""
    src = KHMER_LAYOUT_SWIFT.read_text(encoding="utf-8")
    start = src.index(f'KhmerLayout(name: "{name}", rows: [')
    body = src[start:src.index("\n    ])", start)]
    return [[(a, b or None) for a, b in re.findall(r'k\("([^"]+)"(?:, "([^"]+)")?', row)]
            for row in re.findall(r"\[(k\(.*?)\](?=,?\s*(?:\n|$))", body, re.S)]


def layout_neighbours(name="NiDA"):
    """KhmerLayout.neighbours: keys touching on the same page (rows centred,
    the last one with its own key width), and each key's label and shift."""
    rows = layout_rows(name)
    width = 100 / max(max(len(r) for r in rows[:-1]), 1)
    last_width = min(width, 100 / (len(rows[-1]) + 2))
    keys = []
    for r, row in enumerate(rows):
        w = last_width if r == len(rows) - 1 else width
        start = (100 - len(row) * w) / 2
        for j, (label, shift) in enumerate(row):
            keys.append((r, start + (j + 0.5) * w, label, shift or label))
    table = {}

    def pair(a, b):
        if a != b and len(a) == 1 and len(b) == 1:
            table.setdefault(a, set()).add(b)
            table.setdefault(b, set()).add(a)

    for i, (r1, x1, l1, s1) in enumerate(keys):
        pair(l1, s1)
        for r2, x2, l2, s2 in keys[i + 1:]:
            if abs(r1 - r2) <= 1 and abs(x1 - x2) <= width * 1.01:
                pair(l1, l2)
                pair(s1, s2)
    return table


def load_neighbors():
    """Levenshtein.defaultTable: the fixed pairs parsed from Levenshtein.swift
    plus the default (NiDA) layout's neighbours."""
    text = LEVENSHTEIN_SWIFT.read_text(encoding="utf-8")
    body = text[text.index("build(["):text.index("])")]
    neighbors = {}
    for key, chars in re.findall(r'\("(.)", "([^"]*)"\)', body):
        neighbors.setdefault(key, set()).update(chars)
    for key, chars in layout_neighbours().items():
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


def slips(typed, intended):
    """KhmerAutocorrect.slips: the edits turning `intended` into `typed`
    (Damerau-Levenshtein on scalars), as (intended, typed) pieces: ("វ", "រ")
    a substitution, ("ា", "") a scalar left out, ("", "ុ") one added,
    ("ម៌", "៌ម") two swapped."""
    n, m = len(intended), len(typed)
    d = [[i + j if i == 0 or j == 0 else 0 for j in range(m + 1)] for i in range(n + 1)]
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (intended[i - 1] != typed[j - 1]))
            if i > 1 and j > 1 and intended[i - 1] == typed[j - 2] and intended[i - 2] == typed[j - 1] \
                    and intended[i - 1] != typed[j - 1]:
                d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
    out, i, j = [], n, m
    while i or j:
        if i and j and intended[i - 1] == typed[j - 1] and d[i][j] == d[i - 1][j - 1]:
            i, j = i - 1, j - 1
        elif i > 1 and j > 1 and intended[i - 1] == typed[j - 2] and intended[i - 2] == typed[j - 1] \
                and d[i][j] == d[i - 2][j - 2] + 1:
            out.append((intended[i - 2:i], typed[j - 2:j]))
            i, j = i - 2, j - 2
        elif i and j and d[i][j] == d[i - 1][j - 1] + 1:
            out.append((intended[i - 1], typed[j - 1]))
            i, j = i - 1, j - 1
        elif i and d[i][j] == d[i - 1][j] + 1:
            out.append((intended[i - 1], ""))
            i -= 1
        else:
            out.append(("", typed[j - 1]))
            j -= 1
    return out[::-1]


KHMER_SLIPS = REPO / "AkkharaKeyboardExtension" / "KhmerSlips.tsv"


def load_slips():
    """KhmerSlips.tsv (tools/khmer_ngrams/learn_slips.py): slip -> factor."""
    if not KHMER_SLIPS.exists():
        return {}
    rows = (line.rstrip("\n").split("\t") for line in open(KHMER_SLIPS, encoding="utf-8"))
    return {(a, b): float(f) for a, b, f in rows}


SLIPS = load_slips()


def channel(span, word, edit_penalty):
    """KhmerAutocorrect.SlipModel.channel: how likely `word` was typed as
    `span`, relative to an exact match. A learned slip weighs editPenalty x
    its factor; any other what it always did, editPenalty per keyboard edit.
    Two slips or more only count when each is a learned one and at most
    one adds or drops a scalar: otherwise they're editPenalty^3, too
    unlikely to pass the gate."""
    out = slips(normalize(span), word)
    w = 1.0
    for a, b in out:
        if (a, b) in SLIPS:
            w *= min(max(edit_penalty * SLIPS[(a, b)], edit_penalty ** 2), 0.9)
        else:
            w *= edit_penalty ** (2 if len(a) == 2 else keyboard_distance(a, b))
    # ...and at most one of them adds or drops a scalar: two (ារម្មណ៍ for
    # អារម្មណ៍ fixed as ាអារម្មណ៍) is mostly a word cut in the wrong place.
    if len(out) > 1 and (any(s not in SLIPS for s in out) or sum(len(a) != len(b) for a, b in out) > 1):
        w = min(w, edit_penalty ** 3)
    return w


SHIFTER_AFTER_VOWEL = re.compile("([\u17B6-\u17C5])([\u17C9\u17CA])")
VOWEL_BEFORE_SUBSCRIPT = re.compile("([\u17B6-\u17C5\u17D0])((?:\u17D2[\u1780-\u17A2])+)")


def normalize(text):
    """KhmerAutocorrect.normalize: vowels typed as two scalars, marks typed
    in the other order, a vowel typed before its subscript."""
    text = (canonical(text).replace("េី", "ើ").replace("េា", "ោ")
            .replace("ំា", "ាំ").replace("ំុ", "ុំ"))
    text = SHIFTER_AFTER_VOWEL.sub(r"\2\1", text)
    return VOWEL_BEFORE_SUBSCRIPT.sub(r"\2\1", text)


RO_FIRST = re.compile("\u17D2\u179A(\u17D2[\u1780-\u1799\u179B-\u17A2])")


def canonical(text):
    """KhmerAutocorrect.canonical: coeng RO after the other subscript (ស្ត្រ,
    not ស្រ្ត), as the dictionaries spell it, and the deprecated ឣ, ឤ as
    អ, អា; both render the same."""
    return RO_FIRST.sub("\\1\u17D2\u179A", text).replace("\u17A3", "\u17A2").replace("\u17A4", "\u17A2\u17B6")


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
    its subscript (ល|្មុត must not become ល|មុត), at either end."""
    before = run[:len(run) - len(span)]
    return span.startswith("\u17D2") or span.endswith("\u17D2") or before.endswith("\u17D2")


def syllable_start(run, index):
    """KhmerAutocorrect.syllableStart: the start of the syllable containing
    run[index] (back to a base character that isn't a subscript)."""
    while index > 0 and not ("\u1780" <= run[index] <= "\u17B3" and run[index - 1] != "\u17D2"):
        index -= 1
    return index


MENDABLE = re.compile("េី|េា|ំា|ំុ|[\u17B6-\u17C5][\u17C9\u17CA]|([\u17B6-\u17C5\u17D0])((?:\u17D2[\u1780-\u17A2])+)")
MEND_WINDOW = 20      # KhmerAutocorrect.mendWindow


def mend(lex, run, exclude=None, segment=None):
    """KhmerAutocorrect.mend: `run` with each spot `normalize` would change
    mended where the mended text then reads as a dictionary word (judged on
    MEND_WINDOW scalars either side). Elsewhere it stays as typed: a vowel
    before a subscript is also what a dropped consonant leaves (មា្រុក for
    មាស្រុក), and moving it wouldn't make a word. `segment` defaults to the
    dictionary segmenter."""
    segment = segment or (lambda text: segments(lex, text, exclude))
    run = canonical(run)
    pos = 0
    while (m := MENDABLE.search(run, pos)):
        fixed = normalize(m.group(0))
        candidate = run[:m.start()] + fixed + run[m.end():]
        lo = max(0, m.start() - MEND_WINDOW)
        window = candidate[lo:m.start() + len(fixed) + MEND_WINDOW]
        pieces = segment(window)
        start, end = m.start() - lo, m.start() - lo + len(fixed)
        at = len(window) - sum(len(t) for t, _ in pieces)
        for text, unknown in pieces:
            if at <= start and end <= at + len(text):
                if not unknown:
                    run = candidate
                break
            at += len(text)
        pos = m.start() + 1
    return run


def _known_misspellings():
    src = KHMER_AUTOCORRECT_SWIFT.read_text(encoding="utf-8")
    block = src[src.index("static let knownMisspellings"):]
    block = block[block.index("= [") + 3:]
    return dict(re.findall(r'"([^"]+)": "([^"]+)"', block[:block.index("]")]))


KNOWN_MISSPELLINGS = _known_misspellings()   # KhmerAutocorrect.knownMisspellings


def standardize(run, segs, settled=False):
    """KhmerAutocorrect.standardize: each known misspelling made standard,
    anywhere in the run, as whole segments; each fix one known segment. As
    you type, only where a whole segment follows. (run, segs)."""
    last = len(segs) - (3 if settled else 1)
    out, i = [], 0
    while i < len(segs):
        for k in range(min(MAX_MERGED, len(segs) - i), 0, -1):
            span = "".join(t for t, _ in segs[i:i + k])
            fix = KNOWN_MISSPELLINGS.get(span, "")
            rest = "".join(t for t, _ in segs[i + k:])
            if i + k - 1 <= last and fix and not (fix.startswith(span) and rest.startswith(fix[len(span):])):
                out.append((fix, False))
                i += k
                break
        else:
            out.append(segs[i])
            i += 1
    if out == segs:
        return run, segs
    head = run[:len(run) - sum(len(t) for t, _ in segs)]
    return head + "".join(t for t, _ in out), out


def prepare(lex, run, exclude=None, settled=False):
    """AkkharaCorrector.khmerAutocorrection before correctRun: `run` mended,
    then standardized. (run, segs)."""
    run = mend(lex, run, exclude)
    return standardize(run, segments(lex, run, exclude), settled)


def looks_same(text):
    """`text` with the mends that render the same applied (េី, េា, ំា, ំុ):
    such a mend changes nothing the user sees, so it's neither a fix nor an
    error. Moving a vowel after its subscript does show."""
    return (canonical(text).replace("េី", "ើ").replace("េា", "ោ")
            .replace("ំា", "ាំ").replace("ំុ", "ុំ"))


def fold(text):
    """KhmerAutocorrect.fold: spelling variants that are both correct."""
    return text.replace("្ដ", "្ត").replace("ឲ", "ឱ")


class Lexicon:
    def __init__(self, path=None):
        self._search_cache, self.segment_cache = {}, {}
        conn = sqlite3.connect(str(path or config.SQLITE_PATH))
        rows = conn.execute("SELECT keyword, count, gram FROM ngram WHERE lang = ?", (KHMER,))
        self.grams = {1: {}, 2: {}, 3: {}}
        for keyword, count, gram in rows:
            self.grams[gram][keyword] = count
        conn.close()
        self.counts = {w: c for w, c in self.grams[1].items() if w != "<s>"}
        # AkkharaCorrector's tree: known misspellings too (candidates maps them).
        self.words = list(self.counts) + [w for w in KNOWN_MISSPELLINGS if w not in self.counts]
        self.max_word = min(max(len(w) for w in self.words), 24)
        self.log_total = math.log(max(sum(self.counts.values()), 1))
        self.folded = {}
        for w in self.words:
            self.folded.setdefault(fold(w), set()).add(w)
        # AkkharaCorrector: KhmerWords.txt joins the known spellings, not the words.
        for w in open(KHMER_WORDS, encoding="utf-8").read().split():
            self.folded.setdefault(fold(w), set()).add(w)

    def count(self, word, exclude):
        return 0 if word == exclude else self.counts.get(word, 0)

    def segment_count(self, word, exclude):
        """AkkharaCorrector's segmenter counts: known misspellings read as
        words too, counted as their standard form."""
        if word in KNOWN_MISSPELLINGS and word not in self.counts:
            return self.count(KNOWN_MISSPELLINGS[word], exclude) or 1
        return self.count(word, exclude)

    def search(self, query, exclude):
        """BKTree.search(query, tolerance: SEARCH_TOLERANCE). Plain Levenshtein
        never exceeds the keyboard-aware distance, so it's a safe prefilter.
        Memoized: typing simulations ask the same queries keystroke after
        keystroke."""
        key = (query, exclude)
        if key not in self._search_cache:
            self._search_cache[key] = self._search(query, exclude)
        return self._search_cache[key]

    def _search(self, query, exclude):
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


def is_dependent(ch):
    """KhmerAutocorrect.isDependent: a vowel sign, mark or coeng, which
    belongs to the letter before it; no word starts with one."""
    return "\u17B6" <= ch <= "\u17D3" or ch == "\u17DD"


def segments(lex, run, exclude):
    key = (run, exclude)
    if key not in lex.segment_cache:
        lex.segment_cache[key] = _segments(lex, run, exclude)
    return lex.segment_cache[key]


def _segments(lex, run, exclude):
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
            c = lex.segment_count(s[i:i + length], exclude)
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


def next_probability(lex, word, next_word):
    """KhmerAutocorrect's right context: stupid-backoff P(next_word | word)
    (bigram, then 0.4 x unigram); 1 with no known word after the span."""
    if next_word is None:
        return 1.0
    bi = lex.grams[2].get(f"{word} {next_word}")
    single = lex.grams[1].get(word)
    if bi and single:
        return bi / single
    return 0.4 * lex.counts.get(next_word, 0) / lex.grams[1]["<s>"]


def candidates(lex, run, prev_one, prev_two, exclude=None, segs=None, next_word=None):
    """KhmerAutocorrect.analyze: None when the run's tail is fine,
    else (ill_formed, [(span, word, distance, count, context_probability)]).
    Well-formedness is judged on the whole tail the spans are drawn from:
    a chunk alone (a dangling ិ) can be ill-formed inside a fine word.
    `segs` is the run's segmentation (default: segment it); `next_word`,
    the known word typed after it, if any."""
    segs = segments(lex, run, exclude) if segs is None else segs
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
        if splits_subscript(run, span) or is_dependent(span[0]):
            continue
        before = context[:len(context) - k]
        p1, p2 = before[-2], before[-1]
        for word, d in lex.search(normalize(span), exclude):
            word = KNOWN_MISSPELLINGS.get(word, word)   # ដុល្លា stands for ដុល្លារ
            out.append((span, word, d, lex.count(word, exclude),
                        context_probability(lex, word, p1, p2) * next_probability(lex, word, next_word)))
    tail_len = sum(len(t) for t, _ in segs[-MAX_MERGED:])
    tail_text = run[syllable_start(run, len(run) - tail_len):]
    return not is_well_formed(tail_text), out


def decide(cands, min_scalars, min_count, margin, d2_min_scalars, edit_penalty, ill_margin, slip_gate=None):
    """KhmerAutocorrect.decide: (span, word) or None. A candidate scores
    P(word | context) x the channel (a noisy channel): learned slips
    (`channel`, with `slip_gate`), else edit_penalty^distance. A span that
    isn't well-formed Khmer can't be an unknown word, so it needs only
    `ill_margin` and may be two edits away."""
    if not cands:
        return None
    ill, cands = cands
    if not cands:
        return None
    best = {}
    for span, word, d, count, ctx in cands:
        # With learned slips, d becomes the effective distance: log(channel) / log(edit_penalty).
        ch = channel(span, word, edit_penalty) if slip_gate is not None and SLIPS else edit_penalty ** d
        s = ctx * ch
        if slip_gate is not None and SLIPS:
            d = math.log(ch) / math.log(edit_penalty)
        if word not in best or s > best[word][0]:
            best[word] = (s, span, d, count)
    ranked = sorted(best.items(), key=lambda kv: -kv[1][0])
    word, (s, span, d, count) = ranked[0]
    if s <= 0:
        return None   # no evidence, and it would "win" a tie with another zero
    # Truncating the span is how an unknown compound (តិណ|ជាតិ), a
    # reduplication (នៅៗ) or the next word's first letters look, not a typo.
    if span.startswith(word) or span.endswith(word):
        return None
    if count < min_count or len(span) < min_scalars:
        return None
    if not ill and (d > slip_gate + 1e-9 if slip_gate is not None and SLIPS else d > 1 and len(span) < d2_min_scalars):
        return None
    if len(ranked) > 1 and s < (ill_margin if ill else margin) * ranked[1][1][0]:
        return None
    return span, word


def run_choices(lex, run, prev_one, prev_two, exclude=None, settled=False):
    """KhmerAutocorrect.correctRun's lookups, which don't depend on the
    thresholds: for each unknown segment u, the candidates as if space were
    pressed right after it (e = u) and after the segment that follows it
    (e = u + 1), as [(end offset in run, candidates)] per segment. An
    unknown chunk with another one within the next two segments is the same
    misspelled word (ឆ្|នា|ា), judged at its last chunk. The run is
    prepared first (correct_run gets the prepared run).

    `settled`: as you type, before any space. The last segment is the word
    being typed and is never touched; a chunk is judged only once a whole
    segment follows its span (e <= n - 3), so always with the stricter
    inside-the-run margins, and the reach counts back from the typed word."""
    run, segs = prepare(lex, run, exclude, settled)
    n = len(segs)
    ends = list(itertools.accumulate((len(t) for t, _ in segs),
                                     initial=len(run) - sum(len(t) for t, _ in segs)))[1:]
    def after(e):
        return segs[e + 1][0] if RIGHT_CONTEXT and e + 1 < n and not segs[e + 1][1] else None

    last = n - 3 if settled else n - 1          # the last segment a span may end at
    reach = n - 1 - MAX_REACH if settled else n - MAX_REACH
    return [[(ends[e], candidates(lex, run[:ends[e]], prev_one, prev_two, exclude, segs[:e + 1], after(e)))
             for e in (u, u + 1) if e <= last and not (e + 1 < n and segs[e + 1][0].startswith("\u17D2"))]
            for u, (_, unknown) in enumerate(segs)
            if unknown and u >= reach and not any(segs[j][1] for j in range(u + 1, min(u + 1 + UNKNOWN_WITHIN, n)))]


def type_out(lex, typed, prev_one, prev_two, params, exclude=None):
    """`typed` as the keyboard leaves it when typed one scalar at a time:
    after each, the settled typos are fixed in place (run_choices settled),
    and the typing goes on from the fixed text; then space corrects the
    run's end as usual."""
    text = ""
    for ch in typed:
        text += ch
        choices = run_choices(lex, text, prev_one, prev_two, exclude, settled=True)
        mended = mend(lex, text, exclude)
        standard = prepare(lex, text, exclude, settled=True)[0]
        fixed = correct_run(standard, choices, params) if choices else standard
        # Only a fix that shows; a mend alone waits for space.
        if fixed != mended and looks_same(fixed) != looks_same(text):
            text = fixed
    return correct_run(prepare(lex, text, exclude)[0], run_choices(lex, text, prev_one, prev_two, exclude), params)


def correct_run(run, choices, params):
    """KhmerAutocorrect.correctRun: the run with every typo fixed, left to
    right. Each unknown chunk is judged by `decide` as if space were pressed
    after it or after the next segment; when both fire differently it's left
    alone. Inside the run, where the word's end is a guess, the margins are
    `mid_scale` times stricter. A fix never reaches back into an earlier one.
    `run` is the mended run (mend), as run_choices judged it."""
    base = {k: v for k, v in params.items() if k != "mid_scale"}
    mid = dict(base, margin=base["margin"] * params["mid_scale"],
               ill_margin=base["ill_margin"] * params["mid_scale"])
    out, done = "", 0          # text before `done` is final
    for options in choices:
        fixes = set()
        for end, cands in options:
            result = decide(cands, **(base if end == len(run) else mid))
            if result is not None and end - len(result[0]) >= done:
                fixes.add((end - len(result[0]), end, result[1]))
        if len({run[:start] + word + run[end:] for start, end, word in fixes}) != 1:
            continue
        start, end, word = fixes.pop()
        out += run[done:start] + word
        done = end
    return out + run[done:]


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


def text_trigrams(lex, path, n, seed):
    """`n` (prev_one, prev_two, word) drawn uniformly from the positions of a
    held-out file (tools/khmer_ngrams/build.py --heldout: one segmented
    sentence per line) whose word is in the dictionary. Text no database
    counted makes databases comparable on the same samples."""
    rng = random.Random(seed)
    out, seen = [], 0
    with gzip.open(path, "rt", encoding="utf-8") as f:
        for line in f:
            tokens = ["<s>", "<s>"] + line.split()
            for i in range(2, len(tokens)):
                if not is_word(tokens[i]) or tokens[i] not in lex.counts:
                    continue
                seen += 1
                item = (tokens[i - 2], tokens[i - 1], tokens[i])
                if len(out) < n:
                    out.append(item)
                elif (j := rng.randrange(seen)) < n:
                    out[j] = item
    return out


def real_samples(path, half):
    """Real typos mined by tools/khmer_ngrams/mine_typos.py, as "real"
    samples: the run as typed, as meant, and its context. `half` 0 or 1 keeps
    one half, split by misspelling, so a threshold tuned on one half is
    tested on misspellings it never saw."""
    out = []
    for line in open(path, encoding="utf-8"):
        typed, intended, span, _word, _kind, o1, o2 = line.rstrip("\n").split("\t")
        if zlib.crc32(span.encode()) % 2 == half:
            out.append(("real", typed, intended, o1, o2, None))
    return out


def build_samples(lex, n, seed, text=None):
    """[(condition, run, intended_text, prev_one, prev_two, exclude)], the
    words drawn from the trigram table by count, or from held-out `text`."""
    rng = random.Random(seed)
    if text:
        picks = [(t, 1) for t in text_trigrams(lex, text, n, seed)]
        # The rare words differ between databases: draw them apart, so the
        # typos stay the same samples.
        rare_rng = random.Random(seed + 1000)
    else:
        tris = [(k.split(" "), c) for k, c in lex.grams[3].items()]
        tris = [(p, c) for p, c in tris if len(p) == 3 and is_word(p[2]) and p[2] in lex.counts]
        picks = rng.choices(tris, weights=[c for _, c in tris], k=n)
        rare_rng = rng
    rare = [w for w, c in lex.counts.items() if c <= 20 and len(w) >= 2]
    samples = []
    def is_typo(noisy, word):
        return noisy != word and noisy not in lex.counts and fold(noisy) not in lex.folded

    for (p1, p2, word), _ in picks:
        g1 = p1 if is_word(p1) else ""
        glued = g1 + (p2 if is_word(p2) else "")
        # Context outside the run: the n-gram tokens for what precedes it.
        o1, o2 = ("<s>", "<s>")
        samples.append(("clean", glued + word, glued + word, o1, o2, None))
        noisy = khmer_typo(word, rng)
        if is_typo(noisy, word):
            samples.append(("typo", glued + noisy, glued + word, o1, o2, None))
        held = rare_rng.choice(rare)
        samples.append(("heldout", glued + held, glued + held, o1, o2, held))
        # The same, but in the middle of the run: Khmer runs on without
        # spaces, so space usually comes several words after a typo.
        if is_word(p2):
            noisy = khmer_typo(p2, rng)
            if is_typo(noisy, p2):
                samples.append(("typo_mid", g1 + noisy + word, glued + word, o1, o2, None))
            samples.append(("heldout_mid", g1 + held + word, g1 + held + word, o1, o2, held))
    return samples


def precompute(lex, samples):
    return [(cond, run, intended, prepare(lex, run, exclude)[0], run_choices(lex, run, o1, o2, exclude))
            for cond, run, intended, o1, o2, exclude in samples]


CONDITIONS = ("clean", "heldout", "heldout_mid", "typo", "typo_mid", "real")


def evaluate_typing(lex, samples, params):
    """`evaluate`, with each sample typed out one scalar at a time (type_out)
    instead of corrected once at the end."""
    stats = {c: {"n": 0, "changed": 0, "fixed": 0, "wrong": 0} for c in CONDITIONS}
    for cond, run, intended, o1, o2, exclude in samples:
        s = stats[cond]
        s["n"] += 1
        text = type_out(lex, run, o1, o2, params, exclude)
        if looks_same(text) == looks_same(run):
            continue
        s["changed"] += 1
        s["fixed" if normalize(fold(text)) == normalize(fold(intended)) else "wrong"] += 1
    return stats


def evaluate(pre, params):
    stats = {c: {"n": 0, "changed": 0, "fixed": 0, "wrong": 0} for c in CONDITIONS}
    for cond, run, intended, mended, choices in pre:
        s = stats[cond]
        s["n"] += 1
        text = correct_run(mended, choices, params)
        if looks_same(text) == looks_same(run):
            continue
        s["changed"] += 1
        # Mending other spots too is right: compare as normalized.
        if normalize(fold(text)) == normalize(fold(intended)):
            s["fixed"] += 1
        else:
            s["wrong"] += 1
    return stats


def pct(a, b):
    return 100.0 * a / b if b else 0.0


def passes(stats, slack=1.0):
    """The ship gate; tuning uses slack 0.7 so the pick has headroom."""
    return (pct(stats["clean"]["changed"], stats["clean"]["n"]) <= 0.1 * slack
            and all(pct(stats[h]["changed"], stats[h]["n"]) <= 2.0 * slack for h in ("heldout", "heldout_mid"))
            and all(pct(stats[t]["wrong"], stats[t]["n"]) <= 1.0 * slack for t in ("typo", "typo_mid")))


def fixed_score(stats):
    """What tuning maximises: typos fixed, at the end of the run or inside it."""
    return sum(stats[t]["fixed"] for t in ("typo", "typo_mid"))


def report(label, stats):
    c = stats["clean"]
    parts = [f"clean changed {pct(c['changed'], c['n']):.2f}% (n={c['n']})"]
    for h in ("heldout", "heldout_mid"):
        parts.append(f"{h} changed {pct(stats[h]['changed'], stats[h]['n']):.2f}%")
    for t in ("typo", "typo_mid", "real"):
        if not stats[t]["n"]:
            continue
        parts.append(f"{t} fixed {pct(stats[t]['fixed'], stats[t]['n']):.1f}% "
                     f"wrong {pct(stats[t]['wrong'], stats[t]['n']):.2f}% (n={stats[t]['n']})")
    print(f"{label}: " + " | ".join(parts) + f" | gate {'PASS' if passes(stats) else 'FAIL'}")


PARITY_FIXTURE = REPO / "AkkharaKeyboardTests" / "KhmerAutocorrectParity.json"


def export_parity(lex, n=400, seed=7):
    """Cases the Swift decision must reproduce on the real dictionary: runs
    with something to mend or an unknown chunk to decide, the segmentations
    this script used (of the mend windows and of the mended run), and the run
    as corrected. Held-out rows are skipped (the Swift test can't remove a
    word)."""
    cases = []
    for cond, run, _, o1, o2, exclude in build_samples(lex, n, seed):
        if exclude is not None:
            continue
        windows = {}

        def segment(text):
            windows[text] = segments(lex, text, None)
            return windows[text]

        mended = mend(lex, run, segment=segment)
        choices = run_choices(lex, run, o1, o2)
        settled = run_choices(lex, run, o1, o2, settled=True)
        if not choices and not settled and mended == run:
            continue
        cases.append({"run": run, "prevOne": o1, "prevTwo": o2,
                      "windows": {k: [[t, u] for t, u in v] for k, v in windows.items()},
                      "segments": [[t, u] for t, u in segments(lex, mended, None)],
                      "corrected": correct_run(prepare(lex, run)[0], choices, SHIPPED),
                      "settledCorrected": correct_run(prepare(lex, run, settled=True)[0], settled, SHIPPED)})
    PARITY_FIXTURE.write_text(json.dumps(cases, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    fixed = sum(c["corrected"] != c["run"] for c in cases)
    print(f"wrote {len(cases)} cases ({fixed} corrected) to {PARITY_FIXTURE}")


REVIEW = Path(__file__).with_name("khmer_typo_review.tsv")


def evaluate_review(lex, params, path=REVIEW):
    """Mined typos a native speaker checked (khmer_typo_review.tsv), typed
    out as you type, per round (the first, a sample; the second, cases the
    keyboard was borderline on; then the user's own, from the typing log): of
    those whose proposed fix is right, how many get it (fixed), get
    something else (wrong) or stay (missed); of those whose proposal is
    wrong, how many are still changed."""
    n = lambda t: normalize(looks_same(canonical(t)))
    out = Counter()
    for row in csv.DictReader(open(path, encoding="utf-8"), delimiter="\t"):
        run, span, verdict = row["run"], row["typed"], row["verdict"]
        if verdict not in ("yes", "no"):
            continue
        group = row["kind"].split(":")[0] if row["kind"].startswith(("borderline", "log")) else "sample"
        typed = type_out(lex, run, row["prev_one"], row["prev_two"], params)
        i = run.find(span)
        head, tail = n(run[:i]), n(run[i + len(span):])
        t = n(typed)
        middle = t[len(head):len(t) - len(tail)] if t.startswith(head) and t.endswith(tail) else None
        if middle is None:   # something else in the run was fixed too: look for the spot itself
            fix, typo = n(row["proposed"]), n(span)
            middle = row["proposed"] if fix in t and (typo not in t or typo in fix) else span if typo in t else None
            middle = middle and n(middle)
        if verdict == "yes":
            out[group, "yes fixed" if middle == n(row["proposed"]) and typed != run
                else "yes missed" if typed == run or middle == n(span) else "yes wrong"] += 1
        else:
            out[group, "no left" if typed == run or middle == n(span) else "no changed"] += 1
    for group in [g for g in ("sample", "borderline", "log") if any(k[0] == g for k in out)]:
        yes = sum(out[group, k] for k in ("yes fixed", "yes missed", "yes wrong"))
        no = out[group, "no left"] + out[group, "no changed"]
        print(f"reviewed typos ({group}): fixed {out[group, 'yes fixed']}/{yes}, wrong {out[group, 'yes wrong']}, "
              f"missed {out[group, 'yes missed']}; wrong proposals still changed {out[group, 'no changed']}/{no}")
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--n", type=int, default=3000)
    parser.add_argument("--db", help="akkhara.sqlite to evaluate (default: the keyboard's)")
    parser.add_argument("--text", help="draw the words from this held-out file, not the trigram table")
    parser.add_argument("--as-you-type", action="store_true",
                        help="type each sample out a scalar at a time, fixing settled typos as it goes")
    parser.add_argument("--real", help="also score real typos mined by tools/khmer_ngrams/mine_typos.py "
                                       "(dev half when tuning, test half otherwise)")
    parser.add_argument("--tune", action="store_true")
    parser.add_argument("--review", action="store_true", help=f"score {REVIEW.name} only")
    parser.add_argument("--export-parity", action="store_true",
                        help=f"write {PARITY_FIXTURE.relative_to(REPO)} for KhmerAutocorrectTests")
    args = parser.parse_args()

    lex = Lexicon(args.db)
    if args.export_parity:
        export_parity(lex)
        return
    if args.review:
        evaluate_review(lex, SHIPPED)
        return
    test = precompute(lex, build_samples(lex, args.n, seed=2, text=args.text)
                      + (real_samples(args.real, 1) if args.real else []))
    if args.as_you_type:
        samples = (build_samples(lex, args.n, seed=2, text=args.text)
                   + (real_samples(args.real, 1) if args.real else []))
        report(f"as you type {SHIPPED}", evaluate_typing(lex, samples, SHIPPED))
        return
    if not args.tune:
        report(f"shipped {SHIPPED}", evaluate(test, SHIPPED))
        return

    dev = precompute(lex, build_samples(lex, args.n, seed=1, text=args.text)
                     + (real_samples(args.real, 0) if args.real else []))
    grid = dict(min_scalars=[2, 3], min_count=[20, 50],
                margin=[10.0, 20.0, 50.0], d2_min_scalars=[6, 99],
                edit_penalty=[0.03, 0.1, 0.3], ill_margin=[5.0, 10.0, 30.0],
                mid_scale=[1.0, 2.0, 3.0, 5.0, 10.0])
    best = None
    for values in itertools.product(*grid.values()):
        params = dict(zip(grid, values))
        stats = evaluate(dev, params)
        if not passes(stats, slack=0.7):
            continue
        fixed = fixed_score(stats)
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
