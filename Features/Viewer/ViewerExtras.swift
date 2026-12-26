import SwiftUI
import CoreImage
import UIKit
import MediaPlayer
import AVFoundation

/// Sets the system volume. iOS only allows this through MPVolumeView's slider, so a tiny
/// off-screen MPVolumeView is kept in the key window.
final class SystemVolume {
    static let shared = SystemVolume()
    private let view = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 10, height: 10))

    private var releaseWork: DispatchWorkItem?

    var current: Float { AVAudioSession.sharedInstance().outputVolume }

    /// Takes hold of the volume for a drag (the hidden slider only works while in a window;
    /// while it is there, the hardware buttons don't show the system volume overlay).
    func begin() {
        releaseWork?.cancel()
        guard view.superview == nil else { return }
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }.first { $0.isKeyWindow }
        window?.addSubview(view)
    }

    func set(_ value: Float) {
        begin()
        guard let slider = view.subviews.compactMap({ $0 as? UISlider }).first else { return }
        slider.value = min(1, max(0, value))
        slider.sendActions(for: .valueChanged)
    }

    /// Lets go after the drag, so the physical buttons behave normally again.
    func end() {
        releaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.view.removeFromSuperview() }
        releaseWork = work
        // A moment for the last value to reach the system.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}

/// What a vertical drag in the viewer is doing, decided from where it started.
enum ViewerDragMode { case none, dismiss, brightness, volume, other }

/// Edge-swipe level indicator (brightness / volume).
struct LevelHUD: View {
    let icon: String
    let level: Double
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.title2)
            ProgressView(value: level).frame(width: 110).tint(.white)
            Text("\(Int(level * 100))%").font(.caption.monospacedDigit())
        }
        .foregroundColor(.white)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.65)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("levelHUD")
    }
}

/// Posts stacked top to bottom for comic/webtoon-style reading. Videos show as a still with
/// a play badge; tapping one opens it in the normal paged viewer.
struct VerticalReader: View {
    let posts: [Post]
    let startIndex: Int
    @Binding var index: Int
    var onOpenPaged: (Int) -> Void
    var onTap: () -> Void

    /// Every row: galleries are expanded into their pages; `post` is the index in `posts`,
    /// `start` marks a post's first row (it stays the same when a gallery's pages arrive).
    private var rows: [(id: Int, post: Int, start: Bool, item: Post)] {
        var out: [(Int, Int, Bool, Post)] = []
        for (i, p) in posts.enumerated() {
            if p.isGallery {
                for n in 0..<(p.pages?.count ?? 0) { out.append((out.count, i, n == 0, p.page(n))) }
            } else {
                out.append((out.count, i, true, p))
            }
        }
        return out
    }

    var body: some View {
        let rows = self.rows
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(rows, id: \.id) { row in
                        VerticalItem(post: row.item)
                            .id(row.start ? "post-\(row.post)" : "post-\(row.post)-\(row.item.id)")
                            .background(GeometryReader { g in
                                Color.clear.preference(key: RowTops.self, value: [row.id: g.frame(in: .named("vertical")).minY])
                            })
                            .onTapGesture {
                                if row.item.mediaType == .video { onOpenPaged(row.post) } else { onTap() }
                            }
                    }
                }
            }
            .coordinateSpace(name: "vertical")
            // The counter follows the row at the top third of the screen, not rows that are
            // merely preloaded below it.
            .onPreferenceChange(RowTops.self) { tops in
                let line = UIScreen.main.bounds.height / 3
                if let row = tops.filter({ $0.value <= line }).max(by: { $0.value < $1.value })?.key,
                   rows.indices.contains(row), rows[row].post != index {
                    index = rows[row].post
                }
            }
            .onAppear {
                guard posts.indices.contains(startIndex) else { return }
                let target = "post-\(startIndex)"
                proxy.scrollTo(target, anchor: .top)
                // Rows above change height as their pictures load (tall strips especially),
                // which pushes the start post down; settle on it again shortly after.
                for delay in [0.4, 1.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { proxy.scrollTo(target, anchor: .top) }
                }
            }
        }
        .accessibilityIdentifier("verticalReader")
    }
}

/// Each row's top edge in the reader, keyed by post index.
struct RowTops: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

