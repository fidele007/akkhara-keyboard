"""Would offering a leftover roman word and the next one as a Khmer pair help?

Design and pass marks: docs/superpowers/specs/2026-12-31-roman-pair-suggestion-design.md.

Types Khmer sentences word by word in roman, as the shipped ranker sees them
(dictionary + generated spellings, the shipped KhmerWordLSTM at NEURAL_WEIGHT).
Where Space leaves word 1 in Latin, ranks words 1 and 2 together and compares
that with today's candidates for word 2 alone. English sentences count false offers.

    .venv/bin/python ml/roman2khmer/comparison/compare_pairs.py run SOURCE FILE OUT.jsonl [--n 300] [--first | --after-khmer]
    .venv/bin/python ml/roman2khmer/comparison/compare_pairs.py report OUT.jsonl...

    .venv/bin/python ml/roman2khmer/comparison/compare_pairs.py report-lengths OUT.jsonl...

SOURCE: khmer (one sentence per line, or a .tsv/.jsonl with one), english,
or lengths (Khmer typed on with no picks: how long the runs of leftover words get), or english-lengths.
--first types each word's first stored spelling, not a random one.
--after-khmer types the English after Khmer words, not at a sentence start.
The words before word 1 are taken as converted correctly.
"""
import json
import random
import sys
from functools import lru_cache
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[3]
sys.path[:0] = [str(ROOT / "ml/roman2khmer"), str(ROOT / "tools/khmer_ngrams")]
import build
import config
import comparison.dictionary_ranker as dr
from comparison.compare_ranker import fuzzy

COMMON = 2000            # TypingRules.commonEnglishCount
FIRST_WORDS = 5          # readings of word 1 kept
SECOND_WORDS = 40        # readings of word 2 kept, by spelling x frequency
BEAM = 8                 # readings of a longer run kept per word
HALF = "half"


class KhmerLSTM:
    """KhmerWordLSTM.mlpackage, stepped as NeuralLM.swift does."""

    def __init__(self):
        import coremltools as ct
        path = ROOT / "AkkharaKit/NeuralLM"
        self.model = ct.models.MLModel(str(path / "KhmerWordLSTM.mlpackage"), compute_units=ct.ComputeUnit.CPU_ONLY)
        # A repeated word keeps its last id, as in Swift.
        self.ids = {w: i for i, w in enumerate((path / "KhmerWordLSTM_vocab.txt").read_text("utf-8").split("\n")) if w}
        self.cache = {}

    def step(self, tokens, h, c):
        out = self.model.predict({"token": np.array(tokens, np.int32).reshape(-1, 1), "h": h, "c": c})
        return out["logprobs"].reshape(len(tokens), -1), out["h_out"], out["c_out"]

    def after(self, left):
        """(P of every next word, h, c) after the tokens `left`."""
        left = tuple(left)
        if left not in self.cache:
            if left:
                _, h, c = self.after(left[:-1])
                token = self.ids.get(left[-1], 2)
            else:
                h = c = np.zeros((1, 1, 512), np.float32)
                token = 1
            logprobs, h, c = self.step([token], h.astype(np.float32), c.astype(np.float32))
            self.cache[left] = (np.exp(logprobs[0].astype(np.float64)), h, c)
        return self.cache[left]

    def p(self, word, left):
        i = self.ids.get(word, 2)
        return float(self.after(left)[0][i]) if i > 2 else 0.0


def load():
    dr.PREFIX_CANDIDATES = dr.NEURAL_PREFIX_CANDIDATES
    d = dr.Dictionary()
    for line in (ROOT / "AkkharaKeyboardExtension/RomanSpellings.tsv").read_text("utf-8").split("\n"):
        fields = line.split("\t")
        if len(fields) == 3:
            d.generated[fields[0]][fields[1]] = float(fields[2])
    d.generated_romans = sorted(d.generated)
    import sqlite3
    conn = sqlite3.connect(f"file:{config.SQLITE_PATH}?mode=ro", uri=True)
    latin = {g: dict(conn.execute("SELECT keyword, count FROM ngram WHERE gram=? AND lang=1", (g,))) for g in (1, 2)}
    if latin[1].get("the", 0) < COMMON:
        sys.exit("lang 1 isn't English")
    return d, latin, KhmerLSTM()


