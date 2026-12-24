import Foundation
import UIKit

// MARK: - Smart Shield Studio core
// Detection only SUGGESTS. Nothing is redacted until the user approves
// a suggestion or draws a region. All geometry is normalized document
// coordinates (0...1, top-left), independent of screen size / zoom.

enum ShieldColor: String, Codable, CaseIterable {
    case black, white, gray, navy
    var uiColor: UIColor {
        switch self {
        case .black: return .black
        case .white: return .white
        case .gray: return UIColor(white: 0.35, alpha: 1)
        case .navy: return UIColor(red: 0.05, green: 0.10, blue: 0.25, alpha: 1)
        }
    }
    func title(_ l: L) -> String {
        switch self {
        case .black: return l.s("أسود", "Black")
        case .white: return l.s("أبيض", "White")
        case .gray: return l.s("رمادي", "Gray")
        case .navy: return l.s("كحلي", "Navy")
        }
    }
}

struct ShieldRegion: Identifiable, Equatable, Codable {
    var id = UUID()
    var pageIndex: Int
    var x: Double; var y: Double; var w: Double; var h: Double
    var color: ShieldColor = .black
    var rect: CGRect {
        get { CGRect(x: x, y: y, width: w, height: h) }
        set { x = newValue.minX; y = newValue.minY; w = newValue.width; h = newValue.height }
    }
    init(id: UUID = UUID(), pageIndex: Int, rect: CGRect, color: ShieldColor = .black) {
        self.id = id; self.pageIndex = pageIndex; self.color = color
        let c = ShieldStudioState.clamp(rect)
        x = c.minX; y = c.minY; w = c.width; h = c.height
    }
    var locatedRect: PDFService.LocatedRect {
        .init(pageIndex: pageIndex, rect: rect, colorRaw: color.rawValue)
    }
}

