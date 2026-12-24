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
    @State private var zoom: CGFloat = 1
    @State private var working = false
    @State private var message: String?
    @State private var audit: [PrivacyIssue] = []
    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var movingID: UUID?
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
            Button { zoom = max(1, zoom - 0.5) } label: { Image(systemName: "minus.magnifyingglass") }
            Button { zoom = min(4, zoom + 0.5) } label: { Image(systemName: "plus.magnifyingglass") }
        }.font(.title3)
    }

    private var pageBar: some View {
        HStack {
            Button { pageIndex = max(0, pageIndex - 1) } label: {
                Image(systemName: "chevron.backward") }.disabled(pageIndex == 0)
            Spacer()
            Text(l.s("صفحة \(pageIndex + 1) من \(pages.count)",
                     "Page \(pageIndex + 1) of \(pages.count)")).font(.caption)
            Spacer()
            Button { pageIndex = min(pages.count - 1, pageIndex + 1) } label: {
                Image(systemName: "chevron.forward") }
                .disabled(pageIndex >= pages.count - 1)
        }
    }

    // MARK: Preview with manual editing

    private var preview: some View {
        GeometryReader { geo in
            canvas(width: geo.size.width)
        }
        .frame(height: 360)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.3)))
    }

    @ViewBuilder
    private func canvas(width baseW: CGFloat) -> some View {
        let img: UIImage = pages[min(pageIndex, pages.count - 1)]
        let baseH: CGFloat = baseW * img.size.height / max(img.size.width, 1)
        let w: CGFloat = baseW * zoom
        let h: CGFloat = baseH * zoom
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                Image(uiImage: img).resizable().frame(width: w, height: h)
                approvedOverlay(w: w, h: h)
                regionsOverlay(w: w, h: h)
                dragOverlay(w: w, h: h)
            }
            .frame(width: w, height: h)
            .environment(\.layoutDirection, .leftToRight)
            .gesture(canvasGesture(w: w, h: h))
        }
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
            .onTapGesture { studio.toggleSelect(region.id) }
        if isSel && studio.selected.count == 1 {
            Circle().fill(Theme.sky).frame(width: 22, height: 22)
                .offset(x: r.maxX * w - 11, y: r.maxY * h - 11)
                .gesture(DragGesture().onEnded { v in
                    studio.resize(region.id, toBottomRight: CGPoint(
                        x: (r.maxX * w + v.translation.width) / w,
                        y: (r.maxY * h + v.translation.height) / h))
                })
        }
    }

    @ViewBuilder
    private func dragOverlay(w: CGFloat, h: CGFloat) -> some View {
        if let s = dragStart, let c = dragCurrent, movingID == nil {
            Rectangle().fill(Color.black.opacity(0.6))
                .frame(width: abs(c.x - s.x) * w, height: abs(c.y - s.y) * h)
                .offset(x: min(s.x, c.x) * w, y: min(s.y, c.y) * h)
        }
    }

    private func canvasGesture(w: CGFloat, h: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                let p = CGPoint(x: v.location.x / w, y: v.location.y / h)
                if dragStart == nil {
                    dragStart = p
                    if let hit = studio.regions(onPage: pageIndex).last(where: {
                        $0.rect.contains(p) }) {
                        movingID = hit.id
                        if !studio.selected.contains(hit.id) {
                            studio.selectOnly(hit.id)
                        }
                    }
                }
                dragCurrent = p
            }
            .onEnded { v in
                defer { dragStart = nil; dragCurrent = nil; movingID = nil }
                guard let s = dragStart else { return }
                let p = CGPoint(x: v.location.x / w, y: v.location.y / h)
                if movingID != nil {
                    studio.moveSelected(dx: p.x - s.x, dy: p.y - s.y)
                } else {
                    let rect = CGRect(x: min(s.x, p.x), y: min(s.y, p.y),
                                      width: abs(p.x - s.x),
                                      height: max(abs(p.y - s.y), 0.02))
                    if rect.width > 0.01 {
                        studio.add(pageIndex: pageIndex, rect: rect, color: color)
                    }
                }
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
        pageIndex = 0; audit = []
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
