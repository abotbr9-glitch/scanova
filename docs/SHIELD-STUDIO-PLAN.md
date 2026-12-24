# Smart Shield Studio — plan tied to existing files

Branch: `feature/shield-studio` (no merge, no TestFlight in this stage).

## Audit of current state (before)
- `Scanova/Views/ToolsView.swift` `ShieldView`: detection auto-selected
  every finding (`edit.chosen = Set(findings.map(\.id))`) — the engine
  decided, user only unchecked. Manual drag existed but regions could
  not be moved/resized/deleted/duplicated/multi-selected; no zoom,
  no color, no confidence, no audit, no session restore.
- `Scanova/Services/TextServices.swift`: detection (label-anchored +
  validated standalone), locating, `ShieldEditState` undo/redo — kept.
- `Scanova/Services/PDFService.swift`: irreversible raster burn +
  empty metadata + OCR repair-loop verification — kept and reused.

## Implemented this stage
- `Scanova/Services/ShieldStudio.swift` (new): `ShieldRegion`,
  `ShieldStudioState` (add/move/resize/delete/duplicate/multi-select/
  recolor/undo/redo, clamped normalized geometry), `ShieldSuggestion`
  (pending by default, confidence, approve/ignore), `ShieldTemplate`
  (all/identity/banking/medical), `PrivacyAudit` + `PDFStructureInfo`,
  `ShieldSession` autosave/restore/history + default-color preference
  (local UserDefaults only).
- `Scanova/Views/ShieldStudioView.swift` (new): pick → scan →
  suggestions with type/confidence/approve/ignore + templates →
  manual drag-draw, tap multi-select, drag-move, corner resize,
  duplicate/delete/undo/redo, color, zoom, page navigation →
  Privacy Audit list (tap jumps to page) → export + share.
  `ToolsView` shield destination now opens Studio; old `ShieldView`
  kept untouched for rollback comparison.
- `PDFService`: `LocatedRect.colorRaw` (default black, backward
  compatible), burn uses chosen color; `structureInfo(of:)` for audit.
- `ScanovaTests/ShieldStudioTests.swift`: state editing, clamp,
  multi/duplicate/delete/undo/redo, recolor, pending-by-default +
  confidence, templates, audit, session roundtrip, structure info,
  colored export has no text layer.

## Honest gaps (not claimed)
- Face/signature/stamp auto-detection: manual regions only.
- Batch multi-document processing: not in this stage.
- iPad layout: app target is iPhone-only (`TARGETED_DEVICE_FAMILY 1`);
  Studio uses scroll/zoom but no iPad-specific layout.
- Vision OCR accuracy on device is device-only verification; CI
  proves compile + unit logic, not real-photo detection quality.
- Confidence is a disclosed heuristic, not a calibrated probability.
