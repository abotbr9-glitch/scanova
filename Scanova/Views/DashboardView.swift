import SwiftUI
import UniformTypeIdentifiers

struct DashboardView: View {
    let l: L
    var openScanner: () -> Void
    var goTab: (Int) -> Void
    @EnvironmentObject var store: DocumentStore
    @EnvironmentObject var subscriptions: SubscriptionService
    @State private var showSearch = false
    @State private var showReminders = false
    @State private var importPDF = false
    @State private var importImage = false
    @State private var newFolder = false
    @State private var folderName = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    scanCard
                    quickTools
                    if !store.recent.isEmpty {
                        sectionTitle(l.s("آخر المستندات", "Recent Documents"))
                        ForEach(store.recent.prefix(5)) { doc in
                            NavigationLink { DocumentDetailView(l: l, documentID: doc.id) } label: {
                                DocumentRow(l: l, doc: doc)
                            }.buttonStyle(.plain)
                        }
                    } else {
                        EmptyStateView(icon: "doc.viewfinder",
                            title: l.s("لا مستندات بعد", "No documents yet"),
                            message: l.s("امسح أول مستند أو استورد ملف PDF أو صورة.",
                                         "Scan your first document or import a PDF or image."))
                    }
                    if !store.favorites.isEmpty {
                        sectionTitle(l.s("المفضلة", "Favorites"))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(store.favorites) { doc in
                                    NavigationLink { DocumentDetailView(l: l, documentID: doc.id) } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Image(systemName: "star.fill").foregroundStyle(.orange)
                                            Text(doc.title).font(.subheadline.bold()).lineLimit(2)
                                            Text("\(doc.pageCount) " + l.s("صفحة", "pages"))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }.frame(width: 140, alignment: .leading).card()
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    storageCard
                }.padding(16)
            }
            .background(Theme.background)
            .navigationBarHidden(true)
            .sheet(isPresented: $showSearch) { SearchView(l: l) }
            .sheet(isPresented: $showReminders) { RemindersView(l: l) }
            .fileImporter(isPresented: $importPDF, allowedContentTypes: [.pdf]) { result in
                if case .success(let url) = result,
                   url.startAccessingSecurityScopedResource(),
                   let data = try? Data(contentsOf: url) {
                    store.importPDF(data: data, title: url.deletingPathExtension().lastPathComponent)
                    url.stopAccessingSecurityScopedResource()
                }
            }
            .sheet(isPresented: $importImage) {
                PhotoImportView(l: l) { images in
                    if !images.isEmpty {
                        store.addDocument(images: images,
                                          title: l.s("مستند مستورد", "Imported Document"))
                    }
                }
            }
            .alert(l.s("مجلد جديد", "New Folder"), isPresented: $newFolder) {
                TextField(l.s("الاسم", "Name"), text: $folderName)
                Button(l.s("إنشاء", "Create")) {
                    if !folderName.isEmpty { store.addFolder(name: folderName); folderName = "" }
                }
                Button(l.s("إلغاء", "Cancel"), role: .cancel) {}
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("SCANOVA").font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.navy).tracking(2)
                Text(l.s("مساحة عمل مستنداتك", "Your document workspace"))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Button { showSearch = true } label: {
                Image(systemName: "magnifyingglass").font(.title3)
            }.accessibilityLabel(l.s("بحث شامل", "Search"))
            Button { showReminders = true } label: {
                Image(systemName: "bell").font(.title3)
            }.accessibilityLabel(l.s("التذكيرات", "Reminders"))
            Button { goTab(4) } label: {
                Image(systemName: "gearshape").font(.title3)
            }.accessibilityLabel(l.s("الإعدادات", "Settings"))
        }.foregroundStyle(Theme.navy)
    }

    private var scanCard: some View {
        Button(action: openScanner) {
            HStack(spacing: 16) {
                Image(systemName: "doc.viewfinder.fill").font(.system(size: 44))
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.s("مسح مستند", "Scan Document")).font(.title3.bold())
                    Text(subscriptions.tier >= .plus
                         ? l.s("مسح غير محدود", "Unlimited scanning")
                         : l.s("المتبقي مجاناً هذا الشهر: \(max(0, 20 - subscriptions.scansThisMonth))",
                               "Free scans left this month: \(max(0, 20 - subscriptions.scansThisMonth))"))
                        .font(.subheadline).opacity(0.85)
                }
                Spacer()
                Image(systemName: "chevron.forward")
            }
            .foregroundStyle(.white).padding(20)
            .background(Theme.gradient)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private var quickTools: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
            quick(l.s("استيراد PDF", "Import PDF"), "doc.badge.plus") { importPDF = true }
            quick(l.s("استيراد صورة", "Import Image"), "photo.badge.plus") { importImage = true }
            quick(l.s("مسح دفعات", "Batch Scan"), "doc.on.doc") { openScanner() }
            quick(l.s("مجلد جديد", "New Folder"), "folder.badge.plus") { newFolder = true }
            quick(l.s("بحث", "Search"), "magnifyingglass") { showSearch = true }
            quick(l.s("التوقيعات", "Signatures"), "signature") { goTab(3) }
            quick(l.s("أدوات PDF", "PDF Tools"), "wrench.and.screwdriver") { goTab(3) }
            quick(l.s("التذكيرات", "Reminders"), "bell") { showReminders = true }
        }
    }
    private func quick(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title2).foregroundStyle(Theme.navy)
                Text(title).font(.caption).foregroundStyle(.primary)
                    .multilineTextAlignment(.center).lineLimit(2)
            }.frame(maxWidth: .infinity).padding(.vertical, 12).card()
        }.buttonStyle(.plain)
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(l.s("التخزين المحلي", "Local Storage"), systemImage: "internaldrive")
                .font(.headline)
            Text(ByteCountFormatter.string(fromByteCount: store.storageBytes, countStyle: .file)
                 + " • \(store.active.count) " + l.s("مستند", "documents"))
                .foregroundStyle(.secondary)
            Text(l.s("كل ملفاتك على جهازك فقط، دون حساب أو خادم.",
                     "All files stay on your device. No account, no server."))
                .font(.caption).foregroundStyle(.secondary)
        }.card()
    }
    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.title3.bold())
    }
}

struct DocumentRow: View {
    let l: L; let doc: ScanDocument
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.richtext.fill").font(.title2).foregroundStyle(Theme.sky)
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.title).font(.headline).lineLimit(1).foregroundStyle(.primary)
                Text("\(doc.pageCount) \(l.s("صفحة", "pages")) • "
                     + ByteCountFormatter.string(fromByteCount: doc.fileSize, countStyle: .file)
                     + " • " + doc.modifiedAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if doc.isFavorite { Image(systemName: "star.fill").foregroundStyle(.orange) }
        }.card()
    }
}