class Typist:
    def __init__(self):
        self.d, self.latin, self.lm = load()
        self.channels = lru_cache(None)(self._channels)

    def _channels(self, typed):
        d = self.d
        return dr.candidates(d, typed, fuzzy(d, typed), fuzzy(d, typed, d.generated_romans))

    def p(self, word, left):
        """The shipped mix; `left` are the sentence's tokens."""
        one, two = (["<s>", "<s>"] + list(left))[-2:]
        return dr.NEURAL_WEIGHT * self.lm.p(word, left) + (1 - dr.NEURAL_WEIGHT) * self.d.lm(word, one, two)

    def rank(self, typed, left):
        return sorted(((w, ch * self.p(w, left), ch) for w, ch in self.channels(typed).items()),
                      key=lambda s: (-s[1], -self.d.unigram.get(s[0], 0), s[0]))

    def leftover(self, typed, left):
        """Why Space leaves `typed` in Latin after `left`, or None if it converts."""
        if not left and self.latin[1].get(typed, 0) >= COMMON:
            return "common English"
        return None if dr.safe_auto_commit(self.rank(typed, left)) else "ambiguous"

    def reads_latin(self, one, two):
        count = self.latin[1]
        return self.latin[2].get(f"{one} {two}", 0) > 0 or min(count.get(one, 0), count.get(two, 0)) >= COMMON

    def pair(self, one, two, left):
        """(w1, w2, share of the score of every reading), or None."""
        if self.reads_latin(one, two):
            return None
        exact = {w for w in self.d.roman_to_words.get(one, ())}
        first = [(w, s) for w, s, _ in self.rank(one, left) if w in exact and s > 0][:FIRST_WORDS]
        second = sorted(self.channels(two).items(), key=lambda c: -c[1] * self.d.unigram.get(c[0], 0))[:SECOND_WORDS]
        # Exactly spelled words always compete, however rare.
        second = dict(second) | {w: ch for w, ch in self.channels(two).items() if ch >= dr.ALIAS_WEIGHT}
        scored = [(s * ch * self.p(w2, tuple(left) + (w1,)), w1, w2) for w1, s in first for w2, ch in second.items()]
        total = sum(s for s, _, _ in scored)
        if not total:
            return None
        best, w1, w2 = max(scored)
        return w1, w2, best / total

    def spelled(self, roman):
        """{word: weight} of the words `roman` spells as it stands: stored, or generated."""
        d = self.d
        out = {w: dr.GENERATED_WEIGHT * p for w, p in d.generated.get(roman, {}).items()}
        for w in d.roman_to_words.get(roman, ()):
            out[w] = dr.ALIAS_WEIGHT if (roman, w) in d.suggest_only else 1.0
        return out

    def run(self, romans, left):
        """(words, share) reading all of `romans` together, as AkkharaCorrector.romanRun
        does: whole spellings only, the BEAM likeliest readings kept per word."""
        if any(self.reads_latin(a, b) for a, b in zip(romans, romans[1:])):
            return None
        beam = [((), 1.0)]
        for roman in romans:
            beam = [(words + (w,), s * ch * self.p(w, tuple(left) + words))
                    for words, s in beam for w, ch in self.spelled(roman).items()]
            beam = sorted(beam, key=lambda b: (-b[1], b[0]))[:BEAM]
        total = sum(s for _, s in beam)
        return (list(beam[0][0]), beam[0][1] / total) if total else None


def khmer_sentences(path):
    segmenter_counts = build.read_vocab(str(config.SQLITE_PATH))[1]
    for wrong, right in build.KNOWN_MISSPELLINGS.items():
        segmenter_counts.setdefault(wrong, segmenter_counts.get(right, 1))
    segmenter = build.Segmenter(segmenter_counts)
    lines = Path(path).read_text("utf-8").split("\n")
    random.Random(1).shuffle(lines)
    for line in lines:
        if not line.strip() or line.startswith("#"):
            continue
        text = json.loads(line)["text"] if path.endswith(".jsonl") else line.split("\t")[-1]
        for tokens in build.sentences(text, segmenter):
            if 2 <= len(tokens) <= 40:
                yield ["<unk>" if t is build.UNK else t for t in tokens]


def speller(typist, rng, first):
    """word -> one of its stored spellings, or None."""
    import sqlite3
    conn = sqlite3.connect(f"file:{config.SQLITE_PATH}?mode=ro", uri=True)
    spellings = {w: [r for r in (o or "").split(",") if config.ROMAN_RE.match(r)] for w, o in conn.execute(
        "SELECT keyword, other FROM ngram WHERE gram=1 AND lang=0 AND keyword!='<s>'")}

    def spell(word):
        options = spellings.get(word)
        return options and (options[0] if first else rng.choice(options))
    return spell


