# SCANOVA — App Store Connect Checklist

## Current status (honest)

- **No GitHub repository exists yet** for SCANOVA.
- **No App Store Connect app record exists yet** for SCANOVA.
- Both are pending the owner's explicit authorization. Nothing in this
  document should be acted on in Apple/GitHub portals until the owner says so.
- Bundle ID reserved in the project spec: `com.sultan509.scanova`
  (registering it in the Developer portal is part of the pending setup).

## When authorized — setup order

1. Create the GitHub repository and push this project.
2. In the Apple Developer portal, register the App ID
   `com.sultan509.scanova` (no special capabilities initially; entitlements
   file is intentionally empty).
3. In App Store Connect, create the app record:
   - Name: **SCANOVA** (check availability; Arabic localization name to be
     confirmed by the owner).
   - Primary language: Arabic. Additional localization: English.
   - Bundle ID: `com.sultan509.scanova`. SKU: owner's choice.
   - Category: Productivity (primary); Utilities (secondary, optional).
4. Create the subscription group and products (below).
5. Add the GitHub Actions secrets listed in `BUILD.md`
   (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64`, `APPLE_TEAM_ID`)
   using an App Store Connect API key with the minimum needed role.
6. Run the unsigned compile workflow green, then the manual TestFlight
   workflow with a new unique build number.
7. Owner tests the TestFlight build on a real iPhone.

## Subscriptions to create

One subscription group (e.g. "SCANOVA Plans"), two tiers:

| Product ID | Type | Price |
|---|---|---|
| `com.sultan509.scanova.plus.monthly` | Auto-renewable, 1 month | 14.99 SAR/month |
| `com.sultan509.scanova.plus.yearly` | Auto-renewable, 1 year | **To be decided by owner** |
| `com.sultan509.scanova.pro.monthly` | Auto-renewable, 1 month | 24.99 SAR/month |
| `com.sultan509.scanova.pro.yearly` | Auto-renewable, 1 year | **To be decided by owner** |

- Set localized display names/descriptions in Arabic and English.
- Prices in other storefronts derive from Apple's price matrix unless the
  owner overrides them.
- Each product needs a review screenshot of the paywall.
- Free/Plus/Pro feature limits must match the paywall text exactly.

## Store listing assets

See `STORE_LISTING.md` for Arabic + English description, subtitle, keywords,
and promotional text drafts.

Still needed from the owner before submission:

- Screenshots (Arabic and English) from a real build — never mockups that
  show unimplemented features.
- App preview video (owner requirement before any review submission).
- Support URL and marketing URL (optional), support email.
- Privacy policy URL — publish `PRIVACY.md` content at a stable URL.
- Age rating questionnaire, export-compliance answer (the app uses only
  standard OS encryption; `ITSAppUsesNonExemptEncryption` is set to `false`
  in the project spec — confirm this stays true if features change).

## Privacy labels (App Privacy)

Planned answers, to re-verify against the final build:

- **Data Not Collected** — the app is offline, has no account, no analytics,
  no ads, and no third-party SDKs collecting data.
- Purchases are processed by Apple; the app receives only StoreKit
  entitlement status.
- If any future feature adds a server (e.g. an AI assistant proxy), the
  privacy labels and `PRIVACY.md` must be updated **before** that build is
  submitted.

## Submission gate (owner rule)

Do **not** submit for App Store review until all of these are true:

1. Owner has tested the current TestFlight build on his iPhone.
2. Screenshots and app preview video are attached.
3. Every item in `HONEST_GAPS.md` has been re-confirmed with the owner and
   decided explicitly.
4. Owner gives the explicit go-ahead to submit.
