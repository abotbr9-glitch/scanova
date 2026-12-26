import XCTest
@testable import Scanova

// MARK: - SensitiveShield

final class SensitiveShieldTests: XCTestCase {

    private func hasKind(_ kind: SensitiveKind, in text: String) -> Bool {
        SensitiveShield.detect(in: text).contains { $0.kind == kind }
    }

    func testDetectsEmail() {
        let input = "Please contact ahmed@example.com for details."
        let findings = SensitiveShield.detect(in: input)

        let email = findings.first { $0.kind == .email }
        XCTAssertNotNil(email)
        XCTAssertTrue(email?.text.contains("ahmed@example.com") ?? false)
    }

    func testEmailFindingRangeMatchesText() throws {
        let input = "Reach me at sara.test@mail.example.org anytime."
        let findings = SensitiveShield.detect(in: input)

        let finding = try XCTUnwrap(findings.first { $0.kind == .email })
        XCTAssertEqual((input as NSString).substring(with: finding.range), finding.text)
    }

    func testDetectsPhoneNumber() {
        // Accept either the international or the local Saudi format.
        let international = hasKind(.phone, in: "Call me on +966551234567 tomorrow.")
        let local = hasKind(.phone, in: "Call me on 0551234567 tomorrow.")
        XCTAssertTrue(international || local)
    }

    func testDetectsCardNumber() {
        // 4111... is the standard Luhn-valid test card number.
        // Accept either the spaced or the compact format.
        let spaced = hasKind(.card, in: "Card: 4111 1111 1111 1111")
        let compact = hasKind(.card, in: "Card: 4111111111111111")
        XCTAssertTrue(spaced || compact)
    }

    func testDetectsIBAN() {
        // Accept either the compact or the spaced IBAN format.
        let compact = hasKind(.iban, in: "IBAN: SA0380000000608010167519")
        let spaced = hasKind(.iban, in: "IBAN: SA03 8000 0000 6080 1016 7519")
        XCTAssertTrue(compact || spaced)
    }

    func testDetectsIDNumber() {
        XCTAssertTrue(hasKind(.idNumber, in: "National ID: 1098765439"))
    }

    func testDetectsPassportNumber() {
        XCTAssertTrue(hasKind(.passport, in: "Passport: A12345678"))
    }

    func testDetectsMultipleFindingsInOneText() {
        let input = "Email ahmed@example.com or call +966551234567."
        XCTAssertTrue(hasKind(.email, in: input))
        XCTAssertTrue(hasKind(.phone, in: input))
    }

    func testNoFindingsInPlainText() {
        let input = "Meeting notes about the new office design and lunch plans."
        XCTAssertTrue(SensitiveShield.detect(in: input).isEmpty)
    }

    func testDetectsSaudiLabeledKinds() {
        let input = """
        Saudi National ID: 1234567890
        Iqama No: 2345678901
        Passport No: X1234567
        Driving License: 3456789012
        Date of Birth: 01/01/1990
        Blood Type: O+
        National Address: RRRD2929
        CR Number: 1010123456
        Tax Number: 300123456700003
        """
        for kind: SensitiveKind in [.idNumber, .iqama, .passport, .license, .dob,
                                    .bloodType, .nationalAddress, .commercialRegister, .taxNumber] {
            XCTAssertTrue(hasKind(kind, in: input), "missing \(kind)")
        }
    }

    func testDetectsBankAndCardDetails() {
        let input = """
        IBAN: SA0380000000608010167519
        Account: 608010167519
        Routing Number: 021000021
        SWIFT: RJHISARI
        Card Number: 4111 1111 1111 1111
        Card Expiry: 12/28
        CVV: 123
        """
        for kind: SensitiveKind in [.iban, .bankAccount, .routing, .swift,
                                    .card, .cardExpiry, .cvv] {
            XCTAssertTrue(hasKind(kind, in: input), "missing \(kind)")
        }
    }

    func testDetectsFilePolicyVehicleAndWorkKinds() {
        let input = """
        Patient File: MED-998877
        Insurance Policy: POL-556677
        Vehicle Plate: ABC 1234
        VIN: 1HGCM82633A123456
        Employee ID: EMP-445566
        Student ID: STU-778899
        """
        for kind: SensitiveKind in [.medicalFile, .insurancePolicy, .plate,
                                    .vin, .employeeId, .studentId] {
            XCTAssertTrue(hasKind(kind, in: input), "missing \(kind)")
        }
    }

    func testDetectsUSAndSecretKinds() {
        let input = "SSN: 123-45-6789, call +1 555-123-4567, Password: hunter2secret"
        XCTAssertTrue(hasKind(.ssn, in: input))
        XCTAssertTrue(hasKind(.phone, in: input))
        XCTAssertTrue(hasKind(.secret, in: input))
    }

    func testDetectsArabicLabeledKinds() {
        let input = "رقم الهوية: 1098765439\nفصيلة الدم: AB-\nرقم الحساب: 608010167519\nرقم الجوال: 0555950744"
        for kind: SensitiveKind in [.idNumber, .bloodType, .bankAccount, .phone] {
            XCTAssertTrue(hasKind(kind, in: input), "missing \(kind)")
        }
    }

    func testInvoiceOrdinaryNumbersNotFlagged() {
        let input = """
        Invoice No: INV-2026-001
        Date: 23/12/2026
        Total: 199.99 SAR
        Tax: 26.09 SAR
        Quantity: 3
        """
        XCTAssertTrue(SensitiveShield.detect(in: input).isEmpty)
    }

    func testFindingsHaveNonEmptyText() {
        let input = "Email ahmed@example.com or call +966551234567."
        for finding in SensitiveShield.detect(in: input) {
            XCTAssertFalse(finding.text.isEmpty)
        }
    }
}

// MARK: - InvoiceExtractor

final class InvoiceExtractorTests: XCTestCase {

    func testExtractsEnglishInvoice() {
        let text = """
        Carrefour Market
        Invoice Number: INV123456
        Date: 2026-12-22
        Tax: 15.00
        Total: 115.00
        """

        let data = InvoiceExtractor.extract(from: text)

        XCTAssertTrue(data.storeName?.contains("Carrefour") ?? false)
        XCTAssertTrue(data.invoiceNumber?.contains("123456") ?? false)
        XCTAssertTrue(data.dateText?.contains("2026") ?? false)
        XCTAssertEqual(data.total ?? -1, 115.00, accuracy: 0.001)
        XCTAssertEqual(data.tax ?? -1, 15.00, accuracy: 0.001)
    }

    func testExtractsArabicInvoiceAmounts() {
        let text = """
        متجر النور
        رقم الفاتورة: 987654
        التاريخ: 22/12/2026
        الضريبة: 30.00
        الإجمالي: 230.00
        """

        let data = InvoiceExtractor.extract(from: text)

        XCTAssertEqual(data.total ?? -1, 230.00, accuracy: 0.001)
        XCTAssertEqual(data.tax ?? -1, 30.00, accuracy: 0.001)
    }

    func testEmptyTextHasNoAmounts() {
        let data = InvoiceExtractor.extract(from: "")
        XCTAssertNil(data.total)
        XCTAssertNil(data.tax)
        XCTAssertNil(data.invoiceNumber)
    }

    /// Exact text of the user's 5-page test PDF (invoice on page 3):
    /// every page appears with all its fields, and the invoice summary
    /// comes ONLY from page 3 — page 1's phone must not leak into it.
    func testExtractsInvoiceFromMultiPageDocument() {
        let text = """
        Page 1 - Personal File
        Name: Sultan Test
        Saudi ID: 1234567890
        Passport: X1234567
        Email: sultan.test@example.com
        Phone: 0555950744
        Address: Riyadh, King Fahd Road
        Page 2 - Bank
        Bank: Test Bank
        IBAN: SA0380000000608010167519
        Account: 608010167519
        Card: 4111 1111 1111 1111
        Email: finance@example.com
        Page 3 - Invoice
        Invoice No: INV-2026-999
        Store: Big Store
        Date: 23/12/2026
        Total: 1499.00 SAR
        Tax: 195.52 SAR
        Phone: 0501234567
        Page 4 - Contract
        Contract No: C-2026-55
        Second party ID: 1987654321
        Email: partner@example.com
        Phone: +966501234567
        IBAN: SA4420000001234567891234
        Signature: ____________________
        Page 5 - Medical / Other
        File No: MED-7788
        Patient ID: 1122334455
        Email: clinic@example.com
        Phone: 0555000111
        Notes: sensitive test data only
        """
        let data = InvoiceExtractor.extract(from: text)
        // Summary scoped to the invoice page only.
        XCTAssertEqual(data.storeName, "Big Store")
        XCTAssertEqual(data.invoiceNumber, "INV-2026-999")
        XCTAssertEqual(data.dateText, "23/12/2026")
        XCTAssertEqual(data.total ?? -1, 1499.00, accuracy: 0.001)
        XCTAssertEqual(data.tax ?? -1, 195.52, accuracy: 0.001)
        XCTAssertEqual(data.phone, "0501234567")
        XCTAssertEqual(data.invoicePages, [3])
        // Everything in the file, organised by page.
        XCTAssertEqual(data.sections.count, 5)
        XCTAssertEqual(data.sections.map(\.pageNumber), [1, 2, 3, 4, 5])
        XCTAssertEqual(data.sections[0].title, "Personal File")
        XCTAssertEqual(data.sections[0].fields.count, 6)
        XCTAssertTrue(data.sections[0].fields.contains {
            $0.key == "phone" && $0.value == "0555950744" })
        XCTAssertTrue(data.sections[1].fields.contains {
            $0.key == "iban" && $0.value == "SA0380000000608010167519" })
        XCTAssertTrue(data.sections[1].fields.contains {
            $0.label == "Card" && $0.value == "4111 1111 1111 1111" })
        XCTAssertEqual(data.sections[2].fields.count, 6)
        XCTAssertTrue(data.sections[3].fields.contains {
            $0.key == "contractNumber" && $0.value == "C-2026-55" })
        XCTAssertTrue(data.sections[4].fields.contains {
            $0.key == "patientId" && $0.value == "1122334455" })
        XCTAssertTrue(data.sections[4].fields.contains {
            $0.key == "notes" && $0.value == "sensitive test data only" })
        // No field from another page in the invoice summary.
        XCTAssertFalse(data.summary.contains { $0.value == "0555950744" })
        XCTAssertFalse(data.summary.contains { $0.key == "iban" })
    }

