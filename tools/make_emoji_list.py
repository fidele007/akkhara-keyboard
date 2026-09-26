#!/usr/bin/env python3
"""Regenerate AkkharaKit/emoji.tsv from Unicode's emoji-test.txt:

    curl -s https://unicode.org/Public/emoji/latest/emoji-test.txt | tools/make_emoji_list.py >| AkkharaKit/emoji.tsv

Keeps fully-qualified emoji in the keyboard's order, drops the Component
group, and merges Smileys & Emotion with People & Body into one tab like the
iOS keyboard. Skin-tone variants aren't listed on their own: an emoji that has
all five with one tone throughout carries them for the long-press picker.
Output: a "<group>" line per tab, then
"<emoji>\t<emoji version>\t<name>[\t<5 variants, space-separated>\t<their newest version>]".
"""
import sys

MERGE = {"People & Body": "Smileys & Emotion"}
TONES = [chr(c) for c in range(0x1F3FB, 0x1F400)]

rows = []   # (group, emoji, version, name)
group = None
for line in sys.stdin:
    if line.startswith("# group:"):
        group = line.split(":", 1)[1].strip()
        group = MERGE.get(group, group)
    elif group != "Component" and "; fully-qualified" in line:
        emoji, rest = line.split("# ", 1)[1].split(" ", 1)
        version, name = rest.split(" ", 1)
        rows.append((group, emoji, float(version[1:]), name.strip()))

versions = {emoji: version for _, emoji, version, _ in rows}
# Characters that take a skin tone: those a tone follows somewhere.
bases = {e[i - 1] for _, e, _, _ in rows for i, c in enumerate(e) if c in TONES and i > 0}

def toned(emoji, tone):
    out, prev = [], ""
    for c in emoji:
        if c == "️" and prev in bases:
            continue   # the tone replaces the presentation selector
        out.append(c)
        if c in bases:
            out.append(tone)
        prev = c
    return "".join(out)

current = None
for group, emoji, version, name in rows:
    if any(t in emoji for t in TONES):
        continue
    if group != current:
        print(group)
        current = group
    variants = [toned(emoji, t) for t in TONES]
    if all(v in versions and v != emoji for v in variants):
        newest = max(versions[v] for v in variants)
        print(f"{emoji}\t{version:g}\t{name}\t{' '.join(variants)}\t{newest:g}")
    else:
        print(f"{emoji}\t{version:g}\t{name}")
