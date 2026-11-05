#!/bin/bash
# Usage: record.sh <testName> [simulator name]   e.g. record.sh testRoman
# Films the simulator while PromoDemoUITests/<testName> types, then trims the
# setup off the front (to the test's mark) into tools/promo/out/<testName>.mp4.
set -euo pipefail
cd "$(dirname "$0")/../.."
TEST=$1; SIM=${2:-iPhone 18 Pro}
OUT=tools/promo/out; mkdir -p "$OUT"
rm -f /tmp/promo-mark.txt /tmp/promo-end.txt /tmp/promo-taps.txt "$OUT/$TEST.raw.mov"
# The keyboard's Khmer font: Google Sans, as in the video's captions.
GROUP=$(xcrun simctl get_app_container "$SIM" com.forcefidele.akkhara-keyboard group.com.forcefidele.akkhara-keyboard)
xcrun simctl spawn "$SIM" defaults write "$GROUP/Library/Preferences/group.com.forcefidele.akkhara-keyboard" key_keyboard_font googleSans
xcrun simctl io "$SIM" recordVideo --codec h264 --force "$OUT/$TEST.raw.mov" &
REC=$!; START=$(python3 -c 'import time;print(time.time())'); sleep 1
xcodebuild test -scheme Akkhara -destination "platform=iOS Simulator,name=$SIM" \
  -only-testing:"AkkharaKeyboardUITests/PromoDemoUITests/$TEST" | tail -5
kill -INT $REC; wait $REC || true
MARK=$(cat /tmp/promo-mark.txt)
SKIP=$(python3 -c "print(max(0, $MARK - $START - 0.5))")
LEN=$(python3 -c "print($(cat /tmp/promo-end.txt) - $MARK + 0.5)")
ffmpeg -y -loglevel error -ss "$SKIP" -t "$LEN" -i "$OUT/$TEST.raw.mov" -an -c:v libx264 -pix_fmt yuv420p "$OUT/$TEST.mp4"
cp /tmp/promo-taps.txt "$OUT/$TEST.taps"; echo "$MARK" > "$OUT/$TEST.mark"
echo "wrote $OUT/$TEST.mp4 (trimmed $SKIP s)"