    /// Full Arabic company invoice: seller, VAT, CR, client, items with
    /// quantity/unit price, subtotal, discount, tax, total, payment, IBAN.
    func testExtractsFullArabicCompanyInvoice() {
        let text = """
        فاتورة ضريبية
        الشركة: شركة النور للتجارة
        الرقم الضريبي: 300123456700003
        السجل التجاري: 1010123456
        العميل: سلطان الشراري
        رقم الفاتورة: INV-88
        التاريخ: 24/12/2026
        لابتوب x2 @ 2000.00 = 4000.00
        شاشة | 3 | 500.00 | 1500.00
        المجموع الفرعي: 5500.00
        الخصم: 500.00
        الضريبة: 750.00
        الإجمالي: 5750.00 ريال
        طريقة الدفع: تحويل بنكي
        البنك: مصرف الراجحي
        الآيبان: SA4420000001234567891234
        الجوال: 0555123456
        """
        let data = InvoiceExtractor.extract(from: text)
        let byKey = Dictionary(uniqueKeysWithValues: data.summary.compactMap {
            f in f.key.map { ($0, f.value) } })
        XCTAssertEqual(byKey["seller"], "شركة النور للتجارة")
        XCTAssertEqual(byKey["vatNumber"], "300123456700003")
        XCTAssertEqual(byKey["crNumber"], "1010123456")
        XCTAssertEqual(byKey["client"], "سلطان الشراري")
        XCTAssertEqual(byKey["invoiceNumber"], "INV-88")
        XCTAssertEqual(byKey["subtotal"], "5500.00")
        XCTAssertEqual(byKey["discount"], "500.00")
        XCTAssertEqual(byKey["paymentMethod"], "تحويل بنكي")
        XCTAssertEqual(byKey["bank"], "مصرف الراجحي")
        XCTAssertEqual(byKey["iban"], "SA4420000001234567891234")
        XCTAssertEqual(data.total ?? -1, 5750.00, accuracy: 0.001)
        XCTAssertEqual(data.tax ?? -1, 750.00, accuracy: 0.001)
        XCTAssertEqual(data.phone, "0555123456")
        XCTAssertEqual(data.itemRows.count, 2)
        XCTAssertEqual(data.itemRows.first?.name, "لابتوب")
        XCTAssertEqual(data.itemRows.first?.quantity, "2")
        XCTAssertEqual(data.itemRows.first?.unitPrice, "2000.00")
        XCTAssertEqual(data.itemRows.first?.amount, "4000.00")
        XCTAssertEqual(data.itemRows.last?.name, "شاشة")
        XCTAssertEqual(data.itemRows.last?.quantity, "3")
        XCTAssertEqual(data.itemRows.last?.amount, "1500.00")
    }

    /// English company invoice with page-break separated pages and
    /// unknown label:value lines kept verbatim.
    func testExtractsEnglishCompanyInvoiceWithPageBreaks() {
        let text = "Cover\nReference: REF-1\u{000C}" + """
        TAX INVOICE
        Seller: Nexus Trading Co
        VAT Number: 300987654300003
        CR Number: 1010654321
        Client: Acme Ltd
        Invoice Number: INV-2026-8841
        Date: 24/12/2026
        Due Date: 31/12/2026
        Laptops x10 @ 4500.00 = 45000.00
        Servers: 38000.00
        Subtotal: 83000.00
        VAT: 12450.00
        Grand Total: 95450.00 SAR
        Currency: SAR
        Payment Method: Bank Transfer
        IBAN: SA4420000001234567891234
        SWIFT: RJHISARI
        """
        let data = InvoiceExtractor.extract(from: text)
        XCTAssertEqual(data.sections.count, 2)
        XCTAssertEqual(data.invoicePages, [2])
        XCTAssertEqual(data.storeName, "Nexus Trading Co")
        XCTAssertEqual(data.invoiceNumber, "INV-2026-8841")
        XCTAssertEqual(data.total ?? -1, 95450.00, accuracy: 0.001)
        XCTAssertEqual(data.tax ?? -1, 12450.00, accuracy: 0.001)
        XCTAssertTrue(data.summary.contains { $0.key == "dueDate" && $0.value == "31/12/2026" })
        XCTAssertTrue(data.summary.contains { $0.key == "currency" && $0.value == "SAR" })
        // Unknown labels kept with their own name on their page.
        XCTAssertTrue(data.sections[1].fields.contains {
            $0.label == "SWIFT" && $0.value == "RJHISARI" })
        XCTAssertTrue(data.sections[0].fields.contains {
            $0.label == "Reference" && $0.value == "REF-1" })
        XCTAssertEqual(data.itemRows.count, 2)
        XCTAssertEqual(data.itemRows.first?.quantity, "10")
        XCTAssertEqual(data.itemRows.last?.name, "Servers")
    }

    func testAnnotationRectsLandOnTap() {
        let tap = CGPoint(x: 0.7, y: 0.3)
        let box = AnnotateView.centeredRect(at: tap, width: 0.25, height: 0.12)
        XCTAssertEqual(box.midX, tap.x, accuracy: 0.0001)
        XCTAssertEqual(box.midY, tap.y, accuracy: 0.0001)
        let arrow = AnnotateView.arrowRect(at: tap)
        XCTAssertEqual(arrow.maxX, tap.x, accuracy: 0.0001)  // tip on tap
        XCTAssertEqual(arrow.minY, tap.y, accuracy: 0.0001)
        // Clamped inside page at edges
        let edge = AnnotateView.centeredRect(at: CGPoint(x: 0.99, y: 0.01),
                                             width: 0.25, height: 0.12)
        XCTAssertLessThanOrEqual(edge.maxX, 1)
        XCTAssertGreaterThanOrEqual(edge.minY, 0)
    }

    func testTextAnnotationDragResizeAndColours() {
        // Drag anywhere, clamped on the page.
        let start = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.08)
        let moved = AnnotateView.movedRect(start, by: CGSize(width: 0.2, height: -0.1))
        XCTAssertEqual(moved.minX, 0.5, accuracy: 0.0001)
        XCTAssertEqual(moved.minY, 0.2, accuracy: 0.0001)
        let clamped = AnnotateView.movedRect(start, by: CGSize(width: 5, height: 5))
        XCTAssertLessThanOrEqual(clamped.maxX, 1)
        XCTAssertLessThanOrEqual(clamped.maxY, 1)
        // Pinch/handle resize grows and shrinks font + rect, with limits.
        let big = AnnotateView.resizedText(rect: start, startSize: 16, factor: 2)
        XCTAssertEqual(big.size, 32, accuracy: 0.0001)
        XCTAssertGreaterThan(big.rect.width, start.width)
        let small = AnnotateView.resizedText(rect: start, startSize: 16, factor: 0.1)
        XCTAssertEqual(small.size, 8, accuracy: 0.0001)
        let huge = AnnotateView.resizedText(rect: start, startSize: 16, factor: 100)
        XCTAssertEqual(huge.size, 72, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(huge.rect.maxX, 1)
        // External تكبير/تصغير buttons: precise fixed steps, clamped.
        let up = AnnotateView.steppedText(rect: start, size: 16, delta: 2)
        XCTAssertEqual(up.size, 18, accuracy: 0.0001)
        let down = AnnotateView.steppedText(rect: up.rect, size: up.size, delta: -2)
        XCTAssertEqual(down.size, 16, accuracy: 0.0001)
        XCTAssertEqual(AnnotateView.steppedText(rect: start, size: 8, delta: -2).size,
                       8, accuracy: 0.0001)
        XCTAssertEqual(AnnotateView.steppedText(rect: start, size: 72, delta: 2).size,
                       72, accuracy: 0.0001)
        // Exactly the three requested colours.
        XCTAssertEqual(AnnotateView.TextColorChoice.allCases.count, 3)
        XCTAssertEqual(AnnotateView.TextColorChoice.black.uiColor, .black)
        XCTAssertEqual(AnnotateView.TextColorChoice.green.uiColor, .systemGreen)
        XCTAssertEqual(AnnotateView.TextColorChoice.red.uiColor, .systemRed)
    }

    /// The user's invoice-real.png as OCR actually delivered it:
    /// two columns interleaved value/label/value/label. Every value
    /// must pair with its own label and the summary must be complete.
    func testColumnOCRInvoicePairsLabelAndValue() {
        let text = """
        IBAN: SA4420000009876543210987
        TAX INVOICE
        ALNOOR STORE
        INV-2026-7777
        Invoice No:
        25/12/2026 14:30
        Date:
        300987654300003
        VAT No:
        1010987654
        CR:
        Mohammed Test
        Customer:
        0509876543
        Phone:
        Riyadh
        City:
        Item
        Qty
        Unit
        Amount
        Laptop Pro 14
        2
        3000.00
        6000.00
        Mouse Wireless
        2
        150.00
        300.00
        Bag
        1
        200.00
        200.00
        6500.00
        Subtotal:
        500.00
        Discount:
        900.00
        VAT 15%:
        6900.00 SAR
        TOTAL:
        4000.00
        Paid:
        2900.00
        Remaining:
        """
        let data = InvoiceExtractor.extract(from: text)
        let byKey = Dictionary(uniqueKeysWithValues: data.summary.compactMap {
            f in f.key.map { ($0, f.value) } })
        XCTAssertEqual(data.storeName, "ALNOOR STORE")
        XCTAssertEqual(byKey["invoiceNumber"], "INV-2026-7777")
        XCTAssertEqual(byKey["date"], "25/12/2026 14:30")
        XCTAssertEqual(byKey["vatNumber"], "300987654300003")
        XCTAssertEqual(byKey["crNumber"], "1010987654")
        XCTAssertEqual(byKey["client"], "Mohammed Test")
        XCTAssertEqual(byKey["phone"], "0509876543")
        XCTAssertEqual(byKey["city"], "Riyadh")
        XCTAssertEqual(byKey["subtotal"], "6500.00")
        XCTAssertEqual(byKey["discount"], "500.00")
        XCTAssertEqual(byKey["tax"], "900.00")
        XCTAssertEqual(byKey["total"], "6900.00 SAR")
        XCTAssertEqual(byKey["paid"], "4000.00")
        XCTAssertEqual(byKey["remaining"], "2900.00")
        XCTAssertEqual(byKey["iban"], "SA4420000009876543210987")
        XCTAssertEqual(data.total ?? -1, 6900, accuracy: 0.001)
        XCTAssertEqual(data.tax ?? -1, 900, accuracy: 0.001)
        // No orphan label or value lines left in the page section.
        XCTAssertFalse(data.sections[0].lines.contains("Invoice No:"))
        XCTAssertFalse(data.sections[0].lines.contains("INV-2026-7777"))
        XCTAssertEqual(data.itemRows.count, 3, "items: \(data.itemRows)")
        XCTAssertEqual(data.itemRows.first?.name, "Laptop Pro 14")
        XCTAssertEqual(data.itemRows.first?.quantity, "2")
        XCTAssertEqual(data.itemRows.first?.unitPrice, "3000.00")
        XCTAssertEqual(data.itemRows.first?.amount, "6000.00")
        XCTAssertEqual(data.itemRows.last?.name, "Bag")
        XCTAssertEqual(data.itemRows.last?.amount, "200.00")
    }

