#!/bin/bash
# Builds core/ (the shared Swift engine) for arm64 Android into
# app/src/main/jniLibs, with the C++ runtime it needs. Needs swiftly's
# Swift 6.4.1 toolchain, its Android SDK and NDK r30.
set -euo pipefail
cd "$(dirname "$0")"
export ANDROID_NDK_HOME=${ANDROID_NDK_HOME:-$HOME/Library/Android/sdk/ndk/30.0.16248370}
SWIFT=$HOME/Library/Developer/Toolchains/swift-6.4.1-RELEASE.xctoolchain/usr/bin/swift
BIN=$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64
OUT=app/src/main/jniLibs/arm64-v8a

if [ ! -f core/Sources/SQLite3/sqlite3.c ]; then   # Android exposes no SQLite to native code
  mkdir -p core/Sources/SQLite3/include
  curl -fsSLo /tmp/sqlite.zip https://sqlite.org/2026/sqlite-amalgamation-3540100.zip
  unzip -qjo /tmp/sqlite.zip '*/sqlite3.c' -d core/Sources/SQLite3
  unzip -qjo /tmp/sqlite.zip '*/sqlite3.h' -d core/Sources/SQLite3/include
fi
(cd core && "$SWIFT" build -c release --swift-sdk aarch64-unknown-linux-android28 --static-swift-stdlib)
mkdir -p $OUT
"$BIN/bin/llvm-strip" -o $OUT/libAkkharaCore.so core/.build/out/Products/Release-android-aarch64/libAkkharaCore.so
cp "$BIN/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" $OUT/
ls -l $OUT
