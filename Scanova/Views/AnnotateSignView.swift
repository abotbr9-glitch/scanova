import SwiftUI

/// Tap-to-place annotation editor: text, highlight, rectangle, arrow, note.
/// Overlays are flattened into the PDF on save (real content, not removable layers).
struct AnnotateView: View {
    let l: L; let documentID: UUID
    @EnvironmentObject var store: DocumentStore
    @Environment(\.dismiss) var dismiss
    @State private var tool: Tool = .text
    @State private var pageIndex = 0
    @State private var overlays: [PDFService.Overlay] = []
    @State private var pendingText = ""
    @State private var showTextEntry = false
    @State private var tapPoint: CGPoint = .zero
    enum Tool: String, CaseIterable {
        case text, highlight, rectangle, arrow, note
        func title(_ l: L) -> String {
            switch self {
            case .text: return l.s("نص", "Text")
            case .highlight: return l.s("تمييز", "Highlight")
            case .rectangle: return l.s("مربع", "Box")
            case .arrow: return l.s("سهم", "Arrow")
            case .note: return l.s("ملاحظة", "Note")
            }
        }
        var icon: String {
            switch self {
            case .text: return "textformat"
            case .highlight: return "highlighter"
            case .rectangle: return "rectangle"
            case .arrow: return "arrow.up.right"
            case .note: return "note.text"
            }
        }
    }

    private var doc: ScanDocument? { store.documents.first { $0.id == documentID } }
    private var pageImage: UIImage? {
        guard let doc else { return nil }
        let images = store.pageImages(for: doc)
        return images.indices.contains(pageIndex) ? images[pageIndex] : nil
    }
    private var pageCount: Int { doc?.pageCount ?? 1 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("", selection: $tool) {
                    ForEach(Tool.allCases, id: \.self) { t in
                        Label(t.title(l), systemImage: t.icon).tag(t)
                    }
                }.pickerStyle(.segmented)
                Text(l.s("المس الموضع على الصفحة لوضع العنصر. تُدمج العناصر في الملف عند الحفظ.",
                         "Tap a spot on the page to place the element. Elements are flattened into the file on save."))
                    .font(.caption).foregroundStyle(.secondary)
                if let image = pageImage {
                    GeometryReader { geo in
                        ZStack {
                            Image(uiImage: image).resizable().scaledToFit()
                            ForEach(Array(overlays.enumerated()), id: \.offset) { _, overlay in
                                if overlay.pageIndex == pageIndex {
                                    marker(overlay, in: geo.size)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            tapPoint = CGPoint(x: location.x / geo.size.width,
                                               y: location.y / geo.size.height)
                            place()
                        }
                    }.frame(maxHeight: 460)
                }
                HStack {
                    Button { pageIndex = max(0, pageIndex - 1) } label: {
                        Image(systemName: "chevron.backward") }
                    Text("\(pageIndex + 1) / \(pageCount)")
                    Button { pageIndex = min(pageCount - 1, pageIndex + 1) } label: {
                        Image(systemName: "chevron.forward") }
                    Spacer()
                    Button(l.s("تراجع", "Undo")) { _ = overlays.popLast() }
                        .disabled(overlays.isEmpty)
                }
                PrimaryButton(title: l.s("حفظ في PDF", "Save into PDF"), icon: "checkmark.circle.fill") {
                    save()
                }.disabled(overlays.isEmpty)
            }.padding(16)
            .navigationTitle(l.s("تعليق على PDF", "Annotate PDF"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button(l.s("إلغاء", "Cancel")) { dismiss() } } }
            .alert(l.s("أدخل النص", "Enter text"), isPresented: $showTextEntry) {
                TextField(l.s("النص", "Text"), text: $pendingText)
                Button(l.s("وضع", "Place")) {
                    let kind: PDFService.Overlay.Kind = tool == .note
                        ? .note(pendingText) : .text(pendingText, .systemBlue, 16)
                    overlays.append(.init(pageIndex: pageIndex,
                        rect: CGRect(x: tapPoint.x, y: tapPoint.y, width: 0.4, height: 0.08),
                        kind: kind))
                    pendingText = ""
                }
                Button(l.s("إلغاء", "Cancel"), role: .cancel) {}
            }
        }
    }

