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
Output: "<keyword>\t<emoji> <emoji>…", at most three emoji, lowercased.
"""
import re
import sys
import unicodedata
import xml.etree.ElementTree as ET
from pathlib import Path

MAX_EMOJI = 3
TOO_COMMON = 40
# Everyday words whose CLDR matches tie or miss ("love" is a keyword of 29).
PREFERRED = {
    "love": "❤", "heart": "❤", "happy": "😊", "smile": "😊", "sad": "😢",
    "lol": "😂", "haha": "😂", "laugh": "😂", "cry": "😭", "kiss": "😘",
    "party": "🥳", "money": "💰", "thanks": "🙏", "ok": "👌", "okay": "👌",
    "coffee": "☕", "ស្រឡាញ់": "❤", "បេះដូង": "❤", "សើច": "😂", "ផ្កា": "🌸",
    "កាហ្វេ": "☕", "sleep": "😴", "shake": "🤝",
}
# Words typed too often, in other senses, to be offered an emoji.
STOPWORDS = set("""
    and the that this with for not you who what where when why how which one two
    three four five six seven eight nine ten eleven twelve can new out over off
    first last back well see set go get got come keep open right left high long
    fall stand row push pop rule equal feed waste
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
        for term in set(terms) | {name}:
            # Single words only: the bar matches the word being typed.
            if (not term or re.search(r"\s", term) or not any(c.isalpha() for c in term)
                    or any(unicodedata.category(c).startswith("P") for c in term)):
                continue
            rank = (PREFERRED.get(term) != cp, name != term, term not in name_words,
                    len(name_words), len(terms), order[cp][0],
                    not any(w.startswith(term.removesuffix("e")) for w in name_words))
            keywords.setdefault(term, {})[order[cp][1]] = rank
for term, cp in PREFERRED.items():
    keywords.setdefault(term, {})[order[cp][1]] = (False, False, False, 0, 0, order[cp][0], False)
for country, cp in flags.items():
    keywords.setdefault(country, {})[order[cp][1]] = (True, False, False, 0, 0, order[cp][0], False)

for term in sorted(keywords):
    ranked = sorted(keywords[term], key=keywords[term].get)
    preferred, not_named = keywords[term][ranked[0]][:2]
    not_in_name = keywords[term][ranked[0]][6]
    if len(ranked) > TOO_COMMON and not_named:
        continue
    # A keyword naming at most MAX_EMOJI emoji is specific enough to be kept.
    specific = len(ranked) <= MAX_EMOJI and (len(term) >= 4 and term.isalpha() if term.isascii() else len(term) >= 3)
    if preferred and (term in STOPWORDS or not specific and (not_in_name or len(term) < 3 if term.isascii() else not_named)):
        continue
    print(f"{term}\t{' '.join(ranked[:MAX_EMOJI])}")
