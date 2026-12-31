// RemoteImage.swift — one render-thumbnail URL builder + one cached image view,
// consolidating four byte-identical (and identically BROKEN) copies that had
// drifted across VehicleDetailView / ExploreView / AnalyzedPhotosView / ProfileTab.
//
// THE BUG these replace (prod-verified 2026-06-14): every copy built
//     <supabaseURL>/render/image/public/vehicle-photos/<path>
// but the Supabase render service lives at
//     <supabaseURL>/storage/v1/render/image/public/...
// so every thumbnail 404'd (37-byte body) and the UI fell back to a placeholder
// or — worse — a full-res original. Measured for one K5 frame: broken thumb =
// HTTP 404; correct render thumb (width 200) = 7.7 KB; the raw original the hero
// was loading = 2.9 MB (≈380× the bytes, decoded on the main thread, uncached).
// That broken path + the absence of any cache WAS the reported sluggishness.
//
// Mirrors nuke_frontend/src/lib/imageOptimizer.ts: rewrite the public-object URL
// to the render path, append width/quality, and force resize=contain (the default
// `cover` crops portrait iPhone photos — standing rule).

import SwiftUI
import UIKit
import ImageIO

/// The Guide crop, the page in the issue and the printed credits use the
/// same original JPEG. Only these exact public page URLs have offline copies.
enum BundledPages {
    static let resources: [URL:String] = {
        guard let folio = GuideFolio.bundled else { return [:] }
        var files: [URL:String] = [:]
        for pair in folio.rotation {
            for frame in [pair.day,pair.evening] {
                guard let shot = folio.resolve(frame) else { continue }
                for page in [shot.page,shot.story.credits] {
                    files[MagazineService.pageURL(slug:shot.story.slug,page:page)] =
                        GuideFolio.resource(slug:shot.story.slug,page:page)
                }
            }
        }
        return files
    }()
}

/// What came of asking for a picture. Only a server that answers can say it is gone; without a signal nobody knows.
enum Fetched<Value: Sendable>: Sendable {
    case found(Value), gone, missed
}

/// A turn can request the same page for the reader, prefetch and subject
/// selection. Share a single load, including when the storage service is slow.
/// It stops when nobody waits for it any more, so rows scrolled past don't hold the line.
private actor PageDownloads {
    private struct Load {
        let task: Task<Fetched<Data>, Never>
        var waiting = 1
    }
    private var active = [URL: Load]()

    func bytes(_ url: URL, session: URLSession) async -> Fetched<Data> {
        let task: Task<Fetched<Data>, Never>
        if let load = active[url] {
            active[url]?.waiting += 1
            task = load.task
        } else {
            task = fetch(url, session)
            active[url] = Load(task: task)
        }
        return await withTaskCancellationHandler {
            let result = await task.value
            if active[url]?.task == task { active[url] = nil }
            return result
        } onCancel: { Task { await self.leave(url, task) } }
    }

    private func leave(_ url: URL, _ task: Task<Fetched<Data>, Never>) {
        guard let load = active[url], load.task == task else { return }
        if load.waiting > 1 { active[url]?.waiting -= 1 } else { active[url] = nil; task.cancel() }
    }

    private func fetch(_ url: URL, _ session: URLSession) -> Task<Fetched<Data>, Never> {
        Task {
            if let name = BundledPages.resources[url],
               let file = Bundle.main.url(forResource:name,withExtension:nil),
               let data = try? Data(contentsOf:file,options:.mappedIfSafe) { return .found(data) }
            let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
            guard let (data, response) = try? await session.data(for: request) else { return .missed }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200, let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 {
                return .found(data)
            }
            session.configuration.urlCache?.removeCachedResponse(for: request)
            // A busy server is asked again later. An answer that is no picture won't become one.
            return status == 200 || (400..<500).contains(status) && ![408, 425, 429].contains(status) ? .gone : .missed
        }
    }
}

