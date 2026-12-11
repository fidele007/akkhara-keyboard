#!/usr/bin/env python3
"""Regenerate AkkharaKit/emoji-keywords.tsv from CLDR's English and Khmer
emoji annotations, for the emoji the suggestion bar offers for a typed word:

    base=https://raw.githubusercontent.com/unicode-org/cldr/main/common/annotations
    curl -s $base/en.xml >| /tmp/en.xml && curl -s $base/km.xml >| /tmp/km.xml
    tools/make_emoji_keywords.py /tmp/en.xml /tmp/km.xml >| AkkharaKit/emoji-keywords.tsv

Only emoji in AkkharaKit/emoji.tsv are kept, written as it writes them (with
their presentation selectors). A keyword's emoji are ranked: a hand-picked
favourite for a few everyday words (PREFERRED), the one it names ("cat" → 🐈),
those with it in their name, shortest name first ("beer" → 🍺 beer mug), then
those with the fewest keywords (the most specific), then the keyboard's order.
Flags also take their country's one-word English name.

CLDR's keywords include everyday words ("not" → 🚫, "one" → 🕐, មិន → 🙅),
so a word is kept only when PREFERRED picks an emoji for it or, otherwise,
it isn't in STOPWORDS and: it is specific (of at most three emoji, and four
letters or more in English, three characters in Khmer); or, in English, a word of an emoji's name starts with
it ("smirk" → smirking) and it is three letters or more; in Khmer, whose names are unspaced, it is an emoji's name. A keyword shared by
more than TOO_COMMON emoji ("face", "animal") and naming none is dropped.
Khmer phrases also give each word they're made of (see segment()).
Output: "<keyword>\t<emoji> <emoji>…", at most three emoji, lowercased.
"""
import math
import re
import sqlite3
import sys
import unicodedata
import xml.etree.ElementTree as ET
from pathlib import Path

MAX_EMOJI = 5
# A word of a Khmer phrase is kept when the keyboard's dictionary counts it at
# most RARE_PIECE times, or at most MAX_PIECE_COUNT if it is specific.
RARE_PIECE = 4000
MAX_PIECE_COUNT = 6000
TOO_COMMON = 40
# Everyday words whose CLDR matches tie or miss ("love" is a keyword of 29).
PREFERRED = {
    "love": "❤", "heart": "❤", "happy": "😊", "smile": "😊", "sad": "😢",
    "lol": "😂", "haha": "😂", "laugh": "😂", "cry": "😭", "kiss": "😘",
    "party": "🥳", "money": "💰", "thanks": "🙏", "ok": "👌", "okay": "👌",
    "coffee": "☕", "ស្រឡាញ់": "❤", "បេះដូង": "❤", "សើច": "😂", "ផ្កា": "🌸",
    "កាហ្វេ": "☕", "sleep": "😴", "shake": "🤝",
    # Words CLDR ties between several emoji, so the lead one was arbitrary.
    "oh": "😮", "whoa": "😮", "sorry": "🙇", "help": "🆘", "wait": "✋", "father": "👨", "dad": "👨",
    "mother": "👩", "mom": "👩", "bad": "👎", "hello": "👋", "ask": "🙋", "dead": "💀", "death": "💀",
    "job": "💼", "friends": "🧑‍🤝‍🧑", "hope": "🤞", "eat": "🍽", "dinner": "🍽", "music": "🎵",
    "young": "🧒", "doctor": "🩺", "dr": "🩺", "hurt": "🤕", "whatever": "🤷", "fine": "👌",
    "sure": "👌", "talk": "💬", "sick": "🤒", "break": "💔", "funny": "😂", "drive": "🚗",
    "old": "🧓", "think": "🤔",
    # Base forms of CLDR's inflected keywords ("dancing", "hugging"), which the bar would miss.
    "dance": "💃", "hug": "🤗", "thank": "🙏", "cheer": "📣", "bike": "🚴", "camp": "🏕",
    "sail": "⛵", "shop": "🛒", "flirt": "🫦", "annoy": "😖", "confuse": "😕", "relax": "😌",
    "bore": "🥱", "shock": "😲", "exhaust": "😮‍💨", "read": "📚", "win": "🏆", "lose": "😞",
    "pay": "💰", "meet": "🤝", "drool": "🤤", "tip": "💁", "marry": "💍", "hatch": "🐣",
    "pout": "😾", "warn": "⚠", "thought": "💭", "sock": "🧦", "drug": "💊", "number": "🔢",
    "ស្រី": "👩", "ស្ត្រី": "👩", "នារី": "👩", "មុខ": "🙂", "ទឹក": "💧", "កូន": "👶", "សារ": "💬",
    "ជំងឺ": "🤒", "មនុស្ស": "🧑", "ដៃ": "✋", "ថត": "📸", "បាល់": "⚽", "ប្រាក់": "💰", "លុយ": "💰",
    "អាហារ": "🍽", "បញ្ហា": "⚠", "ពេទ្យ": "🩺", "ស្លាប់": "💀", "ដើរ": "🚶", "ទីក្រុង": "🏙",
    "ចាស់": "🧓", "សត្វ": "🐾", "ស្នេហ៍": "💕", "ស្នេហា": "💕", "សក់": "💇", "ឈឺ": "🤒",
    "ក្រហម": "🔴", "បារាំង": "🇫🇷",
}
PREFERRED = {word: emoji.replace("\ufe0f", "") for word, emoji in PREFERRED.items()}
# Words typed too often, in other senses, to be offered an emoji.
STOPWORDS = set("""
    and the that this with for not you who what where when why how which one two
    three four five six seven eight nine ten eleven twelve can new out over off
    first last back well see set go get got come keep open right left high long
    do know like តែ លើ ទី ទទួល fall stand row push pop rule equal feed waste
    big small little full side part place point case change move real care hit
    take taking getting looking look play end next once again here there under
    down way day time work home world good great later
    លា នេះ នោះ មិន មួយ ពីរ បួន អ្នក ឱ្យ ល្អ ចូល ចេញ ចាប់ កាន់ ពេញ លើក ទៅលើ ថ្ងៃ លេង លេខ
    កើត ដើម ធាតុ ពណ៌ ដុំ ភេទ
""".split())

