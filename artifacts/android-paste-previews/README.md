# Android clipboard content previews

The existing iOS-style Android chip now previews the current copied text or URL in its second line. Newlines/tabs collapse into a single display line. The chip caps its width at 260 dp and ellipsizes long content. Pasting keeps the complete original text unchanged. Image chips retain the generic subtitle. iOS is unchanged so no clipboard value is read merely to render its prompt.

Verification: 20 targeted checks passed across API 28 and 36. The actual keyboard/editor instrumentation scenario passed on the Pixel 7 Pro emulator / Android 14, with clipboard history off. Live assertions confirmed text and long-URL previews, exact URL insertion, suggestion priority, newline, repeated paste, no suggestions, and image delivery. A first run stopped on a transient screenshot failure; the final successful run includes bounded retries and keeps the fixture screen awake.

`paste-content-preview/` contains the full screens and suggestion-row crops captured by instrumentation. See `instrumentation-results.txt` for the successful run output. Use the existing emulator test build steps in ../android-paste-visual-tests/README.md with `-e captureDir paste-content-preview` to reproduce.
