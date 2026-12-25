import SwiftUI

/// Smart Shield Studio: detection suggests, the user decides.
/// Manual regions + approved suggestions are burned into rasterized
/// pages on export; the original is never modified.
struct ShieldStudioView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @State private var pickDoc = false
    @State private var doc: ScanDocument?
    @State private var pages: [UIImage] = []
    @State private var pageIndex = 0
    @State private var suggestions: [ShieldSuggestion] = []
    @State private var located: [String: [PDFService.LocatedRect]] = [:]
    @State private var studio = ShieldStudioState()
    @State private var color: ShieldColor = ShieldSessionStore.defaultColor
    @State private var zoomLevel: CGFloat = 1
    @State private var working = false
    @State private var saveProgress: (Int, Int)?
    @State private var message: String?
    @State private var audit: [PrivacyIssue] = []
    @State private var exportedURL: URL?
    @State private var saveWarning: [ShieldSuggestion] = []

    var body: some View {
        // The canvas is OUTSIDE any ScrollView: a one-finger drag on
        // the page must draw a mark, never scroll the whole screen
        // (the outer ScrollView was stealing the drag, so the page
        // moved and no mark appeared). Only the section below the
        // canvas scrolls. Two-finger pan/zoom stays inside the
        // canvas UIScrollView (pan minimumNumberOfTouches = 2).
        VStack(alignment: .leading, spacing: 6) {
            Button { pickDoc = true } label: {
                Label(doc?.title ?? l.s("اختر مستنداً للحماية", "Choose a document to protect"),
                      systemImage: "shield.lefthalf.filled")
            }
            if pages.isEmpty {
                Text(l.s("الاكتشاف يقترح فقط؛ لن يُحجب أي شيء إلا بموافقتك أو بتحديدك اليدوي.",
                         "Detection only suggests; nothing is redacted without your approval or your own manual marking."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if working {
                HStack { ProgressView()
                    if let saveProgress {
                        Text(l.s("جارٍ حفظ النسخة المحمية… صفحة \(saveProgress.0) من \(saveProgress.1)",
                                 "Saving protected copy… page \(saveProgress.0) of \(saveProgress.1)"))
                    } else {
                        Text(l.s("جارٍ الفحص…", "Scanning…"))
                    } }
            }
            if !pages.isEmpty {
                toolbar
                Text(l.s("اسحب بإصبع واحد للتظليل. قرّب بإصبعين للتكبير ومرّر بإصبعين للتحريك. واسحب زاوية أو حافة التظليل لتكبيره أو تصغيره بالعرض والارتفاع.",
                         "Drag with one finger to mark. Pinch with two fingers to zoom and drag with two fingers to move. Drag a corner or edge of a mark to resize its width and height."))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                preview
                pageBar
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if doc != nil && !working {
                        suggestionsSection
                        auditSection
                        PrimaryButton(title: l.s("تطبيق الحماية وحفظ نسخة آمنة",
                                                 "Apply protection & save safe copy"),
                                      icon: "eye.slash.fill") { export() }
                            .disabled(!canExport || working)
                        if let exportedURL {
                            ShareLink(item: exportedURL) {
                                Label(l.s("مشاركة النسخة المحمية", "Share protected copy"),
                                      systemImage: "square.and.arrow.up")
                            }
                        }
                        Button(role: .destructive) {
                            if let doc { ShieldSessionStore.clear(documentID: doc.id) }
                            studio = ShieldStudioState()
                            for i in suggestions.indices { suggestions[i].status = .pending }
                        } label: {
                            Label(l.s("مسح جلسة العمل المحفوظة", "Clear saved work session"),
                                  systemImage: "trash")
                        }.font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .navigationTitle(l.s("استوديو الحماية الذكي", "Smart Shield Studio"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $pickDoc) {
            DocumentPickerView(l: l, title: l.s("اختر مستنداً", "Choose Document")) { picked in
                doc = picked; exportedURL = nil
                Task { await scan(picked) }
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil },
               set: { if !$0 { message = nil } })) {
            Button(l.s("حسناً", "OK")) { message = nil }
        }
        .alert(l.s("⚠️ معلومات حساسة ظاهرة", "⚠️ Sensitive information still visible"),
               isPresented: Binding(get: { !saveWarning.isEmpty },
                                    set: { if !$0 { saveWarning = [] } })) {
            Button(l.s("رجوع للتظليل", "Go back and redact"), role: .cancel) {
                saveWarning = []
            }
            Button(l.s("حفظ رغم التحذير", "Save anyway"), role: .destructive) {
                saveWarning = []
                performExport()
            }
        } message: {
            Text(saveWarningText)
        }
        .onChange(of: studio.regions) { _, _ in saveSession() }
        .onChange(of: suggestions.map(\.status)) { _, _ in saveSession() }
    }

    private var canExport: Bool {
        !studio.regions.isEmpty
            || suggestions.contains { $0.status == .approved && $0.located }
            // Also enabled when only unreviewed sensitive values
            // exist, so tapping Save shows the warning instead of
            // a dead disabled button.
            || !unredactedSuggestions.isEmpty
    }

    private var unredactedSuggestions: [ShieldSuggestion] {
        PrivacyAudit.unredacted(suggestions, located: located,
                                regions: studio.regions)
    }

    private var saveWarningText: String {
        let list = saveWarning.prefix(6).map { s -> String in
            let page = located[s.finding.text]?.first?.pageIndex
            let where_ = page.map {
                l.s(" (صفحة \($0 + 1))", " (page \($0 + 1))")
            } ?? ""
            return "• \(s.finding.kind.title(l)): \(s.finding.text)\(where_)"
        }.joined(separator: "\n")
        let more = saveWarning.count > 6
            ? l.s("\n…و\(saveWarning.count - 6) قيمة أخرى",
                  "\n…and \(saveWarning.count - 6) more")
            : ""
        return l.s("""
        توجد \(saveWarning.count) قيمة حساسة ظاهرة لم تُظلَّل بعد، وستظهر في النسخة المحفوظة:
        \(list)\(more)

        كيف تظلّلها؟
        1. اضغط «اعتماد» بجانب الاقتراح أسفل، أو
        2. اسحب بإصبع واحد فوق القيمة لرسم التظليل،
        3. اضغط بنص التظليل ومرّره لأي مكان، واسحب زاويته أو حافته لتكبيره أو تصغيره حتى يغطي القيمة كاملة.
        """, """
        \(saveWarning.count) sensitive value(s) are still visible and not redacted yet; they will appear in the saved copy:
        \(list)\(more)

        How to redact them:
        1. Tap "Approve" beside the suggestion below, or
        2. Drag with one finger over the value to draw a mark,
        3. Press the center of the mark and drag it anywhere; drag its corner or edge to resize it until it fully covers the value.
        """)
    }

    // MARK: Toolbar / pages

    private var toolbar: some View {
        HStack(spacing: 16) {
            Button { studio.undo() } label: {
                Label(l.s("تراجع", "Undo"), systemImage: "arrow.uturn.backward")
                    .font(.subheadline.bold())
            }.disabled(!studio.canUndo)
            Button { studio.redo() } label: {
                Label(l.s("إعادة", "Redo"), systemImage: "arrow.uturn.forward")
                    .font(.subheadline.bold())
            }.disabled(!studio.canRedo)
            Button { studio.duplicateSelected() } label: { Image(systemName: "plus.square.on.square") }
                .disabled(studio.selected.isEmpty)
            Button(role: .destructive) {
                // Deletes the manual mark only (selected, else last
                // on this page). Approved detection shading is
                // removed with its Ignore button, never from here.
                _ = studio.deleteSelectedOrLast(onPage: pageIndex)
            } label: {
                Label(l.s("حذف التظليل", "Delete mark"), systemImage: "trash")
                    .font(.subheadline.bold())
            }
            .disabled(studio.regions(onPage: pageIndex).isEmpty)
            Menu {
                ForEach(ShieldColor.allCases, id: \.self) { c in
                    Button(c.title(l)) { color = c; studio.recolorSelected(c) }
                }
            } label: { Image(systemName: "paintpalette") }
            Spacer()
            Button { zoomLevel = max(1, zoomLevel - 0.5) } label: { Image(systemName: "minus.magnifyingglass") }
            Button { zoomLevel = min(5, zoomLevel + 0.5) } label: { Image(systemName: "plus.magnifyingglass") }
        }.font(.title3)
    }

    private var pageBar: some View {
        HStack {
            Button { pageIndex = max(0, pageIndex - 1); zoomLevel = 1 } label: {
                Image(systemName: "chevron.backward") }.disabled(pageIndex == 0)
            Spacer()
            Text(l.s("صفحة \(pageIndex + 1) من \(pages.count)",
                     "Page \(pageIndex + 1) of \(pages.count)")).font(.caption)
            Spacer()
            Button { pageIndex = min(pages.count - 1, pageIndex + 1); zoomLevel = 1 } label: {
                Image(systemName: "chevron.forward") }
                .disabled(pageIndex >= pages.count - 1)
        }
    }

    // MARK: Preview with manual editing

    private var preview: some View {
        ShieldCanvasScrollView(
            image: pages[min(pageIndex, pages.count - 1)],
            pageIndex: pageIndex,
            approvedRects: suggestions.filter { $0.status == .approved }
                .flatMap { approvedRects(for: $0).map(\.rect) },
            regions: studio.regions(onPage: pageIndex),
            selected: studio.selected,
            zoomLevel: $zoomLevel,
            onDrawEnded: { rect in
                if rect.width > 0.01 && rect.height > 0.008 {
                    studio.add(pageIndex: pageIndex, rect: rect, color: color)
                }
            },
            onTapRegion: { id in
                if let id { studio.selectOnly(id) } else { studio.selectOnly(nil) }
            },
            onMoveBegan: { id in
                if !studio.selected.contains(id) { studio.selectOnly(id) }
                studio.beginLiveEdit()
                return Dictionary(uniqueKeysWithValues:
                    studio.regions.filter { studio.selected.contains($0.id) }
                        .map { ($0.id, $0.rect) })
            },
            onMoveChanged: { originals, dx, dy in
                studio.moveLive(originals: originals, dx: dx, dy: dy)
            },
            onResizeBegan: { _ in studio.beginLiveEdit() },
            onResizeChanged: { id, corner, pt in
                studio.resizeLive(id, corner: corner, to: pt)
            })
        .frame(height: 330)
        .background(Color.secondary.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.3)))
        .environment(\.layoutDirection, .leftToRight)
    }

    private func approvedRects(for s: ShieldSuggestion)
        -> [(offset: Int, rect: CGRect)] {
        (located[s.finding.text] ?? [])
            .filter { $0.pageIndex == pageIndex }
            .enumerated()
            .map { (offset: $0.offset,
                    rect: SensitiveShield.padded($0.element.rect)) }
    }

    // MARK: Suggestions & audit

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l.s("اقتراحات الاكتشاف", "Detection suggestions")).font(.headline)
                Spacer()
                Menu(l.s("قالب", "Template")) {
                    ForEach(ShieldTemplate.allCases, id: \.self) { t in
                        Button(t.title(l)) {
                            for i in suggestions.indices
                            where suggestions[i].located && t.matches(suggestions[i].finding.kind) {
                                suggestions[i].status = .approved
                            }
                        }
                    }
                }.font(.caption)
            }
            if suggestions.isEmpty {
                Label(l.s("لا اقتراحات. راجع المستند بنفسك وحدد يدوياً عند الحاجة.",
                          "No suggestions. Review it yourself and mark manually if needed."),
                      systemImage: "checkmark.shield").foregroundStyle(Theme.success)
            }
            ForEach(suggestions) { s in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(s.finding.kind.title(l)) — \(Int(s.confidence * 100))٪")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(s.finding.text).font(.body.monospaced())
                        if !s.located {
                            Text(l.s("بلا موضع دقيق: حدده يدوياً على الصفحة",
                                     "No precise location: mark it manually on the page"))
                                .font(.caption2).foregroundStyle(Theme.warning)
                        }
                    }
                    Spacer()
                    Button(l.s("اعتماد", "Approve")) { setStatus(s.id, .approved) }
                        .buttonStyle(.borderedProminent)
                        .tint(s.status == .approved ? Theme.success : Theme.sky)
                    Button(l.s("تجاهل", "Ignore")) { setStatus(s.id, .ignored) }
                        .buttonStyle(.bordered)
                        .tint(s.status == .ignored ? Theme.danger : .gray)
                }
                .padding(10).card()
                .onTapGesture {
                    if let page = located[s.finding.text]?.first?.pageIndex {
                        pageIndex = page
                    }
                }
            }
        }
    }

    private var auditSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(l.s("فحص الخصوصية", "Privacy Audit")).font(.headline)
            Text(l.s("فحص مساعد وقد لا يكتشف كل شيء؛ راجع كل الصفحات قبل المشاركة.",
                     "An assistive check that may miss things; review every page before sharing."))
                .font(.caption).foregroundStyle(.secondary)
            if audit.isEmpty {
                Label(l.s("لا ملاحظات", "No findings"), systemImage: "checkmark.shield")
                    .foregroundStyle(Theme.success)
            }
            ForEach(audit) { issue in
                Button {
                    if let page = issue.pageIndex { pageIndex = page }
                } label: {
                    HStack {
                        Image(systemName: issue.severity == .critical
                              ? "exclamationmark.triangle.fill" : "info.circle")
                            .foregroundStyle(issue.severity == .critical
                                             ? Theme.danger : Theme.warning)
                        Text(issue.title(l)).font(.subheadline)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        if issue.pageIndex != nil {
                            Text(l.s("صفحة \((issue.pageIndex ?? 0) + 1)",
                                     "Page \((issue.pageIndex ?? 0) + 1)"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.buttonStyle(.plain)
            }
        }
    }

    private func setStatus(_ id: UUID, _ status: SuggestionStatus) {
        // Approve/ignore the whole same-value group together.
        guard let target = suggestions.first(where: { $0.id == id }) else { return }
        let group = SensitiveShield.groupedFindingIDs(
            for: target.finding, findings: suggestions.map(\.finding), located: located)
        for i in suggestions.indices where group.contains(suggestions[i].id) {
            suggestions[i].status = status
        }
    }

    // MARK: Scan / session / export

    private func scan(_ picked: ScanDocument) async {
        working = true; defer { working = false }
        suggestions = []; located = [:]; studio = ShieldStudioState()
        pageIndex = 0; audit = []; zoomLevel = 1
        guard let data = store.data(for: picked) else { return }
        pages = PDFService.pageImages(from: data, maxDimension: PDFService.previewMaxDimension(pageCount: PDFService.pageCount(of: data)))
        let layer = PDFService.extractText(from: data)
        let ocr = await PDFService.ocrText(of: data)
        let text = [picked.ocrText, layer, ocr]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
        let findings = SensitiveShield.dedupedFindings(SensitiveShield.detect(in: text))
        let result = await PDFService.locate(findings: findings, in: data)
        located = result.located
        // Pending by default: user approval required. Restore prior
        // decisions/regions from the autosaved session if present.
        let session = ShieldSessionStore.load(documentID: picked.id)
        suggestions = findings.map { f in
            var s = ShieldSuggestion(finding: f, located: located[f.text]?.isEmpty == false)
            if let prior = session?.decisions[ShieldSession.decisionKey(kind: f.kind, text: f.text)] {
                s.status = prior
            }
            return s
        }
        if let session {
            studio.regions = session.regions
            pageIndex = min(session.pageIndex, max(0, pages.count - 1))
            color = session.color
        }
        refreshAudit(data: data)
    }

    private func refreshAudit(data: Data) {
        var pagesByID: [UUID: Int] = [:]
        for s in suggestions {
            if let page = located[s.finding.text]?.first?.pageIndex { pagesByID[s.id] = page }
        }
        audit = PrivacyAudit.build(suggestions: suggestions, locatedPages: pagesByID,
                                   info: PDFService.structureInfo(of: data))
    }

    private func saveSession() {
        guard let doc else { return }
        var decisions: [String: SuggestionStatus] = [:]
        for s in suggestions {
            decisions[ShieldSession.decisionKey(kind: s.finding.kind, text: s.finding.text)] = s.status
        }
        ShieldSessionStore.save(ShieldSession(
            documentID: doc.id, regions: studio.regions, decisions: decisions,
            pageIndex: pageIndex, color: color, savedAt: Date()))
    }

    private func export() {
        guard doc != nil, !working else { return }
        let approved = suggestions.filter { $0.status == .approved }
        if approved.contains(where: { !$0.located }) {
            message = l.s("اقتراح معتمد بلا موضع دقيق؛ حدده يدوياً أو تجاهله قبل الحفظ.",
                          "An approved suggestion has no precise location; mark it manually or ignore it before saving.")
            return
        }
        // Warn before saving while sensitive values are still
        // visible and uncovered; the user can go back and redact
        // them manually or approve the suggestions first.
        let visible = unredactedSuggestions
        if !visible.isEmpty {
            saveWarning = visible
            return
        }
        performExport()
    }

    private func performExport() {
        guard let doc, let data = store.data(for: doc), !working else { return }
        let approved = suggestions.filter { $0.status == .approved }
        working = true
        Task {
            defer { working = false; saveProgress = nil }
            var rects: [PDFService.LocatedRect] = studio.regions.map(\.locatedRect)
            var values: [String] = []
            for s in approved {
                values.append(s.finding.text)
                rects += (located[s.finding.text] ?? []).map {
                    .init(pageIndex: $0.pageIndex,
                          rect: SensitiveShield.padded($0.rect),
                          colorRaw: color.rawValue)
                }
            }
            // Irreversible: rasterized pages, color burned into pixels,
            // no text/OCR/annotation layer, empty metadata, then OCR
            // repair-loop verification. Original untouched.
            guard let out = await PDFService.redactWithRepair(
                pdf: data, values: Array(Set(values)), rects: rects,
                progress: { page, total in
                    Task { @MainActor in saveProgress = (page, total) }
                }) else {
                message = l.s("فشل التحقق من النسخة المحمية، فلم تُحفظ.",
                              "Verification of the protected copy failed, so it was not saved.")
                return
            }
            let copy = store.importPDF(data: out, title: doc.title + l.s(" (محمي)", " (Protected)"))
            store.update(copy.id) { $0.notes = SensitiveShield.originalMarker(doc.id) }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(copy.title + ".pdf")
            try? out.write(to: url)
            exportedURL = url
            refreshAudit(data: data)
            message = l.s("حُفظت نسخة محمية منفصلة والأصلي لم يتغير. صفحات مصورة دون نص قابل للاستخراج، وتم التحقق قبل الحفظ.",
                          "Separate protected copy saved; original unchanged. Image-only pages with no extractable text, verified before saving.")
        }
    }
}

// MARK: - Canvas (isolated UIScrollView zoom/pan)
// Pinch zoom and two-finger pan are handled by a real UIScrollView
// that contains ONLY the page. The surrounding SwiftUI interface
// never scales or moves. One finger draws / moves / resizes marks
// live under the finger, in normalized page coordinates.
private struct ShieldCanvasScrollView: UIViewRepresentable {
    var image: UIImage
    var pageIndex: Int
    var approvedRects: [CGRect]
    var regions: [ShieldRegion]
    var selected: Set<UUID>
    @Binding var zoomLevel: CGFloat
    var onDrawEnded: (CGRect) -> Void
    var onTapRegion: (UUID?) -> Void
    var onMoveBegan: (UUID) -> [UUID: CGRect]
    var onMoveChanged: ([UUID: CGRect], Double, Double) -> Void
    var onResizeBegan: (UUID) -> Void
    var onResizeChanged: (UUID, ShieldCorner, CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIScrollView {
        let sv = CenteringScrollView()
        sv.delegate = context.coordinator
        sv.minimumZoomScale = 1
        sv.maximumZoomScale = 5
        sv.bouncesZoom = true
        sv.showsHorizontalScrollIndicator = false
        sv.showsVerticalScrollIndicator = false
        sv.backgroundColor = .clear
        sv.clipsToBounds = true
        // Two fingers pan/zoom the page; one finger is for marking.
        sv.panGestureRecognizer.minimumNumberOfTouches = 2
        sv.panGestureRecognizer.maximumNumberOfTouches = 2
        sv.delaysContentTouches = false
        sv.canCancelContentTouches = true
        let content = ShieldCanvasContentView()
        content.backgroundColor = .white
        content.isMultipleTouchEnabled = true
        sv.addSubview(content)
        context.coordinator.scrollView = sv
        context.coordinator.content = content
        return sv
    }

    func updateUIView(_ sv: UIScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        guard let content = c.content else { return }
        content.config = self
        if c.pageIndex != pageIndex {
            c.pageIndex = pageIndex
            sv.setZoomScale(1, animated: false)
            c.needsFit = true
        }
        c.fitIfNeeded()
        content.setNeedsDisplay()
        if abs(sv.zoomScale - zoomLevel) > 0.01, !c.isPinching {
            sv.setZoomScale(zoomLevel, animated: true)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: ShieldCanvasScrollView
        weak var scrollView: UIScrollView?
        weak var content: ShieldCanvasContentView?
        var pageIndex = -1
        var needsFit = true
        var isPinching = false
        private var fittedBounds: CGSize = .zero
        private var fittedImageSize: CGSize = .zero

        init(_ parent: ShieldCanvasScrollView) { self.parent = parent }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            isPinching = true
        }
        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?,
                                     atScale scale: CGFloat) {
            isPinching = false
            parent.zoomLevel = scale
        }
        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? CenteringScrollView)?.centerContent()
            content?.setNeedsDisplay()
        }

        func fitIfNeeded() {
            guard let sv = scrollView, let content else { return }
            let bounds = sv.bounds.size
            guard bounds.width > 10, bounds.height > 10 else { return }
            let img = parent.image.size
            if !needsFit, fittedBounds == bounds, fittedImageSize == img { return }
            needsFit = false
            fittedBounds = bounds
            fittedImageSize = img
            let fit = ShieldCanvasTransform.fitSize(image: img, viewport: bounds)
            sv.setZoomScale(1, animated: false)
            content.frame = CGRect(origin: .zero, size: fit)
            sv.contentSize = fit
            sv.contentOffset = .zero
            (sv as? CenteringScrollView)?.centerContent()
            content.setNeedsDisplay()
        }
    }

    final class CenteringScrollView: UIScrollView {
        override func layoutSubviews() {
            super.layoutSubviews()
            centerContent()
        }
        func centerContent() {
            guard let content = subviews.first(where: { $0 is ShieldCanvasContentView })
            else { return }
            let x = max(0, (bounds.width - content.frame.width) / 2)
            let y = max(0, (bounds.height - content.frame.height) / 2)
            contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        }
    }
}