/// Editable region set with multi-selection and undo/redo.
/// Pure value type: every editing rule is unit-testable.
struct ShieldStudioState: Equatable {
    var regions: [ShieldRegion] = []
    var selected: Set<UUID> = []
    private var undoStack: [[ShieldRegion]] = []
    private var redoStack: [[ShieldRegion]] = []
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    static func clamp(_ r: CGRect) -> CGRect {
        let w = min(max(r.width, 0.01), 1), h = min(max(r.height, 0.008), 1)
        let x = min(max(r.minX, 0), 1 - w), y = min(max(r.minY, 0), 1 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }
    private mutating func checkpoint() { undoStack.append(regions); redoStack = [] }

    @discardableResult
    mutating func add(pageIndex: Int, rect: CGRect, color: ShieldColor) -> UUID {
        checkpoint()
        let region = ShieldRegion(pageIndex: pageIndex, rect: rect, color: color)
        regions.append(region); selected = [region.id]
        return region.id
    }
    mutating func toggleSelect(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }
    mutating func selectOnly(_ id: UUID?) { selected = id.map { [$0] } ?? [] }
    mutating func moveSelected(dx: Double, dy: Double) {
        guard !selected.isEmpty else { return }
        checkpoint()
        for i in regions.indices where selected.contains(regions[i].id) {
            regions[i].rect = Self.clamp(regions[i].rect.offsetBy(dx: dx, dy: dy))
        }
    }
    /// Resize one region from its bottom-right corner (drag handle).
    mutating func resize(_ id: UUID, toBottomRight p: CGPoint) {
        guard let i = regions.firstIndex(where: { $0.id == id }) else { return }
        checkpoint()
        let r = regions[i].rect
        regions[i].rect = Self.clamp(CGRect(x: r.minX, y: r.minY,
                                            width: p.x - r.minX, height: p.y - r.minY))
    }
    /// Checkpoint once at the start of a live finger drag; the live
    /// updates below then follow the finger without flooding undo.
    mutating func beginLiveEdit() { checkpoint() }
    /// Move selected regions to an absolute offset from where the
    /// drag started (originals captured by the caller), live.
    mutating func moveLive(originals: [UUID: CGRect], dx: Double, dy: Double) {
        for i in regions.indices {
            guard let orig = originals[regions[i].id] else { continue }
            regions[i].rect = Self.clamp(orig.offsetBy(dx: dx, dy: dy))
        }
    }
    /// Resize one region by dragging any corner to normalized point p, live.
    mutating func resizeLive(_ id: UUID, corner: ShieldCorner, to p: CGPoint) {
        guard let i = regions.firstIndex(where: { $0.id == id }) else { return }
        let r = regions[i].rect
        var minX = r.minX, minY = r.minY, maxX = r.maxX, maxY = r.maxY
        switch corner {
        case .topLeft: minX = p.x; minY = p.y
        case .topRight: maxX = p.x; minY = p.y
        case .bottomLeft: minX = p.x; maxY = p.y
        case .bottomRight: maxX = p.x; maxY = p.y
        case .top: minY = p.y
        case .bottom: maxY = p.y
        case .left: minX = p.x
        case .right: maxX = p.x
        }
        // Keep a usable minimum size; dragging past the opposite edge
        // stops at the minimum instead of flipping the region.
        if maxX - minX < 0.02 {
            if corner == .topLeft || corner == .bottomLeft || corner == .left { minX = maxX - 0.02 }
            else { maxX = minX + 0.02 }
        }
        if maxY - minY < 0.015 {
            if corner == .topLeft || corner == .topRight || corner == .top { minY = maxY - 0.015 }
            else { maxY = minY + 0.015 }
        }
        regions[i].rect = Self.clamp(CGRect(x: minX, y: minY,
                                            width: maxX - minX, height: maxY - minY))
    }
    mutating func deleteSelected() {
        guard !selected.isEmpty else { return }
        checkpoint()
        regions.removeAll { selected.contains($0.id) }; selected = []
    }
    /// Delete button: selected regions if any, otherwise the most
    /// recent region on the current page, so the button always
    /// deletes a visible mark instead of silently doing nothing.
    @discardableResult
    mutating func deleteSelectedOrLast(onPage page: Int) -> Bool {
        // Manual marks only, and only on the page being viewed:
        // approved detection shading is never deleted by this button.
        let selectedHere = regions.filter { selected.contains($0.id) && $0.pageIndex == page }
        if !selectedHere.isEmpty {
            checkpoint()
            regions.removeAll { selected.contains($0.id) && $0.pageIndex == page }
            selected = selected.intersection(Set(regions.map(\.id)))
            return true
        }
        guard let last = regions.last(where: { $0.pageIndex == page }) else { return false }
        checkpoint()
        regions.removeAll { $0.id == last.id }
        return true
    }
    mutating func duplicateSelected() {
        let copies = regions.filter { selected.contains($0.id) }
        guard !copies.isEmpty else { return }
        checkpoint()
        var newIDs: Set<UUID> = []
        for c in copies {
            let copy = ShieldRegion(pageIndex: c.pageIndex,
                                    rect: c.rect.offsetBy(dx: 0.03, dy: 0.03),
                                    color: c.color)
            regions.append(copy); newIDs.insert(copy.id)
        }
        selected = newIDs
    }
    mutating func recolorSelected(_ color: ShieldColor) {
        guard !selected.isEmpty else { return }
        checkpoint()
        for i in regions.indices where selected.contains(regions[i].id) {
            regions[i].color = color
        }
    }
    mutating func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(regions); regions = prev
        selected = selected.intersection(Set(regions.map(\.id)))
    }
    mutating func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(regions); regions = next
        selected = selected.intersection(Set(regions.map(\.id)))
    }
    func regions(onPage page: Int) -> [ShieldRegion] {
        regions.filter { $0.pageIndex == page }
    }
}

