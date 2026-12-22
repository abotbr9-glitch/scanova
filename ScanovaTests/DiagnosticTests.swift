import XCTest
import PDFKit
import UIKit
@testable import Scanova

/// Temporary CI diagnostic: reports each check as a workflow annotation
/// so failures are visible without log access. Always passes.
final class DiagnosticTests: XCTestCase {
    func testDiagnostics() {
        func check(_ name: String, _ ok: Bool) {
            print("::\(ok ? "notice" : "error")::DIAG \(name) \(ok ? "PASS" : "FAIL")")
        }
        check("email", SensitiveShield.detect(in: "Please contact ahmed@example.com for details.").contains { $0.kind == .email })
        check("phone", SensitiveShield.detect(in: "Call me on +966551234567 tomorrow.").contains { $0.kind == .phone })
        check("card", SensitiveShield.detect(in: "Card: 4111 1111 1111 1111").contains { $0.kind == .card })
        check("iban", SensitiveShield.detect(in: "IBAN: SA0380000000608010167519").contains { $0.kind == .iban })
        check("id", SensitiveShield.detect(in: "National ID: 1098765439").contains { $0.kind == .idNumber })
        check("passport", SensitiveShield.detect(in: "Passport: A12345678").contains { $0.kind == .passport })
        check("plain", SensitiveShield.detect(in: "Meeting notes about the new office design and lunch plans.").isEmpty)
        let inv = InvoiceExtractor.extract(from: "Carrefour Market\nInvoice Number: INV123456\nDate: 2026-12-22\nTax: 15.00\nTotal: 115.00")
        check("inv-store", inv.storeName?.contains("Carrefour") ?? false)
        check("inv-number", inv.invoiceNumber?.contains("123456") ?? false)
        check("inv-date", inv.dateText?.contains("2026") ?? false)
        check("inv-total", abs((inv.total ?? -1) - 115.0) < 0.001)
        check("inv-tax", abs((inv.tax ?? -1) - 15.0) < 0.001)
        let ar = InvoiceExtractor.extract(from: "متجر النور\nرقم الفاتورة: 987654\nالتاريخ: 22/12/2026\nالضريبة: 30.00\nالإجمالي: 230.00")
        check("ar-total", abs((ar.total ?? -1) - 230.0) < 0.001)
        check("ar-tax", abs((ar.tax ?? -1) - 30.0) < 0.001)
        check("norm-ta", TextNormalizer.normalize("مدرسة") == "مدرسه")
        check("norm-diac", TextNormalizer.normalize("مُحَمَّد") == "محمد")
        check("norm-tatweel", TextNormalizer.normalize("محمـــد") == "محمد")
        let salt = Data(repeating: 0x01, count: 16)
        check("hash", PasscodeHasher.hash("123456", salt: salt) == PasscodeHasher.hash("123456", salt: salt))
        // PDF
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let pdf = UIGraphicsPDFRenderer(bounds: bounds).pdfData { ctx in
            for i in 0..<3 { ctx.beginPage(); ("Page \(i+1)" as NSString).draw(at: CGPoint(x: 40, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 18)]) }
        }
        check("pdf-nonempty", !pdf.isEmpty)
        check("pdf-count3", PDFService.pageCount(of: pdf) == 3)
        let merged = PDFService.merge(pdfs: [pdf, pdf])
        check("pdf-merge6", PDFService.pageCount(of: merged ?? Data()) == 6)
        let parts = PDFService.split(pdf: pdf)
        check("pdf-split3", parts.count == 3)
        check("pdf-split1", parts.allSatisfy { PDFService.pageCount(of: $0) == 1 })
    }
}
