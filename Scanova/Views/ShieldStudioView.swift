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
    @State private var transform = ShieldCanvasTransform()
    @State private var working = false
    @State private var message: String?
    @State private var audit: [PrivacyIssue] = []
    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var exportedURL: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Button { pickDoc = true } label: {
                    Label(doc?.title ?? l.s("اختر مستنداً للحماية", "Choose a document to protect"),
                          systemImage: "shield.lefthalf.filled")
                }
                Text(l.s("الاكتشاف يقترح فقط؛ لن يُحجب أي شيء إلا بموافقتك أو بتحديدك اليدوي.",
                         "Detection only suggests; nothing is redacted without your approval or your own manual marking."))
                    .font(.caption).foregroundStyle(.secondary)
                if working {
                    HStack { ProgressView()
                        Text(l.s("جارٍ الفحص…", "Scanning…")) }
                }
                if !pages.isEmpty {
                    toolbar
                    Text(l.s("قرّب بإصبعين للتكبير، ومرّر بإصبعين فوق وتحت ويمين ويسار للتحريك. واسحب بإصبع واحد للتظليل، واسحب زاوية التظليل لتكبيره أو تصغيره.",
                             "Pinch with two fingers to zoom, drag with two fingers up, down, left and right to move. Drag with one finger to mark, and drag a corner of a mark to enlarge or shrink it."))
                        .font(.caption).foregroundStyle(.secondary)
                    preview
                    pageBar
                }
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
            }.padding(16)
        }
        .navigationTitle(l.s("استوديو الحماية الذكي", "Smart Shield Studio"))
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
        .onChange(of: studio.regions) { _, _ in saveSession() }
        .onChange(of: suggestions.map(\.status)) { _, _ in saveSession() }
    }

    private var canExport: Bool {
        !studio.regions.isEmpty
            || suggestions.contains { $0.status == .approved && $0.located }
    }

    // MARK: Toolbar / pages

    private var toolbar: some View {
        HStack(spacing: 16) {
            Button { studio.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!studio.canUndo)
            Button { studio.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!studio.canRedo)
            Button { studio.duplicateSelected() } label: { Image(systemName: "plus.square.on.square") }
                .disabled(studio.selected.isEmpty)
            Button(role: .destructive) { studio.deleteSelected() } label: {
                Image(systemName: "trash") }
                .disabled(studio.selected.isEmpty)
            Menu {
                ForEach(ShieldColor.allCases, id: \.self) { c in
                    Button(c.title(l)) { color = c; studio.recolorSelected(c) }
                }
            } label: { Image(systemName: "paintpalette") }
            Spacer()
            Button { transform = ShieldCanvasTransform(zoom: max(1, transform.zoom - 0.5), offset: transform.offset) } label: { Image(systemName: "minus.magnifyingglass") }
            Button { transform = ShieldCanvasTransform(zoom: min(5, transform.zoom + 0.5), offset: transform.offset) } label: { Image(systemName: "plus.magnifyingglass") }
        }.font(.title3)
    }

    private var pageBar: some View {
        HStack {
            Button { pageIndex = max(0, pageIndex - 1); transform = ShieldCanvasTransform() } label: {
                Image(systemName: "chevron.backward") }.disabled(pageIndex == 0)
            Spacer()
            Text(l.s("صفحة \(pageIndex + 1) من \(pages.count)",
                     "Page \(pageIndex + 1) of \(pages.count)")).font(.caption)
            Spacer()
            Button { pageIndex = min(pages.count - 1, pageIndex + 1); transform = ShieldCanvasTransform() } label: {
                Image(systemName: "chevron.forward") }
                .disabled(pageIndex >= pages.count - 1)
        }
    }

    // MARK: Preview with manual editing

    private var preview: some View {
        GeometryReader { geo in
            canvas(viewport: geo.size)
        }
        .frame(height: 460)
        .background(Color.secondary.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.3)))
    }

    @ViewBuilder
    private func canvas(viewport: CGSize) -> some View {
        let img: UIImage = pages[min(pageIndex, pages.count - 1)]
        // Aspect-fit: the whole page is visible at zoom 1, never half cut.
        let fit = ShieldCanvasTransform.fitSize(image: img.size, viewport: viewport)
        let t = transform.clamped(fit: fit, viewport: viewport)
        let content = t.contentSize(fit: fit)
        let origin = t.origin(fit: fit, viewport: viewport)
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Image(uiImage: img).resizable()
                    .frame(width: content.width, height: content.height)
                approvedOverlay(w: content.width, h: content.height)
                regionsOverlay(w: content.width, h: content.height)
                dragOverlay(w: content.width, h: content.height)
            }
            .frame(width: content.width, height: content.height)
            .offset(x: origin.x, y: origin.y)
            ShieldCanvasTouchView(
                transform: t, fit: fit, viewport: viewport,
                regions: studio.regions(onPage: pageIndex),
                selected: studio.selected,
                onTransform: { transform = $0 },
                onDrawChanged: { s, c in dragStart = s; dragCurrent = c },
                onDrawEnded: { rect in
                    dragStart = nil; dragCurrent = nil
                    if let rect, rect.width > 0.01 {
                        studio.add(pageIndex: pageIndex, rect: rect, color: color)
                    }
                },
                onTapRegion: { id in
                    if let id { studio.toggleSelect(id) }
                    else { studio.selectOnly(nil) }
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
                onResizeChanged: { id, corner, p in
                    studio.resizeLive(id, corner: corner, to: p)
                })
        }
        .frame(width: viewport.width, height: viewport.height)
        .environment(\.layoutDirection, .leftToRight)
    }

    @ViewBuilder
    private func approvedOverlay(w: CGFloat, h: CGFloat) -> some View {
        ForEach(suggestions.filter { $0.status == .approved }, id: \.id) { s in
            ForEach(approvedRects(for: s), id: \.offset) { item in
                Rectangle().fill(Color.black.opacity(0.85))
                    .frame(width: item.rect.width * w, height: item.rect.height * h)
                    .offset(x: item.rect.minX * w, y: item.rect.minY * h)
            }
        }
    }

    private func approvedRects(for s: ShieldSuggestion)
        -> [(offset: Int, rect: CGRect)] {
        (located[s.finding.text] ?? [])
            .filter { $0.pageIndex == pageIndex }
            .enumerated()
            .map { (offset: $0.offset,
                    rect: SensitiveShield.expandedForCoverage($0.element.rect,
                                                              value: s.finding.text)) }
    }

    @ViewBuilder
    private func regionsOverlay(w: CGFloat, h: CGFloat) -> some View {
        ForEach(studio.regions(onPage: pageIndex)) { region in
            regionView(region, w: w, h: h)
        }
    }

    @ViewBuilder
    private func regionView(_ region: ShieldRegion, w: CGFloat, h: CGFloat) -> some View {
        let r: CGRect = region.rect
        let isSel: Bool = studio.selected.contains(region.id)
        Rectangle()
            .fill(Color(uiColor: region.color.uiColor).opacity(0.9))
            .overlay(Rectangle().stroke(isSel ? Theme.sky : Color.clear, lineWidth: 2))
            .frame(width: r.width * w, height: r.height * h)
            .offset(x: r.minX * w, y: r.minY * h)
        if isSel && studio.selected.count == 1 {
            // Big visible corner handles; the touch layer gives each a
            // generous hit area so enlarging/shrinking is easy.
            ForEach(ShieldCorner.allCases, id: \.self) { corner in
                let p = corner.point(in: r)
                Circle().fill(Color.white)
                    .overlay(Circle().stroke(Theme.sky, lineWidth: 3))
                    .frame(width: 24, height: 24)
                    .offset(x: p.x * w - 12, y: p.y * h - 12)
            }
        }
    }

    @ViewBuilder
    private func dragOverlay(w: CGFloat, h: CGFloat) -> some View {
        if let s = dragStart, let c = dragCurrent {
            Rectangle().fill(Color.black.opacity(0.6))
                .overlay(Rectangle().stroke(Theme.sky, lineWidth: 2))
                .frame(width: abs(c.x - s.x) * w, height: abs(c.y - s.y) * h)
                .offset(x: min(s.x, c.x) * w, y: min(s.y, c.y) * h)
        }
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
        pageIndex = 0; audit = []; transform = ShieldCanvasTransform()
        guard let data = store.data(for: picked) else { return }
        pages = PDFService.pageImages(from: data, maxDimension: 1400)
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
        guard let doc, let data = store.data(for: doc), !working else { return }
        let approved = suggestions.filter { $0.status == .approved }
        if approved.contains(where: { !$0.located }) {
            message = l.s("اقتراح معتمد بلا موضع دقيق؛ حدده يدوياً أو تجاهله قبل الحفظ.",
                          "An approved suggestion has no precise location; mark it manually or ignore it before saving.")
            return
        }
        working = true
        Task {
            defer { working = false }
            var rects: [PDFService.LocatedRect] = studio.regions.map(\.locatedRect)
            var values: [String] = []
            for s in approved {
                values.append(s.finding.text)
                rects += (located[s.finding.text] ?? []).map {
                    .init(pageIndex: $0.pageIndex,
                          rect: SensitiveShield.expandedForCoverage($0.rect, value: s.finding.text),
                          colorRaw: color.rawValue)
                }
            }
            // Irreversible: rasterized pages, color burned into pixels,
            // no text/OCR/annotation layer, empty metadata, then OCR
            // repair-loop verification. Original untouched.
            guard let out = await PDFService.redactWithRepair(
                pdf: data, values: Array(Set(values)), rects: rects) else {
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

// MARK: - Canvas touch layer
// One finger: draw a mark / move a mark / drag a corner, all live
// under the finger. Two fingers: pinch to zoom around the fingers
// and drag up/down/left/right to pan. Raw touches (not SwiftUI
// gestures) so the outer ScrollView never steals the drag and
// one- vs two-finger modes switch cleanly mid-touch.
private struct ShieldCanvasTouchView: UIViewRepresentable {
    var transform: ShieldCanvasTransform
    var fit: CGSize
    var viewport: CGSize
    var regions: [ShieldRegion]
    var selected: Set<UUID>
    var onTransform: (ShieldCanvasTransform) -> Void
    var onDrawChanged: (CGPoint, CGPoint) -> Void
    var onDrawEnded: (CGRect?) -> Void
    var onTapRegion: (UUID?) -> Void
    var onMoveBegan: (UUID) -> [UUID: CGRect]
    var onMoveChanged: ([UUID: CGRect], Double, Double) -> Void
    var onResizeBegan: (UUID) -> Void
    var onResizeChanged: (UUID, ShieldCorner, CGPoint) -> Void

    func makeUIView(context: Context) -> TouchView {
        let v = TouchView()
        v.backgroundColor = .clear
        v.isMultipleTouchEnabled = true
        return v
    }
    func updateUIView(_ v: TouchView, context: Context) {
        v.config = self
    }

    final class TouchView: UIView {
        var config: ShieldCanvasTouchView?
        private enum Mode {
            case idle
            case pendingDraw(start: CGPoint, startNorm: CGPoint)
            case drawing(startNorm: CGPoint)
            case pendingMove(id: UUID, start: CGPoint, startNorm: CGPoint)
            case moving(originals: [UUID: CGRect], startNorm: CGPoint)
            case resizing(id: UUID, corner: ShieldCorner)
            case twoFinger(start: ShieldCanvasTransform, doc: CGPoint,
                           mid: CGPoint, distance: CGFloat)
        }
        private var mode: Mode = .idle
        private var touches: [ObjectIdentifier: CGPoint] = [:]

        private func norm(_ p: CGPoint) -> CGPoint {
            guard let c = config else { return .zero }
            let n = c.transform.normalized(p, fit: c.fit, viewport: c.viewport)
            return CGPoint(x: min(max(n.x, 0), 1), y: min(max(n.y, 0), 1))
        }
        private func setAncestorScroll(_ enabled: Bool) {
            var v: UIView? = superview
            while let cur = v {
                if let sv = cur as? UIScrollView { sv.isScrollEnabled = enabled; return }
                v = cur.superview
            }
        }

        override func touchesBegan(_ ts: Set<UITouch>, with event: UIEvent?) {
            guard let c = config else { return }
            setAncestorScroll(false)
            for t in ts { touches[ObjectIdentifier(t)] = t.location(in: self) }
            if touches.count >= 2 {
                // Second finger: abandon any one-finger draw, keep any
                // live move/resize already applied, switch to pan/zoom.
                if case .drawing = mode { c.onDrawEnded(nil) }
                if case .pendingDraw = mode { c.onDrawEnded(nil) }
                let pts = Array(touches.values.prefix(2))
                let mid = CGPoint(x: (pts[0].x + pts[1].x) / 2,
                                  y: (pts[0].y + pts[1].y) / 2)
                mode = .twoFinger(
                    start: c.transform,
                    doc: c.transform.normalized(mid, fit: c.fit, viewport: c.viewport),
                    mid: mid,
                    distance: max(hypot(pts[0].x - pts[1].x, pts[0].y - pts[1].y), 1))
                return
            }
            guard let p = ts.first?.location(in: self) else { return }
            let n = norm(p)
            // Corner handles first (single selection), generous hit area.
            if c.selected.count == 1,
               let region = c.regions.first(where: { c.selected.contains($0.id) }) {
                for corner in ShieldCorner.allCases {
                    let hp = c.transform.viewportPoint(
                        corner.point(in: region.rect), fit: c.fit, viewport: c.viewport)
                    if hypot(p.x - hp.x, p.y - hp.y) <= 30 {
                        c.onResizeBegan(region.id)
                        mode = .resizing(id: region.id, corner: corner)
                        return
                    }
                }
            }
            if let hit = c.regions.last(where: { $0.rect.contains(n) }) {
                mode = .pendingMove(id: hit.id, start: p, startNorm: n)
            } else {
                mode = .pendingDraw(start: p, startNorm: n)
            }
        }

        override func touchesMoved(_ ts: Set<UITouch>, with event: UIEvent?) {
            guard let c = config else { return }
            for t in ts { touches[ObjectIdentifier(t)] = t.location(in: self) }
            switch mode {
            case .twoFinger(let start, let doc, _, let startDist):
                let pts = Array(touches.values.prefix(2))
                guard pts.count == 2 else { return }
                let mid = CGPoint(x: (pts[0].x + pts[1].x) / 2,
                                  y: (pts[0].y + pts[1].y) / 2)
                let dist = max(hypot(pts[0].x - pts[1].x, pts[0].y - pts[1].y), 1)
                c.onTransform(start.zoomed(
                    to: start.zoom * dist / startDist, docPoint: doc, anchor: mid,
                    fit: c.fit, viewport: c.viewport))
            case .pendingDraw(let start, let startNorm):
                guard let p = ts.first?.location(in: self) else { return }
                if hypot(p.x - start.x, p.y - start.y) > 4 {
                    mode = .drawing(startNorm: startNorm)
                    c.onDrawChanged(startNorm, norm(p))
                }
            case .drawing(let startNorm):
                guard let p = ts.first?.location(in: self) else { return }
                c.onDrawChanged(startNorm, norm(p))
            case .pendingMove(let id, let start, let startNorm):
                guard let p = ts.first?.location(in: self) else { return }
                if hypot(p.x - start.x, p.y - start.y) > 4 {
                    let originals = c.onMoveBegan(id)
                    mode = .moving(originals: originals, startNorm: startNorm)
                    let n = norm(p)
                    c.onMoveChanged(originals, n.x - startNorm.x, n.y - startNorm.y)
                }
            case .moving(let originals, let startNorm):
                guard let p = ts.first?.location(in: self) else { return }
                let n = norm(p)
                c.onMoveChanged(originals, n.x - startNorm.x, n.y - startNorm.y)
            case .resizing(let id, let corner):
                guard let p = ts.first?.location(in: self) else { return }
                c.onResizeChanged(id, corner, norm(p))
            case .idle:
                break
            }
        }

        override func touchesEnded(_ ts: Set<UITouch>, with event: UIEvent?) {
            finish(ts, cancelled: false)
        }
        override func touchesCancelled(_ ts: Set<UITouch>, with event: UIEvent?) {
            finish(ts, cancelled: true)
        }

        private func finish(_ ts: Set<UITouch>, cancelled: Bool) {
            guard let c = config else { return }
            for t in ts { touches.removeValue(forKey: ObjectIdentifier(t)) }
            if case .twoFinger = mode {
                if touches.isEmpty { mode = .idle; setAncestorScroll(true) }
                return
            }
            guard touches.isEmpty else { return }
            defer { mode = .idle; setAncestorScroll(true) }
            switch mode {
            case .drawing(let startNorm):
                guard !cancelled, let p = ts.first?.location(in: self) else {
                    c.onDrawEnded(nil); return
                }
                let n = norm(p)
                c.onDrawEnded(CGRect(x: min(startNorm.x, n.x),
                                     y: min(startNorm.y, n.y),
                                     width: abs(n.x - startNorm.x),
                                     height: max(abs(n.y - startNorm.y), 0.015)))
            case .pendingDraw:
                if !cancelled { c.onTapRegion(nil) }
            case .pendingMove(let id, _, _):
                if !cancelled { c.onTapRegion(id) }
            default:
                break
            }
        }
    }
}
