import SwiftUI
import VisionKit
import PhotosUI

/// VisionKit document camera: auto edge detection, perspective correction, multi-page.
struct DocumentCameraView: UIViewControllerRepresentable {
    var onFinish: ([UIImage]) -> Void
    var onCancel: () -> Void
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentCameraView
        init(_ parent: DocumentCameraView) { self.parent = parent }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFinishWith scan: VNDocumentCameraScan) {
            let images = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            parent.onFinish(images)
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.onCancel()
        }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFailWithError error: Error) {
            parent.onCancel()
        }
    }
}

struct PhotoImportView: View {
    let l: L
    var onPick: ([UIImage]) -> Void
    @Environment(\.dismiss) var dismiss
    @State private var items: [PhotosPickerItem] = []
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 56))
                    .foregroundStyle(Theme.navy)
                Text(l.s("اختر صوراً لتحويلها إلى مستند", "Choose images to turn into a document"))
                    .multilineTextAlignment(.center)
                PhotosPicker(selection: $items, maxSelectionCount: 50, matching: .images) {
                    Label(l.s("اختيار الصور", "Choose Photos"), systemImage: "photo.badge.plus")
                        .font(.headline)
                }
            }.padding(32)
            .navigationTitle(l.s("استيراد صورة", "Import Image"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button(l.s("إلغاء", "Cancel")) { dismiss() } } }
            .onChange(of: items) { _, new in
                guard !new.isEmpty else { return }
                Task {
                    var images: [UIImage] = []
                    for item in new {
                        if let data = try? await item.loadTransferable(type: Data.self),
                           let image = UIImage(data: data) { images.append(image) }
                    }
                    onPick(images); dismiss()
                }
            }
        }
    }
}

struct ScannerFlowView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @EnvironmentObject var subscriptions: SubscriptionService
    @Environment(\.dismiss) var dismiss
    @State private var mode: ScanMode = .document
    @State private var pages: [UIImage] = []
    @State private var stage: Stage = .chooseMode
    @State private var showPaywall = false
    enum Stage { case chooseMode, camera, edit }

    var body: some View {
        NavigationStack {
            Group {
                switch stage {
                case .chooseMode: modePicker
                case .camera:
                    if VNDocumentCameraViewController.isSupported {
                        DocumentCameraView(onFinish: { images in
                            pages = applyMode(images)
                            stage = pages.isEmpty ? .chooseMode : .edit
                        }, onCancel: { stage = .chooseMode })
                        .ignoresSafeArea()
                    } else {
                        EmptyStateView(icon: "camera.fill",
                            title: l.s("الكاميرا غير متاحة", "Camera unavailable"),
                            message: l.s("هذا الجهاز لا يدعم ماسح المستندات. استورد صورة بدلاً من ذلك.",
                                         "This device doesn't support the document scanner. Import an image instead."))
                    }
                case .edit:
                    PageEditorView(l: l, pages: $pages, mode: mode) { title, edited, ocr in
                        store.addDocument(images: edited, title: title, ocrTexts: ocr)
                        subscriptions.recordScan()
                        dismiss()
                    }
                }
            }
            .navigationTitle(l.s("مسح ضوئي", "Scan"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(l.s("إغلاق", "Close")) { dismiss() }
                }
            }
            .sheet(isPresented: $showPaywall) { PaywallView(l: l) }
        }
    }

    private func applyMode(_ images: [UIImage]) -> [UIImage] {
        guard let aspect = mode.aspect else { return images }
        return images.map { ImageProcessor.cropped($0, aspect: aspect) }
    }

    private var modePicker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(l.s("اختر وضع المسح", "Choose scan mode")).font(.title2.bold())
                Text(l.s("يكتشف الماسح حدود الورقة تلقائياً ويصحح المنظور. يمكنك مسح صفحات متعددة في جلسة واحدة.",
                         "The scanner auto-detects page edges and corrects perspective. Scan multiple pages in one session."))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(ScanMode.allCases) { m in
                        Button {
                            mode = m
                            if subscriptions.canScan { stage = .camera } else { showPaywall = true }
                        } label: {
                            VStack(spacing: 10) {
                                Image(systemName: m.icon).font(.title).foregroundStyle(Theme.navy)
                                Text(m.title(l)).font(.headline).foregroundStyle(.primary)
                            }.frame(maxWidth: .infinity).padding(.vertical, 22).card()
                        }.buttonStyle(.plain)
                    }
                }
                if !subscriptions.canScan {
                    Label(l.s("انتهت عمليات المسح المجانية هذا الشهر. رقِّ إلى Plus لمسح غير محدود.",
                              "Free scans used up this month. Upgrade to Plus for unlimited scanning."),
                          systemImage: "info.circle").foregroundStyle(Theme.warning)
                }
            }.padding(16)
        }.background(Theme.background)
    }
}