    /// Arabic two-column invoice, value column left of the label
    /// column, Arabic-Indic amounts: same pairing, RTL order.
    func testArabicColumnInvoicePairsLabelAndValue() {
        let text = """
        فاتورة ضريبية
        متجر النور
        INV-2026-7777
        رقم الفاتورة:
        ٢٥/١٢/٢٠٢٦
        التاريخ:
        محمد التجريبي
        العميل:
        ٠٥٠٩٨٧٦٥٤٣
        الجوال:
        الرياض
        المدينة:
        ٦٥٠٠٫٠٠
        المجموع الفرعي:
        ٩٠٠٫٠٠
        الضريبة:
        ٦٩٠٠٫٠٠ ريال
        الإجمالي:
        ٤٠٠٠٫٠٠
        المدفوع:
        ٢٩٠٠٫٠٠
        المتبقي:
        """
        let data = InvoiceExtractor.extract(from: text)
        let byKey = Dictionary(uniqueKeysWithValues: data.summary.compactMap {
            f in f.key.map { ($0, f.value) } })
        XCTAssertEqual(data.storeName, "متجر النور")
        XCTAssertEqual(byKey["invoiceNumber"], "INV-2026-7777")
        XCTAssertEqual(byKey["client"], "محمد التجريبي")
        XCTAssertEqual(byKey["city"], "الرياض")
        XCTAssertEqual(data.total ?? -1, 6900, accuracy: 0.001)
        XCTAssertEqual(data.tax ?? -1, 900, accuracy: 0.001)
        XCTAssertNotNil(byKey["paid"])
        XCTAssertNotNil(byKey["remaining"])
        XCTAssertNotNil(byKey["subtotal"])
    }

    /// Geometric rows from OCR segments at invoice-real.png layout:
    /// header band, label/value columns, item table cells.
    func testRowGroupingRebuildsInvoiceRows() {
        func seg(_ t: String, _ x: CGFloat, _ y: CGFloat,
                  _ w: CGFloat = 0.2) -> (text: String, rect: CGRect) {
            (t, CGRect(x: x, y: y, width: w, height: 0.02))
        }
        let rows = OCRService.rowTexts(from: [
            seg("ALNOOR STORE", 0.04, 0.03, 0.3),
            seg("TAX INVOICE", 0.69, 0.032, 0.25),
            seg("Invoice No:", 0.04, 0.11),
            seg("INV-2026-7777", 0.39, 0.108, 0.25),
            seg("Item", 0.05, 0.30), seg("Qty", 0.48, 0.30, 0.08),
            seg("Unit", 0.60, 0.30, 0.1), seg("Amount", 0.78, 0.30, 0.15),
            seg("Laptop Pro 14", 0.05, 0.35, 0.3),
            seg("2", 0.49, 0.35, 0.03),
            seg("3000.00", 0.60, 0.35, 0.13),
            seg("6000.00", 0.78, 0.35, 0.13),
            seg("TOTAL:", 0.53, 0.60, 0.12),
            seg("6900.00 SAR", 0.78, 0.598, 0.18),
            // Arabic row: label right, value left.
            seg("رقم الفاتورة:", 0.70, 0.70, 0.25),
            seg("INV-88", 0.10, 0.698, 0.15),
            seg("لابتوب", 0.75, 0.76, 0.2),
            seg("2", 0.55, 0.76, 0.03),
            seg("2000.00", 0.32, 0.76, 0.13),
            seg("4000.00", 0.08, 0.76, 0.13),
        ])
        XCTAssertTrue(rows.contains("ALNOOR STORE"))
        XCTAssertTrue(rows.contains("TAX INVOICE"))
        XCTAssertTrue(rows.contains("Invoice No: INV-2026-7777"))
        XCTAssertTrue(rows.contains("Laptop Pro 14 | 2 | 3000.00 | 6000.00"))
        XCTAssertTrue(rows.contains("TOTAL: 6900.00 SAR"))
        XCTAssertTrue(rows.contains("رقم الفاتورة: INV-88"))
        XCTAssertTrue(rows.contains("لابتوب | 2 | 2000.00 | 4000.00"))
        let data = InvoiceExtractor.extract(from: rows.joined(separator: "\n"))
        XCTAssertEqual(data.storeName, "ALNOOR STORE")
        XCTAssertEqual(data.invoiceNumber, "INV-2026-7777")
        XCTAssertEqual(data.total ?? -1, 6900, accuracy: 0.001)
        XCTAssertEqual(data.itemRows.count, 2)
        XCTAssertEqual(data.itemRows.first?.name, "Laptop Pro 14")
        XCTAssertEqual(data.itemRows.first?.quantity, "2")
        XCTAssertEqual(data.itemRows.first?.unitPrice, "3000.00")
        XCTAssertEqual(data.itemRows.first?.amount, "6000.00")
        XCTAssertEqual(data.itemRows.last?.name, "لابتوب")
        XCTAssertEqual(data.itemRows.last?.amount, "4000.00")
    }

    /// Flattened table rows from a PDF text layer.
    func testFlattenedItemRows() {
        let text = """
        TAX INVOICE
        ALNOOR STORE
        Invoice No: INV-1
        Laptop Pro 14 2 3000.00 6000.00
        Mouse Wireless 2 150.00 300.00
        Total: 6300.00
        """
        let data = InvoiceExtractor.extract(from: text)
        XCTAssertEqual(data.itemRows.count, 2)
        XCTAssertEqual(data.itemRows.first?.name, "Laptop Pro 14")
        XCTAssertEqual(data.itemRows.first?.quantity, "2")
        XCTAssertEqual(data.itemRows.first?.unitPrice, "3000.00")
        XCTAssertEqual(data.itemRows.first?.amount, "6000.00")
    }


    /// Real Arabic tax-invoice layout: label blocks, value blocks,
    /// combined VAT|CR line, cell-by-cell items, totals block.
    func testSaudiTaxInvoiceLayout() {
        let data = InvoiceExtractor.extract(from: """
        شركة المدار للتجارة والتقنية (ذ.م.م)
        فاتورة ضريبية
        Tax Invoice
        شارع الملك فهد، حي العليا، المبنى رقم 4412، الرمز البريدي 12214، الرياض
        الرقم الضريبي: 310000000000003 | السجل التجاري: 1010000000
        الهاتف: 011-000-1234 | البريد الإلكتروني: sales@example-store.sa
        تنويه: جميع البيانات وهمية بالكامل ومعدة لأغراض الاختبار فقط.
        تفاصيل الفاتورة وبيانات المشتري
        رقم الفاتورة
        تاريخ ووقت الإصدار
        طريقة الدفع
        رقم العملية
        INV-2026-08421
        2026/12/26 — 14:35:22
        مدى (بطاقة تنتهي بـ 4821)
        893412
        سلطان سليمان سليم الشراري
        القريات، المملكة العربية السعودية
        اسم العميل
        العنوان
        رقم الجوال
        الرقم الضريبي للعميل
        0500009876
        غير مسجل (أفراد)
        جدول الأصناف والمشتريات
        وصف المنتج / الخدمة
        الكمية
        سعر الوحدة
        قبل الضريبة
        الضريبة
        الإجمالي
        1
        TECH-401
        جهاز كمبيوتر محمول 14 بوصة
        1
        3,000.00 200.00 3,200.00
        450.00
        3,450.00
        2
        ACC-112
        فأرة لاسلكية مريحة لليد
        2
        100.00
        0.00
        200.00
        30.00
        230.00
        3
        NET-209
        كابل شبكة عالي السرعة
        3
        30.00
        10.00
        80.00
        12.00
        92.00
        4
        SRV-005
        خدمة توصيل سريعة
        1
        25.00
        0.00
        25.00
        3.75
        28.75
        إجمالي المبلغ (قبل الخصم والضريبة): 3,515.00 ر.س
        إجمالي الخصومات: 210.00 ر.س
        المبلغ الخاضع للضريبة: 3,305.00 ر.س
        إجمالي ضريبة القيمة المضافة (15%): 495.75 ر.س
        الإجمالي المستحق (شامل الضريبة): 3,800.75 ر.س
        الرقم المرجعي للفوترة الإلكترونية (UUID): f47ac10b-58cc-4372-a567-0e02b2c3d479
        """)
        let byKey = Dictionary(uniqueKeysWithValues: data.summary.compactMap {
            f in f.key.map { ($0, f.value) } })
        XCTAssertEqual(byKey["vatNumber"], "310000000000003")
        XCTAssertEqual(byKey["crNumber"], "1010000000")
        XCTAssertEqual(byKey["invoiceNumber"], "INV-2026-08421")
        XCTAssertEqual(byKey["client"], "سلطان سليمان سليم الشراري")
        XCTAssertEqual(byKey["transactionNumber"], "893412")
        XCTAssertEqual(data.total ?? -1, 3800.75, accuracy: 0.001)
        XCTAssertEqual(data.tax ?? -1, 495.75, accuracy: 0.001)
        XCTAssertEqual(InvoiceExtractor.amountValue(byKey["subtotal"] ?? "") ?? -1,
                       3515.00, accuracy: 0.001)
        XCTAssertEqual(InvoiceExtractor.amountValue(byKey["discount"] ?? "") ?? -1,
                       210.00, accuracy: 0.001)
        XCTAssertEqual(InvoiceExtractor.amountValue(byKey["taxableAmount"] ?? "") ?? -1,
                       3305.00, accuracy: 0.001)
        XCTAssertFalse(data.summary.contains { $0.value.contains("وهمية") })
        XCTAssertTrue(data.itemRows.contains {
            $0.name.contains("كمبيوتر") && $0.amount == "3450.00" },
            "items: \(data.itemRows)")
        XCTAssertTrue(data.itemRows.contains {
            $0.name.contains("فأرة") && $0.quantity == "2"
                && $0.unitPrice == "100.00" && $0.amount == "230.00" })
    }

    /// Worldwide classifications in English: GST/HST, shipping,
    /// withholding, PO, SWIFT, due date, amount in words.
    func testWorldwideEnglishClassifications() {
        let data = InvoiceExtractor.extract(from: """
        Global Trading Ltd
        Tax Invoice
        Invoice No: INV-9001
        Purchase Order: PO-7788
        Issue Date: 2026-12-26
        Due Date: 2027-01-25
        Payment Terms: Net 30
        Subtotal: 1000.00
        Shipping Fee: 50.00
        GST: 50.00
        HST: 130.00
        Withholding Tax: 20.00
        Grand Total: 1210.00
        Amount Paid: 500.00
        Balance Due: 710.00
        Currency: USD
        SWIFT: RJHISARI
        IBAN: SA4420000001234567891234
        """)
        let keys = Set(data.summary.compactMap { $0.key })
        for k in ["invoiceNumber", "poNumber", "date", "dueDate",
                  "paymentTerms", "subtotal", "shipping", "gst", "hst",
                  "withholdingTax", "total", "paid", "remaining",
                  "currency", "swift", "iban"] {
            XCTAssertTrue(keys.contains(k), "missing \(k)")
        }
        XCTAssertEqual(data.total ?? -1, 1210.00, accuracy: 0.001)
    }

    func testTextWithoutInvoiceDataHasNoTotal() {
        let data = InvoiceExtractor.extract(from: "Just a short note with no numbers.")
        XCTAssertNil(data.total)
    }