struct VerticalItem: View {
    let post: Post
    /// Show only the left (0) or right (1) half of the picture (split double pages).
    var half: Int? = nil
    /// Reports the picture's width ÷ height once it's loaded.
    var onRatio: ((CGFloat) -> Void)? = nil
    @StateObject private var model = ImageLoadModel()
    @State private var halfImage: UIImage?

    var body: some View {
        Group {
            if post.mediaType == .video {
                ZStack {
                    CachedAsyncImage(url: post.thumbnailURL, maxPixel: 900, contentMode: .scaleAspectFit)
                        .aspectRatio(post.pixelSize.map { $0.width / $0.height } ?? 4 / 3, contentMode: .fit)
                    Image(systemName: "play.circle.fill").font(.system(size: 54)).foregroundColor(.white.opacity(0.85))
                }
            } else if let img = half == nil ? model.image : halfImage {
                AnimatedImageView(image: img, contentMode: .scaleAspectFit)
                    .aspectRatio(img.size.width / max(img.size.height, 1), contentMode: .fit)
            } else {
                Color.gray.opacity(0.15)
                    .aspectRatio(post.pixelSize.map { $0.width / $0.height } ?? 1, contentMode: .fit)
                    .overlay(ProgressView().tint(.white))
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(post.mediaType.label) \(post.id)\(half.map { $0 == 0 ? ", left half" : ", right half" } ?? "")")
        .task(id: "\(post.mediaURL.absoluteString)|\(half.map(String.init) ?? "-")") {
            guard post.mediaType != .video else { return }
            // Downsampled to screen width: a full-resolution long strip could exhaust memory.
            // A split page is loaded at double width so each half stays sharp.
            await model.load(post.mediaURL, maxPixel: half == nil ? 1600 : 3200, animate: half == nil,
                             client: AdapterRegistry.shared.adapter(for: post.siteID)?.client, onLoad: nil)
            if let img = model.image {
                onRatio?(img.size.width / max(img.size.height, 1))
                if let h = half { halfImage = Self.half(img, h) }
            }
        }
        .onDisappear { model.release(); halfImage = nil }
    }

    /// One vertical half of a picture, cut with Core Image.
    static func half(_ img: UIImage, _ side: Int) -> UIImage? {
        guard let cg = img.cgImage else { return nil }
        let ci = CIImage(cgImage: cg)
        let w = ci.extent.width / 2
        let rect = CGRect(x: ci.extent.minX + (side == 0 ? 0 : w), y: ci.extent.minY, width: w, height: ci.extent.height)
        guard let out = CIContext().createCGImage(ci.cropped(to: rect), from: rect) else { return nil }
        return UIImage(cgImage: out)
    }
}

/// A multi-page post in the paged viewer: its pages stacked top to bottom, with a
/// "3 / 24" counter. Tall strips are decoded at screen width (see ImagePipeline). Wide
/// pages (double-page scans) can be split into two halves, and the place you stopped is
/// remembered.
struct GalleryPage: View {
    let post: Post
    let isActive: Bool
    /// The reader's own buttons come and go with the viewer's controls.
    var showControls: Bool = true
    var onTap: () -> Void
    var onFinished: () -> Void = {}
    @State private var current = 0
    @State private var ratios: [Int: CGFloat] = [:]
    @State private var offerResume: Int?
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var splits = SplitPages.shared

    struct Row: Hashable {
        let page: Int
        let half: Int?
        var id: String { "p\(page)-\(half.map(String.init) ?? "x")" }
    }

    var rows: [Row] {
        let pages = post.pages ?? []
        return pages.indices.flatMap { i -> [Row] in
            guard splits.isSplit(pages[i]) else { return [Row(page: i, half: nil)] }
            // Right-to-left books read the right half first.
            return settings.readingRTL ? [Row(page: i, half: 1), Row(page: i, half: 0)] : [Row(page: i, half: 0), Row(page: i, half: 1)]
        }
    }

    /// The split/join button sits on whole wide pages, and on the first half of a split one.
    func showsSplitButton(_ row: Row, firstRowOfPage: Bool) -> Bool {
        guard isActive, showControls, firstRowOfPage else { return false }
        return row.half != nil || (ratios[row.page] ?? 0) > 1.2
    }

    /// Takes the row itself: scrollTo with an optional id (rows.last?.id) matches no row and
    /// silently does nothing. Repeated once, because pages change height as they load.
    private func jump(to row: Row?, _ proxy: ScrollViewProxy) {
        guard let id = row?.id else { return }
        withAnimation { proxy.scrollTo(id, anchor: .top) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { proxy.scrollTo(id, anchor: .top) }
    }

    private func barIcon(_ name: String) -> some View {
        Image(systemName: name).frame(width: 40, height: 36).contentShape(Rectangle())
    }

    var body: some View {
        let pages = post.pages ?? []
        let rows = self.rows
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(rows.enumerated()), id: \.element) { n, row in
                        VerticalItem(post: post.page(row.page), half: row.half, onRatio: { r in
                            if row.half == nil { ratios[row.page] = r }
                        })
                        .id(row.id)
                        .overlay(alignment: .topTrailing) {
                            if showsSplitButton(row, firstRowOfPage: n == 0 || rows[n - 1].page != row.page) {
                                Button { splits.toggle(pages[row.page]); Haptics.tap() } label: {
                                    Label(row.half == nil ? "Split Spread" : "Join Pages",
                                          systemImage: row.half == nil ? "rectangle.split.2x1" : "rectangle")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 8).padding(.vertical, 5)
                                        .background(Capsule().fill(Color.black.opacity(0.6)))
                                        .foregroundColor(.white)
                                }
                                .padding(8)
                                .accessibilityIdentifier("splitSpread-\(row.page)")
                            }
                        }
                        .background(GeometryReader { g in
                            Color.clear.preference(key: RowTops.self, value: [row.page: g.frame(in: .named("gallery")).minY])
                        })
                    }
                    Text("End of gallery · \(pages.count) pages")
                        .font(.footnote).foregroundColor(.white.opacity(0.7))
                        .padding(.vertical, 40)
                        .onAppear {
                            ReadingProgress.shared.save(post.key, page: 0, total: pages.count)   // finished
                            if isActive && settings.autoAdvance { onFinished() }
                        }
                }
            }
            .coordinateSpace(name: "gallery")
            .onPreferenceChange(RowTops.self) { tops in
                let line = UIScreen.main.bounds.height / 3
                if let c = tops.filter({ $0.value <= line }).max(by: { $0.value < $1.value })?.key, c != current {
                    current = c
                    if c > 0 { offerResume = nil }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onTap() }
            .overlay(alignment: .top) {
                if isActive, showControls, let page = offerResume {
                    Button {
                        jump(to: rows.first { $0.page == page }, proxy)
                        offerResume = nil
                    } label: {
                        Label("Continue Reading · page \(page + 1) of \(pages.count)", systemImage: "book")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Capsule().fill(Color.accentColor))
                            .foregroundColor(.white)
                    }
                    .padding(.top, 110)
                    .accessibilityIdentifier("continueReading")
                }
            }
            .overlay(alignment: .bottom) {
                if isActive && showControls {
                    HStack(spacing: 4) {
                        Button { jump(to: rows.first, proxy) } label: { barIcon("arrow.up.to.line") }
                            .accessibilityLabel("First page")
                        Text("\(current + 1) / \(pages.count)")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .accessibilityIdentifier("galleryCounter")
                            .accessibilityLabel("Page \(current + 1) of \(pages.count)")
                        Button { jump(to: rows.last, proxy) } label: { barIcon("arrow.down.to.line") }
                            .accessibilityLabel("Last page")
                        Button { Task { await CBZExporter.export(post) } } label: { barIcon("archivebox") }
                            .accessibilityLabel("Save as CBZ")
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .background(Capsule().fill(Color.black.opacity(0.6)))
                    // A near miss stays here instead of toggling the controls.
                    .contentShape(Capsule())
                    .onTapGesture {}
                    .padding(.bottom, 88)
                    .transition(.opacity)
                }
            }
            .onAppear {
                if let m = ReadingProgress.shared.mark(post.key), m.page > 0, m.page < pages.count { offerResume = m.page }
            }
            .onDisappear {
                // Remember where reading stopped (cleared again at the end of the gallery).
                if current > 0 { ReadingProgress.shared.save(post.key, page: current, total: pages.count) }
            }
        }
        .accessibilityIdentifier("galleryReader")
    }
}

