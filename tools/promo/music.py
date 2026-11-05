"""Generates bed.wav (in the working directory): a simple synth bed (pad, bass, plucks) with a key click on
every logged tap. Pure Python, no dependencies.
Usage: music.py <seconds> [<taps file>:<mark file>:<segment start>:<speed> ...]"""
import math, random, sys, wave
from array import array

SR, BPM = 44100, 100
dur = float(sys.argv[1])
n = int(dur * SR)
beat = 60 / BPM
hz = lambda m: 440 * 2 ** ((m - 69) / 12)
chords = [(57, [57, 60, 64]), (53, [53, 57, 60]), (48, [55, 60, 64]), (55, [55, 59, 62])]  # Am F C G
twopi = 2 * math.pi
bed = [0.0] * n

for c in range(int(dur / (4 * beat)) + 1):
    root, notes = chords[c % 4]
    s = int(c * 4 * beat * SR)
    e = min(n, int((c + 1) * 4 * beat * SR))
    length = 4 * beat
    for i in range(s, e):
        x = (i - s) / SR
        swell = min(x / 0.6, 1) * min((length - x) / 0.5, 1)
        v = 0.16 * swell * math.sin(twopi * hz(root - 12) * x)
        for m in notes:
            v += 0.05 * swell * (math.sin(twopi * hz(m) * x) + math.sin(twopi * hz(m) * 1.003 * x))
        k = int(x / (beat / 2))  # eighth-note pluck, arpeggiating up and back
        px = x - k * beat / 2
        pm = notes[[0, 1, 2, 1, 2, 1, 2, 1][k % 8]] + 12
        v += 0.11 * min(px / 0.004, 1) * math.exp(-px / 0.25) * (
            math.sin(twopi * hz(pm) * px) + 0.3 * math.sin(2 * twopi * hz(pm) * px))
        bed[i] = v

for i in range(n):  # fade the bed in and out
    bed[i] *= min(i / SR / 1.5, 1) * min((dur - i / SR) / 2.5, 1)

random.seed(7)
click = [(random.uniform(-1, 1) * math.exp(-j / SR / 0.004) * 0.5
          + math.sin(twopi * 1800 * j / SR) * math.exp(-j / SR / 0.012) * 0.5) for j in range(int(0.05 * SR))]
clicks = [0.0] * n
for spec in sys.argv[2:]:
    taps, mark, start, speed = spec.split(":")
    mark, start, speed = float(open(mark).read()), float(start), float(speed)
    for line in open(taps).read().split("\n"):
        if line.strip():
            at = int((start + (float(line.split()[0]) - (mark - 0.5)) / speed) * SR)
            for j, v in enumerate(click):
                if 0 <= at + j < n:
                    clicks[at + j] += v

mix = [0.5 * b + 0.45 * k for b, k in zip(bed, clicks)]
peak = max(abs(v) for v in mix) or 1
with wave.open("bed.wav", "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes(array("h", (int(v / peak * 0.85 * 32767) for v in mix)).tobytes())
