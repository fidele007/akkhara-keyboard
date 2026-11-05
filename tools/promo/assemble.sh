#!/bin/bash
# Builds out/promo.mp4 (1080x1920) from the clips record.sh made, the caption PNGs
# caption.swift made and the ripple frames ripple.swift made: each clip is sped up,
# framed on blue with rounded corners, captioned and given a touch ripple per tap;
# music.py adds the synth bed and a click on every tap.
set -euo pipefail
cd "$(dirname "$0")/out"
BG=0x0B2A6B
ICON=../../../AkkharaKeyboard/Assets.xcassets/AppIcon.appiconset/AppIcon.png
# clip <name> <speed> <caption.png> <out>
clip() {
  python3 ../clipfilter.py "$2" "$1.taps" "$1.mark" > "$4.filter"
  ffmpeg -y -loglevel error -i "$1.mp4" -i "$3" -framerate 30 -i ripple/r%02d.png \
    -filter_complex_script "$4.filter" -map "[out]" -an -c:v libx264 -pix_fmt yuv420p "$4"
}
# card <seconds> <caption.png> <out>: the app icon as a rounded tile, and a caption, on blue.
card() {
  ffmpeg -y -loglevel error -f lavfi -i "color=c=$BG:s=1080x1920:r=30:d=$1" -i "$ICON" -i "$2" -filter_complex \
   "[1:v]scale=480:480,format=yuva420p,geq=lum='p(X,Y)':cb='p(X,Y)':cr='p(X,Y)':a='if(gt(min(X,W-1-X),107)+gt(min(Y,H-1-Y),107),255,if(lt(hypot(107-min(X,W-1-X),107-min(Y,H-1-Y)),107),255,0))'[i];[0:v][i]overlay=(W-w)/2:560:format=auto[a];[a][2:v]overlay=0:1250" \
   -an -c:v libx264 -pix_fmt yuv420p "$3"
}
card 4 cap-hook.png seg1.mp4
clip testRoman 2.2 cap-roman.png seg2.mp4
clip testFlick 1.2 cap-flick.png seg3.mp4
clip testCorrection 2.8 cap-correct.png seg4.mp4
clip testEmoji 2.2 cap-extras.png seg5.mp4
card 5 cap-privacy.png seg6.mp4
printf "file 'seg%s.mp4'\n" 1 2 3 4 5 6 > list.txt
ffmpeg -y -loglevel error -f concat -i list.txt -c:v libx264 -pix_fmt yuv420p silent.mp4
TOTAL=$(ffprobe -v error -show_entries format=duration -of csv=p=0 silent.mp4)
dur() { ffprobe -v error -show_entries format=duration -of csv=p=0 "$1"; }
S2=$(dur seg1.mp4); S3=$(python3 -c "print($S2+$(dur seg2.mp4))")
S4=$(python3 -c "print($S3+$(dur seg3.mp4))"); S5=$(python3 -c "print($S4+$(dur seg4.mp4))")
python3 ../music.py "$TOTAL" testRoman.taps:testRoman.mark:$S2:2.2 testFlick.taps:testFlick.mark:$S3:1.2 \
  testCorrection.taps:testCorrection.mark:$S4:2.8 testEmoji.taps:testEmoji.mark:$S5:2.2
ffmpeg -y -loglevel error -i silent.mp4 -i bed.wav -c:v copy -c:a aac -b:a 160k -shortest promo.mp4
echo "$TOTAL s"
