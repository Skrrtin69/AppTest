import Foundation
import CoreData
import Photos

struct DownloadItem: Identifiable, Hashable {
    enum State: String { case queued, downloading, paused, failed, completed }
    let id: String
    let post: Post
    var state: State
    var progress: Double
    var bytesTotal: Int64
    var relativePath: String?
    var error: String?
    let createdAt: Date
    let remoteURL: URL

    var fileURL: URL? { relativePath.map { DownloadManager.root.appendingPathComponent($0) } }
    var filename: String { relativePath.map { ($0 as NSString).lastPathComponent } ?? post.id }
}

/// Download queue. Uses a background URLSession (when enabled) so transfers continue while
/// the app is suspended; queue state lives in Core Data and is restored on relaunch.
/// All state is touched on the main thread (the session's delegate queue is `.main`).
final class DownloadManager: NSObject, ObservableObject {
    static let shared = DownloadManager()
    static let backgroundID = "com.skrrtin69.mediadeck.downloads"

    @Published private(set) var items: [DownloadItem] = [] {
        didSet { scheduleDownloadedRefresh() }
    }
    private var downloadedRefreshPending = false

    /// Recomputes which posts are in the Library at most once per run-loop turn (progress
    /// updates change `items` many times a second) and tells the grids only when it changed.
    private func scheduleDownloadedRefresh() {
        guard !downloadedRefreshPending else { return }
        downloadedRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.downloadedRefreshPending = false
            var keys = Set<String>()
            var h = Hasher()
            var queued = 0
            for i in self.items {
                if i.state == .completed {
                    keys.insert(i.post.key)
                    // A saved gallery page marks its gallery as downloaded too.
                    if let p = i.post.galleryPage { keys.insert("\(i.post.siteID):\(p.gallery)") }
                    if !self.pendingRemoval.contains(i.id) { h.combine(i.id); h.combine(i.relativePath) }
                } else {
                    queued += 1
                }
            }
            DownloadedPosts.shared.update(keys, librarySignature: h.finalize(), queueCount: queued)
        }
    }

    static var root: URL {
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Set by the app delegate when iOS relaunches us for background session events.
    var backgroundCompletionHandler: (() -> Void)?
    private var session: URLSession!
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var lastProgressPublish: [String: Double] = [:]
    /// Items the user chose to download despite the size limit.
    private var sizeOverride = Set<String>()
    private var ctx: NSManagedObjectContext { CoreDataStack.shared.context }
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    /// Items hidden while their Undo toast is showing; really deleted afterwards.
    @Published private(set) var pendingRemoval: Set<String> = [] {
        didSet { scheduleDownloadedRefresh() }
    }
    /// Decoy mode shows no downloads.
    private var shown: [DownloadItem] { LockManager.shared.decoyActive ? [] : items }
    var completed: [DownloadItem] { shown.filter { $0.state == .completed && !pendingRemoval.contains($0.id) } }

    /// Deletes after a 5-second Undo window.
    func removeWithUndo(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        pendingRemoval.formUnion(ids)
        ToastCenter.shared.show("Deleted \(ids.count) item\(ids.count == 1 ? "" : "s")", actionTitle: "Undo") { [weak self] in
            self?.pendingRemoval.subtract(ids)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) { [weak self] in
            guard let self = self else { return }
            let still = ids.filter { self.pendingRemoval.contains($0) }
            self.pendingRemoval.subtract(still)
            self.remove(still)
        }
    }
    var queue: [DownloadItem] { shown.filter { $0.state != .completed } }

    // MARK: Startup

    /// Set after a background transfer's file turned out to be unreadable (some sideload
    /// setups don't give the app access to the download daemon's files).
    static let backgroundUnsupportedKey = "backgroundDownloadsUnsupported"
    private(set) var usingBackground = false

    var backgroundUnsupported: Bool { UserDefaults.standard.bool(forKey: Self.backgroundUnsupportedKey) }

    private func makeSession(background: Bool) {
        let cfg: URLSessionConfiguration
        if background {
            cfg = .background(withIdentifier: Self.backgroundID)
            cfg.sessionSendsLaunchEvents = true
            cfg.isDiscretionary = false
        } else {
            cfg = .default
            cfg.urlCache = nil
        }
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.timeoutIntervalForRequest = 60
        usingBackground = background
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: .main)
    }

    func bootstrap() {
        makeSession(background: AppSettings.shared.backgroundDownloads && !backgroundUnsupported)
        loadFromStore()
        // Cut off by a lost connection before the app last closed: they resume once the
        // connection is known to be up (NetworkStatus posts its first answer at launch).
        for i in items where i.state == .failed && i.error == Self.connectionLostMessage { networkFailed.insert(i.id) }
        NotificationCenter.default.addObserver(forName: NetworkStatus.changed, object: nil, queue: .main) { [weak self] _ in
            self?.resumeAfterReconnect()
        }
        Task { @MainActor in
            let live = await session.allTasks.compactMap { $0 as? URLSessionDownloadTask }
            for t in live {
                if let id = t.taskDescription, items.contains(where: { $0.id == id }) { tasks[id] = t } else { t.cancel() }
            }
            // Items that were mid-transfer when the app died go back in the queue. Only those
            // are written back, in one save (every item used to be fetched and saved one by one
            // at each launch, which grew with the size of the library).
            var changed = false
            for i in items.indices where items[i].state == .downloading && tasks[items[i].id] == nil {
                items[i].state = .queued
                persist(items[i], save: false)
                changed = true
            }
            if changed { CoreDataStack.shared.save() }
            schedule()
        }
    }

    private func loadFromStore() {
        let r = NSFetchRequest<DownloadMO>(entityName: "Download")
        r.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        items = ((try? ctx.fetch(r)) ?? []).compactMap { mo in
            guard let post = try? decoder.decode(Post.self, from: mo.postData), let url = URL(string: mo.remoteURL) else { return nil }
            return DownloadItem(id: mo.id, post: post, state: DownloadItem.State(rawValue: mo.state) ?? .queued,
                                progress: mo.progress, bytesTotal: mo.bytesTotal, relativePath: mo.relativePath,
                                error: mo.errorMessage, createdAt: mo.createdAt, remoteURL: url)
        }
    }

    private func mo(_ id: String) -> DownloadMO? {
        let r = NSFetchRequest<DownloadMO>(entityName: "Download")
        r.predicate = NSPredicate(format: "id == %@", id)
        r.fetchLimit = 1
        return try? ctx.fetch(r).first
    }

    private func persist(_ item: DownloadItem, resumeData: Data?? = nil, save: Bool = true) {
        let m = mo(item.id) ?? {
            let n = DownloadMO(context: ctx)
            n.id = item.id
            n.createdAt = item.createdAt
            n.postKey = item.post.key
            n.siteID = item.post.siteID
            n.postData = (try? encoder.encode(item.post)) ?? Data()
            n.remoteURL = item.remoteURL.absoluteString
            n.tagsText = item.post.tags.joined(separator: " ")
            n.mediaType = item.post.mediaType.rawValue
            return n
        }()
        m.state = item.state.rawValue
        m.progress = item.progress
        m.bytesTotal = item.bytesTotal
        m.relativePath = item.relativePath
        m.errorMessage = item.error
        if let rd = resumeData { m.resumeData = rd }
        if save { CoreDataStack.shared.save() }
    }

    private func update(_ id: String, persist save: Bool = true, _ change: (inout DownloadItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        if save { persist(items[i]) }
    }

    // MARK: Enqueue

    /// Galleries as one post per page, loading the pages first where the search didn't list
    /// them. A gallery whose pages can't be loaded is left out, with a message.
    @MainActor
    private func splitIntoPages(_ posts: [Post]) async -> [Post] {
        var out: [Post] = []
        for post in posts {
            do {
                let full = try await GalleryLoader.shared.complete(post)
                out += full.isGallery ? (0..<full.pageTotal).map(full.page) : [full]
            } catch {
                ToastCenter.shared.error(error, prefix: "Couldn't load gallery \(post.id)")
            }
        }
        return out
    }

    /// Adds posts to the queue using the quality and filename settings. Galleries are saved
    /// page by page unless `wholeGalleries` is off (then only their cover or first picture).
    @MainActor
    func enqueue(_ posts: [Post], wholeGalleries: Bool = true) async {
        guard !LockManager.shared.decoyActive else { return }
        // Live streams (HLS playlists) are many small pieces, not one file.
        let streams = posts.filter { $0.mediaURL.pathExtension.lowercased() == "m3u8" }
        if !streams.isEmpty {
            ToastCenter.shared.show(streams.count == posts.count ? "Streams can't be downloaded, only played."
                                    : "\(streams.count) stream\(streams.count == 1 ? "" : "s") skipped: streams can only be played.")
        }
        let chosen = posts.filter { $0.mediaURL.pathExtension.lowercased() != "m3u8" }
        let posts = wholeGalleries ? await splitIntoPages(chosen) : chosen
        guard !posts.isEmpty else { return }
        let settings = AppSettings.shared
        // "Download all" on a gallery site quickly means thousands of files.
        if posts.count > chosen.count, posts.count > 300 {
            guard await Confirm.ask(title: "Download \(posts.count) pages?",
                                    message: "The \(chosen.count) selected posts have \(posts.count) pages in total. Every page is saved as its own file.",
                                    confirm: "Download") else { return }
        }
        // Mobile data: confirm batches and videos first.
        if settings.warnOnCellular, NetworkStatus.shared.onMeteredData,
           posts.count >= 5 || posts.contains(where: { $0.mediaType == .video }) {
            let what = posts.count == 1 ? "this video" : "\(posts.count) items"
            guard await Confirm.ask(title: "You're on mobile data",
                                    message: "Download \(what) over cellular? (You can turn this question off in Settings › Downloads.)",
                                    confirm: "Download") else { return }
        }
        var added = 0, skipped = 0
        // Lookups by post and by file address (was a scan of every past download per post).
        var byKey: [String: DownloadItem] = [:], byURL: [URL: DownloadItem] = [:]
        for i in items where i.state != .failed { byKey[i.post.key] = i; byURL[i.remoteURL] = i }
        for (offset, post) in posts.enumerated() {
            // Duplicate check: same post or same file already downloaded, and the file is still there.
            if let existing = byKey[post.key] ?? byURL[post.mediaURL] {
                if existing.state != .completed || existing.fileURL.map({ FileManager.default.fileExists(atPath: $0.path) }) == true {
                    skipped += 1
                    continue
                }
                remove([existing.id])     // record without its file: download again
            }
            let url: URL
            if let adapter = AdapterRegistry.shared.adapter(for: post.siteID) {
                url = (try? await adapter.fetchMediaURL(for: post, quality: settings.downloadQuality)) ?? post.mediaURL
            } else {
                url = settings.downloadQuality == .original ? post.mediaURL : (post.sampleURL ?? post.thumbnailURL)
            }
            let rel = Self.relativePath(for: post, url: url, index: offset + 1, settings: settings)
            let item = DownloadItem(id: UUID().uuidString, post: post, state: .queued, progress: 0, bytesTotal: 0,
                                    relativePath: rel, error: nil, createdAt: Date(), remoteURL: url)
            items.removeAll { $0.post.key == post.key && $0.state == .failed }
            items.append(item)
            byKey[post.key] = item
            byURL[url] = item
            persist(item)
            added += 1
        }
        if added > 0 { ToastCenter.shared.show(added == 1 ? "Download started" : "\(added) downloads queued", style: .success) }
        if skipped > 0 && added == 0 { ToastCenter.shared.show(skipped == 1 ? "Already downloaded or queued" : "\(skipped) already downloaded or queued") }
        schedule()
    }

    /// Applies the folder and filename templates. Tokens: {site} {id} {index} {type} {date}.
    /// Gallery pages get a folder per gallery and names that sort in reading order:
    /// site/123/123_001.jpg ({id} is 123 in the folder and 123_001 in the file name).
    static func relativePath(for post: Post, url: URL, index: Int, settings: AppSettings) -> String {
        let date: String = {
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date())
        }()
        let page = post.galleryPage
        let nameID = page.map { "\($0.gallery)_" + String(format: "%03d", $0.number) } ?? post.id
        func fill(_ t: String, id: String) -> String {
            t.replacingOccurrences(of: "{site}", with: post.siteID)
                .replacingOccurrences(of: "{id}", with: id)
                .replacingOccurrences(of: "{index}", with: String(index))
                .replacingOccurrences(of: "{type}", with: post.mediaType.rawValue)
                .replacingOccurrences(of: "{date}", with: date)
        }
        func sanitize(_ s: String) -> String {
            let bad = CharacterSet(charactersIn: "\\:*?\"<>|\n\r").union(.controlCharacters)
            return s.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespaces)
        }
        var ext = url.pathExtension.lowercased()
        if ext.isEmpty || ext.count > 5 {
            ext = post.mediaType == .video ? "mp4" : (post.mediaType == .gif ? "gif" : "jpg")
        }
        var folderTemplate = settings.folderTemplate
        if page != nil, !folderTemplate.contains("{id}") { folderTemplate += "/{id}" }
        // The default name's {index} would only repeat the page number.
        let nameTemplate = page != nil && settings.filenameTemplate == AppSettings.defaultFilenameTemplate ? "{id}" : settings.filenameTemplate
        let folder = fill(folderTemplate, id: page?.gallery ?? post.id).split(separator: "/").map { sanitize(String($0)) }.filter { !$0.isEmpty && $0 != ".." }.joined(separator: "/")
        let name = sanitize(fill(nameTemplate, id: nameID).replacingOccurrences(of: "/", with: "_")).nonEmpty ?? post.id
        var rel = folder.isEmpty ? "\(name).\(ext)" : "\(folder)/\(name).\(ext)"
        // Avoid overwriting an existing file.
        var n = 2
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(rel).path) {
            rel = folder.isEmpty ? "\(name)-\(n).\(ext)" : "\(folder)/\(name)-\(n).\(ext)"
            n += 1
        }
        return rel
    }

    // MARK: Scheduling

    func schedule() {
        guard session != nil else { return }
        let max = AppSettings.shared.maxDownloads
        var running = items.filter { $0.state == .downloading }.count
        for item in items where item.state == .queued {
            guard running < max else { break }
            start(item)
            running += 1
        }
    }

    private func start(_ item: DownloadItem) {
        if copyFromVideoCache(item) { return }
        let task: URLSessionDownloadTask
        if let rd = mo(item.id)?.resumeData, !rd.isEmpty {
            task = session.downloadTask(withResumeData: rd)
        } else {
            var req = URLRequest(url: item.remoteURL)
            let client = AdapterRegistry.shared.adapter(for: item.post.siteID)?.client ?? NetworkClient.forMedia(item.remoteURL)
            for (k, v) in client.mediaHeaders { req.setValue(v, forHTTPHeaderField: k) }
            task = session.downloadTask(with: req)
        }
        task.taskDescription = item.id
        tasks[item.id] = task
        update(item.id) { $0.state = .downloading; $0.error = nil }
        task.resume()
    }

    /// A video already watched all the way through is in the video cache: copy it (APFS
    /// clones it, so it's instant and uses no extra space) instead of downloading it again.
    private func copyFromVideoCache(_ item: DownloadItem) -> Bool {
        // Only videos go through the video cache (and this lookup waits on its queue).
        guard item.post.mediaType == .video, let dest = item.fileURL else { return false }
        // The original's cached copy only stands in when it's the same kind of file as the
        // quality being downloaded.
        let sameKind = item.remoteURL == item.post.mediaURL
            || item.remoteURL.pathExtension.lowercased() == item.post.mediaURL.pathExtension.lowercased()
        guard let cached = VideoByteCache.shared.completeFile(for: item.remoteURL)
                ?? (sameKind ? VideoByteCache.shared.completeFile(for: item.post.mediaURL) : nil) else { return false }
        do {
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.copyItem(at: cached, to: dest)
        } catch {
            return false
        }
        DebugLog.log("Downloads", "\(item.filename) copied from the video cache")
        DownloadPostProcess.run(dest, itemID: item.id)
        let size = Int64((try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        update(item.id) { $0.state = .completed; $0.progress = 1; $0.error = nil; if size > 0 { $0.bytesTotal = size } }
        if let m = mo(item.id) { m.resumeData = nil; CoreDataStack.shared.save() }
        DispatchQueue.main.async { [weak self] in self?.schedule() }
        return true
    }

    // MARK: Speed

    /// Smoothed bytes per second for each running download (not saved).
    private var speeds: [String: (bytes: Int64, at: Date, bps: Double)] = [:]

    private func trackSpeed(_ id: String, written: Int64) {
        let now = Date()
        guard let last = speeds[id] else { speeds[id] = (written, now, 0); return }
        let dt = now.timeIntervalSince(last.at)
        guard dt >= 0.5, written >= last.bytes else { return }
        let instant = Double(written - last.bytes) / dt
        // Moving average, so the number doesn't jump around with every packet.
        let bps = last.bps == 0 ? instant : last.bps * 0.7 + instant * 0.3
        speeds[id] = (written, now, bps)
    }

    /// "2.1 MB/s · 20 s left" for a running download, once there's enough to measure.
    func speedText(for item: DownloadItem) -> String? {
        guard item.state == .downloading, let s = speeds[item.id], s.bps > 1024 else { return nil }
        var text = ByteCountFormatter.string(fromByteCount: Int64(s.bps), countStyle: .file) + "/s"
        if item.bytesTotal > 0 {
            let left = Double(item.bytesTotal - s.bytes) / s.bps
            if left.isFinite, left >= 0 {
                let secs = Int(left.rounded())
                text += secs < 60 ? " · \(max(1, secs)) s left" : " · \(secs / 60) min \(secs % 60) s left"
            }
        }
        return text
    }

    // MARK: Controls

    func pause(_ id: String) {
        guard let task = tasks[id] else { return }
        update(id) { $0.state = .paused }
        task.cancel(byProducingResumeData: { [weak self] data in
            DispatchQueue.main.async {
                guard let self = self, let i = self.items.firstIndex(where: { $0.id == id }) else { return }
                self.tasks[id] = nil
                self.persist(self.items[i], resumeData: .some(data))
                self.schedule()
            }
        })
    }

    func resume(_ id: String) {
        update(id) { $0.state = .queued }
        schedule()
    }

    /// "Download anyway" for an item skipped by the size limit.
    func downloadAnyway(_ id: String) {
        sizeOverride.insert(id)
        retry(id)
    }

    var failedCount: Int { shown.filter { $0.state == .failed }.count }

    /// Writes the files to one ZIP in the temp folder and offers to save it in Files.
    func exportZIP(_ list: [DownloadItem]) {
        let entries = list.compactMap { i in i.fileURL.map { ZipWriter.Entry(name: i.filename, url: $0) } }
        guard !entries.isEmpty else { return }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmm"
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("MediaDeck-\(f.string(from: Date())).zip")
        ToastCenter.shared.show("Making ZIP of \(entries.count) files…")
        Task.detached(priority: .userInitiated) {
            do {
                try? FileManager.default.removeItem(at: dest)
                try ZipWriter.write(entries, to: dest)
                await MainActor.run { Presenter.exportToFiles([dest]) }
            } catch {
                ToastCenter.shared.error(error, prefix: "Couldn't make the ZIP")
            }
        }
    }

    // MARK: Reconnecting

    static let connectionErrors: Set<Int> = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                                             NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
                                             NSURLErrorDNSLookupFailed, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff]
    /// Downloads cut off by a lost connection (this session); they resume when it's back.
    static let connectionLostMessage = "Connection lost. It continues when you're back online."
    private var networkFailed = Set<String>()
    private var reconnectTries: [String: Int] = [:]
    /// The furthest a download had got when the connection last cut it off.
    private var failedAtBytes: [String: Int64] = [:]
    private var announcedWaiting = false

    private func resumeAfterReconnect() {
        guard NetworkStatus.shared.isOnline, !networkFailed.isEmpty else { return }
        let ids = networkFailed
        networkFailed = []
        announcedWaiting = false
        var n = 0
        for id in ids where items.first(where: { $0.id == id })?.state == .failed {
            // Keeps the resume data, so it carries on instead of starting over.
            update(id) { $0.state = .queued; $0.error = nil }
            n += 1
        }
        guard n > 0 else { return }
        DebugLog.log("Downloads", "Back online: resuming \(n) download\(n == 1 ? "" : "s")")
        schedule()
    }

    func retry(_ id: String) {
        reconnectTries[id] = nil
        failedAtBytes[id] = nil
        networkFailed.remove(id)
        // Cut off by a lost connection: carry on from where it stopped.
        if items.first(where: { $0.id == id })?.error == Self.connectionLostMessage {
            update(id) { $0.state = .queued; $0.error = nil }
            schedule()
            return
        }
        update(id) { $0.state = .queued; $0.error = nil; $0.progress = 0 }
        if let m = mo(id) { m.resumeData = nil; CoreDataStack.shared.save() }
        schedule()
    }

    func cancel(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        remove([id])
        schedule()
    }

    func pauseAll() { items.filter { $0.state == .downloading }.forEach { pause($0.id) } }
    func resumeAll() { items.filter { $0.state == .paused }.forEach { resume($0.id) } }
    func retryFailed() { items.filter { $0.state == .failed }.forEach { retry($0.id) } }
    func clearFinishedFromQueue() { remove(items.filter { $0.state == .failed }.map { $0.id }) }

    /// Deletes records and their files.
    func remove(_ ids: [String]) {
        for id in ids {
            reconnectTries[id] = nil; failedAtBytes[id] = nil; networkFailed.remove(id)
            tasks[id]?.cancel(); tasks[id] = nil
            if let item = items.first(where: { $0.id == id }), item.state == .completed, let f = item.fileURL {
                try? FileManager.default.removeItem(at: f)
                // The gallery's own folder goes with its last page (rmdir only removes empty ones).
                let folder = f.deletingLastPathComponent()
                if let p = item.post.galleryPage, folder.lastPathComponent == p.gallery { _ = rmdir(folder.path) }
            }
            if let m = mo(id) { ctx.delete(m) }
        }
        let gone = Set(ids)
        items.removeAll { gone.contains($0.id) }
        CoreDataStack.shared.save()
    }

    func removeAll() {
        // Decoy mode: looks done, touches nothing.
        guard !LockManager.shared.decoyActive else { return }
        remove(items.map { $0.id })
        try? FileManager.default.removeItem(at: Self.root)
    }

    // MARK: Export

    @MainActor
    func exportToPhotos(_ list: [DownloadItem]) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            ToastCenter.shared.show("MediaDeck isn't allowed to add to Photos. Enable it in the iOS Settings app › MediaDeck › Photos.", style: .error)
            return
        }
        let exportable = list.filter { item in
            guard let ext = item.fileURL?.pathExtension.lowercased() else { return false }
            return ext != "webm"
        }
        let skipped = list.count - exportable.count
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for item in exportable {
                    guard let f = item.fileURL else { continue }
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: item.post.mediaType == .video ? .video : .photo, fileURL: f, options: nil)
                }
            }
            var msg = "Saved \(exportable.count) to Photos"
            if skipped > 0 { msg += " (\(skipped) WebM skipped — Photos can't store WebM; use Export to Files)" }
            ToastCenter.shared.show(msg, style: exportable.isEmpty ? .error : .success)
        } catch {
            ToastCenter.shared.error(error, prefix: "Photos export failed")
        }
    }

    func exportToFiles(_ list: [DownloadItem]) {
        Presenter.exportToFiles(list.compactMap { $0.fileURL })
    }
}