def run_khmer(path, n, first):
    typist, rng = Typist(), random.Random(2026)
    spell = speller(typist, rng, first)
    for number, tokens in enumerate(khmer_sentences(path)):
        if number >= n:
            break
        typist.lm.cache.clear()
        romans = [spell(t) for t in tokens]
        yield {"words": sum(map(bool, romans)), HALF: number % 2}
        for i, roman in enumerate(romans):
            left = tuple(tokens[:i])
            # Word 1 opens the sentence or follows Khmer.
            if not roman or (left and left[-1].startswith("<")):
                continue
            why = typist.leftover(roman, left)
            if not why:
                continue
            row = {"why": why, "start": not left, HALF: number % 2, "one": roman, "want": tokens[i:i + 2]}
            if i + 1 < len(tokens) and romans[i + 1]:
                two = romans[i + 1]
                row["two"] = two
                today = [w for w, _, _ in typist.rank(two, left + ("<oth>",))]
                row["today"] = today.index(tokens[i + 1]) if tokens[i + 1] in today else None
                row["pair"] = typist.pair(roman, two, left)
                # Without looking back: word 1's best reading, then word 2's after it.
                alone = typist.rank(roman, left)[0][0]
                row["alone"] = [alone, typist.rank(two, left + (alone,))[0][0]]
                if len(two) >= 3:
                    row["prefix_pair"] = typist.pair(roman, two[:(len(two) + 1) // 2], left)
            yield row


KHMER_BEFORE = [("ខ្ញុំ",), ("ខ្ញុំ", "ចង់"), ("គាត់", "ទៅ"), ("យើង", "មាន"), ("សូម",), ("នៅ", "ក្នុង"), ("តើ", "អ្នក"), ("ជា",)]


def run_lengths(path, n, first):
    """Sentences typed on with no picks: every run of leftover words, and at
    each of its words what `run` reads for the run so far."""
    typist, rng = Typist(), random.Random(2026)
    spell = speller(typist, rng, first)
    for number, tokens in enumerate(khmer_sentences(path)):
        if number >= n:
            break
        typist.lm.cache.clear()
        romans = [spell(t) for t in tokens]
        stuck = []                      # indices of the words left in Latin so far
        for i, roman in enumerate(romans):
            if not roman:
                stuck = []
                continue
            left = tuple(tokens[:i - len(stuck)])
            seen = left + ("<oth>",) * len(stuck)
            # isLatinContext: Latin in all of the last two words, none Khmer.
            latin = bool(stuck) and not any("\u1780" <= t[0] <= "\u17ff" for t in seen[-2:])
            if not latin and not typist.leftover(roman, seen):
                if len(stuck) > 0:
                    yield {"ended": len(stuck)}
                stuck = []
                continue
            stuck.append(i)
            if 2 <= len(stuck) <= 6 and not (left and left[-1].startswith("<")):
                got = typist.run([romans[j] for j in stuck], left)
                yield {"length": len(stuck), "want": [tokens[j] for j in stuck], "run": got, "start": not left}
        if stuck:
            yield {"ended": len(stuck)}


def report_lengths(paths):
    for path in paths:
        rows = [json.loads(l) for l in open(path, encoding="utf-8")]
        ends = [r["ended"] for r in rows if "ended" in r]
        if ends:
            print(f"{Path(path).stem}: {len(ends)} stuck runs, {sum(ends)} words; words in runs of "
                  + ", ".join(f"{k}{'+' if k == 6 else ''}: {100 * sum(e for e in ends if min(e, 6) == k) / sum(ends):.0f}%" for k in range(1, 7)))
        for k in range(2, 7):
            part = [r for r in rows if r.get("length") == k]
            shown = [r for r in part if r["run"] and r["run"][1] >= 0.7]
            right = sum(r["run"][0] == r["want"] for r in shown)
            if part and part[0]["want"] is None:
                print(f"  {k} words: {len(part)} chances, {len(shown)} false: " + ", ".join(f"{r['text']} → {''.join(r['run'][0])}" for r in shown[:5]))
                continue
            print(f"  {k} words: {len(part)} chances, {len(shown)} offers at 0.7, right {100 * right / max(len(shown), 1):.0f}%")


def run_english_lengths(path, n):
    """English typed on after Khmer or at a start: a false reading of its first 2-6 words?"""
    typist, rng = Typist(), random.Random(3)
    lines = [[w.lower() for w in l.split("\t")[-1].split()] for l in open(path, encoding="utf-8")]
    for line in rng.sample(lines, min(n, len(lines))):
        typist.lm.cache.clear()
        left = rng.choice([(), rng.choice(KHMER_BEFORE)])
        for k in range(2, 7):
            words = line[:k]
            if len(words) < k or not all(config.ROMAN_RE.match(w) for w in words):
                break
            if k == 2 and not typist.leftover(words[0], left):
                break
            yield {"length": k, "want": None, "text": " ".join(words), "run": typist.run(words, left)}


def run_english(path, n, after_khmer):
    """The first two words of English sentences, or any two in a row typed after Khmer."""
    typist, rng = Typist(), random.Random(3)
    lines = [l.split("\t")[-1].split() for l in open(path, encoding="utf-8")]
    starts = [rng.randrange(len(l) - 1) if after_khmer and len(l) >= 2 else 0 for l in lines]
    lines = [[w.lower() for w in l[i:i + 2]] for l, i in zip(lines, starts) if len(l) >= 2]
    lines = [l for l in lines if all(config.ROMAN_RE.match(w) for w in l)]
    for number, (one, two) in enumerate(random.Random(1).sample(lines, min(n, len(lines)))):
        typist.lm.cache.clear()
        # A first word Space already turns into Khmer isn't this feature's doing.
        left = rng.choice(KHMER_BEFORE) if after_khmer else ()
        why = typist.leftover(one, left)
        yield {"english": f"{one} {two}", HALF: number % 2, "why": why, "pair": typist.pair(one, two, left) if why else None}


def summary(rows, threshold, key="pair"):
    """(offers, right, crowded out) of the rows at `threshold`."""
    offers = [r for r in rows if r.get(key) and r[key][2] >= threshold]
    right = [r for r in offers if r[key][:2] == r["want"]]
    crowded = [r for r in offers if r[key][:2] != r["want"] and r.get("today") == 1]
    return len(offers), len(right), len(crowded)


def report(paths):
    def pct(a, b):
        return f"{100 * a / b:.1f}%" if b else "-"

    data = {Path(p).stem: [json.loads(l) for l in open(p, encoding="utf-8")] for p in paths}
    khmer = {k: v for k, v in data.items() if not any("english" in r for r in v)}
    english = {k: v for k, v in data.items() if k not in khmer}
    grid = [i / 20 for i in range(20)] + [0.97, 0.99]
    dev = [r for rows in khmer.values() for r in rows if "two" in r and r[HALF] == 0]
    good = [t for t in grid if (s := summary(dev, t))[0] and s[1] >= 0.8 * s[0]]
    threshold = min(good) if good else 0.99
    print(f"display threshold from the dev half: {threshold} ({'reaches' if good else 'never reaches'} 80% right there)")
    for name, rows in khmer.items():
        test = [r for r in rows if r[HALF] == 1]
        words = sum(r.get("words", 0) for r in test)
        left = [r for r in test if "why" in r]
        both = [r for r in left if "two" in r]
        print(f"\n{name}: {words} words, {len(left)} left in Latin ({pct(len(left), words)}), {len(both)} with a word after")
        for label, part in (("all", both), ("sentence start", [r for r in both if r["start"]]),
                            ("mid-sentence", [r for r in both if not r["start"]])):
            for key in ("pair", "prefix_pair"):
                n, right, crowded = summary(part, threshold, key)
                print(f"  {label:<15}{'whole' if key == 'pair' else 'half typed':<11} offers {n:>4}  right {pct(right, n):>6}"
                      f"  crowds out {pct(crowded, n):>5}  right per 100 words {100 * right / max(words, 1):.2f}")
        print(f"  today, word 2 alone: first {pct(sum(r['today'] == 0 for r in both), len(both))}, "
              f"top two {pct(sum(r['today'] in (0, 1) for r in both), len(both))}")
        print("  threshold 0: right", pct(summary(both, 0)[1], len(both)))
        firsts = [r for r in both if r["pair"]]
        print(f"  word 1 right: today's best guess {pct(sum(r['alone'][0] == r['want'][0] for r in firsts), len(firsts))}, "
              f"with word 2 {pct(sum(r['pair'][0] == r['want'][0] for r in firsts), len(firsts))}; "
              f"both right: one after the other {pct(sum(r['alone'] == r['want'] for r in firsts), len(firsts))}, "
              f"together {pct(sum(r['pair'][:2] == r['want'] for r in firsts), len(firsts))}")
    for name, rows in english.items():
        shown = [r for r in rows if r["pair"] and r["pair"][2] >= threshold]
        print(f"\n{name}: {len(rows)} word pairs, false offers {len(shown)} ({pct(len(shown), len(rows))})")
        print("  " + ", ".join(f"{r['english']} → {''.join(r['pair'][:2])}" for r in shown[:12]))


def main():
    if sys.argv[1] == "report":
        return report(sys.argv[2:])
    if sys.argv[1] == "report-lengths":
        return report_lengths(sys.argv[2:])
    _, _, source, path, out = sys.argv[:5]
    n = int(sys.argv[sys.argv.index("--n") + 1]) if "--n" in sys.argv else 300
    rows = run_english_lengths(path, n) if source == "english-lengths" else run_english(path, n, "--after-khmer" in sys.argv) if source == "english" \
        else (run_lengths if source == "lengths" else run_khmer)(path, n, "--first" in sys.argv)
    with open(out, "w", encoding="utf-8") as f:
        for row in rows:
            f.write(json.dumps(row, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
