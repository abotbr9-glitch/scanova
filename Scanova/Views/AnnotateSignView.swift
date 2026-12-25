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
    @State private var textColor: TextColorChoice = .black
    @State private var selectedIndex: Int?
    @State private var dragStartRect: CGRect?
    @State private var pinchStartSize: CGFloat?
    @State private var pinchStartRect: CGRect?
    @State private var handleStartSize: CGFloat?
    @State private var handleStartRect: CGRect?

    /// The only text colours offered, exactly as requested.
    enum TextColorChoice: String, CaseIterable {
        case black, green, red
        func title(_ l: L) -> String {
            switch self {
            case .black: return l.s("أسود", "Black")
            case .green: return l.s("أخضر", "Green")
            case .red: return l.s("أحمر", "Red")
            }
        }
        var uiColor: UIColor {
            switch self {
            case .black: return .black
            case .green: return .systemGreen
            case .red: return .systemRed
            }
        }
        var color: Color { Color(uiColor) }
    }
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
                Text(tool == .text
                     ? l.s("المس الموضع واكتب النص، ثم اسحبه بإصبعك لأي مكان، وكبّره وصغّره بدقة بزرّي تكبير وتصغير.",
                           "Tap a spot and type, then drag the text anywhere with your finger. Use the Bigger and Smaller buttons to resize it precisely.")
                     : l.s("المس الموضع على الصفحة لوضع العنصر. تُدمج العناصر في الملف عند الحفظ.",
                           "Tap a spot on the page to place the element. Elements are flattened into the file on save."))
                    .font(.caption).foregroundStyle(.secondary)
                if tool == .text {
                    HStack(spacing: 10) {
                        Text(l.s("لون النص:", "Text colour:")).font(.subheadline)
                        ForEach(TextColorChoice.allCases, id: \.self) { choice in
                            Button { applyTextColor(choice) } label: {
                                HStack(spacing: 6) {
                                    Circle().fill(choice.color).frame(width: 16, height: 16)
                                        .overlay(Circle().stroke(.gray.opacity(0.5)))
                                    Text(choice.title(l))
                                }
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(textColor == choice
                                            ? Color.secondary.opacity(0.25) : Color.clear)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(textColor == choice
                                                          ? Color.primary : Color.gray.opacity(0.4),
                                                          lineWidth: textColor == choice ? 2 : 1))
                            }.buttonStyle(.plain)
                        }
                        Spacer()
                    }
                    // Size buttons OUTSIDE the text box, as requested:
                    // precise fixed steps instead of pinching the box.
                    HStack(spacing: 10) {
                        Text(l.s("حجم النص:", "Text size:")).font(.subheadline)
                        Button { stepSelectedText(by: -2) } label: {
                            Label(l.s("تصغير", "Smaller"), systemImage: "minus.circle")
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Color.secondary.opacity(0.2))
                                .clipShape(Capsule())
                        }.buttonStyle(.plain).disabled(selectedTextSize == nil)
                        if let size = selectedTextSize {
                            Text("\(Int(size.rounded()))").font(.subheadline).monospacedDigit()
                        }
                        Button { stepSelectedText(by: 2) } label: {
                            Label(l.s("تكبير", "Bigger"), systemImage: "plus.circle")
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Color.secondary.opacity(0.2))
                                .clipShape(Capsule())
                        }.buttonStyle(.plain).disabled(selectedTextSize == nil)
                        Spacer()
                    }
                }
                if let image = pageImage {
                    GeometryReader { geo in
                        // Map taps/markers through the actual aspect-fit page
                        // rect, not the full frame: a landscape page is
                        // letterboxed, and full-frame mapping put elements
                        // outside the image (user screenshot). LTR so RTL
                        // does not mirror x.
                        let pageRect = SignDocumentView.aspectFitRect(
                            imageSize: image.size, in: geo.size)
                        ZStack {
                            Image(uiImage: image).resizable().scaledToFit()
                            ForEach(Array(overlays.enumerated()), id: \.offset) { index, overlay in
                                if overlay.pageIndex == pageIndex {
                                    marker(overlay, index: index, pageRect: pageRect)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            guard pageRect.contains(location) else { return }
                            tapPoint = CGPoint(
                                x: (location.x - pageRect.minX) / pageRect.width,
                                y: (location.y - pageRect.minY) / pageRect.height)
                            place()
                        }
                    }.frame(maxHeight: 460)
                    .environment(\.layoutDirection, .leftToRight)
                }
                HStack {
                    Button { pageIndex = max(0, pageIndex - 1) } label: {
                        Image(systemName: "chevron.backward") }
                    Text("\(pageIndex + 1) / \(pageCount)")
                    Button { pageIndex = min(pageCount - 1, pageIndex + 1) } label: {
                        Image(systemName: "chevron.forward") }
                    Spacer()
                    Button(l.s("تراجع", "Undo")) {
                        _ = overlays.popLast()
                        if let selectedIndex, selectedIndex >= overlays.count {
                            self.selectedIndex = nil
                        }
                    }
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
                        ? .note(pendingText) : .text(pendingText, textColor.uiColor, 16)
                    overlays.append(.init(pageIndex: pageIndex,
                        rect: Self.centeredRect(at: tapPoint, width: 0.4, height: 0.08),
                        kind: kind))
                    if tool == .text { selectedIndex = overlays.count - 1 }
                    pendingText = ""
                }
                Button(l.s("إلغاء", "Cancel"), role: .cancel) {}
            }
        }
    }

    /// Rect centred exactly on the tap, clamped inside the page.
    static func centeredRect(at tap: CGPoint, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: min(max(0, tap.x - width / 2), 1 - width),
               y: min(max(0, tap.y - height / 2), 1 - height),
               width: width, height: height)
    }
    /// Arrow is drawn to the rect's top-right corner, so that corner
    /// (the tip) is placed exactly on the tap.
    static func arrowRect(at tap: CGPoint) -> CGRect {
        let w: CGFloat = 0.15, h: CGFloat = 0.1
        return CGRect(x: min(max(0, tap.x - w), 1 - w),
                      y: min(max(0, tap.y), 1 - h), width: w, height: h)
    }
    /// Move a text rect by a normalized drag, clamped fully on the page.
    static func movedRect(_ rect: CGRect, by delta: CGSize) -> CGRect {
        CGRect(x: min(max(0, rect.minX + delta.width), max(0, 1 - rect.width)),
               y: min(max(0, rect.minY + delta.height), max(0, 1 - rect.height)),
               width: rect.width, height: rect.height)
    }
    /// Resize text: font size clamped, rect scaled with it, kept on page.
    static func resizedText(rect: CGRect, startSize: CGFloat,
                            factor: CGFloat) -> (rect: CGRect, size: CGFloat) {
        let size = min(72, max(8, startSize * factor))
        let scale = size / max(1, startSize)
        let w = min(1, rect.width * scale), h = min(1, rect.height * scale)
        return (CGRect(x: min(max(0, rect.minX), max(0, 1 - w)),
                       y: min(max(0, rect.minY), max(0, 1 - h)),
                       width: w, height: h), size)
    }
    /// Precise fixed-step resize for the external تكبير/تصغير buttons.
    static func steppedText(rect: CGRect, size: CGFloat,
                            delta: CGFloat) -> (rect: CGRect, size: CGFloat) {
        resizedText(rect: rect, startSize: size,
                    factor: (size + delta) / max(1, size))
    }
    private var selectedTextSize: CGFloat? {
        guard let i = selectedIndex, overlays.indices.contains(i),
              case .text(_, _, let size) = overlays[i].kind else { return nil }
        return size
    }
    private func stepSelectedText(by delta: CGFloat) {
        guard let i = selectedIndex, overlays.indices.contains(i),
              case .text(_, _, let size) = overlays[i].kind else { return }
        let stepped = Self.steppedText(rect: overlays[i].rect, size: size, delta: delta)
        setText(at: i, rect: stepped.rect, size: stepped.size)
    }
    private func applyTextColor(_ choice: TextColorChoice) {
        textColor = choice
        guard let i = selectedIndex, overlays.indices.contains(i),
              case .text(let string, _, let size) = overlays[i].kind else { return }
        overlays[i].kind = .text(string, choice.uiColor, size)
    }
    private func setText(at i: Int, rect: CGRect, size: CGFloat) {
        guard overlays.indices.contains(i),
              case .text(let string, let color, _) = overlays[i].kind else { return }
        overlays[i].rect = rect
        overlays[i].kind = .text(string, color, size)
    }

    private func marker(_ overlay: PDFService.Overlay, index: Int,
                        pageRect: CGRect) -> some View {
        let r = CGRect(x: pageRect.minX + overlay.rect.minX * pageRect.width,
                       y: pageRect.minY + overlay.rect.minY * pageRect.height,
                       width: overlay.rect.width * pageRect.width,
                       height: overlay.rect.height * pageRect.height)
        return Group {
            switch overlay.kind {
            case .highlight: Rectangle().fill(Color.yellow.opacity(0.4)).frame(width: r.width, height: r.height)
            case .rectangle: Rectangle().stroke(Color.red, lineWidth: 2).frame(width: r.width, height: r.height)
            case .arrow: Image(systemName: "arrow.up.right").foregroundStyle(.red)
                .frame(width: r.width, height: r.height, alignment: .topTrailing)
            case .text(let string, let color, let size):
                // Preview size tracks the saved PDF size (A4 width = 595pt),
                // so what the finger sees is what flattening draws.
                let previewSize = max(8, size * pageRect.width / 595)
                ZStack(alignment: .bottomTrailing) {
                    Text(string)
                        .font(.system(size: previewSize))
                        .foregroundStyle(Color(color))
                        .lineLimit(nil)
                        .frame(width: r.width, height: r.height, alignment: .topLeading)
                        .background(Color.white.opacity(0.001))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .foregroundStyle(selectedIndex == index
                                                 ? Color.blue : Color.clear))
                    if selectedIndex == index {
                        Circle().fill(Color.blue)
                            .frame(width: 22, height: 22)
                            .overlay(Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white))
                            .offset(x: 11, y: 11)
                            .highPriorityGesture(
                                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                    .onChanged { value in
                                        if handleStartSize == nil {
                                            handleStartSize = size
                                            handleStartRect = overlay.rect
                                        }
                                        guard let startSize = handleStartSize,
                                              let startRect = handleStartRect else { return }
                                        let factor = 1 + (value.translation.width
                                                          + value.translation.height)
                                            / max(60, r.width)
                                        let resized = Self.resizedText(
                                            rect: startRect, startSize: startSize,
                                            factor: factor)
                                        setText(at: index, rect: resized.rect,
                                                size: resized.size)
                                    }
                                    .onEnded { _ in
                                        handleStartSize = nil; handleStartRect = nil
                                    })
                    }
                }
                .frame(width: r.width, height: r.height)
                .contentShape(Rectangle())
                // GLOBAL coordinates: with the default local space the
                // translation is measured inside the moving box itself,
                // so every move shifts the reference and the text
                // shudders under the finger. Global space tracks 1:1.
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { value in
                            if selectedIndex != index { selectedIndex = index }
                            if dragStartRect == nil { dragStartRect = overlay.rect }
                            guard let start = dragStartRect else { return }
                            overlays[index].rect = Self.movedRect(
                                start,
                                by: CGSize(width: value.translation.width / pageRect.width,
                                           height: value.translation.height / pageRect.height))
                        }
                        .onEnded { _ in dragStartRect = nil })
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { value in
                            if selectedIndex != index { selectedIndex = index }
                            if pinchStartSize == nil {
                                pinchStartSize = size; pinchStartRect = overlay.rect
                            }
                            guard let startSize = pinchStartSize,
                                  let startRect = pinchStartRect else { return }
                            let resized = Self.resizedText(
                                rect: startRect, startSize: startSize, factor: value)
                            setText(at: index, rect: resized.rect, size: resized.size)
                        }
                        .onEnded { _ in pinchStartSize = nil; pinchStartRect = nil })
            case .note(let s): Text(s).font(.caption2).padding(4).background(Color.yellow.opacity(0.8))
            case .image, .redaction: Rectangle().fill(Color.black).frame(width: r.width, height: r.height)
            }
        }.position(x: r.midX, y: r.midY)
        .transaction { $0.animation = nil }  // no implicit animation while dragging
    }
    private func place() {
        switch tool {
        case .text, .note: showTextEntry = true
        case .highlight:
            overlays.append(.init(pageIndex: pageIndex,
                rect: Self.centeredRect(at: tapPoint, width: 0.35, height: 0.03),
                kind: .highlight(.yellow)))
        case .rectangle:
            overlays.append(.init(pageIndex: pageIndex,
                rect: Self.centeredRect(at: tapPoint, width: 0.25, height: 0.12),
                kind: .rectangle(.red)))
        case .arrow:
            overlays.append(.init(pageIndex: pageIndex,
                rect: Self.arrowRect(at: tapPoint),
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
                    }.buttonStyle(.borderedProminent).tint(Theme.navyFixed)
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
        let all = lines.flatMap { $0 }
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
              let minY = all.map(\.y).min(), let maxY = all.map(\.y).max() else { return nil }
        // Tight-crop to the ink bounds (+pad) so the image centre IS the ink
        // centre: tap placement then lands the visible signature on the tap.
        let pad: CGFloat = 12
        let size = CGSize(width: max(1, maxX - minX + pad * 2),
                          height: max(1, maxY - minY + pad * 2))
        let scale: CGFloat = 3
        return UIGraphicsImageRenderer(size: CGSize(width: size.width * scale, height: size.height * scale)).image { ctx in
            UIColor.clear.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            let cg = ctx.cgContext
            cg.setStrokeColor(UIColor(red: 0.04, green: 0.10, blue: 0.24, alpha: 1).cgColor)
            cg.setLineWidth(9); cg.setLineCap(.round); cg.setLineJoin(.round)
            for line in lines where line.count > 1 {
                cg.beginPath()
                cg.move(to: CGPoint(x: (line[0].x - minX + pad) * scale,
                                    y: (line[0].y - minY + pad) * scale))
                for point in line.dropFirst() {
                    cg.addLine(to: CGPoint(x: (point.x - minX + pad) * scale,
                                           y: (point.y - minY + pad) * scale))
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
                                Button { selected = item } label: {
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
                                    }
                                }.buttonStyle(.plain)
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
                            // Actual on-screen rect of the aspect-fit page inside geo.
                            // Tap and preview are both mapped through this rect (not the
                            // full frame), and forced LTR so RTL does not mirror x:
                            // the signature lands exactly where the finger taps.
                            let pageRect = Self.aspectFitRect(imageSize: image.size, in: geo.size)
                            ZStack {
                                Image(uiImage: image).resizable().scaledToFit()
                                if let selected, let raw = store.signatureImage(selected) {
                                    let sig = Self.trimmed(raw)
                                    Image(uiImage: sig).resizable()
                                        .frame(width: pageRect.width * 0.35 * scale,
                                               height: pageRect.width * 0.35 * scale
                                                   * sig.size.height / max(1, sig.size.width))
                                        .position(x: pageRect.minX + position.x * pageRect.width,
                                                  y: pageRect.minY + position.y * pageRect.height)
                                }
                            }.contentShape(Rectangle())
                            .onTapGesture { location in
                                position = CGPoint(
                                    x: min(1, max(0, (location.x - pageRect.minX) / pageRect.width)),
                                    y: min(1, max(0, (location.y - pageRect.minY) / pageRect.height)))
                            }
                        }.frame(height: 420)
                        .environment(\.layoutDirection, .leftToRight)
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
    static func aspectFitRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / imageSize.width,
                        container.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale,
                          height: imageSize.height * scale)
        return CGRect(x: (container.width - size.width) / 2,
                      y: (container.height - size.height) / 2,
                      width: size.width, height: size.height)
    }
    /// Crop transparent margins (signatures saved before tight-crop) so the
    /// image centre equals the ink centre.
    static func trimmed(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return image }
        let w = cg.width, h = cg.height, bpp = cg.bitsPerPixel / 8
        guard bpp >= 4, cg.bytesPerRow >= w * bpp else { return image }
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h { for x in 0..<w {
            if bytes[y * cg.bytesPerRow + x * bpp + 3] > 10 {
                if x < minX { minX = x }; if x > maxX { maxX = x }
                if y < minY { minY = y }; if y > maxY { maxY = y }
            }
        } }
        guard maxX >= minX, maxY >= minY,
              let cropped = cg.cropping(to: CGRect(x: minX, y: minY,
                  width: maxX - minX + 1, height: maxY - minY + 1)) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: .up)
    }
    /// Normalized rect centred exactly on the tap, height from real aspects.
    static func signatureRect(center: CGPoint, scale: Double,
                              sigSize: CGSize, pageSize: CGSize) -> CGRect {
        let w = 0.35 * scale
        let h = w * Double(sigSize.height / max(1, sigSize.width))
                  / Double(max(1, pageSize.height) / max(1, pageSize.width))
        return CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
    }
    private func sign() {
        guard let doc, let data = store.data(for: doc), let selected,
              let raw = store.signatureImage(selected),
              let page = store.pageImages(for: doc).first else { return }
        let sig = Self.trimmed(raw)
        let rect = Self.signatureRect(center: position, scale: scale,
                                      sigSize: sig.size, pageSize: page.size)
        var overlays: [PDFService.Overlay] = [
            .init(pageIndex: 0, rect: rect, kind: .image(sig))
        ]
        var caption = signerName
        if addDate {
            let f = DateFormatter(); f.dateStyle = .medium
            caption += (caption.isEmpty ? "" : "  ") + f.string(from: Date())
        }
        if !caption.isEmpty {
            overlays.append(.init(pageIndex: 0,
                rect: CGRect(x: rect.minX, y: rect.maxY + 0.005,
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
