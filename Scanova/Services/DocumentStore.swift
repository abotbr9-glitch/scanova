import Foundation
import UIKit

@MainActor
final class DocumentStore: ObservableObject {
    @Published var documents: [ScanDocument] = []
    @Published var folders: [DocFolder] = []
    @Published var signatures: [SignatureItem] = []
    @Published var reminders: [ReminderItem] = []

    let root: URL
    private var indexURL: URL { root.appendingPathComponent("index.json") }

    private struct Index: Codable {
        var documents: [ScanDocument] = []
        var folders: [DocFolder] = []
        var signatures: [SignatureItem] = []
        var reminders: [ReminderItem] = []
    }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("Scanova", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        load()
        if folders.isEmpty {
            folders = defaultCategories.map { DocFolder(name: $0) }
            save()
        }
    }

    func fileURL(_ name: String) -> URL { root.appendingPathComponent(name) }
    func data(for doc: ScanDocument) -> Data? { try? Data(contentsOf: fileURL(doc.fileName)) }
    func pageImages(for doc: ScanDocument) -> [UIImage] {
        let stored = doc.pageImageNames.compactMap { UIImage(contentsOfFile: fileURL($0).path) }
        if !stored.isEmpty { return stored }
        if let data = data(for: doc) { return PDFService.pageImages(from: data) }
        return []
    }
    func signatureImage(_ item: SignatureItem) -> UIImage? {
        UIImage(contentsOfFile: fileURL(item.imageName).path)
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let index = try? JSONDecoder().decode(Index.self, from: data) else { return }
        documents = index.documents; folders = index.folders
        signatures = index.signatures; reminders = index.reminders
    }
    func save() {
        let index = Index(documents: documents, folders: folders,
                          signatures: signatures, reminders: reminders)
        if let data = try? JSONEncoder().encode(index) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    // MARK: Create
    @discardableResult
    func addDocument(images: [UIImage], title: String, folderID: UUID? = nil,
                     category: String = "أخرى", ocrTexts: [String] = []) -> ScanDocument {
        let id = UUID()
        var pageNames: [String] = []
        for (i, image) in images.enumerated() {
            let name = "\(id.uuidString)-p\(i).jpg"
            if let data = ImageProcessor.jpegData(ImageProcessor.resized(image, maxDimension: 2400)) {
                try? data.write(to: fileURL(name), options: .atomic)
                pageNames.append(name)
            }
        }
        let pdf = PDFService.makePDF(images: images, ocrTexts: ocrTexts)
        let fileName = "\(id.uuidString).pdf"
        try? pdf.write(to: fileURL(fileName), options: .atomic)
        var doc = ScanDocument(id: id, title: title, fileName: fileName, pageImageNames: pageNames,
                               folderID: folderID, category: category,
                               ocrText: ocrTexts.joined(separator: "\n"),
                               pageCount: images.count, fileSize: Int64(pdf.count))
        doc.modifiedAt = Date()
        documents.insert(doc, at: 0)
        save()
        return doc
    }

    @discardableResult
    func importPDF(data: Data, title: String, folderID: UUID? = nil) -> ScanDocument {
        let id = UUID()
        let fileName = "\(id.uuidString).pdf"
        try? data.write(to: fileURL(fileName), options: .atomic)
        let doc = ScanDocument(id: id, title: title, fileName: fileName, folderID: folderID,
                               ocrText: PDFService.extractText(from: data),
                               pageCount: PDFService.pageCount(of: data),
                               fileSize: Int64(data.count))
        documents.insert(doc, at: 0)
        save()
        return doc
    }

    /// Replace a document's PDF (after editing) keeping metadata.
    func replacePDF(_ doc: ScanDocument, with data: Data) {
        try? data.write(to: fileURL(doc.fileName), options: .atomic)
        update(doc.id) {
            $0.pageCount = PDFService.pageCount(of: data)
            $0.fileSize = Int64(data.count)
            $0.modifiedAt = Date()
            let text = PDFService.extractText(from: data)
            // Never overwrite the user's edited OCR text.
            if !text.isEmpty, $0.editedOCRText == nil { $0.ocrText = text }
        }
    }

    /// Persist the user's edited OCR text: index.json AND drawn on
    /// the original page at the edited line's own position (white
    /// cover + new text in the same field). No extra page.
    func saveEditedOCRText(_ id: UUID, _ text: String) async {
        guard let doc = documents.first(where: { $0.id == id }) else { return }
        let original = doc.displayedOCRText
        update(id) { $0.editedOCRText = text; $0.ocrText = text }
        if let data = data(for: doc),
           original != text || PDFService.extractText(from: data)
               .contains(PDFService.editedTextMarker),
           let out = await PDFService.withEditedLinesOnPage(
               pdf: data, original: original, edited: text) {
            replacePDF(doc, with: out)
            // replacePDF must not lose the edit in the index.
            update(id) { $0.editedOCRText = text; $0.ocrText = text }
        }
        if let raw = try? Data(contentsOf: indexURL),
           !String(decoding: raw, as: UTF8.self).contains(text) {
            save()
        }
    }

    /// Save extracted invoice fields onto the document itself.
    /// Returns true only when the saved data reads back from disk.
    @discardableResult
    func saveInvoice(_ data: InvoiceData, for id: UUID) -> Bool {
        guard documents.contains(where: { $0.id == id }) else { return false }
        update(id) { $0.savedInvoice = data }
        guard let raw = try? Data(contentsOf: indexURL),
              let index = try? JSONDecoder().decode(Index.self, from: raw),
              let doc = index.documents.first(where: { $0.id == id }),
              doc.savedInvoice == data else { return false }
        return true
    }

    func update(_ id: UUID, _ mutate: (inout ScanDocument) -> Void) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return }
        mutate(&documents[i]); documents[i].modifiedAt = Date(); save()
    }

    func duplicate(_ doc: ScanDocument) {
        guard let data = data(for: doc) else { return }
        var copy = importPDF(data: data, title: doc.title + " (نسخة)", folderID: doc.folderID)
        copy.category = doc.category
        update(copy.id) {
            $0.category = doc.category
            $0.ocrText = doc.ocrText
            $0.editedOCRText = doc.editedOCRText
        }
    }

    /// Set category AND move into the matching folder, so the file actually
    /// appears under that category chip (تعليم/عمل/شخصي…).
    func setCategory(_ id: UUID, _ category: String) {
        if !folders.contains(where: { $0.name == category }) {
            folders.append(DocFolder(name: category))
        }
        let folderID = folders.first { $0.name == category }?.id
        update(id) { $0.category = category; $0.folderID = folderID }
    }
    /// Move selected documents into an existing folder/category.
    func move(_ ids: Set<UUID>, to folder: DocFolder) {
        for id in ids { update(id) { $0.folderID = folder.id; $0.category = folder.name } }
    }
    /// Create a folder (or reuse one with the same name) and move the
    /// selected documents into it. Returns the folder, nil for empty name.
    @discardableResult
    func createFolderAndMove(_ ids: Set<UUID>, name: String) -> DocFolder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = folders.first(where: { $0.name == trimmed }) {
            move(ids, to: existing); return existing
        }
        let folder = DocFolder(name: trimmed)
        folders.append(folder); save()
        move(ids, to: folder)
        return folder
    }
    func trash(_ ids: Set<UUID>) { for id in ids { update(id) { $0.isTrashed = true } } }
    func restore(_ ids: Set<UUID>) { for id in ids { update(id) { $0.isTrashed = false } } }
    func deletePermanently(_ ids: Set<UUID>) {
        for doc in documents where ids.contains(doc.id) {
            try? FileManager.default.removeItem(at: fileURL(doc.fileName))
            for name in doc.pageImageNames { try? FileManager.default.removeItem(at: fileURL(name)) }
        }
        documents.removeAll { ids.contains($0.id) }
        save()
    }

    // MARK: Folders / signatures / reminders
    func addFolder(name: String, parentID: UUID? = nil) {
        folders.append(DocFolder(name: name, parentID: parentID)); save()
    }
    func renameFolder(_ id: UUID, to name: String) {
        if let i = folders.firstIndex(where: { $0.id == id }) { folders[i].name = name; save() }
    }
    func deleteFolder(_ id: UUID) {
        for doc in documents where doc.folderID == id { update(doc.id) { $0.folderID = nil } }
        folders.removeAll { $0.id == id || $0.parentID == id }; save()
    }
    func addSignature(name: String, image: UIImage) {
        let id = UUID(); let name2 = "sig-\(id.uuidString).png"
        if let data = image.pngData() { try? data.write(to: fileURL(name2), options: .atomic) }
        signatures.append(SignatureItem(id: id, name: name, imageName: name2)); save()
    }
    func deleteSignature(_ id: UUID) {
        if let item = signatures.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(at: fileURL(item.imageName))
        }
        signatures.removeAll { $0.id == id }; save()
    }
    func addReminder(_ reminder: ReminderItem) { reminders.append(reminder); save() }
    func deleteReminder(_ id: UUID) { reminders.removeAll { $0.id == id }; save() }

    // MARK: Queries
    var active: [ScanDocument] { documents.filter { !$0.isTrashed } }
    var trashed: [ScanDocument] { documents.filter(\.isTrashed) }
    var favorites: [ScanDocument] { active.filter(\.isFavorite) }
    var recent: [ScanDocument] { Array(active.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(10)) }
    var storageBytes: Int64 { documents.reduce(0) { $0 + $1.fileSize } }

    func search(_ query: String) -> [ScanDocument] {
        let q = TextNormalizer.normalize(query)
        guard !q.isEmpty else { return active }
        return active.filter { doc in
            TextNormalizer.normalize(doc.title).contains(q)
                || TextNormalizer.normalize(doc.ocrText).contains(q)
                || TextNormalizer.normalize(doc.notes).contains(q)
                || TextNormalizer.normalize(doc.category).contains(q)
                || TextNormalizer.normalize(doc.savedInvoice?.searchableText ?? "").contains(q)
        }
    }
    func sorted(_ docs: [ScanDocument], by order: SortOrder) -> [ScanDocument] {
        switch order {
        case .dateDesc: return docs.sorted { $0.modifiedAt > $1.modifiedAt }
        case .nameAsc: return docs.sorted { $0.title < $1.title }
        case .sizeDesc: return docs.sorted { $0.fileSize > $1.fileSize }
        case .typeAsc: return docs.sorted { $0.category < $1.category }
        }
    }
}
