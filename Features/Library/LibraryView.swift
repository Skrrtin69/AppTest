import SwiftUI

/// Grid of completed downloads, stored under Documents/Downloads (also visible in the Files app).
struct LibraryView: View {
    /// Not observed directly: it changes on every download tick. `library` tells this
    /// screen when finished items or the queue's size change.
    private var downloads: DownloadManager { DownloadManager.shared }
    @ObservedObject private var library = DownloadedPosts.shared
    @ObservedObject private var registry = AdapterRegistry.shared
    @ObservedObject private var settings = AppSettings.shared
    @State private var siteFilter: String?
    @State private var search = ""
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var viewer: ViewerRequest?
    @State private var confirmDelete = false
    @State private var showQueue = false
    @State private var advanced = false
    @State private var renaming: [String]?
    @State private var reversing: PostBatch?
    @ObservedObject private var autoTags = AutoTags.shared

    enum SortOrder: String, CaseIterable { case newest = "Newest First", oldest = "Oldest First", largest = "Largest First", shuffled = "Shuffled" }
    /// A new order each time Shuffled is picked, stable while browsing.
    @State private var shuffleSeed = UInt64.random(in: 1...UInt64.max)
    @AppStorage("librarySort") private var sortRaw = SortOrder.newest.rawValue
    var sortOrder: SortOrder { SortOrder(rawValue: sortRaw) ?? .newest }

