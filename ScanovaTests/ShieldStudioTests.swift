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
    func testSaveWarningOnlyForVisibleUnredactedValues() {
        func suggestion(_ text: String, located: Bool = true,
                        status: SuggestionStatus = .pending) -> ShieldSuggestion {
            var s = ShieldSuggestion(
                finding: SensitiveFinding(kind: .phone, text: text,
                                          range: NSRange(location: 0, length: text.count)),
                located: located)
            s.status = status
            return s
        }
        let rect = PDFService.LocatedRect(
            pageIndex: 0, rect: CGRect(x: 0.2, y: 0.3, width: 0.2, height: 0.03))
        let located = ["0501234567": [rect], "0555000111": [rect]]
        // Pending + uncovered -> warns.
        XCTAssertEqual(PrivacyAudit.unredacted(
            [suggestion("0501234567")], located: located, regions: []).count, 1)
        // Approved (burned on export) and ignored -> no warning.
        XCTAssertTrue(PrivacyAudit.unredacted(
            [suggestion("0501234567", status: .approved)],
            located: located, regions: []).isEmpty)
        XCTAssertTrue(PrivacyAudit.unredacted(
            [suggestion("0501234567", status: .ignored)],
            located: located, regions: []).isEmpty)
        // Manually covered on the same page -> no warning.
        let cover = ShieldRegion(pageIndex: 0,
                                 rect: CGRect(x: 0.19, y: 0.29, width: 0.22, height: 0.05))
        XCTAssertTrue(PrivacyAudit.unredacted(
            [suggestion("0501234567")], located: located, regions: [cover]).isEmpty)
        // Partial cover, wrong page, or unlocated -> still warns.
        let partial = ShieldRegion(pageIndex: 0,
                                   rect: CGRect(x: 0.2, y: 0.3, width: 0.1, height: 0.03))
        XCTAssertEqual(PrivacyAudit.unredacted(
            [suggestion("0501234567")], located: located, regions: [partial]).count, 1)
        let wrongPage = ShieldRegion(pageIndex: 1, rect: cover.rect)
        XCTAssertEqual(PrivacyAudit.unredacted(
            [suggestion("0501234567")], located: located, regions: [wrongPage]).count, 1)
        XCTAssertEqual(PrivacyAudit.unredacted(
            [suggestion("0555000111", located: false)],
            located: located, regions: [cover]).count, 1)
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

final class ShieldHardTestTests: XCTestCase {
    /// Every sensitive value in the user's 10-page secret10.pdf,
    /// each page different, English labels. Detection must return
    /// the EXACT value (no truncation, no label attached).
    func testSecret10EveryValueExact() {
        let text = """
        Page 1 - Personal
        Name: Person1
        National ID: 1018765432
        Passport: X1234567
        Phone: 0511234567
        Email: person1@example.com
        Page 2 - Bank
        Bank: Bank2
        IBAN: SA2420000001234567891234
        Account: 608010167529
        Card: 4111 1111 1111 1112
        SWIFT: RJHISAR2
        Page 3 - Crypto
        Binance UID: 123456783
        BTC Wallet: bc1qxy3examplewallet
        ETH Wallet: 0x1234567890abcdef3
        API Key: testkey3abcdef
        Secret: testsecret3xyz
        Page 4 - Medical
        Patient ID: MED-7784
        Insurance: INS-556674
        Blood Type: O+
        Doctor: Dr Test4
        Phone: 0555000114
        Page 5 - Company
        CR: 1010123455
        VAT: 300123456700005
        Tax ID: TAX-59988
        Employee ID: EMP-4455
        Salary: 15005 SAR
        Page 6 - University
        Student ID: STU-778896
        Email: student6@university.example
        GPA: 3.6
        Phone: 0501234566
        Page 7 - Travel
        Passport: Y7876543
        Visa: VISA-7112233
        Flight: SV700
        Seat: 7A
        Booking: ABC723
        Page 8 - Vehicle
        Plate: ABC 8234
        VIN: 1HGCM82633A823456
        License: DL-898765
        Insurance: CAR-INS-8
        Page 9 - Accounts
        Username: user9
        Password: TestPass9!
        OTP: 456789
        Recovery Email: rec9@example.com
        2FA Secret: JBSWY3DPEHPK3PX9
        Page 10 - Government
        Iqama: 21087654321
        Border No: B10123456
        Absher ID: AB10998877
        Address: Riyadh District 10
        Postal: 123410
        """
        let found = SensitiveShield.dedupedFindings(SensitiveShield.detect(in: text))
        let values = Set(found.map(\.text))
        let expected = [
            "Person1", "1018765432", "X1234567", "0511234567", "person1@example.com",
            "SA2420000001234567891234", "608010167529", "4111 1111 1111 1112", "RJHISAR2",
            "123456783", "bc1qxy3examplewallet", "0x1234567890abcdef3",
            "testkey3abcdef", "testsecret3xyz",
            "MED-7784", "INS-556674", "O+", "Dr Test4", "0555000114",
            "1010123455", "300123456700005", "TAX-59988", "EMP-4455", "15005 SAR",
            "STU-778896", "student6@university.example", "0501234566",
            "Y7876543", "VISA-7112233", "SV700", "ABC723",
            "ABC 8234", "1HGCM82633A823456", "DL-898765", "CAR-INS-8",
            "user9", "TestPass9!", "456789", "rec9@example.com", "JBSWY3DPEHPK3PX9",
            "21087654321", "B10123456", "AB10998877", "Riyadh District 10", "123410",
        ]
        for v in expected {
            XCTAssertTrue(values.contains(v), "missing or inexact: \(v) — got \(values.sorted())")
        }
        // Ordinary values stay visible.
        XCTAssertFalse(values.contains("3.6"))
        XCTAssertFalse(values.contains("7A"))
    }

    func testArabicLabelsExact() {
        let text = """
        الاسم: سلطان الشراري
        رقم الهوية: 1018765432
        رقم الإقامة: 2108765432
        رقم الجوال: 0555950744
        البريد الإلكتروني: test@example.com
        رقم الحساب: 608010167519
        الآيبان: SA4420000001234567891234
        التأمين: INS-556677
        السجل التجاري: 1010123456
        الرقم الضريبي: 300123456700003
        الرقم الوظيفي: EMP-445566
        الراتب: 15000
        الرقم الجامعي: STU-778899
        التأشيرة: VISA-7112233
        رقم الحجز: ABC723
        اللوحة: ABC 1234
        اسم المستخدم: user9
        كلمة المرور: TestPass9
        رمز التحقق: 456789
        رقم الحدود: B10123456
        العنوان: الرياض حي النرجس
        الرمز البريدي: 123410
        المحفظة: bc1qxy3examplewallet
        """
        let values = Set(SensitiveShield.detect(in: text).map(\.text))
        for v in ["سلطان الشراري", "1018765432", "2108765432", "0555950744",
                  "test@example.com", "608010167519", "SA4420000001234567891234",
                  "INS-556677", "1010123456", "300123456700003", "EMP-445566",
                  "15000", "STU-778899", "VISA-7112233", "ABC723", "ABC 1234",
                  "user9", "TestPass9", "456789", "B10123456",
                  "الرياض حي النرجس", "123410", "bc1qxy3examplewallet"] {
            XCTAssertTrue(values.contains(v), "missing Arabic: \(v) — got \(values.sorted())")
        }
    }

    func testCategoryChipsTranslate() {
        let en = L(ar: false), ar = L(ar: true)
        XCTAssertEqual(categoryTitle("شخصي", en), "Personal")
        XCTAssertEqual(categoryTitle("عمل", en), "Work")
        XCTAssertEqual(categoryTitle("فواتير", en), "Invoices")
        XCTAssertEqual(categoryTitle("عقود", en), "Contracts")
        XCTAssertEqual(categoryTitle("هوية ومستندات", en), "ID & Documents")
        XCTAssertEqual(categoryTitle("تعليم", en), "Education")
        XCTAssertEqual(categoryTitle("أخرى", en), "Other")
        XCTAssertEqual(categoryTitle("تعليم", ar), "تعليم")
        XCTAssertEqual(categoryTitle("مجلدي الخاص", en), "مجلدي الخاص")
    }

    func testDeleteManualOnlyUndoRedoAndEdgeResize() {
        var s = ShieldStudioState()
        let a = s.add(pageIndex: 0, rect: CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.1),
                      color: .black)
        // Edge handles resize one axis only (full width/height control).
        s.beginLiveEdit()
        s.resizeLive(a, corner: .right, to: CGPoint(x: 0.8, y: 0.99))
        XCTAssertEqual(s.regions[0].rect.maxX, 0.8, accuracy: 0.001)
        XCTAssertEqual(s.regions[0].rect.maxY, 0.3, accuracy: 0.001)
        s.resizeLive(a, corner: .bottom, to: CGPoint(x: 0.01, y: 0.6))
        XCTAssertEqual(s.regions[0].rect.maxY, 0.6, accuracy: 0.001)
        XCTAssertEqual(s.regions[0].rect.minX, 0.2, accuracy: 0.001)
        // Delete removes the manual mark; undo brings it back; redo deletes again.
        XCTAssertTrue(s.deleteSelectedOrLast(onPage: 0))
        XCTAssertTrue(s.regions.isEmpty)
        s.undo(); XCTAssertEqual(s.regions.count, 1)
        s.redo(); XCTAssertTrue(s.regions.isEmpty)
        s.undo(); XCTAssertEqual(s.regions.count, 1)
        // Nothing manual on another page: delete does nothing there.
        XCTAssertFalse(s.deleteSelectedOrLast(onPage: 3))
        XCTAssertEqual(s.regions.count, 1)
    }
}

