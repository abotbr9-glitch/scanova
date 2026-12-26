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


    /// Single OCR configuration for every path. Languages are queried
    /// from Vision at runtime — Arabic is requested only in a variant
    /// this OS actually supports (never assumed from writing "ar").
    /// Invoice vocabulary as custom words biases label recognition.
    /// All processing is on-device; nothing is sent anywhere.
    static func configure(_ request: VNRecognizeTextRequest) {
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.01
        let supported = (try? VNRecognizeTextRequest
            .supportedRecognitionLanguages(
                for: .accurate,
                revision: VNRecognizeTextRequest.currentRevision)) ?? []
        var langs: [String] = []
        if let ar = supported.first(where: { $0.hasPrefix("ar") }) {
            langs.append(ar)
        }
        if let en = supported.first(where: { $0.hasPrefix("en") }) {
            langs.append(en)
        }
        if !langs.isEmpty { request.recognitionLanguages = langs }
        request.customWords = [
            "فاتورة ضريبية", "الرقم الضريبي", "السجل التجاري", "الإجمالي",
            "ضريبة القيمة المضافة", "المبلغ المستحق", "الصنف", "الكمية",
            "سعر الوحدة", "الخصم", "الكاشير", "رقم الفاتورة", "الآيبان",
            "Tax Invoice", "VAT", "Subtotal", "Grand Total", "IBAN",
            "Invoice No", "Unit Price", "Quantity", "Discount",
        ]
    }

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
            configure(request)
            let handler = VNImageRequestHandler(cgImage: cg, orientation: cgOrientation(image), options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                try? handler.perform([request])
            }
        }
    }

    /// One recognized text line with its on-page rectangle
    /// (normalized 0...1, origin top-left, matching PDFService.Overlay).
    struct RecognizedLine {
        var text: String
        var rect: CGRect
        var candidate: VNRecognizedText
    }

    static func recognizeLines(image: UIImage) async -> [RecognizedLine] {
        guard let cg = image.cgImage else { return [] }
        return await withCheckedContinuation { cont in
            let request = VNRecognizeTextRequest { req, _ in
                let obs = (req.results as? [VNRecognizedTextObservation]) ?? []
                var lines: [RecognizedLine] = []
                for o in obs {
                    if let top = o.topCandidates(1).first {
                        lines.append(RecognizedLine(
                            text: top.string,
                            rect: SensitiveShield.topLeftRect(fromVisionBox: o.boundingBox),
                            candidate: top))
                    }
                }
                cont.resume(returning: lines)
            }
            configure(request)
            let handler = VNImageRequestHandler(cgImage: cg, orientation: cgOrientation(image), options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                try? handler.perform([request])
            }
        }
    }

    /// Rebuild visual rows from OCR segments. A two-column invoice
    /// (label column + value column, Arabic label right / value left or
    /// English label left / value right) comes back from Vision as
    /// separate observations; sorting by Y alone interleaves them as
    /// value/label/value/label and nothing pairs up. Segments whose
    /// vertical bands overlap are one row: a known invoice label leads
    /// its row as "Label: value", Arabic rows read right-to-left,
    /// other rows left-to-right, multi-cell rows join with " | " so
    /// the item-table parser sees name | qty | unit | amount.
    static func rowTexts(from segments: [(text: String, rect: CGRect)]) -> [String] {
        let clean = segments
            .map { (text: $0.text.trimmingCharacters(in: .whitespaces), rect: $0.rect) }
            .filter { !$0.text.isEmpty }
            .sorted { $0.rect.midY < $1.rect.midY }
        var rows: [[(text: String, rect: CGRect)]] = []
        for seg in clean {
            var joined = false
            if var last = rows.last, let first = last.first {
                var band = first.rect
                for other in last.dropFirst() { band = band.union(other.rect) }
                if abs(seg.rect.midY - band.midY)
                    < max(seg.rect.height, band.height) * 0.6 {
                    last.append(seg); rows[rows.count - 1] = last
                    joined = true
                }
            }
            if !joined { rows.append([seg]) }
        }
        var out: [String] = []
        for row in rows {
            // An invoice title sharing the header band with the shop
            // name ("ALNOOR STORE    TAX INVOICE") stays its own line,
            // so the shop name remains findable as the seller.
            let titles = row.filter { InvoiceExtractor.isInvoiceTitle($0.text) }
            let rest = row.filter { !InvoiceExtractor.isInvoiceTitle($0.text) }
            if !titles.isEmpty, !rest.isEmpty {
                out += titles.map(\.text)
                out += rowTexts(from: rest)
                continue
            }
            if row.count == 1 { out.append(row[0].text); continue }
            if let label = row.first(where: {
                InvoiceExtractor.isKnownLabelOnly($0.text) }) {
                let values = row.filter { $0.text != label.text || $0.rect != label.rect }
                    .sorted { $0.rect.minX < $1.rect.minX }
                    .map(\.text).joined(separator: " ")
                let name = label.text.trimmingCharacters(
                    in: CharacterSet(charactersIn: ":： "))
                out.append("\(name): \(values)")
                continue
            }
            let arabic = row.contains {
                $0.text.range(of: #"[\u0600-\u06FF]"#,
                              options: .regularExpression) != nil }
            let ordered = row.sorted {
                arabic ? $0.rect.minX > $1.rect.minX
                       : $0.rect.minX < $1.rect.minX }
            out.append(ordered.map(\.text)
                .joined(separator: row.count >= 3 ? " | " : " "))
        }
        return out
    }

    /// Tight rectangle covering only `value` inside a recognized
    /// line — never the whole line. Vision's substring box is used
    /// only when it is plausibly the size of the value: from a
    /// multi-line observation it can be a full-width strip covering
    /// the label, which is rejected in favour of the proportional
    /// segment. Fragment matching is gone: it matched values on
    /// unrelated lines and stacked spurious bars.
    static func rect(of value: String, in line: RecognizedLine) -> CGRect? {
        guard SensitiveShield.lineContains(line.text, value: value) else { return nil }
        if let range = SensitiveShield.range(of: value, in: line.text),
           let box = try? line.candidate.boundingBox(for: range) {
            let r = SensitiveShield.topLeftRect(fromVisionBox: box.boundingBox)
            if SensitiveShield.isPlausible(r, value: value),
               r.height <= line.rect.height * 1.4 {
                return r
            }
        }
        return SensitiveShield.proportionalRect(
            lineRect: line.rect, lineText: line.text, value: value)
    }

    /// Crop the line region from the page image and re-OCR it, so
    /// Vision sees a single line and the substring box is tight.
    /// Returns the rect mapped back to normalized page coordinates.
    static func croppedRect(of value: String, in line: RecognizedLine,
                            image: UIImage) async -> CGRect? {
        guard let cg = image.cgImage else { return nil }
        let pad: CGFloat = 0.012
        let crop = CGRect(x: max(0, line.rect.minX - pad),
                          y: max(0, line.rect.minY - pad),
                          width: min(1 - max(0, line.rect.minX - pad), line.rect.width + pad * 2),
                          height: min(1 - max(0, line.rect.minY - pad), line.rect.height + pad * 2))
        let pixel = CGRect(x: crop.minX * CGFloat(cg.width),
                           y: crop.minY * CGFloat(cg.height),
                           width: crop.width * CGFloat(cg.width),
                           height: crop.height * CGFloat(cg.height))
        guard pixel.width > 8, pixel.height > 8,
              let cropped = cg.cropping(to: pixel) else { return nil }
        let cropImage = UIImage(cgImage: cropped)
        for cropLine in await recognizeLines(image: cropImage)
        where SensitiveShield.lineContains(cropLine.text, value: value) {
            guard let r = rect(of: value, in: cropLine) else { continue }
            let mapped = CGRect(x: crop.minX + r.minX * crop.width,
                                y: crop.minY + r.minY * crop.height,
                                width: r.width * crop.width,
                                height: r.height * crop.height)
            if SensitiveShield.isPlausible(mapped, value: value) { return mapped }
        }
        return nil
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
    case email, phone, card, cardExpiry, cvv, iban, bankAccount, routing, swift
    case idNumber, iqama, passport, license, ssn, governmentId, dob, bloodType
    case nationalAddress, commercialRegister, taxNumber
    case medicalFile, insurancePolicy, plate, vin, employeeId, studentId
    case secret, cryptoWallet, financial, companyId
    case personName, username, address, travel, exchangeAccount
    func title(_ l: L) -> String {
        switch self {
        case .email: return l.s("بريد إلكتروني", "Email")
        case .phone: return l.s("رقم هاتف", "Phone")
        case .card: return l.s("رقم بطاقة", "Card number")
        case .cardExpiry: return l.s("تاريخ انتهاء البطاقة", "Card expiry")
        case .cvv: return l.s("رمز تحقق البطاقة", "Card CVV")
        case .iban: return l.s("آيبان", "IBAN")
        case .bankAccount: return l.s("رقم حساب بنكي", "Bank account")
        case .routing: return l.s("رقم توجيه بنكي", "Routing number")
        case .swift: return l.s("رمز سويفت", "SWIFT/BIC")
        case .idNumber: return l.s("رقم هوية", "National ID")
        case .iqama: return l.s("رقم إقامة", "Iqama")
        case .passport: return l.s("رقم جواز", "Passport")
        case .license: return l.s("رقم رخصة قيادة", "Driving license")
        case .ssn: return l.s("رقم ضمان اجتماعي", "Social Security")
        case .governmentId: return l.s("رقم تعريف رسمي", "Government ID")
        case .dob: return l.s("تاريخ ميلاد", "Date of birth")
        case .bloodType: return l.s("فصيلة دم", "Blood type")
        case .nationalAddress: return l.s("عنوان وطني", "National address")
        case .commercialRegister: return l.s("سجل تجاري", "Commercial register")
        case .taxNumber: return l.s("رقم ضريبي", "Tax/VAT number")
        case .medicalFile: return l.s("رقم ملف طبي", "Medical file")
        case .insurancePolicy: return l.s("رقم تأمين", "Insurance policy")
        case .plate: return l.s("لوحة مركبة", "Vehicle plate")
        case .vin: return l.s("رقم هيكل مركبة", "VIN")
        case .employeeId: return l.s("رقم وظيفي", "Employee ID")
        case .studentId: return l.s("رقم جامعي", "Student ID")
        case .secret: return l.s("رقم سري", "Secret / password")
        case .cryptoWallet: return l.s("محفظة رقمية", "Crypto wallet")
        case .financial: return l.s("بيانات مالية", "Financial data")
        case .companyId: return l.s("معرف شركة", "Company ID")
        case .personName: return l.s("اسم شخص", "Person name")
        case .username: return l.s("اسم مستخدم", "Username")
        case .address: return l.s("عنوان", "Address")
        case .travel: return l.s("بيانات سفر/حجز", "Travel / booking")
        case .exchangeAccount: return l.s("حساب منصة/محفظة", "Exchange / wallet account")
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
    /// Detection is two-tier for precision:
    /// 1. Label-anchored: ambiguous values (CVV, expiry, plate, file/policy/
    ///    employee numbers, DOB, blood type, account, routing, SWIFT, CR…)
    ///    are only flagged next to their Arabic/English label, so ordinary
    ///    invoice dates, totals and quantities are not redacted.
    /// 2. Standalone strong patterns, validated where a checksum exists
    ///    (card Luhn, SSN ranges, VIN check digit, phone digit count).
    static let labeledPatterns: [(SensitiveKind, [String], String)] = {
        let token = #"[A-Za-z0-9][A-Za-z0-9\-]{2,30}"#
        return [
            (.secret, ["password", "pass word", "passcode", "pass phrase", "security pin", "pin code", "pin", "otp", "one[- ]time (?:code|password)",
                       "verification code", "authentication code", "confirmation code", "database password", "connection string",
                       "api key", "api[_ -]?key", "secret key", "client secret", "2fa secret", "secret", "authorization[ \\t]*[:=]?[ \\t]*bearer", "bearer", "المفتاح السري", "مفتاح api", "مفتاح الواجهة", "كلمة المرور", "كلمه المرور", "كلمة السر", "كلمه السر", "كلمة مرور قاعدة البيانات", "الرقم السري", "رمز التحقق", "رمز التأكيد", "رمز المصادقة", "رمز الأمان", "رمز الامان", "رمز لمرة واحدة", "رمز الدخول", "رمز الوصول", "رمز التحديث"],
             #"\S{4,64}"#),
            (.cvv, ["cvv", "cvc", "security code", "card verification", "رمز تحقق البطاقة"],
             #"[0-9٠-٩]{3,4}"#),
            (.cardExpiry, ["expiry", "expiration", "exp\\. date", "valid thru", "valid through",
                           "تاريخ الانتهاء", "تاريخ انتهاء البطاقة", "الانتهاء"],
             #"(?:0[1-9]|1[0-2])\s?/\s?(?:[0-9]{2}|[0-9]{4})"#),
            (.dob, ["date of birth", "birth ?date", "d\\.o\\.b", "dob", "تاريخ الميلاد", "الميلاد"],
             #"(?:[0-9]{1,4}[\/\-.][0-9]{1,2}[\/\-.][0-9]{1,4}|[0-9]{1,2}\s+(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+[0-9]{4}|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+[0-9]{1,2},?\s+[0-9]{4})"#),
            (.bloodType, ["blood type", "blood group", "فصيلة الدم", "فصيله الدم"],
             #"(?:AB|A|B|O)\s?[+-]"#),
            (.iqama, ["iqama", "residency number", "residence permit", "رقم الإقامة", "رقم الاقامة", "الإقامة", "الاقامة"],
             #"[0-9٠-٩]{10,11}"#),
            (.idNumber, ["national id", "saudi id", "identity number", "id number", "civil id",
                         "رقم الهوية", "رقم الهويه", "الهوية الوطنية", "الهوية", "الهويه"],
             #"[0-9٠-٩]{10,11}"#),
            (.passport, ["passport number", "passport", "رقم الجواز", "الجواز", "جواز السفر"],
             #"[A-Za-z0-9]{6,12}"#),
            (.license, ["driving licen[cs]e", "driver'?s licen[cs]e", "licen[cs]e number", "licen[cs]e",
                        "رخصة القيادة", "رقم الرخصة", "الرخصة", "رخصة"],
             token),
            (.ssn, ["social security", "ssn", "الضمان الاجتماعي"],
             #"[0-9]{3}[ \-][0-9]{2}[ \-][0-9]{4}|[0-9]{9}"#),
            (.governmentId, ["national insurance", "nhs number", "medicare", "medicaid",
                             "voter id", "military id", "state id", "emirates id", "qatar id", "border number", "border no", "absher id", "absher", "رقم الحدود", "رقم أبشر", "أبشر",
                             "kuwait civil id", "bahrain id", "oman id", "رقم تعريف", "الرقم المدني"],
             token),
            (.iban, ["iban", "الآيبان", "الايبان", "آيبان", "ايبان"],
             #"[A-Z]{2}[0-9]{2}(?:[ ]?[A-Za-z0-9]{4}){2,7}(?:[ ]?[A-Za-z0-9]{1,3})?"#),
            (.swift, ["swift", "bic", "السويفت", "سويفت"],
             #"[A-Za-z]{6}[A-Za-z0-9]{2}(?:[A-Za-z0-9]{3})?"#),
            (.routing, ["routing number", "routing", "aba number", "رقم التوجيه"],
             #"[0-9]{9}"#),
            (.bankAccount, ["account number", "bank account", "account no", "account", "acct",
                            "رقم الحساب", "الحساب البنكي", "رقم حساب"],
             #"[0-9](?:[ \-]?[0-9]){5,24}"#),
            (.card, ["credit card number", "card number", "credit card", "debit card", "card", "رقم بطاقة الائتمان", "رقم البطاقة", "البطاقة", "بطاقة"],
             #"[0-9](?:[ \-]?[0-9]){12,18}"#),
            (.nationalAddress, ["national address", "short address", "العنوان الوطني", "العنوان المختصر"],
             #"[A-Za-z]{4}[0-9]{4}"#),
            (.commercialRegister, ["commercial register", "commercial registration", "cr number", "cr",
                                   "السجل التجاري", "رقم السجل"],
             #"[0-9٠-٩]{10}"#),
            (.taxNumber, ["tax number", "vat number", "tax id", "vat id", "vat", "ein",
                          "الرقم الضريبي", "رقم ضريبة القيمة المضافة", "الضريبي"],
             #"(?:[0-9](?:[ \-]?[0-9]){8,16}|[A-Za-z]{2,4}-[0-9]{4,10})"#),
            (.medicalFile, ["patient file", "medical file", "patient id", "medical record",
                            "file number", "الملف الطبي", "ملف طبي", "رقم الملف", "رقم ملف المريض"],
             token),
            (.insurancePolicy, ["insurance policy", "policy number", "insurance number", "car insurance", "insurance",
                                "member id", "بوليصة التأمين", "رقم التأمين", "رقم البوليصة", "التأمين", "تأمين"],
             token),
            (.vin, ["vin", "vehicle identification", "chassis", "رقم الهيكل", "الهيكل"],
             #"[A-Za-z0-9]{11,17}"#),
            (.plate, ["vehicle plate", "plate number", "license plate", "plate",
                      "لوحة المركبة", "رقم اللوحة", "اللوحة"],
             #"(?:[A-Za-z]{1,4}|[؀-ۿ]{1,4})[ ]?[0-9٠-٩]{1,4}"#),
            (.employeeId, ["employee id", "employee number", "staff id",
                           "الرقم الوظيفي", "رقم وظيفي", "رقم الموظف"],
             token),
            (.studentId, ["student id", "student number", "university id",
                          "الرقم الجامعي", "رقم جامعي", "رقم الطالب"],
             token),
            (.financial, ["salary", "income", "account balance", "balance", "credit limit",
                          "الراتب", "راتب", "الدخل", "رصيد الحساب", "الرصيد"],
             #"[0-9](?:[,.]?[0-9]){2,}(?:\s?(?:SAR|USD|EUR|ر\.س|ريال|\$|€))?"#),
            (.companyId, ["lei", "duns", "company registration", "registration number",
                          "trade license", "رقم المنشأة", "رقم الشركة", "رخصة تجارية"],
             token),
            (.routing, ["sort code", "bsb", "clabe", "رمز الفرع"],
             #"[0-9]{2}[ \-]?[0-9]{2}[ \-]?[0-9]{2}|[0-9]{6}|[0-9]{18}"#),
            (.governmentId, ["aadhaar", "pan card", "cpf", "cnpj", "curp", "dni", "nie",
                             "codice fiscale", "bsn", "pesel", "رقم الإقامة الموحد"],
             token),
            (.secret, ["bearer token", "access token", "refresh token", "private key",
                       "seed phrase", "recovery phrase", "رمز الدخول السري", "المفتاح الخاص"],
             #"\S{4,128}"#),
            (.exchangeAccount, ["binance uid", "exchange uid", "binance id", "exchange id",
                                "btc wallet", "eth wallet", "crypto wallet", "wallet address", "wallet",
                                "معرف بينانس", "محفظة بيتكوين", "محفظة إيثيريوم", "عنوان المحفظة", "المحفظة"],
             #"[A-Za-z0-9][A-Za-z0-9\-]{2,70}"#),
            (.username, ["username", "user name", "اسم المستخدم"],
             #"\S{3,64}"#),
            (.travel, ["visa number", "visa", "booking reference", "booking number", "booking",
                       "flight number", "flight", "رقم التأشيرة", "التأشيرة", "رقم الحجز", "الحجز", "رقم الرحلة"],
             token),
            (.personName, ["full name", "client name", "customer name", "account holder",
                           "name", "client", "customer", "driver", "doctor",
                           "الاسم الكامل", "اسم العميل", "اسم صاحب الحساب", "الاسم", "العميل", "السائق", "الطبيب"],
             #"(?:[^\n,;]{2,40}(?:,[^\n,;]{2,30})?)"#),
            (.address, ["postal code", "zip code", "postal", "الرمز البريدي"],
             #"[0-9٠-٩]{4,6}"#),
            (.address, ["home address", "address", "العنوان"],
             #"(?:[^\n,;]{3,50}(?:,[^\n,;]{2,40})?)"#),
            (.phone, ["phone number", "mobile number", "phone", "mobile", "telephone", "cell", "whatsapp",
                      "رقم الجوال", "الجوال", "الهاتف", "رقم الهاتف"],
             #"\+?[0-9][0-9\s\-()]{6,}[0-9]"#),
            (.email, ["email address", "email", "e-mail", "البريد الإلكتروني", "البريد الالكتروني", "الإيميل", "الايميل"],
             #"[\w.+-]+@[\w-]+\.[\w.]+"#),
        ]
    }()

    /// Arabic-Indic (٠-٩) and Persian (۰-۹) digits become ASCII
    /// one-for-one: every scalar keeps its UTF-16 position, so
    /// ranges found on the normalized copy map exactly onto the
    /// original text and only the value is ever covered.
    static func normalizedDigitsPreservingPositions(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            if (0x0660...0x0669).contains(scalar.value) {
                out += String(scalar.value - 0x0660)
            } else if (0x06F0...0x06F9).contains(scalar.value) {
                out += String(scalar.value - 0x06F0)
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func detect(in originalText: String) -> [SensitiveFinding] {
        // Match on the digit-normalized copy; report ranges and
        // values from the original (positions are identical).
        let text = normalizedDigitsPreservingPositions(originalText)
        let labeled = labeledPatterns
        let standalone: [(SensitiveKind, String)] = [
            (.email, #"[\w.+-]+@[\w-]+\.[\w.]+"#),
            (.iban, #"\b[A-Z]{2}[0-9]{2}(?:[ ]?[A-Z0-9]{4}){2,7}(?:[ ]?[A-Z0-9]{1,3})?\b"#),
            (.cryptoWallet, #"\b0x[0-9a-fA-F]{40}\b|\bbc1[ac-hj-np-z02-9]{11,71}\b|\b[13][a-km-zA-HJ-NP-Z1-9]{25,34}\b"#),
            (.card, #"\b[2-6](?:[ \-]?[0-9]){12,18}\b"#),
            (.ssn, #"\b[0-9]{3}-[0-9]{2}-[0-9]{4}\b"#),
            (.taxNumber, #"\b[0-9]{2}-[0-9]{7}\b|\b3[0-9]{13}3\b"#),
            (.vin, #"\b[A-HJ-NPR-Z0-9]{17}\b"#),
            (.nationalAddress, #"\b[A-Z]{4}[0-9]{4}\b"#),
            (.passport, #"\b[A-Z][0-9]{8}\b"#),
            (.iqama, #"\b2[0-9٠-٩]{9}\b"#),
            (.idNumber, #"\b1[0-9٠-٩]{9}\b"#),
            (.phone, #"\+\d{1,3}(?:[\s\-]?\d){6,14}\b"#),
            (.phone, #"(?:\([0-9]{3}\)\s?|\b[0-9]{3}[\-.])[0-9]{3}[\-.][0-9]{4}\b"#),
            (.phone, #"\b(?:00966|966|0)?5[0-9]{8}\b|\b05[0-9](?:[\s\-]?[0-9]){7}\b|\b01[1-7][\s\-]?[0-9]{3}[\s\-]?[0-9]{4}\b"#),
            // Standalone credential shapes (written independently;
            // concepts only, inspired by Presidio/Gitleaks/
            // detect-secrets/TruffleHog recognizer families).
            (.secret, #"(?s)-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----"#),
            (.secret, #"\b(?:sk|pk|rk)[-_](?:live|test|proj)?[-_]?[A-Za-z0-9_-]{16,}\b"#),
            (.secret, #"\bgh[pousr]_[A-Za-z0-9]{36,}\b|\bgithub_pat_[A-Za-z0-9_]{40,}\b"#),
            (.secret, #"\bAKIA[0-9A-Z]{16}\b|\bAIza[0-9A-Za-z_-]{35}\b|\bxox[baprs]-[A-Za-z0-9-]{10,}\b"#),
            (.secret, #"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b"#),
        ]

        var findings: [SensitiveFinding] = []
        let ns = originalText as NSString
        let full = NSRange(location: 0, length: ns.length)
        func add(_ kind: SensitiveKind, _ range: NSRange, strict: Bool) {
            guard range.location != NSNotFound, range.length > 0 else { return }
            let value = ns.substring(with: range)
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`")))
            guard !value.isEmpty, valid(kind, value, strict: strict) else { return }
            // Range of the trimmed value inside the match.
            let trimmed = (ns.substring(with: range) as NSString).range(of: value)
            let r = NSRange(location: range.location + trimmed.location, length: trimmed.length)
            // A containing match (e.g. a whole private-key block)
            // replaces a partial capture inside it; any other
            // overlap keeps the first finding.
            if findings.contains(where: {
                NSIntersectionRange($0.range, r).length > 0
                    && !(r.location <= $0.range.location
                         && r.location + r.length >= $0.range.location + $0.range.length
                         && r.length > $0.range.length)
            }) { return }
            findings.removeAll {
                r.location <= $0.range.location
                    && r.location + r.length >= $0.range.location + $0.range.length
            }
            findings.append(SensitiveFinding(kind: kind, text: value, range: r))
        }
        for (kind, labels, value) in labeled {
            let labelAlt = labels.joined(separator: "|")
            // Label and value must share one line ([ \t], never \n):
            // a covered value must not let the label capture the next
            // line's first token, and vice versa.
            // Value-before-label is an RTL extraction order, so it
            // applies to Arabic labels only; with English labels it
            // captures the word before the label ("BTC" in
            // "BTC Wallet:", "User" in "Username:") as a false value.
            let arabicLabels = labels.filter {
                $0.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) } }
            var patterns = [
                "(?i)(?<![A-Za-z])(?:\(labelAlt))(?![A-Za-z])"
                    + #"[ \t]*(?:no\.?|number|#|رقم)?[ \t]*[:：=\-]?[ \t]*["']?("# + value + ")",
            ]
            if !arabicLabels.isEmpty {
                patterns.append(
                    "(?i)(?<![A-Za-z0-9])(" + value + ")"
                        + #"[ \t]*[:：\-]?[ \t]*(?:\(arabicLabels.joined(separator: "|")))(?![A-Za-z])"#)
            }
            for pattern in patterns {
                guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
                for m in re.matches(in: text, range: full) where m.numberOfRanges > 1 {
                    add(kind, m.range(at: 1), strict: false)
                }
            }
        }
        // Deterministic RTL value-before-label pass, line by line:
        // "998877 :الملف الطبي". The combined regex above misses these
        // in ICU when the label is Arabic (CI: 5 values leaked), so
        // anchor on the plain label text and match the value pattern
        // only in the prefix before it on the same line.
        var lineStart = 0
        for line in text.components(separatedBy: "\n") {
            let lineNS = line as NSString
            for (kind, labels, value) in labeled {
                // Arabic labels only: English labels are LTR, and
                // value-before-label there captures the word before
                // the label ("BTC" in "BTC Wallet:", "User" in
                // "Username:" via "name") as a false value.
                for label in labels where !label.contains(where: { "\\[]()?+*".contains($0) })
                    && label.unicodeScalars.contains(where: { (0x0590...0x08FF).contains($0.value) }) {
                    let labelRange = lineNS.range(of: label, options: .caseInsensitive)
                    guard labelRange.location != NSNotFound, labelRange.location > 0
                    else { continue }
                    let prefix = lineNS.substring(to: labelRange.location)
                    guard let re = try? NSRegularExpression(pattern: value),
                          let m = re.matches(in: prefix,
                                             range: NSRange(location: 0,
                                                            length: (prefix as NSString).length))
                              .last(where: {
                                  normalizedForMatch((prefix as NSString)
                                      .substring(with: $0.range)).count >= 3
                              })
                    else { continue }
                    // Value must sit cleanly before its label: a match
                    // ending in , or ; is the previous field's value
                    // (e.g. phone before ", Password:") and must not
                    // claim that range under this kind.
                    let matched = (prefix as NSString).substring(with: m.range)
                    guard !matched.hasSuffix(","), !matched.hasSuffix(";")
                    else { continue }
                    add(kind, NSRange(location: lineStart + m.range.location,
                                      length: m.range.length), strict: false)
                }
            }
            lineStart += lineNS.length + 1
        }
        for (kind, pattern) in standalone {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            for m in re.matches(in: text, range: full) { add(kind, m.range, strict: true) }
        }
        return findings.sorted { $0.range.location < $1.range.location }
    }

    /// Kind-specific validation so look-alike ordinary numbers stay visible.
    static func valid(_ kind: SensitiveKind, _ value: String, strict: Bool = true) -> Bool {
        let digits = value.filter(\.isNumber).compactMap { $0.wholeNumberValue }
        switch kind {
        case .card:
            // Labelled card numbers are flagged even if OCR broke the
            // checksum; unlabelled digit runs must pass Luhn.
            return (13...19).contains(digits.count) && (!strict || luhnValid(value))
        case .iban:
            let compact = value.filter { !$0.isWhitespace }
            return (15...34).contains(compact.count)
        case .ssn:
            guard digits.count == 9 else { return false }
            let area = digits[0] * 100 + digits[1] * 10 + digits[2]
            let group = digits[3] * 10 + digits[4]
            let serial = digits[5] * 1000 + digits[6] * 100 + digits[7] * 10 + digits[8]
            return area != 0 && area != 666 && area < 900 && group != 0 && serial != 0
        case .vin:
            return !strict || (value.count == 17 && vinCheckDigitValid(value))
        case .idNumber, .iqama:
            // Labelled values are flagged even if OCR broke a digit;
            // unlabelled 10-digit runs must pass the Saudi checksum
            // so ordinary numbers are not covered.
            return !strict || saudiIDChecksumValid(value)
        case .phone:
            return (7...15).contains(digits.count)
        case .bankAccount:
            return digits.count >= 6
        case .taxNumber:
            return digits.count >= 5
        default:
            return true
        }
    }

    static func vinCheckDigitValid(_ vin: String) -> Bool {
        let values: [Character: Int] = [
            "A": 1, "B": 2, "C": 3, "D": 4, "E": 5, "F": 6, "G": 7, "H": 8,
            "J": 1, "K": 2, "L": 3, "M": 4, "N": 5, "P": 7, "R": 9,
            "S": 2, "T": 3, "U": 4, "V": 5, "W": 6, "X": 7, "Y": 8, "Z": 9]
        let weights = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2]
        let chars = Array(vin.uppercased())
        guard chars.count == 17, chars.contains(where: \.isLetter),
              chars.contains(where: \.isNumber) else { return false }
        var sum = 0
        for (i, ch) in chars.enumerated() {
            let v = ch.wholeNumberValue ?? values[ch] ?? -1
            guard v >= 0 else { return false }
            sum += v * weights[i]
        }
        let check = sum % 11
        return chars[8] == (check == 10 ? "X" : Character(String(check)))
    }

    static func saudiIDChecksumValid(_ raw: String) -> Bool {
        let digits = normalizedDigitsPreservingPositions(raw)
            .filter(\.isNumber).compactMap { $0.wholeNumberValue }
        guard digits.count == 10, digits[0] == 1 || digits[0] == 2 else { return false }
        var sum = 0
        for (i, d) in digits.enumerated() {
            var v = d
            if i % 2 == 0 { v *= 2; if v > 9 { v -= 9 } }
            sum += v
        }
        return sum % 10 == 0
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

    // MARK: Placement geometry (normalized 0...1, origin top-left)

    /// Vision boxes are normalized with origin bottom-left.
    static func topLeftRect(fromVisionBox box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }

    /// PDFKit selection bounds are in page coordinates (origin bottom-left,
    /// unrotated). Convert to normalized top-left in displayed orientation.
    static func topLeftRect(fromPDFBounds bounds: CGRect, pageBounds: CGRect,
                            rotation: Int) -> CGRect {
        guard pageBounds.width > 0, pageBounds.height > 0 else { return .zero }
        var r = CGRect(x: (bounds.minX - pageBounds.minX) / pageBounds.width,
                       y: 1 - (bounds.maxY - pageBounds.minY) / pageBounds.height,
                       width: bounds.width / pageBounds.width,
                       height: bounds.height / pageBounds.height)
        switch ((rotation % 360) + 360) % 360 {
        case 90:  // displayed page is the stored page turned clockwise
            r = CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
        case 180:
            r = CGRect(x: 1 - r.maxX, y: 1 - r.maxY, width: r.width, height: r.height)
        case 270:
            r = CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width)
        default:
            break
        }
        return r
    }

    /// Map a normalized top-left rect into an aspect-fit container.
    /// Preview and export share this math so a box seen in preview
    /// lands on the same pixels after saving.
    static func aspectFitRect(normalized r: CGRect, imageSize: CGSize,
                              container: CGSize) -> CGRect {
        let scale = min(container.width / imageSize.width,
                        container.height / imageSize.height)
        let w = imageSize.width * scale, h = imageSize.height * scale
        let ox = (container.width - w) / 2, oy = (container.height - h) / 2
        return CGRect(x: ox + r.minX * w, y: oy + r.minY * h,
                      width: r.width * w, height: r.height * h)
    }

    /// Grow a block slightly so no glyph edge peeks out; clamp to page.
    static func padded(_ rect: CGRect) -> CGRect {
        // Small padding only: the block must stay the size of the value.
        // (Generous vertical padding merged neighbouring lines into one
        // giant black column — the over-redaction users rejected.)
        let dx = max(0.0015, rect.width * 0.005)
        // Total height stays <= ~1.16x the value/line height, so a
        // block can never merge with the line above or below.
        let dy = rect.height * 0.02
        let x = max(0, rect.minX - dx), y = max(0, rect.minY - dy)
        return CGRect(x: x, y: y,
                      width: min(1 - x, rect.width + dx * 2),
                      height: min(1 - y, rect.height + dy * 2))
    }

    /// Cap a block's height to about one text line (~1.2x a typical
    /// line on the page), shrinking around its centre. A taller box
    /// is a paragraph/observation box, not a value box; drawing it
    /// as-is covers labels and neighbouring lines.
    static func capped(_ rect: CGRect, maxHeight: CGFloat = 0.05) -> CGRect {
        guard rect.height > maxHeight else { return rect }
        return CGRect(x: rect.minX, y: rect.midY - maxHeight / 2,
                      width: rect.width, height: maxHeight)
    }

    /// A rect is plausibly the size of `value` alone: one line
    /// high, and width consistent with the character count (a
    /// full-line strip for a short value, or a paragraph box, is
    /// rejected). Character width is roughly 0.25–0.85× line height.
    static func isPlausible(_ rect: CGRect, value: String) -> Bool {
        guard rect.width > 0, rect.height > 0,
              rect.height <= 0.05, rect.width <= 0.85,
              rect.minX >= -0.01, rect.minY >= -0.01,
              rect.maxX <= 1.01, rect.maxY <= 1.01 else { return false }
        let chars = CGFloat(max(1, value.count))
        return rect.width <= chars * rect.height * 0.9 + 0.02
            && rect.width >= chars * rect.height * 0.18
    }

    /// Drop near-duplicate rects for the same occurrence (PDF text box
    /// and OCR box of one value) without unioning them into a wider
    /// block. Distinct occurrences on the page are all kept.
    static func dedupedRects(_ rects: [CGRect]) -> [CGRect] {
        var kept: [CGRect] = []
        // Tightest first: when a tight value box and a huge paragraph
        // box describe one occurrence, keep the tight one and drop
        // the huge one (sorting by minY kept the huge box, whose top
        // is highest, and dropped the exact box).
        for rect in rects.sorted(by: { $0.width * $0.height < $1.width * $1.height }) {
            let duplicate = kept.contains { other in
                let inter = other.intersection(rect)
                guard !inter.isNull, inter.width > 0, inter.height > 0 else { return false }
                let interArea = inter.width * inter.height
                let minArea = min(other.width * other.height, rect.width * rect.height)
                return minArea > 0 && interArea / minArea > 0.6
            }
            if !duplicate { kept.append(rect) }
        }
        return kept
    }

    /// Range of `value` inside `line` as a WHOLE token: neighbours
    /// must be non-alphanumeric. Substring/fragment matching is
    /// forbidden — it masked letters inside labels ("o" of blood
    /// type inside "National", CVV digits inside longer numbers).
    static func range(of value: String, in line: String) -> Range<String.Index>? {
        if let r = line.range(of: value, options: .caseInsensitive),
           hasTokenBoundaries(line, r) { return r }
        var normalized = ""
        var map: [String.Index] = []
        for index in line.indices {
            let n = normalizedForMatch(String(line[index]))
            normalized += n
            for _ in n { map.append(index) }
        }
        let needle = normalizedForMatch(value)
        guard !needle.isEmpty else { return nil }
        var from = normalized.startIndex
        while let hit = normalized.range(of: needle, range: from..<normalized.endIndex) {
            let start = normalized.distance(from: normalized.startIndex, to: hit.lowerBound)
            let end = normalized.distance(from: normalized.startIndex, to: hit.upperBound)
            let r = map[start] ..< line.index(after: map[end - 1])
            if hasTokenBoundaries(line, r) { return r }
            from = normalized.index(after: hit.lowerBound)
        }
        return nil
    }

    private static func hasTokenBoundaries(_ line: String,
                                           _ r: Range<String.Index>) -> Bool {
        func isAlnum(_ i: String.Index) -> Bool {
            !normalizedForMatch(String(line[i])).isEmpty
        }
        if r.lowerBound > line.startIndex,
           isAlnum(line.index(before: r.lowerBound)) { return false }
        if r.upperBound < line.endIndex, isAlnum(r.upperBound) { return false }
        return true
    }

    /// Label-anchored segment of a line: the part that is NOT the
    /// label. LTR: value right of label. RTL (Arabic label): value
    /// left of label. Used only when the exact value cannot be read
    /// on that line (bidi layer dropped Latin letters) but its label
    /// and a digit fragment prove the value is there.
    static func labelAnchoredRect(lineRect: CGRect, lineText: String,
                                  kind: SensitiveKind) -> CGRect? {
        let labels = labeledPatterns.filter { $0.0 == kind }.flatMap { $0.1 }
        guard !labels.isEmpty else { return nil }
        let pattern = "(?i)(?<![A-Za-z])(?:\(labels.joined(separator: "|")))(?![A-Za-z])"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = lineText as NSString
        guard let m = re.firstMatch(in: lineText,
                                    range: NSRange(location: 0, length: ns.length))
        else { return nil }
        let total = CGFloat(max(1, ns.length))
        let labelStart = CGFloat(m.range.location) / total
        let labelEnd = CGFloat(m.range.location + m.range.length) / total
        let isRTL = lineText.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) }
        // Segment width = line minus label and separator, capped to
        // the non-label side; never overlaps the label's segment.
        if isRTL {
            let width = min(max(0.05, 1 - (labelEnd - labelStart) - 0.04), 0.85)
            return CGRect(x: lineRect.minX, y: lineRect.minY,
                          width: min(width * lineRect.width, lineRect.width),
                          height: lineRect.height)
        }
        let start = min(labelEnd + 0.02, 0.95)
        return CGRect(x: lineRect.minX + start * lineRect.width, y: lineRect.minY,
                      width: max(0.02, (1 - start)) * lineRect.width,
                      height: lineRect.height)
    }

    static func lineHasLabel(_ line: String, kind: SensitiveKind) -> Bool {
        labelAnchoredRect(lineRect: CGRect(x: 0, y: 0, width: 1, height: 0.02),
                          lineText: line, kind: kind) != nil
    }

    /// Character-proportional estimate of the value's segment of its
    /// line, whole-token occurrence only. Arabic/RTL lines run
    /// right-to-left visually, so the segment is mirrored.
    static func proportionalRect(lineRect: CGRect, lineText: String,
                                 value: String) -> CGRect? {
        guard let r = range(of: value, in: lineText) else { return nil }
        let lineNorm = normalizedForMatch(lineText)
        let needle = normalizedForMatch(value)
        guard !lineNorm.isEmpty, !needle.isEmpty else { return nil }
        // Character fractions from the original line indices.
        let total = CGFloat(max(1, lineText.count))
        let startFrac = CGFloat(lineText.distance(from: lineText.startIndex,
                                                  to: r.lowerBound)) / total
        var widthFrac = CGFloat(lineText.distance(from: r.lowerBound,
                                                  to: r.upperBound)) / total
        widthFrac = min(widthFrac, 1)
        let start = min(max(startFrac, 0), 1 - widthFrac)
        let isRTL = lineText.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) }
        var x = isRTL
            ? lineRect.maxX - (start + widthFrac) * lineRect.width
            : lineRect.minX + start * lineRect.width
        let minWidth = CGFloat(value.count) * lineRect.height * 0.5
        var width = max(widthFrac * lineRect.width, minWidth)
        width = min(width, lineRect.width)
        if isRTL { x = x + widthFrac * lineRect.width - width }
        x = min(max(x, lineRect.minX), lineRect.maxX - width)
        let singleLine: CGFloat = 0.028
        guard lineRect.height > singleLine * 1.6 else {
            return CGRect(x: x, y: lineRect.minY,
                          width: width, height: lineRect.height)
        }
        let rows = max(1, (lineRect.height / singleLine).rounded())
        let rowHeight = lineRect.height / rows
        let row = min(rows - 1, (start * rows).rounded(.down))
        return CGRect(x: x, y: lineRect.minY + row * rowHeight,
                      width: width, height: rowHeight)
    }

    /// Drop findings whose value is only a fragment of a longer finding
    /// (e.g. "2929" from a broken Arabic PDF text layer vs the full
    /// "RRRD2929" from OCR), keeping the full value so the whole thing
    /// is selected and covered.
    static func dedupedFindings(_ findings: [SensitiveFinding]) -> [SensitiveFinding] {
        // Only drop a fragment when a longer finding OF THE SAME KIND
        // contains it (broken bidi layer "2929" vs full "RRRD2929").
        // Dropping across kinds silently deleted real findings whose
        // digits happen to occur inside another value: CVV "123"
        // inside a password, OTP "456789" inside an ID, SSN digits
        // inside an ID — all left exposed in build 2612231715.
        var seen = Set<String>()
        let unique = findings.filter {
            seen.insert($0.kind.rawValue + "|" + normalizedForMatch($0.text)).inserted
        }
        let normalized = unique.map { normalizedForMatch($0.text) }
        return unique.enumerated().filter { i, f in
            !unique.enumerated().contains { j, other in
                j != i && other.kind == f.kind
                    && normalized[j].count > normalized[i].count
                    && normalized[j].contains(normalized[i])
            }
        }.map(\.element)
    }

    /// Expand a located rect so the WHOLE value is covered even when
    /// the source box only spans a suffix (character bounds / Vision
    /// substring boxes dropped leading characters in 2612231715:
    /// "23", "X12", "SA03", "4111", "secret@" stayed visible).
    /// Minimum width = chars x 0.52 x line height (digit advance is
    /// ~0.55-0.65 of font height; height here is line bbox height).
    /// Expansion is symmetric, then padded; label may lose the
    /// separating space but never its letters at this magnitude.
    static func expandedForCoverage(_ rect: CGRect, value: String) -> CGRect {
        let chars = CGFloat(max(1, value.count))
        // 0.56, not 0.63: symmetric growth at 0.63 crept over the
        // label (Password/Medical masked, build 2612240118). Any
        // residual glyph leakage is caught and repaired by the
        // post-redaction OCR repair loop, which expands only the
        // leaking value's box.
        let minWidth = chars * rect.height * 0.56
        var r = rect
        if r.width < minWidth {
            // Symmetric: right-anchoring grew the box leftwards into
            // the label on LTR lines (labels masked in 2612240006).
            r = CGRect(x: r.midX - minWidth / 2, y: r.minY,
                       width: minWidth, height: r.height)
        }
        return padded(r)
    }

    /// Loose comparison for OCR/PDF text: case, spacing, punctuation and
    /// Arabic-Indic digits must not prevent locating a detected value.
    static func normalizedForMatch(_ text: String) -> String {
        var out = ""
        for scalar in text.lowercased().unicodeScalars {
            if (0x0660...0x0669).contains(scalar.value) {
                out += String(scalar.value - 0x0660)
            } else if (0x06F0...0x06F9).contains(scalar.value) {
                out += String(scalar.value - 0x06F0)
            } else if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func lineContains(_ line: String, value: String) -> Bool {
        range(of: value, in: line) != nil
    }

    /// True when the line contains a substantial fragment of the value
    /// (its first or last 6 normalized characters). Broken Arabic PDF
    /// text layers and OCR can each keep only part of a bidi value;
    /// matching a fragment still lets the whole line be covered.
    static func lineContainsFragment(_ line: String, value: String) -> Bool {
        let needle = normalizedForMatch(value)
        guard needle.count >= 8 else { return false }
        let haystack = normalizedForMatch(line)
        return haystack.contains(String(needle.prefix(6)))
            || haystack.contains(String(needle.suffix(6)))
    }

    /// Findings that cover the same on-page value: identical normalized
    /// text (any kind), or located rects overlapping substantially on
    /// the same page (fragment vs full value). Transitive closure.
    static func groupedFindingIDs(for target: SensitiveFinding,
                                  findings: [SensitiveFinding],
                                  located: [String: [PDFService.LocatedRect]]) -> [UUID] {
        func rects(_ f: SensitiveFinding) -> [PDFService.LocatedRect] { located[f.text] ?? [] }
        func linked(_ a: SensitiveFinding, _ b: SensitiveFinding) -> Bool {
            if normalizedForMatch(a.text) == normalizedForMatch(b.text) { return true }
            for ra in rects(a) { for rb in rects(b) where ra.pageIndex == rb.pageIndex {
                let inter = ra.rect.intersection(rb.rect)
                guard !inter.isNull, inter.width > 0, inter.height > 0 else { continue }
                let minArea = min(ra.rect.width * ra.rect.height,
                                  rb.rect.width * rb.rect.height)
                if minArea > 0, inter.width * inter.height / minArea > 0.25 { return true }
            } }
            return false
        }
        var group: [SensitiveFinding] = [target]
        var changed = true
        while changed {
            changed = false
            for f in findings where !group.contains(where: { $0.id == f.id }) {
                if group.contains(where: { linked($0, f) }) { group.append(f); changed = true }
            }
        }
        return group.map(\.id)
    }

    // Link from a redacted copy back to its preserved original, stored
    // in the copy's existing notes field (no model/schema change).
    // The exported permanent copy itself stays irreversible; revealing
    // only opens the separate original kept in the app.
    static func originalMarker(_ id: UUID) -> String { "shield-original:\(id.uuidString)" }
    static func originalID(fromNotes notes: String) -> UUID? {
        for line in notes.components(separatedBy: .newlines)
        where line.hasPrefix("shield-original:") {
            return UUID(uuidString: String(line.dropFirst("shield-original:".count)))
        }
        return nil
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

/// Editable shield state: selection + manual rects with undo/redo.
/// Pure value type so editing behaviour is unit-testable. Rects are
/// normalized document coordinates (0...1, top-left), never screen points.
struct ShieldEditState: Equatable {
    var chosen: Set<UUID> = []
    var manual: [PDFService.LocatedRect] = []
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private struct Snapshot: Equatable { var chosen: Set<UUID>; var manual: [PDFService.LocatedRect] }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    private mutating func checkpoint() {
        undoStack.append(Snapshot(chosen: chosen, manual: manual)); redoStack = []
    }
    mutating func toggle(_ id: UUID) {
        checkpoint()
        if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) }
    }
    /// Toggle a whole group of findings together (same value detected
    /// under several kinds / overlapping rects). Unchecking must remove
    /// EVERY rect covering the value, otherwise a duplicate rect from
    /// another finding keeps most of it covered and only a quarter
    /// shows (user video, build 2612231912).
    mutating func toggleGroup(_ ids: [UUID]) {
        guard let first = ids.first else { return }
        checkpoint()
        if chosen.contains(first) { ids.forEach { chosen.remove($0) } }
        else { ids.forEach { chosen.insert($0) } }
    }
    mutating func selectAll(_ ids: [UUID]) { checkpoint(); chosen = Set(ids) }
    mutating func clearAll() { checkpoint(); chosen = []; manual = [] }
    mutating func addManual(_ rect: PDFService.LocatedRect) { checkpoint(); manual.append(rect) }
    mutating func removeManual(at index: Int) {
        guard manual.indices.contains(index) else { return }
        checkpoint(); manual.remove(at: index)
    }
    mutating func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(Snapshot(chosen: chosen, manual: manual))
        chosen = prev.chosen; manual = prev.manual
    }
    mutating func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(Snapshot(chosen: chosen, manual: manual))
        chosen = next.chosen; manual = next.manual
    }
}

// MARK: - Invoice extraction

/// One "label: value" pair exactly as it appears in the file.
/// `key` is the canonical field (seller, vatNumber, total, …) when the
/// label is recognised in Arabic or English; nil keeps the original label.
struct InvoiceField: Identifiable, Codable, Hashable {
    var id = UUID()
    var key: String?
    var label: String
    var value: String
}

/// Everything found on one page, in file order. Nothing is dropped:
/// labelled lines become fields, every other line is kept verbatim.
struct InvoicePageSection: Identifiable, Codable, Hashable {
    var id = UUID()
    var pageNumber: Int
    var title: String?
    var fields: [InvoiceField] = []
    var lines: [String] = []
}

/// One priced item row parsed from an invoice page.
struct InvoiceItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var quantity: String?
    var unitPrice: String?
    var amount: String?
    var raw: String
    /// Hierarchical taxonomy category (ar/en key); unknown items keep
    /// their original name verbatim with category "unknown".
    var category: String?
    var subcategory: String?
}

struct InvoiceData: Codable, Hashable {
    // Canonical summary — taken ONLY from invoice page(s), never mixed
    // with other pages (the old version took the first phone in the whole
    // file, so page 1's number appeared as the invoice phone).
    var storeName: String?
    var invoiceNumber: String?
    var dateText: String?
    var total: Double?
    var tax: Double?
    var phone: String?
    var items: [String] = []
    /// Ordered canonical fields present on the invoice page(s).
    var summary: [InvoiceField] = []
    var itemRows: [InvoiceItem] = []
    /// Every page of the file with all of its fields and lines.
    var sections: [InvoicePageSection] = []
    /// 1-based numbers of the pages identified as invoice pages.
    var invoicePages: [Int] = []
    /// Recognised document type key (taxInvoice, receipt, creditNote…).
    var documentType: String?
    /// 0...1 extraction confidence from field coverage + arithmetic.
    var confidence: Double?
    /// Honest validation flags (arithmetic mismatches, uncertain fields).
    var warnings: [String]?

    /// Every saved label/value/item as one searchable string.
    var searchableText: String {
        var parts: [String] = []
        for f in summary { parts += [f.label, f.value] }
        for i in itemRows { parts += [i.name, i.quantity ?? "", i.unitPrice ?? "", i.amount ?? ""] }
        for s in sections {
            for f in s.fields { parts += [f.label, f.value] }
            parts += s.lines
        }
        return parts.joined(separator: " ")
    }
}

enum InvoiceExtractor {

    /// Canonical key -> recognised labels (Arabic + English), normalised
    /// (lowercase, ة→ه etc. via TextNormalizer) before matching.
    private static let labelKeys: [(key: String, labels: [String])] = [
        ("invoiceNumber", ["invoice number", "invoice no", "invoice #", "invoice",
                           "رقم الفاتورة", "فاتورة رقم", "رقم فاتورة", "الفاتورة", "رقم الفاتورة الضريبية", "الرقم التسلسلي للفاتورة"]),
        ("seller", ["seller", "store", "shop", "merchant", "company", "vendor",
                    "البائع", "المتجر", "المحل", "الشركة", "المورد", "اسم الشركة", "اسم المتجر", "اسم البائع", "اسم المورد", "المزود"]),
        ("vatNumber", ["vat number", "vat no", "vat registration", "tax number", "tax id",
                       "الرقم الضريبي", "رقم ضريبة القيمة المضافة", "رقم التسجيل الضريبي"]),
        ("crNumber", ["commercial registration", "cr number", "cr no", "cr", "registration number",
                      "السجل التجاري", "رقم السجل التجاري", "سجل تجاري"]),
        ("client", ["client", "customer", "buyer", "billed to", "bill to",
                    "العميل", "المشتري", "اسم العميل", "المستلم", "اسم المشتري", "المفوتر إليه"]),
        ("clientVat", ["client vat", "customer vat", "الرقم الضريبي للعميل"]),
        ("date", ["invoice date", "date", "تاريخ الفاتورة", "التاريخ", "تاريخ الإصدار", "تاريخ ووقت الإصدار", "issue date"]),
        ("dueDate", ["due date", "payment due", "تاريخ الاستحقاق", "الاستحقاق"]),
        ("subtotal", ["subtotal", "sub total", "المجموع الفرعي", "المبلغ قبل الضريبة", "الإجمالي قبل الضريبة", "المجموع قبل الضريبة", "إجمالي المبلغ قبل الخصم والضريبة", "المبلغ قبل الخصم والضريبة", "total before discount and tax", "amount before tax"]),
        ("discount", ["total discount", "discount amount", "discount", "الخصم", "خصم", "إجمالي الخصومات", "إجمالي الخصم", "مبلغ الخصم"]),
        ("taxRate", ["tax rate", "vat rate", "نسبة الضريبة", "ضريبة %"]),
        ("tax", ["tax amount", "vat amount", "tax", "vat",
                 "مبلغ الضريبة", "ضريبة القيمة المضافة", "الضريبة", "إجمالي ضريبة القيمة المضافة", "قيمة الضريبة", "vat total", "total vat", "total tax"]),
        ("total", ["grand total", "total amount", "amount due", "total due", "total",
                   "الإجمالي", "المبلغ الإجمالي", "إجمالي المبلغ", "المجموع", "المبلغ المستحق", "الإجمالي المستحق", "الإجمالي المستحق شامل الضريبة", "المبلغ الإجمالي المستحق", "total including vat", "total incl vat", "amount payable", "net total", "invoice total"]),
        ("paid", ["paid", "amount paid", "المدفوع", "المبلغ المدفوع", "إجمالي المدفوع", "total paid"]),
        ("remaining", ["remaining", "balance due", "المتبقي", "المبلغ المتبقي", "الرصيد المستحق", "الرصيد المتبقي", "balance", "outstanding balance"]),
        ("currency", ["currency", "العملة"]),
        ("paymentMethod", ["payment method", "payment", "طريقة الدفع", "وسيلة الدفع", "الدفع"]),
        ("bank", ["bank", "البنك", "المصرف"]),
        ("iban", ["iban", "الآيبان", "ايبان", "رقم الآيبان"]),
        ("account", ["account number", "account no", "account", "رقم الحساب", "الحساب"]),
        ("phone", ["phone", "mobile", "tel", "telephone", "contact",
                   "الجوال", "الهاتف", "رقم الجوال", "رقم الهاتف", "للتواصل"]),
        ("email", ["email", "e-mail", "البريد الإلكتروني", "البريد", "الإيميل"]),
        ("address", ["address", "العنوان"]),
        ("city", ["city", "المدينة", "مدينة"]),
        ("name", ["name", "الاسم"]),
        ("idNumber", ["national id", "saudi id", "id number", "identity",
                      "رقم الهوية", "الهوية", "رقم الإقامة"]),
        ("passport", ["passport", "رقم الجواز", "الجواز"]),
        ("contractNumber", ["contract no", "contract number", "رقم العقد"]),
        ("fileNumber", ["file no", "file number", "رقم الملف"]),
        ("patientId", ["patient id", "رقم المريض", "ملف المريض"]),
        ("notes", ["notes", "note", "ملاحظات", "ملاحظة"]),
        ("signature", ["signature", "التوقيع"]),
        ("documentType", ["document type", "نوع المستند", "نوع الفاتورة"]),
        ("supplyDate", ["supply date", "date of supply", "delivery date", "service date",
                        "تاريخ التوريد", "تاريخ التسليم", "تاريخ الخدمة"]),
        ("issueTime", ["issue time", "time of issue", "وقت الإصدار", "وقت الفاتورة"]),
        ("poNumber", ["purchase order", "po number", "po no", "p.o. number",
                      "رقم أمر الشراء", "أمر الشراء"]),
        ("orderNumber", ["order number", "order no", "order id", "رقم الطلب", "رقم الأمر"]),
        ("quotationNumber", ["quotation number", "quote number", "estimate number",
                             "رقم عرض السعر", "عرض السعر"]),
        ("deliveryNote", ["delivery note", "delivery number", "إشعار التسليم", "رقم التسليم"]),
        ("reference", ["reference", "ref no", "reference number", "المرجع", "الرقم المرجعي",
                       "رقم المرجع"]),
        ("uuid", ["uuid", "invoice uuid", "المعرف الفريد", "الرقم المرجعي للفوترة الإلكترونية"]),
        ("branch", ["branch", "الفرع", "اسم الفرع"]),
        ("sellerAddress", ["seller address", "supplier address", "عنوان البائع", "عنوان المورد"]),
        ("clientAddress", ["client address", "customer address", "billing address",
                           "عنوان العميل", "عنوان المشتري", "عنوان الفوترة"]),
        ("shippingAddress", ["shipping address", "delivery address",
                             "عنوان الشحن", "عنوان التوصيل"]),
        ("clientPhone", ["client phone", "customer phone", "جوال العميل", "هاتف العميل"]),
        ("clientEmail", ["client email", "customer email", "بريد العميل"]),
        ("clientCr", ["client cr", "customer cr", "السجل التجاري للعميل"]),
        ("nationalAddress", ["national address", "العنوان الوطني"]),
        ("postalCode", ["postal code", "zip code", "zip", "الرمز البريدي"]),
        ("district", ["district", "الحي"]),
        ("street", ["street", "الشارع"]),
        ("buildingNumber", ["building number", "building no", "رقم المبنى", "المبنى رقم"]),
        ("additionalNumber", ["additional number", "الرقم الإضافي"]),
        ("unitNumber", ["unit number", "unit no", "رقم الوحدة"]),
        ("country", ["country", "الدولة", "البلد"]),
        ("region", ["region", "state", "province", "المنطقة", "المحافظة", "الولاية"]),
        ("paymentTerms", ["payment terms", "terms of payment", "شروط الدفع", "أجل الدفع"]),
        ("transactionNumber", ["transaction number", "transaction id", "transaction no",
                               "رقم العملية", "رقم المعاملة", "رقم الحركة"]),
        ("receiptNumber", ["receipt number", "receipt no", "رقم الإيصال", "رقم السند"]),
        ("voucherNumber", ["voucher number", "voucher no", "رقم القسيمة"]),
        ("cardLast4", ["card ending", "card last 4", "آخر 4 أرقام من البطاقة", "البطاقة تنتهي"]),
        ("cash", ["cash", "نقداً", "نقدي", "المبلغ النقدي"]),
        ("change", ["change", "الباقي للعميل", "المبلغ المسترجع نقداً"]),
        ("deposit", ["deposit", "security deposit", "العربون", "التأمين", "مبلغ التأمين"]),
        ("advance", ["advance payment", "advance", "الدفعة المقدمة", "دفعة مقدمة"]),
        ("installment", ["installment", "instalment", "القسط", "رقم القسط"]),
        ("shipping", ["shipping", "shipping fee", "shipping cost", "freight",
                      "الشحن", "رسوم الشحن", "تكلفة الشحن", "أجور الشحن"]),
        ("deliveryFee", ["delivery fee", "delivery charge", "رسوم التوصيل", "أجرة التوصيل", "أجور التوصيل"]),
        ("serviceCharge", ["service charge", "service fee", "رسوم الخدمة", "أجور الخدمة"]),
        ("tip", ["tip", "gratuity", "الإكرامية", "البقشيش"]),
        ("rounding", ["rounding", "round off", "التقريب", "فرق التقريب"]),
        ("taxableAmount", ["taxable amount", "taxable value", "amount subject to tax",
                           "المبلغ الخاضع للضريبة", "القيمة الخاضعة للضريبة"]),
        ("exemptAmount", ["exempt amount", "tax exempt", "المبلغ المعفى", "المعفى من الضريبة"]),
        ("zeroRatedAmount", ["zero rated", "zero-rated amount", "المبلغ الخاضع لنسبة الصفر"]),
        ("gst", ["gst", "gst amount", "ضريبة السلع والخدمات"]),
        ("hst", ["hst", "hst amount"]),
        ("pst", ["pst", "pst amount"]),
        ("qst", ["qst", "qst amount"]),
        ("salesTax", ["sales tax", "state tax", "local tax", "ضريبة المبيعات"]),
        ("exciseTax", ["excise tax", "excise duty", "الضريبة الانتقائية", "ضريبة انتقائية"]),
        ("customsDuty", ["customs duty", "import duty", "الرسوم الجمركية", "الجمارك"]),
        ("withholdingTax", ["withholding tax", "tax withheld", "ضريبة الاستقطاع", "الاستقطاع"]),
        ("stampDuty", ["stamp duty", "stamp tax", "رسم الدمغة", "ضريبة الدمغة"]),
        ("municipalTax", ["municipal tax", "city tax", "الرسوم البلدية", "رسوم بلدية"]),
        ("tourismFee", ["tourism fee", "tourist tax", "occupancy tax",
                        "رسوم السياحة", "ضريبة السياحة", "رسوم الإقامة"]),
        ("zakat", ["zakat", "الزكاة"]),
        ("lateFee", ["late fee", "late payment fee", "penalty", "غرامة التأخير", "الغرامة"]),
        ("interest", ["interest", "interest amount", "الفائدة", "مبلغ الفائدة"]),
        ("discountRate", ["discount rate", "discount %", "نسبة الخصم"]),
        ("amountInWords", ["amount in words", "total in words", "المبلغ بالحروف", "فقط"]),
        ("exchangeRate", ["exchange rate", "سعر الصرف"]),
        ("swift", ["swift", "swift code", "bic", "رمز سويفت", "السويفت"]),
        ("beneficiary", ["beneficiary", "beneficiary name", "المستفيد", "اسم المستفيد"]),
        ("warranty", ["warranty", "الضمان", "مدة الضمان"]),
        ("returnPolicy", ["return policy", "refund policy", "سياسة الاسترجاع",
                          "سياسة الاسترجاع والاستبدال"]),
        ("terms", ["terms and conditions", "terms", "الشروط والأحكام"]),
        ("preparedBy", ["prepared by", "issued by", "أعدها", "حررها", "منشئ الفاتورة"]),
        ("approvedBy", ["approved by", "اعتمدها", "المعتمد"]),
        ("salesperson", ["salesperson", "sales rep", "مندوب المبيعات", "البائع المسؤول"]),
        ("cashier", ["cashier", "الكاشير", "كاشير", "أمين الصندوق"]),
        ("terminal", ["terminal", "pos", "نقطة البيع", "رقم الجهاز"]),
        ("tableNumber", ["table", "table number", "رقم الطاولة", "الطاولة"]),
        ("guests", ["guests", "covers", "عدد الضيوف", "عدد الأشخاص"]),
        ("roomNumber", ["room", "room number", "رقم الغرفة", "الغرفة"]),
        ("checkIn", ["check in", "check-in", "arrival", "تاريخ الوصول", "الدخول"]),
        ("checkOut", ["check out", "check-out", "departure", "تاريخ المغادرة", "الخروج"]),
        ("bookingNumber", ["booking number", "booking id", "reservation number",
                           "رقم الحجز", "رقم الحجز الفندقي"]),
        ("flightNumber", ["flight number", "flight", "رقم الرحلة", "الرحلة"]),
        ("seat", ["seat", "seat number", "المقعد", "رقم المقعد"]),
        ("policyNumber", ["policy number", "policy no", "رقم الوثيقة", "رقم البوليصة"]),
        ("claimNumber", ["claim number", "claim no", "رقم المطالبة"]),
        ("deductible", ["deductible", "excess", "مبلغ التحمل", "التحمل"]),
        ("copay", ["copay", "co-pay", "patient share", "نسبة تحمل المريض", "حصة المريض"]),
        ("doctor", ["doctor", "physician", "الطبيب", "اسم الطبيب"]),
        ("diagnosis", ["diagnosis", "التشخيص"]),
        ("meterNumber", ["meter number", "meter no", "رقم العداد"]),
        ("previousReading", ["previous reading", "القراءة السابقة"]),
        ("currentReading", ["current reading", "القراءة الحالية"]),
        ("consumption", ["consumption", "usage", "الاستهلاك", "كمية الاستهلاك"]),
        ("tariff", ["tariff", "تعريفة", "فئة الاستهلاك"]),
        ("subscription", ["subscription", "الاشتراك", "رقم الاشتراك"]),
        ("billingPeriod", ["billing period", "period", "فترة الفوترة", "الفترة"]),
        ("weight", ["weight", "net weight", "gross weight", "الوزن", "الوزن الصافي"]),
        ("hsCode", ["hs code", "hsn", "sac", "رمز النظام المنسق", "الرمز الجمركي"]),
        ("countryOfOrigin", ["country of origin", "origin", "بلد المنشأ", "المنشأ"]),
        ("serialNumber", ["serial number", "serial no", "الرقم التسلسلي"]),
        ("imei", ["imei", "رقم الآيمي"]),
        ("plateNumber", ["plate number", "license plate", "رقم اللوحة", "لوحة المركبة"]),
        ("chassisNumber", ["chassis number", "vin", "رقم الهيكل", "رقم الشاصي"]),
        ("odometer", ["odometer", "mileage", "قراءة العداد", "الممشى"]),
        ("rent", ["rent", "rental amount", "الإيجار", "قيمة الإيجار", "الأجرة"]),
        ("assetValue", ["asset value", "book value", "قيمة الأصل", "القيمة الدفترية"]),
        ("depreciation", ["depreciation", "الإهلاك", "الاستهلاك المحاسبي"]),
        ("quantityTotal", ["total quantity", "إجمالي الكمية"]),
        ("itemsCount", ["items count", "number of items", "عدد الأصناف", "عدد البنود"]),
    ]

    /// Display order for the canonical summary.
    private static let summaryOrder = [
        "documentType", "seller", "branch", "sellerAddress", "vatNumber",
        "crNumber", "nationalAddress", "postalCode", "district", "street",
        "buildingNumber", "additionalNumber", "unitNumber", "city", "region",
        "country", "phone", "email", "client", "clientAddress",
        "shippingAddress", "clientVat", "clientCr", "clientPhone",
        "clientEmail", "idNumber", "passport", "invoiceNumber", "date",
        "issueTime", "supplyDate", "dueDate", "poNumber", "orderNumber",
        "quotationNumber", "deliveryNote", "reference", "uuid",
        "contractNumber", "fileNumber", "receiptNumber", "voucherNumber",
        "bookingNumber", "policyNumber", "claimNumber", "patientId",
        "doctor", "diagnosis", "subtotal", "discount", "discountRate",
        "taxableAmount", "exemptAmount", "zeroRatedAmount", "taxRate", "tax",
        "gst", "hst", "pst", "qst", "salesTax", "exciseTax", "customsDuty",
        "withholdingTax", "stampDuty", "municipalTax", "tourismFee", "zakat",
        "shipping", "deliveryFee", "serviceCharge", "tip", "lateFee",
        "interest", "rounding", "total", "amountInWords", "paid", "deposit",
        "advance", "installment", "remaining", "change", "cash", "currency",
        "exchangeRate", "paymentMethod", "paymentTerms", "transactionNumber",
        "cardLast4", "bank", "beneficiary", "iban", "swift", "account",
        "quantityTotal", "itemsCount", "weight", "hsCode", "countryOfOrigin",
        "serialNumber", "imei", "plateNumber", "chassisNumber", "odometer",
        "meterNumber", "previousReading", "currentReading", "consumption",
        "tariff", "subscription", "billingPeriod", "tableNumber", "guests",
        "roomNumber", "checkIn", "checkOut", "flightNumber", "seat",
        "deductible", "copay", "rent", "assetValue", "depreciation",
        "warranty", "returnPolicy", "terms", "notes", "preparedBy",
        "approvedBy", "salesperson", "cashier", "terminal", "name",
        "address", "signature",
    ]

    private static func canonicalKey(forLabel label: String) -> String? {
        if label.contains("قبل الخصم") || label.contains("قبل الضريبة")
            || label.lowercased().contains("before tax") { return "subtotal" }
        if label.contains("شامل الضريبة")
            || label.lowercased().contains("including vat") { return "total" }
        var cleaned = label
        if let r = cleaned.range(of: " (") { cleaned = String(cleaned[..<r.lowerBound]) }
        let n = TextNormalizer.normalize(cleaned)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .#"))
        for (key, labels) in labelKeys {
            for candidate in labels {
                let c = TextNormalizer.normalize(candidate)
                if n == c { return key }
            }
        }
        // Longest-prefix match: "VAT Number (Seller)" / "رقم الفاتورة الضريبية"
        var best: (key: String, length: Int)?
        for (key, labels) in labelKeys {
            for candidate in labels {
                let c = TextNormalizer.normalize(candidate)
                if n.hasPrefix(c + " ") || n.hasPrefix(c + "(") {
                    if best == nil || c.count > best!.length { best = (key, c.count) }
                }
            }
        }
        return best?.key
    }

    /// Exact-match canonical key (no prefix): "TAX INVOICE" must not
    /// become the tax label, and "Invoice" alone is a title, not a field.
    private static func exactKey(forLabel label: String) -> String? {
        let n = TextNormalizer.normalize(label)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .#:："))
        for (key, labels) in labelKeys {
            for candidate in labels
            where TextNormalizer.normalize(candidate) == n {
                return key
            }
        }
        return nil
    }

    /// A line that is only a known field label ("Invoice No:",
    /// "رقم الفاتورة:") with its value in the neighbouring column/line.
    static func isKnownLabelOnly(_ line: String) -> Bool {
        labelOnlyKey(line) != nil
    }

    private static func labelOnlyKey(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        // "Label: value" on one line is a field, not a label alone.
        if let colon = t.firstIndex(where: { $0 == ":" || $0 == "：" }),
           !t[t.index(after: colon)...]
               .trimmingCharacters(in: .whitespaces).isEmpty {
            return nil
        }
        if isInvoiceTitle(t) { return nil }
        if let key = exactKey(forLabel: t) { return key }
        // "VAT 15%:" / "Total (SAR):" — an explicit colon makes a
        // prefix-matched label safe ("TAX INVOICE" has no colon).
        if t.hasSuffix(":") || t.hasSuffix("：") {
            return canonicalKey(forLabel: t)
        }
        return nil
    }

    static func isInvoiceTitle(_ line: String) -> Bool {
        let n = TextNormalizer.normalize(line)
        return n == "tax invoice" || n == "invoice"
            || n == "فاتوره ضريبيه" || n == "فاتوره" || n == "الفاتوره"
    }

    /// Item-table header cells, alone or joined: never items or fields.
    private static func isTableHeader(_ line: String) -> Bool {
        let n = TextNormalizer.normalize(line)
        let words: Set<String> = ["item", "qty", "quantity", "unit",
            "unit price", "amount", "description", "sku", "discount",
            "tax", "total", "before tax", "الصنف", "الكميه",
            "سعر الوحده", "المبلغ", "البيان", "الوصف", "الاجمالي",
            "الخصم", "قبل الضريبه", "الضريبه", "رمز الصنف", "اسم الصنف",
            "العدد", "سعر القطعه", "no", "رقم الصنف", "سعر البيع",
            "وصف المنتج / الخدمه", "وصف المنتج", "جدول الاصناف والمشتريات",
            "تفاصيل الفاتوره وبيانات المشتري", "#"]
        if words.contains(n) { return true }
        let cells = n.components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return cells.count >= 3
            && cells.filter { words.contains($0) }.count >= 3
    }

    /// Arabic-Indic digits and separators -> Western, for amount parsing.
    private static func westernDigits(_ s: String) -> String {
        var out = ""
        for ch in s {
            switch ch {
            case "٠": out += "0"; case "١": out += "1"; case "٢": out += "2"
            case "٣": out += "3"; case "٤": out += "4"; case "٥": out += "5"
            case "٦": out += "6"; case "٧": out += "7"; case "٨": out += "8"
            case "٩": out += "9"; case "٬": out += ","; case "٫": out += "."
            case "۰": out += "0"; case "۱": out += "1"; case "۲": out += "2"
            case "۳": out += "3"; case "۴": out += "4"; case "۵": out += "5"
            case "۶": out += "6"; case "۷": out += "7"; case "۸": out += "8"
            case "۹": out += "9"
            default: out.append(ch)
            }
        }
        return out
    }

    static func amountValue(_ value: String) -> Double? {
        let text = westernDigits(value)
        let nums = OCRService.matches(#"\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?"#, text)
        guard let last = nums.last else { return nil }
        return Double(last.replacingOccurrences(of: ",", with: ""))
    }

    /// Split raw text into pages. Real page breaks (\f from PDF pages)
    /// win; "Page 3 - Invoice" / "صفحة ٣" headers also start a page, so
    /// OCR text without page breaks still separates correctly.
    private static func splitPages(_ text: String) -> [(number: Int, title: String?, lines: [String])] {
        let chunks = text.components(separatedBy: "\u{000C}")
        let hasBreaks = chunks.count > 1
        var pages: [(number: Int, title: String?, lines: [String])] = []
        var current: (number: Int, title: String?, lines: [String])?
        func flush() {
            if let c = current, hasBreaks || !c.lines.isEmpty || c.title != nil {
                pages.append(c)
            }
            current = nil
        }
        for (index, chunk) in chunks.enumerated() {
            flush()
            // With real page breaks the chunk index IS the page number,
            // so an empty/image-only page keeps its place.
            current = (index + 1, nil, [])
            for raw in chunk.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`")))
                if line.isEmpty { continue }
                if let header = pageHeader(line) {
                    if let c = current, c.lines.isEmpty, c.title == nil {
                        current = (hasBreaks ? c.number : header.number, header.title, [])
                    } else {
                        flush()
                        current = (header.number, header.title, [])
                    }
                } else {
                    if current == nil { current = (pages.count + 1, nil, []) }
                    current!.lines.append(line)
                }
            }
        }
        flush()
        return pages
    }

    private static func pageHeader(_ line: String) -> (number: Int, title: String?)? {
        let patterns = [#"(?i)^page\s+(\d+)\s*(?:[-–—:]\s*(.+))?$"#,
                        #"^صفحة\s+([0-9٠-٩]+)\s*(?:[-–—:]\s*(.+))?$"#]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: line,
                      range: NSRange(location: 0, length: (line as NSString).length)),
                  m.numberOfRanges > 1 else { continue }
            let numText = westernDigits((line as NSString).substring(with: m.range(at: 1)))
            guard let n = Int(numText) else { continue }
            var title: String?
            if m.numberOfRanges > 2, m.range(at: 2).location != NSNotFound {
                title = (line as NSString).substring(with: m.range(at: 2))
                    .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`")))
            }
            return (n, title)
        }
        return nil
    }

    /// Parse one line into a field. Handles "Label: value",
    /// "Label - value" (known labels only) and RTL-reversed
    /// "value :العنوان" from Arabic OCR.
    private static func field(from line: String) -> InvoiceField? {
        let ns = line as NSString
        // Label : value  (first colon; value may itself contain colons)
        if let colon = line.firstIndex(where: { $0 == ":" || $0 == "：" }) {
            let label = String(line[..<colon]).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`")))
            let value = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`")))
            if !label.isEmpty, !value.isEmpty, label.count <= 60 {
                if let key = canonicalKey(forLabel: label) {
                    return InvoiceField(key: key, label: label, value: value)
                }
                // Reversed RTL: value :known-label
                if let key = canonicalKey(forLabel: value) {
                    return InvoiceField(key: key, label: value, value: label)
                }
                // Any other label:value line is kept verbatim — everything
                // in the file must appear, named by its own label.
                if label.range(of: #"\d{4,}"#, options: .regularExpression) == nil {
                    return InvoiceField(key: nil, label: label, value: value)
                }
            }
            _ = ns
            return nil
        }
        // Label - value, only for recognised labels (avoids splitting items).
        for sep in [" - ", " – ", " — "] {
            guard let r = line.range(of: sep) else { continue }
            let label = String(line[..<r.lowerBound]).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`")))
            let value = String(line[r.upperBound...]).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`")))
            // "INVOICE - Blue Ocean Electronics": the title word is
            // not an invoice number; the name after it is the seller.
            if ["invoice", "tax invoice", "credit note", "receipt",
                "فاتوره", "فاتوره ضريبيه"].contains(TextNormalizer.normalize(label)),
               isValidField(key: "seller", value: value) {
                return InvoiceField(key: "seller", label: label, value: value)
            }
            if let key = canonicalKey(forLabel: label), !value.isEmpty {
                return InvoiceField(key: key, label: label, value: value)
            }
        }
        return nil
    }

    private static func isInvoicePage(_ section: InvoicePageSection) -> Bool {
        let title = (section.title ?? "").lowercased()
        if title.contains("invoice") || title.contains("فاتورة") { return true }
        let keys = Set(section.fields.compactMap { $0.key })
        if keys.contains("invoiceNumber") { return true }
        // A page with a total plus seller/tax/subtotal is an invoice even
        // without an explicit invoice number.
        return keys.contains("total")
            && !keys.intersection(["seller", "tax", "subtotal", "vatNumber"]).isEmpty
    }

    /// Item rows: "Name  x2  50.00  100.00", "Name | 2 | 50 | 100",
    /// "2 x Name - 100.00", or a plain priced line "Name 100.00".
    private static func item(from line: String) -> InvoiceItem? {
        let money = #"\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+\.\d{1,2}"#
        let text = westernDigits(line)
        // Table row separated by | or tabs / wide gaps.
        let cells = text.components(separatedBy: CharacterSet(charactersIn: "|\t"))
            .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`"))) }.filter { !$0.isEmpty }
        if cells.count >= 2, let last = cells.last,
           amountValue(last) != nil,
           last.range(of: #"^-?\d[\d,]*(?:\.\d{1,2})?$"#, options: .regularExpression) != nil {
            // Name is the text cell, wherever it sits: Arabic tables
            // lead with the row number ("1 | الصنف الأول | 12 | 1"),
            // so cells[0] is the index, never the item name.
            guard let nameIdx = cells.firstIndex(where: {
                $0.range(of: #"[A-Za-z\u0600-\u06FF]{2,}"#,
                         options: .regularExpression) != nil
                    && canonicalKey(forLabel: $0) == nil
                    && !isTableHeader($0)
            }) else { return nil }
            let numbers = cells.enumerated()
                .filter { $0.offset > nameIdx && amountValue($0.element) != nil
                    && $0.element.range(of: #"^-?\d[\d,]*(?:\.\d{1,2})?$"#,
                        options: .regularExpression) != nil }
                .map { $0.element }
            // qty+unit+amount only when three numbers follow the name;
            // two numbers are ambiguous (qty or unit) — keep amount
            // only rather than inventing a quantity.
            return InvoiceItem(name: cells[nameIdx],
                               quantity: numbers.count >= 3 ? numbers[0] : nil,
                               unitPrice: numbers.count >= 3 ? numbers[1] : nil,
                               amount: last, raw: line)
        }
        // Quantity pattern: name x2 @ 50.00 = 100.00 / 2 x name 100.00
        let qtyPattern = #"^(.*?)\s*[x×]\s*(\d+(?:\.\d+)?)\s*(?:@\s*("# + money + #"))?\s*(?:=|:)?\s*("# + money + #")?\s*(?:SAR|SR|ريال|\$|€)?$"#
        if let re = try? NSRegularExpression(pattern: qtyPattern, options: [.caseInsensitive]),
           let m = re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
           m.numberOfRanges > 4 {
            func group(_ i: Int) -> String? {
                guard m.range(at: i).location != NSNotFound else { return nil }
                let s = (text as NSString).substring(with: m.range(at: i))
                    .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`")))
                return s.isEmpty ? nil : s
            }
            if let name = group(1), name.range(of: #"[A-Za-z\u0600-\u06FF]"#, options: .regularExpression) != nil {
                return InvoiceItem(name: name, quantity: group(2),
                                   unitPrice: group(3), amount: group(4) ?? group(3),
                                   raw: line)
            }
        }
        // Table row flattened to one line: "Laptop Pro 14 2 3000.00
        // 6000.00" (name qty unit amount) or "Mouse 150.00 300.00".
        let trail3 = #"^(.+?)\s+(\d+(?:\.\d+)?)\s+("# + money + #")\s+("# + money + #")\s*(?:SAR|SR|ريال|\$|€)?$"#
        if let re = try? NSRegularExpression(pattern: trail3),
           let m = re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
           m.numberOfRanges > 4 {
            func g(_ i: Int) -> String {
                (text as NSString).substring(with: m.range(at: i))
                    .trimmingCharacters(in: .whitespaces)
            }
            if g(1).range(of: #"[A-Za-z\u0600-\u06FF]"#,
                          options: .regularExpression) != nil,
               canonicalKey(forLabel: g(1)) == nil {
                return InvoiceItem(name: g(1), quantity: g(2),
                                   unitPrice: g(3), amount: g(4), raw: line)
            }
        }
        // Plain priced line ending in an amount (not a labelled field).
        if field(from: line) == nil,
           let re = try? NSRegularExpression(pattern: #"^(.+?)\s+("# + money + #")\s*(?:SAR|SR|ريال|\$|€)?$"#),
           let m = re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
           m.numberOfRanges > 2 {
            let name = (text as NSString).substring(with: m.range(at: 1))
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`")))
            let amt = (text as NSString).substring(with: m.range(at: 2))
            if name.range(of: #"[A-Za-z\u0600-\u06FF]"#, options: .regularExpression) != nil,
               canonicalKey(forLabel: name) == nil {
                return InvoiceItem(name: name, quantity: nil, unitPrice: nil,
                                   amount: amt, raw: line)
            }
        }
        return nil
    }


    /// Identifier/totals scan over raw invoice text (Arabic + English):
    /// fills canonical fields that column pairing could not reach.
    private static func scanKnownFields(_ rawText: String) -> [String: String] {
        let text = westernDigits(rawText)
        var out: [String: String] = [:]
        func first(_ pattern: String) -> String? {
            OCRService.matches(pattern, text).first
        }
        if let v = first(#"\b3\d{14}\b"#) { out["vatNumber"] = v }
        if let v = first(#"\b10\d{8}\b"#) { out["crNumber"] = v }
        if let v = first(#"\b[A-Z]{2}\d{2}[A-Z0-9]{11,30}\b"#) { out["iban"] = v }
        if let v = first(#"\b[A-Z]{6}[A-Z0-9]{2}(?:[A-Z0-9]{3})?\b"#),
           text.lowercased().contains("swift") { out["swift"] = v }
        if let v = first(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#) {
            out["email"] = v
        }
        if let v = first(#"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"#) {
            out["uuid"] = v
        }
        if let v = first(#"(?i)\b(?:INV|BILL|TAX)[-/ ]?\d[\w-/]*"#) {
            out["invoiceNumber"] = v.replacingOccurrences(of: " ", with: "-")
        }
        // Money label with amount on either side within the same line.
        let money = #"\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+\.\d{1,2}"#
        let totals: [(String, [String])] = [
            ("total", ["الإجمالي المستحق", "المبلغ الإجمالي المستحق",
                       "total including vat", "grand total", "amount payable",
                       "total due", "invoice total", "net total"]),
            ("tax", ["إجمالي ضريبة القيمة المضافة", "ضريبة القيمة المضافة",
                     "total vat", "vat amount", "total tax", "tax amount"]),
            ("taxableAmount", ["المبلغ الخاضع للضريبة", "taxable amount"]),
            ("discount", ["إجمالي الخصومات", "إجمالي الخصم", "خصم الشركات",
                          "total discount"]),
            ("subtotal", ["إجمالي المبلغ قبل الخصم والضريبة",
                          "المجموع قبل الخصم", "المبلغ قبل الضريبة",
                          "subtotal", "sub total"]),
            ("paid", ["المبلغ المدفوع", "إجمالي المدفوع", "المدفوع",
                      "amount paid", "total paid"]),
            ("remaining", ["المبلغ المتبقي", "الرصيد المتبقي", "المتبقي",
                           "balance due", "remaining balance"]),
            ("shipping", ["رسوم الشحن", "shipping fee", "shipping cost"]),
            ("deliveryFee", ["رسوم التوصيل", "أجور التوصيل", "delivery fee"]),
        ]
        for line in text.components(separatedBy: .newlines) {
            let low = line.lowercased()
                .replacingOccurrences(of: "(", with: " ")
                .replacingOccurrences(of: ")", with: " ")
            for (key, labels) in totals where out[key] == nil {
                if labels.contains(where: { low.contains($0.lowercased()) }),
                   let amt = OCRService.matches(money, line).last {
                    out[key] = amt
                }
            }
            if out["taxRate"] == nil,
               low.contains("ضريبة") || low.contains("vat") || low.contains("tax"),
               let rate = OCRService.matches(#"\d+(?:\.\d+)?\s*%"#, line).first {
                out["taxRate"] = rate
            }
        }
        return out
    }


    /// Rebuild items from a cell-by-cell table: a name line followed
    /// (within a few lines) by qty and money cells. Unit price is the
    /// value satisfying qty × unit − discount = amount-before-tax.
    private static func tableItems(from lines: [String]) -> [InvoiceItem] {
        var items: [InvoiceItem] = []
        let moneyRe = #"^\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?$|^\d+\.\d{1,2}$"#
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let unitOnly: Set<String> = ["بوصة", "بوصه", "inch", "inches",
                "سم", "مم", "cm", "mm", "كجم", "kg", "غرام", "لتر", "متر"]
            let isName = !unitOnly.contains(
                    line.trimmingCharacters(in: .whitespaces).lowercased())
                && line.range(of: #"[A-Za-z\u0600-\u06FF]{3,}"#,
                                    options: .regularExpression) != nil
                && canonicalKey(forLabel: line) == nil
                && !isTableHeader(line) && !isInvoiceTitle(line)
                && !line.contains("تنويه") && !line.contains("استرجاع")
                && !line.contains("الضمان") && !line.contains("شركة")
                && field(from: line) == nil
                && line.range(of: #"^[A-Za-z]{2,}[- ]?\d+$"#,
                              options: .regularExpression) == nil
            guard isName else { i += 1; continue }
            // Gather following cells until a totals label or 10 lines.
            var cells: [String] = []
            var j = i + 1
            while j < lines.count, j <= i + 10 {
                let c = westernDigits(lines[j])
                    .trimmingCharacters(in: .whitespaces)
                if let k = canonicalKey(forLabel: lines[j]),
                   ["total", "tax", "subtotal", "discount"].contains(k) { break }
                if labelOnlyKey(lines[j]) != nil { cells = []; break }
                // Item cells are numeric/SKU only; a lettered cell means
                // this name is not an item row (address, headings…).
                if lines[j].range(of: #"[A-Za-z\u0600-\u06FF]{3,}"#,
                                  options: .regularExpression) != nil,
                   lines[j].range(of: #"^[A-Za-z]{2,}[- ]?\d+$"#,
                                  options: .regularExpression) == nil {
                    let cm = cells.flatMap {
                        OCRService.matches(#"\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+\.\d{1,2}"#, $0)
                    }.count
                    if cm < 2 { cells = [] }
                    break
                }
                // Next item name ends this row.
                let cellMoney = cells.flatMap {
                    OCRService.matches(#"\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+\.\d{1,2}"#, $0)
                }.count
                if cellMoney >= 2,
                   lines[j].range(of: #"[A-Za-z\u0600-\u06FF]{3,}"#,
                                  options: .regularExpression) != nil,
                   lines[j].range(of: #"^[A-Za-z]{2,}[- ]?\d+$"#,
                                  options: .regularExpression) == nil {
                    break
                }
                cells.append(c); j += 1
                let moneyCount = cells.flatMap {
                    OCRService.matches(#"\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+\.\d{1,2}"#, $0)
                }.count
                if moneyCount >= 5 { break }
            }
            let moneys = cells.flatMap {
                OCRService.matches(#"\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+\.\d{1,2}"#, $0)
            }.compactMap { Double($0.replacingOccurrences(of: ",", with: "")) }
            let qty = cells.first {
                $0.range(of: #"^\d+(?:\.\d+)?$"#, options: .regularExpression) != nil
            }.flatMap { Double($0) }
            guard moneys.count >= 3, let qty, qty > 0, qty <= 10000 else {
                i += 1; continue
            }
            var unit: Double?
            outer: for u in moneys.dropLast() {
                for d in moneys where d < u * qty {
                    if moneys.contains(where: {
                        abs(qty * u - d - $0) < 0.01 && $0 != u
                    }) { unit = u; break outer }
                }
            }
            let amount = moneys.last!
            items.append(InvoiceItem(
                name: line,
                quantity: qty == qty.rounded() ? String(Int(qty)) : String(qty),
                unitPrice: unit.map { String(format: "%.2f", $0) },
                amount: String(format: "%.2f", amount),
                raw: line))
            i = j
        }
        return items
    }


    // MARK: Field-type validation — a value in the wrong field is
    // worse than no value: reject it and flag for review instead.
    static func isValidField(key: String, value raw: String) -> Bool {
        let v = westernDigits(raw).trimmingCharacters(in: .whitespaces)
        if v.isEmpty { return false }
        let digits = v.filter { $0.isNumber }.count
        let letters = v.filter { $0.isLetter }.count
        let pipeCells = v.components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let isItemRow = pipeCells.count >= 2
            && pipeCells.filter { amountValue($0) != nil }.count >= 2
        let n = TextNormalizer.normalize(v)
        let headerish = ["الاجمالي", "قبل الضريبه", "التكلفه الاجماليه",
                         "سعر القطعه", "اسم الصنف", "فاتوره الي",
                         "grand total", "before tax", "unit price"]
            .contains { n.contains($0) }
        switch key {
        case "phone", "clientPhone":
            // Phone-like only: 7-15 digits, almost no letters.
            return (7...15).contains(digits) && letters <= 2 && !isItemRow
                && v.range(of: #"^\+?[\d\s\-()]+$"#,
                           options: .regularExpression) != nil
        case "email", "clientEmail":
            return v.range(of: #"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#,
                           options: .regularExpression) != nil
        case "date", "dueDate", "supplyDate", "checkIn", "checkOut":
            if isItemRow { return false }
            if let d = OCRService.dates(in: v).first {
                let parts = d.components(separatedBy: CharacterSet(charactersIn: "/-."))
                    .compactMap { Int($0) }
                // Plausible calendar date, either order.
                return parts.count == 3 && parts.allSatisfy { $0 > 0 }
                    && parts.contains { (1...31).contains($0) }
                    && parts.contains { (1...12).contains($0) || $0 > 31 }
            }
            let months = ["jan","feb","mar","apr","may","jun","jul","aug",
                          "sep","oct","nov","dec","يناير","فبراير","مارس",
                          "ابريل","مايو","يونيو","يوليو","اغسطس","سبتمبر",
                          "اكتوبر","نوفمبر","ديسمبر"]
            return digits >= 4 && months.contains { n.contains($0) }
        case "invoiceNumber", "receiptNumber", "voucherNumber",
             "poNumber", "orderNumber", "quotationNumber", "bookingNumber",
             "policyNumber", "claimNumber", "contractNumber", "fileNumber",
             "transactionNumber", "reference", "serialNumber":
            // Identifiers carry a digit and are one token, never a
            // garbled phrase ("فوكس تركيز نص الحر").
            return digits >= 1 && !isItemRow && !headerish
                && v.count <= 40 && v.split(separator: " ").count <= 2
        case "seller", "client", "name", "cashier", "salesperson",
             "doctor", "beneficiary", "preparedBy", "approvedBy", "branch":
            let heading = ["الاصناف", "البنود", "فاتوره ضريبيه", "tax invoice",
                           "invoice items", "items:"]
                .contains { n == $0 || n.hasPrefix($0 + " ") || n.hasPrefix($0 + ":") }
            return letters >= 2 && !isItemRow && !headerish && !heading
                && v.count <= 80
                && !v.contains("تنويه") && !v.contains("وهمية")
                && !v.contains("استرجاع")
                && canonicalKey(forLabel: v) == nil
        case "signature":
            return letters >= 2 && !isItemRow && !headerish
                && !n.contains("الضريبه") && !n.contains("الاجمالي")
                && !v.hasPrefix("-") && v.count <= 60
        case "vatNumber", "clientVat":
            return digits >= 9 && letters <= 2 && !isItemRow
        case "crNumber", "clientCr", "idNumber":
            return digits >= 6 && letters <= 2 && !isItemRow
        case "iban":
            return v.replacingOccurrences(of: " ", with: "")
                .range(of: #"^[A-Z]{2}\d{2}[A-Z0-9]{11,30}$"#,
                       options: .regularExpression) != nil
        case "taxRate", "discountRate":
            return v.contains("%") && digits >= 1
        case "currency":
            return v.count <= 12 && !isItemRow
        case "documentType":
            return !isItemRow && v.count <= 40
        default:
            return !isItemRow || ["notes", "terms", "address",
                "sellerAddress", "clientAddress", "shippingAddress",
                "returnPolicy", "amountInWords"].contains(key)
        }
    }

    /// Score a candidate label/value zip: type validity plus money
    /// arithmetic (subtotal-discount=taxable, taxable+tax+fees=total,
    /// paid+remaining=total). A zip shifted by one line (heading or
    /// last item amount counted as a value) fails the arithmetic.
    private static func pairingScore(
        _ labels: [(key: String, label: String)], _ values: [String]) -> Int {
        guard labels.count == values.count else { return -1000 }
        var score = 0
        var money: [String: Double] = [:]
        for (lab, value) in zip(labels, values) {
            if isValidField(key: lab.key, value: value) { score += 2 }
            else { score -= 3 }
            if let amt = amountValue(value) { money[lab.key] = amt }
        }
        func near(_ a: Double?, _ b: Double?) -> Bool {
            guard let a, let b else { return false }
            return abs(a - b) <= max(0.02, abs(b) * 0.001)
        }
        if let sub = money["subtotal"], let disc = money["discount"],
           let tax = money["taxableAmount"] {
            score += near(sub - disc, tax) ? 6 : -6
        }
        if let taxable = money["taxableAmount"], let tax = money["tax"],
           let total = money["total"] {
            let fees = (money["deliveryFee"] ?? 0) + (money["shipping"] ?? 0)
                + (money["serviceCharge"] ?? 0)
            score += near(taxable + tax + fees, total) ? 6 : -6
        }
        if let paid = money["paid"], let rem = money["remaining"],
           let total = money["total"] {
            score += near(paid + rem, total) ? 6 : -6
        }
        return score
    }

    static func extract(from text: String) -> InvoiceData {
        var data = InvoiceData()
        let pages = splitPages(text)
        data.sections = pages.map { page in
            var section = InvoicePageSection(pageNumber: page.number, title: page.title)
            // Two-column layouts (PDF text layer or OCR without row
            // grouping) deliver label and value as neighbouring lines,
            // in either order: English value-after-label, Arabic
            // value-before-label, OCR value-then-label. Pair them so
            // every value sits with its own name in one row.
            var i = 0
            while i < page.lines.count {
                let line = page.lines[i]
                let next = i + 1 < page.lines.count ? page.lines[i + 1] : nil
                if isTableHeader(line) { i += 1; continue }
                // Combined line: "الرقم الضريبي: 3100… | السجل التجاري: 1010…"
                // / "VAT: … | CR: …" — both sides are known fields.
                if line.contains("|") {
                    let sides = line.components(separatedBy: "|")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                    let parsed = sides.compactMap { field(from: $0) }
                    if sides.count >= 2, parsed.count == sides.count,
                       parsed.allSatisfy({ $0.key != nil }) {
                        section.fields += parsed; i += 1; continue
                    }
                }
                if let f = field(from: line) {
                    section.fields.append(f); i += 1; continue
                }
                // Plain value run, then label run, then more values
                // (Arabic buyer block): zip in order.
                if labelOnlyKey(line) == nil {
                    var plains: [String] = []
                    var j = i
                    while j < page.lines.count, plains.count < 6,
                          labelOnlyKey(page.lines[j]) == nil,
                          !isTableHeader(page.lines[j]),
                          field(from: page.lines[j]) == nil {
                        plains.append(page.lines[j]); j += 1
                    }
                    var labels: [(key: String, label: String)] = []
                    var k = j
                    while k < page.lines.count,
                          let key = labelOnlyKey(page.lines[k]) {
                        labels.append((key, page.lines[k].trimmingCharacters(
                            in: CharacterSet(charactersIn: ":： "))))
                        k += 1
                    }
                    if labels.count >= 2, !plains.isEmpty,
                       plains.count < labels.count {
                        var following: [String] = []
                        var m = k
                        while m < page.lines.count,
                              following.count < labels.count - plains.count,
                              labelOnlyKey(page.lines[m]) == nil,
                              !isTableHeader(page.lines[m]),
                              field(from: page.lines[m]) == nil {
                            following.append(page.lines[m]); m += 1
                        }
                        let values = plains + following
                        // If the values after the labels alone pair
                        // at least as well, the plain run was a
                        // heading/item line, not values: do not zip
                        // it in shifted by one field.
                        var afterOnly = following
                        var m2 = m
                        while afterOnly.count < labels.count,
                              m2 < page.lines.count {
                            afterOnly.append(page.lines[m2]); m2 += 1
                        }
                        if afterOnly.count == labels.count,
                           pairingScore(labels, afterOnly)
                               >= pairingScore(labels, values) {
                            section.lines += plains
                            i = j; continue
                        }
                        if values.count == labels.count,
                           !plains.contains(where: {
                               $0.contains("تفاصيل") || $0.contains("جدول")
                                   || $0.contains("تنويه") }) {
                            for (idx, lab) in labels.enumerated() {
                                section.fields.append(InvoiceField(
                                    key: lab.key, label: lab.label,
                                    value: values[idx]))
                            }
                            i = m; continue
                        }
                    }
                }
                // Label block then value block (multi-column PDF text
                // layer): labels in a run, values in a run after them —
                // and sometimes the first values sit BEFORE the labels
                // (Arabic buyer block). Zip them in order.
                if labelOnlyKey(line) != nil {
                    var labels: [(key: String, label: String)] = []
                    var j = i
                    while j < page.lines.count,
                          let k = labelOnlyKey(page.lines[j]) {
                        labels.append((k, page.lines[j].trimmingCharacters(
                            in: CharacterSet(charactersIn: ":： "))))
                        j += 1
                    }
                    if labels.count >= 2 {
                        var following: [String] = []
                        var m = j
                        while m < page.lines.count,
                              following.count < labels.count,
                              labelOnlyKey(page.lines[m]) == nil,
                              !isTableHeader(page.lines[m]),
                              field(from: page.lines[m]) == nil {
                            following.append(page.lines[m]); m += 1
                        }
                        let beforeCount = labels.count - following.count
                        if beforeCount == 0 {
                            for (idx, lab) in labels.enumerated() {
                                section.fields.append(InvoiceField(
                                    key: lab.key, label: lab.label,
                                    value: following[idx]))
                            }
                            i = m; continue
                        }
                        if beforeCount > 0,
                           section.lines.count >= beforeCount {
                            let before = Array(section.lines.suffix(beforeCount))
                            let bad = before.contains {
                                $0.contains("تنويه") || $0.contains("وهمية")
                                    || $0.contains("تفاصيل") || $0.contains("جدول")
                                    || $0.lowercased().contains("disclaimer")
                            }
                            // Values sit AFTER their labels in RTL text
                            // order: if taking the following run plus
                            // the next plain line scores at least as
                            // well as borrowing the line before the
                            // block, the borrowed line was a heading /
                            // last item amount and the zip was shifted.
                            if following.count == labels.count - 1,
                               m < page.lines.count {
                                let after = following + [page.lines[m]]
                                let borrowed = before + following
                                if pairingScore(labels, after)
                                    >= pairingScore(labels, borrowed) {
                                    for (idx, lab) in labels.enumerated() {
                                        section.fields.append(InvoiceField(
                                            key: lab.key, label: lab.label,
                                            value: after[idx]))
                                    }
                                    i = m + 1; continue
                                }
                            }
                            if bad, following.count == labels.count - 1 {
                                // Heading sat before the block; the real
                                // values are the following run plus the
                                // next plain line after it.
                                var values = following
                                if m < page.lines.count {
                                    values.append(page.lines[m]); m += 1
                                }
                                if values.count == labels.count {
                                    for (idx, lab) in labels.enumerated() {
                                        section.fields.append(InvoiceField(
                                            key: lab.key, label: lab.label,
                                            value: values[idx]))
                                    }
                                    i = m; continue
                                }
                            }
                            if !bad {
                                section.lines.removeLast(beforeCount)
                                let values = before + following
                                for (idx, lab) in labels.enumerated() {
                                    section.fields.append(InvoiceField(
                                        key: lab.key, label: lab.label,
                                        value: values[idx]))
                                }
                                i = m; continue
                            }
                        }
                    }
                }
                if let key = labelOnlyKey(line), let next,
                   labelOnlyKey(next) == nil, !isTableHeader(next),
                   field(from: next) == nil {
                    section.fields.append(InvoiceField(
                        key: key,
                        label: line.trimmingCharacters(
                            in: CharacterSet(charactersIn: ":： ")),
                        value: next))
                    i += 2; continue
                }
                if let next, let key = labelOnlyKey(next),
                   !isInvoiceTitle(line) {
                    section.fields.append(InvoiceField(
                        key: key,
                        label: next.trimmingCharacters(
                            in: CharacterSet(charactersIn: ":： ")),
                        value: line))
                    i += 2; continue
                }
                section.lines.append(line); i += 1
            }
            return section
        }

        let invoiceSections = data.sections.filter(isInvoicePage)
        // Several pages each carrying their own total are several
        // separate invoices in one file (pharmacy / electricity /
        // credit note / shipping), not one invoice: the summary,
        // items, total and the saved expense come from the FIRST
        // invoice page only, and every other page stays separate in
        // its own section below — fields never mix between pages.
        // A single invoice spanning pages has only one total page,
        // so it still scopes across all its pages.
        let pagesWithTotal = invoiceSections.filter { section in
            section.fields.contains {
                $0.key == "total" && amountValue($0.value) != nil
            }
        }
        let multiInvoice = pagesWithTotal.count >= 2
        // No page looks like an invoice: treat the whole file as one
        // invoice (single scanned invoice without headings).
        let scoped = multiInvoice ? [pagesWithTotal[0]]
            : (invoiceSections.isEmpty ? data.sections : invoiceSections)
        data.invoicePages = scoped.map { $0.pageNumber }

        // Canonical summary from invoice pages only, first value wins,
        // displayed in professional order.
        var byKey: [String: InvoiceField] = [:]
        var rejectedKeys: [String] = []
        for section in scoped {
            for f in section.fields {
                guard let key = f.key else { continue }
                guard isValidField(key: key, value: f.value) else {
                    if !rejectedKeys.contains(key) { rejectedKeys.append(key) }
                    continue
                }
                if byKey[key] == nil { byKey[key] = f }
                else if amountValue(byKey[key]!.value) == nil,
                        amountValue(f.value) != nil { byKey[key] = f }
                // Grand total comes after the subtotal line that may
                // share the "total" label (المجموع: 129 then
                // الإجمالي: 148.35): the LAST numeric total wins.
                else if key == "total", amountValue(f.value) != nil {
                    byKey[key] = f
                }
            }
        }
        // A key that also got a valid value needs no review flag.
        rejectedKeys.removeAll { byKey[$0] != nil }
        // Drop mispairings: money fields must hold an amount, party
        // names must not be disclaimer/terms text, dates must hold digits.
        let moneyKeys: Set<String> = ["subtotal", "discount", "taxableAmount",
            "exemptAmount", "zeroRatedAmount", "tax", "gst", "hst", "pst",
            "qst", "salesTax", "exciseTax", "customsDuty", "withholdingTax",
            "stampDuty", "municipalTax", "tourismFee", "zakat", "shipping",
            "deliveryFee", "serviceCharge", "tip", "lateFee", "interest",
            "rounding", "total", "paid", "deposit", "advance", "installment",
            "remaining", "change", "cash", "rent", "deductible", "copay"]
        for (key, f) in Array(byKey) {
            let v = f.value
            if moneyKeys.contains(key), amountValue(v) == nil {
                byKey.removeValue(forKey: key)
            } else if ["seller", "client"].contains(key),
                      v.contains("تنويه") || v.contains("وهمية")
                        || v.contains("استرجاع") || v.count > 80 {
                byKey.removeValue(forKey: key)
            } else if ["date", "dueDate", "supplyDate"].contains(key),
                      v.range(of: #"\d"#, options: .regularExpression) == nil {
                byKey.removeValue(forKey: key)
            }
        }
        // Cash must be a plausible amount, never a long reference id
        // (restaurant receipt: "النقدي: 2404053700112 RGA 7").
        if let cash = byKey["cash"] {
            let digits = cash.value.filter { $0.isNumber }
            if digits.count > 9 || cash.value.contains(where: { $0.isLetter }) {
                byKey.removeValue(forKey: "cash")
                if byKey["reference"] == nil {
                    byKey["reference"] = InvoiceField(key: "reference",
                        label: "reference", value: cash.value)
                }
            }
        }
        // Cashier name must not swallow the date/time on the same line.
        if let c = byKey["cashier"] {
            var name = c.value
            for d in OCRService.dates(in: westernDigits(name)) {
                name = name.replacingOccurrences(of: d, with: "")
            }
            name = name.replacingOccurrences(
                of: #"\b\d{1,2}:\d{2}(:\d{2})?\b"#, with: "",
                options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " صم:-"))
            if name.isEmpty { byKey.removeValue(forKey: "cashier") }
            else { byKey["cashier"] = InvoiceField(key: "cashier",
                        label: c.label, value: name) }
            if byKey["date"] == nil,
               let d = OCRService.dates(in: westernDigits(c.value)).first {
                byKey["date"] = InvoiceField(key: "date", label: "date", value: d)
            }
        }
        // Regex scan of the invoice text fills anything pairing missed
        // (totals blocks, identifiers) — only into empty slots.
        let scopedText = scoped.map {
            ($0.fields.map { "\($0.label): \($0.value)" } + $0.lines)
                .joined(separator: "\n")
        }.joined(separator: "\n")
        // Explicit "label: amount" on one original line is ground
        // truth; a column zip shifted by one line must not keep its
        // wrong money values just because the slot is filled.
        let scopedNumbers = Set(scoped.map { $0.pageNumber })
        let rawScopedText = pages
            .filter { scopedNumbers.contains($0.number) }
            .map { $0.lines.joined(separator: "\n") }
            .joined(separator: "\n")
        let explicitMoney = scanKnownFields(rawScopedText)
        for (key, value) in scanKnownFields(scopedText) {
            if byKey[key] == nil {
                byKey[key] = InvoiceField(key: key, label: key, value: value)
            } else if ["total", "subtotal", "tax", "discount"].contains(key),
                      let scanned = amountValue(value),
                      let existing = byKey[key].flatMap({ amountValue($0.value) }),
                      scanned > existing, existing < 100 {
                byKey[key] = InvoiceField(key: key, label: key, value: value)
            }
        }
        for key in ["subtotal", "discount", "taxableAmount", "tax",
                    "deliveryFee", "total", "paid", "remaining"] {
            if let value = explicitMoney[key], amountValue(value) != nil {
                byKey[key] = InvoiceField(key: key, label: key, value: value)
            }
        }
        // Explicit customer on one original line beats a shifted zip.
        if byKey["client"] == nil
            || !isValidField(key: "client", value: byKey["client"]!.value) {
            for line in rawScopedText.components(separatedBy: .newlines) {
                if let f = field(from: line), f.key == "client",
                   isValidField(key: "client", value: f.value) {
                    byKey["client"] = f; break
                }
            }
        }
        data.summary = summaryOrder.compactMap { byKey[$0] }

        data.storeName = byKey["seller"]?.value
        if data.storeName == nil, scoped.count == 1 {
            // No seller label on the scoped invoice page: the shop
            // name is its title line ("فاتورة صيدلية - صيدلية الشفاء"
            // / "INVOICE - Blue Ocean Electronics") or its first
            // plain line — always from that same page, never another.
            let lines = (scoped.first?.lines ?? [])
                + rawScopedText.components(separatedBy: .newlines)
            for line in lines {
                let parts = line.components(separatedBy: " - ")
                if parts.count >= 2,
                   isInvoiceTitle(parts[0]) || parts[0].contains("فاتورة")
                    || parts[0].lowercased().contains("invoice")
                    || parts[0].lowercased().contains("credit note") {
                    let name = parts.dropFirst().joined(separator: " - ")
                        .trimmingCharacters(in: .whitespaces)
                    if isValidField(key: "seller", value: name) {
                        data.storeName = name; break
                    }
                }
            }
            if data.storeName == nil {
                data.storeName = lines.first {
                    let low = $0.lowercased()
                    return !low.contains("invoice") && !$0.contains("فاتورة")
                        && isValidField(key: "seller", value: $0)
                        && item(from: $0) == nil
                }
            }
            if let name = data.storeName {
                // Seller sits right after the document type, before
                // invoice number/date/total (summaryOrder position).
                let at = data.summary.first?.key == "documentType" ? 1 : 0
                data.summary.insert(InvoiceField(key: "seller", label: "Seller", value: name),
                                    at: min(at, data.summary.count))
            }
        }
        data.invoiceNumber = byKey["invoiceNumber"].flatMap {
            OCRService.matches(#"[A-Za-z0-9][A-Za-z0-9\-/]*"#, westernDigits($0.value)).first
        }
        data.dateText = byKey["date"].map { OCRService.dates(in: $0.value).first ?? $0.value }
        data.total = byKey["total"].flatMap { amountValue($0.value) }
        data.tax = byKey["tax"].flatMap { amountValue($0.value) }
        data.phone = byKey["phone"].map { OCRService.phones(in: westernDigits($0.value)).first ?? $0.value }

        // Items only from invoice pages' unlabelled lines.
        let skipKeys: Set<String> = ["total", "tax", "subtotal", "discount", "paid", "remaining"]
        for section in scoped {
            var li = 0
            while li < section.lines.count {
                let line = section.lines[li]
                // Item table delivered cell-by-cell (name / qty / unit
                // / amount on separate lines) rebuilds into one row.
                if li + 3 < section.lines.count,
                   line.range(of: #"[A-Za-z\u0600-\u06FF]"#,
                              options: .regularExpression) != nil,
                   canonicalKey(forLabel: line) == nil,
                   item(from: line) == nil {
                    let qty = westernDigits(section.lines[li + 1])
                    let unit = westernDigits(section.lines[li + 2])
                    let amt = westernDigits(section.lines[li + 3])
                    let money = #"^\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?$|^\d+\.\d{1,2}$"#
                    if qty.range(of: #"^\d+(?:\.\d+)?$"#,
                                 options: .regularExpression) != nil,
                       unit.range(of: money, options: .regularExpression) != nil,
                       amt.range(of: money, options: .regularExpression) != nil {
                        data.itemRows.append(InvoiceItem(
                            name: line, quantity: qty, unitPrice: unit,
                            amount: amt,
                            raw: "\(line) | \(qty) | \(unit) | \(amt)"))
                        li += 4; continue
                    }
                }
                if let row = item(from: line) { data.itemRows.append(row) }
                li += 1
            }
            // Priced labelled lines that are not money-summary fields
            // (e.g. "Laptops: 45000.00") are items too.
            for f in section.fields where f.key == nil || !skipKeys.contains(f.key!) {
                if f.key == nil, amountValue( f.value) != nil,
                   f.value.range(of: #"\d+[.,]\d{2}"#, options: .regularExpression) != nil {
                    data.itemRows.append(InvoiceItem(name: f.label, quantity: nil,
                                                     unitPrice: nil, amount: f.value,
                                                     raw: "\(f.label): \(f.value)"))
                }
            }
        }
        // Cell-by-cell item table (name / qty / unit / discount /
        // before-tax / tax / total on separate lines) when the plain
        // row parser found nothing.
        for section in scoped {
            for row in tableItems(from: section.lines) {
                data.itemRows.removeAll { $0.name == row.name }
                data.itemRows.append(row)
            }
        }
        data.items = data.itemRows.map { $0.raw }
        // Total fallback: summary/section total, else items+tax sum.
        if data.total == nil {
            data.total = data.summary.first { $0.key == "total" }
                .flatMap { amountValue($0.value) }
                ?? scoped.flatMap { $0.fields }
                    .first { $0.key == "total" && amountValue($0.value) != nil }
                    .flatMap { amountValue($0.value) }
        }
        // Taxonomy classification; unknown items preserved verbatim.
        for i in data.itemRows.indices {
            let c = InvoiceTaxonomy.classify(data.itemRows[i].name,
                                             context: scopedText)
            data.itemRows[i].category = c.category
            data.itemRows[i].subcategory = c.subcategory
        }
        data.documentType = InvoiceTaxonomy.documentType(
            text: scopedText, keys: Set(byKey.keys))
        if byKey["documentType"] == nil, let dt = data.documentType {
            data.summary.insert(InvoiceField(key: "documentType",
                label: "documentType", value: dt), at: 0)
        }
        // Arithmetic validation — flag, never silently fix.
        var warnings: [String] = []
        if multiInvoice {
            warnings.append("الملف فيه أكثر من فاتورة: الملخص والحفظ في مصروفاتي للصفحة الأولى، وباقي الصفحات معروضة منفصلة بالأسفل"
                + "||This file holds several invoices: the summary and the saved expense are for the first page; the other pages are shown separately below")
        }
        let itemSum = data.itemRows.compactMap { $0.amount.flatMap(amountValue) }
            .reduce(0, +)
        if let total = data.total, itemSum > 0 {
            let taxAmt = data.tax ?? 0
            if abs(itemSum - total) > max(1, total * 0.02),
               abs(itemSum + taxAmt - total) > max(1, total * 0.02) {
                warnings.append("مجموع البنود لا يطابق الإجمالي||Items sum does not match total")
            }
        }
        for item in data.itemRows {
            if let q = item.quantity.flatMap(amountValue),
               let u = item.unitPrice.flatMap(amountValue),
               let a = item.amount.flatMap(amountValue),
               abs(q * u - a) > max(0.5, a * 0.02) {
                warnings.append("كمية × سعر لا يطابق مبلغ بند: \(item.name)")
            }
        }
        if let sub = byKey["subtotal"].flatMap({ amountValue($0.value) }),
           let total = data.total {
            let disc = byKey["discount"].flatMap { amountValue($0.value) } ?? 0
            let taxAmt = data.tax ?? 0
            if abs(sub - disc + taxAmt - total) > max(1, total * 0.02) {
                warnings.append("المجموع قبل الضريبة ناقص الخصم زائد الضريبة لا يطابق الإجمالي||Subtotal - discount + tax does not match total")
            }
        }
        if data.total == nil {
            warnings.append("لم يُعثر على إجمالي مؤكد||No confirmed total found")
        }
        if !rejectedKeys.isEmpty {
            // Wrong-type values were dropped, not displayed as fact.
            warnings.append("حقول تحتاج مراجعة (قيم غير مؤكدة لم تُعتمد): "
                + rejectedKeys.joined(separator: "، ")
                + "||Fields need review (uncertain values not accepted): "
                + rejectedKeys.joined(separator: ", "))
        }
        data.warnings = warnings
        let covered = ["seller", "invoiceNumber", "date", "total", "tax"]
            .filter { byKey[$0] != nil }.count
        data.confidence = max(0, min(1, Double(covered) / 5 * 0.7
            + (data.itemRows.isEmpty ? 0 : 0.2)
            + (warnings.isEmpty ? 0.1 : 0)
            - Double(rejectedKeys.count) * 0.08))
        // No raw fragments in the organised view: drop header cells,
        // single characters and bare amounts already captured above.
        let headerWords: Set<String> = ["وصف المنتج", "رمز الصنف", "الكمية",
            "سعر الوحدة", "قبل الضريبة", "الضريبة", "الإجمالي", "الخصم",
            "جدول الأصناف والمشتريات", "تفاصيل الفاتورة وبيانات المشتري",
            "description", "sku", "qty", "quantity", "unit price",
            "discount", "tax", "total", "#"]
        for idx in data.sections.indices {
            var keptFields: [InvoiceField] = []
            for f in data.sections[idx].fields {
                if let key = f.key, !isValidField(key: key, value: f.value) {
                    if !data.sections[idx].lines.contains(f.value) {
                        data.sections[idx].lines.append(f.value)
                    }
                } else { keptFields.append(f) }
            }
            data.sections[idx].fields = keptFields
            data.sections[idx].lines = data.sections[idx].lines.filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.count < 3 { return false }
                if headerWords.contains(TextNormalizer.normalize(t)) { return false }
                if t.range(of: #"^[\d,]+(?:\.\d{1,2})?\s*(?:ر\.س|SAR|SR)?$"#,
                           options: .regularExpression) != nil,
                   data.invoicePages.contains(data.sections[idx].pageNumber) {
                    return false
                }
                return true
            }
        }
        return data
    }
}

// MARK: - My Expenses (from saved invoices, local only)
struct ExpenseEntry: Identifiable {
    var id: UUID; var seller: String; var number: String?
    var date: Date; var total: Double; var remaining: Double
}
enum ExpensesAggregator {
    static func entries(from docs: [ScanDocument]) -> [ExpenseEntry] {
        docs.compactMap { doc in
            guard let inv = doc.savedInvoice else { return nil }
            let total = inv.total
                ?? inv.summary.first { $0.key == "total" }
                    .flatMap { InvoiceExtractor.amountValue($0.value) }
                ?? inv.sections.flatMap { $0.fields }
                    .first { $0.key == "total" }
                    .flatMap { InvoiceExtractor.amountValue($0.value) }
            guard let total else { return nil }
            func field(_ key: String) -> String? {
                inv.summary.first { $0.key == key }?.value
                    ?? inv.sections.flatMap { $0.fields }
                        .first { $0.key == key }?.value
            }
            let remaining = field("remaining")
                .flatMap { InvoiceExtractor.amountValue($0) } ?? 0
            // Seller/date/number fall back to the summary and then
            // the document title, so an entry never shows as a bare
            // number with no name.
            let seller = inv.storeName ?? field("seller")
                ?? (doc.title.isEmpty ? "—" : doc.title)
            return ExpenseEntry(id: doc.id,
                                seller: seller,
                                number: inv.invoiceNumber ?? field("invoiceNumber"),
                                date: parseDate(inv.dateText)
                                    ?? parseDate(field("date"))
                                    ?? doc.createdAt,
                                total: total, remaining: remaining)
        }.sorted { $0.date > $1.date }
    }
    static func monthTotal(_ entries: [ExpenseEntry], now: Date = Date()) -> Double {
        let cal = Calendar.current
        return entries.filter { cal.isDate($0.date, equalTo: now, toGranularity: .month) }
            .reduce(0) { $0 + $1.total }
    }
    static func bySeller(_ entries: [ExpenseEntry]) -> [(seller: String, total: Double, count: Int)] {
        Dictionary(grouping: entries, by: \.seller)
            .map { (seller: $0.key, total: $0.value.reduce(0) { $0 + $1.total }, count: $0.value.count) }
            .sorted { $0.total > $1.total }
    }
    static func unpaid(_ entries: [ExpenseEntry]) -> [ExpenseEntry] {
        entries.filter { $0.remaining > 0 }
    }
    static func parseDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        let cleaned = String(text.prefix(10))
        for fmt in ["dd/MM/yyyy", "yyyy-MM-dd", "dd-MM-yyyy", "MM/dd/yyyy"] {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = fmt
            if let d = f.date(from: cleaned) { return d }
        }
        return nil
    }
}

// MARK: - Universal taxonomy & document-type recognition (on-device)
// Hierarchical, expandable by adding keyword rows; unknown items are
// preserved verbatim with category "unknown", never discarded or
// force-fitted. Standards alignment (UNSPSC/GS1/ETIM/ISIC) is by
// category naming only — no external dataset is bundled or claimed.
enum InvoiceTaxonomy {
    static let categories: [(category: String, subcategory: String, words: [String])] = [
        ("food", "restaurant", ["مطعم","دجاج","رز","أرز","خبز","عصير","قهوة","شاي","بيتزا","برجر","لحم","سمك","restaurant","chicken","rice","coffee","pizza","burger","meal"]),
        ("food", "grocery", ["حليب","جبن","بيض","خضار","فاكهة","سكر","زيت","دقيق","milk","cheese","egg","grocery","vegetable","fruit"]),
        ("clothing", "fashion", ["قميص","بنطلون","فستان","حذاء","عباية","ثوب","حقيبة","ساعة","عطر","shirt","dress","shoes","perfume","watch","bag"]),
        ("electronics", "devices", ["جوال","هاتف","لابتوب","كمبيوتر","شاشة","طابعة","كاميرا","تلفزيون","phone","laptop","computer","monitor","printer","camera","tv"]),
        ("electronics", "software", ["برنامج","اشتراك","سحابة","software","subscription","cloud","license","رخصة برنامج"]),
        ("furniture", "home", ["كنب","طاولة","كرسي","سرير","ثلاجة","غسالة","مكيف","sofa","table","chair","fridge","furniture","أثاث"]),
        ("healthcare", "medical", ["دواء","صيدلية","مستشفى","عيادة","تحليل","أسنان","medicine","pharmacy","hospital","clinic","dental","lab"]),
        ("construction", "materials", ["أسمنت","حديد","خشب","دهان","زجاج","ألمنيوم","سباكة","كهرباء مواد","cement","steel","wood","paint","glass","construction","مقاولات"]),
        ("automotive", "vehicle", ["سيارة","إطار","بطارية","بنزين","ديزل","صيانة سيارة","قطع غيار","car","tire","battery","fuel","vehicle","spare"]),
        ("agriculture", "farming", ["بذور","سماد","مبيد","أعلاف","مواشي","ري","seed","fertilizer","livestock","feed","farm"]),
        ("logistics", "shipping", ["شحن","توصيل","نقل","مستودع","تخليص","shipping","delivery","freight","warehouse","cargo","courier"]),
        ("professional", "services", ["استشارات","محاسبة","محاماة","هندسة","تصميم","تسويق","برمجة","consulting","accounting","legal","engineering","design","marketing"]),
        ("education", "training", ["مدرسة","جامعة","رسوم دراسية","كتاب","دورة","تدريب","school","university","tuition","course","training","book"]),
        ("hospitality", "travel", ["فندق","طيران","رحلة","سفر","غرفة","hotel","flight","travel","room","tourism","سياحة"]),
        ("banking", "finance", ["تحويل","قرض","تمويل","عمولة بنكية","تأمين","transfer","loan","financing","insurance","bank fee","رسوم بنكية"]),
        ("realEstate", "property", ["عقار","أرض","شقة","فيلا","إيجار","صك","قطعة","مخطط","land","apartment","villa","rent","deed","property","وساطة عقارية"]),
        ("government", "fees", ["سجل تجاري","رخصة","بلدية","غرفة تجارية","زكاة","جمارك","تصريح","license","municipality","zakat","customs","permit","government fee"]),
        ("utilities", "energy", ["كهرباء","مياه","غاز","إنترنت","اتصالات","electricity","water","gas","internet","telecom","utility"]),
        ("manufacturing", "wholesale", ["جملة","تصنيع","مصنع","مواد خام","تغليف","wholesale","manufacturing","factory","packaging","raw material"]),
    ]
    static func classify(_ name: String, context: String)
        -> (category: String, subcategory: String?) {
        let n = TextNormalizer.normalize(name)
        for row in categories where row.words.contains(where: {
            n.contains(TextNormalizer.normalize($0)) }) {
            return (row.category, row.subcategory)
        }
        // Context hint only when the item itself is opaque.
        let ctx = TextNormalizer.normalize(context)
        if ctx.contains("مطعم") || ctx.contains("restaurant") {
            return ("food", "restaurant")
        }
        return ("unknown", nil)
    }
    /// Human label for a document-type key, ar/en — never show the
    /// raw key ("salesInvoice") in the UI.
    static func localizedName(_ key: String, arabic: Bool) -> String {
        let names: [String: (String, String)] = [
            "salesInvoice": ("فاتورة مبيعات", "Sales Invoice"),
            "taxInvoice": ("فاتورة ضريبية", "Tax Invoice"),
            "simplifiedTaxInvoice": ("فاتورة ضريبية مبسطة", "Simplified Tax Invoice"),
            "creditNote": ("إشعار دائن", "Credit Note"),
            "debitNote": ("إشعار مدين", "Debit Note"),
            "proFormaInvoice": ("فاتورة أولية", "Pro Forma Invoice"),
            "commercialInvoice": ("فاتورة تجارية", "Commercial Invoice"),
            "purchaseOrder": ("أمر شراء", "Purchase Order"),
            "paymentReceipt": ("سند قبض", "Payment Receipt"),
            "receipt": ("إيصال", "Receipt"),
            "rentalContract": ("عقد إيجار", "Rental Contract"),
            "realEstateDocument": ("مستند عقاري", "Real Estate Document"),
            "bankStatement": ("كشف حساب", "Bank Statement"),
            "installmentStatement": ("كشف أقساط", "Installment Statement"),
            "utilityBill": ("فاتورة مرافق", "Utility Bill"),
            "insuranceDocument": ("مستند تأمين", "Insurance Document"),
            "financialDocument": ("مستند مالي", "Financial Document"),
        ]
        guard let pair = names[key] else { return key }
        return arabic ? pair.0 : pair.1
    }
    static func documentType(text: String, keys: Set<String>) -> String? {
        let t = TextNormalizer.normalize(text)
        func has(_ words: [String]) -> Bool {
            words.contains { t.contains(TextNormalizer.normalize($0)) }
        }
        if has(["إشعار دائن","credit note"]) { return "creditNote" }
        if has(["إشعار مدين","debit note"]) { return "debitNote" }
        if has(["فاتورة ضريبية مبسطة","simplified tax invoice"]) { return "simplifiedTaxInvoice" }
        if has(["فاتورة ضريبية","tax invoice"]) { return "taxInvoice" }
        if has(["فاتورة أولية","pro forma","proforma"]) { return "proFormaInvoice" }
        if has(["فاتورة تجارية","commercial invoice"]) { return "commercialInvoice" }
        if has(["أمر شراء","purchase order"]) { return "purchaseOrder" }
        if has(["سند قبض","إيصال دفع","payment receipt","receipt voucher"]) { return "paymentReceipt" }
        if has(["عقد إيجار","rental contract","lease agreement"]) { return "rentalContract" }
        if has(["صك ملكية","deed of ownership","نقل ملكية"]) { return "realEstateDocument" }
        if has(["كشف حساب","bank statement","account statement"]) { return "bankStatement" }
        if has(["قسط","installment schedule","جدول أقساط"]) { return "installmentStatement" }
        if has(["فاتورة كهرباء","فاتورة مياه","utility bill","electricity bill"]) { return "utilityBill" }
        if has(["بوليصة تأمين","insurance policy","مطالبة تأمين"]) { return "insuranceDocument" }
        if has(["فاتورة","invoice"]) { return "salesInvoice" }
        if has(["إيصال","receipt"]) { return "receipt" }
        return keys.contains("total") ? "financialDocument" : nil
    }
}
