import SwiftUI
import UniformTypeIdentifiers

struct ToolsView: View {
    let l: L
    @EnvironmentObject var subscriptions: SubscriptionService
    @State private var showPaywall = false

    private struct Tool: Identifiable {
        var id: String; var title: String; var icon: String; var tier: PlanTier
    }
    private var tools: [Tool] {
        [Tool(id: "convert", title: l.s("تحويل الملفات", "Convert Files"), icon: "arrow.triangle.2.circlepath", tier: .plus),
         Tool(id: "compress", title: l.s("ضغط ذكي", "Smart Compress"), icon: "arrow.down.right.and.arrow.up.left", tier: .plus),
         Tool(id: "merge", title: l.s("دمج PDF", "Merge PDF"), icon: "doc.on.doc", tier: .free),
         Tool(id: "split", title: l.s("تقسيم PDF", "Split PDF"), icon: "scissors", tier: .free),
         Tool(id: "compare", title: l.s("مقارنة المستندات", "Compare Documents"), icon: "rectangle.split.2x1", tier: .pro),
         Tool(id: "shield", title: l.s("الدرع الذكي", "Sensitive Shield"), icon: "shield.lefthalf.filled", tier: .pro),
         Tool(id: "invoice", title: l.s("استخراج بيانات فاتورة", "Invoice Extraction"), icon: "receipt", tier: .pro),
         Tool(id: "expenses", title: l.s("مصروفاتي", "My Expenses"), icon: "chart.pie.fill", tier: .pro),
         Tool(id: "create", title: l.s("إنشاء مستند", "Create Document"), icon: "doc.badge.plus", tier: .free),
         Tool(id: "signatures", title: l.s("توقيعاتي", "My Signatures"), icon: "signature", tier: .plus),
         Tool(id: "reminders", title: l.s("التذكيرات وانتهاء الوثائق", "Reminders & Expiry"), icon: "bell.badge", tier: .free)]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(tools) { tool in
                        if subscriptions.requires(tool.tier) {
                            NavigationLink { destination(tool.id) } label: { cell(tool) }
                                .buttonStyle(.plain)
                        } else {
                            Button { showPaywall = true } label: { cell(tool) }
                                .buttonStyle(.plain)
                        }
                    }
                }.padding(16)
            }
            .background(Theme.background)
            .navigationTitle(l.s("الأدوات", "Tools"))
            .sheet(isPresented: $showPaywall) { PaywallView(l: l) }
        }
    }
    private func cell(_ tool: Tool) -> some View {
        VStack(spacing: 10) {
            Image(systemName: tool.icon).font(.title).foregroundStyle(Theme.navy)
            Text(tool.title).font(.headline).foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            if tool.tier != .free {
                Text(tool.tier == .pro ? "PRO" : "PLUS")
                    .font(.caption2.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(tool.tier == .pro ? Theme.warning : Theme.sky)
                    .foregroundStyle(.white).clipShape(Capsule())
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 20).card()
    }
    @ViewBuilder private func destination(_ id: String) -> some View {
        switch id {
        case "convert": ConvertView(l: l)
        case "compress": CompressView(l: l)
        case "merge": MergeSplitView(l: l, merging: true)
        case "split": MergeSplitView(l: l, merging: false)
        case "compare": CompareView(l: l)
        case "shield": ShieldStudioView(l: l)
        case "invoice": InvoiceView(l: l)
        case "expenses": ExpensesView(l: l)
        case "create": CreateDocumentView(l: l)
        case "signatures": SignaturesView(l: l)
        default: RemindersView(l: l)
        }
    }
}

/// Pick one stored document.
struct DocumentPickerView: View {
    let l: L; var title: String; var onPick: (ScanDocument) -> Void
    @EnvironmentObject var store: DocumentStore
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if store.active.isEmpty {
                    EmptyStateView(icon: "folder", title: l.s("لا مستندات", "No documents"),
                                   message: l.s("امسح أو استورد مستنداً أولاً.", "Scan or import a document first."))
                } else {
                    List(store.active) { doc in
                        Button { onPick(doc); dismiss() } label: { DocumentRow(l: l, doc: doc) }
                    }
                }
            }.navigationTitle(title)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button(l.s("إلغاء", "Cancel")) { dismiss() } } }
        }
    }
}