// MARK: - Detection engine: ar/en/mixed, numerals, credentials
final class DetectionEngineTests: XCTestCase {
    private func values(_ text: String) -> [String] {
        SensitiveShield.detect(in: text).map(\.text)
    }
    func testMandatoryExamplesValueOnly() {
        let cases: [(String, String, String)] = [
            ("Password: Sultan123!", "Sultan123!", "Password"),
            ("كلمة المرور: Sultan123!", "Sultan123!", "كلمة المرور"),
            ("API Key: sk-123456789abcdef", "sk-123456789abcdef", "API Key"),
            ("رقم الهوية: ١٠٢٣٤٥٦٧٨٩", "١٠٢٣٤٥٦٧٨٩", "رقم الهوية"),
            ("Email: test@example.com", "test@example.com", "Email"),
        ]
        for (input, value, label) in cases {
            let found = SensitiveShield.detect(in: input)
            XCTAssertTrue(found.contains { $0.text == value }, "\(input) -> \(found.map(\.text))")
            XCTAssertFalse(found.contains { $0.text.contains(label) }, "label covered: \(input)")
            for f in found {
                XCTAssertEqual((input as NSString).substring(with: f.range), f.text)
            }
        }
    }
    func testPersianAndArabicIndicNumeralsPositionPreserving() {
        // Persian digits ID + phone, Arabic-Indic account
        let input = "رقم الهوية: ۱۰۲۳۴۵۶۷۸۹\nرقم الحساب: ٦٠٨٠١٠١٦٧٥١٩\nPhone: ۰۵۵۱۲۳۴۵۶۷"
        let found = values(input)
        XCTAssertTrue(found.contains("۱۰۲۳۴۵۶۷۸۹"), "\(found)")
        XCTAssertTrue(found.contains("٦٠٨٠١٠١٦٧٥١٩"), "\(found)")
        let n = SensitiveShield.normalizedDigitsPreservingPositions(input)
        XCTAssertEqual((n as NSString).length, (input as NSString).length)
        XCTAssertTrue(n.contains("1023456789"))
    }
    func testStandaloneCredentials() {
        let input = """
        token sk-live-1234567890abcdefXYZ end
        ghp_1234567890abcdefghijklmnopqrstuvwxyz12
        AKIAIOSFODNN7EXAMPLE
        eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.signaturepart123
        Authorization: Bearer abcdef1234567890.token
        api_key = "quotedsecret123"
        -----BEGIN RSA PRIVATE KEY-----
        MIIBVAIBADANBgkqhkiG9w0BAQEFAASCAT4=
        -----END RSA PRIVATE KEY-----
        """
        let found = values(input)
        for v in ["sk-live-1234567890abcdefXYZ",
                  "ghp_1234567890abcdefghijklmnopqrstuvwxyz12",
                  "AKIAIOSFODNN7EXAMPLE",
                  "abcdef1234567890.token", "quotedsecret123"] {
            XCTAssertTrue(found.contains(v), "missing \(v) in \(found)")
        }
        XCTAssertTrue(found.contains { $0.contains("BEGIN RSA PRIVATE KEY") && $0.contains("END RSA PRIVATE KEY") })
    }
    func testMixedMultipleAndOrdinaryText() {
        let input = "تواصل ahmed@example.com أو 0551234567 وكلمة المرور: Sultan123! والمبلغ 500 ريال وعدد 3"
        let found = values(input)
        XCTAssertTrue(found.contains("ahmed@example.com"))
        XCTAssertTrue(found.contains("Sultan123!"))
        XCTAssertFalse(found.contains("500"))
        XCTAssertTrue(SensitiveShield.detect(in: "اجتماع غدا الساعة 3 لمناقشة التصميم الجديد").isEmpty)
        XCTAssertTrue(SensitiveShield.detect(in: "Invoice No: INV-2026-001 Total: 199.99 SAR Quantity: 3").isEmpty)
    }
    /// Documented dataset: expected values per sample; ordinary
    /// samples expect none. Precision/recall measured, not claimed.
    func testPresidioLabelsAndSaudiChecksum() {
        let cases: [(String, String)] = [
            ("Authentication Code: 739201", "739201"),
            ("رمز التأكيد: 482910", "482910"),
            ("رمز المصادقة: Ab12Cd", "Ab12Cd"),
            ("Database Password: DbPass9!", "DbPass9!"),
            ("كلمة مرور قاعدة البيانات: DbPass9!", "DbPass9!"),
            ("Connection String: Server=db;User=sa", "Server=db;User=sa"),
            ("Credit Card Number: 4111 1111 1111 1111", "4111 1111 1111 1111"),
            ("رقم بطاقة الائتمان: 4111111111111111", "4111111111111111"),
            ("Passport Number: X1234567", "X1234567"),
            ("Mobile Number: 0551234567", "0551234567"),
            ("Email Address: a@b.com", "a@b.com"),
        ]
        for (input, value) in cases {
            XCTAssertTrue(values(input).contains(value), "\(input) -> \(values(input))")
        }
        XCTAssertTrue(SensitiveShield.saudiIDChecksumValid("1087654321"))
        XCTAssertTrue(SensitiveShield.saudiIDChecksumValid("١٠٨٧٦٥٤٣٢١"))
        XCTAssertFalse(SensitiveShield.saudiIDChecksumValid("1234567890"))
        // Unlabelled valid ID detected; unlabelled invalid run ignored;
        // labelled invalid-checksum value still flagged (OCR safety).
        XCTAssertTrue(values("id 1087654321 end").contains("1087654321"))
        XCTAssertFalse(values("order 1234567890 end").contains("1234567890"))
        XCTAssertTrue(values("رقم الهوية: 1234567890").contains("1234567890"))
    }
    func testPrecisionRecallOnDocumentedDataset() {
        let dataset: [(String, [String])] = [
            ("Password: Sultan123!", ["Sultan123!"]),
            ("كلمة المرور: Sultan123!", ["Sultan123!"]),
            ("API Key: sk-123456789abcdef", ["sk-123456789abcdef"]),
            ("رقم الهوية: ١٠٢٣٤٥٦٧٨٩", ["١٠٢٣٤٥٦٧٨٩"]),
            ("رقم الهوية: ۱۰۲۳۴۵۶۷۸۹", ["۱۰۲۳۴۵۶۷۸۹"]),
            ("Email: test@example.com", ["test@example.com"]),
            ("IBAN: SA0380000000608010167519", ["SA0380000000608010167519"]),
            ("رقم الحساب: 608010167519", ["608010167519"]),
            ("Call +966551234567 or mail a@b.com", ["+966551234567", "a@b.com"]),
            ("Card: 4111 1111 1111 1111 CVV: 123", ["4111 1111 1111 1111", "123"]),
            ("اجتماع الفريق غدا لمناقشة الخطة", []),
            ("Invoice Total: 199.99 SAR Quantity: 3 Date: 23/12/2026", []),
            ("The quick brown fox jumps over 13 lazy dogs", []),
        ]
        var tp = 0, fp = 0, fn = 0
        for (input, expected) in dataset {
            let found = values(input)
            for e in expected { if found.contains(e) { tp += 1 } else { fn += 1 } }
            for f in found where !expected.contains(f) { fp += 1 }
        }
        let precision = Double(tp) / Double(max(1, tp + fp))
        let recall = Double(tp) / Double(max(1, tp + fn))
        print("DETECTION DATASET tp=\(tp) fp=\(fp) fn=\(fn) precision=\(precision) recall=\(recall)")
        XCTAssertGreaterThanOrEqual(recall, 0.9)
        XCTAssertGreaterThanOrEqual(precision, 0.8)
    }

