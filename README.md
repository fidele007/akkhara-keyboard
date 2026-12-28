# Akkhara Keyboard

An Android keyboard and iOS app with a custom keyboard extension for Khmer typing, using the
standard NiDA Khmer layout, with a Latin layout that suggests and corrects
in English and French (either or both, chosen in the app).

Akkhara is a fork of [Khmerlang Keyboard iOS](https://github.com/khmerlang/Khmerlang-Keyboard-IOS),
whose Khmer word data it builds on. Ranking, learning, correction, emoji
suggestions and swipe typing are Akkhara's own: see [NOTICE](NOTICE) for the
full list of modifications.

[Google Play](https://play.google.com/store/apps/details?id=com.forcefidele.akkhara.keyboard) ·
[Source and iOS downloads](https://forcefidele.com/akkhara-keyboard/#source) ·
[Android build instructions](android/README.md)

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

Typing and voice recognition run locally. Model checks and downloads use the internet.
Version 0.2.8 retires donations, clears unsent clips and makes the Android system
spell checker opt-in. See [the privacy policy](PRIVACY_POLICY.md).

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

Keep app and web disclosures in sync when network or storage behavior changes.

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