enum ShieldCorner: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
    case top, bottom, left, right
    func point(in r: CGRect) -> CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: r.minX, y: r.minY)
        case .topRight: return CGPoint(x: r.maxX, y: r.minY)
        case .bottomLeft: return CGPoint(x: r.minX, y: r.maxY)
        case .bottomRight: return CGPoint(x: r.maxX, y: r.maxY)
        case .top: return CGPoint(x: r.midX, y: r.minY)
        case .bottom: return CGPoint(x: r.midX, y: r.maxY)
        case .left: return CGPoint(x: r.minX, y: r.midY)
        case .right: return CGPoint(x: r.maxX, y: r.midY)
        }
    }
}

/// Canvas geometry for the Studio preview. The page is aspect-fit
/// fully inside the viewport at zoom 1 (never half cut off), pinch
/// zooms around the fingers, two-finger drag pans, and the pan is
/// clamped so the page can never be dragged out of reach.
struct ShieldCanvasTransform: Equatable {
    var zoom: CGFloat = 1
    var offset: CGSize = .zero   // translation from centered position
    static let minZoom: CGFloat = 1
    static let maxZoom: CGFloat = 5

    static func fitSize(image: CGSize, viewport: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0,
              viewport.width > 0, viewport.height > 0 else { return .zero }
        let s = min(viewport.width / image.width, viewport.height / image.height)
        return CGSize(width: image.width * s, height: image.height * s)
    }
    func contentSize(fit: CGSize) -> CGSize {
        CGSize(width: fit.width * zoom, height: fit.height * zoom)
    }
    /// Top-left of the page inside the viewport.
    func origin(fit: CGSize, viewport: CGSize) -> CGPoint {
        let c = contentSize(fit: fit)
        return CGPoint(x: (viewport.width - c.width) / 2 + offset.width,
                       y: (viewport.height - c.height) / 2 + offset.height)
    }
    func normalized(_ p: CGPoint, fit: CGSize, viewport: CGSize) -> CGPoint {
        let c = contentSize(fit: fit), o = origin(fit: fit, viewport: viewport)
        guard c.width > 0, c.height > 0 else { return .zero }
        return CGPoint(x: (p.x - o.x) / c.width, y: (p.y - o.y) / c.height)
    }
    func viewportPoint(_ n: CGPoint, fit: CGSize, viewport: CGSize) -> CGPoint {
        let c = contentSize(fit: fit), o = origin(fit: fit, viewport: viewport)
        return CGPoint(x: o.x + n.x * c.width, y: o.y + n.y * c.height)
    }
    /// Clamp pan: centered on any axis where the page fits, and the
    /// page edge never moves past the viewport edge where it doesn't.
    func clamped(fit: CGSize, viewport: CGSize) -> ShieldCanvasTransform {
        var t = self
        t.zoom = min(max(zoom, Self.minZoom), Self.maxZoom)
        let c = t.contentSize(fit: fit)
        let maxX = max(0, (c.width - viewport.width) / 2)
        let maxY = max(0, (c.height - viewport.height) / 2)
        t.offset = CGSize(width: min(max(offset.width, -maxX), maxX),
                          height: min(max(offset.height, -maxY), maxY))
        return t
    }
    /// Zoom so the document point under `anchor` (viewport coords)
    /// stays exactly under the fingers; also pans when the anchor
    /// itself moved (two-finger drag).
    func zoomed(to newZoom: CGFloat, anchor: CGPoint,
                fit: CGSize, viewport: CGSize) -> ShieldCanvasTransform {
        let doc = normalized(anchor, fit: fit, viewport: viewport)
        return zoomed(to: newZoom, docPoint: doc, anchor: anchor,
                      fit: fit, viewport: viewport)
    }
    /// Same, with the document point captured when the pinch began,
    /// so moving both fingers pans while pinching zooms.
    func zoomed(to newZoom: CGFloat, docPoint doc: CGPoint, anchor: CGPoint,
                fit: CGSize, viewport: CGSize) -> ShieldCanvasTransform {
        var t = ShieldCanvasTransform(
            zoom: min(max(newZoom, Self.minZoom), Self.maxZoom), offset: offset)
        let c = t.contentSize(fit: fit)
        let o = CGPoint(x: anchor.x - doc.x * c.width,
                        y: anchor.y - doc.y * c.height)
        t.offset = CGSize(width: o.x - (viewport.width - c.width) / 2,
                          height: o.y - (viewport.height - c.height) / 2)
        return t.clamped(fit: fit, viewport: viewport)
    }
}

