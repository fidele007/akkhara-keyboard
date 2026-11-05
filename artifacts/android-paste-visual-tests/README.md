# Android Paste visual results

All live assertions passed on Pixel 7 Pro / Android 14 (API 34), with clipboard history off. See `report.html`, `screenshots/`, and `instrumentation-results.txt`.

The actual Akkhara IME was tested in a controlled editor hosted by SettingsActivity during instrumentation. The app's normal settings screen is not replaced in production. Image acceptance is implemented only in the test editor.

Build with Android Studio's JDK:

```sh
JAVA_HOME='/Applications/Android Studio.app/Contents/jbr/Contents/Home' ./android/gradlew -p android -I "$PWD/artifacts/android-paste-visual-tests/emulator.gradle" assembleDebug assembleDebugAndroidTest
adb -s emulator-5554 install -r --no-streaming android/app/build/outputs/apk/debug/app-debug.apk
adb -s emulator-5554 install -r --no-streaming android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb -s emulator-5554 shell ime enable com.forcefidele.akkhara.keyboard/com.forcefidele.akkhara.AkkharaIME
adb -s emulator-5554 shell ime set com.forcefidele.akkhara.keyboard/com.forcefidele.akkhara.AkkharaIME
adb -s emulator-5554 shell am instrument -w -r -e class com.forcefidele.akkhara.PasteSuggestionVisualTest com.forcefidele.akkhara.keyboard.test/androidx.test.runner.AndroidJUnitRunner
adb -s emulator-5554 pull /sdcard/Android/data/com.forcefidele.akkhara.keyboard/files/paste-visual-tests
```

The init script disables shrinking for this test build without changing the project's debug settings. Settings changed by the scenario are restored afterward; fixture clipboard/media are removed.
