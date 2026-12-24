import SwiftUI

/// Post-capture editor: filters, rotate, brightness/contrast, before/after,
/// page reorder/duplicate/delete, OCR, then save as searchable PDF.
struct PageEditorView: View {
    let l: L
    @Binding var pages: [UIImage]
    var mode: ScanMode = .document
    var onSave: (String, [UIImage], [String]) -> Void

    @State private var selected = 0
    @State private var filter: ImageFilter = .autoEnhance
    @State private var brightness: Double = 0
    @State private var contrast: Double = 0
    @State private var showOriginal = false
    @State private var title = ""
    @State private var saving = false
    @State private var rotations: [Int: Int] = [:]

    private var current: UIImage? { pages.indices.contains(selected) ? pages[selected] : nil }
    private func processed(_ image: UIImage, index: Int) -> UIImage {
        var img = ImageProcessor.rotated(image, quarterTurns: rotations[index] ?? 0)
        img = ImageProcessor.apply(filter, to: img, brightness: brightness, contrast: contrast)
        return img
    }

    var body: some View {
        VStack(spacing: 12) {
            if let image = current {
                ZStack(alignment: .topTrailing) {
                    Image(uiImage: showOriginal ? image : processed(image, index: selected))
                        .resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .shadow(radius: 6)
                    Button(showOriginal ? l.s("بعد", "After") : l.s("قبل", "Before")) {
                        showOriginal.toggle()
                    }.buttonStyle(.borderedProminent).tint(Theme.navyFixed).padding(8)
                }.frame(maxHeight: 380)
            }
            pageStrip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ImageFilter.allCases) { f in
                        Button(f.title(l)) { filter = f }
                            .buttonStyle(.bordered)
                            .tint(filter == f ? Theme.navy : .gray)
                    }
                }.padding(.horizontal, 4)
            }
            VStack(spacing: 6) {
                HStack { Text(l.s("الإضاءة", "Brightness")).font(.caption)
                    Slider(value: $brightness, in: -0.4...0.4) }
                HStack { Text(l.s("التباين", "Contrast")).font(.caption)
                    Slider(value: $contrast, in: -0.4...0.6) }
            }
            HStack(spacing: 14) {
                toolButton(l.s("تدوير", "Rotate"), "rotate.right") {
                    rotations[selected, default: 0] += 1
                }
                toolButton(l.s("تكرار", "Duplicate"), "plus.square.on.square") {
                    if let image = current { pages.insert(image, at: selected + 1) }
                }
                toolButton(l.s("حذف صفحة", "Delete Page"), "trash") {
                    if pages.count > 1 {
                        pages.remove(at: selected)
                        selected = min(selected, pages.count - 1)
                    }
                }
                toolButton(l.s("نقل لليسار", "Move Left"), "arrow.left") { move(-1) }
                toolButton(l.s("نقل لليمين", "Move Right"), "arrow.right") { move(1) }
            }
            TextField(l.s("عنوان المستند", "Document title"), text: $title)
                .textFieldStyle(.roundedBorder)
            PrimaryButton(title: saving ? l.s("جارٍ الحفظ واستخراج النص…", "Saving & extracting text…")
                                         : l.s("حفظ كمستند PDF", "Save as PDF"),
                          icon: "checkmark.circle.fill") {
                Task { await save() }
            }.disabled(saving || pages.isEmpty)
        }
        .padding(16)
        .background(Theme.background)
        .onAppear {
            if title.isEmpty {
                let f = DateFormatter(); f.dateStyle = .medium
                title = "\(mode.title(l)) \(f.string(from: Date()))"
            }
        }
    }

    private var pageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(pages.enumerated()), id: \.offset) { i, image in
                    VStack(spacing: 4) {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: 56, height: 74).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .stroke(selected == i ? Theme.sky : .clear, lineWidth: 3))
                        Text("\(i + 1)").font(.caption2)
                    }.onTapGesture { selected = i }
                }
            }.padding(.horizontal, 4)
        }
    }
    private func toolButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                Text(title).font(.caption2).lineLimit(1)
            }
        }.foregroundStyle(Theme.navy)
    }
    private func move(_ delta: Int) {
        let target = selected + delta
        guard pages.indices.contains(target) else { return }
        pages.swapAt(selected, target); selected = target
    }
    private func save() async {
        saving = true
        let edited = pages.enumerated().map { processed($0.element, index: $0.offset) }
        var ocr: [String] = []
        for image in edited { ocr.append(await OCRService.recognize(image: image).text) }
        saving = false
        onSave(title.isEmpty ? l.s("مستند", "Document") : title, edited, ocr)
    }
}
