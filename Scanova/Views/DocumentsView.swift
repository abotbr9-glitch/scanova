import SwiftUI

struct DocumentsView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @State private var sort: SortOrder = .dateDesc
    @State private var grid = false
    @State private var selection: Set<UUID> = []
    @State private var selecting = false
    @State private var showTrash = false
    @State private var showSearch = false
    @State private var newFolder = false
    @State private var folderName = ""
    @State private var folderFilter: UUID?
    @State private var moveToNewFolder = false
    @State private var moveFolderName = ""
    @State private var favoritesOnly = false

    private var docs: [ScanDocument] {
        var list = store.active
        if favoritesOnly { list = list.filter(\.isFavorite) }
        if let folderFilter {
            let name = store.folders.first { $0.id == folderFilter }?.name
            list = list.filter { $0.folderID == folderFilter || $0.category == name }
        }
        return store.sorted(list, by: sort)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                folderBar
                if docs.isEmpty {
                    EmptyStateView(icon: favoritesOnly ? "star" : "folder",
                        title: favoritesOnly ? l.s("لا مفضلة بعد", "No favorites yet")
                                             : l.s("لا مستندات هنا", "Nothing here"),
                        message: favoritesOnly
                            ? l.s("اسحب أي مستند واضغط مفضلة، وستجده هنا.",
                                  "Swipe any document and tap Favorite; it will appear here.")
                            : l.s("امسح مستنداً أو انقل ملفات إلى هذا المجلد.",
                                  "Scan a document or move files into this folder."))
                    Spacer()
                } else if grid {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            ForEach(docs) { doc in cell(doc) }
                        }.padding(16)
                    }
                } else {
                    List(docs) { doc in
                        HStack {
                            if selecting {
                                Image(systemName: selection.contains(doc.id)
                                      ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(Theme.sky)
                                Button { toggle(doc.id) } label: {
                                    DocumentRow(l: l, doc: doc)
                                }.buttonStyle(.plain)
                            } else {
                                NavigationLink { DocumentDetailView(l: l, documentID: doc.id) } label: {
                                    DocumentRow(l: l, doc: doc)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { store.trash([doc.id]) } label: {
                                Label(l.s("حذف", "Delete"), systemImage: "trash")
                            }
                            Button { store.update(doc.id) { $0.isFavorite.toggle() } } label: {
                                Label(l.s("مفضلة", "Favorite"), systemImage: "star")
                            }.tint(.orange)
                        }
                    }.listStyle(.plain)
                }
                if selecting && !selection.isEmpty {
                    HStack(spacing: 16) {
                        Button(l.s("حذف (\(selection.count))", "Delete (\(selection.count))")) {
                            store.trash(selection); selection = []; selecting = false
                        }.foregroundStyle(Theme.danger)
                        Menu {
                            ForEach(store.folders.filter { $0.parentID == nil }) { folder in
                                Button {
                                    store.move(selection, to: folder)
                                    folderFilter = folder.id
                                    selection = []; selecting = false
                                } label: { Label(categoryTitle(folder.name, l), systemImage: "folder") }
                            }
                            Divider()
                            Button { moveToNewFolder = true } label: {
                                Label(l.s("مجلد جديد…", "New Folder…"),
                                      systemImage: "folder.badge.plus")
                            }
                        } label: {
                            Label(l.s("نقل إلى (\(selection.count))",
                                      "Move (\(selection.count))"),
                                  systemImage: "folder")
                        }
                        Spacer()
                        ShareLink(items: selection.compactMap { id in
                            store.documents.first { $0.id == id }.map { store.fileURL($0.fileName) }
                        }) { Label(l.s("مشاركة", "Share"), systemImage: "square.and.arrow.up") }
                    }.padding()
                }
            }
            .background(Theme.background)
            .navigationTitle(l.s("المستندات", "Documents"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(selecting ? l.s("تم", "Done") : l.s("تحديد", "Select")) {
                        selecting.toggle(); selection = []
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
                    Menu {
                        Picker(l.s("ترتيب", "Sort"), selection: $sort) {
                            ForEach(SortOrder.allCases, id: \.self) { Text($0.title(l)).tag($0) }
                        }
                        Button { grid.toggle() } label: {
                            Label(grid ? l.s("عرض قائمة", "List view") : l.s("عرض شبكي", "Grid view"),
                                  systemImage: grid ? "list.bullet" : "square.grid.2x2")
                        }
                        Button { newFolder = true } label: {
                            Label(l.s("مجلد جديد", "New Folder"), systemImage: "folder.badge.plus")
                        }
                        Button { showTrash = true } label: {
                            Label(l.s("سلة المحذوفات", "Trash"), systemImage: "trash")
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .sheet(isPresented: $showSearch) { SearchView(l: l) }
            .sheet(isPresented: $showTrash) { TrashView(l: l) }
            .alert(l.s("مجلد جديد", "New Folder"), isPresented: $newFolder) {
                TextField(l.s("الاسم", "Name"), text: $folderName)
                Button(l.s("إنشاء", "Create")) {
                    if !folderName.isEmpty { store.addFolder(name: folderName); folderName = "" }
                }
                Button(l.s("إلغاء", "Cancel"), role: .cancel) {}
            }
            .alert(l.s("مجلد جديد ونقل المحددة إليه", "New Folder & Move Selected"),
                   isPresented: $moveToNewFolder) {
                TextField(l.s("اسم المجلد", "Folder name"), text: $moveFolderName)
                Button(l.s("إنشاء ونقل", "Create & Move")) {
                    if let folder = store.createFolderAndMove(selection, name: moveFolderName) {
                        folderFilter = folder.id
                        selection = []; selecting = false
                    }
                    moveFolderName = ""
                }
                Button(l.s("إلغاء", "Cancel"), role: .cancel) { moveFolderName = "" }
            }
        }
    }

    private var folderBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(l.s("الكل", "All"), active: folderFilter == nil && !favoritesOnly) {
                    folderFilter = nil; favoritesOnly = false }
                chip(l.s("⭐ المفضلة", "⭐ Favorites"), active: favoritesOnly) {
                    favoritesOnly = true; folderFilter = nil }
                ForEach(store.folders.filter { $0.parentID == nil }) { folder in
                    chip(categoryTitle(folder.name, l), active: folderFilter == folder.id && !favoritesOnly) {
                        folderFilter = folder.id; favoritesOnly = false }
                        .contextMenu {
                            Button(role: .destructive) { store.deleteFolder(folder.id) } label: {
                                Label(l.s("حذف المجلد", "Delete Folder"), systemImage: "trash")
                            }
                        }
                }
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
    private func chip(_ title: String, active: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.bold())
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(active ? Theme.navyFixed : Theme.card)
                .foregroundStyle(active ? .white : .primary)
                .clipShape(Capsule())
        }
    }
    private func cell(_ doc: ScanDocument) -> some View {
        NavigationLink { DocumentDetailView(l: l, documentID: doc.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                if let image = store.pageImages(for: doc).first {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(height: 130).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    Image(systemName: "doc.richtext").font(.largeTitle).frame(height: 130)
                }
                Text(doc.title).font(.subheadline.bold()).lineLimit(2).foregroundStyle(.primary)
                Text("\(doc.pageCount) \(l.s("صفحة", "pages"))")
                    .font(.caption).foregroundStyle(.secondary)
            }.card()
        }.buttonStyle(.plain)
    }
    private func toggle(_ id: UUID) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }
}

struct TrashView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @Environment(\.dismiss) var dismiss
    @State private var confirmEmpty = false
    var body: some View {
        NavigationStack {
            Group {
                if store.trashed.isEmpty {
                    EmptyStateView(icon: "trash", title: l.s("السلة فارغة", "Trash is empty"),
                                   message: "")
                } else {
                    List(store.trashed) { doc in
                        DocumentRow(l: l, doc: doc)
                            .swipeActions {
                                Button { store.restore([doc.id]) } label: {
                                    Label(l.s("استعادة", "Restore"), systemImage: "arrow.uturn.backward")
                                }.tint(Theme.success)
                                Button(role: .destructive) { store.deletePermanently([doc.id]) } label: {
                                    Label(l.s("حذف نهائي", "Delete Forever"), systemImage: "trash.fill")
                                }
                            }
                    }
                }
            }
            .navigationTitle(l.s("سلة المحذوفات", "Trash"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(l.s("إغلاق", "Close")) { dismiss() }
                }
                if !store.trashed.isEmpty {
                    ToolbarItem(placement: .bottomBar) {
                        Button(l.s("إفراغ السلة", "Empty Trash"), role: .destructive) {
                            confirmEmpty = true
                        }
                    }
                }
            }
            .confirmationDialog(l.s("حذف نهائي لكل المحذوفات؟", "Permanently delete all trash?"),
                                isPresented: $confirmEmpty) {
                Button(l.s("حذف نهائي", "Delete Forever"), role: .destructive) {
                    store.deletePermanently(Set(store.trashed.map(\.id)))
                }
            }
        }
    }
}

struct SearchView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    var body: some View {
        NavigationStack {
            Group {
                if query.isEmpty {
                    EmptyStateView(icon: "magnifyingglass",
                        title: l.s("بحث شامل", "Global Search"),
                        message: l.s("ابحث في الأسماء والنصوص المستخرجة والملاحظات والتصنيفات.",
                                     "Search names, extracted text, notes and categories."))
                } else if store.search(query).isEmpty {
                    EmptyStateView(icon: "doc.text.magnifyingglass",
                        title: l.s("لا نتائج", "No results"), message: query)
                } else {
                    List(store.search(query)) { doc in
                        NavigationLink { DocumentDetailView(l: l, documentID: doc.id) } label: {
                            DocumentRow(l: l, doc: doc)
                        }
                    }
                }
            }
            .navigationTitle(l.s("بحث", "Search"))
            .searchable(text: $query, prompt: l.s("ابحث بالعربية أو الإنجليزية", "Search Arabic or English"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button(l.s("إغلاق", "Close")) { dismiss() } } }
        }
    }
}