    private func marker(_ overlay: PDFService.Overlay, in size: CGSize) -> some View {
        let r = CGRect(x: overlay.rect.minX * size.width, y: overlay.rect.minY * size.height,
                       width: overlay.rect.width * size.width, height: overlay.rect.height * size.height)
        return Group {
            switch overlay.kind {
            case .highlight: Rectangle().fill(Color.yellow.opacity(0.4)).frame(width: r.width, height: r.height)
            case .rectangle: Rectangle().stroke(Color.red, lineWidth: 2).frame(width: r.width, height: r.height)
            case .arrow: Image(systemName: "arrow.up.right").foregroundStyle(.red)
            case .text(let s, _, _): Text(s).font(.caption).foregroundStyle(.blue)
            case .note(let s): Text(s).font(.caption2).padding(4).background(Color.yellow.opacity(0.8))
            case .image, .redaction: Rectangle().fill(Color.black).frame(width: r.width, height: r.height)
            }
        }.position(x: r.midX, y: r.midY)
    }
    private func place() {
        switch tool {
        case .text, .note: showTextEntry = true
        case .highlight:
            overlays.append(.init(pageIndex: pageIndex,
                rect: CGRect(x: tapPoint.x, y: tapPoint.y, width: 0.35, height: 0.03),
                kind: .highlight(.yellow)))
        case .rectangle:
            overlays.append(.init(pageIndex: pageIndex,
                rect: CGRect(x: tapPoint.x, y: tapPoint.y, width: 0.25, height: 0.12),
                kind: .rectangle(.red)))
        case .arrow:
            overlays.append(.init(pageIndex: pageIndex,
                rect: CGRect(x: tapPoint.x, y: tapPoint.y, width: 0.15, height: 0.1),
                kind: .arrow(.red)))
        }
    }
    private func save() {
        guard let doc, let data = store.data(for: doc),
              let out = PDFService.flatten(pdf: data, overlays: overlays) else { return }
        store.replacePDF(doc, with: out)
        dismiss()
    }
}

// MARK: - Signature pad
struct SignaturePadView: View {
    let l: L
    var onSave: (UIImage) -> Void
    @Environment(\.dismiss) var dismiss
    @State private var lines: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    @State private var name = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Text(l.s("ارسم توقيعك بإصبعك أو قلم Apple Pencil",
                         "Draw your signature with your finger or Apple Pencil"))
                    .foregroundStyle(.secondary)
                Canvas { context, _ in
                    for line in lines + [current] where line.count > 1 {
                        var path = Path()
                        path.move(to: line[0])
                        for point in line.dropFirst() { path.addLine(to: point) }
                        context.stroke(path, with: .color(Theme.navy),
                                       style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    }
                }
                .frame(height: 220)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(.gray.opacity(0.4)))
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { current.append($0.location) }
                    .onEnded { _ in lines.append(current); current = [] })
                TextField(l.s("اسم التوقيع", "Signature name"), text: $name)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button(l.s("مسح", "Clear")) { lines = []; current = [] }
                    Spacer()
                    Button(l.s("حفظ التوقيع", "Save Signature")) {
                        if let image = render() { onSave(image); dismiss() }
                    }.buttonStyle(.borderedProminent).tint(Theme.navy)
                        .disabled(lines.isEmpty)
                }
                Text(l.s("التوقيع المرسوم داخل PDF ليس توقيعاً رقمياً موثقاً قانونياً.",
                         "A drawn signature in a PDF is not a legally certified digital signature."))
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(16)
            .navigationTitle(l.s("توقيع جديد", "New Signature"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button(l.s("إلغاء", "Cancel")) { dismiss() } } }
        }
    }
    private func render() -> UIImage? {
        let size = CGSize(width: 600, height: 220)
        let all = lines.flatMap { $0 }
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
              let minY = all.map(\.y).min(), let maxY = all.map(\.y).max() else { return nil }
        // Scale drawing (canvas ~ screen width) into export size, preserving aspect.
        let scaleX = size.width / max(1, maxX - minX + 40)
        let scaleY = size.height / max(1, maxY - minY + 40)
        let scale = min(scaleX, scaleY)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.clear.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            let cg = ctx.cgContext
            cg.setStrokeColor(UIColor(red: 0.04, green: 0.10, blue: 0.24, alpha: 1).cgColor)
            cg.setLineWidth(4); cg.setLineCap(.round); cg.setLineJoin(.round)
            for line in lines where line.count > 1 {
                cg.beginPath()
                cg.move(to: CGPoint(x: (line[0].x - minX + 20) * scale,
                                    y: (line[0].y - minY + 20) * scale))
                for point in line.dropFirst() {
                    cg.addLine(to: CGPoint(x: (point.x - minX + 20) * scale,
                                           y: (point.y - minY + 20) * scale))
                }
                cg.strokePath()
            }
        }
    }
}