    @MainActor
    func testSavedInvoicePersistsReopensAndIsSearchable() {
        let store = DocumentStore()
        let pdf = PDFService.makePDF(text: "invoice", title: "inv-save-test")
        let doc = store.importPDF(data: pdf, title: "inv-save-test")
        defer { store.deletePermanently([doc.id]) }
        let data = InvoiceExtractor.extract(from: """
        ALNOOR STORE
        Invoice No: INV-2026-7777
        Total: 6900.00
        """)
        XCTAssertTrue(store.saveInvoice(data, for: doc.id))
        // Reopen from disk: saved fields come back exactly.
        let reopened = DocumentStore()
        let again = reopened.documents.first { $0.id == doc.id }
        XCTAssertEqual(again?.savedInvoice, data)
        XCTAssertEqual(again?.savedInvoice?.invoiceNumber, "INV-2026-7777")
        // Searchable by invoice number and amount.
        XCTAssertTrue(reopened.search("INV-2026-7777").contains { $0.id == doc.id })
        XCTAssertTrue(reopened.search("6900").contains { $0.id == doc.id })
        // Old index without the new field still decodes.
        var json = try! JSONSerialization.jsonObject(
            with: JSONEncoder().encode(again!)) as! [String: Any]
        json.removeValue(forKey: "savedInvoice")
        let old = try! JSONDecoder().decode(
            ScanDocument.self,
            from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.savedInvoice)
    }
}

// MARK: - TextNormalizer

final class TextNormalizerTests: XCTestCase {

    func testNormalizesTaMarbutaToHa() {
        XCTAssertEqual(TextNormalizer.normalize("مدرسة"), "مدرسه")
        XCTAssertEqual(TextNormalizer.normalize("فاتورة"), "فاتوره")
    }

    func testNormalizesAlefMaqsuraToYa() {
        XCTAssertEqual(TextNormalizer.normalize("على"), "علي")
        XCTAssertEqual(TextNormalizer.normalize("موسى"), "موسي")
    }

    func testNormalizesAlefVariantsToPlainAlef() {
        XCTAssertEqual(TextNormalizer.normalize("إأآ"), "ااا")
        XCTAssertEqual(TextNormalizer.normalize("أحمد"), "احمد")
        XCTAssertEqual(TextNormalizer.normalize("إبراهيم"), "ابراهيم")
    }

    func testRemovesDiacritics() {
        XCTAssertEqual(TextNormalizer.normalize("مُحَمَّد"), "محمد")
    }

    func testRemovesTatweel() {
        XCTAssertEqual(TextNormalizer.normalize("محمـــد"), "محمد")
    }

    func testLowercasesLatinText() {
        XCTAssertEqual(TextNormalizer.normalize("Scanova PDF"), "scanova pdf")
    }

    func testSearchEquivalence() {
        // Different spellings of the same word normalize to the same string.
        XCTAssertEqual(TextNormalizer.normalize("فاتورة"), TextNormalizer.normalize("فاتوره"))
        XCTAssertEqual(TextNormalizer.normalize("أحمد"), TextNormalizer.normalize("احمد"))
    }

    func testEmptyStringStaysEmpty() {
        XCTAssertEqual(TextNormalizer.normalize(""), "")
    }

    func testNormalizationIsIdempotent() {
        let once = TextNormalizer.normalize("إيصالُ المدرسةِ Scanova")
        XCTAssertEqual(TextNormalizer.normalize(once), once)
    }
}

// MARK: - PasscodeHasher

final class PasscodeHasherTests: XCTestCase {

    private let saltA = Data(repeating: 0x01, count: 16)
    private let saltB = Data(repeating: 0x02, count: 16)

    func testHashIsDeterministic() {
        let first = PasscodeHasher.hash("123456", salt: saltA)
        let second = PasscodeHasher.hash("123456", salt: saltA)
        XCTAssertEqual(first, second)
    }

    func testHashIsNonEmpty() {
        let hash = PasscodeHasher.hash("123456", salt: saltA)
        XCTAssertFalse(hash.isEmpty)
        XCTAssertGreaterThanOrEqual(hash.count, 16)
    }

    func testDifferentSaltProducesDifferentHash() {
        let hashA = PasscodeHasher.hash("123456", salt: saltA)
        let hashB = PasscodeHasher.hash("123456", salt: saltB)
        XCTAssertNotEqual(hashA, hashB)
    }

    func testDifferentPasscodeProducesDifferentHash() {
        let hashA = PasscodeHasher.hash("123456", salt: saltA)
        let hashB = PasscodeHasher.hash("654321", salt: saltA)
        XCTAssertNotEqual(hashA, hashB)
    }

    func testHashDoesNotContainPlainPasscode() {
        let hash = PasscodeHasher.hash("123456", salt: saltA)
        XCTAssertNotEqual(hash, Data("123456".utf8))
    }
}

// MARK: - Shield placement geometry

final class ShieldPlacementTests: XCTestCase {

    func testVisionBoxConvertsToTopLeft() {
        // Vision: origin bottom-left. A line near the top of the page has
        // a high maxY and must land at a small top-left y.
        let box = CGRect(x: 0.1, y: 0.80, width: 0.4, height: 0.03)
        let r = SensitiveShield.topLeftRect(fromVisionBox: box)
        XCTAssertEqual(r.minX, 0.1, accuracy: 0.0001)
        XCTAssertEqual(r.minY, 0.17, accuracy: 0.0001)
        XCTAssertEqual(r.width, 0.4, accuracy: 0.0001)
        XCTAssertEqual(r.height, 0.03, accuracy: 0.0001)
    }

    func testPDFBoundsConvertToTopLeft() {
        // A4 page, value near the bottom in PDF coordinates (low y)
        // must land near the bottom in top-left coordinates (high y),
        // not stacked at the top.
        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let bounds = CGRect(x: 59.52, y: 84.18, width: 119.04, height: 16.836)
        let r = SensitiveShield.topLeftRect(fromPDFBounds: bounds, pageBounds: page, rotation: 0)
        XCTAssertEqual(r.minX, 0.1, accuracy: 0.0001)
        XCTAssertEqual(r.minY, 0.88, accuracy: 0.0001)
        XCTAssertEqual(r.width, 0.2, accuracy: 0.0001)
        XCTAssertEqual(r.height, 0.02, accuracy: 0.0001)
    }

    func testPDFBoundsRespectPageOriginAndRotation180() {
        let page = CGRect(x: 10, y: 20, width: 200, height: 400)
        let bounds = CGRect(x: 30, y: 60, width: 40, height: 20)
        let r = SensitiveShield.topLeftRect(fromPDFBounds: bounds, pageBounds: page, rotation: 180)
        XCTAssertEqual(r.minX, 0.7, accuracy: 0.0001)
        XCTAssertEqual(r.minY, 0.1, accuracy: 0.0001)
    }

    func testPaddedCoversAndClamps() {
        let r = SensitiveShield.padded(CGRect(x: 0.0, y: 0.5, width: 0.2, height: 0.02))
        XCTAssertEqual(r.minX, 0, accuracy: 0.0001)
        XCTAssertLessThan(r.minY, 0.5)
        XCTAssertGreaterThan(r.maxX, 0.2)
        XCTAssertGreaterThan(r.maxY, 0.52)
        XCTAssertLessThanOrEqual(r.maxX, 1)
        XCTAssertLessThanOrEqual(r.maxY, 1)
    }

    func testLineContainsIgnoresSpacingAndPunctuation() {
        XCTAssertTrue(SensitiveShield.lineContains("IBAN: SA03 8000 0000 6080 1016 7519",
                                                   value: "SA0380000000608010167519"))
        XCTAssertTrue(SensitiveShield.lineContains("Email: test@example.com",
                                                   value: "test@example.com"))
        XCTAssertTrue(SensitiveShield.lineContains("Phone 0555950744",
                                                   value: "0555950744"))
        XCTAssertFalse(SensitiveShield.lineContains("Total: 199.99 SAR",
                                                    value: "test@example.com"))
    }

    func testPaddedStaysTightToValue() {
        // Block must stay the size of the value: small padding only,
        // never merging into neighbouring lines.
        let r = SensitiveShield.padded(CGRect(x: 0.6, y: 0.2, width: 0.1, height: 0.02))
        XCTAssertGreaterThan(r.minX, 0.59)
        XCTAssertLessThan(r.maxX, 0.71)
        XCTAssertGreaterThan(r.minY, 0.195)
        XCTAssertLessThan(r.maxY, 0.225)
        XCTAssertLessThan(r.height, 0.03)
    }

    func testDedupedRectsKeepOccurrencesDropDuplicates() {
        let a = CGRect(x: 0.66, y: 0.17, width: 0.05, height: 0.028)
        let dup = CGRect(x: 0.662, y: 0.171, width: 0.05, height: 0.028)
        let other = CGRect(x: 0.52, y: 0.30, width: 0.09, height: 0.03)
        let kept = SensitiveShield.dedupedRects([a, dup, other])
        XCTAssertEqual(kept.count, 2)
    }

    func testProportionalRectEnglishValueOnly() {
        let line = CGRect(x: 0.084, y: 0.207, width: 0.36, height: 0.021)
        let r = SensitiveShield.proportionalRect(
            lineRect: line, lineText: "IBAN: SA0380000000608010167519",
            value: "SA0380000000608010167519")!
        // Value segment only: starts after the label, ends at line end,
        // height exactly the line height.
        XCTAssertGreaterThan(r.minX, line.minX + 0.03)
        XCTAssertEqual(r.maxX, line.maxX, accuracy: 0.01)
        XCTAssertEqual(r.height, line.height, accuracy: 0.0001)
        XCTAssertLessThan(r.width, line.width)
    }

    func testProportionalRectArabicValueOnly() {
        let line = CGRect(x: 0.52, y: 0.21, width: 0.40, height: 0.028)
        let r = SensitiveShield.proportionalRect(
            lineRect: line, lineText: "الآيبان: SA0380000000608010167519",
            value: "SA0380000000608010167519")!
        // RTL: value sits on the left of the Arabic label.
        XCTAssertEqual(r.minX, line.minX, accuracy: 0.01)
        XCTAssertLessThan(r.maxX, line.maxX - 0.05)
        XCTAssertEqual(r.height, line.height, accuracy: 0.0001)
    }

    func testDedupedFindingsKeepFullValueOverFragment() {
        let fragment = SensitiveFinding(kind: .nationalAddress, text: "2929",
                                        range: NSRange(location: 0, length: 4))
        let full = SensitiveFinding(kind: .nationalAddress, text: "RRRD2929",
                                    range: NSRange(location: 10, length: 8))
        let kept = SensitiveShield.dedupedFindings([fragment, full])
        XCTAssertEqual(kept.map(\.text), ["RRRD2929"])
    }

