# Akkhara for Android

The keyboard runs the iOS app's Swift engine (`core/`, built with the Swift SDK
for Android); Kotlin (`app/`) draws the keys and talks to the text field.

## Build

1. Install swiftly's Swift 6.4.1 toolchain with its Android SDK, and NDK r30.
2. `./build-core.sh` builds `libAkkharaCore.so` into `app/src/main/jniLibs`.
3. `./gradlew assembleDebug` (JDK 21, e.g. Android Studio's JBR).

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