    func testLargeDocumentMemoryGuards() {
        // 50-page save crashed: previews shrink, pages render one by one.
        XCTAssertEqual(PDFService.previewMaxDimension(pageCount: 50), 800)
        XCTAssertEqual(PDFService.previewMaxDimension(pageCount: 20), 1000)
        XCTAssertEqual(PDFService.previewMaxDimension(pageCount: 5), 1400)
        let pdf = PDFService.makePDF(images: (0..<50).map { _ in
            UIGraphicsImageRenderer(size: CGSize(width: 200, height: 280)).image {
                $0.cgContext.setFillColor(UIColor.white.cgColor)
                $0.cgContext.fill(CGRect(x: 0, y: 0, width: 200, height: 280))
            }
        })
        XCTAssertEqual(PDFService.pageCount(of: pdf), 50)
        XCTAssertNotNil(PDFService.pageImage(from: pdf, at: 49, maxDimension: 800))
        XCTAssertNil(PDFService.pageImage(from: pdf, at: 50, maxDimension: 800))
        var progress: [(Int, Int)] = []
        let out = PDFService.redactPermanent(
            pdf: pdf,
            rects: [.init(pageIndex: 49, rect: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.05))],
            progress: { progress.append(($0, $1)) })
        XCTAssertNotNil(out)
        XCTAssertEqual(PDFService.pageCount(of: out!), 50)
        XCTAssertEqual(progress.count, 50)
        XCTAssertEqual(progress.last?.0, 50)
        XCTAssertEqual(progress.last?.1, 50)
    }

    func testEditedOCRTextPersistsAndWinsOverReExtraction() throws {
        var doc = ScanDocument(title: "Invoice", fileName: "a.pdf",
                               ocrText: "Total: 5748.85 SAR")
        doc.editedOCRText = "Total: 5748.85 SAR 73838837"
        // Reopen shows the edited text, not a fresh extraction.
        XCTAssertEqual(doc.displayedOCRText, "Total: 5748.85 SAR 73838837")
        // Survives the index.json round-trip (Codable).
        let data = try JSONEncoder().encode(doc)
        let back = try JSONDecoder().decode(ScanDocument.self, from: data)
        XCTAssertEqual(back.displayedOCRText, "Total: 5748.85 SAR 73838837")
        // Old index.json without the new field still decodes.
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        json.removeValue(forKey: "editedOCRText")
        let old = try JSONDecoder().decode(
            ScanDocument.self,
            from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.displayedOCRText, "Total: 5748.85 SAR")
    }

    @MainActor
    func testOCRSaveExactUserFlowReopenShowsWritingInsideFile() async {
        // Exact user flow: import invoice -> OCR -> type after Total ->
        // Save -> close -> reopen file and OCR screen. The edit must
        // appear ON the original page in the same line, with NO
        // extra "edited text" page.
        XCTAssertEqual(
            PDFService.lineEdits(original: "Invoice\nTotal: 5748.85 SAR",
                                 edited: "Invoice\nTotal: 5748.85 SAR 73838837"),
            [PDFService.LineEdit(old: "Total: 5748.85 SAR",
                                 new: "Total: 5748.85 SAR 73838837",
                                 anchor: nil)])
        let store = DocumentStore()
        let pdf = PDFService.makePDF(text: "Total: 5748.85 SAR", title: "Invoice")
        let doc = store.importPDF(data: pdf, title: "OCR-flow-\(UUID().uuidString)")
        let edited = "Invoice\nTotal: 5748.85 SAR 73838837"
        await store.saveEditedOCRText(doc.id, edited)
        let reopened = DocumentStore()
        let back = reopened.documents.first { $0.id == doc.id }
        XCTAssertEqual(back?.displayedOCRText, edited)
        let fileData = reopened.data(for: back!)
        XCTAssertNotNil(fileData)
        // Same single page, edit drawn on it, no appended page/marker.
        XCTAssertEqual(PDFService.pageCount(of: fileData!), 1)
        let extracted = PDFService.extractText(from: fileData!)
        XCTAssertTrue(extracted.contains("Total: 5748.85 SAR 73838837"),
                      "edited line on page: \(extracted)")
        XCTAssertFalse(extracted.contains(PDFService.editedTextMarker))
        // Saving again edits the same line on the same page.
        await reopened.saveEditedOCRText(doc.id, edited + " 999")
        let again = DocumentStore()
        let back2 = again.documents.first { $0.id == doc.id }!
        XCTAssertEqual(back2.displayedOCRText, edited + " 999")
        let data2 = again.data(for: back2)!
        XCTAssertEqual(PDFService.pageCount(of: data2), 1)
        XCTAssertTrue(PDFService.extractText(from: data2)
            .contains("73838837 999"))
        again.deletePermanently([doc.id])
    }

    // MARK: OCR edit placement (exact field, page-matched cover)

    private func fixturePDF(dark: Bool, lines: [(String, CGRect)]) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            ctx.beginPage()
            ctx.cgContext.setFillColor(
                (dark ? UIColor.black : UIColor.white).cgColor)
            ctx.cgContext.fill(page)
            for (text, rect) in lines {
                let rtl = PDFService.editedLineIsRTL(text)
                let para = NSMutableParagraphStyle()
                para.alignment = rtl ? .right : .left
                para.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
                (text as NSString).draw(in: rect, withAttributes: [
                    .font: UIFont.systemFont(ofSize: 16),
                    .foregroundColor: dark ? UIColor.white : UIColor.black,
                    .paragraphStyle: para])
            }
        }
    }

    /// Mean luminance of a page-space rect, sampled by cropping the
    /// rendered page image (crop origin is top-left, like the page).
    private func meanLuminance(of pdf: Data, pageRect: CGRect) -> Double {
        let image = PDFService.pageImage(from: pdf, at: 0,
                                         maxDimension: 1190)!
        let cg = image.cgImage!
        let sx = CGFloat(cg.width) / 595.2
        let sy = CGFloat(cg.height) / 841.8
        let crop = CGRect(x: pageRect.minX * sx, y: pageRect.minY * sy,
                          width: max(1, pageRect.width * sx),
                          height: max(1, pageRect.height * sy))
        guard let part = cg.cropping(to: crop) else { return -1 }
        var bytes = [UInt8](repeating: 0, count: part.width * part.height * 4)
        let ctx = CGContext(data: &bytes, width: part.width,
                            height: part.height, bitsPerComponent: 8,
                            bytesPerRow: part.width * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: part.width,
                                  height: part.height))
        var sum = 0.0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            sum += (Double(bytes[i]) + Double(bytes[i + 1])
                + Double(bytes[i + 2])) / (3 * 255)
        }
        return sum / Double(part.width * part.height)
    }

    /// Fraction of pixels darker (or lighter) than a threshold.
    private func pixelFraction(of pdf: Data, pageRect: CGRect,
                               dark: Bool) -> Double {
        let image = PDFService.pageImage(from: pdf, at: 0,
                                         maxDimension: 1190)!
        let cg = image.cgImage!
        let sx = CGFloat(cg.width) / 595.2
        let sy = CGFloat(cg.height) / 841.8
        let crop = CGRect(x: pageRect.minX * sx, y: pageRect.minY * sy,
                          width: max(1, pageRect.width * sx),
                          height: max(1, pageRect.height * sy))
        guard let part = cg.cropping(to: crop) else { return -1 }
        var bytes = [UInt8](repeating: 0, count: part.width * part.height * 4)
        let ctx = CGContext(data: &bytes, width: part.width,
                            height: part.height, bitsPerComponent: 8,
                            bytesPerRow: part.width * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: part.width,
                                  height: part.height))
        var hit = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let lum = (Double(bytes[i]) + Double(bytes[i + 1])
                + Double(bytes[i + 2])) / (3 * 255)
            if dark ? lum < 0.4 : lum > 0.6 { hit += 1 }
        }
        return Double(hit) / Double(part.width * part.height)
    }

    func testEditedLineCoverIsExactAndDirectionByFirstLetter() {
        let line = CGRect(x: 100, y: 200, width: 180, height: 20)
        XCTAssertEqual(PDFService.editedLineCoverRect(
            lineRect: line, pageSize: CGSize(width: 595.2, height: 841.8)), line)
        let over = CGRect(x: 500, y: 830, width: 300, height: 40)
        let clamped = PDFService.editedLineCoverRect(
            lineRect: over, pageSize: CGSize(width: 595.2, height: 841.8))
        XCTAssertLessThanOrEqual(clamped.maxX, 595.2)
        XCTAssertLessThanOrEqual(clamped.maxY, 841.8)
        XCTAssertTrue(PDFService.editedLineIsRTL("الاسم: سلطان"))
        XCTAssertFalse(PDFService.editedLineIsRTL("Name: sultan الاسم"))
        XCTAssertEqual(PDFService.contrastingTextColor(on: .black), .white)
        XCTAssertEqual(PDFService.contrastingTextColor(on: .white), .black)
    }

    func testOCREditOnDarkPDFNoWhiteBarTextInsideField() async {
        let rect = CGRect(x: 100, y: 100, width: 260, height: 24)
        let pdf = fixturePDF(dark: true, lines: [("Name: OldValue", rect)])
        let out = await PDFService.withEditedLinesOnPage(
            pdf: pdf, original: "Name: OldValue",
            edited: "Name: NewValue")
        XCTAssertNotNil(out)
        XCTAssertTrue(PDFService.extractText(from: out!)
            .contains("Name: NewValue"))
        // Right of the field and below it: still dark, no white bar.
        XCTAssertLessThan(meanLuminance(
            of: out!, pageRect: CGRect(x: 400, y: 100, width: 150, height: 24)), 0.2)
        XCTAssertLessThan(meanLuminance(
            of: out!, pageRect: CGRect(x: 100, y: 150, width: 260, height: 24)), 0.2)
        // Inside the field: dark cover with light glyphs, not white.
        let field = CGRect(x: 100, y: 100, width: 260, height: 24)
        XCTAssertGreaterThan(pixelFraction(of: out!, pageRect: field,
                                           dark: false), 0.01,
                             "edited glyphs visible")
        XCTAssertLessThan(pixelFraction(of: out!, pageRect: field,
                                        dark: false), 0.45,
                          "cover is dark, not a white rectangle")
    }

    func testOCREditArabicAndEnglishOnLightPDFAndImage() async {
        let enRect = CGRect(x: 60, y: 100, width: 260, height: 24)
        let arRect = CGRect(x: 275, y: 180, width: 260, height: 24)
        let original = "Name: OldValue\nالاسم: قديم"
        let edited = "Name: NewValue\nالاسم: سلطان"
        // PDF fixture (text layer).
        let pdf = fixturePDF(dark: false,
                             lines: [("Name: OldValue", enRect),
                                     ("الاسم: قديم", arRect)])
        let outPDF = await PDFService.withEditedLinesOnPage(
            pdf: pdf, original: original, edited: edited)
        XCTAssertNotNil(outPDF)
        XCTAssertEqual(PDFService.pageCount(of: outPDF!), 1)
        XCTAssertGreaterThan(meanLuminance(
            of: outPDF!, pageRect: CGRect(x: 400, y: 100, width: 150, height: 24)), 0.8)
        XCTAssertGreaterThan(meanLuminance(
            of: outPDF!, pageRect: CGRect(x: 60, y: 180, width: 150, height: 24)), 0.8)
        XCTAssertGreaterThan(pixelFraction(of: outPDF!, pageRect: enRect,
                                           dark: true), 0.01,
                             "English edit inside its field")
        XCTAssertGreaterThan(pixelFraction(of: outPDF!, pageRect: arRect,
                                           dark: true), 0.01,
                             "Arabic edit inside its field")

        // Image fixture: rendered page image + OCR text layer at the
        // same positions (as an imported scan carries).
        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let image = UIGraphicsImageRenderer(size: page.size).image { ctx in
            UIColor.white.setFill(); ctx.fill(page)
            for (text, rect) in [("Name: OldValue", enRect),
                                 ("الاسم: قديم", arRect)] {
                let rtl = PDFService.editedLineIsRTL(text)
                let para = NSMutableParagraphStyle()
                para.alignment = rtl ? .right : .left
                para.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
                (text as NSString).draw(in: rect, withAttributes: [
                    .font: UIFont.systemFont(ofSize: 16),
                    .foregroundColor: UIColor.black,
                    .paragraphStyle: para])
            }
        }
        let imagePDF = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            ctx.beginPage()
            image.draw(in: page)
            for (text, rect) in [("Name: OldValue", enRect),
                                 ("الاسم: قديم", arRect)] {
                (text as NSString).draw(in: rect, withAttributes: [
                    .font: UIFont.systemFont(ofSize: 16),
                    .foregroundColor: UIColor.clear])
            }
        }
        let outImage = await PDFService.withEditedLinesOnPage(
            pdf: imagePDF, original: original, edited: edited)
        XCTAssertNotNil(outImage)
        XCTAssertEqual(PDFService.pageCount(of: outImage!), 1)
        XCTAssertTrue(PDFService.extractText(from: outImage!)
            .contains("Name: NewValue"))
        XCTAssertGreaterThan(meanLuminance(
            of: outImage!, pageRect: CGRect(x: 400, y: 100, width: 150, height: 24)), 0.8)
        XCTAssertGreaterThan(pixelFraction(of: outImage!, pageRect: enRect,
                                           dark: true), 0.01,
                             "image edit drawn inside field")
        XCTAssertGreaterThan(pixelFraction(of: outImage!, pageRect: arRect,
                                           dark: true), 0.01,
                             "Arabic image edit inside its field")
    }
}