struct SignDocumentView: View {
    let l: L; let documentID: UUID
    @EnvironmentObject var store: DocumentStore
    @Environment(\.dismiss) var dismiss
    @State private var selected: SignatureItem?
    @State private var showPad = false
    @State private var position = CGPoint(x: 0.55, y: 0.82)
    @State private var scale: Double = 1
    @State private var addDate = true
    @State private var signerName = ""

    private var doc: ScanDocument? { store.documents.first { $0.id == documentID } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(l.s("اختر توقيعاً ثم المس موضعه على الصفحة الأولى",
                             "Pick a signature, then tap its place on the first page"))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(store.signatures) { item in
                                VStack {
                                    if let image = store.signatureImage(item) {
                                        Image(uiImage: image).resizable().scaledToFit()
                                            .frame(width: 120, height: 50)
                                            .background(Color.white)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                            .overlay(RoundedRectangle(cornerRadius: 10)
                                                .stroke(selected?.id == item.id ? Theme.sky : .clear, lineWidth: 3))
                                    }
                                    Text(item.name).font(.caption)
                                }.onTapGesture { selected = item }
                                .contextMenu {
                                    Button(role: .destructive) { store.deleteSignature(item.id) } label: {
                                        Label(l.s("حذف", "Delete"), systemImage: "trash") }
                                }
                            }
                            Button { showPad = true } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: "plus.circle.fill").font(.title)
                                    Text(l.s("توقيع جديد", "New")).font(.caption)
                                }.frame(width: 90, height: 70).card()
                            }
                        }
                    }
                    if let doc, let image = store.pageImages(for: doc).first {
                        GeometryReader { geo in
                            ZStack {
                                Image(uiImage: image).resizable().scaledToFit()
                                if let selected, let sig = store.signatureImage(selected) {
                                    Image(uiImage: sig).resizable().scaledToFit()
                                        .frame(width: geo.size.width * 0.35 * scale)
                                        .position(x: position.x * geo.size.width,
                                                  y: position.y * geo.size.height)
                                }
                            }.contentShape(Rectangle())
                            .onTapGesture { location in
                                position = CGPoint(x: location.x / geo.size.width,
                                                   y: location.y / geo.size.height)
                            }
                        }.frame(height: 420)
                    }
                    HStack { Text(l.s("الحجم", "Size")).font(.caption)
                        Slider(value: $scale, in: 0.5...2) }
                    Toggle(l.s("إضافة التاريخ", "Add date"), isOn: $addDate)
                    TextField(l.s("الاسم (اختياري)", "Name (optional)"), text: $signerName)
                        .textFieldStyle(.roundedBorder)
                    PrimaryButton(title: l.s("حفظ نسخة موقعة", "Save Signed Copy"), icon: "signature") {
                        sign()
                    }.disabled(selected == nil)
                }.padding(16)
            }
            .navigationTitle(l.s("توقيع المستند", "Sign Document"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button(l.s("إلغاء", "Cancel")) { dismiss() } } }
            .sheet(isPresented: $showPad) {
                SignaturePadView(l: l) { image in
                    store.addSignature(name: l.s("توقيعي", "My Signature"), image: image)
                    selected = store.signatures.last
                }
            }
        }
    }
    private func sign() {
        guard let doc, let data = store.data(for: doc), let selected,
              let sig = store.signatureImage(selected) else { return }
        var overlays: [PDFService.Overlay] = [
            .init(pageIndex: 0,
                  rect: CGRect(x: position.x - 0.175 * scale, y: position.y - 0.05 * scale,
                               width: 0.35 * scale, height: 0.1 * scale),
                  kind: .image(sig))
        ]
        var caption = signerName
        if addDate {
            let f = DateFormatter(); f.dateStyle = .medium
            caption += (caption.isEmpty ? "" : "  ") + f.string(from: Date())
        }
        if !caption.isEmpty {
            overlays.append(.init(pageIndex: 0,
                rect: CGRect(x: position.x - 0.175 * scale, y: position.y + 0.05 * scale,
                             width: 0.4, height: 0.04),
                kind: .text(caption, .black, 12)))
        }
        if let out = PDFService.flatten(pdf: data, overlays: overlays) {
            let signed = store.importPDF(data: out, title: doc.title + l.s(" (موقع)", " (Signed)"),
                                         folderID: doc.folderID)
            _ = signed
        }
        dismiss()
    }
}
