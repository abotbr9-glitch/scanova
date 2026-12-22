import Foundation
import UIKit
import Vision

// MARK: - Arabic-aware normalization for search
enum TextNormalizer {
    static func normalize(_ text: String) -> String {
        // Strip tatweel and Arabic diacritics (tashkeel) first: a letter plus
        // a diacritic is a single Character (e.g. "ةِ"), so mapping before
        // stripping would miss it and normalization would not be idempotent.
        var s = text.lowercased().unicodeScalars
            .filter { !(0x064B...0x0652).contains($0.value) && $0.value != 0x0670 && $0.value != 0x0640 }
            .map(String.init).joined()
        let map: [Character: Character] = [
            "ة": "ه", "ى": "ي", "إ": "ا", "أ": "ا", "آ": "ا", "ؤ": "و", "ئ": "ي"
        ]
        s = String(s.map { map[$0] ?? $0 })
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - OCR (Vision, on-device)
enum OCRService {
    struct Result { var text: String; var confidence: Float }

    static func recognize(image: UIImage) async -> Result {
        guard let cg = image.cgImage else { return Result(text: "", confidence: 0) }
        return await withCheckedContinuation { cont in
            let request = VNRecognizeTextRequest { req, _ in
                let obs = (req.results as? [VNRecognizedTextObservation]) ?? []
                // Sort top-to-bottom for reading order.
                let sorted = obs.sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
                var lines: [String] = []
                var conf: Float = 0
                for o in sorted {
                    if let top = o.topCandidates(1).first {
                        lines.append(top.string); conf += top.confidence
                    }
                }
                let avg = sorted.isEmpty ? 0 : conf / Float(sorted.count)
                cont.resume(returning: Result(text: lines.joined(separator: "\n"), confidence: avg))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            // Arabic + English when supported by the OS; fall back gracefully.
            let supported = (try? VNRecognizeTextRequest.supportedRecognitionLanguages(
                for: .accurate, revision: VNRecognizeTextRequest.currentRevision)) ?? []
            var langs: [String] = []
            if supported.contains(where: { $0.hasPrefix("ar") }) { langs.append("ar-SA") }
            langs.append("en-US")
            request.recognitionLanguages = langs
            let handler = VNImageRequestHandler(cgImage: cg, orientation: cgOrientation(image), options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                try? handler.perform([request])
            }
        }
    }

    private static func cgOrientation(_ image: UIImage) -> CGImagePropertyOrientation {
        switch image.imageOrientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    // Entity extraction from OCR text
    static func emails(in text: String) -> [String] { matches(#"[\w.+-]+@[\w-]+\.[\w.]+"#, text) }
    static func phones(in text: String) -> [String] { matches(#"(\+?\d[\d\s\-]{7,}\d)"#, text) }
    static func dates(in text: String) -> [String] {
        matches(#"\d{1,4}[\/\-\.]\d{1,2}[\/\-\.]\d{1,4}"#, text)
    }
    static func amounts(in text: String) -> [String] {
        matches(#"\d{1,3}(?:[,\d]*)\.\d{2}\s*(?:SAR|ر\.س|ريال|\$|€)?"#, text)
    }
    static func matches(_ pattern: String, _ text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range) }
    }
}

// MARK: - Sensitive data shield
enum SensitiveKind: String, CaseIterable {
    case email, phone, card, iban, idNumber, passport
    func title(_ l: L) -> String {
        switch self {
        case .email: return l.s("بريد إلكتروني", "Email")
        case .phone: return l.s("رقم هاتف", "Phone")
        case .card: return l.s("رقم بطاقة", "Card number")
        case .iban: return l.s("آيبان", "IBAN")
        case .idNumber: return l.s("رقم هوية", "ID number")
        case .passport: return l.s("رقم جواز", "Passport")
        }
    }
}

struct SensitiveFinding: Identifiable {
    var id = UUID()
    var kind: SensitiveKind
    var text: String
    var range: NSRange
}

enum SensitiveShield {
    static func detect(in text: String) -> [SensitiveFinding] {
        let patterns: [(SensitiveKind, String)] = [
            (.email, #"[\w.+-]+@[\w-]+\.[\w.]+"#),
            (.iban, #"\b[A-Z]{2}\d{2}(?:\s?[A-Z0-9]{4}){3,7}\b"#),
            (.card, #"\b(?:\d[ -]?){13,19}\b"#),
            (.idNumber, #"\b[12]\d{9}\b"#),
            (.passport, #"\b[A-Z]\d{8}\b"#),
            (.phone, #"(?:\+966|00966|0)?5\d{8}\b"#),
        ]
        var findings: [SensitiveFinding] = []
        let ns = text as NSString
        for (kind, pattern) in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let value = ns.substring(with: m.range)
                if kind == .card && !luhnValid(value) { continue }
                if findings.contains(where: { NSIntersectionRange($0.range, m.range).length > 0 }) { continue }
                findings.append(SensitiveFinding(kind: kind, text: value, range: m.range))
            }
        }
        return findings.sorted { $0.range.location < $1.range.location }
    }

    static func luhnValid(_ raw: String) -> Bool {
        let digits = raw.filter(\.isNumber).compactMap { $0.wholeNumberValue }
        guard digits.count >= 13 else { return false }
        var sum = 0
        for (i, d) in digits.reversed().enumerated() {
            var v = d
            if i % 2 == 1 { v *= 2; if v > 9 { v -= 9 } }
            sum += v
        }
        return sum % 10 == 0
    }

    /// Replace selected findings in text with blocks (for text exports).
    static func redactedText(_ text: String, findings: [SensitiveFinding]) -> String {
        var result = text as NSString
        for f in findings.sorted(by: { $0.range.location > $1.range.location }) {
            result = result.replacingCharacters(in: f.range,
                with: String(repeating: "█", count: max(4, f.text.count))) as NSString
        }
        return result as String
    }
}

// MARK: - Invoice extraction
struct InvoiceData {
    var storeName: String?
    var invoiceNumber: String?
    var dateText: String?
    var total: Double?
    var tax: Double?
    var items: [String] = []
}

enum InvoiceExtractor {
    static func extract(from text: String) -> InvoiceData {
        var data = InvoiceData()
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        data.storeName = lines.first
        data.dateText = OCRService.dates(in: text).first
        if let m = OCRService.matches(#"(?i)(?:invoice\s*(?:number|no\.?)?|رقم\s*الفاتورة|فاتورة|رقم|#)\s*[:#]?\s*([A-Z0-9][A-Z0-9\-]{2,})"#,
                                      text).first {
            data.invoiceNumber = m.components(separatedBy: CharacterSet(charactersIn: " :#")).last
        }
        func amount(near keywords: [String]) -> Double? {
            for line in lines {
                let low = line.lowercased()
                if keywords.contains(where: { low.contains($0) }) {
                    let nums = OCRService.matches(#"\d+(?:[.,]\d{1,2})?"#, line)
                    if let last = nums.last {
                        return Double(last.replacingOccurrences(of: ",", with: "."))
                    }
                }
            }
            return nil
        }
        data.total = amount(near: ["الإجمالي", "المجموع", "total", "grand"])
        data.tax = amount(near: ["ضريبة", "vat", "tax"])
        data.items = lines.filter { line in
            line.range(of: #"\d+[.,]\d{2}"#, options: .regularExpression) != nil
        }
        return data
    }
}
