# Akkhara Keyboard

An iOS app plus custom keyboard extension for Khmer typing, using the
standard NiDA Khmer layout, with a Latin layout that suggests and corrects
in English and French (either or both, chosen in the app).

Akkhara is a fork of [Khmerlang Keyboard iOS](https://github.com/khmerlang/Khmerlang-Keyboard-IOS),
whose Khmer word data it builds on. Ranking, learning, correction, emoji
suggestions and swipe typing are Akkhara's own: see [NOTICE](NOTICE) for the
full list of modifications.

Akkhara is not distributed through any app store. Build it from source with
the commands below. For upstream's shipped builds, see the
[Khmerlang App Store listing](https://apps.apple.com/us/app/khmerlang-keyboard/id6792233688).

## Layout

Akkhara uses the standard NiDA Khmer layout rather than upstream's own
arrangement. Shift gives each key its second character; long-press or a
downward flick inserts the same character without switching pages. An upward
flick on a consonant types its subscript (្ + consonant) in one gesture.

|       | Unshifted             | Shifted               |
| ----- | --------------------- | --------------------- |
| Row 1 | ឆ ឹ េ រ ត យ ុ ិ ោ ផ | ឈ ឺ ែ ឬ ទ ួ ូ ី ៅ ភ |
| Row 2 | ា ស ដ ថ ង ហ ្ ក ល    | ាំ ៃ ឌ ធ អ ះ ញ គ ឡ   |
| Row 3 | ឋ ខ ច វ ប ន ម ់      | ឍ ឃ ជ េះ ព ណ ំ ៉     |

## Privacy

Akkhara runs entirely on-device.

- No cloud spell check. Upstream's `api.khmerlang.com` endpoint is removed.
- Full Access is optional. `RequestsOpenAccess` is `true` so the keyboard can
  offer to paste what you copied, keep the optional clipboard history, open
  the app from its settings button, and keep the optional log of what you do
  with its corrections ("Record corrections", for improving the model; exported
  only by you). Without the history it reads the clipboard
  only when you tap Paste; with it, it also keeps text copied while the keyboard
  is open and reads the clipboard when the history is opened. Even with Full Access on, the
  keyboard makes no network requests.
- Nothing you type leaves the device.

## Build

```bash
xcodebuild -scheme Akkhara -configuration Release -sdk iphonesimulator build
```

## Sideload with SideStore

```bash
tools/sidestore-ipa.sh
```

Builds `build/altstore-ipa/Akkhara-Keyboard-Altstore.ipa` (ad-hoc signed, no paid account needed).
Open it in SideStore, not iloader, which drops the App Group entitlement.

## Test

```bash
xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test
```

## Privacy Policy Page

- In-app policy screen: AkkharaKeyboard/PrivacyPolicyView.swift
- Hostable web page source: docs/privacy-policy.html
- Markdown source: PRIVACY_POLICY.md

All three describe the same on-device, no-network behaviour.

## Release Checklist

Full App Store / TestFlight runbook: [docs/RELEASE.md](docs/RELEASE.md).

- Resolve the GPL-3.0 / App Store question below before distributing.
- Run release build and unit tests in CI.
- Bump MARKETING_VERSION and CURRENT_PROJECT_VERSION.
- Validate app + keyboard behavior on at least one older iOS version and one latest iOS version.
- If App Review objects to the "open containing app" behavior, remove the
  responder-chain fallback (`openViaHostApplication` in
  AkkharaKeyboardExtension/KeyboardViewController.swift) and resubmit; the official
  `extensionContext.open` path remains.

## License

This project is licensed under the GNU General Public License v3.0 — see [LICENSE](LICENSE).

Note: GPLv3's terms (notably §6/§7 on additional restrictions) are widely
considered to be in tension with the Apple App Store's distribution terms.
If you plan to redistribute a build of this app through an app store,
review that compatibility yourself before doing so.