/// Copies a post's picture (GIFs keep their animation) to the clipboard.
enum ImageClipboard {
    static func copy(_ post: Post) async {
        guard post.mediaType != .video else {
            ToastCenter.shared.show("Videos can't be copied as an image. Use Copy URL or Share.", style: .error)
            return
        }
        do {
            let client = AdapterRegistry.shared.adapter(for: post.siteID)?.client
            let data = try await ImagePipeline.shared.data(for: post.mediaURL, client: client)
            await MainActor.run {
                if ImagePipeline.isGIF(data) {
                    UIPasteboard.general.setData(data, forPasteboardType: "com.compuserve.gif")
                } else if let img = UIImage(data: data) {
                    UIPasteboard.general.image = img
                } else {
                    ToastCenter.shared.show("That file isn't an image that can be copied.", style: .error)
                    return
                }
                ToastCenter.shared.show("Image copied", style: .success)
            }
        } catch {
            ToastCenter.shared.error(error, prefix: "Couldn't copy image")
        }
    }
}

/// Long-press peek: a bigger preview above the context menu (iOS 16+; plain menu before).
struct PeekContextMenu<Menu: View>: ViewModifier {
    let post: Post
    @ViewBuilder var menu: () -> Menu

    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content.contextMenu(menuItems: menu) {
                PeekPreview(post: post)
                    .frame(width: 320, height: 320 / max(0.4, min(2.5, post.pixelSize.map { $0.width / $0.height } ?? 1)))
                    .background(Color.black)
            }
        } else {
            content.contextMenu(menuItems: menu)
        }
    }
}