    var items: [DownloadItem] {
        let list = filteredItems
        switch sortOrder {
        case .newest: return Self.galleriesInReadingOrder(list)
        case .oldest: return Self.galleriesInReadingOrder(list.reversed())
        case .largest: return list.sorted { $0.bytesTotal > $1.bytesTotal }
        case .shuffled:
            let seed = shuffleSeed
            return list.map { (FavoritesView.mix($0.id, seed), $0) }.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
    }

    /// Keeps a gallery's pages together and in reading order, where its first item was.
    static func galleriesInReadingOrder(_ list: [DownloadItem]) -> [DownloadItem] {
        var galleries: [String: [(number: Int, item: DownloadItem)]] = [:]
        let keys = list.map { item -> String? in
            guard let p = item.post.galleryPage else { return nil }
            let key = "\(item.post.siteID):\(p.gallery)"
            galleries[key, default: []].append((p.number, item))
            return key
        }
        guard !galleries.isEmpty else { return list }
        var out: [DownloadItem] = []
        for (item, key) in zip(list, keys) {
            guard let key = key else { out.append(item); continue }
            // Placed as a whole at its first item; nothing left for the others.
            guard let pages = galleries.removeValue(forKey: key) else { continue }
            out += pages.sorted { $0.number < $1.number }.map { $0.item }
        }
        return out
    }

    private var filteredItems: [DownloadItem] {
        let q = search.lowercased().trimmingCharacters(in: .whitespaces)
        if advanced {
            // Filters like size:>5MB ratio:>2:1 source:demo-a type:video, plus words.
            return LibraryQuery.filter(downloads.completed.reversed().filter { siteFilter == nil || $0.post.siteID == siteFilter }, q)
        }
        return downloads.completed.reversed().filter { item in
            (siteFilter == nil || item.post.siteID == siteFilter) &&
            (q.isEmpty || item.filename.lowercased().contains(q) || item.post.siteID.lowercased().contains(q) ||
             registry.displayName(for: item.post.siteID).lowercased().contains(q) ||
             item.post.tags.contains { $0.lowercased().contains(q) } ||
             autoTags.labels(item.id).contains { $0.lowercased().contains(q) })
        }
    }

    var sites: [String] { Array(Set(downloads.completed.map { $0.post.siteID })).sorted() }

    /// Library items as posts that point at the local files.
    func localPosts(_ list: [DownloadItem]) -> [Post] {
        list.compactMap { i in i.fileURL.map { i.post.with(mediaURL: $0, thumbnailURL: i.post.mediaType == .image || i.post.mediaType == .gif ? $0 : nil) } }
    }

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: settings.gridSpacing),
              count: settings.columns(landscape: verticalSizeClass == .compact || horizontalSizeClass == .regular))
    }

    var body: some View {
        NavigationView {
            // Filtered and sorted once per redraw (it ran three times).
            let list = items
            VStack(spacing: 0) {
                if downloads.completed.isEmpty {
                    EmptyStateView(icon: "tray", title: "Library is empty",
                                   message: "Downloaded media shows up here. Tap the download button in the viewer, or select several thumbnails and download them together.")
                } else if list.isEmpty {
                    EmptyStateView(icon: "magnifyingglass", title: "No matches", message: "Nothing in your library matches this filter.")
                } else {
                    ScrollView {
                        let posts = localPosts(list)
                        LazyVGrid(columns: columns, spacing: settings.gridSpacing) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                                cell(item, post: posts.indices.contains(i) ? posts[i] : item.post)
                                    .onTapGesture {
                                        if selecting { toggle(item.id) } else { viewer = ViewerRequest(posts: posts, index: i) }
                                    }
                                    .contextMenu { menu(for: [item]) }
                            }
                        }
                        .padding(3)
                        Text("\(list.count) item\(list.count == 1 ? "" : "s")").font(.caption).foregroundColor(.secondary).padding()
                    }
                }
                if selecting { selectionBar }
            }
            .themedBackground()
            .searchable(text: $search, prompt: advanced ? "size:>5MB ratio:>2:1 source:site type:video" : "Search filename, tags, site")
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        Button { siteFilter = nil } label: { siteFilter == nil ? Label("All Sites", systemImage: "checkmark") : Label("All Sites", systemImage: "") }
                        ForEach(sites, id: \.self) { s in
                            Button { siteFilter = s } label: {
                                siteFilter == s ? Label(registry.displayName(for: s), systemImage: "checkmark") : Label(registry.displayName(for: s), systemImage: "")
                            }
                        }
                        Section("Sort") {
                            ForEach(SortOrder.allCases, id: \.self) { o in
                                Button { if o == .shuffled { shuffleSeed = UInt64.random(in: 1...UInt64.max) }; sortRaw = o.rawValue } label: {
                                    sortOrder == o ? Label(o.rawValue, systemImage: "checkmark") : Label(o.rawValue, systemImage: "")
                                }
                            }
                        }
                    } label: { Label(siteFilter.map { registry.displayName(for: $0) } ?? "All Sites", systemImage: "line.3.horizontal.decrease.circle") }
                    .accessibilityLabel("Filter by site")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack {
                        Button { advanced.toggle(); Haptics.tap()
                            ToastCenter.shared.show(advanced ? "Advanced search: size:>5MB ratio:>2:1 source:site type:video" : "Simple search")
                        } label: { Image(systemName: advanced ? "line.3.horizontal.decrease.circle.fill" : "text.magnifyingglass") }
                        .accessibilityLabel(advanced ? "Advanced search on" : "Advanced search off")
                        .accessibilityIdentifier("advancedSearch")
                        Button { showQueue = true } label: {
                            Image(systemName: downloads.queue.isEmpty ? "arrow.down.circle" : "arrow.down.circle.fill")
                                .overlay(alignment: .topTrailing) {
                                    if !downloads.queue.isEmpty {
                                        Text("\(downloads.queue.count)").font(.caption2.bold()).foregroundColor(.white)
                                            .padding(3).background(Circle().fill(Color.red)).offset(x: 9, y: -8)
                                    }
                                }
                        }
                        .accessibilityLabel("Downloads, \(downloads.queue.count) in progress")
                        .accessibilityIdentifier("openDownloads")
                        Button(selecting ? "Done" : "Select") { selecting.toggle(); selected = [] }
                            .disabled(downloads.completed.isEmpty)
                    }
                }
            }
            .fullScreenCover(item: $viewer) { ViewerView(posts: $0.posts, startIndex: $0.index, isLocal: true) }
            .sheet(isPresented: $showQueue) { DownloadsView() }
            .sheet(item: Binding(get: { renaming.map { RenameRequest(ids: $0) } }, set: { renaming = $0?.ids })) { BulkRenameSheet(ids: $0.ids) }
            .sheet(item: $reversing) { MassReverseSheet(posts: $0.posts) }
            .confirmationDialog("Delete \(selected.count) item(s) from this device?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    downloads.removeWithUndo(Array(selected)); selected = []; selecting = false
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        Haptics.tap()
    }

    func cell(_ item: DownloadItem, post: Post) -> some View {
        GridCell(post: post, aspect: settings.thumbAspect, selecting: selecting, isSelected: selected.contains(item.id))
            .accessibilityLabel("Library \(item.filename)\(selected.contains(item.id) ? ", selected" : "")")
    }

    @ViewBuilder func menu(for list: [DownloadItem]) -> some View {
        Button { Task { await downloads.exportToPhotos(list) } } label: { Label("Save to Photos", systemImage: "photo.on.rectangle") }
        Button { downloads.exportToFiles(list) } label: { Label("Export to Files", systemImage: "folder") }
        Button { downloads.exportZIP(list) } label: { Label("Export as ZIP", systemImage: "doc.zipper") }
        Button { Presenter.share(list.compactMap { $0.fileURL }) } label: { Label("Share", systemImage: "square.and.arrow.up") }
        Button {
            selecting = true
            selected = Set(list.map { $0.id })
        } label: { Label("Select", systemImage: "checkmark.circle") }
        Button(role: .destructive) { downloads.removeWithUndo(list.map { $0.id }) } label: { Label("Delete", systemImage: "trash") }
    }

    var selectionBar: some View {
        let picked = items.filter { selected.contains($0.id) }
        return HStack(spacing: 18) {
            Button(selected.count == items.count ? "None" : "All") {
                selected = selected.count == items.count ? [] : Set(items.map { $0.id })
            }
            Button("Invert") { selected = Set(items.map { $0.id }).subtracting(selected) }
            Text("\(picked.count) selected").font(.subheadline)
            Spacer()
            Button { Task { await downloads.exportToPhotos(picked) } } label: { Image(systemName: "photo.on.rectangle") }
                .disabled(picked.isEmpty).accessibilityLabel("Save selected to Photos")
            Button { downloads.exportToFiles(picked) } label: { Image(systemName: "folder") }
                .disabled(picked.isEmpty).accessibilityLabel("Export selected to Files")
            Button { downloads.exportZIP(picked) } label: { Image(systemName: "doc.zipper") }
                .disabled(picked.isEmpty).accessibilityLabel("Export selected as ZIP")
            Button { renaming = picked.map(\.id) } label: { Image(systemName: "character.cursor.ibeam") }
                .disabled(picked.isEmpty).accessibilityLabel("Rename selected")
            Button { reversing = PostBatch(posts: localPosts(picked)) } label: { Image(systemName: "magnifyingglass.circle") }
                .disabled(picked.isEmpty).accessibilityLabel("Reverse search selected")
            Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                .disabled(picked.isEmpty).accessibilityLabel("Delete selected")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.thinMaterial)
    }
}

struct RenameRequest: Identifiable {
    let ids: [String]
    var id: String { ids.joined(separator: ",") }
}
