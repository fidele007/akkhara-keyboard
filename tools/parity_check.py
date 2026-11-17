#!/usr/bin/env python3
"""Platform-parity check (AGENTS.md: every feature lands on iOS and Android).

Lists commits that changed one platform's UI/behaviour files but none of the
other's. Shared Swift (AkkharaKit, the corrector/typing engine) reaches Android
through android/core, so only the UI layers count. Run before finishing a
feature:  tools/parity_check.py            (the uncommitted change)
       tools/parity_check.py <rev-range> (e.g. HEAD~5..HEAD)
"""
import re, subprocess, sys

IOS = re.compile(r"^AkkharaKeyboard/(?!Localizable|.*Tests).*\.swift$|^AkkharaKeyboardExtension/"
                 r"(KeyboardViewController|SuggestionBarView|KeyButton|KeyboardView|EmojiView|ClipboardView|"
                 r"DictationPanelView|ColorEditorView|KeyAlternatesPopup|SwipeTrailView)\.swift$")
ANDROID = re.compile(r"^android/app/src/main/java/")
# The rule's own escape hatch: "unless the user says otherwise" shows up in the subject.
EXEMPT = re.compile(r"iOS only|Android only|only on (iOS|Android)", re.I)

if not sys.argv[1:]:
    # The change about to be committed: uncommitted edits (and new files) against HEAD.
    out = subprocess.run(["git", "status", "--porcelain", "-uall"], capture_output=True, text=True, check=True).stdout
    files = [line[3:].split(" -> ")[-1] for line in out.splitlines()]
    ios, android = any(IOS.match(f) for f in files), any(ANDROID.match(f) for f in files)
    if ios == android:
        print("OK: " + ("both platforms touched." if ios else "no UI changes."))
        sys.exit(0)
    print(("iOS" if ios else "Android") + " UI changed, the other not: port it, or say why not in the commit subject.")
    sys.exit(1)

# A history range: commits that changed one platform's UI files but not the other's.
log = subprocess.run(["git", "log", "--no-merges", "--format=\x01%h %s", "--name-only", *sys.argv[1:]],
                     capture_output=True, text=True, check=True).stdout
bad = []
for entry in log.split("\x01")[1:]:
    head, *files = [line for line in entry.splitlines() if line]
    ios, android = any(IOS.match(f) for f in files), any(ANDROID.match(f) for f in files)
    if ios != android and not EXEMPT.search(head):
        bad.append(("iOS only    " if ios else "Android only") + "  " + head[:150])
print("\n".join(bad) or "No one-sided commits.")
sys.exit(1 if bad else 0)