    func testLineContainsFragmentMatchesPartialBidiValue() {
        XCTAssertTrue(SensitiveShield.lineContainsFragment(
            "الآيبان: SA0380000000608010167519", value: "0380000000608010167519"))
        XCTAssertFalse(SensitiveShield.lineContainsFragment(
            "Total: 199.99 SAR", value: "SA0380000000608010167519"))
    }

    func testSearchVariantsCoverPhoneAndIBANForms() {
        let phone = PDFService.searchVariants(of: "0555950744")
        XCTAssertTrue(phone.contains("+966555950744"))
        let iban = PDFService.searchVariants(of: "SA0380000000608010167519")
        XCTAssertTrue(iban.contains("SA03 8000 0000 6080 1016 7519"))
    }

    func testDedupedRectsKeepTightBoxOverHugeParagraphBox() {
        // Regression: huge OCR paragraph box (topmost) used to win and
        // the exact value box was dropped as its duplicate.
        let huge = CGRect(x: 0.08, y: 0.09, width: 0.32, height: 0.12)
        let tight = CGRect(x: 0.20, y: 0.093, width: 0.12, height: 0.021)
        let kept = SensitiveShield.dedupedRects([huge, tight])
        XCTAssertEqual(kept, [tight])
    }

    func testCappedLimitsHeightToOneLine() {
        let r = SensitiveShield.capped(CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.12))
        XCTAssertLessThanOrEqual(r.height, 0.05)
        XCTAssertEqual(r.midY, 0.16, accuracy: 0.0001)
        let line = SensitiveShield.capped(CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.021))
        XCTAssertEqual(line.height, 0.021, accuracy: 0.0001)
    }

    func testPaddedHeightWithinOnePointTwoLine() {
        let r = SensitiveShield.padded(CGRect(x: 0.2, y: 0.435, width: 0.129, height: 0.021))
        XCTAssertLessThanOrEqual(r.height, 0.021 * 1.2)
        XCTAssertLessThan(r.minX, 0.2)
        XCTAssertGreaterThan(r.maxX, 0.329)
    }

    func testProportionalRectMultiLineObservationCappedToOneRow() {
        // Paragraph observation spanning ~4 lines: block must be one
        // row high, not the whole paragraph.
        let para = CGRect(x: 0.084, y: 0.09, width: 0.36, height: 0.15)
        let r = SensitiveShield.proportionalRect(
            lineRect: para,
            lineText: "National ID: 1234567890 Iqama: 2345678901 Passport: X1234567 IBAN: SA0380000000608010167519",
            value: "X1234567")!
        XCTAssertLessThan(r.height, 0.04)
        XCTAssertGreaterThan(r.minY, para.minY)
        XCTAssertLessThan(r.maxY, para.maxY)
    }
    func testPlausibleRejectsFullLineStripForShortValue() {
        // Regression (build 2612231628): Vision substring box from a
        // multi-line observation was a full-width strip covering the
        // label. It must be rejected for a short value.
        let strip = CGRect(x: 0.084, y: 0.10, width: 0.50, height: 0.025)
        XCTAssertFalse(SensitiveShield.isPlausible(strip, value: "123"))
        XCTAssertFalse(SensitiveShield.isPlausible(strip, value: "X1234567"))
        let tight = CGRect(x: 0.20, y: 0.10, width: 0.12, height: 0.021)
        XCTAssertTrue(SensitiveShield.isPlausible(tight, value: "1234567890"))
        let iban = CGRect(x: 0.148, y: 0.207, width: 0.296, height: 0.021)
        XCTAssertTrue(SensitiveShield.isPlausible(iban, value: "SA0380000000608010167519"))
        let paragraph = CGRect(x: 0.08, y: 0.09, width: 0.36, height: 0.15)
        XCTAssertFalse(SensitiveShield.isPlausible(paragraph, value: "1234567890"))
    }

    func testProportionalRectExpandsToPlausibleWidth() {
        // Arabic email: proportion alone understates width; block
        // must still cover the whole value, anchored away from label.
        let line = CGRect(x: 0.30, y: 0.29, width: 0.62, height: 0.028)
        let r = SensitiveShield.proportionalRect(
            lineRect: line, lineText: "البريد الإلكتروني: secret@example.com",
            value: "secret@example.com")!
        XCTAssertGreaterThanOrEqual(r.width, 18 * 0.028 * 0.5 - 0.001)
        XCTAssertLessThan(r.maxX, line.maxX - 0.05)
    }
}

final class ShieldEditStateTests: XCTestCase {
    func testUndoRedoSelectionAndManual() {
        var s = ShieldEditState(); let a = UUID(), b = UUID()
        s.toggle(a); s.toggle(b); s.toggle(a)
        XCTAssertEqual(s.chosen, [b])
        s.undo(); XCTAssertEqual(s.chosen, [a, b])
        s.undo(); XCTAssertEqual(s.chosen, [a])
        s.redo(); XCTAssertEqual(s.chosen, [a, b])
        s.addManual(.init(pageIndex: 0, rect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.03)))
        XCTAssertEqual(s.manual.count, 1)
        s.clearAll(); XCTAssertTrue(s.chosen.isEmpty && s.manual.isEmpty)
        s.undo(); XCTAssertEqual(s.manual.count, 1)
    }
    func testVerifyRedactedRejectsTextLayer() {
        let pdf = PDFService.makePDF(text: "IBAN SA0380000000608010167519", title: "t")
        XCTAssertFalse(PDFService.verifyRedacted(pdf, original: pdf,
                                                 values: ["SA0380000000608010167519"]))
    }

    func testDedupedFindingsKeepCVVSSNOTPInsideOtherValues() {
        // Regression 2612231715: CVV/OTP/SSN dropped because their
        // digits occur inside password/ID values.
        let text = "National ID: 1234567890\nCVV: 123\nSSN: 123-45-6789\nPassword: MySecret123\nOTP: 456789"
        let kept = SensitiveShield.dedupedFindings(SensitiveShield.detect(in: text))
        XCTAssertTrue(kept.contains { $0.kind == .cvv && $0.text == "123" })
        XCTAssertTrue(kept.contains { $0.kind == .ssn })
        XCTAssertTrue(kept.contains { $0.kind == .secret && $0.text == "456789" })
    }
    func testExpandedForCoverageCoversWholeValue() {
        // Suffix-only box (prefix visible) expands to full width.
        let suffix = CGRect(x: 0.24, y: 0.10, width: 0.07, height: 0.021)
        let r = SensitiveShield.expandedForCoverage(suffix, value: "2345678901")
        XCTAssertGreaterThanOrEqual(r.width, 10 * 0.021 * 0.55)
        XCTAssertLessThan(r.minX, suffix.minX)
        XCTAssertGreaterThan(r.maxX, suffix.maxX)
    }

    func testPreviewRectMatchesExportMapping() {
        // A4 page image in a wide 300pt-high preview: box must sit on
        // the value (centered page), not pushed to the right edge.
        let r = SensitiveShield.aspectFitRect(
            normalized: CGRect(x: 0.2, y: 0.1, width: 0.3, height: 0.02),
            imageSize: CGSize(width: 595, height: 842),
            container: CGSize(width: 360, height: 300))
        let pageW = 595.0 * (300.0 / 842.0)
        XCTAssertEqual(r.minX, (360 - pageW) / 2 + 0.2 * pageW, accuracy: 0.001)
        XCTAssertEqual(r.minY, 30, accuracy: 0.001)
        XCTAssertEqual(r.width, 0.3 * pageW, accuracy: 0.001)
        XCTAssertLessThan(r.maxX, 360)
    }

    func testUncheckRemovesAllRectsOfSameValue() {
        // Same value under two kinds + overlapping fragment: unchecking
        // one must uncheck the group so the value shows fully.
        let a = SensitiveFinding(kind: .idNumber, text: "1234567890", range: NSRange(location: 0, length: 10))
        let b = SensitiveFinding(kind: .bankAccount, text: "1234567890", range: NSRange(location: 20, length: 10))
        let c = SensitiveFinding(kind: .secret, text: "456789", range: NSRange(location: 40, length: 6))
        let d = SensitiveFinding(kind: .email, text: "a@b.com", range: NSRange(location: 60, length: 7))
        let located: [String: [PDFService.LocatedRect]] = [
            "1234567890": [.init(pageIndex: 0, rect: CGRect(x: 0.2, y: 0.1, width: 0.15, height: 0.02))],
            "456789": [.init(pageIndex: 0, rect: CGRect(x: 0.26, y: 0.1, width: 0.09, height: 0.02))],
            "a@b.com": [.init(pageIndex: 0, rect: CGRect(x: 0.2, y: 0.3, width: 0.1, height: 0.02))],
        ]
        let group = SensitiveShield.groupedFindingIDs(for: a, findings: [a, b, c, d], located: located)
        XCTAssertEqual(Set(group), [a.id, b.id, c.id])
        var state = ShieldEditState()
        state.selectAll([a.id, b.id, c.id, d.id])
        state.toggleGroup(group)
        XCTAssertEqual(state.chosen, [d.id]) // value fully visible
        state.toggleGroup(group)
        XCTAssertEqual(state.chosen, [a.id, b.id, c.id, d.id]) // fully covered again
    }
    func testShortValueNeverMatchesInsideLabel() {
        // Regression 2612240006: blood-type "O+" / CVV masked letters
        // inside labels (National, Passport, Routing, Employee...).
        XCTAssertFalse(SensitiveShield.lineContains("National ID: 1234567890", value: "O+"))
        XCTAssertFalse(SensitiveShield.lineContains("Passport: X1234567", value: "123"))
        XCTAssertTrue(SensitiveShield.lineContains("Blood Type: O+", value: "O+"))
        XCTAssertTrue(SensitiveShield.lineContains("CVV: 123", value: "123"))
        XCTAssertNil(SensitiveShield.proportionalRect(
            lineRect: CGRect(x: 0.08, y: 0.1, width: 0.3, height: 0.021),
            lineText: "National ID: 1234567890", value: "O+"))
    }
    func testArabicValueBeforeLabelDetected() {
        // Regression 2612240006 Arabic leakage: RTL extraction stores
        // value before label (medical/insurance/employee/student/salary).
        let text = "998877 :الملف الطبي\n556677 :رقم التأمين\n445566 :الرقم الوظيفي\n778899 :الرقم الجامعي\n15000 :الراتب"
        let found = SensitiveShield.detect(in: text)
        for v in ["998877", "556677", "445566", "778899", "15000"] {
            XCTAssertTrue(found.contains { $0.text == v }, "missing \(v)")
        }
    }
    func testLabelDoesNotCaptureNextLineToken() {
        // Covered value: label must not capture next line's first word
        // (would false-reject the post-redaction OCR gate).
        let found = SensitiveShield.detect(in: "Medical File:\nInsurance Policy: POL-556677")
        XCTAssertFalse(found.contains { $0.kind == .medicalFile })
        XCTAssertTrue(found.contains { $0.kind == .insurancePolicy })
    }
    func testLabelAnchoredRectExcludesLabel() {
        let line = CGRect(x: 0.08, y: 0.1, width: 0.4, height: 0.021)
        let en = SensitiveShield.labelAnchoredRect(
            lineRect: line, lineText: "IBAN: SA0380000000608010167519", kind: .iban)!
        XCTAssertGreaterThan(en.minX, line.minX + 0.03)
        let ar = SensitiveShield.labelAnchoredRect(
            lineRect: line, lineText: "الآيبان: 08010167519", kind: .iban)!
        XCTAssertEqual(ar.minX, line.minX, accuracy: 0.001)
        XCTAssertLessThan(ar.maxX, line.maxX)
    }
    func testRepairLoopGeometry() {
        // Repair box grows each round and stays on-page; OTP-sized
        // readable segment gets covered with margin.
        let seg = CGRect(x: 0.20, y: 0.30, width: 0.055, height: 0.021)
        let r0 = PDFService.repairExpanded(seg, value: "456789", round: 0)
        let r1 = PDFService.repairExpanded(seg, value: "456789", round: 1)
        XCTAssertGreaterThan(r0.width, seg.width)
        XCTAssertGreaterThan(r0.height, seg.height)
        XCTAssertGreaterThan(r1.width, r0.width)
        XCTAssertLessThanOrEqual(r1.maxX, 1)
        XCTAssertLessThanOrEqual(r1.maxY, 1)
        XCTAssertEqual(r0.midX, seg.midX, accuracy: 0.001)
        // Output->original mapping is identity for an A4 original.
        let pdf = PDFService.makePDF(text: "OTP: 456789", title: "t")
        let back = PDFService.originalRect(fromOutput: seg, pageIndex: 0, original: pdf)
        XCTAssertEqual(back.minX, seg.minX, accuracy: 0.01)
        XCTAssertEqual(back.minY, seg.minY, accuracy: 0.01)
    }
    func testOriginalMarkerRoundTrip() {
        let id = UUID()
        XCTAssertEqual(SensitiveShield.originalID(
            fromNotes: SensitiveShield.originalMarker(id)), id)
        XCTAssertNil(SensitiveShield.originalID(fromNotes: "plain note"))
    }

    func testSignatureRectCenteredOnTap() {
        for center in [CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.55, y: 0.82)] {
            for scale in [0.5, 1.0, 2.0] {
                let r = SignDocumentView.signatureRect(
                    center: center, scale: scale,
                    sigSize: CGSize(width: 300, height: 80),
                    pageSize: CGSize(width: 1240, height: 1754))
                XCTAssertEqual(r.midX, center.x, accuracy: 0.0001)
                XCTAssertEqual(r.midY, center.y, accuracy: 0.0001)
            }
        }
    }
}

