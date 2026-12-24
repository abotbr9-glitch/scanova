import XCTest
@testable import Scanova

final class ShieldStudioTests: XCTestCase {
    func testAddMoveResizeClamp() {
        var s = ShieldStudioState()
        let id = s.add(pageIndex: 0, rect: CGRect(x: 0.9, y: 0.9, width: 0.5, height: 0.5),
                       color: .black)
        let r = s.regions[0].rect
        XCTAssertLessThanOrEqual(r.maxX, 1); XCTAssertLessThanOrEqual(r.maxY, 1)
        s.moveSelected(dx: -0.2, dy: -0.2)
        XCTAssertEqual(s.regions[0].rect.minX, r.minX - 0.2, accuracy: 0.001)
        s.resize(id, toBottomRight: CGPoint(x: 0.8, y: 0.8))
        XCTAssertEqual(s.regions[0].rect.maxX, 0.8, accuracy: 0.001)
    }
    func testMultiSelectDuplicateDeleteUndoRedo() {
        var s = ShieldStudioState()
        let a = s.add(pageIndex: 0, rect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05), color: .black)
        let b = s.add(pageIndex: 1, rect: CGRect(x: 0.1, y: 0.3, width: 0.2, height: 0.05), color: .navy)
        s.selected = [a, b]
        s.duplicateSelected()
        XCTAssertEqual(s.regions.count, 4)
        XCTAssertEqual(s.selected.count, 2)
        s.deleteSelected()
        XCTAssertEqual(s.regions.count, 2)
        s.undo(); XCTAssertEqual(s.regions.count, 4)
        s.redo(); XCTAssertEqual(s.regions.count, 2)
        XCTAssertEqual(s.regions(onPage: 1).count, 1)
    }
    func testRecolor() {
        var s = ShieldStudioState()
        _ = s.add(pageIndex: 0, rect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05), color: .black)
        s.recolorSelected(.white)
        XCTAssertEqual(s.regions[0].color, .white)
        XCTAssertEqual(s.regions[0].locatedRect.colorRaw, "white")
    }
    func testSuggestionPendingByDefaultAndConfidence() {
        let f = SensitiveFinding(kind: .iban, text: "SA0380000000608010167519",
                                 range: NSRange(location: 0, length: 24))
        let located = ShieldSuggestion(finding: f, located: true)
        XCTAssertEqual(located.status, .pending)
        XCTAssertGreaterThan(located.confidence, 0.9)
        let unlocated = ShieldSuggestion(finding: f, located: false)
        XCTAssertLessThan(unlocated.confidence, 0.6)
    }
    func testTemplates() {
        XCTAssertTrue(ShieldTemplate.banking.matches(.iban))
        XCTAssertFalse(ShieldTemplate.banking.matches(.medicalFile))
        XCTAssertTrue(ShieldTemplate.medical.matches(.insurancePolicy))
        XCTAssertTrue(ShieldTemplate.all.matches(.plate))
    }
    func testPrivacyAudit() {
        let f = SensitiveFinding(kind: .idNumber, text: "1234567890",
                                 range: NSRange(location: 0, length: 10))
        let s = ShieldSuggestion(finding: f, located: true)
        let info = PDFStructureInfo(pageCount: 2, hasTextLayer: true,
                                    annotationCount: 1, metadataKeys: ["Author"])
        let issues = PrivacyAudit.build(suggestions: [s], locatedPages: [s.id: 1], info: info)
        XCTAssertEqual(issues.count, 4)
        XCTAssertEqual(issues.first?.severity, .critical)
        XCTAssertEqual(issues.first?.pageIndex, 1)
        var ignored = s; ignored.status = .ignored
        XCTAssertEqual(PrivacyAudit.build(suggestions: [ignored],
                                          locatedPages: [:], info: PDFStructureInfo()).count, 0)
    }
    func testSessionRoundtripAndRestore() throws {
        let suite = "shield-studio-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let docID = UUID()
        let session = ShieldSession(
            documentID: docID,
            regions: [ShieldRegion(pageIndex: 0,
                                   rect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.04),
                                   color: .navy)],
            decisions: [ShieldSession.decisionKey(kind: .iban, text: "SA03 8000"): .approved],
            pageIndex: 0, color: .navy, savedAt: Date())
        ShieldSessionStore.save(session, defaults: defaults)
        let loaded = ShieldSessionStore.load(documentID: docID, defaults: defaults)
        XCTAssertEqual(loaded?.regions.count, 1)
        XCTAssertEqual(loaded?.decisions.values.first, .approved)
        ShieldSessionStore.clear(documentID: docID, defaults: defaults)
        XCTAssertNil(ShieldSessionStore.load(documentID: docID, defaults: defaults))
    }
    func testStructureInfoOnGeneratedPDF() {
        let pdf = PDFService.makePDF(text: "National ID: 1234567890", title: "T")
        let info = PDFService.structureInfo(of: pdf)
        XCTAssertEqual(info.pageCount, 1)
    }
    func testColoredRedactionHasNoTextLayer() {
        let pdf = PDFService.makePDF(text: "Secret 1234567890", title: "T")
        let out = PDFService.redactPermanent(pdf: pdf, rects: [
            .init(pageIndex: 0, rect: CGRect(x: 0.05, y: 0.05, width: 0.6, height: 0.08),
                  colorRaw: ShieldColor.white.rawValue)])
        XCTAssertNotNil(out)
        XCTAssertTrue(PDFService.extractText(from: out!)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertTrue(PDFService.structureInfo(of: out!).metadataKeys
            .allSatisfy { !$0.isEmpty })
    }
}