struct ConvertView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @State private var pickDoc = false
    @State private var pickImages = false
    @State private var message: String?
    @State private var textInput = ""
    @State private var textTitle = ""
    @State private var selected: ScanDocument?
    // The share sheet is presented with `sheet(item:)` and the files
    // travel inside the item itself. The old pair (shareURLs +
    // showShare set in the same tick) let SwiftUI build the sheet
    // with the still-empty initial array, so the first JPG tap
    // showed an empty share sheet and only a later tap worked.
    @State private var sharePayload: SharePayload?

    private struct SharePayload: Identifiable {
        let id = UUID()
        let urls: [URL]
    }

    var body: some View {
        Form {
            Section(l.s("من مستند محفوظ", "From a saved document")) {
                Button { pickDoc = true } label: {
                    Label(selected?.title ?? l.s("اختر مستنداً للتحويل", "Choose a document"), systemImage: "doc") }
                if let selected {
                    Text(l.s("المستند المختار: \(selected.title)", "Selected: \(selected.title)"))
                        .font(.headline)
                    Button { convert(selected, format: .jpg) } label: {
                        Label(l.s("تحويل إلى صور JPG", "Convert to JPG images"), systemImage: "photo") }
                    Button { convert(selected, format: .png) } label: {
                        Label(l.s("تحويل إلى صور PNG", "Convert to PNG images"), systemImage: "photo.on.rectangle") }
                    Button { convert(selected, format: .text) } label: {
                        Label(l.s("تحويل إلى نص", "Convert to text"), systemImage: "doc.text") }
                } else {
                    Text(l.s("اختر مستنداً أولاً، وبعدها تظهر أزرار التحويل هنا.",
                             "Choose a document first, then the convert buttons appear here."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(l.s("صور إلى PDF", "Images to PDF")) {
                Button { pickImages = true } label: {
                    Label(l.s("اختر صوراً", "Choose images"), systemImage: "photo.on.rectangle") }
            }
            Section(l.s("نص إلى PDF", "Text to PDF")) {
                TextField(l.s("العنوان", "Title"), text: $textTitle)
                TextEditor(text: $textInput).frame(height: 120)
                Button(l.s("إنشاء PDF من النص", "Create PDF from text")) {
                    let data = PDFService.makePDF(text: textInput,
                        title: textTitle.isEmpty ? l.s("مستند نصي", "Text Document") : textTitle)
                    store.importPDF(data: data, title: textTitle.isEmpty ? l.s("مستند نصي", "Text Document") : textTitle)
                    message = l.s("تم إنشاء المستند وحفظه.", "Document created and saved.")
                }.disabled(textInput.isEmpty)
            }
            Section(l.s("Word وExcel", "Word & Excel")) {
                Label(l.s("تحويل PDF إلى Word/Excel يحتاج محركاً متخصصاً غير متاح على الجهاز حالياً، ولن نقدم تحويلاً وهمياً. استخدم استخراج النص OCR بدلاً من ذلك.",
                          "PDF to Word/Excel needs a specialized engine not available on-device yet; we won't fake it. Use OCR text extraction instead."),
                      systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(l.s("تحويل الملفات", "Convert Files"))
        .sheet(isPresented: $pickDoc) {
            DocumentPickerView(l: l, title: l.s("اختر مستنداً", "Choose Document")) { doc in
                selected = doc
            }
        }
        .sheet(isPresented: $pickImages) {
            PhotoImportView(l: l) { images in
                if !images.isEmpty {
                    store.addDocument(images: images, title: l.s("صور محولة", "Converted Images"))
                    message = l.s("تم إنشاء PDF من الصور.", "PDF created from images.")
                }
            }
        }
        .sheet(item: $sharePayload) { payload in
            ActivityView(items: payload.urls)
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil },
               set: { if !$0 { message = nil } })) { Button(l.s("حسناً", "OK")) { message = nil } }
    }
    private enum Format { case jpg, png, text }
    private func convert(_ doc: ScanDocument, format: Format) {
        guard let data = store.data(for: doc) else {
            message = l.s("تعذر قراءة المستند.", "Could not read the document."); return }
        var urls: [URL] = []
        let safeTitle = doc.title.replacingOccurrences(of: "/", with: "-")
        // Fresh folder per conversion: never hand the share sheet a
        // stale same-named file from an earlier conversion.
        let outDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scanova-convert-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(
            at: outDir, withIntermediateDirectories: true)) != nil else {
            message = l.s("تعذر تجهيز ملفات التحويل.", "Could not prepare converted files."); return }
        switch format {
        case .jpg, .png:
            for (i, image) in PDFService.pageImages(from: data).enumerated() {
                let ext = format == .jpg ? "jpg" : "png"
                let bytes = format == .jpg ? image.jpegData(compressionQuality: 0.9) : image.pngData()
                guard let bytes else { continue }
                let url = outDir.appendingPathComponent("\(safeTitle)-\(i + 1).\(ext)")
                // Only files actually written reach the share sheet.
                if (try? bytes.write(to: url, options: .atomic)) != nil { urls.append(url) }
            }
        case .text:
            var text = PDFService.extractText(from: data)
            if text.isEmpty { text = doc.ocrText }
            if !text.isEmpty {
                let url = outDir.appendingPathComponent("\(safeTitle).txt")
                if (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil {
                    urls.append(url)
                }
            }
        }
        guard !urls.isEmpty else {
            message = l.s("لا توجد نتيجة للتحويل في هذا المستند.", "Nothing to convert in this document."); return }
        // Files are fully generated above; presenting carries them
        // atomically, so JPG and PNG work on the very first tap.
        sharePayload = SharePayload(urls: urls)
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct CompressView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @State private var pickDoc = false
    @State private var level: PDFService.CompressionLevel = .medium
    @State private var result: String?
    var body: some View {
        Form {
            Section(l.s("مستوى الضغط", "Compression level")) {
                Picker("", selection: $level) {
                    Text(l.s("خفيف", "Light")).tag(PDFService.CompressionLevel.light)
                    Text(l.s("متوسط", "Medium")).tag(PDFService.CompressionLevel.medium)
                    Text(l.s("قوي", "Strong")).tag(PDFService.CompressionLevel.strong)
                }.pickerStyle(.segmented)
            }
            Button { pickDoc = true } label: {
                Label(l.s("اختر مستنداً لضغطه", "Choose a document to compress"), systemImage: "doc") }
            if let result { Text(result).foregroundStyle(Theme.success) }
        }
        .navigationTitle(l.s("ضغط ذكي", "Smart Compress"))
        .sheet(isPresented: $pickDoc) {
            DocumentPickerView(l: l, title: l.s("اختر مستنداً", "Choose Document")) { doc in
                guard let data = store.data(for: doc),
                      let outcome = PDFService.compressSmart(pdf: data, level: level) else { return }
                let before = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
                if outcome.alreadySmall {
                    // Never save a copy that is not smaller than the original.
                    result = l.s("الملف صغير أصلاً (", "Already small (") + before
                        + l.s(") — بقي كما هو دون تغيير.", ") — kept unchanged.")
                } else {
                    store.importPDF(data: outcome.data, title: doc.title + l.s(" (مضغوط)", " (Compressed)"))
                    result = l.s("الحجم قبل: ", "Before: ") + before
                        + l.s(" — بعد: ", " — After: ")
                        + ByteCountFormatter.string(fromByteCount: Int64(outcome.data.count), countStyle: .file)
                }
            }
        }
    }
}

struct MergeSplitView: View {
    let l: L; let merging: Bool
    @EnvironmentObject var store: DocumentStore
    @State private var selected: Set<UUID> = []
    @State private var message: String?
    var body: some View {
        VStack {
            List(store.active) { doc in
                HStack {
                    Image(systemName: selected.contains(doc.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(Theme.sky)
                    DocumentRow(l: l, doc: doc)
                }.onTapGesture {
                    if merging {
                        if selected.contains(doc.id) { selected.remove(doc.id) } else { selected.insert(doc.id) }
                    } else { selected = [doc.id] }
                }
            }
            PrimaryButton(title: merging ? l.s("دمج المحدد (\(selected.count))", "Merge selected (\(selected.count))")
                                         : l.s("تقسيم إلى صفحات منفصلة", "Split into separate pages"),
                          icon: merging ? "doc.on.doc" : "scissors") { run() }
                .padding(16)
                .disabled(merging ? selected.count < 2 : selected.count != 1)
        }
        .navigationTitle(merging ? l.s("دمج PDF", "Merge PDF") : l.s("تقسيم PDF", "Split PDF"))
        .alert(message ?? "", isPresented: Binding(get: { message != nil },
               set: { if !$0 { message = nil } })) { Button(l.s("حسناً", "OK")) { message = nil } }
    }
    private func run() {
        if merging {
            let datas = store.active.filter { selected.contains($0.id) }
                .compactMap { store.data(for: $0) }
            if let merged = PDFService.merge(pdfs: datas) {
                store.importPDF(data: merged, title: l.s("مستند مدمج", "Merged Document"))
                message = l.s("تم الدمج وحفظ مستند جديد.", "Merged and saved as a new document.")
            }
        } else if let id = selected.first,
                  let doc = store.documents.first(where: { $0.id == id }),
                  let data = store.data(for: doc) {
            let parts = PDFService.split(pdf: data)
            for (i, part) in parts.enumerated() {
                store.importPDF(data: part, title: "\(doc.title) — \(i + 1)")
            }
            message = l.s("تم التقسيم إلى \(parts.count) ملفات.", "Split into \(parts.count) files.")
        }
        selected = []
    }
}

struct CompareView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @State private var first: ScanDocument?
    @State private var second: ScanDocument?
    @State private var pickingFirst = false
    @State private var pickingSecond = false
    @State private var diffs: [PDFService.DiffLine] = []
    @State private var compared = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { pickingFirst = true } label: {
                Label(first?.title ?? l.s("اختر النسخة الأولى", "Choose first version"), systemImage: "doc") }
            Button { pickingSecond = true } label: {
                Label(second?.title ?? l.s("اختر النسخة الثانية", "Choose second version"), systemImage: "doc") }
            PrimaryButton(title: l.s("قارن النصوص", "Compare Texts"), icon: "rectangle.split.2x1") {
                compare()
            }.disabled(first == nil || second == nil)
            if compared {
                if diffs.isEmpty {
                    Label(l.s("لا اختلافات نصية بين النسختين.", "No text differences found."),
                          systemImage: "checkmark.circle").foregroundStyle(Theme.success)
                } else {
                    List(diffs) { diff in
                        Label(diff.text, systemImage: diff.added ? "plus.circle" : "minus.circle")
                            .foregroundStyle(diff.added ? Theme.success : Theme.danger)
                            .font(.subheadline)
                    }
                    ShareLink(item: diffs.map { ($0.added ? "+ " : "- ") + $0.text }
                        .joined(separator: "\n")) {
                        Label(l.s("تصدير تقرير المقارنة", "Export Comparison Report"),
                              systemImage: "square.and.arrow.up")
                    }
                }
            }
            Spacer()
        }.padding(16)
        .navigationTitle(l.s("مقارنة المستندات", "Compare Documents"))
        .sheet(isPresented: $pickingFirst) {
            DocumentPickerView(l: l, title: l.s("النسخة الأولى", "First Version")) { first = $0 } }
        .sheet(isPresented: $pickingSecond) {
            DocumentPickerView(l: l, title: l.s("النسخة الثانية", "Second Version")) { second = $0 } }
    }
    private func compare() {
        guard let first, let second,
              let a = store.data(for: first), let b = store.data(for: second) else { return }
        let textA = first.ocrText.isEmpty ? PDFService.extractText(from: a) : first.ocrText
        let textB = second.ocrText.isEmpty ? PDFService.extractText(from: b) : second.ocrText
        diffs = PDFService.compareText(textA, textB)
        compared = true
    }
}

struct ShieldView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @State private var pickDoc = false
    @State private var doc: ScanDocument?
    @State private var findings: [SensitiveFinding] = []
    @State private var located: [String: [PDFService.LocatedRect]] = [:]
    @State private var edit = ShieldEditState()
    @State private var pages: [UIImage] = []
    @State private var pageIndex = 0
    @State private var showOriginal = false
    @State private var manualMode = false
    @State private var dragStart: CGPoint?
    @State private var dragRect: CGRect?
    @State private var mode = 0 // 0 permanent, 1 visual mask only, 2 selective
    @State private var message: String?
    @State private var working = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { pickDoc = true } label: {
                Label(doc?.title ?? l.s("اختر مستنداً للفحص", "Choose a document to scan"),
                      systemImage: "shield.lefthalf.filled") }
            if let doc, let original = originalOf(doc) {
                Button {
                    self.doc = original; findings = []; located = [:]
                    edit = ShieldEditState(); pageIndex = 0; showOriginal = true
                    Task { await scan(original) }
                } label: {
                    Label(l.s("إظهار البيانات الأصلية", "Show original data"), systemImage: "eye.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(Theme.success)
                .font(.subheadline.bold())
                Text(l.s("هذه نسخة محجوبة دائماً ولا يمكن فك حجبها؛ الزر يفتح الأصلي المحفوظ بالتطبيق.",
                         "This copy is permanently redacted and cannot be un-redacted; the button opens the original kept in the app."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if working { HStack { ProgressView(); Text(l.s("جارٍ الفحص وتحديد المواضع…", "Scanning and locating…")) } }
            if !pages.isEmpty { preview }
            if doc != nil && !findings.isEmpty {
                Picker("", selection: $mode) {
                    Text(l.s("حجب دائم", "Permanent")).tag(0)
                    Text(l.s("معاينة فقط — لا يحمي", "Preview only — not protection")).tag(1)
                    Text(l.s("اختر بنفسك", "Choose yourself")).tag(2)
                }.pickerStyle(.segmented)
                if mode == 1 {
                    Text(l.s("تنبيه: الإخفاء البصري للمعاينة فقط وليس حماية دائمة، ولن يُحفظ كنسخة آمنة.",
                             "Warning: visual mask is preview only, not permanent protection, and will not be saved as a safe copy."))
                        .font(.caption).foregroundStyle(Theme.warning)
                }
                HStack(spacing: 14) {
                    Button(l.s("تحديد الكل", "Select all")) { edit.selectAll(findings.map(\.id)) }
                    Button(l.s("مسح الكل", "Clear all")) { edit.clearAll() }
                    Button(l.s("تراجع", "Undo")) { edit.undo() }.disabled(!edit.canUndo)
                    Button(l.s("إعادة", "Redo")) { edit.redo() }.disabled(!edit.canRedo)
                }.font(.caption)
                HStack(spacing: 8) {
                    Button {
                        showOriginal = false
                    } label: {
                        Label(l.s("عرض المحجوب", "Show redacted"), systemImage: "eye.slash.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(showOriginal ? Color.gray : Theme.sky)
                    Button {
                        showOriginal = true
                    } label: {
                        Label(l.s("عرض الأصلي", "Show original"), systemImage: "eye.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(showOriginal ? Theme.sky : Color.gray)
                }.font(.subheadline.bold())
                Button {
                    manualMode.toggle()
                    if manualMode { showOriginal = false }
                } label: {
                    Label(manualMode
                          ? l.s("إنهاء الحجب اليدوي", "Finish manual redaction")
                          : l.s("حجب يدوي: أضغط هنا ثم اسحب بإصبعك فوق القيمة", "Manual redaction: tap here, then drag over the value"),
                          systemImage: "hand.draw.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(manualMode ? Theme.warning : Theme.sky)
                .font(.subheadline.bold())
                if manualMode {
                    Text(l.s("الحجب اليدوي يعمل الآن: اسحب بإصبعك فوق القيمة في الصورة أعلاه، وسيظهر مربع أسود فوقها. اضغط «إنهاء الحجب اليدوي» إذا خلصت.",
                             "Manual redaction is on: drag your finger over the value in the preview above and a black box will cover it. Tap “Finish manual redaction” when done."))
                        .font(.caption).foregroundStyle(Theme.warning)
                }
                if pages.count > 1 {
                    Stepper(l.s("صفحة \(pageIndex + 1) من \(pages.count)", "Page \(pageIndex + 1) of \(pages.count)"),
                            value: $pageIndex, in: 0...(pages.count - 1)).font(.caption)
                }
            }
            if doc != nil && findings.isEmpty && !working {
                Label(l.s("لم يُعثر على معلومات حساسة. راجع المستند بنفسك أيضاً.",
                          "No sensitive data found. Review the document yourself too."),
                      systemImage: "checkmark.shield").foregroundStyle(Theme.success)
            }
            List(findings) { finding in
                HStack {
                    Image(systemName: edit.chosen.contains(finding.id) ? "checkmark.square.fill" : "square")
                        .foregroundStyle(Theme.sky)
                    VStack(alignment: .leading) {
                        Text(finding.kind.title(l)).font(.caption).foregroundStyle(.secondary)
                        Text(finding.text).font(.body.monospaced())
                    }
                } .onTapGesture {
                    edit.toggleGroup(SensitiveShield.groupedFindingIDs(
                        for: finding, findings: findings, located: located))
                }
            }
            PrimaryButton(title: l.s("حجب المحدد وحفظ نسخة آمنة", "Redact selected & save safe copy"),
                          icon: "eye.slash.fill") { redact() }
                .disabled((edit.chosen.isEmpty && edit.manual.isEmpty) || working || mode == 1)
        }.padding(16)
        .navigationTitle(l.s("الدرع الذكي", "Sensitive Shield"))
        .sheet(isPresented: $pickDoc) {
            DocumentPickerView(l: l, title: l.s("اختر مستنداً", "Choose Document")) { picked in
                doc = picked; findings = []; located = [:]; edit = ShieldEditState(); pageIndex = 0
                showOriginal = false; manualMode = false
                Task { await scan(picked) }
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil },
               set: { if !$0 { message = nil } })) { Button(l.s("حسناً", "OK")) { message = nil } }
    }
    private var preview: some View {
        GeometryReader { geo in
            let img = pages[min(pageIndex, pages.count - 1)]
            let scale = min(geo.size.width / img.size.width, geo.size.height / img.size.height)
            let w = img.size.width * scale, h = img.size.height * scale
            let ox = (geo.size.width - w) / 2, oy = (geo.size.height - h) / 2
            ZStack(alignment: .topLeading) {
                Image(uiImage: img).resizable().frame(width: w, height: h).offset(x: ox, y: oy)
                if !showOriginal {
                    ForEach(Array(activeRects.enumerated()), id: \.offset) { _, r in
                        let pr = SensitiveShield.aspectFitRect(normalized: r, imageSize: img.size, container: geo.size)
                        Rectangle().fill(Color.black)
                            .frame(width: pr.width, height: pr.height)
                            .offset(x: pr.minX, y: pr.minY)
                    }
                    if let d = dragRect {
                        Rectangle().fill(Color.black.opacity(0.7))
                            .frame(width: d.width * w, height: d.height * h)
                            .offset(x: ox + d.minX * w, y: oy + d.minY * h)
                    }
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .gesture(manualMode ? DragGesture(minimumDistance: 4)
                .onChanged { v in
                    let p = CGPoint(x: (v.location.x - ox) / w, y: (v.location.y - oy) / h)
                    if dragStart == nil { dragStart = p }
                    if let s = dragStart {
                        dragRect = CGRect(x: min(s.x, p.x), y: min(s.y, p.y),
                                          width: abs(p.x - s.x), height: abs(p.y - s.y))
                            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                    }
                }
                .onEnded { _ in
                    if let d = dragRect, d.width > 0.01, d.height > 0.005 {
                        // Snap to at least one text line high and pad,
                        // so a finger drag cannot leave glyph edges.
                        let snapped = SensitiveShield.padded(CGRect(
                            x: d.minX, y: d.midY - max(d.height, 0.028) / 2,
                            width: d.width, height: max(d.height, 0.028)))
                        edit.addManual(.init(pageIndex: pageIndex, rect: snapped))
                    }
                    dragStart = nil; dragRect = nil
                } : nil)
        }.frame(height: 300)
    }
    private var activeRects: [CGRect] {
        var rects: [CGRect] = []
        for f in findings where edit.chosen.contains(f.id) {
            rects += (located[f.text] ?? []).filter { $0.pageIndex == pageIndex }.map { SensitiveShield.expandedForCoverage($0.rect, value: f.text) }
        }
        rects += edit.manual.filter { $0.pageIndex == pageIndex }.map(\.rect)
        return rects
    }
    private func originalOf(_ doc: ScanDocument) -> ScanDocument? {
        guard let id = SensitiveShield.originalID(fromNotes: doc.notes) else { return nil }
        return store.documents.first { $0.id == id && !$0.isTrashed }
    }
    private func scan(_ picked: ScanDocument) async {
        working = true; defer { working = false }
        var text = picked.ocrText
        if let data = store.data(for: picked) {
            pages = PDFService.pageImages(from: data, maxDimension: 1400)
            let layer = PDFService.extractText(from: data)
            let ocr = await PDFService.ocrText(of: data)
            text = [text, layer, ocr].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: "\n")
            findings = SensitiveShield.dedupedFindings(SensitiveShield.detect(in: text))
            let result = await PDFService.locate(findings: findings, in: data)
            located = result.located
            // Only pre-select values actually located on a page; unlocated
            // findings stay visible for manual review, never auto-claimed safe.
            edit.chosen = Set(findings.map(\.id))
            if !result.missing.isEmpty {
                message = l.s("بعض القيم لم يُحدد موضعها بدقة. لن تُحفظ نسخة حتى تحجبها يدوياً أو تلغي تحديدها بنفسك.",
                              "Some values could not be located precisely. No copy will be saved until you redact them manually or deselect them yourself.")
            }
        } else {
            findings = SensitiveShield.dedupedFindings(SensitiveShield.detect(in: text))
            edit.chosen = Set(findings.map(\.id))
        }
    }
    private func redact() {
        guard let doc, let data = store.data(for: doc), !working, mode != 1 else { return }
        let selected = findings.filter { edit.chosen.contains($0.id) }
        let values = Array(Set(selected.map(\.text)))
        working = true
        Task {
            defer { working = false }
            var rects: [PDFService.LocatedRect] = []
            for value in values {
                guard let hits = located[value], !hits.isEmpty else {
                    message = l.s("قيمة محددة بلا موضع دقيق، فلم تُحفظ نسخة حتى لا تبقى مكشوفة.",
                                  "A selected value has no precise location, so no copy was saved rather than leave it exposed.")
                    return
                }
                rects += hits.map { .init(pageIndex: $0.pageIndex,
                    rect: SensitiveShield.expandedForCoverage($0.rect, value: value)) }
            }
            rects += edit.manual
            // Repair loop: any selected value OCR can still read gets
            // its box added/expanded and the copy re-rendered and
            // re-verified, instead of rejecting the save outright.
            guard let out = await PDFService.redactWithRepair(
                pdf: data, values: values, rects: rects) else {
                message = l.s("فشل التحقق من النسخة المحجوبة، فلم تُحفظ.", "Verification of the redacted copy failed, so it was not saved.")
                return
            }
            let copy = store.importPDF(data: out, title: doc.title + l.s(" (محجوب)", " (Redacted)"))
            store.update(copy.id) {
                $0.notes = SensitiveShield.originalMarker(doc.id)
            }
            self.doc = store.documents.first { $0.id == copy.id } ?? copy
            message = l.s("حُفظت نسخة آمنة منفصلة والأصلي لم يتغير. صفحات مصورة دون طبقة نص، وتم التحقق أن القيم غير قابلة للاستخراج.",
                          "Separate safe copy saved; original unchanged. Image-only pages, verified values are not extractable.")
        }
    }
}

struct InvoiceView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @State private var pickDoc = false
    @State private var data: InvoiceData?
    @State private var docTitle = ""
    @State private var docID: UUID?
    @State private var loading = false
    @State private var saved = false
    @State private var saveFailed = false
    @State private var shareItems: [Any]?
    /// Optional Gemini extraction: OFF until the customer turns it on.
    /// Page images then go to the owner's server + Google Gemini;
    /// any failure falls back to on-device extraction.
    @AppStorage("geminiInvoiceEnabled") private var geminiEnabled = false
    @State private var extractionNote: String?
    private func warningText(_ w: String) -> String {
        let parts = w.components(separatedBy: "||")
        if parts.count == 2 { return l.ar ? parts[0] : parts[1] }
        return w
    }
    var body: some View {
        Form {
            Button { pickDoc = true } label: {
                Label(docTitle.isEmpty
                      ? l.s("اختر مستند فاتورة", "Choose an invoice document")
                      : l.s("الفاتورة المختارة: \(docTitle)", "Chosen invoice: \(docTitle)"),
                      systemImage: docTitle.isEmpty ? "receipt" : "checkmark.circle.fill") }
            Section {
                Toggle(l.s("استخراج ذكي عبر Gemini (اختياري)",
                           "Smart extraction via Gemini (optional)"),
                       isOn: $geminiEnabled)
                Text(l.s("عند التفعيل تُرسل صور صفحات الفاتورة إلى خادمنا ثم إلى Google Gemini لقراءتها بدقة أعلى. بدون تفعيل يبقى الاستخراج على جهازك فقط. إذا تعذّر الاتصال أو انتهت الحصة المجانية، يستخرج التطبيق على الجهاز تلقائياً.",
                         "When on, invoice page images are sent to our server and then to Google Gemini for higher-accuracy reading. When off, extraction stays on your device only. If the connection fails or the free quota ends, the app extracts on-device automatically."))
                    .font(.footnote).foregroundStyle(.secondary)
                if let extractionNote {
                    Label(extractionNote, systemImage: "info.circle.fill")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if loading {
                HStack { ProgressView(); Text(l.s("جارٍ قراءة الملف…", "Reading file…")) }
            }
            if let data {
                if saved {
                    Section {
                        Label(l.s("بيانات الفاتورة محفوظة مع المستند — تلقاها بالبحث برقمها أو مبلغها",
                                  "Invoice data saved with the document — find it by searching its number or amount"),
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).bold()
                    }
                }
                if !data.summary.isEmpty {
                    Section(l.s("بيانات الفاتورة — راجعها قبل الاعتماد",
                                "Invoice data — review before relying")) {
                        ForEach(data.summary) { field in
                            row(fieldLabel(field), fieldValue(field))
                        }
                    }
                }
                if let warnings = data.warnings, !warnings.isEmpty {
                    Section(l.s("تحتاج مراجعة", "Needs Review")) {
                        if let c = data.confidence {
                            row(l.s("ثقة الاستخراج", "Extraction confidence"),
                                "\(Int((c * 100).rounded()))٪")
                        }
                        ForEach(warnings, id: \.self) { w in
                            // One language only: warnings carry
                            // "arabic||english"; show the app language.
                            Label(warningText(w), systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange).font(.subheadline)
                        }
                    }
                }
                if !data.itemRows.isEmpty {
                    Section(l.s("بنود الفاتورة", "Invoice items")) {
                        ForEach(data.itemRows) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).bold()
                                Text(itemDetail(item)).font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                // Everything in the file, page by page, each value with
                // its own name — nothing mixed between pages.
                ForEach(data.sections) { section in
                    Section(pageTitle(section)) {
                        ForEach(section.fields) { field in
                            row(fieldLabel(field), fieldValue(field))
                        }
                        ForEach(Array(section.lines.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.subheadline)
                        }
                        if section.fields.isEmpty && section.lines.isEmpty {
                            Text(l.s("لا نص في هذه الصفحة", "No text on this page"))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if data.sections.isEmpty {
                    Section {
                        Text(l.s("لم يُعثر على نص في هذا الملف", "No text found in this file"))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(l.s("استخراج بيانات فاتورة", "Invoice Extraction"))
        .safeAreaInset(edge: .bottom) {
            if data != nil {
              HStack(spacing: 10) {
                Button {
                    guard let data, let docID else { return }
                    if store.saveInvoice(data, for: docID) {
                        saved = true; saveFailed = false
                    } else { saveFailed = true }
                } label: {
                    Label(saved ? l.s("محفوظة ✓ — حفظ مرة أخرى", "Saved ✓ — save again")
                                : l.s("حفظ بيانات الفاتورة", "Save Invoice Data"),
                          systemImage: saved ? "checkmark.circle.fill" : "square.and.arrow.down.fill")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    guard let data, let docID,
                          let doc = store.documents.first(where: { $0.id == docID })
                    else { return }
                    shareItems = [invoiceShareText(data), store.fileURL(doc.fileName)]
                } label: {
                    Label(l.s("مشاركة", "Share"), systemImage: "square.and.arrow.up")
                        .font(.headline).padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
              }
                .padding(.horizontal).padding(.vertical, 8)
                .background(.bar)
            }
        }
        .sheet(isPresented: Binding(get: { shareItems != nil },
                                     set: { if !$0 { shareItems = nil } })) {
            if let shareItems { ActivityView(items: shareItems) }
        }
        .alert(l.s("لم تُحفظ البيانات", "Data was not saved"), isPresented: $saveFailed) {
            Button(l.s("حسناً", "OK"), role: .cancel) {}
        } message: {
            Text(l.s("حاول مرة أخرى.", "Please try again."))
        }
        .sheet(isPresented: $pickDoc) {
            DocumentPickerView(l: l, title: l.s("اختر فاتورة", "Choose Invoice")) { doc in
                docTitle = doc.title
                docID = doc.id
                // Saved fields come back exactly as saved.
                if let savedInvoice = doc.savedInvoice {
                    data = savedInvoice; saved = true; loading = false
                    return
                }
                saved = false
                loading = true
                Task {
                    // Real page boundaries first; OCR only when the PDF
                    // has no text layer (scanned invoice).
                    var text = ""
                    if let raw = store.data(for: doc) {
                        let pages = PDFService.pageTexts(from: raw)
                        if pages.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                            text = pages.joined(separator: "\u{000C}")
                        } else {
                            text = await PDFService.ocrPageTexts(of: raw, groupedRows: true)
                                .joined(separator: "\u{000C}")
                        }
                    }
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        text = doc.ocrText
                    }
                    // Gemini only with the customer's explicit opt-in;
                    // nil (offline/quota/not configured) = on-device.
                    if geminiEnabled, let raw = store.data(for: doc),
                       let smart = await GeminiInvoiceService.extract(pdfData: raw) {
                        data = smart
                        extractionNote = l.s("تم الاستخراج عبر Gemini — راجع البيانات قبل الاعتماد.",
                                             "Extracted via Gemini — review before relying.")
                    } else {
                        data = InvoiceExtractor.extract(from: text)
                        extractionNote = geminiEnabled
                            ? l.s("تعذّر استخراج Gemini، فتم الاستخراج على الجهاز.",
                                  "Gemini extraction unavailable, so it was extracted on-device.")
                            : l.s("تم الاستخراج على الجهاز.", "Extracted on-device.")
                    }
                    loading = false
                }
            }
        }
    }
    /// Professional plain-text summary shared with the PDF itself.
    private func invoiceShareText(_ data: InvoiceData) -> String {
        var lines = [l.s("بيانات فاتورة", "Invoice Details"), ""]
        for field in data.summary {
            lines.append("\(fieldLabel(field)): \(fieldValue(field))")
        }
        if !data.itemRows.isEmpty {
            lines += ["", l.s("البنود:", "Items:")]
            for item in data.itemRows {
                lines.append("- \(item.name) — \(itemDetail(item))")
            }
        }
        lines += ["", l.s("أُرسلت من تطبيق PAXDOC", "Sent from PAXDOC")]
        return lines.joined(separator: "\n")
    }
    private func pageTitle(_ section: InvoicePageSection) -> String {
        var title = l.s("صفحة \(section.pageNumber)", "Page \(section.pageNumber)")
        if let t = section.title, !t.isEmpty { title += " — \(t)" }
        if data?.invoicePages.contains(section.pageNumber) == true,
           (data?.sections.count ?? 0) > 1 {
            title += l.s(" (الفاتورة)", " (invoice)")
        }
        return title
    }
    private func itemDetail(_ item: InvoiceItem) -> String {
        var parts: [String] = []
        if let q = item.quantity { parts.append(l.s("الكمية: \(q)", "Qty: \(q)")) }
        if let p = item.unitPrice { parts.append(l.s("سعر الوحدة: \(p)", "Unit price: \(p)")) }
        if let a = item.amount { parts.append(l.s("المبلغ: \(a)", "Amount: \(a)")) }
        return parts.isEmpty ? item.raw : parts.joined(separator: " • ")
    }
    /// Display value: document-type keys localise, never raw
    /// ("salesInvoice" in an Arabic UI was a reported defect).
    private func fieldValue(_ field: InvoiceField) -> String {
        if field.key == "documentType" {
            return InvoiceTaxonomy.localizedName(field.value, arabic: l.ar)
        }
        return field.value
    }
    /// Canonical Arabic/English name for recognised fields; the file's
    /// own label for everything else.
    private func fieldLabel(_ field: InvoiceField) -> String {
        switch field.key {
        case "seller": return l.s("البائع / المتجر", "Seller / Store")
        case "vatNumber": return l.s("الرقم الضريبي", "VAT Number")
        case "crNumber": return l.s("السجل التجاري", "Commercial Registration")
        case "client": return l.s("العميل", "Client")
        case "clientVat": return l.s("الرقم الضريبي للعميل", "Client VAT")
        case "invoiceNumber": return l.s("رقم الفاتورة", "Invoice No.")
        case "date": return l.s("تاريخ الفاتورة", "Invoice Date")
        case "dueDate": return l.s("تاريخ الاستحقاق", "Due Date")
        case "subtotal": return l.s("المجموع قبل الضريبة", "Subtotal")
        case "discount": return l.s("الخصم", "Discount")
        case "taxRate": return l.s("نسبة الضريبة", "Tax Rate")
        case "tax": return l.s("الضريبة", "Tax")
        case "total": return l.s("الإجمالي", "Total")
        case "paid": return l.s("المدفوع", "Paid")
        case "remaining": return l.s("المتبقي", "Remaining")
        case "currency": return l.s("العملة", "Currency")
        case "paymentMethod": return l.s("طريقة الدفع", "Payment Method")
        case "bank": return l.s("البنك", "Bank")
        case "iban": return l.s("الآيبان", "IBAN")
        case "account": return l.s("رقم الحساب", "Account")
        case "phone": return l.s("الجوال", "Phone")
        case "email": return l.s("البريد الإلكتروني", "Email")
        case "address": return l.s("العنوان", "Address")
        case "city": return l.s("المدينة", "City")
        case "name": return l.s("الاسم", "Name")
        case "idNumber": return l.s("رقم الهوية", "ID Number")
        case "passport": return l.s("رقم الجواز", "Passport")
        case "contractNumber": return l.s("رقم العقد", "Contract No.")
        case "fileNumber": return l.s("رقم الملف", "File No.")
        case "patientId": return l.s("رقم المريض", "Patient ID")
        case "notes": return l.s("ملاحظات", "Notes")
        case "signature": return l.s("التوقيع", "Signature")
        case "taxableAmount": return l.s("المبلغ الخاضع للضريبة", "Taxable Amount")
        case "transactionNumber": return l.s("رقم العملية", "Transaction No.")
        case "swift": return l.s("السويفت", "SWIFT")
        case "shipping": return l.s("الشحن", "Shipping")
        case "deliveryFee": return l.s("رسوم التوصيل", "Delivery Fee")
        case "serviceCharge": return l.s("رسوم الخدمة", "Service Charge")
        case "gst": return l.s("ضريبة السلع والخدمات", "GST")
        case "salesTax": return l.s("ضريبة المبيعات", "Sales Tax")
        case "exciseTax": return l.s("الضريبة الانتقائية", "Excise Tax")
        case "customsDuty": return l.s("الرسوم الجمركية", "Customs Duty")
        case "withholdingTax": return l.s("ضريبة الاستقطاع", "Withholding Tax")
        case "poNumber": return l.s("رقم أمر الشراء", "Purchase Order")
        case "orderNumber": return l.s("رقم الطلب", "Order No.")
        case "supplyDate": return l.s("تاريخ التوريد", "Supply Date")
        case "paymentTerms": return l.s("شروط الدفع", "Payment Terms")
        case "amountInWords": return l.s("المبلغ بالحروف", "Amount in Words")
        case "uuid": return l.s("المعرف الفريد", "UUID")
        case "reference": return l.s("الرقم المرجعي", "Reference")
        case "deposit": return l.s("العربون / التأمين", "Deposit")
        case "advance": return l.s("الدفعة المقدمة", "Advance Payment")
        case "warranty": return l.s("الضمان", "Warranty")
        case "returnPolicy": return l.s("سياسة الاسترجاع والاستبدال", "Return Policy")
        case "terms": return l.s("الشروط والأحكام", "Terms & Conditions")
        case "postalCode": return l.s("الرمز البريدي", "Postal Code")
        case "nationalAddress": return l.s("العنوان الوطني", "National Address")
        case "beneficiary": return l.s("المستفيد", "Beneficiary")
        case "exchangeRate": return l.s("سعر الصرف", "Exchange Rate")
        case "lateFee": return l.s("غرامة التأخير", "Late Fee")
        case "discountRate": return l.s("نسبة الخصم", "Discount Rate")
        case "exemptAmount": return l.s("المبلغ المعفى", "Exempt Amount")
        case "zeroRatedAmount": return l.s("الخاضع لنسبة الصفر", "Zero-Rated Amount")
        case "stampDuty": return l.s("رسم الدمغة", "Stamp Duty")
        case "municipalTax": return l.s("الرسوم البلدية", "Municipal Fees")
        case "tourismFee": return l.s("رسوم السياحة", "Tourism Fee")
        case "zakat": return l.s("الزكاة", "Zakat")
        case "tip": return l.s("الإكرامية", "Tip")
        case "rounding": return l.s("فرق التقريب", "Rounding")
        case "cash": return l.s("النقدي", "Cash")
        case "change": return l.s("الباقي", "Change")
        case "installment": return l.s("القسط", "Installment")
        case "interest": return l.s("الفائدة", "Interest")
        case "branch": return l.s("الفرع", "Branch")
        case "documentType": return l.s("نوع المستند", "Document Type")
        case "issueTime": return l.s("وقت الإصدار", "Issue Time")
        case "quotationNumber": return l.s("رقم عرض السعر", "Quotation No.")
        case "deliveryNote": return l.s("إشعار التسليم", "Delivery Note")
        case "receiptNumber": return l.s("رقم الإيصال", "Receipt No.")
        case "voucherNumber": return l.s("رقم القسيمة", "Voucher No.")
        case "cardLast4": return l.s("البطاقة تنتهي بـ", "Card Ending")
        case "sellerAddress": return l.s("عنوان البائع", "Seller Address")
        case "clientAddress": return l.s("عنوان العميل", "Client Address")
        case "shippingAddress": return l.s("عنوان الشحن", "Shipping Address")
        case "clientPhone": return l.s("جوال العميل", "Client Phone")
        case "clientEmail": return l.s("بريد العميل", "Client Email")
        case "clientCr": return l.s("سجل العميل التجاري", "Client CR")
        case "district": return l.s("الحي", "District")
        case "street": return l.s("الشارع", "Street")
        case "buildingNumber": return l.s("رقم المبنى", "Building No.")
        case "additionalNumber": return l.s("الرقم الإضافي", "Additional No.")
        case "unitNumber": return l.s("رقم الوحدة", "Unit No.")
        case "country": return l.s("الدولة", "Country")
        case "region": return l.s("المنطقة", "Region")
        case "preparedBy": return l.s("أعدها", "Prepared By")
        case "approvedBy": return l.s("المعتمد", "Approved By")
        case "salesperson": return l.s("مندوب المبيعات", "Salesperson")
        case "cashier": return l.s("الكاشير", "Cashier")
        case "terminal": return l.s("نقطة البيع", "Terminal")
        case "tableNumber": return l.s("رقم الطاولة", "Table")
        case "guests": return l.s("عدد الضيوف", "Guests")
        case "roomNumber": return l.s("رقم الغرفة", "Room")
        case "checkIn": return l.s("الوصول", "Check-In")
        case "checkOut": return l.s("المغادرة", "Check-Out")
        case "bookingNumber": return l.s("رقم الحجز", "Booking No.")
        case "flightNumber": return l.s("رقم الرحلة", "Flight")
        case "seat": return l.s("المقعد", "Seat")
        case "policyNumber": return l.s("رقم الوثيقة", "Policy No.")
        case "claimNumber": return l.s("رقم المطالبة", "Claim No.")
        case "deductible": return l.s("مبلغ التحمل", "Deductible")
        case "copay": return l.s("حصة المريض", "Co-pay")
        case "doctor": return l.s("الطبيب", "Doctor")
        case "diagnosis": return l.s("التشخيص", "Diagnosis")
        case "meterNumber": return l.s("رقم العداد", "Meter No.")
        case "previousReading": return l.s("القراءة السابقة", "Previous Reading")
        case "currentReading": return l.s("القراءة الحالية", "Current Reading")
        case "consumption": return l.s("الاستهلاك", "Consumption")
        case "tariff": return l.s("التعريفة", "Tariff")
        case "subscription": return l.s("الاشتراك", "Subscription")
        case "billingPeriod": return l.s("فترة الفوترة", "Billing Period")
        case "weight": return l.s("الوزن", "Weight")
        case "hsCode": return l.s("الرمز الجمركي", "HS Code")
        case "countryOfOrigin": return l.s("بلد المنشأ", "Country of Origin")
        case "serialNumber": return l.s("الرقم التسلسلي", "Serial No.")
        case "imei": return "IMEI"
        case "plateNumber": return l.s("رقم اللوحة", "Plate No.")
        case "chassisNumber": return l.s("رقم الهيكل", "Chassis No.")
        case "odometer": return l.s("قراءة العداد", "Odometer")
        case "rent": return l.s("الإيجار", "Rent")
        case "assetValue": return l.s("قيمة الأصل", "Asset Value")
        case "depreciation": return l.s("الإهلاك", "Depreciation")
        case "quantityTotal": return l.s("إجمالي الكمية", "Total Quantity")
        case "itemsCount": return l.s("عدد الأصناف", "Items Count")
        case "hst": return "HST"
        case "pst": return "PST"
        case "qst": return "QST"
        default: return field.label
        }
    }
    private func row(_ label: String, _ value: String?) -> some View {
        HStack(alignment: .top) { Text(label).foregroundStyle(.secondary); Spacer()
            Text(value ?? "—").bold().multilineTextAlignment(.trailing) }
    }
}

struct CreateDocumentView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @Environment(\.dismiss) var dismiss
    @State private var template = 0
    @State private var title = ""
    @State private var body_ = ""
    private var templates: [(String, String)] {
        [(l.s("صفحة بيضاء", "Blank Page"), ""),
         (l.s("خطاب رسمي", "Formal Letter"),
          l.s("بسم الله الرحمن الرحيم\n\nالسادة المحترمين،\n\nتحية طيبة وبعد،\n\n\n\nوتفضلوا بقبول فائق الاحترام،\nالاسم:\nالتاريخ:",
              "Dear Sir/Madam,\n\n\n\nKind regards,\nName:\nDate:")),
         (l.s("قائمة", "List"), "• \n• \n• "),
         (l.s("ملاحظات اجتماع", "Meeting Notes"),
          l.s("التاريخ:\nالحضور:\nالنقاط:\nالقرارات:", "Date:\nAttendees:\nPoints:\nDecisions:"))]
    }
    var body: some View {
        Form {
            Picker(l.s("القالب", "Template"), selection: $template) {
                ForEach(Array(templates.enumerated()), id: \.offset) { i, t in
                    Text(t.0).tag(i)
                }
            }.onChange(of: template) { _, i in body_ = templates[i].1 }
            TextField(l.s("العنوان", "Title"), text: $title)
            TextEditor(text: $body_).frame(height: 260)
            Button(l.s("إنشاء وحفظ PDF", "Create & Save PDF")) {
                let name = title.isEmpty ? templates[template].0 : title
                let data = PDFService.makePDF(text: body_, title: name)
                store.importPDF(data: data, title: name)
                dismiss()
            }.disabled(body_.isEmpty && template != 0)
        }
        .navigationTitle(l.s("إنشاء مستند", "Create Document"))
        .onAppear { body_ = templates[0].1 }
    }
}

struct SignaturesView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @State private var showPad = false
    var body: some View {
        Group {
            if store.signatures.isEmpty {
                EmptyStateView(icon: "signature", title: l.s("لا توقيعات بعد", "No signatures yet"),
                               message: l.s("أنشئ توقيعك الأول بإصبعك.", "Create your first signature with your finger."))
            } else {
                List(store.signatures) { item in
                    HStack {
                        if let image = store.signatureImage(item) {
                            Image(uiImage: image).resizable().scaledToFit()
                                .frame(width: 130, height: 52).background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        Text(item.name)
                    }.swipeActions {
                        Button(role: .destructive) { store.deleteSignature(item.id) } label: {
                            Label(l.s("حذف", "Delete"), systemImage: "trash") }
                    }
                }
            }
        }
        .navigationTitle(l.s("توقيعاتي", "My Signatures"))
        .toolbar { ToolbarItem(placement: .topBarTrailing) {
            Button { showPad = true } label: { Image(systemName: "plus") } } }
        .sheet(isPresented: $showPad) {
            SignaturePadView(l: l) { store.addSignature(name: l.s("توقيعي", "My Signature"), image: $0) }
        }
    }
}

struct RemindersView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @Environment(\.dismiss) var dismiss
    @State private var title = ""
    @State private var date = Date().addingTimeInterval(86400)
    @State private var repeats = false
    @State private var linkedDoc: ScanDocument?
    @State private var pickDoc = false
    @State private var savedMessage: String?
    var body: some View {
        NavigationStack {
            Form {
                Section(l.s("تذكير جديد", "New Reminder")) {
                    TextField(l.s("العنوان", "Title"), text: $title)
                    DatePicker(l.s("الوقت", "Time"), selection: $date)
                    Toggle(l.s("تكرار شهري", "Repeat monthly"), isOn: $repeats)
                    Button { pickDoc = true } label: {
                        Label(linkedDoc.map {
                                l.s("المستند المختار: \($0.title)", "Chosen document: \($0.title)")
                              } ?? l.s("ربط بمستند (اختياري)", "Link a document (optional)"),
                              systemImage: linkedDoc == nil ? "link" : "checkmark.circle.fill") }
                    if linkedDoc != nil {
                        Button(role: .destructive) { linkedDoc = nil } label: {
                            Label(l.s("إلغاء ربط المستند", "Unlink document"),
                                  systemImage: "xmark.circle") }
                    }
                    Button {
                        // Save always works: an empty title falls back to
                        // the linked document's name (the old disabled
                        // grey button read as "no save button" to users).
                        let name = title.trimmingCharacters(in: .whitespaces)
                        let reminder = ReminderItem(
                            title: name.isEmpty ? (linkedDoc?.title
                                ?? l.s("تذكير", "Reminder")) : name,
                            fireDate: date, documentID: linkedDoc?.id,
                            repeats: repeats)
                        store.addReminder(reminder)
                        Task {
                            let ok = await NotificationService.schedule(reminder)
                            savedMessage = ok
                                ? l.s("تم حفظ التذكير ✓ سيصلك تنبيه في الوقت المحدد.",
                                      "Reminder saved ✓ You will be notified at the set time.")
                                : l.s("تم حفظ التذكير ✓ لكن الإشعارات غير مفعّلة للتطبيق، فعّلها من إعدادات آيفون حتى يصلك التنبيه.",
                                      "Reminder saved ✓ but notifications are off for the app; enable them in iPhone Settings to be notified.")
                        }
                        title = ""
                    } label: {
                        Label(l.s("حفظ التذكير", "Save Reminder"),
                              systemImage: "bell.badge.fill").bold()
                    }
                    if let savedMessage {
                        Label(savedMessage, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).font(.subheadline)
                    }
                }
                Section(l.s("تذكيراتي", "My Reminders")) {
                    if store.reminders.isEmpty {
                        Text(l.s("لا تذكيرات", "No reminders")).foregroundStyle(.secondary)
                    }
                    ForEach(store.reminders.sorted { $0.fireDate < $1.fireDate }) { reminder in
                        VStack(alignment: .leading) {
                            Text(reminder.title).bold()
                            Text(reminder.fireDate.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                            if let docID = reminder.documentID,
                               let doc = store.documents.first(where: { $0.id == docID }) {
                                Label(doc.title, systemImage: "doc.fill")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }.swipeActions {
                            Button(role: .destructive) {
                                NotificationService.cancel(reminder.id)
                                store.deleteReminder(reminder.id)
                            } label: { Label(l.s("حذف", "Delete"), systemImage: "trash") }
                        }
                    }
                }
                Section(l.s("وثائق لها تاريخ انتهاء", "Documents with expiry dates")) {
                    let expiring = store.active.filter { $0.expiryDate != nil }
                    if expiring.isEmpty {
                        Text(l.s("عيّن تاريخ انتهاء من تفاصيل المستند لتصلك تنبيهات قبل انتهائه.",
                                 "Set an expiry date on a document to be reminded before it expires."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(expiring) { doc in
                        HStack { Text(doc.title); Spacer()
                            Text(doc.expiryDate!.formatted(date: .abbreviated, time: .omitted))
                                .foregroundStyle(.secondary) }
                    }
                }
            }
            .navigationTitle(l.s("التذكيرات", "Reminders"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button(l.s("إغلاق", "Close")) { dismiss() } } }
            .sheet(isPresented: $pickDoc) {
                DocumentPickerView(l: l, title: l.s("اختر مستنداً", "Choose Document")) { linkedDoc = $0 } }
        }
    }
}

// MARK: - My Expenses
struct ExpensesView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @State private var shareItems: [Any]?
    private var entries: [ExpenseEntry] { ExpensesAggregator.entries(from: store.documents) }
    private func money(_ v: Double) -> String { String(format: "%.2f", v) }
    var body: some View {
        Form {
            if entries.isEmpty {
                Section { Text(l.s("لا فواتير محفوظة بعد. استخرج فاتورة واضغط «حفظ بيانات الفاتورة» وستظهر هنا.",
                                   "No saved invoices yet. Extract an invoice and tap Save Invoice Data."))
                    .foregroundStyle(.secondary) }
            } else {
                Section(l.s("مجموع هذا الشهر", "This month total")) {
                    Text(money(ExpensesAggregator.monthTotal(entries))).font(.title.bold())
                    Text(l.s("كل الفواتير المحفوظة: \(entries.count) — مجموعها \(money(entries.reduce(0){$0+$1.total}))",
                             "All saved invoices: \(entries.count) — total \(money(entries.reduce(0){$0+$1.total}))"))
                        .foregroundStyle(.secondary)
                }
                // All invoices first, each row fully labelled:
                // seller, invoice number, date, total, remaining.
                Section(l.s("كل الفواتير", "All invoices")) {
                    ForEach(entries) { e in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack { Text(e.seller).bold(); Spacer()
                                Text(money(e.total)).bold() }
                            HStack {
                                Text([e.number,
                                      e.date.formatted(date: .abbreviated, time: .omitted)]
                                        .compactMap { $0 }.joined(separator: " — "))
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                if e.remaining > 0 {
                                    Text(l.s("المتبقي: \(money(e.remaining))",
                                             "Remaining: \(money(e.remaining))"))
                                        .font(.caption).bold().foregroundStyle(.red)
                                }
                            }
                        }
                    }
                }
                let unpaid = ExpensesAggregator.unpaid(entries)
                if !unpaid.isEmpty {
                    Section(l.s("المتبقي غير المدفوع", "Unpaid remaining")) {
                        ForEach(unpaid) { e in
                            HStack { VStack(alignment: .leading) {
                                Text(e.seller).bold()
                                if let n = e.number { Text(n).font(.caption).foregroundStyle(.secondary) } }
                                Spacer(); Text(money(e.remaining)).bold().foregroundStyle(.red) }
                        }
                        HStack { Text(l.s("مجموع المتبقي", "Total remaining")).bold(); Spacer()
                            Text(money(unpaid.reduce(0){$0+$1.remaining})).bold() }
                    }
                }
                Section(l.s("حسب البائع", "By seller")) {
                    ForEach(ExpensesAggregator.bySeller(entries), id: \.seller) { row in
                        HStack { Text(row.seller); Spacer()
                            Text("\(money(row.total)) (\(row.count))").bold() }
                    }
                }
            }
        }
        .navigationTitle(l.s("مصروفاتي", "My Expenses"))
        .safeAreaInset(edge: .bottom) {
            if !entries.isEmpty {
                Button { shareItems = [reportText(), makePDF()] } label: {
                    Label(l.s("مشاركة التقرير (واتساب / PDF)", "Share report (WhatsApp / PDF)"),
                          systemImage: "square.and.arrow.up")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }.buttonStyle(.borderedProminent).padding(.horizontal)
            }
        }
        .sheet(isPresented: Binding(get: { shareItems != nil },
                                     set: { if !$0 { shareItems = nil } })) {
            if let shareItems { ActivityView(items: shareItems) }
        }
    }
    private func reportText() -> String {
        var lines = [l.s("تقرير مصروفاتي", "My Expenses Report"), "",
                     "\(l.s("مجموع هذا الشهر", "This month")): \(money(ExpensesAggregator.monthTotal(entries)))", "",
                     l.s("حسب البائع:", "By seller:")]
        for r in ExpensesAggregator.bySeller(entries) { lines.append("- \(r.seller): \(money(r.total)) (\(r.count))") }
        let unpaid = ExpensesAggregator.unpaid(entries)
        if !unpaid.isEmpty {
            lines += ["", l.s("المتبقي غير المدفوع:", "Unpaid remaining:")]
            for e in unpaid { lines.append("- \(e.seller) \(e.number ?? ""): \(money(e.remaining))") }
        }
        lines += ["", l.s("كل الفواتير:", "All invoices:")]
        for e in entries { lines.append("- \(e.seller) \(e.number ?? ""): \(money(e.total))") }
        return lines.joined(separator: "\n")
    }
    private func makePDF() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("expenses.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        let text = reportText()
        try? renderer.writePDF(to: url) { ctx in
            ctx.beginPage()
            (text as NSString).draw(in: CGRect(x: 40, y: 40, width: 515, height: 762),
                withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
        }
        return url
    }
}