@MainActor
final class MultiSelectMoveTests: XCTestCase {
    func testMoveSelectedToExistingFolder() {
        let store = DocumentStore()
        let a = store.importPDF(data: Data(), title: "move-a")
        let b = store.importPDF(data: Data(), title: "move-b")
        let target = store.folders.first { $0.name == "تعليم" }!
        store.move([a.id, b.id], to: target)
        for id in [a.id, b.id] {
            let doc = store.documents.first { $0.id == id }!
            XCTAssertEqual(doc.folderID, target.id)
            XCTAssertEqual(doc.category, "تعليم")
        }
        store.deletePermanently([a.id, b.id])
    }
    func testCreateFolderAndMoveSelected() {
        let store = DocumentStore()
        let a = store.importPDF(data: Data(), title: "move-c")
        let folder = store.createFolderAndMove([a.id], name: "  ملفاتي  ")
        XCTAssertNotNil(folder)
        XCTAssertEqual(folder?.name, "ملفاتي")
        let doc = store.documents.first { $0.id == a.id }!
        XCTAssertEqual(doc.folderID, folder?.id)
        XCTAssertEqual(doc.category, "ملفاتي")
        // Same name reuses the folder instead of duplicating it.
        let again = store.createFolderAndMove([a.id], name: "ملفاتي")
        XCTAssertEqual(again?.id, folder?.id)
        XCTAssertNil(store.createFolderAndMove([a.id], name: "   "))
        store.deletePermanently([a.id])
        if let folder { store.deleteFolder(folder.id) }
    }
}

extension SensitiveShieldTests {
    func testExpensesAggregation() {
        func doc(_ seller: String, _ total: Double, _ remaining: String?, _ date: String) -> ScanDocument {
            var d = ScanDocument(title: seller, fileName: "x.pdf")
            var inv = InvoiceData(); inv.storeName = seller; inv.total = total
            inv.invoiceNumber = "INV-\(seller)"; inv.dateText = date
            if let remaining { inv.summary = [InvoiceField(key: "remaining", label: "Remaining", value: remaining)] }
            d.savedInvoice = inv; return d
        }
        let now = ExpensesAggregator.parseDate("25/12/2026")!
        let entries = ExpensesAggregator.entries(from: [
            doc("A", 6900, "2900.00", "25/12/2026"),
            doc("A", 100, nil, "01/12/2026"),
            doc("B", 500, "0", "10/11/2026"),
            ScanDocument(title: "none", fileName: "y.pdf")])
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(ExpensesAggregator.monthTotal(entries, now: now), 7000)
        XCTAssertEqual(ExpensesAggregator.bySeller(entries).first?.seller, "A")
        XCTAssertEqual(ExpensesAggregator.bySeller(entries).first?.total, 7000)
        XCTAssertEqual(ExpensesAggregator.unpaid(entries).count, 1)
        XCTAssertEqual(ExpensesAggregator.unpaid(entries).first?.remaining, 2900)
    }
}

// MARK: - Smart compression (never larger than the input)

final class SmartCompressionTests: XCTestCase {

    /// A small text PDF (~35 KB class) must stay <= its original size at
    /// every level; re-rendering it as JPEG pages used to grow 35 -> 47 KB.
    func testSmallTextPDFNeverGrows() throws {
        let original = PDFService.makePDF(
            text: "Name: Fahad\nID: 1045678901\nPhone: 0551234567\nEmail: fahad@example.com\nIBAN: SA4420000001234567891234",
            title: "Test Data")
        for level in [PDFService.CompressionLevel.light, .medium, .strong] {
            let outcome = try XCTUnwrap(PDFService.compressSmart(pdf: original, level: level))
            XCTAssertLessThanOrEqual(outcome.data.count, original.count)
            if outcome.alreadySmall {
                XCTAssertEqual(outcome.data, original)
            }
        }
    }

    /// A large noisy-image PDF must actually shrink.
    func testLargeImagePDFShrinks() throws {
        let size = CGSize(width: 1800, height: 2400)
        let noise = UIGraphicsImageRenderer(size: size).image { ctx in
            var seed: UInt64 = 88172645463325252
            func next() -> CGFloat {
                seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
                return CGFloat(seed % 256) / 255
            }
            for y in stride(from: 0, to: size.height, by: 6) {
                for x in stride(from: 0, to: size.width, by: 6) {
                    UIColor(red: next(), green: next(), blue: next(), alpha: 1).setFill()
                    ctx.fill(CGRect(x: x, y: y, width: 6, height: 6))
                }
            }
        }
        let original = PDFService.makePDF(images: [noise, noise], quality: 0.98)
        let outcome = try XCTUnwrap(PDFService.compressSmart(pdf: original, level: .medium))
        XCTAssertFalse(outcome.alreadySmall)
        XCTAssertLessThan(outcome.data.count, original.count)
    }
}

// MARK: - Optional iCloud backup merge

final class ICloudBackupTests: XCTestCase {
    private func doc(_ id: UUID, _ title: String, modified: Date) -> ScanDocument {
        var d = ScanDocument(id: id, title: title, fileName: "\(id.uuidString).pdf")
        d.modifiedAt = modified
        return d
    }

    func testMergeRestoresCloudDocsAndNewerWins() {
        let shared = UUID(), cloudOnly = UUID(), localOnly = UUID()
        let old = Date(timeIntervalSince1970: 1000)
        let new = Date(timeIntervalSince1970: 2000)
        let local = DocumentStore.Index(documents: [
            doc(shared, "local-new", modified: new),
            doc(localOnly, "local", modified: old)])
        let cloud = DocumentStore.Index(documents: [
            doc(shared, "cloud-old", modified: old),
            doc(cloudOnly, "restored", modified: old)])
        let merged = ICloudBackup.merge(local: local, cloud: cloud)
        XCTAssertEqual(Set(merged.documents.map(\.id)), [shared, cloudOnly, localOnly])
        XCTAssertEqual(merged.documents.first { $0.id == shared }?.title, "local-new")
    }

    func testMergeNeverResurrectsPermanentlyDeleted() {
        let deleted = UUID()
        let local = DocumentStore.Index(documents: [], deletedIDs: [deleted])
        let cloud = DocumentStore.Index(
            documents: [doc(deleted, "gone", modified: Date())])
        let merged = ICloudBackup.merge(local: local, cloud: cloud)
        XCTAssertTrue(merged.documents.isEmpty)
        XCTAssertEqual(merged.deletedIDs, [deleted])
    }

    func testMergeDedupesSameNameFoldersAndRemaps() {
        let localFolder = DocFolder(name: "فواتير")
        let cloudFolder = DocFolder(name: "فواتير")
        var d = doc(UUID(), "invoice", modified: Date())
        d.folderID = cloudFolder.id
        let merged = ICloudBackup.merge(
            local: DocumentStore.Index(folders: [localFolder]),
            cloud: DocumentStore.Index(documents: [d], folders: [cloudFolder]))
        XCTAssertEqual(merged.folders.count, 1)
        XCTAssertEqual(merged.documents.first?.folderID, merged.folders.first?.id)
    }

    func testAllUploadedFalseForNonUbiquitousFiles() throws {
        // A folder that is not in iCloud must never report "uploaded":
        // the UI relies on this to avoid claiming a completed backup.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertFalse(ICloudBackup.allUploaded(cloudRoot: dir))
        try Data("{}".utf8).write(to: dir.appendingPathComponent("index.json"))
        XCTAssertFalse(ICloudBackup.allUploaded(cloudRoot: dir))
    }