tsv = Path(__file__).resolve().parent.parent / "AkkharaKit" / "emoji.tsv"
order = {}  # emoji without selectors → (index, emoji as the catalog writes it)
flags = {}  # one-word country name → its flag
for line in tsv.read_text(encoding="utf-8").splitlines():
    fields = line.split("\t")
    if len(fields) >= 3:
        order.setdefault(fields[0].replace("️", ""), (len(order), fields[0]))
        if fields[2].startswith("flag: ") and " " not in fields[2][6:]:
            flags[fields[2][6:].lower()] = fields[0].replace("️", "")

# Khmer has no spaces, so a phrase is split into the dictionary's words by the
# likeliest segmentation; a word it doesn't know stays inside the pieces around it.
# ponytail: misses words the dictionary lacks; use a real segmenter if that matters.
db = sqlite3.connect(Path(__file__).resolve().parent.parent / "AkkharaKeyboardExtension" / "akkhara.sqlite")
counts = dict(db.execute("SELECT keyword, count FROM ngram WHERE gram = 1 AND lang = 0"))
LOG_TOTAL = math.log(sum(counts.values()))
UNKNOWN = -LOG_TOTAL - 2  # per unknown cluster, rarer than any word

def cluster_starts(text):
    """Where each cluster of `text` starts, then its end: not a vowel sign or other mark, and not after a coeng."""
    return [i for i, c in enumerate(text)
            if i == 0 or not (unicodedata.category(c) in ("Mn", "Mc") or text[i - 1] == "\u17d2")] + [len(text)]

def segment(text, whole=True):
    """The dictionary words `text` is most likely made of, in order; not
    `text` itself as one word unless `whole`."""
    starts = cluster_starts(text)
    best = {0: (0.0, [])}
    for a, i in enumerate(starts):
        if i not in best:
            continue
        score, words = best[i]
        for b in range(a + 1, min(a + 13, len(starts))):
            j, piece = starts[b], text[i:starts[b]]
            word = counts.get(piece) if whole or piece != text else None
            candidate = (score + (math.log(word) - LOG_TOTAL if word else UNKNOWN * (b - a)),
                         words + [piece] if word else words)
            if j not in best or candidate[0] > best[j][0]:
                best[j] = candidate
    return best[len(text)][1]

