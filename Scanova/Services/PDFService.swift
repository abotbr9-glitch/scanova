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

    /// Marker of the OLD appended edited-text page (builds <=2612250527).
    /// Saving now draws edits on the original page; any such page left
    /// by the old build is stripped, never re-added.
    static let editedTextMarker = "SCANOVA-EDITED-TEXT"

    struct LineEdit: Equatable {
        var old: String?      // line being replaced/deleted
        var new: String?      // replacement/inserted line
        var anchor: String?   // for inserts: unchanged line above
    }

    /// Line-level diff (LCS) between the OCR text shown to the user
    /// and their edited text. Only changed lines are redrawn.
    static func lineEdits(original: String, edited: String) -> [LineEdit] {
        func lines(_ t: String) -> [String] {
            t.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        let a = lines(original), b = lines(edited)
        guard !a.isEmpty || !b.isEmpty else { return [] }
        // LCS lengths.
        var dp = Array(repeating: Array(repeating: 0, count: b.count + 1),
                       count: a.count + 1)
        if !a.isEmpty, !b.isEmpty {
            for i in stride(from: a.count - 1, through: 0, by: -1) {
                for j in stride(from: b.count - 1, through: 0, by: -1) {
                    dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1
                        : max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }
        enum Op { case keep(String), del(String), ins(String) }
        var ops: [Op] = []
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] { ops.append(.keep(a[i])); i += 1; j += 1 }
            else if dp[i + 1][j] >= dp[i][j + 1] { ops.append(.del(a[i])); i += 1 }
            else { ops.append(.ins(b[j])); j += 1 }
        }
        while i < a.count { ops.append(.del(a[i])); i += 1 }
        while j < b.count { ops.append(.ins(b[j])); j += 1 }
        // Pair deletes with inserts between keeps as replacements.
        var edits: [LineEdit] = []
        var dels: [String] = [], inss: [String] = []
        var lastKeep: String? = nil
        func flush() {
            for k in 0..<max(dels.count, inss.count) {
                edits.append(LineEdit(
                    old: k < dels.count ? dels[k] : nil,
                    new: k < inss.count ? inss[k] : nil,
                    anchor: k < dels.count ? nil : (dels.last ?? lastKeep)))
            }
            dels = []; inss = []
        }
        for op in ops {
            switch op {
            case .keep(let t): flush(); lastKeep = t
            case .del(let t): dels.append(t)
            case .ins(let t): inss.append(t)
            }
        }
        flush()
        return edits
    }

    /// Exact rect of a whole line in the PDF text layer
    /// (normalized, top-left), skipping occurrences already used.
    static func textLineRect(of line: String, in doc: PDFDocument,
                             used: inout Set<String>) -> (Int, CGRect)? {
        for index in 0..<doc.pageCount {
            guard let page = doc.page(at: index), let text = page.string
            else { continue }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let ns = text as NSString
            var from = 0
            while from < ns.length {
                let r = ns.range(of: line,
                                 range: NSRange(location: from,
                                                length: ns.length - from))
                if r.location == NSNotFound { break }
                from = r.location + max(1, r.length)
                let key = "\(index):\(r.location)"
                if used.contains(key) { continue }
                var boxes: [CGRect] = []
                for k in r.location..<(r.location + r.length) {
                    let cb = page.characterBounds(at: k)
                    if cb.width > 0, cb.height > 0,
                       cb.height / bounds.height <= 0.08 { boxes.append(cb) }
                }
                guard let first = boxes.first else { continue }
                let sameLine = boxes.filter {
                    abs($0.midY - first.midY) <= max(first.height, $0.height) }
                guard !sameLine.isEmpty else { continue }
                var union = sameLine.dropFirst().reduce(first) { $0.union($1) }
                if let sel = page.selection(for: r) {
                    let sb = sel.bounds(for: page)
                    if sb.width > 0, sb.height > 0,
                       abs(sb.midY - union.midY) <= max(union.height, sb.height) {
                        union = union.union(sb)
                    }
                }
                used.insert(key)
                return (index, SensitiveShield.topLeftRect(
                    fromPDFBounds: union, pageBounds: bounds,
                    rotation: page.rotation))
            }
        }
        return nil
    }

    /// Cover for an edited line: EXACTLY the original line rect,
    /// clamped to the page. It must never stretch to the margin or
    /// past the field (that produced the long white bar and pushed
    /// the edited word to the page edge).
    static func editedLineCoverRect(lineRect: CGRect,
                                    pageSize: CGSize) -> CGRect {
        lineRect.intersection(CGRect(origin: .zero, size: pageSize))
    }

    /// Page background colour around a line, sampled from the ring
    /// of pixels just outside the line rect (median per channel, so
    /// table borders do not skew it). Dark page -> dark cover,
    /// light page -> light cover; never a white bar on black.
    static func sampledBackground(in image: UIImage, around rect: CGRect,
                                  pageSize: CGSize) -> UIColor {
        guard let cg = image.cgImage, pageSize.width > 0,
              pageSize.height > 0 else { return .white }
        let sx = CGFloat(cg.width) / pageSize.width
        let sy = CGFloat(cg.height) / pageSize.height
        let r = CGRect(x: rect.minX * sx, y: rect.minY * sy,
                       width: rect.width * sx, height: rect.height * sy)
        guard let provider = cg.dataProvider,
              let data = provider.data as Data? else { return .white }
        let bpp = max(1, cg.bitsPerPixel / 8)
        let rowBytes = cg.bytesPerRow
        func pixel(_ x: Int, _ y: Int) -> (Double, Double, Double)? {
            guard x >= 0, y >= 0, x < cg.width, y < cg.height else { return nil }
            let o = y * rowBytes + x * bpp
            guard o + 2 < data.count else { return nil }
            // BGRA when the bitmap is little-endian 32-bit, else RGBA.
            if cg.bitmapInfo.contains(.byteOrder32Little) {
                return (Double(data[o + 2]) / 255,
                        Double(data[o + 1]) / 255,
                        Double(data[o]) / 255)
            }
            return (Double(data[o]) / 255, Double(data[o + 1]) / 255,
                    Double(data[o + 2]) / 255)
        }
        var samples: [(Double, Double, Double)] = []
        let gap = max(2, Int(3 * sx))
        let step = max(1, Int(r.width) / 40)
        var x = Int(r.minX)
        while x <= Int(r.maxX) {
            if let p = pixel(x, Int(r.minY) - gap) { samples.append(p) }
            if let p = pixel(x, Int(r.maxY) + gap) { samples.append(p) }
            x += step
        }
        var y = Int(r.minY)
        let yStep = max(1, Int(r.height) / 10)
        while y <= Int(r.maxY) {
            if let p = pixel(Int(r.minX) - gap, y) { samples.append(p) }
            if let p = pixel(Int(r.maxX) + gap, y) { samples.append(p) }
            y += yStep
        }
        guard !samples.isEmpty else { return .white }
        func median(_ values: [Double]) -> Double {
            let s = values.sorted()
            return s[s.count / 2]
        }
        return UIColor(red: median(samples.map { $0.0 }),
                       green: median(samples.map { $0.1 }),
                       blue: median(samples.map { $0.2 }), alpha: 1)
    }

    /// Black text on a light cover, white text on a dark cover.
    static func contrastingTextColor(on background: UIColor) -> UIColor {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        background.getRed(&r, green: &g, blue: &b, alpha: &a)
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance < 0.5 ? .white : .black
    }

    /// Direction from the first strong character: an Arabic-first
    /// line is RTL/right-aligned inside its own field, an
    /// English-first line LTR/left-aligned, even when mixed.
    static func editedLineIsRTL(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if (0x0600...0x06FF).contains(scalar.value)
                || (0x0750...0x077F).contains(scalar.value)
                || (0xFB50...0xFDFF).contains(scalar.value)
                || (0xFE70...0xFEFF).contains(scalar.value) { return true }
            if CharacterSet.letters.contains(scalar) { return false }
        }
        return false
    }

    /// Draw the user's edited OCR lines ON the original page at the
    /// original line's position: a cover exactly the size of the
    /// old line in the page's own background colour, new text drawn
    /// inside that same field. No extra
    /// page; a leftover edited page from the old build is removed.
    /// Pages are rasterized so the old glyphs are truly gone and
    /// the drawn line is real selectable text.
    static func withEditedLinesOnPage(pdf data: Data, original: String,
                                      edited: String) async -> Data? {
        guard let doc = PDFDocument(data: data), doc.pageCount > 0
        else { return nil }
        while doc.pageCount > 1,
              let last = doc.page(at: doc.pageCount - 1)?.string,
              last.contains(editedTextMarker) {
            doc.removePage(at: doc.pageCount - 1)
        }
        let edits = lineEdits(original: original, edited: edited)
        if edits.isEmpty { return doc.dataRepresentation() }
        // Locate each old/anchor line: text layer first, OCR second.
        struct Placement { var page: Int; var rect: CGRect; var text: String? }
        var placements: [Placement] = []
        var usedText = Set<String>()
        var ocrCache: [Int: [OCRService.RecognizedLine]] = [:]
        var usedOCR = Set<String>()
        func locate(_ line: String) async -> (Int, CGRect)? {
            if let hit = textLineRect(of: line, in: doc, used: &usedText) {
                return hit
            }
            let needle = SensitiveShield.normalizedForMatch(line)
            guard !needle.isEmpty else { return nil }
            var best: (Int, CGRect, Double)? = nil
            for index in 0..<doc.pageCount {
                if ocrCache[index] == nil {
                    if let image = autoreleasepool(invoking: {
                        pageImage(from: doc.dataRepresentation() ?? data,
                                  at: index, maxDimension: 1600) }) {
                        ocrCache[index] = await OCRService.recognizeLines(image: image)
                    } else { ocrCache[index] = [] }
                }
                for (li, ocrLine) in (ocrCache[index] ?? []).enumerated() {
                    let key = "\(index):\(li)"
                    if usedOCR.contains(key) { continue }
                    let norm = SensitiveShield.normalizedForMatch(ocrLine.text)
                    guard !norm.isEmpty else { continue }
                    let score: Double
                    if norm == needle { score = 1 }
                    else if norm.contains(needle) || needle.contains(norm) {
                        score = Double(min(norm.count, needle.count))
                            / Double(max(norm.count, needle.count))
                    } else {
                        let a = Set(needle.split(separator: " ").map(String.init))
                        let b = Set(norm.split(separator: " ").map(String.init))
                        // normalizedForMatch may strip spaces; fall back
                        // to common-prefix ratio.
                        if a.count > 1 || b.count > 1 {
                            score = Double(a.intersection(b).count)
                                / Double(max(a.count, b.count))
                        } else {
                            var common = 0
                            for (x, y) in zip(needle, norm) {
                                if x == y { common += 1 } else { break }
                            }
                            score = Double(common)
                                / Double(max(needle.count, norm.count))
                        }
                    }
                    if score >= 0.55, score > (best?.2 ?? 0) {
                        best = (index, ocrLine.rect, score)
                    }
                }
            }
            if let best {
                // Mark the winning OCR line used.
                for (li, ocrLine) in (ocrCache[best.0] ?? []).enumerated()
                where ocrLine.rect == best.1 {
                    usedOCR.insert("\(best.0):\(li)"); break
                }
                return (best.0, best.1)
            }
            return nil
        }
        for edit in edits {
            if let old = edit.old {
                guard let (page, rect) = await locate(old) else { continue }
                placements.append(Placement(page: page, rect: rect,
                                            text: edit.new))
            } else if let anchor = edit.anchor, let new = edit.new {
                guard let (page, rect) = await locate(anchor) else { continue }
                let below = CGRect(x: rect.minX,
                                   y: min(0.96, rect.maxY + rect.height * 0.25),
                                   width: rect.width, height: rect.height)
                placements.append(Placement(page: page, rect: below, text: new))
            }
        }
        guard !placements.isEmpty else { return doc.dataRepresentation() }
        let renderer = UIGraphicsPDFRenderer(bounds: a4)
        return renderer.pdfData { ctx in
            for i in 0..<doc.pageCount {
              autoreleasepool {
                guard let page = doc.page(at: i) else { return }
                let bounds = page.bounds(for: .mediaBox)
                ctx.beginPage(withBounds: CGRect(origin: .zero, size: bounds.size),
                              pageInfo: [:])
                let thumb = page.thumbnail(
                    of: CGSize(width: bounds.width * 2,
                               height: bounds.height * 2), for: .mediaBox)
                thumb.draw(in: CGRect(origin: .zero, size: bounds.size))
                let cg = ctx.cgContext
                for p in placements where p.page == i {
                    let lineRect = CGRect(
                        x: p.rect.minX * bounds.width,
                        y: p.rect.minY * bounds.height,
                        width: p.rect.width * bounds.width,
                        height: p.rect.height * bounds.height)
                    // Cover is EXACTLY the original line rect, in
                    // the page's own background colour sampled
                    // around the line. Never stretched to the
                    // margin, never white on a dark page.
                    let cover = editedLineCoverRect(lineRect: lineRect,
                                                    pageSize: bounds.size)
                    guard cover.width > 0, cover.height > 0 else { continue }
                    let background = sampledBackground(
                        in: thumb, around: cover, pageSize: bounds.size)
                    cg.setFillColor(background.cgColor)
                    cg.fill(cover)
                    guard let text = p.text, !text.isEmpty else { continue }
                    let isRTL = editedLineIsRTL(text)
                    var fontSize = max(6, cover.height * 0.92)
                    func attrs(_ size: CGFloat) -> [NSAttributedString.Key: Any] {
                        let para = NSMutableParagraphStyle()
                        para.alignment = isRTL ? .right : .left
                        para.baseWritingDirection = isRTL
                            ? .rightToLeft : .leftToRight
                        para.lineBreakMode = .byClipping
                        return [.font: UIFont.systemFont(ofSize: size),
                                .foregroundColor: contrastingTextColor(on: background),
                                .paragraphStyle: para]
                    }
                    // A longer edited line shrinks to fit its own
                    // field; it never widens the cover.
                    while fontSize > 4,
                          (text as NSString).size(withAttributes: attrs(fontSize)).width
                            > cover.width - 2 {
                        fontSize -= 0.5
                    }
                    let drawRect = CGRect(
                        x: cover.minX + 1,
                        y: cover.minY + max(0, (cover.height - fontSize * 1.2) / 2),
                        width: max(0, cover.width - 2),
                        height: cover.height)
                    (text as NSString).draw(in: drawRect,
                                            withAttributes: attrs(fontSize))
                }
              }
            }
        }
    }

    // MARK: Inspect
    static func pageCount(of data: Data) -> Int { PDFDocument(data: data)?.pageCount ?? 0 }
    static func extractText(from data: Data) -> String {
        guard let doc = PDFDocument(data: data) else { return "" }
        return (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
    }
    /// Text per page, in order (empty string for image-only pages).
    /// Invoice extraction needs real page boundaries so fields from one
    /// page are never mixed into another page's invoice.
    static func pageTexts(from data: Data) -> [String] {
        guard let doc = PDFDocument(data: data) else { return [] }
        return (0..<doc.pageCount).map { doc.page(at: $0)?.string ?? "" }
    }
    /// Preview resolution shrinks for large documents so holding
    /// every page preview cannot exhaust memory (50-page crash).
    static func previewMaxDimension(pageCount: Int) -> CGFloat {
        pageCount > 30 ? 800 : pageCount > 15 ? 1000 : 1400
    }
    /// Render ONE page. Large-document paths must use this inside
    /// autoreleasepool instead of pageImages holding all pages.
    static func pageImage(from data: Data, at index: Int,
                          maxDimension: CGFloat) -> UIImage? {
        guard let doc = PDFDocument(data: data),
              index >= 0, index < doc.pageCount,
              let page = doc.page(at: index) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = maxDimension / max(bounds.width, bounds.height)
        return page.thumbnail(
            of: CGSize(width: bounds.width * scale,
                       height: bounds.height * scale), for: .mediaBox)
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
        var colorRaw: String = ShieldColor.black.rawValue
    }

    /// Structure facts for Privacy Audit: text layer, annotations,
    /// non-empty metadata keys. Read-only inspection.
    static func structureInfo(of data: Data) -> PDFStructureInfo {
        guard let doc = PDFDocument(data: data) else { return PDFStructureInfo() }
        var info = PDFStructureInfo(pageCount: doc.pageCount)
        info.hasTextLayer = !extractText(from: data)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        info.annotationCount = (0..<doc.pageCount)
            .reduce(0) { $0 + (doc.page(at: $1)?.annotations.count ?? 0) }
        if let attrs = doc.documentAttributes {
            info.metadataKeys = attrs.compactMap { key, value in
                let s = "\(value)".trimmingCharacters(in: .whitespaces)
                return s.isEmpty ? nil : "\(key)"
            }.sorted()
        }
        return info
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
    /// with EXACT bounds: union of the character bounds of exactly
    /// the value's own characters. The search runs on a normalized
    /// (alphanumeric-only) stream with an index map back to the page
    /// string, so spacing/punctuation/bidi storage order cannot
    /// shift the box, and a boundary check (neighbours in the
    /// original string must be non-alphanumeric) stops short values
    /// matching inside longer ones (CVV "123" inside an ID number).
    /// No findString/selection bounds, no token expansion, no union
    /// across hits — those produced bars covering labels.
    static func textLocations(of value: String, in data: Data) -> [LocatedRect] {
        guard let doc = PDFDocument(data: data) else { return [] }
        let needle = SensitiveShield.normalizedForMatch(value)
        guard !needle.isEmpty else { return [] }
        var found: [LocatedRect] = []
        for index in 0..<doc.pageCount {
            guard let page = doc.page(at: index), let text = page.string else { continue }
            let pageBounds = page.bounds(for: .mediaBox)
            guard pageBounds.width > 0, pageBounds.height > 0 else { continue }
            let ns = text as NSString
            // Normalized stream + map to original UTF-16 indices.
            var stream = ""
            var map: [Int] = []
            for i in 0..<ns.length {
                let ch = ns.substring(with: NSRange(location: i, length: 1))
                let n = SensitiveShield.normalizedForMatch(ch)
                stream += n
                for _ in n { map.append(i) }
            }
            var searchFrom = stream.startIndex
            while let hit = stream.range(of: needle, range: searchFrom..<stream.endIndex) {
                let start = stream.distance(from: stream.startIndex, to: hit.lowerBound)
                let end = stream.distance(from: stream.startIndex, to: hit.upperBound)
                searchFrom = stream.index(after: hit.lowerBound)
                let first = map[start], last = map[end - 1]
                func isAlnum(_ i: Int) -> Bool {
                    guard i >= 0, i < ns.length else { return false }
                    let ch = ns.substring(with: NSRange(location: i, length: 1))
                    return !SensitiveShield.normalizedForMatch(ch).isEmpty
                }
                guard !isAlnum(first - 1), !isAlnum(last + 1) else { continue }
                var boxes: [CGRect] = []
                for k in start..<end {
                    let cb = page.characterBounds(at: map[k])
                    if cb.width > 0, cb.height > 0,
                       cb.height / pageBounds.height <= 0.06 { boxes.append(cb) }
                }
                guard let firstBox = boxes.first else { continue }
                let sameLine = boxes.filter {
                    abs($0.midY - firstBox.midY) <= max(firstBox.height, $0.height)
                }
                guard !sameLine.isEmpty else { continue }
                var bounds = sameLine.dropFirst().reduce(firstBox) { $0.union($1) }
                // Character bounds can drop leading glyphs; the
                // selection bounds for the exact range cover the
                // whole value. Union both (same line only).
                if let sel = page.selection(for: NSRange(location: first,
                                                         length: last - first + 1)) {
                    let sb = sel.bounds(for: page)
                    if sb.width > 0, sb.height > 0,
                       abs(sb.midY - bounds.midY) <= max(bounds.height, sb.height) {
                        bounds = bounds.union(sb)
                    }
                }
                let rect = SensitiveShield.topLeftRect(
                    fromPDFBounds: bounds, pageBounds: pageBounds,
                    rotation: page.rotation)
                guard SensitiveShield.isPlausible(rect, value: value) else { continue }
                let located = LocatedRect(pageIndex: index, rect: rect)
                if !found.contains(where: {
                    $0.pageIndex == index &&
                    abs($0.rect.minX - rect.minX) < 0.002 &&
                    abs($0.rect.minY - rect.minY) < 0.002
                }) { found.append(located) }
            }
        }
        return found
    }

    /// Locate every finding on EVERY page where it occurs.
    /// Deterministic rules (rebuild after 2612240006 label-masking
    /// and Arabic leakage):
    /// - Exact PDF character bounds first, whole-token only.
    /// - OCR only for pages the text layer cannot place; no union
    ///   merging of boxes (unions grew into labels).
    /// - Short values (CVV, blood type) only on a line carrying
    ///   their own label — never matched inside other words/numbers.
    /// - A page whose label line holds a fragment of the value is
    ///   present; its box is the label-anchored non-label segment.
    /// - Present but unplaced = missing; save is blocked upstream.
    static func locate(findings: [SensitiveFinding], in data: Data) async
        -> (located: [String: [LocatedRect]], missing: [String]) {
        var linesByPage: [[OCRService.RecognizedLine]] = []
        for i in 0..<pageCount(of: data) {
            var lines: [OCRService.RecognizedLine] = []
            if let image = autoreleasepool(invoking: {
                pageImage(from: data, at: i, maxDimension: 1600) }) {
                lines = await OCRService.recognizeLines(image: image)
            }
            linesByPage.append(lines)
        }
        let pageTexts: [String] = {
            guard let doc = PDFDocument(data: data) else { return [] }
            return (0..<doc.pageCount).map { doc.page(at: $0)?.string ?? "" }
        }()
        var located: [String: [LocatedRect]] = [:]
        var missing: [String] = []
        // One entry per distinct value; kinds merged for label lookup.
        var kindsByValue: [String: [SensitiveKind]] = [:]
        for f in findings { kindsByValue[f.text, default: []].append(f.kind) }
        for (value, kinds) in kindsByValue {
            let needle = SensitiveShield.normalizedForMatch(value)
            let isShort = needle.count < 4
            var hits: [LocatedRect] = isShort ? [] : textLocations(of: value, in: data)
            var presentPages = Set(hits.map(\.pageIndex))
            if !isShort {
                for (index, text) in pageTexts.enumerated()
                where SensitiveShield.lineContains(text, value: value) {
                    presentPages.insert(index)
                }
            }
            // Label lines prove presence even when bidi dropped letters.
            var labelLines: [Int: [OCRService.RecognizedLine]] = [:]
            for (index, lines) in linesByPage.enumerated() {
                for line in lines {
                    let hasLabel = kinds.contains {
                        SensitiveShield.lineHasLabel(line.text, kind: $0) }
                    let hasValue = SensitiveShield.lineContains(line.text, value: value)
                    let hasFragment = SensitiveShield.lineContainsFragment(line.text, value: value)
                    if hasValue && (!isShort || hasLabel) {
                        presentPages.insert(index)
                    }
                    if hasLabel && (hasValue || hasFragment || isShort) {
                        labelLines[index, default: []].append(line)
                        if hasFragment { presentPages.insert(index) }
                    }
                }
            }
            for index in presentPages.sorted()
            where !hits.contains(where: { $0.pageIndex == index }) {
                guard index < linesByPage.count else { continue }
                var placed = false
                for line in linesByPage[index]
                where SensitiveShield.lineContains(line.text, value: value)
                    && (!isShort || kinds.contains {
                        SensitiveShield.lineHasLabel(line.text, kind: $0) }) {
                    if let rect = await OCRService.croppedRect(
                        of: value, in: line,
                        image: pageImage(from: data, at: index, maxDimension: 1600) ?? UIImage())
                        ?? OCRService.rect(of: value, in: line) {
                        hits.append(LocatedRect(pageIndex: index, rect: rect))
                        placed = true
                    }
                }
                if !placed {
                    // Exact value unreadable on this page but its label
                    // line is here: cover the non-label segment only.
                    for line in labelLines[index] ?? [] {
                        for kind in kinds {
                            if let rect = SensitiveShield.labelAnchoredRect(
                                lineRect: line.rect, lineText: line.text, kind: kind),
                               SensitiveShield.isPlausible(rect, value: value)
                                || rect.width >= CGFloat(value.count) * line.rect.height * 0.3 {
                                hits.append(LocatedRect(pageIndex: index, rect: rect))
                                placed = true
                                break
                            }
                        }
                        if placed { break }
                    }
                }
            }
            // Cross-check short/medium values (OTP, password, medical
            // file, IDs) against OCR label lines even when the text
            // layer produced a hit: a misplaced text-layer box left
            // OTP 456789 fully exposed in build 2612240118 while a
            // stray box sat on the Password label. The OCR box is
            // added as its own rect; dedupedRects drops it only if
            // it truly duplicates the text box.
            if needle.count <= 12 {
                for (index, lines) in linesByPage.enumerated() {
                    for line in lines
                    where SensitiveShield.lineContains(line.text, value: value)
                        && kinds.contains(where: {
                            SensitiveShield.lineHasLabel(line.text, kind: $0) }) {
                        if let rect = await OCRService.croppedRect(
                            of: value, in: line,
                            image: pageImage(from: data, at: index, maxDimension: 1600) ?? UIImage())
                            ?? OCRService.rect(of: value, in: line),
                           SensitiveShield.isPlausible(rect, value: value) {
                            hits.append(LocatedRect(pageIndex: index, rect: rect))
                            presentPages.insert(index)
                        }
                    }
                }
            }
            let placedPages = Set(hits.map(\.pageIndex))
            guard !hits.isEmpty, presentPages.isSubset(of: placedPages) else {
                missing.append(value); continue
            }
            var kept: [LocatedRect] = []
            for page in placedPages.sorted() {
                let rects = hits.filter { $0.pageIndex == page }.map(\.rect)
                kept += SensitiveShield.dedupedRects(rects)
                    .map { LocatedRect(pageIndex: page, rect: $0) }
            }
            located[value] = kept
        }
        return (located, missing)
    }

    /// Irreversible permanent redaction: pages rasterized, black
    /// burned into the pixels over each value region, rebuilt as an
    /// image-only PDF with empty metadata. No text stream, no
    /// annotation, no removable layer survives.
    static func redactPermanent(pdf: Data, rects: [LocatedRect],
                                progress: ((Int, Int) -> Void)? = nil) -> Data? {
        guard let doc = PDFDocument(data: pdf), doc.pageCount > 0 else { return nil }
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: "",
            kCGPDFContextAuthor as String: "",
            kCGPDFContextCreator as String: "",
            kCGPDFContextSubject as String: "",
            kCGPDFContextKeywords as String: "",
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: a4, format: format)
        return renderer.pdfData { ctx in
            for i in 0..<doc.pageCount {
              autoreleasepool {
                progress?(i + 1, doc.pageCount)
                guard let page = doc.page(at: i) else { return }
                ctx.beginPage()
                let bounds = page.bounds(for: .mediaBox)
                let scale = min(a4.width / bounds.width, a4.height / bounds.height)
                let drawRect = CGRect(x: (a4.width - bounds.width * scale) / 2,
                                      y: (a4.height - bounds.height * scale) / 2,
                                      width: bounds.width * scale,
                                      height: bounds.height * scale)
                let thumb = page.thumbnail(
                    of: CGSize(width: drawRect.width * 2, height: drawRect.height * 2),
                    for: .mediaBox)
                // Burn black into the raster itself before embedding.
                let burned = UIGraphicsImageRenderer(size: thumb.size).image { c in
                    thumb.draw(at: .zero)
                    for r in rects where r.pageIndex == i {
                        c.cgContext.setFillColor(
                            (ShieldColor(rawValue: r.colorRaw) ?? .black).uiColor.cgColor)
                        c.cgContext.fill(CGRect(
                            x: r.rect.minX * thumb.size.width,
                            y: r.rect.minY * thumb.size.height,
                            width: r.rect.width * thumb.size.width,
                            height: r.rect.height * thumb.size.height))
                    }
                }
                if let data = burned.jpegData(compressionQuality: 0.9),
                   let img = UIImage(data: data) {
                    img.draw(in: drawRect)
                } else { burned.draw(in: drawRect) }
              }
            }
        }
    }

    /// Mandatory post-redaction verification gate: structural checks
    /// plus OCR of the OUTPUT. Rejects if any selected value is
    /// readable anywhere, if detection finds a selected value again,
    /// or if OCR reads alphanumeric text inside a redacted region.
    static func verifyRedactedOCR(_ out: Data, original: Data,
                                  values: [String],
                                  rects: [LocatedRect]) async -> Bool {
        guard verifyRedacted(out, original: original, values: values) else { return false }
        let ocr = await ocrText(of: out)
        for value in values
        where SensitiveShield.normalizedForMatch(value).count >= 4 {
            if SensitiveShield.lineContains(ocr, value: value) { return false }
        }
        let refound = SensitiveShield.detect(in: ocr)
        let selected = Set(values.map { SensitiveShield.normalizedForMatch($0) })
        if refound.contains(where: {
            selected.contains(SensitiveShield.normalizedForMatch($0.text)) }) {
            return false
        }
        // Inside each burned region OCR must read nothing.
        let origDoc = PDFDocument(data: original)
        for r in rects {
            guard let cg = autoreleasepool(invoking: {
                pageImage(from: out, at: r.pageIndex, maxDimension: 1600)?.cgImage
            }) else { continue }
            // Map original-page-normalized rect into the A4 output page
            // (same aspect-fit math as redactPermanent).
            var frac = r.rect
            if let bounds = origDoc?.page(at: r.pageIndex)?.bounds(for: .mediaBox),
               bounds.width > 0, bounds.height > 0 {
                let scale = min(a4.width / bounds.width, a4.height / bounds.height)
                let dw = bounds.width * scale / a4.width
                let dh = bounds.height * scale / a4.height
                frac = CGRect(x: (1 - dw) / 2 + r.rect.minX * dw,
                              y: (1 - dh) / 2 + r.rect.minY * dh,
                              width: r.rect.width * dw,
                              height: r.rect.height * dh)
            }
            let pixel = CGRect(x: frac.minX * CGFloat(cg.width),
                               y: frac.minY * CGFloat(cg.height),
                               width: frac.width * CGFloat(cg.width),
                               height: frac.height * CGFloat(cg.height))
            guard pixel.width > 8, pixel.height > 8,
                  let crop = cg.cropping(to: pixel) else { continue }
            let text = await OCRService.recognize(image: UIImage(cgImage: crop)).text
            if SensitiveShield.normalizedForMatch(text).count > 2 { return false }
        }
        return true
    }

    // MARK: Verification repair loop
    // Verification is not a dead-end rejection: if post-redaction
    // OCR can still read a selected value, a box is added/expanded
    // over exactly where OCR read it, the copy is re-rendered and
    // re-verified, bounded iterations. Only a copy still leaking
    // after repair is rejected (build 2612240118 rejected with OTP
    // exposed instead of covering it and saving).

    /// Map an A4-output-page fraction back to original-page
    /// normalized coordinates (inverse of redactPermanent's
    /// aspect-fit placement).
    static func originalRect(fromOutput frac: CGRect, pageIndex: Int,
                             original: Data) -> CGRect {
        guard let bounds = PDFDocument(data: original)?
                .page(at: pageIndex)?.bounds(for: .mediaBox),
              bounds.width > 0, bounds.height > 0 else { return frac }
        let scale = min(a4.width / bounds.width, a4.height / bounds.height)
        let dw = bounds.width * scale / a4.width
        let dh = bounds.height * scale / a4.height
        guard dw > 0, dh > 0 else { return frac }
        return CGRect(x: (frac.minX - (1 - dw) / 2) / dw,
                      y: (frac.minY - (1 - dh) / 2) / dh,
                      width: frac.width / dw, height: frac.height / dh)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// Grow a repair box deterministically: wider/taller than the
    /// readable glyphs OCR found, more on each repair round.
    static func repairExpanded(_ rect: CGRect, value: String,
                               round: Int) -> CGRect {
        let grow = 1 + 0.35 * CGFloat(round + 1)
        let h = min(0.09, rect.height * (1.5 + 0.4 * CGFloat(round)))
        let w = min(0.95, max(rect.width * grow,
                              CGFloat(value.count) * rect.height * 0.72 * grow))
        let r = CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2,
                       width: w, height: h)
        let x = max(0, min(r.minX, 1 - w)), y = max(0, min(r.minY, 1 - h))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Repair rects for every selected value still readable in the
    /// output, or nil on structural failure (page count / text
    /// layer) which no box can repair. Empty = clean.
    static func leakRepairRects(out: Data, original: Data,
                                values: [String], rects: [LocatedRect],
                                round: Int) async -> [LocatedRect]? {
        guard verifyRedacted(out, original: original, values: values)
        else { return nil }
        var repairs: [LocatedRect] = []
        for index in 0..<pageCount(of: out) {
            guard let image = autoreleasepool(invoking: {
                pageImage(from: out, at: index, maxDimension: 1600) })
            else { continue }
            for line in await OCRService.recognizeLines(image: image) {
                let lineNorm = SensitiveShield.normalizedForMatch(line.text)
                for value in values {
                    let needle = SensitiveShield.normalizedForMatch(value)
                    guard needle.count >= 3 else { continue }
                    let exact = SensitiveShield.lineContains(line.text, value: value)
                    let fragment = needle.count > 6
                        && (lineNorm.contains(String(needle.prefix(6)))
                            || lineNorm.contains(String(needle.suffix(6))))
                    let embedded = needle.count >= 6 && lineNorm.contains(needle)
                    guard exact || fragment || embedded else { continue }
                    // Segment OCR actually read: exact value segment,
                    // else the readable fragment's segment, else the
                    // non-label part of the line.
                    var segment = exact
                        ? OCRService.rect(of: value, in: line) : nil
                    if segment == nil, fragment {
                        let frag = lineNorm.contains(String(needle.prefix(6)))
                            ? String(value.prefix(6)) : String(value.suffix(6))
                        segment = SensitiveShield.proportionalRect(
                            lineRect: line.rect, lineText: line.text, value: frag)
                    }
                    let outRect = segment ?? line.rect
                    let orig = originalRect(fromOutput: outRect,
                                            pageIndex: index, original: original)
                    guard orig.width > 0, orig.height > 0 else { continue }
                    repairs.append(LocatedRect(
                        pageIndex: index,
                        rect: repairExpanded(orig, value: value, round: round)))
                }
            }
        }
        // Inside a burned region, the selected value itself must be
        // unreadable; label-edge letters are not value leakage and
        // must not false-reject forever (2612240118).
        let origDoc = PDFDocument(data: original)
        for r in rects {
            guard let cg = autoreleasepool(invoking: {
                pageImage(from: out, at: r.pageIndex, maxDimension: 1600)?.cgImage
            }) else { continue }
            var frac = r.rect
            if let bounds = origDoc?.page(at: r.pageIndex)?.bounds(for: .mediaBox),
               bounds.width > 0, bounds.height > 0 {
                let scale = min(a4.width / bounds.width, a4.height / bounds.height)
                let dw = bounds.width * scale / a4.width
                let dh = bounds.height * scale / a4.height
                frac = CGRect(x: (1 - dw) / 2 + r.rect.minX * dw,
                              y: (1 - dh) / 2 + r.rect.minY * dh,
                              width: r.rect.width * dw,
                              height: r.rect.height * dh)
            }
            let pixel = CGRect(x: frac.minX * CGFloat(cg.width),
                               y: frac.minY * CGFloat(cg.height),
                               width: frac.width * CGFloat(cg.width),
                               height: frac.height * CGFloat(cg.height))
            guard pixel.width > 8, pixel.height > 8,
                  let crop = cg.cropping(to: pixel) else { continue }
            let text = await OCRService.recognize(image: UIImage(cgImage: crop)).text
            let norm = SensitiveShield.normalizedForMatch(text)
            for value in values {
                let needle = SensitiveShield.normalizedForMatch(value)
                guard needle.count >= 3 else { continue }
                if norm.contains(needle)
                    || (needle.count > 6
                        && (norm.contains(String(needle.prefix(6)))
                            || norm.contains(String(needle.suffix(6))))) {
                    repairs.append(LocatedRect(
                        pageIndex: r.pageIndex,
                        rect: repairExpanded(r.rect, value: value, round: round)))
                }
            }
        }
        // Dedupe near-identical repairs.
        var kept: [LocatedRect] = []
        for r in repairs where !kept.contains(where: {
            $0.pageIndex == r.pageIndex
                && abs($0.rect.minX - r.rect.minX) < 0.004
                && abs($0.rect.minY - r.rect.minY) < 0.004
                && abs($0.rect.width - r.rect.width) < 0.01 }) {
            kept.append(r)
        }
        return kept
    }

    /// Redact, OCR-verify, repair any readable selected value by
    /// adding/expanding its box, re-render and re-verify — up to
    /// `maxRounds` repairs. Returns the clean copy, or nil only if
    /// still leaking after repair / structurally invalid.
    static func redactWithRepair(pdf: Data, values: [String],
                                 rects: [LocatedRect],
                                 maxRounds: Int = 4,
                                 progress: ((Int, Int) -> Void)? = nil) async -> Data? {
        var allRects = rects
        for round in 0...maxRounds {
            guard let out = redactPermanent(pdf: pdf, rects: allRects, progress: progress)
            else { return nil }
            guard let repairs = await leakRepairRects(
                out: out, original: pdf, values: values,
                rects: allRects, round: round) else { return nil }
            if repairs.isEmpty { return out }
            if round == maxRounds { return nil }
            allRects += repairs
        }
        return nil
    }

    /// Verify a permanent-redaction export: same page count, no
    /// extractable text at all (rasterized), none of the values present.
    static func verifyRedacted(_ out: Data, original: Data, values: [String]) -> Bool {
        guard pageCount(of: out) == pageCount(of: original), pageCount(of: out) > 0 else { return false }
        let text = extractText(from: out)
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let norm = SensitiveShield.normalizedForMatch(text)
        return values.allSatisfy { !norm.contains(SensitiveShield.normalizedForMatch($0)) }
    }

    /// OCR text of every page, for shield detection on imported PDFs that
    /// carry no extractable text.
    static func ocrText(of data: Data) async -> String {
        await ocrPageTexts(of: data).joined(separator: "\n")
    }

    /// OCR text per page, in order (invoice extraction keeps pages apart).
    /// `groupedRows` rebuilds visual rows (label column + value
    /// column on one line) for invoice extraction; the default keeps
    /// the plain top-to-bottom order other callers already rely on.
    static func ocrPageTexts(of data: Data,
                             groupedRows: Bool = false) async -> [String] {
        var pages: [String] = []
        for i in 0..<pageCount(of: data) {
            guard let image = autoreleasepool(invoking: {
                pageImage(from: data, at: i, maxDimension: 1600) })
            else { pages.append(""); continue }
            let lines = await OCRService.recognizeLines(image: image)
            if groupedRows {
                pages.append(OCRService.rowTexts(
                    from: lines.map { (text: $0.text, rect: $0.rect) })
                    .joined(separator: "\n"))
            } else {
                pages.append(lines.sorted { $0.rect.minY < $1.rect.minY }
                    .map(\.text).joined(separator: "\n"))
            }
        }
        return pages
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
    struct CompressionResult {
        let data: Data
        /// True when no level produced a smaller file, so `data` is the
        /// untouched original — compression must never grow a file.
        let alreadySmall: Bool
    }

    /// Smart compression: try the chosen level first (best quality), then
    /// stronger levels. The result is NEVER larger than the input: a small
    /// text PDF re-rendered as JPEG pages would grow (35 KB -> 47 KB), so
    /// when nothing beats the original, the original is kept as-is.
    static func compressSmart(pdf: Data, level: CompressionLevel) -> CompressionResult? {
        let levels: [CompressionLevel]
        switch level {
        case .light: levels = [.light, .medium, .strong]
        case .medium: levels = [.medium, .strong]
        case .strong: levels = [.strong]
        }
        var renderedAny = false
        for candidate in levels {
            let images = pageImages(from: pdf, maxDimension: candidate.maxDim)
            guard !images.isEmpty else { continue }
            renderedAny = true
            let compressed = makePDF(images: images, quality: candidate.quality)
            if compressed.count < pdf.count {
                return CompressionResult(data: compressed, alreadySmall: false)
            }
        }
        guard renderedAny else { return nil }
        return CompressionResult(data: pdf, alreadySmall: true)
    }

    static func compress(pdf: Data, level: CompressionLevel) -> Data? {
        compressSmart(pdf: pdf, level: level)?.data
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
