#!/usr/bin/env python3
"""Turn written-English downloads into plain text for build.py.

    python3 tools/latin_ngrams/extract_written.py c4   build/corpus/raw/c4-00000.json.gz   build/corpus/written_c4.txt.gz
    python3 tools/latin_ngrams/extract_written.py wiki build/corpus/raw/simplewiki.xml.bz2 build/corpus/written_wiki.txt.gz
    python3 tools/latin_ngrams/extract_written.py mail build/corpus/raw/enron.tar.gz       build/corpus/written_mail.txt.gz

One line of running prose per output line (text_tokens.sentences splits it
further). Each source is cut down to what a keyboard user types:

  c4    the web text as C4 filtered it; its lines already end in punctuation.
  wiki  article prose only: no templates, tables, links, references or lists.
  mail  each message's own words: no headers, quoted replies, forwards or
        signatures, and a message seen in several folders counts once.

--max-words stops a source after that many words; --keep samples sources
that are ordered (mail by mailbox) by keeping that share of documents, so a
capped run still spans the whole file.
"""
import argparse
import bz2
import gzip
import hashlib
import json
import random
import re
import sys
import tarfile
import xml.etree.ElementTree as ET

MIN_WORDS = 4


def prose_lines(text):
    """Lines of `text` that read as sentences: enough words, ending in punctuation."""
    for line in text.splitlines():
        line = " ".join(line.split())
        if len(line.split()) >= MIN_WORDS and line[-1] in ".!?\"')”»…":
            yield line


# -- C4 ---------------------------------------------------------------------

def c4_documents(path):
    with gzip.open(path, "rt", encoding="utf-8") as f:
        for line in f:
            yield json.loads(line)["text"]


# -- Simple English Wikipedia -------------------------------------------------

TEMPLATE = re.compile(r"\{\{[^{}]*\}\}")
TABLE = re.compile(r"\{\|.*?\|\}", re.S)
COMMENT = re.compile(r"<!--.*?-->", re.S)
REF = re.compile(r"<ref[^>]*?/>|<ref[^>]*>.*?</ref>", re.S)
TAG = re.compile(r"<[^>]+>")
FILE_LINK = re.compile(r"\[\[(?:File|Image|Category|Fichier|Catégorie|[a-z]{2,3}):[^\[\]]*(?:\[\[[^\]]*\]\][^\[\]]*)*\]\]", re.I)
LINK = re.compile(r"\[\[(?:[^|\]]*\|)?([^\]]*)\]\]")
URL = re.compile(r"\[https?://\S+(?: ([^\]]*))?\]")


def wiki_text(markup):
    """Article prose from wiki `markup`, one paragraph per line."""
    text = COMMENT.sub("", markup)
    text = REF.sub("", text)
    text = TABLE.sub("", text)
    for _ in range(5):                       # templates nest
        text = TEMPLATE.sub("", text)
    text = FILE_LINK.sub("", text)
    text = LINK.sub(r"\1", text)
    text = URL.sub(lambda m: m.group(1) or "", text)
    text = TAG.sub("", text).replace("'''", "").replace("''", "")
    # Headings, lists, indents and leftover markup lines are not prose.
    return "\n".join(line for line in text.splitlines()
                     if line and line[0] not in "=*#:;|{}!" and "[[" not in line and "{{" not in line)


def wiki_documents(path):
    with bz2.open(path, "rb") as f:
        for _, element in ET.iterparse(f):
            if element.tag.endswith("}page"):
                ns = element.find("{*}ns")
                text = element.find("{*}revision/{*}text")
                if ns is not None and ns.text == "0" and text is not None and text.text \
                        and not text.text.lstrip().upper().startswith("#REDIRECT"):
                    yield wiki_text(text.text)
                element.clear()


# -- Enron mail ---------------------------------------------------------------

CUT_FROM = re.compile(r"^(-{2,}\s*(original message|forwarded by)|_{5,}|on .{5,80} wrote:$|from: .+ \[mailto)", re.I)
HEADER = re.compile(r"^(from|to|cc|bcc|sent|subject|date|attachments?|importance):", re.I)


def mail_body(raw):
    """The words a message's author wrote, or "" when none survive."""
    _, _, body = raw.partition("\n\n")          # headers end at the first blank line
    kept = []
    for line in body.splitlines():
        stripped = line.strip()
        if CUT_FROM.match(stripped):
            break                                # everything after is quoted or forwarded
        if stripped.startswith(">") or HEADER.match(stripped) or stripped == "--":
            continue
        kept.append(stripped)
    # Mail is hard-wrapped at ~70 columns: join each paragraph's lines.
    return "\n".join(" ".join(p.split()) for p in "\n".join(kept).split("\n\n"))


def mail_documents(path, keep, seed=1):
    rng = random.Random(seed)
    seen = set()
    with tarfile.open(path, "r|gz") as tar:
        for member in tar:
            if not member.isfile() or rng.random() >= keep:
                continue
            raw = tar.extractfile(member).read().decode("utf-8", errors="replace")
            body = mail_body(raw)
            digest = hashlib.md5(" ".join(body.split()).encode()).digest()
            if body and digest not in seen:
                seen.add(digest)
                yield body


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("source", choices=["c4", "wiki", "mail"])
    parser.add_argument("input")
    parser.add_argument("output")
    parser.add_argument("--max-words", type=int, default=None)
    parser.add_argument("--keep", type=float, default=1.0, help="mail: share of messages to read")
    args = parser.parse_args(argv)

    documents = {"c4": lambda: c4_documents(args.input),
                 "wiki": lambda: wiki_documents(args.input),
                 "mail": lambda: mail_documents(args.input, args.keep)}[args.source]()
    words = docs = 0
    with gzip.open(args.output, "wt", encoding="utf-8") as out:
        for text in documents:
            kept = False
            for line in prose_lines(text):
                out.write(line + "\n")
                words += len(line.split())
                kept = True
            docs += kept
            if args.max_words and words >= args.max_words:
                break
            if docs % 50_000 == 0 and kept:
                print(f"  {docs:,} documents, {words:,} words", file=sys.stderr)
    print(f"{args.source}: {docs:,} documents, {words:,} words -> {args.output}")


if __name__ == "__main__":
    main()