inflected = {}  # keyword → {emoji: rank} for emoji whose name has the keyword inflected
pieces = {}  # keyword → {emoji: rank}, for the words of Khmer phrases
# keyword → {emoji: (not preferred, not named, not in name, name words, keywords, index)}
keywords = {}
for path in sys.argv[1:]:
    names, words = {}, {}
    for node in ET.parse(path).getroot().iter("annotation"):
        cp = node.get("cp", "").replace("️", "")
        if cp not in order:
            continue
        terms = [t.strip().lower() for t in (node.text or "").split("|") if t.strip()]
        if node.get("type") == "tts":
            names[cp] = terms[0] if terms else ""
        else:
            words[cp] = terms
    for cp, terms in words.items():
        name = names.get(cp, "")
        name_words = re.split(r"[^\w]+", name)
        # "kiss" also offers 😗 😙 😚, named "kissing face" (the name's first word inflected: -s, -es, -ing).
        if path == sys.argv[1]:
            for word in name_words[:1]:
                for ending in ("s", "es", "ing"):
                    for stem in {word.removesuffix(ending), word.removesuffix(ending) + "e"}:
                        if word.endswith(ending) and stem.isalpha() and len(stem) >= 4 and stem != name:
                            inflected.setdefault(stem, {})[order[cp][1]] = (True, True, False) + (len(name_words), len(terms), order[cp][0], False)
        for term in set(terms) | {name}:
            # Single words only: the bar matches the word being typed.
            if (not term or re.search(r"\s", term) or not any(c.isalpha() for c in term)
                    or any(unicodedata.category(c).startswith("P") for c in term)):
                continue
            rank = (PREFERRED.get(term) != cp, name != term, term not in name_words,
                    len(name_words), len(terms), order[cp][0],
                    not any(w.startswith(term.removesuffix("e")) for w in name_words))
            keywords.setdefault(term, {})[order[cp][1]] = rank
            if not term.isascii():
                for piece in {*segment(term), *segment(term, whole=False)}:
                    if piece != term and len(cluster_starts(piece)) > 2:
                        pieces.setdefault(piece, {})[order[cp][1]] = (True, True, True) + rank[3:6] + (True,)
for term, cp in PREFERRED.items():
    keywords.setdefault(term, {})[order[cp][1]] = (False, False, False, 0, 0, order[cp][0], False)
for country, cp in flags.items():
    keywords.setdefault(country, {})[order[cp][1]] = (True, False, False, 0, 0, order[cp][0], False)

for term in sorted(keywords.keys() | pieces.keys()):
    own = keywords.get(term, {})
    ranks = {**pieces.get(term, {}), **own}
    ranked = sorted(ranks, key=lambda e: (e not in own, ranks[e]))
    # Emoji the word is preferred for or names, then those whose name inflects it, then the rest.
    extra = {e: r for e, r in inflected.get(term, {}).items() if e in own}
    if extra:
        lead = lambda e: e in own and (not own[e][0] or not own[e][1])
        ranked = sorted(ranks, key=lambda e: (not lead(e), e not in extra, ranks[e]))
    keep = False
    if own:
        ranked_own = sorted(own, key=own.get)
        preferred, not_named = own[ranked_own[0]][:2]
        not_in_name = own[ranked_own[0]][6]
        # A keyword naming at most MAX_EMOJI emoji is specific enough to be kept.
        specific = len(own) <= MAX_EMOJI and (len(term) >= 4 and term.isalpha() if term.isascii() else len(term) >= 3)
        keep = not (len(own) > TOO_COMMON and not_named) and not (
            preferred and (term in STOPWORDS or not specific and (not_in_name or len(term) < 3 if term.isascii() else not_named)))
    # A word of a Khmer phrase, unless everyday.
    if not keep and term in pieces:
        keep = (len(term) >= 3 and term not in STOPWORDS and len(ranks) <= TOO_COMMON
                and (counts[term] <= RARE_PIECE or counts[term] <= MAX_PIECE_COUNT and len(ranks) <= MAX_EMOJI))
    if keep:
        print(f"{term}\t{' '.join(ranked[:MAX_EMOJI])}")
