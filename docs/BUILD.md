# SCANOVA — Build Guide

## Prerequisites

- macOS with Xcode (iOS 17 SDK or newer).
- [XcodeGen](https://github.com/yonaskolb/XcodeGen):
  `brew install xcodegen`
- Swift 5.9, deployment target iOS 17.0, bundle ID `com.sultan509.scanova`.

There is no local Mac in the current setup, so compilation is expected to run
in cloud CI (GitHub Actions macOS runners). **Compile is unverified until the
first cloud build actually runs and passes** — see `HONEST_GAPS.md`.

## Generate the project

The Xcode project is generated from `project.yml`; do not edit a generated
`.xcodeproj` by hand.

```sh
cd scanova
xcodegen generate
open Scanova.xcodeproj
```

## Unsigned compile + unit tests (CI)

`.github/workflows/ios-compile.yml` runs on pushes/pull requests and manual
dispatch:

1. Checks out the repo on a macOS runner.
2. Installs XcodeGen (`brew install xcodegen`) and runs `xcodegen generate`.
3. Compiles unsigned for a generic iOS Simulator destination:
   `xcodebuild build -scheme Scanova -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO`
4. Runs unit tests (`ScanovaTests`) on an available iPhone simulator
   (`xcodebuild test` needs a concrete simulator, so the workflow picks one
   from `xcrun simctl`).

Local equivalent:

```sh
xcodegen generate
xcodebuild build -project Scanova.xcodeproj -scheme Scanova \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
xcodebuild test -project Scanova.xcodeproj -scheme Scanova \
  -destination 'platform=iOS Simulator,name=iPhone 15' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
```

(Simulator name depends on the Xcode version installed.)

## TestFlight upload (manual, signed)

`.github/workflows/testflight.yml` is **manual dispatch only**
(`workflow_dispatch`) and is fastlane-free: plain `xcodebuild` archive/export
plus `xcrun altool` upload. `notarytool` is for macOS notarization and is not
used for iOS TestFlight uploads.

Required GitHub Actions secrets (placeholders — values are added by the owner
only after a repo and App Store Connect record are authorized; see
`APP_STORE_CONNECT.md`):

| Secret | Meaning |
|---|---|
| `ASC_KEY_ID` | App Store Connect API key ID |
| `ASC_ISSUER_ID` | App Store Connect API issuer ID |
| `ASC_KEY_P8_BASE64` | Base64 of the `.p8` API key file |
| `APPLE_TEAM_ID` | Apple Developer team ID |

Never commit the `.p8` file or any secret value to the repository. The
workflow decodes the key into a temporary directory outside the checkout and
deletes it at the end of the job.

Before any upload:

- Set a **new, unique build number** (never reuse one; the workflow accepts a
  `build_number` input and passes it as `CURRENT_PROJECT_VERSION`).
- Confirm the marketing version.
- Run the unsigned compile + tests workflow green first.
- Audit every screen/button and re-check `HONEST_GAPS.md` with the owner.

Uploading to TestFlight is not approval to submit for App Store review.
Submission requires the owner's explicit go-ahead with screenshots and an app
preview attached (see `APP_STORE_CONNECT.md`).

## What CI cannot prove

- Real camera scanning quality, edge detection, and OCR accuracy.
- Face ID behavior, subscription purchase/restore flows in the sandbox and in
  production, and notification delivery.
- Performance and layout on a physical iPhone.

These require testing on a real device via TestFlight before any release
claim is made.
