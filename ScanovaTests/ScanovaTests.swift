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

    func testDetectsPrivateKeyBlocksAndJWTTokens() {
        let pem = """
        -----BEGIN PRIVATE KEY-----
        MIIEvQIBADANBgkqhkiG9w0BAQEFAASC
        -----END PRIVATE KEY-----
        """
        let privateKey = SensitiveShield.detect(in: pem).first { $0.kind == .secret }
        XCTAssertTrue(privateKey?.text.contains("BEGIN PRIVATE KEY") ?? false)
        let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
        XCTAssertTrue(hasKind(.secret, in: jwt))
    }

    func testDetectsUSAndSecretKinds() {
        let input = "SSN: 123-45-6789, call +1 555-123-4567, Password: hunter2secret"
        XCTAssertTrue(hasKind(.ssn, in: input))
        XCTAssertTrue(hasKind(.phone, in: input))
        XCTAssertTrue(hasKind(.secret, in: input))
    }

    func testExpandedInternationalSensitiveLabels() {
        let input = """
        Aadhaar: 1234 5678 9012
        PAN: ABCDE1234F
        CPF: 123.456.789-09
        CNPJ: 12.345.678/0001-95
        CURP: ABCD900101HDFXXX09
        DNI: 12345678Z
        NIE: X1234567L
        Codice Fiscale: RSSMRA85T10A562S
        BSN: 123456782
        PESEL: 44051401458
        LEI: 5493001KJTIIGC8Y1R12
        DUNS: 123456789
        Sort Code: 12-34-56
        BSB: 062-000
        CLABE: 032180000118359719
        Digital Wallet: wallet_ABC12345
        Landline: 0112345678
        Fixed Line: 0123456789
        """
        for kind: SensitiveKind in [.governmentId, .companyId, .routing, .cryptoWallet, .phone] {
            XCTAssertTrue(hasKind(kind, in: input), "missing \\(kind)")
        }
    }

    func testArabicIndicDigitsAcrossSensitiveBankAndContactFields() {
        let input = """
        رقم الحساب: ٦٠٨٠١٠١٦٧٥١٩
        رقم التوجيه: ٠٢١٠٠٠٠٢١
        رقم ضريبي: ٣٠٠١٢٣٤٥٦٧٠٠٠٠٣
        رقم الهاتف الثابت: ٠١١٢٣٤٥٦٧٨
        تاريخ انتهاء: ١٢/٢٨
        """
        for kind: SensitiveKind in [.bankAccount, .routing, .taxNumber, .phone, .cardExpiry] {
            XCTAssertTrue(hasKind(kind, in: input), "missing Arabic-digit value for \\(kind)")
        }
    }

    func testArabicExpandedExpiryAndResidentialLabels() {
        let input = """
        تاريخ انتهاء: ١٢/٢٨
        الهاتف الثابت: ٠١١٢٣٤٥٦٧٨
        العنوان الوطني المختصر: RRRD2929
        """
        XCTAssertTrue(hasKind(.cardExpiry, in: input))
        XCTAssertTrue(hasKind(.phone, in: input))
        XCTAssertTrue(hasKind(.nationalAddress, in: input))
    }

    func testRecoveryPhraseCapturesAllWordsFromOneCell() {
        let phrase = "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu"
        let row = "Recovery Phrase:\u{1F}\(phrase)"
        let finding = SensitiveShield.detect(in: row).first { $0.kind == .secret }
        XCTAssertEqual(finding?.text, phrase)
        let arabicRow = "\(phrase)\u{1F}عبارة الاسترداد"
        let arabicFinding = SensitiveShield.detect(in: arabicRow).first { $0.kind == .secret }
        XCTAssertEqual(arabicFinding?.text, phrase)
    }

    func testResidentialAddressIsCapturedFromItsOwnTableCell() {
        let row = "Residential Address:\\u{1F}123 Main Street, Riyadh"
        let finding = SensitiveShield.detect(in: row).first { $0.kind == .residentialAddress }
        XCTAssertEqual(finding?.text, "123 Main Street, Riyadh")
        let arabicRow = "123 Main Street, Riyadh\\u{1F}عنوان السكن"
        let arabicFinding = SensitiveShield.detect(in: arabicRow).first { $0.kind == .residentialAddress }
        XCTAssertEqual(arabicFinding?.text, "123 Main Street, Riyadh")
    }

    func testTableRowGroupingKeepsColumnsTogetherAndRowsSeparate() {
        let rects = [
            CGRect(x: 0.08, y: 0.10, width: 0.18, height: 0.02),
            CGRect(x: 0.62, y: 0.102, width: 0.16, height: 0.02),
            CGRect(x: 0.08, y: 0.16, width: 0.18, height: 0.02),
            CGRect(x: 0.62, y: 0.162, width: 0.16, height: 0.02)
        ]
        let rows = SensitiveShield.groupedOCRRows(rects: rects)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0], [0, 1])
        XCTAssertEqual(rows[1], [2, 3])
        XCTAssertTrue(hasKind(.passport, in: "Passport No A12345678"))
        XCTAssertTrue(hasKind(.passport, in: "A12345678 جواز السفر"))
    }

    func testDetectsArabicLabeledKinds() {
        let input = "رقم الهوية: 1098765439\nفصيلة الدم: AB-\nرقم الحساب: 608010167519\nرقم الجوال: 0555950744"
        for kind: SensitiveKind in [.idNumber, .bloodType, .bankAccount, .phone] {
            XCTAssertTrue(hasKind(kind, in: input), "missing \(kind)")
        }
    }

    func testDetectsSpacedArabicIdentityAndOTPValues() {
        let input = """
        رقم الهوية: ١٢٣٤ ٥٦٧ ٨٩٠
        Iqama No: 2345-678-901
        CR Number: 1010 123456
        OTP: 456789
        Email: sultan.test@example.com
        """
        let findings = SensitiveShield.detect(in: input)
        XCTAssertTrue(findings.contains { $0.kind == .idNumber && $0.text == "١٢٣٤ ٥٦٧ ٨٩٠" })
        XCTAssertTrue(findings.contains { $0.kind == .iqama && $0.text == "2345-678-901" })
        XCTAssertTrue(findings.contains { $0.kind == .commercialRegister && $0.text == "1010 123456" })
        XCTAssertTrue(findings.contains { $0.kind == .secret && $0.text == "456789" })
        XCTAssertTrue(findings.contains { $0.kind == .email && $0.text == "sultan.test@example.com" })
        XCTAssertFalse(hasKind(.idNumber, in: "National ID: 12345678901"))
        XCTAssertFalse(hasKind(.iqama, in: "Iqama: 23456789012"))
    }

    func testPartialOCRRangeIsOptInOnly() {
        let line = "National ID: 1234567890"
        XCTAssertNil(SensitiveShield.range(of: "456789", in: line))
        XCTAssertNotNil(SensitiveShield.range(
            of: "456789", in: line, requireTokenBoundaries: false))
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

    func testTextWithoutInvoiceDataHasNoTotal() {
        let data = InvoiceExtractor.extract(from: "Just a short note with no numbers.")
        XCTAssertNil(data.total)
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
