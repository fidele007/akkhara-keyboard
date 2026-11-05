# Akkhara clipboard badges

Custom Android vector badges replace the gradient tiles. All three repeat the tilted blue keycap and layered paint-like edges of Akkhara's app mark, with gold, coral and teal flecks. The crisp center symbol distinguishes a document, a link and a photo. Text/link previews and the existing paste interaction are retained.

Assets:
- android/app/src/main/res/drawable/ic_clipboard_text_badge.xml
- android/app/src/main/res/drawable/ic_clipboard_link_badge.xml
- android/app/src/main/res/drawable/ic_clipboard_image_badge.xml

Verification: build and 20 targeted checks passed across API 28 and 36. The real-keyboard instrumentation scenario passed in both light and dark mode on Pixel 7 Pro / Android 14. Scenarios cover text and URL previews, word-suggestion priority, newline, repeated paste, no suggestions and image insertion with history off. Original emulator light mode was restored.

The two capture folders contain full screenshots and direct suggestion-row crops. The result logs record the successful runs. These are captures of the actual Akkhara IME in a controlled editor using an unshrunk debug build.

Use ../android-paste-visual-tests/README.md to reproduce, adding -e captureDir akkhara-badges-light or -e captureDir akkhara-badges-dark to the instrumentation command. Switch theme with adb shell cmd uimode night yes/no.
