#!/bin/bash
# Builds the Khmer autocorrect engine (AkkharaKit sources, unchanged) for
# Android with the Swift SDK for Android and runs the iOS parity test on the
# connected device or emulator. Needs swiftly's Swift 6.4.1 toolchain, its
# Android SDK and NDK r30 (see swift.org's Swift SDK for Android guide).
set -euo pipefail
cd "$(dirname "$0")"
ROOT=../..
export ANDROID_NDK_HOME=${ANDROID_NDK_HOME:-$HOME/Library/Android/sdk/ndk/30.0.16248370}
SWIFT=$HOME/Library/Developer/Toolchains/swift-6.4.1-RELEASE.xctoolchain/usr/bin/swift
ADB=${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}
BIN=$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64

if [ ! -f Sources/SQLite3/sqlite3.c ]; then   # Android exposes no SQLite to native code
  curl -fsSLo /tmp/sqlite.zip https://sqlite.org/2026/sqlite-amalgamation-3540100.zip
  unzip -qjo /tmp/sqlite.zip '*/sqlite3.c' -d Sources/SQLite3
  unzip -qjo /tmp/sqlite.zip '*/sqlite3.h' -d Sources/SQLite3/include
fi
"$SWIFT" build -c release --swift-sdk aarch64-unknown-linux-android28 --static-swift-stdlib
"$BIN/bin/llvm-strip" -o .build/parity .build/out/Products/Release-android-aarch64/parity
ls -l .build/parity

DEST=/data/local/tmp/akkhara
"$ADB" shell mkdir -p $DEST
"$ADB" push -q .build/parity "$BIN/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" \
  $ROOT/AkkharaKeyboardExtension/{akkhara.sqlite,KhmerWords.txt,KhmerSlips.tsv} \
  $ROOT/AkkharaKeyboardTests/KhmerAutocorrectParity.json $DEST/
"$ADB" shell "cd $DEST && chmod +x parity && LD_LIBRARY_PATH=. ./parity ."
