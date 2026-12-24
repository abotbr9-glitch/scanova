# Detection engine notes

Scope: only `Scanova/Services/TextServices.swift` (SensitiveShield)
and its tests. No UI, navigation, storage, or workflow changes.

Inspiration only, no code copied from any project:
- Microsoft Presidio (MIT): recognizer + context/label concept.
- Gitleaks (MIT): credential shape families.
- Yelp detect-secrets (Apache-2.0): credential shape families.
- TruffleHog (AGPL-3.0): detector families only; no code used,
  because AGPL terms do not fit this closed app.
- GLiNER Arabic: not used. A transformer model needs a large
  bundled model or a server, which breaks the offline/no-server
  product rule; Arabic is covered by label + pattern detection.

Arabic-Indic and Persian digits are normalized one-for-one to
ASCII before matching, so every range maps exactly onto the
original text and only the sensitive value is covered, never
its label.

Accuracy is measured by `testPrecisionRecallOnDocumentedDataset`
in ScanovaTests (documented samples, printed tp/fp/fn). No
claim of full accuracy: OCR quality and unseen formats can
still miss values, which is why suggestions need user approval.
