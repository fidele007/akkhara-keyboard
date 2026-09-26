# Releasing Akkhara Keyboard to TestFlight and the App Store

A runbook for taking this repo from source to a TestFlight build and then to a
public App Store release, modelled on the pipeline already used in the
[Akkhara](https://github.com/fidele007/akkhara) Flutter app
(`.github/workflows/build-upload-ios.yml` + `ios/fastlane/`).

Copy for App Store Connect fields (name, description, keywords, review notes,
categories) lives in [`AppStore/APP_STORE_LISTING.md`](../AppStore/APP_STORE_LISTING.md).
This document covers the *mechanics* only, and does not repeat that copy.

---

## 0. Read this before you start

One thing is still open: the licence question in §0.1, a genuine go/no-go.
The team question (§0.2) and the privacy-manifest issue (§0.3) are resolved.

### 0.1 GPL-3.0 vs the App Store (blocker)

Akkhara is a derivative of [Khmerlang Keyboard iOS](https://github.com/khmerlang/Khmerlang-Keyboard-IOS)
and is licensed GPL-3.0 (see [`NOTICE`](../NOTICE)). GPL-3.0's anti-additional-restriction
terms are widely held to conflict with the App Store's distribution terms —
this is the argument that got VLC pulled from the store in 2011. Because the
suggestion engine is upstream's code, you are not the sole copyright holder and
cannot relicense your way out of it.

Practical options, in order of how much work they are:

1. **Get written permission from the Khmerlang copyright holders** for App Store
   distribution (an explicit "additional permission" under GPL-3.0 §7, or a
   dual-licence grant). Keep the email/issue thread; add the grant text to `NOTICE`.
2. Replace the upstream-derived engine with your own implementation and relicense
   the result.
3. Don't distribute through the App Store — ship source builds only, as the
   README currently states.

Everything below assumes option 1 landed. Apple will not check this; the
exposure is between you and upstream.

### 0.2 Which Apple team owns this app

**Resolved:** `27UH36784V` was stale, inherited from the upstream Khmerlang
project — the Apple ID `forcefidele@protonmail.com` has no such team. It has exactly
one: `4Q3R2WQCWP` ("Force Fidele KIEN", Individual), the same team the Akkhara
Flutter app ships under. The project and `fastlane/Appfile` now use it.

Everything below uses `4Q3R2WQCWP`.

### 0.3 Privacy manifest contradicted the privacy label — fixed

> **Done in repo.** Both manifests now declare `NSPrivacyCollectedDataTypes` as
> an empty array. Kept here for the reasoning.

`AkkharaKeyboard/PrivacyInfo.xcprivacy` and
`AkkharaKeyboardExtension/PrivacyInfo.xcprivacy` both declare:

```xml
<key>NSPrivacyCollectedDataTypes</key>
<array>
  <dict>
    <key>NSPrivacyCollectedDataType</key>
    <string>NSPrivacyCollectedDataTypeOtherUserContent</string>
    ...
    <string>NSPrivacyCollectedDataTypePurposeAnalytics</string>
```

"Collected" in a privacy manifest means *transmitted off the device*. Akkhara
makes no network requests, the cloud spell-check endpoint is gone, and
`APP_STORE_LISTING.md` plans to answer **Data Not Collected** in the App Privacy
questionnaire. Declaring collection for analytics contradicts both. Fix: empty
that array in both manifests —

```xml
<key>NSPrivacyCollectedDataTypes</key>
<array/>
```

Leave the `NSPrivacyAccessedAPITypes` block alone: the `UserDefaults` entry with
reasons `CA92.1` and `1C8F.1` is correct and required for the app-group defaults
in `SharedStore.swift`.

**Already verified as fine, no action needed:**

- Both `PrivacyInfo.xcprivacy` files *are* bundled — the project uses Xcode 16
  synchronized root groups (`objectVersion = 77`), so everything in the target
  folders ships automatically.
- App icon: 1024×1024, no alpha channel, with Dark and Tinted variants.
- Screenshots: `AppStore/screenshots/` has 6.9" iPhone (1320×2868) and 13" iPad
  (2064×2752) — both currently-required sizes, and the project targets both
  device families (`TARGETED_DEVICE_FAMILY = "1,2"`).
- `ITSAppUsesNonExemptEncryption = false` is already in the app's `Info.plist`,
  so no export-compliance prompt on every upload.
- `RequestsOpenAccess = true` — Full Access is optional and used only to offer
  pasting copied text and to open the app from the keyboard's settings button; the keyboard still makes no network requests. Say so in
  the review notes and the App Privacy answers.
- No CocoaPods, no SPM dependencies; the `.sqlite` database and both `.mlmodelc`
  models are committed. CI needs no asset-download step (unlike Akkhara's
  `get_assets.sh` / `ci_post_clone.sh`).

---

## 1. How this differs from the Akkhara pipeline

| | Akkhara (Flutter) | Akkhara Keyboard (native) |
|---|---|---|
| Build input | `Runner.xcworkspace` (CocoaPods) | `AkkharaKeyboard.xcodeproj` (no workspace) |
| Scheme | `Runner` | `Akkhara` |
| Pre-build steps | Flutter setup, `get_assets.sh`, `pod install` | none |
| Bundle IDs | `com.fidele007.akara` (+ `.Share-Extension`) | `com.forcefidele.akkhara-keyboard` (+ `.extension`) |
| App Group | — | `group.com.forcefidele.akkhara-keyboard` |
| Signing style | Manual + match profiles | same, set up in §3 |
| Versioning | `apple-generic` (agvtool works) | same, set up in §3 |
| Trigger | push tag `v*` | same |

Both signing rows are already applied in the repo; the rest is copy-and-adapt.

---

## 2. One-time Apple-side setup

### 2.1 Register the identifiers

At [developer.apple.com/account/resources/identifiers](https://developer.apple.com/account/resources/identifiers):

1. **App Group** → `+` → App Groups → Description "Akkhara Keyboard", Identifier
   `group.com.forcefidele.akkhara-keyboard`.
2. **App ID** for the container app → App IDs → App → Description "Akkhara
   Keyboard", Bundle ID **Explicit** `com.forcefidele.akkhara-keyboard` →
   Capabilities: tick **App Groups** → Edit → select the group above.
3. **App ID** for the keyboard extension → App IDs → App → Description "Akkhara
   Keyboard Extension", Bundle ID **Explicit**
   `com.forcefidele.akkhara-keyboard.extension` → tick **App Groups** → same group.

Both App IDs need the App Groups capability; the extension shares
`SharedStore` data with the app through it. Nothing else needs enabling.

### 2.2 Create the App Store Connect record

At [appstoreconnect.apple.com/apps](https://appstoreconnect.apple.com/apps) → `+` → New App:

| Field | Value |
|---|---|
| Platforms | iOS |
| Name | `Akkhara Keyboard` (never contains "iOS" — guideline 5.2.5) |
| Primary language | English (U.S.) |
| Bundle ID | `com.forcefidele.akkhara-keyboard` |
| SKU | `akkhara-keyboard-001` (internal, any unique string) |
| User Access | Full Access |

Add the Khmer (km) localization later under App Information → the Khmer copy in
`APP_STORE_LISTING.md` goes there. The record must exist before any build can
be uploaded.

### 2.3 Create an App Store Connect API key

Users and Access → Integrations → App Store Connect API → Team Keys → `+`:

- Name: `GitHub Actions — Akkhara Keyboard`
- Access: **App Manager**

Download the `.p8` **once** — Apple will not show it again. Note the **Key ID**
and, at the top of that page, the **Issuer ID**. Store the file in your password
manager, not in the repo (`.gitignore` now ignores `*.p8`).

These become the `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY` secrets, exactly as in
Akkhara's workflow.

### 2.4 Create the distribution certificate and profiles with match

Akkhara stores its signing assets in the private repo
`https://github.com/fidele007/fastlane-certificates`. Akkhara Keyboard is on the same
team, so it reuses that repo's existing distribution certificate and only adds
two new provisioning profiles to it — no extra certificate, no extra branch.

From this repo, after §4 creates the fastlane files:

```bash
bundle exec fastlane match appstore
```

It will ask for the match passphrase (the `MATCH_PASSWORD` you already use for
Akkhara — reuse it) and will create, for both bundle IDs:

- an Apple Distribution certificate for the team,
- provisioning profiles named `match AppStore com.forcefidele.akkhara-keyboard`
  and `match AppStore com.forcefidele.akkhara-keyboard.extension`.

Run this **once from your Mac, non-readonly**. CI runs it with `readonly: true`
and only consumes what exists.

---

## 3. Project changes required for unattended signing

> **Done in repo.** `project.pbxproj` now has both changes below, for team
> `4Q3R2WQCWP`. Until §2.4 has run, device **Release**
> archives fail locally because the match profiles don't exist yet; Debug and
> simulator builds are unaffected.

Two changes, both in Xcode on the **Release** configuration only. Leave Debug on
automatic signing so day-to-day simulator work is unaffected.

### 3.1 Switch Release to manual match-managed signing

For target **AkkharaKeyboard**, Build Settings → Release:

| Setting | Value |
|---|---|
| Code Signing Style | `Manual` |
| Code Signing Identity (iOS) | `Apple Distribution` |
| Provisioning Profile | `match AppStore com.forcefidele.akkhara-keyboard` |
| Development Team | `4Q3R2WQCWP` |

For target **AkkharaKeyboardExtension**, Release: identical, except

| Setting | Value |
|---|---|
| Provisioning Profile | `match AppStore com.forcefidele.akkhara-keyboard.extension` |

(This mirrors `ios/Runner.xcodeproj` in Akkhara, which sets
`PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*] = "match AppStore com.fidele007.akara"`.
Akkhara still uses the legacy identity name `iPhone Distribution`; `Apple
Distribution` is the current name and what match creates.)

If you would rather not hand-edit in Xcode, fastlane can do it — add to the lane
before `build_app`:

```ruby
update_code_signing_settings(
  path: "AkkharaKeyboard.xcodeproj",
  targets: ["AkkharaKeyboard"],
  use_automatic_signing: false,
  team_id: "4Q3R2WQCWP",
  code_sign_identity: "Apple Distribution",
  profile_name: "match AppStore com.forcefidele.akkhara-keyboard",
  build_configurations: ["Release"]
)
```
…and a second call for the `AkkharaKeyboardExtension` target with the
`.extension` profile. Doing it once in Xcode and committing the result is
simpler and keeps CI logs shorter.

### 3.2 Enable apple-generic versioning

`increment_build_number` drives `agvtool`, which needs this. It is absent from
this project (Akkhara's Runner has it). In Build Settings for **all three
targets**, All configurations:

| Setting | Value |
|---|---|
| Versioning System | `Apple Generic` (`VERSIONING_SYSTEM = "apple-generic"`) |
| Current Project Version | `1` (already set) |

Verify from the command line:

```bash
xcrun agvtool what-version
```

It must print `1`, not an error. With all targets sharing
`CURRENT_PROJECT_VERSION` and `MARKETING_VERSION`, one bump keeps the app and
the extension in lockstep — a mismatch between them is a hard upload rejection.

### 3.3 Version numbers

Today: `MARKETING_VERSION = 1.0`, `CURRENT_PROJECT_VERSION = 1` on every target.

- `MARKETING_VERSION` (the public "1.0") is bumped by hand, per App Store release.
- `CURRENT_PROJECT_VERSION` (the build number) is bumped automatically by the
  lane, from whatever TestFlight last saw. Never edit it by hand once CI runs.

---

## 4. Add fastlane to this repo

> **Done in repo:** `Gemfile`, `Gemfile.lock`, `.ruby-version` (3.4.2, same as
> Akkhara), `fastlane/Appfile`, `fastlane/Matchfile`, `fastlane/Fastfile`. The
> contents below are for reference; the committed files are the source of truth.

Four files. Adapted from `akkhara/ios/fastlane/`, minus Flutter and CocoaPods.

**`Gemfile`** (repo root — this project has no `ios/` subdirectory):

```ruby
source "https://rubygems.org"

gem "fastlane"
```

**`fastlane/Appfile`**:

```ruby
app_identifier("com.forcefidele.akkhara-keyboard")
apple_id("forcefidele@protonmail.com")

team_id("4Q3R2WQCWP") # Developer Portal Team ID
# itc_team_id("") # only needed if your Apple ID is in several ASC teams
```

**`fastlane/Matchfile`**:

```ruby
git_url("https://github.com/fidele007/fastlane-certificates.git")

storage_mode("git")
type("appstore")

app_identifier([
  "com.forcefidele.akkhara-keyboard",
  "com.forcefidele.akkhara-keyboard.extension"
])
username("forcefidele@protonmail.com")
```

**`fastlane/Fastfile`**:

```ruby
default_platform(:ios)

APP_ID = "com.forcefidele.akkhara-keyboard"
EXT_ID = "com.forcefidele.akkhara-keyboard.extension"

platform :ios do
  before_all do
    setup_ci if is_ci
  end

  desc "Push a new beta build to TestFlight"
  lane :beta do
    # Fail fast if App Store Connect is unreachable or the key is wrong.
    app_store_connect_api_key(
      key_id: ENV["ASC_KEY_ID"],
      issuer_id: ENV["ASC_ISSUER_ID"],
      key_content: ENV["ASC_KEY"]
    )

    match(type: "appstore", app_identifier: [APP_ID, EXT_ID], readonly: is_ci)

    increment_build_number(
      build_number: latest_testflight_build_number(
        app_identifier: APP_ID,
        initial_build_number: 0
      ) + 1
    )

    build_app(
      project: "AkkharaKeyboard.xcodeproj",
      scheme: "Akkhara",
      configuration: "Release",
      clean: true,
      export_method: "app-store"
    )

    upload_to_testflight(skip_waiting_for_build_processing: true)
  end
end
```

Differences from Akkhara's Fastfile worth knowing:

- `project:` instead of `workspace:` — there is no `.xcworkspace` to build here.
- One `match` call with both identifiers instead of two calls.
- `initial_build_number: 0` — without it, `latest_testflight_build_number` errors
  on the very first run, when no build exists yet.
- No `sh('flutter build ...')`.

Then:

```bash
bundle install
```

Commit `Gemfile`, `Gemfile.lock`, and `fastlane/`. `.gitignore` already excludes
`fastlane/report.xml`, `fastlane/Preview.html`, and `fastlane/test_output/`.

---

## 5. First upload — from your Mac, not CI

Prove the Apple-side setup before adding a workflow. Debugging signing through
a 20-minute CI loop is miserable.

```bash
# one-time: create certs and profiles (see §2.4)
bundle exec fastlane match appstore

# dry run of the real thing
export ASC_KEY_ID="..."
export ASC_ISSUER_ID="..."
export ASC_KEY="$(cat ~/path/to/AuthKey_XXXXXXXX.p8)"
bundle exec fastlane beta
```

Expect roughly: match fetches profiles → build number becomes 1 → archive →
export → upload. Ten to fifteen minutes on an M-series Mac.

Then in App Store Connect → your app → TestFlight, the build appears as
"Processing" within a few minutes and becomes testable within ~5–30 minutes.

If you would rather not use fastlane for the first one, Xcode works: select
**Any iOS Device** as the destination, Product → Archive, then Distribute App →
App Store Connect → Upload. Same result, no automation.

### Sanity check before uploading

```bash
xcodebuild -scheme Akkhara -configuration Release -sdk iphonesimulator build
xcodebuild -scheme Akkhara -destination 'platform=iOS Simulator,name=iPhone 17' test
```

These are what `.github/workflows/ios-ci.yml` already runs on every push.

---

## 6. The release workflow

> **Done in repo:** `.github/workflows/ios-release.yml`. You still need to add
> the secrets below.

New file, `.github/workflows/ios-release.yml`. The existing `ios-ci.yml` stays
as-is — it builds and tests on every push; this one only runs on tags.

```yaml
name: iOS release to TestFlight

on:
  push:
    tags:
      - v*
  workflow_dispatch:

jobs:
  testflight:
    runs-on: macos-26
    steps:
      - name: Checkout
        uses: actions/checkout@v5

      - name: Select latest stable Xcode
        uses: maxim-lobanov/setup-xcode@v1
        with:
          xcode-version: latest-stable

      - name: Setup Ruby
        uses: ruby/setup-ruby@v1
        with:
          bundler-cache: true # Ruby version comes from .ruby-version

      - name: Build & upload to TestFlight
        env:
          MATCH_PASSWORD: ${{ secrets.MATCH_PASSWORD }}
          MATCH_GIT_BASIC_AUTHORIZATION: ${{ secrets.MATCH_GIT_BASIC_AUTHORIZATION }}
          ASC_KEY_ID: ${{ secrets.ASC_KEY_ID }}
          ASC_ISSUER_ID: ${{ secrets.ASC_ISSUER_ID }}
          ASC_KEY: ${{ secrets.ASC_KEY }}
        run: bundle exec fastlane beta

      - name: Store IPA and dSYM files as artifacts
        uses: actions/upload-artifact@v4
        with:
          name: IPA & dSYM files
          path: |
            ${{ github.workspace }}/*.ipa
            ${{ github.workspace }}/*.app.dSYM.zip
```

Note the artifact paths differ from Akkhara's (`ios/Runner.ipa`): with no `ios/`
subdirectory, `build_app` writes `Akkhara.ipa` to the repo root. Keep the dSYMs —
you need them to symbolicate TestFlight crash reports.

### Repository secrets

Settings → Secrets and variables → Actions → New repository secret:

| Secret | Where it comes from |
|---|---|
| `ASC_KEY_ID` | §2.3, the Key ID |
| `ASC_ISSUER_ID` | §2.3, the Issuer ID at the top of the Keys page |
| `ASC_KEY` | the full contents of the `.p8`, including the BEGIN/END lines |
| `MATCH_PASSWORD` | the match passphrase (same one as Akkhara) |
| `MATCH_GIT_BASIC_AUTHORIZATION` | `printf 'fidele007:<GITHUB_PAT>' \| base64` — PAT needs `repo` scope to read the private certificates repo |

`MATCH_GIT_BASIC_AUTHORIZATION` is base64 of `username:token` with **no trailing
newline** — `printf`, not `echo`. A stray newline produces a confusing 403 from
GitHub during match's clone.

### Cutting a release

```bash
git tag v1.0.0
git push origin v1.0.0
```

That is the whole routine release, once this is set up.

---

## 7. TestFlight

### 7.1 Internal testing (no review, immediate)

1. App Store Connect → Users and Access → invite testers as **App Manager**,
   **Developer**, or **Marketing** (internal testers must be team members; up to 100).
2. TestFlight tab → Internal Testing → `+` → group "Internal" → add testers →
   enable "Automatically distribute builds".
3. Builds go live to that group as soon as processing finishes. No Beta App Review.

### 7.2 External testing (Beta App Review, up to 10,000 testers)

1. TestFlight → External Testing → `+` group, e.g. "Public Beta".
2. Fill **Test Information** (shared across builds):
   - Beta App Description, Feedback Email, Privacy Policy URL (see §8.2),
     Marketing URL.
3. Add the build → fill **What to Test** → Submit for Beta App Review.
4. First build of each new version number needs review (usually under 24–48 h);
   later builds of the same version go straight through.
5. Optionally enable a **Public Link** so anyone can join without an email invite.

Builds expire 90 days after upload, regardless of group.

### 7.3 What to tell testers

A keyboard is not installed by launching the app, and testers who don't know
that will report it as broken. Put this in "What to Test":

```
1. Install from TestFlight and open Akkhara once.
2. Settings › General › Keyboard › Keyboards › Add New Keyboard… › Akkhara.
3. In any app, long-press the globe key and pick Akkhara.
4. Try: type "somleng" and tap the Khmer suggestion (សំឡេង).
5. Try: the ⇄ key to switch between Khmer and English.

Full Access is optional: turn it on to test the paste button in the suggestion bar
and opening the app from the keyboard's settings button.
Everything else works without it.
Nothing you type is sent anywhere; all suggestions come from a bundled on-device database.
```

---

## 8. App Store submission

### 8.1 Metadata

All copy — name, subtitle, promotional text, description, keywords, review
notes, categories (Utilities / Productivity), age rating (4+), What's New — is
in [`AppStore/APP_STORE_LISTING.md`](../AppStore/APP_STORE_LISTING.md), already
sized to Apple's character limits, in English and Khmer. Paste it in; add the
`km` localization under App Information first so the Khmer fields exist.

Screenshots: upload `AppStore/screenshots/*.png` (6.9" iPhone set) and
`ipad-*.png` (13" iPad set). Both required sizes are present; smaller device
classes are auto-scaled by Apple.

### 8.2 Host the privacy policy

A reachable Privacy Policy URL is mandatory for both App Store review and
external TestFlight. `docs/privacy-policy.html` is already written — publish it
with GitHub Pages:

Settings → Pages → Source: "Deploy from a branch" → Branch `main`, folder
`/docs` → Save. After a minute:

```
https://fidele007.github.io/akkhara-keyboard/privacy-policy.html
```

Open it and confirm it renders before pasting it into App Store Connect.

### 8.3 App Privacy questionnaire

App Store Connect → App Privacy → "Data Not Collected". This is accurate: no
network requests, no analytics, no account. Make sure §0.3 is done first, so the
privacy manifests don't say otherwise.

### 8.4 Submit

1. Go to the version page (1.0) → Build → select the processed TestFlight build.
2. App Review Information → paste the reviewer notes from `APP_STORE_LISTING.md`
   §7. They already explain how to enable a keyboard extension — do not skip
   this; a reviewer who can't find your keyboard rejects it.
3. Version Release: "Manually release this version" for a first release, so you
   control the moment it goes live. Phased Release for automatic updates later.
4. Add for Review → Submit.

Expect 24–48 hours. Rejections arrive in App Store Connect as a message thread;
you reply there.

---

## 8.5 Troubleshooting from the first real run

All three of these hit on the first local upload and are now handled.

**"Provisioning profile … doesn't include signing certificate".** This Mac's
keychain holds three certificates all named `Apple Distribution: Force Fidele
KIEN (4Q3R2WQCWP)`, so Xcode picks one arbitrarily and it may not be the one
match's profiles were built against. Find the profile's expected fingerprint and
your identities:

```bash
security cms -D -i ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/<uuid>.mobileprovision
```
```bash
security find-identity -v -p codesigning
```

Then run with that fingerprint. `SIGNING_CERT_SHA1` feeds both the archive and
the export options; setting only one of the two is not enough, because the
export resolves its certificate separately:

```bash
SIGNING_CERT_SHA1=<sha1> bundle exec fastlane beta
```

CI never needs it: `setup_ci` builds a throwaway keychain holding only match's
certificate. The lasting fix is deleting the stale duplicates from your login
keychain — check nothing else (Akkhara) still signs with them first.

**"Failed to find an account with App Store Connect access for team".**
`exportArchive` authenticates separately from fastlane and no account is signed
into Xcode. The lane writes the API key to a temp file and passes
`-authenticationKeyPath/-authenticationKeyID/-authenticationKeyIssuerID`.

**"Please sign in with an app-specific password".** The upload fell back to
Apple ID auth because `ASC_KEY_ID` was not set in that shell. Set the three
`ASC_*` variables and the lane uses the API key end to end.

---

## 9. Keyboard-specific rejection risks

| Risk | Status here |
|---|---|
| **4.2 Minimum functionality** — a container app that is only a settings screen | The app has a home screen, custom-dictionary editor, try-it-out field and privacy screen. Fine, but keep the container app substantive. |
| **2.5.x** — extension doing something a keyboard may not | Full Access is requested but optional, used only for pasting and for opening the app from the keyboard, and typing works fully without it (guideline 4.4.1). No network. Keep the review notes and privacy policy saying exactly this. |
| **Opening the containing app from the extension** | `openViaHostApplication` in `AkkharaKeyboardExtension/KeyboardViewController.swift` walks the responder chain, which reviewers have objected to in other apps. The README's checklist already says: if review objects, delete that fallback and keep `extensionContext.open`, then resubmit. |
| **5.2.5** — "iOS" in the app name | Never paste a target name into the App Name field. It is `Akkhara Keyboard`. |
| **App/extension version mismatch** | Prevented by shared `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` and agvtool (§3.2). |
| **Missing required-reason API declaration (ITMS-91053)** | Declared correctly for `UserDefaults`; manifests ship automatically via synchronized groups. |
| **Khmer rendering** | Test the listing preview on a real device — Khmer diacritics in the subtitle and keywords are easy to get wrong on truncation. |

---

## 10. After the first release

Routine release, start to finish:

1. Fix/feature lands on `main`; `ios-ci.yml` proves it builds and tests pass.
2. Bump `MARKETING_VERSION` if the public version changes.
3. `git tag v1.0.1 && git push origin v1.0.1` → workflow builds, bumps the build
   number, uploads to TestFlight.
4. Internal group gets it automatically; external group needs the build added
   (and beta review if the version number changed).
5. When it's proven, create the new App Store version in App Store Connect,
   attach that same build, write What's New, submit.

Renewals to watch: the distribution certificate expires yearly — rerun
`bundle exec fastlane match appstore` (non-readonly,
from your Mac) when it does. The App Store Connect API key does not expire, but
revoke and re-issue it if the `.p8` is ever exposed.