private final class ShieldCanvasContentView: UIView {
    var config: ShieldCanvasScrollView?
    private enum Mode {
        case idle
        case pendingDraw(start: CGPoint, norm: CGPoint)
        case drawing(norm: CGPoint)
        case pendingMove(id: UUID, start: CGPoint, norm: CGPoint)
        case moving(originals: [UUID: CGRect], norm: CGPoint)
        case resizing(id: UUID, corner: ShieldCorner)
    }
    private var mode: Mode = .idle
    private var dragRect: CGRect?

    private func norm(_ p: CGPoint) -> CGPoint {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        return CGPoint(x: min(max(p.x / bounds.width, 0), 1),
                       y: min(max(p.y / bounds.height, 0), 1))
    }
    private func denorm(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * bounds.width, y: r.minY * bounds.height,
               width: r.width * bounds.width, height: r.height * bounds.height)
    }

    override func draw(_ rect: CGRect) {
        guard let c = config, let ctx = UIGraphicsGetCurrentContext() else { return }
        c.image.draw(in: bounds)
        ctx.setFillColor(UIColor.black.withAlphaComponent(0.88).cgColor)
        for r in c.approvedRects { ctx.fill(denorm(r)) }
        // Counter-scale against zoom: border and corner dots keep a
        // constant small screen size however far the page is zoomed,
        // so they never become bubbles covering the value.
        let zoom = max(superview?.transform.a ?? 1, 0.5)
        for region in c.regions {
            let r = denorm(region.rect)
            // Opaque solid fill in preview too: the value underneath
            // is fully hidden, exactly as in the exported copy.
            ctx.setFillColor(region.color.uiColor.withAlphaComponent(1).cgColor)
            ctx.fill(r)
            if c.selected.contains(region.id) {
                ctx.setStrokeColor(UIColor.systemBlue.cgColor)
                ctx.setLineWidth(1.5 / zoom)
                ctx.stroke(r)
                if c.selected.count == 1 {
                    let d = 7 / zoom
                    for corner in ShieldCorner.allCases {
                        let p = corner.point(in: region.rect)
                        let center = CGPoint(x: p.x * bounds.width, y: p.y * bounds.height)
                        let dot = CGRect(x: center.x - d / 2, y: center.y - d / 2,
                                         width: d, height: d)
                        ctx.setFillColor(UIColor.systemBlue.cgColor)
                        ctx.fillEllipse(in: dot)
                    }
                }
            }
        }
        if let dragRect {
            let r = denorm(dragRect)
            ctx.setFillColor(UIColor.black.withAlphaComponent(1).cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(UIColor.systemBlue.cgColor)
            ctx.setLineWidth(1.5 / zoom)
            ctx.stroke(r)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // A second finger means pinch/two-finger pan in the scroll
        // view: abandon any one-finger draw/move/resize at once.
        if (event?.allTouches?.count ?? touches.count) > 1 {
            mode = .idle; dragRect = nil; setNeedsDisplay(); return
        }
        guard let c = config, touches.count == 1,
              let p = touches.first?.location(in: self) else { return }
        let n = norm(p)
        if c.selected.count == 1,
           let region = c.regions.first(where: { c.selected.contains($0.id) }) {
            // Nearest of the 8 handles (4 corners + 4 edges) wins,
            // hit area in screen points, independent of zoom.
            let zoom = superview?.transform.a ?? 1
            var best: (ShieldCorner, CGFloat)?
            for corner in ShieldCorner.allCases {
                let hp = corner.point(in: region.rect)
                let view = CGPoint(x: hp.x * bounds.width, y: hp.y * bounds.height)
                let d = hypot(p.x - view.x, p.y - view.y)
                // Small grab zone around the dot only: touching the
                // inside of the redaction always moves it, anywhere.
                if d <= 16 / max(zoom, 0.5), best == nil || d < best!.1 {
                    best = (corner, d)
                }
            }
            if let best {
                c.onResizeBegan(region.id)
                mode = .resizing(id: region.id, corner: best.0)
                return
            }
        }
        if let hit = c.regions.last(where: { $0.rect.contains(n) }) {
            mode = .pendingMove(id: hit.id, start: p, norm: n)
        } else {
            mode = .pendingDraw(start: p, norm: n)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard (event?.allTouches?.count ?? 1) == 1,
              let c = config, let p = touches.first?.location(in: self) else { return }
        let n = norm(p)
        switch mode {
        case .pendingDraw(let start, let startNorm):
            if hypot(p.x - start.x, p.y - start.y) > 3 {
                mode = .drawing(norm: startNorm)
                updateDrag(from: startNorm, to: n)
            }
        case .drawing(let startNorm):
            updateDrag(from: startNorm, to: n)
        case .pendingMove(let id, let start, let startNorm):
            if hypot(p.x - start.x, p.y - start.y) > 3 {
                let originals = c.onMoveBegan(id)
                mode = .moving(originals: originals, norm: startNorm)
                c.onMoveChanged(originals, n.x - startNorm.x, n.y - startNorm.y)
            }
        case .moving(let originals, let startNorm):
            c.onMoveChanged(originals, n.x - startNorm.x, n.y - startNorm.y)
        case .resizing(let id, let corner):
            c.onResizeChanged(id, corner, n)
        case .idle:
            break
        }
    }

    private func updateDrag(from s: CGPoint, to n: CGPoint) {
        dragRect = CGRect(x: min(s.x, n.x), y: min(s.y, n.y),
                          width: abs(n.x - s.x), height: abs(n.y - s.y))
        setNeedsDisplay()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, cancelled: false)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, cancelled: true)
    }
    private func finish(_ touches: Set<UITouch>, cancelled: Bool) {
        guard let c = config else { mode = .idle; return }
        defer { mode = .idle; dragRect = nil; setNeedsDisplay() }
        if cancelled { return }
        switch mode {
        case .drawing:
            if let dragRect { c.onDrawEnded(dragRect) }
        case .pendingDraw:
            c.onTapRegion(nil)
        case .pendingMove(let id, _, _):
            c.onTapRegion(id)
        default:
            break
        }
    }
}
