#!/bin/bash
# Builds whisper.cpp for arm64 Android into app/src/main/jniLibs/libakkharawhisper.so (English and French
# dictation). Needs a whisper.cpp checkout (WHISPER_CPP, by default akkhara-asr's) and NDK r30.
set -euo pipefail
cd "$(dirname "$0")"
NDK=${ANDROID_NDK_HOME:-$HOME/Library/Android/sdk/ndk/30.0.16248370}
CMAKE=$HOME/Library/Android/sdk/cmake/3.22.1/bin
SRC=$(cd "${WHISPER_CPP:-../../akkhara-asr/build/khmer_asr/whisper.cpp}" && pwd)
OUT=app/src/main/jniLibs/arm64-v8a
"$CMAKE/cmake" -S whisper -B build/whisper -G Ninja -DCMAKE_MAKE_PROGRAM="$CMAKE/ninja" \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" -DANDROID_ABI=arm64-v8a \
  -DANDROID_PLATFORM=android-28 -DANDROID_STL=c++_shared -DCMAKE_BUILD_TYPE=Release -DWHISPER_CPP="$SRC"
"$CMAKE/cmake" --build build/whisper --target akkharawhisper
mkdir -p $OUT
"$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin/llvm-strip" -o $OUT/libakkharawhisper.so build/whisper/libakkharawhisper.so
ls -l $OUT
