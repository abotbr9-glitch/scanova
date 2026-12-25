import SwiftUI
import PDFKit

struct PDFViewerView: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(data: data)
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.dataRepresentation() != data {
            view.document = PDFDocument(data: data)
        }
    }
}

struct DocumentDetailView: View {
    let l: L
    let documentID: UUID
    @EnvironmentObject var store: DocumentStore
    @EnvironmentObject var subscriptions: SubscriptionService
    @Environment(\.dismiss) var dismiss
    @State private var showOCR = false
    @State private var showAnnotate = false
    @State private var showSign = false
    @State private var renameText = ""
    @State private var showRename = false
    @State private var passwordText = ""
    @State private var showPassword = false
    @State private var watermarkText = ""
    @State private var showWatermark = false
    @State private var message: String?
    @State private var showPaywall = false

    private var doc: ScanDocument? { store.documents.first { $0.id == documentID } }

    var body: some View {
        Group {
            if let doc, let data = store.data(for: doc) {
                VStack(spacing: 0) {
                    PDFViewerView(data: data)
                    infoBar(doc)
                }
                .navigationTitle(doc.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar(doc, data: data) }
                .sheet(isPresented: $showOCR) { OCRView(l: l, documentID: doc.id) }
                .sheet(isPresented: $showAnnotate) { AnnotateView(l: l, documentID: doc.id) }
                .sheet(isPresented: $showSign) { SignDocumentView(l: l, documentID: doc.id) }
                .sheet(isPresented: $showPaywall) { PaywallView(l: l) }
                .alert(l.s("إعادة تسمية", "Rename"), isPresented: $showRename) {
                    TextField(l.s("الاسم", "Name"), text: $renameText)
                    Button(l.s("حفظ", "Save")) {
                        store.update(doc.id) { $0.title = renameText }
                    }
                    Button(l.s("إلغاء", "Cancel"), role: .cancel) {}
                }
                .alert(l.s("حماية بكلمة مرور", "Password Protect"), isPresented: $showPassword) {
                    SecureField(l.s("كلمة المرور", "Password"), text: $passwordText)
                    Button(l.s("حماية", "Protect")) {
                        if let protected = PDFService.protect(pdf: data, password: passwordText) {
                            store.replacePDF(doc, with: protected)
                            message = l.s("تمت حماية الملف بكلمة مرور.", "File protected with a password.")
                        }
                        passwordText = ""
                    }
                    Button(l.s("إلغاء", "Cancel"), role: .cancel) {}
                } message: {
                    Text(l.s("احتفظ بكلمة المرور؛ لا يمكن استرجاعها.",
                             "Keep the password safe; it cannot be recovered."))
                }
                .alert(l.s("علامة مائية وترقيم", "Watermark & Numbers"), isPresented: $showWatermark) {
                    TextField(l.s("نص العلامة المائية", "Watermark text"), text: $watermarkText)
                    Button(l.s("تطبيق مع ترقيم الصفحات", "Apply with page numbers")) {
                        if let out = PDFService.flatten(pdf: data, overlays: [],
                                                        watermark: watermarkText, pageNumbers: true) {
                            store.replacePDF(doc, with: out)
                        }
                    }
                    Button(l.s("إلغاء", "Cancel"), role: .cancel) {}
                }
                .alert(message ?? "", isPresented: Binding(
                    get: { message != nil }, set: { if !$0 { message = nil } })) {
                    Button(l.s("حسناً", "OK")) { message = nil }
                }
            } else {
                EmptyStateView(icon: "doc.questionmark",
                               title: l.s("المستند غير موجود", "Document not found"), message: "")
            }
        }
    }

