# iOS-style Android paste chip

Android now follows the existing iOS compact chip layout. Text uses orange/pink, Link uses teal/blue, and Image uses purple/indigo. The semantic keyboard surface/text colours adapt to light and dark mode. The chip retains its 48 dp touch target and accessible Paste action.

Verification: 18 targeted checks on API 28 and 36; real keyboard/editor instrumentation scenarios passed in Android 14 light and dark mode. Both scenarios covered initial offer, word-suggestion priority, newline, repeat paste, no suggestions, intact links, and image delivery with clipboard history off. Original emulator night mode was restored afterward.

`report.html` compares the three variants. Folders contain full screenshots and exact suggestion-row crops captured by the instrumentation test. `light-results.txt` and `dark-results.txt` contain the run output.

To reproduce, use the unshrunk test build steps from ../android-paste-visual-tests/README.md and add `-e captureDir paste-ios-style-tests` to the instrumentation command. Dark mode: `adb shell cmd uimode night yes`; restore with `adb shell cmd uimode night no`.
