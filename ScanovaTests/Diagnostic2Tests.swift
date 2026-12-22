import XCTest
import PDFKit
import UIKit
@testable import Scanova

/// Temporary CI diagnostic 2: one summary annotation covering every
/// assertion not reached by DiagnosticTests (annotation cap is 10/step).
final class Diagnostic2Tests: XCTestCase {
    func testDiagnostics2() {
        var fails: [String] = []
        func check(_ name: String, _ ok: Bool) { if !ok { fails.append(name) } }
        // Invoice amounts
        let inv = InvoiceExtractor.extract(from: "Carrefour Market\nInvoice Number: INV123456\nDate: 2026-12-22\nTax: 15.00\nTotal: 115.00")
        check("inv-total", abs((inv.total ?? -1) - 115.0) < 0.001)
        check("inv-tax", abs((inv.tax ?? -1) - 15.0) < 0.001)
        let ar = InvoiceExtractor.extract(from: "متجر النور\nرقم الفاتورة: 987654\nالتاريخ: 22/12/2026\nالضريبة: 30.00\nالإجمالي: 230.00")
        check("ar-total", abs((ar.total ?? -1) - 230.0) < 0.001)
        check("ar-tax", abs((ar.tax ?? -1) - 30.0) < 0.001)
        let empty = InvoiceExtractor.extract(from: "")
        check("inv-empty", empty.total == nil && empty.tax == nil && empty.invoiceNumber == nil)
        check("inv-nodata", InvoiceExtractor.extract(from: "Just a short note with no numbers.").total == nil)
        // Normalizer
        check("norm-ta", TextNormalizer.normalize("مدرسة") == "مدرسه" && TextNormalizer.normalize("فاتورة") == "فاتوره")
        check("norm-maqsura", TextNormalizer.normalize("على") == "علي" && TextNormalizer.normalize("موسى") == "موسي")
        check("norm-alef", TextNormalizer.normalize("إأآ") == "ااا" && TextNormalizer.normalize("أحمد") == "احمد" && TextNormalizer.normalize("إبراهيم") == "ابراهيم")
        check("norm-diac", TextNormalizer.normalize("مُحَمَّد") == "محمد")
        check("norm-tatweel", TextNormalizer.normalize("محمـــد") == "محمد")
        check("norm-latin", TextNormalizer.normalize("Scanova PDF") == "scanova pdf")
        check("norm-equiv", TextNormalizer.normalize("فاتورة") == TextNormalizer.normalize("فاتوره"))
        check("norm-empty", TextNormalizer.normalize("") == "")
        let once = TextNormalizer.normalize("إيصالُ المدرسةِ Scanova")
        check("norm-idem", TextNormalizer.normalize(once) == once)
        // Hasher
        let saltA = Data(repeating: 0x01, count: 16)
        let saltB = Data(repeating: 0x02, count: 16)
        check("hash-det", PasscodeHasher.hash("123456", salt: saltA) == PasscodeHasher.hash("123456", salt: saltA))
        check("hash-len", PasscodeHasher.hash("123456", salt: saltA).count >= 16)
        check("hash-salt", PasscodeHasher.hash("123456", salt: saltA) != PasscodeHasher.hash("123456", salt: saltB))
        check("hash-pass", PasscodeHasher.hash("123456", salt: saltA) != PasscodeHasher.hash("654321", salt: saltA))
        // Sensitive extras
        let input = "Reach me at sara.test@mail.example.org anytime."
        if let f = SensitiveShield.detect(in: input).first(where: { $0.kind == .email }) {
            check("email-range", (input as NSString).substring(with: f.range) == f.text)
        } else { check("email-range", false) }
        let multi = SensitiveShield.detect(in: "Email ahmed@example.com or call +966551234567.")
        check("multi", multi.contains { $0.kind == .email } && multi.contains { $0.kind == .phone })
        check("phone-local", SensitiveShield.detect(in: "Call me on 0551234567 tomorrow.").contains { $0.kind == .phone })
        check("card-compact", SensitiveShield.detect(in: "Card: 4111111111111111").contains { $0.kind == .card })
        check("iban-spaced", SensitiveShield.detect(in: "IBAN: SA03 8000 0000 6080 1016 7519").contains { $0.kind == .iban })
        // PDF
        func makePDF(_ n: Int) -> Data {
            UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { ctx in
                for i in 0..<n { ctx.beginPage(); ("Page \(i+1)" as NSString).draw(at: CGPoint(x: 40, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 18)]) }
            }
        }
        let pdf3 = makePDF(3)
        check("pdf-nonempty", !pdf3.isEmpty)
        check("pdf-count1", PDFService.pageCount(of: makePDF(1)) == 1)
        check("pdf-count3", PDFService.pageCount(of: pdf3) == 3)
        check("pdf-invalid", PDFService.pageCount(of: Data()) == 0 && PDFService.pageCount(of: Data("not a pdf".utf8)) == 0)
        check("pdf-merge5", PDFService.pageCount(of: PDFService.merge(pdfs: [makePDF(2), pdf3]) ?? Data()) == 5)
        check("pdf-merge1", PDFService.pageCount(of: PDFService.merge(pdfs: [makePDF(2)]) ?? Data()) == 2)
        if let m = PDFService.merge(pdfs: []) { check("pdf-merge-empty", PDFService.pageCount(of: m) == 0) }
        let parts = PDFService.split(pdf: pdf3)
        check("pdf-split3", parts.count == 3 && parts.allSatisfy { !$0.isEmpty && PDFService.pageCount(of: $0) == 1 })
        let one = PDFService.split(pdf: makePDF(1))
        check("pdf-split1", one.count == 1 && PDFService.pageCount(of: one.first ?? Data()) == 1)
        check("pdf-split-invalid", PDFService.split(pdf: Data()).isEmpty && PDFService.split(pdf: Data("not a pdf".utf8)).isEmpty)
        check("pdf-roundtrip", PDFService.split(pdf: PDFService.merge(pdfs: [makePDF(2), makePDF(2)]) ?? Data()).count == 4)
        print("::\(fails.isEmpty ? "notice" : "error")::DIAG2 \(fails.isEmpty ? "ALLPASS" : "FAILURES=" + fails.joined(separator: ","))")
    }
}
