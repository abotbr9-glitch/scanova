import UIKit
import PDFKit

enum PDFService {
    static let a4 = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)

    // MARK: Create
    /// Images -> PDF. If ocrTexts provided, an invisible searchable text layer is added per page.
    static func makePDF(images: [UIImage], ocrTexts: [String] = [], quality: CGFloat = 0.85) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: a4)
        return renderer.pdfData { ctx in
            for (i, image) in images.enumerated() {
                ctx.beginPage()
                let rect = aspectFit(image.size, in: a4.insetBy(dx: 24, dy: 24))
                if let data = image.jpegData(compressionQuality: quality),
                   let compressed = UIImage(data: data) {
                    compressed.draw(in: rect)
                } else {
                    image.draw(in: rect)
                }
                if i < ocrTexts.count, !ocrTexts[i].isEmpty {
                    // Invisible text layer: drawn with clear color, still selectable/searchable.
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 10),
                        .foregroundColor: UIColor.clear
                    ]
                    ocrTexts[i].draw(in: a4.insetBy(dx: 24, dy: 24), withAttributes: attrs)
                }
            }
        }
    }

    static func makePDF(text: String, title: String) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: a4)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.black
        ]
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 20), .foregroundColor: UIColor.black
        ]
        return renderer.pdfData { ctx in
            ctx.beginPage()
            title.draw(in: CGRect(x: 48, y: 48, width: a4.width - 96, height: 30), withAttributes: titleAttrs)
            let body = NSAttributedString(string: text, attributes: attrs)
            let framesetter = CTFramesetterCreateWithAttributedString(body)
            var location = 0
            var first = true
            while location < body.length {
                if !first { ctx.beginPage() }
                first = false
                let rect = CGRect(x: 48, y: 96, width: a4.width - 96, height: a4.height - 144)
                let path = CGPath(rect: CGRect(x: rect.origin.x, y: a4.height - rect.maxY,
                                               width: rect.width, height: rect.height), transform: nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
                let cg = ctx.cgContext
                cg.saveGState()
                cg.translateBy(x: 0, y: a4.height); cg.scaleBy(x: 1, y: -1)
                CTFrameDraw(frame, cg)
                cg.restoreGState()
                let visible = CTFrameGetVisibleStringRange(frame)
                if visible.length == 0 { break }
                location += visible.length
            }
        }
    }

    // MARK: Inspect
    static func pageCount(of data: Data) -> Int { PDFDocument(data: data)?.pageCount ?? 0 }
    static func extractText(from data: Data) -> String {
        guard let doc = PDFDocument(data: data) else { return "" }
        return (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
    }
    static func pageImages(from data: Data, maxDimension: CGFloat = 1600) -> [UIImage] {
        guard let doc = PDFDocument(data: data) else { return [] }
        return (0..<doc.pageCount).compactMap { i in
            guard let page = doc.page(at: i) else { return nil }
            let bounds = page.bounds(for: .mediaBox)
            let scale = maxDimension / max(bounds.width, bounds.height)
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            return page.thumbnail(of: size, for: .mediaBox)
        }
    }

    // MARK: Locating sensitive values on the page (shield redaction)

    struct LocatedRect: Equatable {
        var pageIndex: Int
        var rect: CGRect   // normalized 0...1, origin top-left
    }

    /// Text spellings worth searching for one detected value: as detected,
    /// without spaces, grouped in fours (IBAN/card), and Saudi phone forms.
    static func searchVariants(of value: String) -> [String] {
        var variants: [String] = [value]
        let compact = value.filter { !$0.isWhitespace }
        variants.append(compact)
        if compact.count > 8 {
            var grouped = ""
            for (i, ch) in compact.enumerated() {
                if i > 0, i % 4 == 0 { grouped += " " }
                grouped.append(ch)
            }
            variants.append(grouped)
        }
        let digits = value.filter(\.isNumber)
        if digits.hasPrefix("966"), digits.count == 12 {
            variants.append("+" + digits)
            variants.append("0" + String(digits.dropFirst(3)))
        } else if digits.hasPrefix("05"), digits.count == 10 {
            variants.append("+966" + String(digits.dropFirst()))
            variants.append("966" + String(digits.dropFirst()))
        }
        var seen = Set<String>()
        return variants.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Every on-page occurrence of `value` in the PDF text layer,
    /// with EXACT bounds: the selection bounds of that one hit, or
    /// the union of the character bounds of that hit's own characters
    /// on one line. Never expanded to the surrounding token, never
    /// unioned across hits or lines — that produced blocks covering
    /// labels and neighbouring lines.
    static func textLocations(of value: String, in data: Data) -> [LocatedRect] {
        guard let doc = PDFDocument(data: data) else { return [] }
        var found: [LocatedRect] = []
        for variant in searchVariants(of: value) {
            for selection in doc.findString(variant, withOptions: [.caseInsensitive]) {
                for page in selection.pages {
                    let index = doc.index(for: page)
                    guard index != NSNotFound else { continue }
                    let pageBounds = page.bounds(for: .mediaBox)
                    guard pageBounds.height > 0 else { continue }
                    var bounds = selection.bounds(for: page)
                    // Refine with this hit's own character bounds when
                    // they are sane (single-line height): bidi values
                    // can have selection bounds covering only part of
                    // the value. Characters on other lines are ignored.
                    if let pageText = page.string as NSString? {
                        let hit = pageText.range(of: variant, options: .caseInsensitive)
                        if hit.location != NSNotFound {
                            var chars: [CGRect] = []
                            for i in hit.location..<(hit.location + hit.length) {
                                let cb = page.characterBounds(at: i)
                                if cb.width > 0, cb.height > 0,
                                   cb.height / pageBounds.height <= 0.06 {
                                    chars.append(cb)
                                }
                            }
                            if let first = chars.first {
                                let sameLine = chars.filter {
                                    abs($0.midY - first.midY) <= max(first.height, $0.height)
                                }
                                if !sameLine.isEmpty {
                                    bounds = sameLine.dropFirst()
                                        .reduce(first) { $0.union($1) }
                                }
                            }
                        }
                    }
                    guard bounds.width > 0, bounds.height > 0,
                          bounds.height / pageBounds.height <= 0.06,
                          bounds.width / pageBounds.width <= 0.85 else { continue }
                    let rect = SensitiveShield.capped(SensitiveShield.topLeftRect(
                        fromPDFBounds: bounds, pageBounds: pageBounds,
                        rotation: page.rotation))
                    let located = LocatedRect(pageIndex: index, rect: rect)
                    if !found.contains(where: {
                        $0.pageIndex == located.pageIndex &&
                        abs($0.rect.minX - rect.minX) < 0.002 &&
                        abs($0.rect.minY - rect.minY) < 0.002
                    }) { found.append(located) }
                }
            }
            if !found.isEmpty { break }
        }
        return found
    }

    /// Locate every value, preferring EXACT PDF text-layer bounds.
    /// OCR substring boxes are a fallback only for values the text
    /// layer cannot place (scanned pages, broken bidi layers) —
    /// mixing both sources let a huge OCR paragraph box win over
    /// the exact box. Blocks stay the size of the value.
    /// Values returned in `missing` could not be placed and must not be
    /// silently left exposed.
    static func locate(values: [String], in data: Data) async
        -> (located: [String: [LocatedRect]], missing: [String]) {
        let images = pageImages(from: data, maxDimension: 2000)
        var linesByPage: [[OCRService.RecognizedLine]] = []
        for image in images {
            linesByPage.append(await OCRService.recognizeLines(image: image))
        }
        var located: [String: [LocatedRect]] = [:]
        var missing: [String] = []
        for value in values {
            var hits = textLocations(of: value, in: data)
            // OCR fallback per page: a value placed exactly by the
            // text layer on one page may still sit on another page
            // whose layer is broken (Arabic IBAN/password), where
            // only OCR can place it. Pages already placed exactly
            // never get OCR boxes.
            let exactPages = Set(hits.map(\.pageIndex))
            if exactPages.count < linesByPage.count {
                for (index, lines) in linesByPage.enumerated()
                where !exactPages.contains(index) {
                    for line in lines {
                        if let rect = OCRService.rect(of: value, in: line) {
                            hits.append(LocatedRect(pageIndex: index,
                                                    rect: SensitiveShield.capped(rect)))
                        }
                    }
                }
            }
            guard !hits.isEmpty else { missing.append(value); continue }
            // Keep tight per-occurrence blocks; never union sources
            // into a wider block (that produced whole-line/page
            // over-redaction). Near-duplicates of one occurrence drop.
            var kept: [LocatedRect] = []
            for page in Set(hits.map(\.pageIndex)).sorted() {
                let rects = hits.filter { $0.pageIndex == page }.map(\.rect)
                kept += SensitiveShield.dedupedRects(rects)
                    .map { LocatedRect(pageIndex: page, rect: $0) }
            }
            located[value] = kept
        }
        return (located, missing)
    }

    /// OCR text of every page, for shield detection on imported PDFs that
    /// carry no extractable text.
    static func ocrText(of data: Data) async -> String {
        var pages: [String] = []
        for image in pageImages(from: data, maxDimension: 2000) {
            let lines = await OCRService.recognizeLines(image: image)
            pages.append(lines.sorted { $0.rect.minY < $1.rect.minY }
                .map(\.text).joined(separator: "\n"))
        }
        return pages.joined(separator: "\n")
    }

    // MARK: Page operations
    static func merge(pdfs: [Data]) -> Data? {
        let out = PDFDocument()
        var index = 0
        for data in pdfs {
            guard let doc = PDFDocument(data: data) else { continue }
            for i in 0..<doc.pageCount {
                if let page = doc.page(at: i)?.copy() as? PDFPage { out.insert(page, at: index); index += 1 }
            }
        }
        return index > 0 ? out.dataRepresentation() : nil
    }

    static func split(pdf: Data) -> [Data] {
        guard let doc = PDFDocument(data: pdf) else { return [] }
        return (0..<doc.pageCount).compactMap { i in
            guard let page = doc.page(at: i) else { return nil }
            let single = PDFDocument(); if let copy = page.copy() as? PDFPage { single.insert(copy, at: 0) }
            return single.dataRepresentation()
        }
    }

    static func extractPages(pdf: Data, indices: [Int]) -> Data? {
        guard let doc = PDFDocument(data: pdf) else { return nil }
        let out = PDFDocument(); var at = 0
        for i in indices where i >= 0 && i < doc.pageCount {
            if let page = doc.page(at: i)?.copy() as? PDFPage { out.insert(page, at: at); at += 1 }
        }
        return at > 0 ? out.dataRepresentation() : nil
    }

    static func removePages(pdf: Data, indices: Set<Int>) -> Data? {
        guard let doc = PDFDocument(data: pdf) else { return nil }
        for i in indices.sorted(by: >) where i >= 0 && i < doc.pageCount {
            doc.removePage(at: i)
        }
        return doc.dataRepresentation()
    }

    static func reorder(pdf: Data, order: [Int]) -> Data? { extractPages(pdf: pdf, indices: order) }

    static func rotatePage(pdf: Data, index: Int, degrees: Int) -> Data? {
        guard let doc = PDFDocument(data: pdf), let page = doc.page(at: index) else { return nil }
        page.rotation = (page.rotation + degrees) % 360
        return doc.dataRepresentation()
    }

    // MARK: Compress (re-render pages as JPEG at chosen quality/scale)
    enum CompressionLevel { case light, medium, strong
        var quality: CGFloat { self == .light ? 0.8 : self == .medium ? 0.6 : 0.4 }
        var maxDim: CGFloat { self == .light ? 2000 : self == .medium ? 1500 : 1100 }
    }
    static func compress(pdf: Data, level: CompressionLevel) -> Data? {
        let images = pageImages(from: pdf, maxDimension: level.maxDim)
        guard !images.isEmpty else { return nil }
        return makePDF(images: images, quality: level.quality)
    }

    // MARK: Password
    static func protect(pdf: Data, password: String) -> Data? {
        guard let doc = PDFDocument(data: pdf) else { return nil }
        let options: [PDFDocumentWriteOption: Any] = [
            .userPasswordOption: password,
            .ownerPasswordOption: password
        ]
        return doc.dataRepresentation(options: options)
    }
    static func isLocked(_ data: Data) -> Bool { PDFDocument(data: data)?.isLocked ?? false }
    static func unlock(pdf: Data, password: String) -> Data? {
        guard let doc = PDFDocument(data: pdf) else { return nil }
        if doc.isLocked && !doc.unlock(withPassword: password) { return nil }
        return doc.dataRepresentation()
    }

    // MARK: Overlay annotations flattened into a new PDF (text, shapes, highlight, signature,
    // watermark, page numbers, header/footer, true redaction blocks).
    struct Overlay {
        var pageIndex: Int
        var rect: CGRect          // normalized 0...1, origin top-left
        var kind: Kind
        enum Kind {
            case text(String, UIColor, CGFloat)
            case highlight(UIColor)
            case rectangle(UIColor)
            case arrow(UIColor)
            case image(UIImage)
            case redaction        // opaque black, content flattened underneath
            case note(String)
        }
    }

    static func flatten(pdf: Data, overlays: [Overlay],
                        watermark: String? = nil, pageNumbers: Bool = false,
                        header: String? = nil, footer: String? = nil) -> Data? {
        guard let doc = PDFDocument(data: pdf) else { return nil }
        let renderer = UIGraphicsPDFRenderer(bounds: a4)
        return renderer.pdfData { ctx in
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                ctx.beginPage()
                let bounds = page.bounds(for: .mediaBox)
                let scale = min(a4.width / bounds.width, a4.height / bounds.height)
                let drawRect = CGRect(x: (a4.width - bounds.width * scale) / 2,
                                      y: (a4.height - bounds.height * scale) / 2,
                                      width: bounds.width * scale, height: bounds.height * scale)
                // Render original page as image so overlays/redactions are truly flattened.
                let thumb = page.thumbnail(of: CGSize(width: drawRect.width * 2, height: drawRect.height * 2),
                                           for: .mediaBox)
                thumb.draw(in: drawRect)
                let cg = ctx.cgContext
                for overlay in overlays where overlay.pageIndex == i {
                    let r = CGRect(x: drawRect.minX + overlay.rect.minX * drawRect.width,
                                   y: drawRect.minY + overlay.rect.minY * drawRect.height,
                                   width: overlay.rect.width * drawRect.width,
                                   height: overlay.rect.height * drawRect.height)
                    switch overlay.kind {
                    case .text(let string, let color, let size):
                        string.draw(in: r, withAttributes: [
                            .font: UIFont.systemFont(ofSize: size), .foregroundColor: color])
                    case .highlight(let color):
                        cg.setFillColor(color.withAlphaComponent(0.35).cgColor); cg.fill(r)
                    case .rectangle(let color):
                        cg.setStrokeColor(color.cgColor); cg.setLineWidth(2); cg.stroke(r)
                    case .arrow(let color):
                        cg.setStrokeColor(color.cgColor); cg.setFillColor(color.cgColor); cg.setLineWidth(2.5)
                        cg.move(to: CGPoint(x: r.minX, y: r.maxY)); cg.addLine(to: CGPoint(x: r.maxX, y: r.minY))
                        cg.strokePath()
                        let head = CGMutablePath()
                        head.move(to: CGPoint(x: r.maxX, y: r.minY))
                        head.addLine(to: CGPoint(x: r.maxX - 12, y: r.minY + 2))
                        head.addLine(to: CGPoint(x: r.maxX - 2, y: r.minY + 12))
                        head.closeSubpath(); cg.addPath(head); cg.fillPath()
                    case .image(let image):
                        image.draw(in: r)
                    case .redaction:
                        cg.setFillColor(UIColor.black.cgColor); cg.fill(r)
                    case .note(let string):
                        cg.setFillColor(UIColor.systemYellow.withAlphaComponent(0.9).cgColor); cg.fill(r)
                        string.draw(in: r.insetBy(dx: 4, dy: 4), withAttributes: [
                            .font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.black])
                    }
                }
                if let watermark, !watermark.isEmpty {
                    cg.saveGState()
                    cg.translateBy(x: a4.width / 2, y: a4.height / 2)
                    cg.rotate(by: -CGFloat.pi / 6)
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.boldSystemFont(ofSize: 54),
                        .foregroundColor: UIColor.gray.withAlphaComponent(0.25)]
                    let size = watermark.size(withAttributes: attrs)
                    watermark.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2), withAttributes: attrs)
                    cg.restoreGState()
                }
                if pageNumbers {
                    let label = "\(i + 1) / \(doc.pageCount)"
                    label.draw(at: CGPoint(x: a4.width / 2 - 20, y: a4.height - 32), withAttributes: [
                        .font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.darkGray])
                }
                if let header, !header.isEmpty {
                    header.draw(at: CGPoint(x: 40, y: 24), withAttributes: [
                        .font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.darkGray])
                }
                if let footer, !footer.isEmpty {
                    footer.draw(at: CGPoint(x: 40, y: a4.height - 32), withAttributes: [
                        .font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.darkGray])
                }
            }
        }
    }

    // MARK: Compare (text diff summary)
    struct DiffLine: Identifiable { var id = UUID(); var text: String; var added: Bool }
    static func compareText(_ a: String, _ b: String) -> [DiffLine] {
        let aLines = a.components(separatedBy: .newlines).filter { !$0.isEmpty }
        let bLines = b.components(separatedBy: .newlines).filter { !$0.isEmpty }
        let aSet = Set(aLines), bSet = Set(bLines)
        var result: [DiffLine] = []
        for line in bLines where !aSet.contains(line) { result.append(DiffLine(text: line, added: true)) }
        for line in aLines where !bSet.contains(line) { result.append(DiffLine(text: line, added: false)) }
        return result
    }

    static func aspectFit(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: rect.minX + (rect.width - w) / 2, y: rect.minY + (rect.height - h) / 2,
                      width: w, height: h)
    }
}
