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
    mutating func deleteSelected() {
        guard !selected.isEmpty else { return }
        checkpoint()
        regions.removeAll { selected.contains($0.id) }; selected = []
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
