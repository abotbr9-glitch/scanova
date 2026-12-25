import Foundation

struct ScanDocument: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var fileName: String                 // PDF file inside app documents
    var pageImageNames: [String] = []    // original page images (kept for re-editing)
    var folderID: UUID?
    var category: String = "أخرى"
    var isFavorite = false
    var isTrashed = false
    var createdAt = Date()
    var modifiedAt = Date()
    var ocrText: String = ""
    /// Text the user edited in the OCR screen. Kept apart from the
    /// extracted ocrText so re-OCR / PDF replacement can never erase
    /// the user's edits; reopening always shows this first.
    var editedOCRText: String?
    /// What the OCR screen shows: the user's edited text if saved,
    /// otherwise the extracted text.
    var displayedOCRText: String {
        if let editedOCRText, !editedOCRText.isEmpty { return editedOCRText }
        return ocrText
    }
    /// Invoice fields the user saved from extraction, kept with the
    /// document so reopening shows them and search finds them.
    var savedInvoice: InvoiceData?
    var notes: String = ""
    var expiryDate: Date?
    var pageCount: Int = 1
    var fileSize: Int64 = 0
}

struct DocFolder: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var parentID: UUID?
    var isLocked = false
    var createdAt = Date()
}

struct SignatureItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var imageName: String
    var createdAt = Date()
}

struct ReminderItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var body: String = ""
    var fireDate: Date
    var documentID: UUID?
    var repeats = false
}

enum ScanMode: String, CaseIterable, Identifiable {
    case document, idCard, book, receipt, photo, batch, businessCard
    var id: String { rawValue }
    func title(_ l: L) -> String {
        switch self {
        case .document: return l.s("مستند", "Document")
        case .idCard: return l.s("بطاقة هوية", "ID Card")
        case .book: return l.s("كتاب", "Book")
        case .receipt: return l.s("إيصال وفاتورة", "Receipt")
        case .photo: return l.s("صورة", "Photo")
        case .batch: return l.s("دفعات", "Batch")
        case .businessCard: return l.s("بطاقة أعمال", "Business Card")
        }
    }
    var icon: String {
        switch self {
        case .document: return "doc.text"
        case .idCard: return "person.text.rectangle"
        case .book: return "book"
        case .receipt: return "receipt"
        case .photo: return "photo"
        case .batch: return "doc.on.doc"
        case .businessCard: return "rectangle.stack.person.crop"
        }
    }
    /// Suggested page aspect (width/height); nil = free.
    var aspect: CGFloat? {
        switch self {
        case .idCard, .businessCard: return 1.586
        case .receipt: return 0.45
        default: return nil
        }
    }
}

enum ImageFilter: String, CaseIterable, Identifiable {
    case original, autoEnhance, document, blackWhite, grayscale, colorEnhance, highContrast, photo
    var id: String { rawValue }
    func title(_ l: L) -> String {
        switch self {
        case .original: return l.s("الأصلي", "Original")
        case .autoEnhance: return l.s("تحسين تلقائي", "Auto Enhance")
        case .document: return l.s("مستند", "Document")
        case .blackWhite: return l.s("أبيض وأسود", "Black & White")
        case .grayscale: return l.s("رمادي", "Grayscale")
        case .colorEnhance: return l.s("تحسين الألوان", "Color Enhance")
        case .highContrast: return l.s("تباين عالٍ", "High Contrast")
        case .photo: return l.s("صورة", "Photo")
        }
    }
}

enum SortOrder: String, CaseIterable {
    case dateDesc, nameAsc, sizeDesc, typeAsc
    func title(_ l: L) -> String {
        switch self {
        case .dateDesc: return l.s("الأحدث", "Newest")
        case .nameAsc: return l.s("الاسم", "Name")
        case .sizeDesc: return l.s("الحجم", "Size")
        case .typeAsc: return l.s("النوع", "Type")
        }
    }
}

let defaultCategories = ["شخصي", "عمل", "فواتير", "عقود", "هوية ومستندات", "تعليم", "أخرى"]

/// Display name for a category/folder. The seven built-in categories
/// are stored in Arabic (existing data) but shown in the app language;
/// folders the user named themselves are shown exactly as named.
func categoryTitle(_ name: String, _ l: L) -> String {
    switch name {
    case "شخصي": return l.s("شخصي", "Personal")
    case "عمل": return l.s("عمل", "Work")
    case "فواتير": return l.s("فواتير", "Invoices")
    case "عقود": return l.s("عقود", "Contracts")
    case "هوية ومستندات": return l.s("هوية ومستندات", "ID & Documents")
    case "تعليم": return l.s("تعليم", "Education")
    case "أخرى": return l.s("أخرى", "Other")
    default: return name
    }
}