final class ShieldCanvasTests: XCTestCase {
    let viewport = CGSize(width: 360, height: 460)
    func testPageFullyFitsAtZoomOne() {
        // Tall A4-like page: whole page inside viewport, nothing cut.
        let fit = ShieldCanvasTransform.fitSize(
            image: CGSize(width: 1000, height: 1414), viewport: viewport)
        XCTAssertLessThanOrEqual(fit.width, viewport.width)
        XCTAssertLessThanOrEqual(fit.height, viewport.height)
        let t = ShieldCanvasTransform()
        let o = t.origin(fit: fit, viewport: viewport)
        XCTAssertGreaterThanOrEqual(o.x, 0); XCTAssertGreaterThanOrEqual(o.y, 0)
        XCTAssertLessThanOrEqual(o.x + fit.width, viewport.width)
        XCTAssertLessThanOrEqual(o.y + fit.height, viewport.height)
        // Wide page too.
        let fitW = ShieldCanvasTransform.fitSize(
            image: CGSize(width: 1600, height: 900), viewport: viewport)
        XCTAssertLessThanOrEqual(fitW.width, viewport.width)
        XCTAssertLessThanOrEqual(fitW.height, viewport.height)
    }
    func testPinchKeepsPointUnderFingersAndPanClamps() {
        let fit = ShieldCanvasTransform.fitSize(
            image: CGSize(width: 1000, height: 1414), viewport: viewport)
        let anchor = CGPoint(x: 180, y: 200)
        let before = ShieldCanvasTransform().normalized(anchor, fit: fit, viewport: viewport)
        let zoomed = ShieldCanvasTransform().zoomed(
            to: 3, anchor: anchor, fit: fit, viewport: viewport)
        let after = zoomed.normalized(anchor, fit: fit, viewport: viewport)
        XCTAssertEqual(before.x, after.x, accuracy: 0.001)
        XCTAssertEqual(before.y, after.y, accuracy: 0.001)
        // Dragging far past the edge clamps: page edge stops at viewport edge.
        let panned = ShieldCanvasTransform(zoom: 3, offset: CGSize(width: 9999, height: -9999))
            .clamped(fit: fit, viewport: viewport)
        let o = panned.origin(fit: fit, viewport: viewport)
        let c = panned.contentSize(fit: fit)
        XCTAssertEqual(o.x, 0, accuracy: 0.001)
        XCTAssertEqual(o.y + c.height, viewport.height, accuracy: 0.001)
        // Zoom back to 1 re-centers fully.
        let reset = panned.zoomed(to: 1, anchor: anchor, fit: fit, viewport: viewport)
        XCTAssertEqual(reset.offset, .zero)
    }
    func testLiveMoveAndCornerResize() {
        var s = ShieldStudioState()
        let id = s.add(pageIndex: 0, rect: CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.1),
                       color: .black)
        s.beginLiveEdit()
        s.moveLive(originals: [id: s.regions[0].rect], dx: 0.1, dy: 0.05)
        XCTAssertEqual(s.regions[0].rect.minX, 0.3, accuracy: 0.001)
        s.undo()  // one checkpoint for the whole drag
        XCTAssertEqual(s.regions[0].rect.minX, 0.2, accuracy: 0.001)
        s.resizeLive(id, corner: .bottomRight, to: CGPoint(x: 0.7, y: 0.45))
        XCTAssertEqual(s.regions[0].rect.maxX, 0.7, accuracy: 0.001)
        XCTAssertEqual(s.regions[0].rect.maxY, 0.45, accuracy: 0.001)
        s.resizeLive(id, corner: .topLeft, to: CGPoint(x: 0.1, y: 0.1))
        XCTAssertEqual(s.regions[0].rect.minX, 0.1, accuracy: 0.001)
        // Dragging a corner past the opposite edge stops at minimum size.
        s.resizeLive(id, corner: .bottomRight, to: CGPoint(x: 0.0, y: 0.0))
        XCTAssertGreaterThanOrEqual(s.regions[0].rect.width, 0.02)
        XCTAssertGreaterThanOrEqual(s.regions[0].rect.height, 0.015)
    }

    func testDeleteButtonDeletesSelectedThenLastOnPage() {
        var s = ShieldStudioState()
        s.add(pageIndex: 0, rect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05), color: .black)
        s.add(pageIndex: 0, rect: CGRect(x: 0.1, y: 0.3, width: 0.2, height: 0.05), color: .black)
        s.selectOnly(nil)
        XCTAssertTrue(s.deleteSelectedOrLast(onPage: 0))
        XCTAssertEqual(s.regions.count, 1)
        XCTAssertEqual(s.regions[0].rect.minY, 0.1, accuracy: 0.001)
        XCTAssertTrue(s.deleteSelectedOrLast(onPage: 0))
        XCTAssertTrue(s.regions.isEmpty)
        XCTAssertFalse(s.deleteSelectedOrLast(onPage: 0))
    }
}
