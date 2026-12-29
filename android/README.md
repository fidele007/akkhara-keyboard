# Akkhara for Android

The keyboard runs the iOS app's Swift engine (`core/`, built with the Swift SDK
for Android); Kotlin (`app/`) draws the keys and talks to the text field.

## Build

1. Install swiftly's Swift 6.4.1 toolchain with its Android SDK, and NDK r30.
2. `./build-core.sh` builds `libAkkharaCore.so` into `app/src/main/jniLibs`.
3. Set `WHISPER_CPP` to a whisper.cpp checkout prepared according to
   [Vendor/README.md](../Vendor/README.md), install CMake 3.22.1 and run `./build-whisper.sh`.
4. Set `ANDROID_HOME` to your Android SDK (on macOS usually `~/Library/Android/sdk`), then run
   `./gradlew assembleDebug` (JDK 21, e.g. Android Studio's JBR).

## Release

Put the upload key's details in `keystore.properties` (gitignored):

```
storeFile=/path/to/upload.jks
storePassword=…
keyAlias=…
keyPassword=…
```

Then `./gradlew bundleRelease` writes `app/build/outputs/bundle/release/app-release.aab`.
Raise `versionCode` in `app/build.gradle.kts` for each upload.

## Clipboard

The suggestion bar offers Paste at the start of a line or when there are no
word suggestions. The centered chip follows the iOS design: an Akkhara watercolor-style badge,
a Text/Link/Image title, and a preview of copied text or links. Long previews
are shortened on screen; pasting inserts the complete original content. Images
use a “Paste from clipboard” subtitle. It returns after
pasting when either condition holds. Tap
the Akkhara logo, then Clipboard, to open the full panel for text, links, or images.
The current clipboard is available with Clipboard history turned off. Images
can be pasted into apps that accept their image format; they are not saved in
history. Enabling Clipboard history keeps recent text and links on this device
for 24 hours and lets you pin snippets. Sensitive clipboard items are excluded.

## Clipboard visual tests

With an emulator connected and Akkhara selected as its keyboard, run from
`android/` (JDK 21):

```sh
./gradlew -I "$PWD/tools/unshrunk-tests.gradle" connectedDebugAndroidTest \
  -Pandroid.testInstrumentationRunnerArguments.class=com.forcefidele.akkhara.PasteSuggestionVisualTest
```

The init script disables shrinking for this test build because the instrumented
runner needs Kotlin classes that debug shrinking removes. The test uses the
real IME and a controlled editor, restores its app preferences, and writes
screenshots under the app’s external files directory in `paste-visual-tests/`.