enum NukeImage {
    /// Render-endpoint thumbnail URL for a stored image, sized for its frame.
    /// - A Supabase public-object URL (any bucket) is rewritten to the render
    ///   endpoint and sized.
    /// - A non-Supabase CDN url (BaT/Cars&Bids/Craigslist) passes through
    ///   untouched — the render service can't transcode those.
    /// Returns nil only for empty input.
    static func thumb(_ raw: String?, width: Int, quality: Int = 85) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        // Canonical case: .../storage/v1/object/public/<bucket>/<path>
        if let r = raw.range(of: "/storage/v1/object/public/") {
            let base = raw[..<r.lowerBound]
            let path = raw[r.upperBound...]
            return URL(string: "\(base)/storage/v1/render/image/public/\(path)?width=\(width)&quality=\(quality)&resize=contain")
        }
        // Bucket-relative fallback (".../vehicle-photos/<path>" with no object prefix).
        if let r = raw.range(of: "/vehicle-photos/") {
            let path = raw[r.upperBound...]
            return URL(string: "\(Config.supabaseURL.absoluteString)/storage/v1/render/image/public/vehicle-photos/\(path)?width=\(width)&quality=\(quality)&resize=contain")
        }
        return URL(string: raw)   // external CDN: use as-is (render can't transcode it)
    }
}

/// How large a picture is decoded is written after the "#", so each size is kept apart and the file is fetched once.
extension URL {
    func longest(_ pixels: Int) -> URL { URL(string: unsized.absoluteString + "#px=\(max(1, pixels))") ?? self }
    /// For a view so many points wide, with room for an upright picture that fills it.
    func shown(_ width: CGFloat) -> URL { longest(Int(width * 4.5)) }
    fileprivate var longest: Int? { fragment.flatMap { $0.hasPrefix("px=") ? Int($0.dropFirst(3)) : nil } }
    fileprivate var unsized: URL {
        guard longest != nil, var parts = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        parts.fragment = nil
        return parts.url ?? self
    }
}

/// Decoded-bitmap + HTTP cache shared by every CachedAsyncImage. Plain SwiftUI
/// AsyncImage keeps no persistent cache and re-decodes on every re-appear; in a
/// scrolling grid that means re-download + re-decode per cell on every pass.
/// Two layers fix it: a generously sized URLCache (the HTTP bytes survive) and
/// an NSCache of already-decoded UIImages (a re-appearing cell is a dict hit).
final class RemoteImageCache {
    private let pages = PageDownloads()
    static let shared = RemoteImageCache()
    private let decoded = NSCache<NSURL, UIImage>()
    private let session: URLSession