// MARK: - URLSessionDownloadDelegate (called on the main queue)

extension DownloadManager: URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        // Size limit: decided as soon as the server says how big the file is.
        let limitMB = AppSettings.shared.maxDownloadMB
        if limitMB > 0, totalBytesExpectedToWrite > Int64(limitMB * 1_048_576), !sizeOverride.contains(id) {
            let size = ByteCountFormatter.string(fromByteCount: totalBytesExpectedToWrite, countStyle: .file)
            update(id) { $0.state = .failed; $0.error = "Skipped: \(size) is over your \(limitMB < 1 ? String(format: "%.1f", limitMB) : String(Int(limitMB))) MB limit" }
            downloadTask.cancel()
            tasks[id] = nil
            schedule()
            return
        }
        trackSpeed(id, written: totalBytesWritten)
        // Past the point where it was last cut off (by 1 MB): real progress, so the limit
        // counts only failures in a row. A connection that always drops at the same spot,
        // or a download that restarts from zero each time, still runs out of tries.
        if reconnectTries[id] != nil, totalBytesWritten > (failedAtBytes[id] ?? 0) + 1_048_576 {
            reconnectTries[id] = nil
        }
        let p = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        // Throttle UI updates to whole percents.
        if abs(p - (lastProgressPublish[id] ?? -1)) < 0.01 && p < 1 { return }
        lastProgressPublish[id] = p
        update(id, persist: false) { $0.progress = p; $0.bytesTotal = totalBytesExpectedToWrite }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription, let item = items.first(where: { $0.id == id }) else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            update(id) { $0.state = .failed; $0.error = "Server answered \(http.statusCode)" }
            return
        }
        // An empty file or a web page instead of the media: fail with a clear reason.
        let size = (try? location.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size == 0 {
            update(id) { $0.state = .failed; $0.error = "File not found on server (it sent an empty file)." }
            return
        }
        if let type = (downloadTask.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           type.contains("text/html") {
            update(id) { $0.state = .failed; $0.error = "Site blocked request or requires login. (It sent a web page instead of the file.)" }
            return
        }
        // Must move the file before this method returns.
        guard let dest = item.fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            do {
                try FileManager.default.moveItem(at: location, to: dest)
            } catch {
                try FileManager.default.copyItem(at: location, to: dest)
            }
            // Optional clean-up and tagging (Settings › Downloads).
            DownloadPostProcess.run(dest, itemID: id)
            reconnectTries[id] = nil; failedAtBytes[id] = nil
            update(id) { $0.state = .completed; $0.progress = 1; $0.error = nil }
            if let m = mo(id) { m.resumeData = nil; CoreDataStack.shared.save() }
        } catch {
            if session === self.session, usingBackground, Self.isPermissionError(error) {
                fallBackToForeground()
                return
            }
            update(id) { $0.state = .failed; $0.error = "Couldn't save file: \(error.localizedDescription)" }
        }
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == NSCocoaErrorDomain && [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(e.code)
    }

    /// Background transfers finish into a file this app may not read on some sideload setups.
    /// Remember that, switch to a regular session, and restart everything in flight.
    private func fallBackToForeground() {
        UserDefaults.standard.set(true, forKey: Self.backgroundUnsupportedKey)
        let old = session!
        makeSession(background: false)
        tasks.removeAll()
        for i in items.indices where items[i].state == .downloading || items[i].state == .failed {
            items[i].state = .queued
            items[i].progress = 0
            items[i].error = nil
            if let m = mo(items[i].id) { m.resumeData = nil }
            persist(items[i])
        }
        old.invalidateAndCancel()
        ToastCenter.shared.show("Background downloads aren't available on this device — switched to regular downloads.")
        schedule()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard session === self.session, let id = task.taskDescription else { return }
        tasks[id] = nil
        lastProgressPublish[id] = nil
        let writtenSoFar = speeds[id]?.bytes ?? 0
        speeds[id] = nil
        defer { schedule() }
        guard let error = error as NSError? else { return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        if item.state == .paused || item.state == .completed { return }
        if error.code == NSURLErrorCancelled && item.state != .downloading { return }
        let rd = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        // The connection dropped: wait for it to come back and carry on from where it was,
        // with one message for the whole queue instead of one error per download.
        // At most three automatic tries each, so a dead server doesn't loop forever.
        if error.domain == NSURLErrorDomain, Self.connectionErrors.contains(error.code), (reconnectTries[id] ?? 0) < 3 {
            reconnectTries[id, default: 0] += 1
            failedAtBytes[id] = max(failedAtBytes[id] ?? 0, writtenSoFar)
            networkFailed.insert(id)
            update(id) { $0.state = .failed; $0.error = Self.connectionLostMessage }
            // Fresh resume data, or none: never an older copy whose temporary file is gone.
            if let i = items.firstIndex(where: { $0.id == id }) { persist(items[i], resumeData: .some(rd)) }
            if !announcedWaiting {
                announcedWaiting = true
                ToastCenter.shared.show("Connection lost. Downloads continue when you're back online.")
            }
            // Online again already (a blip): try straight away.
            if NetworkStatus.shared.isOnline { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.resumeAfterReconnect() } }
            return
        }
        update(id) { $0.state = .failed; $0.error = error.localizedDescription }
        if let rd = rd, let i = items.firstIndex(where: { $0.id == id }) { persist(items[i], resumeData: .some(rd)) }
        ToastCenter.shared.show("Download failed: \(error.localizedDescription)", style: .error)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.backgroundCompletionHandler?()
            self.backgroundCompletionHandler = nil
        }
    }
}

