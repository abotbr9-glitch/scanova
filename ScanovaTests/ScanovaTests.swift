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