    private init() {
        // A NAMED on-disk cache so the HTTP bytes survive app restarts (a re-read
        // of an issue you've opened before is instant, not a re-download). One
        // 172-page issue ≈ 50 MB of full renders, so 1 GB holds several issues.
        let cache = URLCache(memoryCapacity: 96 * 1024 * 1024,
                             diskCapacity: 1024 * 1024 * 1024,
                             directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
                                .first?.appendingPathComponent("lofficiel-images"))
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = cache
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: cfg)
        // Bound the DECODED cache by BYTES, not count: a 1400px page decodes to
        // ~11 MB, so a 400-count limit could pin ~4 GB and jetsam the app. 320 MB
        // still holds ~30 full pages + many thumbnails — plenty for prefetch.
        decoded.totalCostLimit = 320 * 1024 * 1024
        decoded.countLimit = 600
    }

    private func cost(of img: UIImage) -> Int {
        guard let cg = img.cgImage else { return 1 }
        return cg.bytesPerRow * cg.height
    }

    /// Synchronous decoded-cache hit (lets the view show instantly, no flash).
    func cached(_ url: URL) -> UIImage? { decoded.object(forKey: url as NSURL) }

    /// Fetch (HTTP-cached) and decode once off the main thread; memoize the bitmap.
    func image(_ url: URL) async -> UIImage? {
        if case .found(let picture) = await load(url) { return picture }
        return nil
    }

    func load(_ url: URL) async -> Fetched<UIImage> {
        if let hit = cached(url) { return .found(hit) }
        let data: Data
        switch await pages.bytes(url.unsized, session: session) {
        case .found(let bytes): data = bytes
        case .gone: return .gone
        case .missed: return .missed
        }
        // Another view may have decoded it while this one waited.
        if let hit = cached(url) { return .found(hit) }
        guard !Task.isCancelled else { return .missed }
        guard let img = await Self.decode(data, longest: url.longest) else { return .gone }
        decoded.setObject(img, forKey: url as NSURL, cost: cost(of: img))
        return .found(img)
    }

    /// Decoding waits on the system's decoder. On Swift's shared threads, one per core, a few waiting pictures stopped every other
    /// task in the app (2026-12-31: three villa photographs on a three-core phone). Here they can only hold up other pictures.
    private static let decoder: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "ag.nuke.lofficiel.pictures"
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private static func decode(_ data: Data, longest: Int?) async -> UIImage? {
        await withCheckedContinuation { done in
            decoder.addOperation { done.resume(returning: picture(data, longest: longest)) }
        }
    }

    private static func picture(_ data: Data, longest: Int?) -> UIImage? {
        let raw: UIImage?
        if let longest, let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longest,
                kCGImageSourceShouldCacheImmediately: true
            ]
            raw = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
        } else {
            raw = UIImage(data: data)
        }
        guard let raw else { return nil }
        return raw.preparingForDisplay() ?? raw   // force decode off the draw path
    }

    /// Warm a set of URLs in the background so a page-turn lands on already-cached
    /// bytes (and, ideally, an already-decoded bitmap). Skips anything decoded.
    /// Fire-and-forget at utility priority — never blocks the turn in front of it.
    func prefetch(_ urls: [URL?]) {
        for case let url? in urls where decoded.object(forKey: url as NSURL) == nil {
            Task.detached(priority: .utility) { [weak self] in _ = await self?.image(url) }
        }
    }
}

/// Drop-in replacement for AsyncImage(url:content:placeholder:) with a real
/// cache. Same call shape, so the four scrolling surfaces swap 1:1.
struct CachedAsyncImage<Content: View, Placeholder: View>: View {
    let url: URL?
    let retryLabel: String?
    /// Called when the picture is gone for good, so a page can close the space it kept for it. Without a signal the space
    /// stays, and the picture is asked for again.
    let onFailure: (() -> Void)?
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: UIImage?
    @State private var loadedURL: URL?
    @State private var failed = false
    @State private var attempt = 0

    init(url: URL?, retryLabel: String? = nil, onFailure: (() -> Void)? = nil,
         @ViewBuilder content: @escaping (Image) -> Content,
         @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.retryLabel = retryLabel
        self.onFailure = onFailure
        self.content = content
        self.placeholder = placeholder
        // Seed from the decoded cache so a re-appearing cell paints with no flash.
        if let url, let hit = RemoteImageCache.shared.cached(url) {
            _image = State(initialValue: hit)
            _loadedURL = State(initialValue: url)
        }
    }

    var body: some View {
        Group {
            if let image, loadedURL == url {
                content(Image(uiImage: image))
            } else if failed, let retryLabel {
                Button { attempt += 1 } label: { Label(retryLabel, systemImage: "arrow.clockwise") }
                    .buttonStyle(.glass)
            } else {
                placeholder()
            }
        }
        .task(id: (url?.absoluteString ?? "") + ":\(attempt)") {
            failed = false
            guard let url else { image = nil; return }
            loadedURL = url
            if let hit = RemoteImageCache.shared.cached(url) { image = hit; return }
            image = nil
            for wait in [6, 20, 60, 180, 0] {
                let result = await RemoteImageCache.shared.load(url)
                guard !Task.isCancelled else { return }
                switch result {
                case .found(let picture): image = picture; failed = false; return
                case .gone: failed = true; onFailure?(); return
                case .missed: failed = true
                }
                guard wait > 0, (try? await Task.sleep(for: .seconds(wait))) != nil else { return }
            }
        }
    }
}