// MARK: - Local files: import and rename

extension DownloadManager {
    /// Adds a file that came from elsewhere (Wi-Fi transfer) to the Library as a finished item.
    @discardableResult
    func importLocalFile(_ source: URL, name: String) throws -> DownloadItem {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: "_").nonEmpty ?? "file"
        var rel = "Imported/\(safe)"
        var n = 2
        while FileManager.default.fileExists(atPath: Self.root.appendingPathComponent(rel).path) {
            rel = "Imported/\((safe as NSString).deletingPathExtension)-\(n).\((safe as NSString).pathExtension)"; n += 1
        }
        let dest = Self.root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: source, to: dest)
        let ext = dest.pathExtension.lowercased()
        let type: MediaType = ["mp4", "mov", "m4v", "webm"].contains(ext) ? .video : (ext == "gif" ? .gif : .image)
        let id = UUID().uuidString
        let post = Post(id: (safe as NSString).deletingPathExtension, siteID: "imported", thumbnailURL: dest, mediaURL: dest,
                        mediaType: type, tags: ["imported"], sourceURL: nil, metadata: [:])
        let item = DownloadItem(id: id, post: post, state: .completed, progress: 1,
                                bytesTotal: Int64((try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0),
                                relativePath: rel, error: nil, createdAt: Date(), remoteURL: dest)
        items.append(item)
        persist(item)
        DownloadPostProcess.run(dest, itemID: id)
        return item
    }

    /// Renames finished downloads from a template: {id} {site} {index} {type} {date} {ext}
    /// {name} (the current name). Files stay in their folder. Returns how many were renamed.
    @discardableResult
    func rename(_ ids: [String], template: String) -> Int {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let date = f.string(from: Date())
        var done = 0
        for (i, id) in ids.enumerated() {
            guard let item = items.first(where: { $0.id == id }), let old = item.fileURL, let rel = item.relativePath else { continue }
            let ext = old.pathExtension
            var name = template
                .replacingOccurrences(of: "{id}", with: item.post.id)
                .replacingOccurrences(of: "{site}", with: item.post.siteID)
                .replacingOccurrences(of: "{index}", with: String(format: "%03d", i + 1))
                .replacingOccurrences(of: "{type}", with: item.post.mediaType.rawValue)
                .replacingOccurrences(of: "{date}", with: date)
                .replacingOccurrences(of: "{name}", with: old.deletingPathExtension().lastPathComponent)
                .replacingOccurrences(of: "{ext}", with: ext)
            name = name.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|\n")).joined(separator: "_")
                .trimmingCharacters(in: .whitespaces)
            if (name as NSString).pathExtension.isEmpty, !ext.isEmpty { name += ".\(ext)" }
            guard !name.isEmpty, name != old.lastPathComponent else { continue }
            let folder = (rel as NSString).deletingLastPathComponent
            var newRel = folder.isEmpty ? name : "\(folder)/\(name)"
            var n = 2
            while FileManager.default.fileExists(atPath: Self.root.appendingPathComponent(newRel).path) {
                let base = (name as NSString).deletingPathExtension, e = (name as NSString).pathExtension
                newRel = (folder.isEmpty ? "" : "\(folder)/") + "\(base)-\(n)" + (e.isEmpty ? "" : ".\(e)"); n += 1
            }
            do {
                try FileManager.default.moveItem(at: old, to: Self.root.appendingPathComponent(newRel))
                update(id) { $0.relativePath = newRel }
                done += 1
            } catch {
                DebugLog.log("Rename", "\(old.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return done
    }
}

/// Keys of posts that are in the Library, for the small badge on grid thumbnails. Its own
/// object, so the grids redraw only when this set changes, not on every download tick.
final class DownloadedPosts: ObservableObject {
    static let shared = DownloadedPosts()
    @Published private(set) var keys: Set<String> = []
    /// Changes only when the Library's items (or the queue's size) change, so the Library
    /// screen doesn't redraw for every percent of every running download.
    @Published private(set) var librarySignature = 0
    @Published private(set) var queueCount = 0
    func update(_ new: Set<String>, librarySignature sig: Int, queueCount q: Int) {
        if new != keys { keys = new }
        if sig != librarySignature { librarySignature = sig }
        if q != queueCount { queueCount = q }
    }
    func contains(_ key: String) -> Bool { !LockManager.shared.decoyActive && keys.contains(key) }
}