    private func infoBar(_ doc: ScanDocument) -> some View {
        HStack(spacing: 14) {
            Label("\(doc.pageCount)", systemImage: "doc.on.doc")
            Label(ByteCountFormatter.string(fromByteCount: doc.fileSize, countStyle: .file),
                  systemImage: "internaldrive")
            Label(categoryTitle(doc.category, l), systemImage: "tag")
            Spacer()
            Button { store.update(doc.id) { $0.isFavorite.toggle() } } label: {
                Image(systemName: doc.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(.orange)
            }
        }.font(.caption).padding(12).background(Theme.card)
    }

    @ToolbarContentBuilder
    private func toolbar(_ doc: ScanDocument, data: Data) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            ShareLink(item: store.fileURL(doc.fileName)) {
                Image(systemName: "square.and.arrow.up")
            }
            Menu {
                Button { showOCR = true } label: {
                    Label(l.s("النص المستخرج OCR", "Extracted Text (OCR)"), systemImage: "text.viewfinder") }
                Button {
                    if subscriptions.requires(.plus) { showAnnotate = true } else { showPaywall = true }
                } label: { Label(l.s("تعليق ورسم على PDF", "Annotate PDF"), systemImage: "pencil.and.outline") }
                Button {
                    if subscriptions.requires(.plus) { showSign = true } else { showPaywall = true }
                } label: { Label(l.s("إضافة توقيع", "Add Signature"), systemImage: "signature") }
                Button { showWatermark = true } label: {
                    Label(l.s("علامة مائية وترقيم", "Watermark & Page Numbers"), systemImage: "number") }
                Button { showPassword = true } label: {
                    Label(l.s("حماية بكلمة مرور", "Password Protect"), systemImage: "lock") }
                Divider()
                Menu(l.s("نقل إلى مجلد", "Move to Folder")) {
                    ForEach(store.folders) { folder in
                        Button(categoryTitle(folder.name, l)) { store.update(doc.id) { $0.folderID = folder.id } }
                    }
                }
                Menu(l.s("التصنيف", "Category")) {
                    ForEach(defaultCategories, id: \.self) { cat in
                        Button(categoryTitle(cat, l)) { store.setCategory(doc.id, cat) }
                    }
                }
                Button { renameText = doc.title; showRename = true } label: {
                    Label(l.s("إعادة تسمية", "Rename"), systemImage: "pencil") }
                Button { store.duplicate(doc) } label: {
                    Label(l.s("تكرار", "Duplicate"), systemImage: "plus.square.on.square") }
                Button {
                    if let first = PDFService.pageImages(from: data).first {
                        UIImageWriteToSavedPhotosAlbum(first, nil, nil, nil)
                        message = l.s("حُفظت الصفحة الأولى في الصور.", "First page saved to Photos.")
                    }
                } label: { Label(l.s("حفظ كصورة", "Save as Image"), systemImage: "photo") }
                Button { printPDF(data) } label: {
                    Label(l.s("طباعة", "Print"), systemImage: "printer") }
                Divider()
                Button(role: .destructive) { store.trash([doc.id]); dismiss() } label: {
                    Label(l.s("نقل إلى السلة", "Move to Trash"), systemImage: "trash") }
            } label: { Image(systemName: "ellipsis.circle") }
        }
    }

    private func printPDF(_ data: Data) {
        let controller = UIPrintInteractionController.shared
        controller.printingItem = data
        controller.present(animated: true)
    }
}

struct OCRView: View {
    let l: L; let documentID: UUID
    @EnvironmentObject var store: DocumentStore
    @Environment(\.dismiss) var dismiss
    @State private var text = ""
    @State private var confidence: Float = 0
    @State private var working = false
    @State private var loaded = false
    @State private var initialText = ""
    @State private var search = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if working { ProgressView(l.s("جارٍ استخراج النص…", "Extracting text…")) }
                if confidence > 0 && confidence < 0.7 {
                    Label(l.s("ثقة الاستخراج منخفضة؛ راجع النص قبل الاعتماد عليه.",
                              "Low OCR confidence; review the text before relying on it."),
                          systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                }
                TextField(l.s("ابحث داخل النص", "Search in text"), text: $search)
                    .textFieldStyle(.roundedBorder)
                TextEditor(text: $text).font(.body)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.gray.opacity(0.3)))
                entities
                HStack(spacing: 12) {
                    Button { UIPasteboard.general.string = text } label: {
                        Label(l.s("نسخ", "Copy"), systemImage: "doc.on.doc") }
                    ShareLink(item: text) {
                        Label(l.s("مشاركة", "Share"), systemImage: "square.and.arrow.up") }
                    Button { exportTXT() } label: {
                        Label("TXT", systemImage: "doc.text") }
                    Spacer()
                    Button(l.s("حفظ النص", "Save Text")) {
                        let edited = text
                        Task { await store.saveEditedOCRText(documentID, edited)
                               dismiss() }
                    }.buttonStyle(.borderedProminent).tint(Theme.navyFixed)
                }
            }.padding(16)
            .navigationTitle(l.s("النص المستخرج", "Extracted Text"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button(l.s("إغلاق", "Close")) { dismiss() } } }
            .task { await load() }
            // Edits persist even if the user closes without tapping Save.
            .onDisappear { if loaded, text != initialText { let edited = text; Task { await store.saveEditedOCRText(documentID, edited) } } }
        }
    }
    private var entities: some View {
        VStack(alignment: .leading, spacing: 4) {
            let emails = OCRService.emails(in: text)
            let phones = OCRService.phones(in: text)
            let dates = OCRService.dates(in: text)
            if !emails.isEmpty { Text("✉️ " + emails.joined(separator: "، ")).font(.caption) }
            if !phones.isEmpty { Text("📞 " + phones.prefix(3).joined(separator: "، ")).font(.caption) }
            if !dates.isEmpty { Text("📅 " + dates.prefix(5).joined(separator: "، ")).font(.caption) }
        }
    }
    private func load() async {
        guard let doc = store.documents.first(where: { $0.id == documentID }) else { return }
        // Edited text first, then stored extraction; OCR runs only once.
        if !doc.displayedOCRText.isEmpty {
            text = doc.displayedOCRText; initialText = text; loaded = true; return
        }
        working = true
        var parts: [String] = []; var conf: Float = 0
        for image in store.pageImages(for: doc) {
            let result = await OCRService.recognize(image: image)
            parts.append(result.text); conf += result.confidence
        }
        text = parts.joined(separator: "\n")
        confidence = parts.isEmpty ? 0 : conf / Float(parts.count)
        working = false; initialText = text; loaded = true
        if !text.isEmpty { store.update(documentID) { $0.ocrText = text } }
    }
    private func exportTXT() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scanova-text.txt")
        try? text.write(to: url, atomically: true, encoding: .utf8)
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first?.windows.first?.rootViewController?.present(vc, animated: true)
    }
}