// MARK: - Suggestions (approve / ignore; never auto-applied)

enum SuggestionStatus: String, Codable { case pending, approved, ignored }

struct ShieldSuggestion: Identifiable, Equatable {
    var finding: SensitiveFinding
    var located: Bool
    var status: SuggestionStatus = .pending
    var id: UUID { finding.id }
    /// Honest heuristic, shown to the user: a located value next to
    /// its label is near-certain; an unlocated one needs manual work.
    var confidence: Double {
        if !located { return 0.55 }
        switch finding.kind {
        case .email, .iban, .card, .phone, .secret, .cryptoWallet: return 0.95
        default: return 0.90
        }
    }
    static func == (a: ShieldSuggestion, b: ShieldSuggestion) -> Bool {
        a.finding.id == b.finding.id && a.status == b.status && a.located == b.located
    }
}

enum ShieldTemplate: String, CaseIterable {
    case all, identity, banking, medical
    func title(_ l: L) -> String {
        switch self {
        case .all: return l.s("الكل", "All")
        case .identity: return l.s("هوية", "Identity")
        case .banking: return l.s("بنوك", "Banking")
        case .medical: return l.s("طبي", "Medical")
        }
    }
    var kinds: Set<SensitiveKind>? {
        switch self {
        case .all: return nil
        case .identity: return [.idNumber, .iqama, .passport, .license, .dob,
                                .nationalAddress, .ssn, .governmentId, .employeeId, .studentId]
        case .banking: return [.iban, .bankAccount, .routing, .swift, .card,
                               .cardExpiry, .cvv, .financial, .cryptoWallet]
        case .medical: return [.medicalFile, .insurancePolicy, .bloodType, .dob]
        }
    }
    func matches(_ kind: SensitiveKind) -> Bool { kinds?.contains(kind) ?? true }
}

// MARK: - Privacy Audit

struct PrivacyIssue: Identifiable, Equatable {
    enum Severity: Int, Comparable {
        case info, warning, critical
        static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }
    var id = UUID()
    var severity: Severity
    var titleAR: String; var titleEN: String
    var pageIndex: Int?
    var findingID: UUID?
    func title(_ l: L) -> String { l.s(titleAR, titleEN) }
}

struct PDFStructureInfo: Equatable {
    var pageCount = 0
    var hasTextLayer = false
    var annotationCount = 0
    var metadataKeys: [String] = []
}

enum PrivacyAudit {
    /// Sensitive values that would still be VISIBLE in the saved
    /// copy: suggestions the user has neither approved (burned on
    /// export) nor ignored, and not already covered by a manual
    /// mark. Used to warn before saving. A located value counts as
    /// covered only when every located rect is (almost) fully
    /// inside a manual region on the same page; an unlocated value
    /// can never be proven covered, so it always warns.
    static func unredacted(_ suggestions: [ShieldSuggestion],
                           located: [String: [PDFService.LocatedRect]],
                           regions: [ShieldRegion]) -> [ShieldSuggestion] {
        suggestions.filter { s in
            guard s.status == .pending else { return false }
            let rects = located[s.finding.text] ?? []
            guard s.located, !rects.isEmpty else { return true }
            return !rects.allSatisfy { lr in
                regions.contains { region in
                    region.pageIndex == lr.pageIndex
                        && coverage(of: lr.rect, by: region.rect) >= 0.9
                }
            }
        }
    }

    /// Fraction of `target`'s area covered by `cover` (0...1).
    static func coverage(of target: CGRect, by cover: CGRect) -> Double {
        let area = target.width * target.height
        guard area > 0 else { return 0 }
        let inter = target.intersection(cover)
        guard !inter.isNull else { return 0 }
        return Double(inter.width * inter.height / area)
    }

