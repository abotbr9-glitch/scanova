import Foundation
import UIKit

/// Optional Gemini Flash invoice extraction through the owner's
/// Cloudflare Worker. The Gemini key lives only as a Worker secret —
/// never in this app. Used only when the customer explicitly enables
/// it in the invoice screen; any failure falls back to the on-device
/// extractor, so extraction never depends on the network.
enum GeminiInvoiceService {
    static let endpoint = URL(
        string: "https://paxdoc-invoice.paxdoc-sultan509.workers.dev/extract")!

    private struct RequestBody: Encodable { var pages: [String] }

    private struct ResponseBody: Decodable {
        struct Field: Decodable { var key: String?; var label: String; var value: String }
        struct Item: Decodable {
            var name: String; var quantity: String?; var unitPrice: String?
            var amount: String?; var raw: String
        }
        struct Section: Decodable {
            var pageNumber: Int; var title: String?
            var fields: [Field]; var lines: [String]
        }
        var documentType: String?
        var storeName: String?
        var invoiceNumber: String?
        var dateText: String?
        var total: Double?
        var tax: Double?
        var phone: String?
        var confidence: Double?
        var warnings: [String]
        var summary: [Field]
        var items: [Item]
        var sections: [Section]
        var invoicePages: [Int]
    }

    /// Returns nil on any failure (offline, quota, not configured,
    /// bad response) so the caller falls back on-device.
    static func extract(pdfData: Data) async -> InvoiceData? {
        let images = PDFService.pageImages(from: pdfData, maxDimension: 1280)
        let pages = images.prefix(8).compactMap {
            $0.jpegData(compressionQuality: 0.7)?.base64EncodedString()
        }
        guard !pages.isEmpty else { return nil }

        var request = URLRequest(url: endpoint, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("ios", forHTTPHeaderField: "X-PAXDOC-Client")
        request.httpBody = try? JSONEncoder().encode(RequestBody(pages: Array(pages)))
        guard request.httpBody != nil else { return nil }

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(ResponseBody.self, from: data),
              !decoded.summary.isEmpty || !decoded.items.isEmpty
        else { return nil }

        func field(_ f: ResponseBody.Field) -> InvoiceField {
            InvoiceField(key: f.key, label: f.label, value: f.value)
        }
        var result = InvoiceData()
        result.storeName = decoded.storeName
        result.invoiceNumber = decoded.invoiceNumber
        result.dateText = decoded.dateText
        result.total = decoded.total
        result.tax = decoded.tax
        result.phone = decoded.phone
        result.documentType = decoded.documentType
        result.confidence = decoded.confidence
        result.warnings = decoded.warnings
        result.summary = decoded.summary.map(field)
        result.itemRows = decoded.items.map {
            InvoiceItem(name: $0.name, quantity: $0.quantity,
                        unitPrice: $0.unitPrice, amount: $0.amount, raw: $0.raw)
        }
        result.items = decoded.items.map(\.raw)
        result.sections = decoded.sections.map {
            InvoicePageSection(pageNumber: $0.pageNumber, title: $0.title,
                               fields: $0.fields.map(field), lines: $0.lines)
        }
        result.invoicePages = decoded.invoicePages
        return result
    }
}
