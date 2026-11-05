"""Prints the ffmpeg filter graph for one clip: the phone with rounded corners on
the blue canvas, the caption above it, and a touch ripple at every logged tap.
Usage: clipfilter.py <speed> [<taps file> <mark file>]. Inputs: 0 clip, 1 caption, 2 ripple frames."""
import sys

BG, SCALE, PHONE_X, PHONE_Y, R = "0x0B2A6B", 1540 / 874, 186, 300, 100
speed = float(sys.argv[1])
alpha = (f"if(gt(min(X,W-1-X),{R})+gt(min(Y,H-1-Y),{R}),255,"
         f"if(lt(hypot({R}-min(X,W-1-X),{R}-min(Y,H-1-Y)),{R}),255,0))")
g = [f"color=c={BG}:s=1080x1920:r=30[bg]",
     f"[0:v]setpts=PTS/{speed},fps=30,scale=-2:1540,format=yuva420p,"
     f"geq=lum='p(X,Y)':cb='p(X,Y)':cr='p(X,Y)':a='{alpha}'[p]",
     f"[bg][p]overlay={PHONE_X}:{PHONE_Y}:shortest=1:format=auto[a]",
     "[a][1:v]overlay=0:60[c0]"]
taps = []
if len(sys.argv) > 3:
    mark = float(open(sys.argv[3]).read())
    for line in open(sys.argv[2]).read().split("\n"):
        if line.strip():
            t, x, y = map(float, line.split())
            taps.append(((t - (mark - 0.5)) / speed, x, y))
if taps:
    n = len(taps)
    g.append(f"[2:v]split={n}" + "".join(f"[r{i}]" for i in range(n)) if n > 1 else "[2:v]null[r0]")
    for i, (t, x, y) in enumerate(taps):
        g.append(f"[r{i}]setpts=PTS+{t:.3f}/TB[s{i}]")
        g.append(f"[c{i}][s{i}]overlay=x={int(PHONE_X + x * SCALE - 80)}:y={int(PHONE_Y + y * SCALE - 80)}:eof_action=pass[c{i+1}]")
    last = f"c{n}"
else:
    last = "c0"
g.append(f"[{last}]null[out]")
print(";\n".join(g))
