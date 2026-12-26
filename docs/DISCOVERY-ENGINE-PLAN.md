# Invoice Discovery Engine — plan comparison (2026-12-26)

Rule: offline, on-device, no server, no document ever sent outside.
Arabic + English are primary. Accuracy of field assignment beats
extracting more numbers into wrong fields.

## Plans studied

| Plan | Engine | Arabic | Tables/layout | Offline | Verdict |
|---|---|---|---|---|---|
| A | Apple Vision `VNRecognizeTextRequest` (.accurate) + own row reconstruction + label dictionary + field-type validation + arithmetic checks | Yes, queried at runtime via `supportedRecognitionLanguages` | Own geometry (row bands, RTL/LTR order, cell rows) | Yes | **Chosen now** |
| B | Apple Vision `RecognizeDocumentsRequest` (iOS 26) structured tables/lists/data detection | Yes (Vision languages) | Native tables | Yes | Phase 2: needs iOS 26 SDK as the only CI SDK; deployment target is iOS 17 and the Intel CI SDK cannot compile it. Wire behind availability once CI is SDK-26-only, keep Plan A fallback |
| C | Google ML Kit Text Recognition v2 (on-device) | **No Arabic script** (Latin/Chinese/Devanagari/Japanese/Korean only) | Blocks/lines only | Yes | Rejected: fails the primary language |
| D | Google Document AI / Azure Document Intelligence / AWS Textract (cloud) | OCR yes; Google Invoice Parser reportedly has no Arabic | Strong structured fields | **No** — documents leave the device, per-page cost, account/keys | Rejected by the offline/privacy/no-cost rule |
| E | Bundled open model (PP-OCR Arabic / Surya) via Core ML/ONNX | PP-OCRv5 has an Arabic recognizer | Own layout still needed | Yes | Future option only: model size, licence review, and unproven gain over Vision on Saudi invoices; revisit if Vision Arabic quality is the measured bottleneck |
| F | Apple Foundation Models (on-device LLM, iOS 26) as field assigner | Arabic locale reportedly unsupported | n/a | Yes | Rejected for Arabic; deterministic validation is also more auditable for money fields |

## What Plan A does (implemented)

1. PDF text layer first (exact characters, real page boundaries);
   OCR only for scanned pages.
2. One central Vision configuration: `.accurate`, language
   correction, runtime language query (Arabic variant actually
   supported by the OS, then English), invoice custom words,
   minimum text height so small receipt print is not dropped.
3. Layout: OCR segments rebuilt into visual rows by vertical-band
   overlap; known label leads its row; Arabic rows right-to-left,
   English left-to-right; multi-cell rows joined with `|`.
4. Understanding: ~120 canonical field keys with ar/en synonyms,
   document-type recognition, item taxonomy with unknown items
   preserved verbatim, index-first Arabic item rows keep the item
   name from the text cell.
5. Validation before display: field-type checks (phone must be
   phone-like, date must parse, seller must not be an item row,
   signature must not be tax text, identifiers must carry a digit),
   money fields must hold amounts, arithmetic cross-checks.
   Rejected values are dropped and flagged "needs review" with a
   confidence score — never shown as fact, never invented.

## Honest limits

- OCR quality bounds everything: a garbled merchant name stays
  garbled; validation stops it landing in the wrong field but
  cannot recover characters Vision misread.
- Confidence is a coverage heuristic, not calibrated probability.
- No precision/recall measurement on a real invoice corpus yet;
  tests cover Saudi tax, restaurant receipt, English worldwide,
  credit note, rent, and the index-first screenshot layout.
- Plan B (native iOS 26 tables) is the strongest next step once
  the build SDK allows it; it must be A/B tested against Plan A
  on the same fixtures before replacing anything.

## Sources

- https://github.com/gunnarguy/openintelligence/blob/HEAD/Docs/Archive/APPLE_DOCUMENT_INTELLIGENCE.md
- https://medium.com/@ahmedrefatsaid/your-national-id-shouldnt-leave-your-phone-a-private-id-scanner-with-apple-vision-530dce3bcd3e
- https://dev.to/prem_singh_1997/from-pixels-to-text-google-ml-kit-ocr-on-android-with-a-kmp-core-25kh
- https://textdet.com/guides/text-detection-android-ios
- https://dalili.tools/en/guides/arabic-ocr-document-ai-2026
- https://arxiv.org/html/2610.25235

## Sources studied 2026-12-26 (user-supplied)

- Apple, "Recognizing Text in Images"
  (https://developer.apple.com/documentation/vision/recognizing-text-in-images):
  all Vision processing on-device; accurate path is a neural
  string/line reader; language support depends on path+revision —
  query `supportedRecognitionLanguages(for:revision:)`; language
  order sets priority; `customWords` only works with language
  correction enabled. Applied exactly: runtime language query
  (Arabic first), correction on, invoice custom words.
- no-problem-dev/swift-document-scanner
  (https://github.com/no-problem-dev/swift-document-scanner),
  **MIT licence** — studied, no code copied; own implementation.
  Applicable ideas: per-line geometry preserved for column layout
  (already done), receipt presets lowering minimum text height
  (applied: `minimumTextHeight = 0.01`), and their warning that
  dictionary correction can rewrite product names — we keep
  correction on for Arabic labels but constrain it with custom
  words and reject wrong-type values downstream. Not adopted:
  their bundled YOLOv12n-DocLayNet layout model (weights licence
  and size unverified, gain unproven for invoices) and camera
  auto-capture (outside this mission's scope).
