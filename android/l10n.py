#!/usr/bin/env python3
"""Writes app/src/main/assets/km.json: the iOS app's and keyboard's Khmer
translations (Localizable.xcstrings), keyed by their English text in lower
case, for L10n.kt, with km-android.json's for Android's own. Run again after the iOS strings change."""
import json, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
out = {}
for f in ["AkkharaKeyboard/Localizable.xcstrings", "AkkharaKeyboardExtension/Localizable.xcstrings"]:
    for key, entry in json.load(open(root / f))["strings"].items():
        value = entry.get("localizations", {}).get("km", {}).get("stringUnit", {}).get("value")
        if value and "%" not in key:
            out[key.lower()] = value
# Android's own strings (no iOS counterpart), translated here; review with a Khmer reader.
out.update(json.load(open(pathlib.Path(__file__).parent / "km-android.json")))
path = pathlib.Path(__file__).parent / "app/src/main/assets/km.json"
path.write_text(json.dumps(out, ensure_ascii=False, indent=0, sort_keys=True))
print(len(out), "strings to", path)
