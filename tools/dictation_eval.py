#!/usr/bin/env python3
"""Tunes AkkharaCorrector.misheard / misheardExpected: how sure the Khmer model must be
to underline a dictated word, and whether its alternative would be right.

  SIM=<udid> tools/dictation_eval.py prep [N]   writes the input (Whisper output and its references; the donated clips, then N of FLEURS)
  SIM=<udid> tools/dictation_eval.py score  reads the keyboard's scores, prints fixes by gain

prep writes dictation-eval.tsv into the booted simulator's App Group; open the keyboard
there (a DEBUG build: TEST_RUNNER_DICTATION_EVAL=1 xcodebuild test -only-testing:
AkkharaKeyboardUITests/DictationKeyboardUITests/testHoldKeyboardForDictationEval) and it writes dictation-eval-out.tsv (AkkharaCorrector.runDictationEval).
A fix helps when it brings the hypothesis nearer its reference (characters, spaces
ignored), hurts when it moves it away; any fix to a reference itself hurts.
"""
import glob, os, sys

EVAL = os.path.expanduser("~/Projects/akkhara-asr/tools/khmer_asr/runs/eval")
DEVICE = os.environ["SIM"]  # the simulator's udid
GROUPS = glob.glob(os.path.expanduser(
    f"~/Library/Developer/CoreSimulator/Devices/{DEVICE}/data/Containers/Shared/AppGroup/*/dictation-log.txt"))


def pairs():
    """(id, hypothesis, reference) from turbo1's FLEURS test run and the donated clips."""
    for i, line in enumerate(open(f"{EVAL}/turbo1_test.tsv", encoding="utf-8")):
        f = line.rstrip("\n").split("\t")
        if len(f) == 3: yield f"fleurs{i}", f[2], f[1]
    for i, line in enumerate(open(f"{EVAL}/donated_hyps.tsv", encoding="utf-8")):
        f = line.rstrip("\n").split("\t")
        if len(f) >= 5: yield f"donated{i}", f[4], f[3]


def distance(a, b):
    a, b = a.replace(" ", ""), b.replace(" ", "")
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        prev, row[0] = row[0], i
        for j, y in enumerate(b, 1):
            prev, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, prev + (x != y))
    return row[-1]


def utf16(text, location, length):
    """The Python slice for an NSRange (UTF-16) in `text`; Khmer is all in the BMP."""
    return location, location + length


def main():
    folder = os.path.dirname(max(GROUPS, key=os.path.getmtime))
    if sys.argv[1] == "prep":
        limit = int(sys.argv[2]) if len(sys.argv) > 2 else None
        with open(f"{folder}/dictation-eval.tsv", "w", encoding="utf-8") as out:
            for id, hyp, ref in [p for p in pairs() if p[0].startswith("donated")] + [p for p in pairs() if p[0].startswith("fleurs")][:limit]:
                out.write(f"{id}\t{hyp}\n{id}ref\t{ref}\n")
        print(folder)
        return
    data = {id: (hyp, ref) for id, hyp, ref in pairs()}
    rows = []
    for line in open(f"{folder}/dictation-eval-out.tsv", encoding="utf-8"):
        f = line.rstrip("\n").split("\t")
        if len(f) != 6: continue
        id, loc, length, word, gain, source = f[0], int(f[1]), int(f[2]), f[3], float(f[4]), f[5]
        isref = id.endswith("ref")
        hyp, ref = data[id[:-3] if isref else id]
        text = ref if isref else hyp
        a, b = utf16(text, loc, length)
        fixed = text[:a] + word + text[b:]
        if isref:
            effect = -1
        else:
            before, after = distance(hyp, ref), distance(fixed, ref)
            effect = (before > after) - (before < after)
        rows.append((gain, effect, isref, text[a:b], word, source))
    rows.sort(reverse=True)
    sentences = sum(1 for line in open(f"{folder}/dictation-eval-out.tsv", encoding="utf-8") if line.endswith("ref\tscored\n"))
    print(f"{len(rows)} doubts over {sentences} sentences (and as many references); above each gain, fixes that "
          "help / hurt (of them on correct text) / change nothing")
    for source in ["near", "joined", "expected", None]:
        print(source or "all")
        for cut in [4.6, 5.3, 6, 7, 8, 10, 12, 14, 16, 20]:
            above = [r for r in rows if r[0] >= cut and source in (None, r[5])]
            print(f"  ≥{cut:>4}: {sum(r[1] > 0 for r in above):4} help  {sum(r[1] < 0 for r in above):4} hurt "
                  f"({sum(r[2] for r in above)} on correct)  {sum(r[1] == 0 for r in above):4} neither")
    print("strongest that hurt:")
    for r in [r for r in rows if r[1] < 0][:25]:
        print(f"  {r[0]:5.1f} {r[5]:8} {'ref' if r[2] else 'hyp'} {r[3]} → {r[4]}")


if __name__ == "__main__":
    main()
