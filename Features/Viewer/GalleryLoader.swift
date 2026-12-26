import SwiftUI

/// Loads the pages of galleries whose search results only have a cover (adapters with
/// galleryInPost). Everything that needs a gallery's pages goes through here, so opening,
/// reading, saving and downloading one share a single request.
@MainActor
final class GalleryLoader {
    static let shared = GalleryLoader()
    private var loaded: [String: Post] = [:]

    func needsPages(_ post: Post) -> Bool {
        AdapterRegistry.shared.adapter(for: post.siteID)?.needsPages(post) ?? false
    }

    /// The post with its pages (and full tags); unchanged when nothing is missing.
    func complete(_ post: Post) async throws -> Post {
        guard let adapter = AdapterRegistry.shared.adapter(for: post.siteID), adapter.needsPages(post) else { return post }
        // The adapter's settings are part of the key, so fixing them loads the pages again.
        let key = "\(post.key)|\(adapter.config.hashValue)"
        if let known = loaded[key] { return known }
        let full = post.completed(with: try await adapter.fetchPost(id: post.id))
        if loaded.count >= 100 { loaded.removeAll() }
        loaded[key] = full
        return full
    }
}

/// A gallery in the viewer while its pages are on their way: the cover and a spinner, or
/// what went wrong with a Retry button.
struct GalleryLoadingPage: View {
    let post: Post
    let error: String?
    var onRetry: () -> Void
    var onTap: () -> Void

    var body: some View {
        ZStack {
            CachedAsyncImage(url: post.thumbnailURL, maxPixel: 600, contentMode: .scaleAspectFit,
                             client: AdapterRegistry.shared.adapter(for: post.siteID)?.client)
                .opacity(0.5)
            VStack(spacing: 10) {
                if let e = error {
                    Text(e).font(.footnote).multilineTextAlignment(.center)
                    Button("Retry", action: onRetry).buttonStyle(.borderedProminent)
                } else {
                    ProgressView().tint(.white)
                    Text(post.pageTotal > 1 ? "Loading \(post.pageTotal) pages…" : "Loading pages…").font(.footnote)
                }
            }
            .foregroundColor(.white)
            .padding()
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.7)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .accessibilityIdentifier("galleryLoading")
    }
}