    /// Findings + structure -> understandable issues. Never claims
    /// completeness; the UI states detection can miss things.
    static func build(suggestions: [ShieldSuggestion],
                      locatedPages: [UUID: Int],
                      info: PDFStructureInfo) -> [PrivacyIssue] {
        var issues: [PrivacyIssue] = []
        for s in suggestions where s.status != .ignored {
            let page = locatedPages[s.id]
            issues.append(PrivacyIssue(
                severity: s.located ? .critical : .warning,
                titleAR: s.located
                    ? "قيمة حساسة ظاهرة: \(s.finding.kind.title(L(ar: true)))"
                    : "قيمة حساسة بلا موضع دقيق: \(s.finding.kind.title(L(ar: true))) — حددها يدوياً",
                titleEN: s.located
                    ? "Visible sensitive value: \(s.finding.kind.title(L(ar: false)))"
                    : "Sensitive value without precise location: \(s.finding.kind.title(L(ar: false))) — mark it manually",
                pageIndex: page, findingID: s.id))
        }
        if info.hasTextLayer {
            issues.append(PrivacyIssue(severity: .warning,
                titleAR: "يوجد نص قابل للنسخ والبحث داخل الملف",
                titleEN: "The file contains copyable/searchable text",
                pageIndex: nil, findingID: nil))
        }
        if info.annotationCount > 0 {
            issues.append(PrivacyIssue(severity: .warning,
                titleAR: "يوجد \(info.annotationCount) تعليق/عنصر مضاف داخل الملف",
                titleEN: "The file contains \(info.annotationCount) annotation(s)",
                pageIndex: nil, findingID: nil))
        }
        if !info.metadataKeys.isEmpty {
            issues.append(PrivacyIssue(severity: .info,
                titleAR: "بيانات وصفية موجودة: \(info.metadataKeys.joined(separator: "، "))",
                titleEN: "Metadata present: \(info.metadataKeys.joined(separator: ", "))",
                pageIndex: nil, findingID: nil))
        }
        return issues.sorted { $0.severity > $1.severity }
    }
}

// MARK: - Session autosave / restore / history (local only)

struct ShieldSession: Codable, Equatable {
    var documentID: UUID
    var regions: [ShieldRegion]
    /// Decision per finding, keyed "kind|normalizedText" so it
    /// survives re-detection with fresh finding UUIDs.
    var decisions: [String: SuggestionStatus]
    var pageIndex: Int
    var color: ShieldColor
    var savedAt: Date
    static func decisionKey(kind: SensitiveKind, text: String) -> String {
        kind.rawValue + "|" + SensitiveShield.normalizedForMatch(text)
    }
}

enum ShieldSessionStore {
    private static let key = "shieldStudio.sessions.v1"
    private static let colorKey = "shieldStudio.defaultColor"
    static func all(defaults: UserDefaults = .standard) -> [ShieldSession] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([ShieldSession].self, from: data)
        else { return [] }
        return list.sorted { $0.savedAt > $1.savedAt }
    }
    static func save(_ session: ShieldSession, defaults: UserDefaults = .standard) {
        var list = all(defaults: defaults).filter { $0.documentID != session.documentID }
        list.insert(session, at: 0)
        list = Array(list.prefix(30))
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: key)
        }
        defaults.set(session.color.rawValue, forKey: colorKey)
    }
    static func load(documentID: UUID, defaults: UserDefaults = .standard) -> ShieldSession? {
        all(defaults: defaults).first { $0.documentID == documentID }
    }
    static func clear(documentID: UUID, defaults: UserDefaults = .standard) {
        let list = all(defaults: defaults).filter { $0.documentID != documentID }
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: key)
        }
    }
    static var defaultColor: ShieldColor {
        ShieldColor(rawValue: UserDefaults.standard.string(forKey: colorKey) ?? "") ?? .black
    }
}
