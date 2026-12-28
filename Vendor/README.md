# Vendor

`whisper.xcframework`: [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT, see NOTICE) for the
Khmer dictation screen, iOS device and simulator slices only, Release, Metal and Core ML enabled (falls back
to Metal when no Core ML encoder is present).

It carries one change from upstream, so Khmer sentences (about 2 tokens per character) aren't cut off at
about 220 tokens: `whisper_cpp_full_context.patch` in this directory. To rebuild:
clone whisper.cpp, check out 231638a0717b7822784297e5980965ffcec05810, apply that patch, run `./build-xcframework.sh`, then keep only the iOS slices with
`xcodebuild -create-xcframework -framework build-apple/…/ios-arm64/whisper.framework -framework …/ios-arm64_x86_64-simulator/whisper.framework -output Vendor/whisper.xcframework`.