/// The big picture shown when a thumbnail is held. Videos show their thumbnail (a site's
/// "sample" of a video is often the video itself, which can't be shown as a picture) and, for
/// MP4s on Wi-Fi without Battery Saver, play a muted loop on top of it.
struct PeekPreview: View {
    let post: Post
    static let videoExts: Set<String> = ["mp4", "m4v", "mov", "webm", "mkv", "m3u8"]
    static let previewableVideo: Set<String> = ["mp4", "m4v", "mov"]

    var stillURL: URL {
        if let s = post.sampleURL, !Self.videoExts.contains(s.pathExtension.lowercased()) { return s }
        return post.mediaType == .video ? post.thumbnailURL : (post.sampleURL ?? post.thumbnailURL)
    }

    var videoURL: URL? {
        let s = AppSettings.shared
        guard post.mediaType == .video, !s.savingPower, !s.mediaWaitsForWiFi, !NetworkStatus.shared.onMeteredData else { return nil }
        // The lighter file first, when it's a video AVPlayer can play.
        return [post.sampleURL, post.mediaURL].compactMap { $0 }
            .first { Self.previewableVideo.contains($0.pathExtension.lowercased()) }
    }

    var body: some View {
        ZStack {
            CachedAsyncImage(url: stillURL, maxPixel: 900, contentMode: .scaleAspectFit)
            if let v = videoURL { LoopingVideoPreview(url: v) }
        }
    }
}

/// A muted, looping AVPlayer for previews; stops when the preview closes.
struct LoopingVideoPreview: UIViewRepresentable {
    let url: URL

    final class Coordinator {
        let player = AVQueuePlayer()
        var looper: AVPlayerLooper?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerLayerView.LayerView {
        let c = context.coordinator
        c.player.isMuted = true
        let item = AVPlayerItem(asset: AVURLAsset.withSiteHeaders(url))
        c.looper = AVPlayerLooper(player: c.player, templateItem: item)
        let v = PlayerLayerView.LayerView()
        v.backgroundColor = .clear
        v.playerLayer.player = c.player
        v.playerLayer.videoGravity = .resizeAspect
        c.player.play()
        return v
    }

    func updateUIView(_ v: PlayerLayerView.LayerView, context: Context) {}

    static func dismantleUIView(_ v: PlayerLayerView.LayerView, coordinator: Coordinator) {
        coordinator.player.pause()
        coordinator.looper?.disableLooping()
        coordinator.player.removeAllItems()
        v.playerLayer.player = nil
    }
}
