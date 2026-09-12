# Akkhara Keyboard

An iOS app plus custom keyboard extension for Khmer + English typing, using
the standard NiDA Khmer layout.

Akkhara is a fork of [Khmerlang Keyboard iOS](https://github.com/khmerlang/Khmerlang-Keyboard-IOS),
whose suggestion engine it uses unmodified. See [NOTICE](NOTICE) for the full
list of modifications.

Akkhara is not distributed through any app store. Build it from source with
the commands below. For upstream's shipped builds, see the
[Khmerlang App Store listing](https://apps.apple.com/us/app/khmerlang-keyboard/id6792233688).

## Layout

Akkhara uses the standard NiDA Khmer layout rather than upstream's own
arrangement. Shift gives each key its second character; long-press inserts the
same character without switching pages.

|       | Unshifted             | Shifted               |
| ----- | --------------------- | --------------------- |
| Row 1 | ឆ ឹ េ រ ត យ ុ ិ ោ ផ | ឈ ឺ ែ ឬ ទ ួ ូ ី ៅ ភ |
| Row 2 | ា ស ដ ថ ង ហ ្ ក ល    | ាំ ៃ ឌ ធ អ ះ ញ គ ឡ   |
| Row 3 | ឋ ខ ច វ ប ន ម ់      | ឍ ឃ ជ េះ ព ណ ំ ៉     |

## Privacy

Akkhara runs entirely on-device.

- No cloud spell check. Upstream's `api.khmerlang.com` endpoint is removed.
- No Full Access. `RequestsOpenAccess` is `false`, so iOS never prompts for it.
- Nothing you type leaves the device.

## Build

```bash
xcodebuild -scheme Akkhara -configuration Release -sdk iphonesimulator build
```

## Test

```bash
xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test
```

## Privacy Policy Page

- In-app policy screen: Khmerlang-Keyboard-IOS/PrivacyPolicyView.swift
- Hostable web page source: docs/privacy-policy.html
- Markdown source: PRIVACY_POLICY.md

These are inherited from upstream and still describe cloud spell check, which
Akkhara removes. They need rewriting before any public distribution.

## Release Checklist

- Rewrite PRIVACY_POLICY.md and docs/privacy-policy.html: they still describe
  cloud spell check, which this fork removed.
- Resolve the GPL-3.0 / App Store question below before distributing.
- Run release build and unit tests in CI.
- Bump MARKETING_VERSION and CURRENT_PROJECT_VERSION.
- Validate app + keyboard behavior on at least one older iOS version and one latest iOS version.
- If App Review objects to the "open containing app" behavior, remove the
  responder-chain fallback (`openViaHostApplication` in
  Khmerlang/KeyboardViewController.swift) and resubmit; the official
  `extensionContext.open` path remains.

## License

This project is licensed under the GNU General Public License v3.0 — see [LICENSE](LICENSE).

Note: GPLv3's terms (notably §6/§7 on additional restrictions) are widely
considered to be in tension with the Apple App Store's distribution terms.
If you plan to redistribute a build of this app through an app store,
review that compatibility yourself before doing so.