    func testPendingUploadsNamesStrandedFiles() throws {
        // The orange status must say WHICH files are not uploaded and
        // why, instead of a bare "not finished" for five minutes.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(ICloudBackup.pendingUploads(cloudRoot: dir).first?.reason,
                       "missing")
        try Data("{}".utf8).write(to: dir.appendingPathComponent("index.json"))
        try Data("pdf".utf8).write(to: dir.appendingPathComponent("a.pdf"))
        let pending = ICloudBackup.pendingUploads(cloudRoot: dir)
        XCTAssertEqual(pending.map(\.name), ["a.pdf", "index.json"])
        XCTAssertTrue(pending.allSatisfy { $0.reason == "not-ubiquitous" })
        // Summary for the user: count + reason only, never file names.
        XCTAssertEqual(ICloudBackup.pendingSummary(pending), "2|retry")
        XCTAssertFalse(ICloudBackup.pendingSummary(pending).contains("index.json"))
        XCTAssertEqual(ICloudBackup.pendingSummary(
            [ICloudBackup.PendingUpload(name: "a.pdf", reason: "uploading")]),
            "1|uploading")
        XCTAssertEqual(ICloudBackup.pendingSummary(
            [ICloudBackup.PendingUpload(name: "a.pdf", reason: "error")]),
            "1|error")
    }

    func testMergeOrderDeterministicForEqualDates() {
        // Regression: the documents sort comparator mixed $0/$1, so
        // equal-date documents could order differently per sync,
        // rewriting index.json and restarting its upload each time.
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let docs = (0..<12).map { _ in doc(UUID(), "d", modified: date) }
        let a = ICloudBackup.merge(local: DocumentStore.Index(documents: docs),
                                   cloud: DocumentStore.Index())
        let b = ICloudBackup.merge(
            local: DocumentStore.Index(documents: Array(docs.reversed())),
            cloud: DocumentStore.Index(documents: Array(docs.shuffled())))
        XCTAssertEqual(a.documents.map(\.id), b.documents.map(\.id))
    }

    func testSyncIsIdempotentSoUploadCanFinish() throws {
        // Regression: every sync used to recopy identical files and
        // rewrite index.json, restarting the upload forever, so the
        // status stayed yellow although the files were in iCloud.
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let local = base.appendingPathComponent("local")
        let cloud = base.appendingPathComponent("cloud")
        try fm.createDirectory(at: local, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let d = doc(UUID(), "invoice", modified: Date())
        try Data("pdf-bytes".utf8).write(to: local.appendingPathComponent(d.fileName))
        let index = DocumentStore.Index(documents: [d])
        try JSONEncoder().encode(index)
            .write(to: local.appendingPathComponent("index.json"))

        _ = try ICloudBackup.performSync(localRoot: local, cloudRoot: cloud)
        // Age every cloud file; a second sync must not touch any.
        let old = Date(timeIntervalSince1970: 1_000_000)
        for name in try fm.contentsOfDirectory(atPath: cloud.path) {
            try fm.setAttributes([.modificationDate: old],
                                 ofItemAtPath: cloud.appendingPathComponent(name).path)
        }
        _ = try ICloudBackup.performSync(localRoot: local, cloudRoot: cloud)
        for name in try fm.contentsOfDirectory(atPath: cloud.path) {
            let attrs = try fm.attributesOfItem(
                atPath: cloud.appendingPathComponent(name).path)
            XCTAssertEqual(attrs[.modificationDate] as? Date, old,
                           "second sync rewrote \(name), restarting upload")
        }
    }

    func testSyncDeletesOrphanCloudFilesAndPlaceholders() throws {
        // Regression: user deleted everything, added one small file,
        // status stayed "2 files uploading" — orphan copies of deleted
        // files (and their .icloud placeholders) left in the container
        // counted as pending uploads forever.
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let local = base.appendingPathComponent("local")
        let cloud = base.appendingPathComponent("cloud")
        try fm.createDirectory(at: local, withIntermediateDirectories: true)
        try fm.createDirectory(at: cloud, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let d = doc(UUID(), "small", modified: Date())
        try Data("pdf".utf8).write(to: local.appendingPathComponent(d.fileName))
        try JSONEncoder().encode(DocumentStore.Index(documents: [d]))
            .write(to: local.appendingPathComponent("index.json"))
        try Data("old".utf8).write(to: cloud.appendingPathComponent("deleted.pdf"))
        try Data("ph".utf8).write(to: cloud.appendingPathComponent(".gone.pdf.icloud"))

        _ = try ICloudBackup.performSync(localRoot: local, cloudRoot: cloud)
        let names = try fm.contentsOfDirectory(atPath: cloud.path)
        XCTAssertFalse(names.contains("deleted.pdf"), "orphan kept: \(names)")
        XCTAssertFalse(names.contains(".gone.pdf.icloud"), "placeholder kept: \(names)")
        XCTAssertTrue(names.contains(d.fileName))
        XCTAssertTrue(names.contains("index.json"))
    }

    func testDeleteAllThenOneSmallFileLeavesOnlyIndexAndThatFile() throws {
        // Exact user scenario: library backed up, delete ALL files,
        // add ONE small file. The container must end with exactly
        // index.json + that file — nothing orphaned counting as
        // pending, and green only when iCloud confirms upload.
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let local = base.appendingPathComponent("local")
        let cloud = base.appendingPathComponent("cloud")
        try fm.createDirectory(at: local, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let old = (0..<5).map { doc(UUID(), "old\($0)", modified: Date()) }
        for d in old {
            try Data("x".utf8).write(to: local.appendingPathComponent(d.fileName))
        }
        try JSONEncoder().encode(DocumentStore.Index(documents: old))
            .write(to: local.appendingPathComponent("index.json"))
        _ = try ICloudBackup.performSync(localRoot: local, cloudRoot: cloud)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: cloud.path).count, 6)

        // Delete all permanently (tombstones), add one small file.
        for d in old { try fm.removeItem(at: local.appendingPathComponent(d.fileName)) }
        let small = doc(UUID(), "small", modified: Date())
        try Data("s".utf8).write(to: local.appendingPathComponent(small.fileName))
        try JSONEncoder().encode(DocumentStore.Index(
            documents: [small], deletedIDs: old.map(\.id)))
            .write(to: local.appendingPathComponent("index.json"))
        let merged = try ICloudBackup.performSync(localRoot: local, cloudRoot: cloud)
        XCTAssertEqual(merged.documents.map(\.id), [small.id])
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: cloud.path)),
                       ["index.json", small.fileName])
        // Status transitions: pending count shrinks to zero only when
        // nothing is pending; summary never invents completion.
        XCTAssertEqual(ICloudBackup.pendingSummary([
            .init(name: "index.json", reason: "uploading"),
            .init(name: small.fileName, reason: "uploading")]), "2|uploading")
        XCTAssertEqual(ICloudBackup.pendingSummary([
            .init(name: "index.json", reason: "uploading")]), "1|uploading")
    }

    func testStuckUploadKickThreshold() {
        XCTAssertFalse(ICloudBackup.shouldKickStuckUploads(unchangedFor: 59))
        XCTAssertTrue(ICloudBackup.shouldKickStuckUploads(unchangedFor: 60))
        XCTAssertTrue(ICloudBackup.shouldKickStuckUploads(unchangedFor: 180))
    }

    func testOldIndexWithoutDeletedIDsDecodes() throws {
        let json = #"{"documents":[],"folders":[],"signatures":[],"reminders":[]}"#
        let index = try JSONDecoder().decode(
            DocumentStore.Index.self, from: Data(json.utf8))
        XCTAssertNil(index.deletedIDs)
    }

    // Restaurant receipt: header total must not shadow real total;
    // cashier/date split; cash reference rejected; save -> expenses.
    func testRestaurantReceiptTotalAndExpenses() {
        let data = InvoiceExtractor.extract(from: """
        مطاعم شواطئ عدن السياحية
        Restaurants Beaches of Aden
        الإجمالي: السعر العدد الصنف
        دجاج بالزبدة | 1 | 2400 | 2400
        خبز نان تندوري | 1 | 300 | 300
        ربع دجاج شواية | 1 | 1900 | 1900
        عصير ملك شيك شيكولاته | 1 | 1800 | 1800
        ضريبة سياحة 3% المجلس المحلي: 400
        الإجمالي: 12100
        النقدي: 2404053700112 RGA 7
        كاشير: وهيب احمد ص 2024-04-05 11:34
        النادل: مطهر رشاد
        """)
        XCTAssertEqual(data.total, 12100)
        XCTAssertEqual(data.summary.first { $0.key == "total" }?.value, "12100")
        XCTAssertNil(data.summary.first { $0.key == "cash" })
        let cashier = data.summary.first { $0.key == "cashier" }?.value ?? ""
        XCTAssertTrue(cashier.contains("وهيب"), cashier)
        XCTAssertFalse(cashier.contains("2024"), cashier)
        XCTAssertTrue(data.itemRows.contains { $0.category == "food" }, "\(data.itemRows.map { ($0.name, $0.category ?? "-") })")
        XCTAssertNotNil(data.confidence)
        // Save -> expenses shows it (the reported bug).
        var doc = ScanDocument(title: "receipt", fileName: "r.pdf")
        doc.savedInvoice = data
        let entries = ExpensesAggregator.entries(from: [doc])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.total, 12100)
        // Legacy saved invoice with total only in summary also appears.
        var legacy = InvoiceData()
        legacy.summary = [InvoiceField(key: "total", label: "الإجمالي", value: "500")]
        var doc2 = ScanDocument(title: "old", fileName: "o.pdf")
        doc2.savedInvoice = legacy
        XCTAssertEqual(ExpensesAggregator.entries(from: [doc2]).first?.total, 500)
    }

    func testDocumentTypesTaxonomyUnknownAndValidation() {
        let credit = InvoiceExtractor.extract(from: """
        Credit Note
        Seller: ACME Ltd
        Invoice Number: CN-9
        Date: 2026-01-02
        Quantum flux widget | 2 | 50.00 | 100.00
        Total: 100.00
        """)
        XCTAssertEqual(credit.documentType, "creditNote")
        XCTAssertEqual(credit.itemRows.first?.name, "Quantum flux widget")
        XCTAssertEqual(credit.itemRows.first?.category, "unknown")
        let rent = InvoiceExtractor.extract(from: """
        عقد إيجار شقة
        المؤجر: شركة العقار
        الإيجار: 3000
        الإجمالي: 3000
        """)
        XCTAssertEqual(rent.documentType, "rentalContract")
        let bad = InvoiceExtractor.extract(from: """
        Tax Invoice
        Seller: Shop
        Laptop | 1 | 1000.00 | 1000.00
        Total: 5000.00
        """)
        XCTAssertEqual(bad.documentType, "taxInvoice")
        XCTAssertFalse(bad.warnings?.isEmpty ?? true)
        XCTAssertEqual(bad.itemRows.first?.category, "electronics")
    }

    // Screenshot layout: index-first Arabic item rows and garbled
    // label pairing must not put wrong values in seller/phone/
    // invoice-number/signature/date; items keep their names.
    func testFieldTypeValidationAndIndexFirstItems() {
        let data = InvoiceExtractor.extract(from: """
        فاتورة
        تاريخ الفاتورة: د ه اتورة
        رقم الفاتورة: فوكس تركيز نص الحر
        الجوال: التكلفة الإجمالية فاتورة إلي :
        الإجمالي: سعر القطعة العدد اسم الصنف NO
        التوقيع: - قبل الضريبة
        NO | اسم الصنف | العدد | سعر القطعة | الإجمالي
        1 | الصنف الأول | 12 | 1
        2 | الصنف الثاني | 1 | 2
        3 | الصنف الثالث | 5 | 35
        8 | الصنف الثامن | 10 | 1
        """)
        let keys = Set(data.summary.compactMap { $0.key })
        XCTAssertFalse(keys.contains("seller"), "\(data.summary)")
        XCTAssertFalse(keys.contains("phone"))
        XCTAssertFalse(keys.contains("invoiceNumber"))
        XCTAssertFalse(keys.contains("signature"))
        XCTAssertFalse(keys.contains("date"))
        XCTAssertNil(data.storeName)
        XCTAssertNil(data.phone)
        XCTAssertNil(data.invoiceNumber)
        XCTAssertEqual(data.itemRows.map(\.name),
                       ["الصنف الأول", "الصنف الثاني", "الصنف الثالث", "الصنف الثامن"])
        XCTAssertEqual(data.itemRows.map { $0.amount ?? "" },
                       ["1", "2", "35", "1"])
        XCTAssertTrue(data.warnings?.contains {
            $0.contains("تحتاج مراجعة") } ?? false, "\(data.warnings ?? [])")
        XCTAssertEqual(data.documentType, "salesInvoice")
        XCTAssertEqual(InvoiceTaxonomy.localizedName("salesInvoice", arabic: true),
                       "فاتورة مبيعات")
        XCTAssertEqual(InvoiceTaxonomy.localizedName("salesInvoice", arabic: false),
                       "Sales Invoice")
        // Valid values of the same types still pass.
        let ok = InvoiceExtractor.extract(from: """
        فاتورة ضريبية
        البائع: متجر النور
        الجوال: 0501234567
        رقم الفاتورة: INV-2026-1
        تاريخ الفاتورة: 25/12/2026
        التوقيع: سلطان الشراري
        الإجمالي: 100.00
        """)
        XCTAssertEqual(ok.storeName, "متجر النور")
        XCTAssertEqual(ok.phone, "0501234567")
        XCTAssertEqual(ok.invoiceNumber, "INV-2026-1")
        XCTAssertEqual(ok.summary.first { $0.key == "signature" }?.value,
                       "سلطان الشراري")
    }

    // Multi-invoice file (paxdoc-invoices-multi2 layout): pharmacy /
    // electricity / credit note / shipping pages must not mix —
    // summary, items, total and the saved expense are page 1 only,
    // every other page keeps its own fields in its own section.
    func testMultiInvoicePagesDoNotMix() {
        let page1 = """
        فاتورة صيدلية - صيدلية الشفاء
        رقم الفاتورة: PH-77120
        التاريخ: 24/12/2026
        العميل: نورة سعد القحطاني
        فيتامين د | 1 | 85 | 85
        مسكن ألم | 2 | 22 | 44
        المجموع: 129.00
        الضريبة: 19.35
        الإجمالي: 148.35
        المدفوع: 148.35
        """
        let page2 = """
        فاتورة كهرباء - شركة الطاقة
        رقم الحساب: 1002003004
        الإجمالي المستحق: 187.45
        """
        let page3 = """
        CREDIT NOTE - Tech Supplies Ltd
        Credit Note No: CN-2026-118
        Date: 2026-12-22
        Customer: Omar Khalid
        Returned Laptop Stand | 1 | 300 | 300
        Subtotal: 300.00
        VAT 15%: 45.00
        Total Credit: -345.00
        """
        let page4 = """
        فاتورة شحن - شركة البرق للشحن
        أجور الشحن: 65.00
        الإجمالي: 92.00
        المدفوع: 92.00
        """
        let data = InvoiceExtractor.extract(
            from: [page1, page2, page3, page4].joined(separator: "\u{000C}"))
        XCTAssertEqual(data.total, 148.35)
        XCTAssertEqual(data.invoiceNumber, "PH-77120")
        XCTAssertEqual(data.storeName, "صيدلية الشفاء")
        XCTAssertEqual(data.summary.first { $0.key == "seller" }?.value,
                       "صيدلية الشفاء")
        // Summary order: seller before invoice number before total.
        let keys = data.summary.compactMap { $0.key }
        XCTAssertLessThan(keys.firstIndex(of: "seller") ?? 99,
                          keys.firstIndex(of: "invoiceNumber") ?? 99)
        XCTAssertLessThan(keys.firstIndex(of: "invoiceNumber") ?? 99,
                          keys.firstIndex(of: "total") ?? 99)
        // Nothing from other pages in the summary or items.
        let summaryText = data.summary.map { $0.value }.joined(separator: " ")
        XCTAssertFalse(summaryText.contains("Omar"), summaryText)
        XCTAssertFalse(summaryText.contains("CN-2026-118"), summaryText)
        XCTAssertEqual(Set(data.itemRows.map(\.name)),
                       ["فيتامين د", "مسكن ألم"])
        // Each page keeps its own section and its own total.
        XCTAssertEqual(data.sections.count, 4)
        XCTAssertTrue(data.warnings?.contains {
            $0.contains("أكثر من فاتورة") } ?? false)
        // Saved -> expenses: organised entry, page-1 values only.
        var doc = ScanDocument(title: "multi", fileName: "m.pdf")
        doc.savedInvoice = data
        let entry = ExpensesAggregator.entries(from: [doc]).first
        XCTAssertEqual(entry?.seller, "صيدلية الشفاء")
        XCTAssertEqual(entry?.number, "PH-77120")
        XCTAssertEqual(entry?.total, 148.35)
        XCTAssertEqual(entry?.remaining, 0)
    }

    // English purchase invoice ordering + expenses remaining/date.
    func testEnglishInvoiceOrderAndExpensesEntry() {
        let data = InvoiceExtractor.extract(from: """
        INVOICE - Blue Ocean Electronics
        Invoice No: INV-EN-8842
        Date: 2026-12-20
        Customer: Sara Ahmed
        Wireless Mouse | 2 | 120 | 240
        USB-C Cable | 3 | 35 | 105
        Subtotal: 345.00
        VAT 15%: 51.75
        Total: 396.75
        Paid: 200.00
        Remaining: 196.75
        """)
        XCTAssertEqual(data.storeName, "Blue Ocean Electronics")
        XCTAssertEqual(data.total, 396.75)
        let keys = data.summary.compactMap { $0.key }
        XCTAssertLessThan(keys.firstIndex(of: "seller") ?? 99,
                          keys.firstIndex(of: "total") ?? 99)
        var doc = ScanDocument(title: "en", fileName: "e.pdf")
        doc.savedInvoice = data
        let entry = ExpensesAggregator.entries(from: [doc]).first
        XCTAssertEqual(entry?.seller, "Blue Ocean Electronics")
        XCTAssertEqual(entry?.remaining, 196.75)
        XCTAssertEqual(entry?.total, 396.75)
    }
    // Complex Arabic invoice (paxdoc-complex-invoices.pdf page 1):
    // summary must not shift one field; seller from title, customer
    // actual, items intact, total/paid/remaining exact.
    func testComplexArabicInvoiceNotShifted() {
        let explicit = InvoiceExtractor.extract(from: """
        فاتورة ضريبية معقدة - شركة الأفق للتقنية والأجهزة
        رقم الفاتورة: INV-2026-90177
        التاريخ: 26/12/2026 16:40
        العميل: شركة رواد الأعمال
        الرقم الضريبي للبائع: 310555444300003
        السجل التجاري: 1010555444
        الآيبان: SA0380000000608010167519
        الأصناف:
        لابتوب أعمال 14 بوصة | 3 | 4200 | 12600
        شاشة 27 بوصة | 3 | 1100 | 3300
        ضمان ممتد سنتين | 3 | 600 | 1800
        المجموع قبل الخصم: 23545.00
        خصم الشركات 10%: 2354.50
        المبلغ الخاضع للضريبة: 21190.50
        ضريبة القيمة المضافة 15%: 3178.58
        أجور التوصيل: 250.00
        الإجمالي المستحق: 24619.08
        المدفوع: 15000.00
        المتبقي: 9619.08
        تاريخ الاستحقاق: 15/01/2027
        """)
        XCTAssertEqual(explicit.storeName, "شركة الأفق للتقنية والأجهزة")
        XCTAssertEqual(explicit.summary.first { $0.key == "client" }?.value,
                       "شركة رواد الأعمال")
        XCTAssertEqual(explicit.total ?? -1, 24619.08, accuracy: 0.001)
        let byKey = Dictionary(uniqueKeysWithValues: explicit.summary.compactMap {
            f in f.key.map { ($0, f.value) } })
        XCTAssertEqual(InvoiceExtractor.amountValue(byKey["paid"] ?? "") ?? -1,
                       15000.00, accuracy: 0.001)
        XCTAssertEqual(InvoiceExtractor.amountValue(byKey["remaining"] ?? "") ?? -1,
                       9619.08, accuracy: 0.001)
        XCTAssertEqual(InvoiceExtractor.amountValue(byKey["subtotal"] ?? "") ?? -1,
                       23545.00, accuracy: 0.001)
        XCTAssertTrue(explicit.itemRows.contains {
            $0.name.contains("لابتوب") && $0.quantity == "3"
                && $0.amount == "12600" }, "items: \(explicit.itemRows)")
        XCTAssertFalse(explicit.itemRows.contains { $0.name == "بوصة" })

        // Column order: label block, then values after the labels,
        // with the last item amount sitting before the block — the
        // zip must not shift every value one field up.
        let shifted = InvoiceExtractor.extract(from: """
        فاتورة ضريبية معقدة - شركة الأفق للتقنية والأجهزة
        العميل: شركة رواد الأعمال
        الأصناف:
        ضمان ممتد سنتين | 3 | 600 | 1800
        المجموع قبل الخصم:
        خصم الشركات 10%:
        المبلغ الخاضع للضريبة:
        ضريبة القيمة المضافة 15%:
        أجور التوصيل:
        الإجمالي المستحق:
        المدفوع:
        المتبقي:
        تاريخ الاستحقاق:
        23545.00
        2354.50
        21190.50
        3178.58
        250.00
        24619.08
        15000.00
        9619.08
        15/01/2027
        """)
        XCTAssertEqual(shifted.total ?? -1, 24619.08, accuracy: 0.001,
                       "summary: \(shifted.summary)")
        let shiftedByKey = Dictionary(uniqueKeysWithValues:
            shifted.summary.compactMap { f in f.key.map { ($0, f.value) } })
        XCTAssertEqual(InvoiceExtractor.amountValue(shiftedByKey["paid"] ?? "") ?? -1,
                       15000.00, accuracy: 0.001)
        XCTAssertEqual(InvoiceExtractor.amountValue(shiftedByKey["remaining"] ?? "") ?? -1,
                       9619.08, accuracy: 0.001)
        XCTAssertEqual(shifted.storeName, "شركة الأفق للتقنية والأجهزة")
    }

    func testGeminiServiceFallsBackOnInvalidPDF() async {
        // No key is embedded; endpoint is the owner's Worker only.
        XCTAssertEqual(GeminiInvoiceService.endpoint.host,
                       "paxdoc-invoice.paxdoc-sultan509.workers.dev")
        let result = await GeminiInvoiceService.extract(pdfData: Data("not a pdf".utf8))
        XCTAssertNil(result, "invalid input must fall back to on-device extraction")
    }
}
