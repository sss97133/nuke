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

import ImageIO
import SwiftUI
import UIKit

enum NukeImage {
    /// Render-endpoint thumbnail URL for a stored image, sized for its frame.
    /// - A Supabase public-object URL (any bucket) is rewritten to the render
    ///   endpoint and sized.
    /// - Use known native thumbnail variants where supported. Other external
    ///   photos pass through unchanged.
    /// Returns nil only for empty input.
    static func thumb(_ raw: String?, width: Int, quality: Int = 85) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        // Cars & Bids ignores ?w= on these full listing photos. Keep other
        // variants, parameters and any signature intact.
        let full = "https://media.carsandbids.com/cdn-cgi/image/width=2080,quality=70/"
        if raw.hasPrefix(full), !raw.contains("?"), !raw.contains("#"), (1...600).contains(width) {
            let prefix = full.replacingOccurrences(of: "width=2080", with: width <= 300 ? "width=300" : "width=600")
            return URL(string: prefix + raw.dropFirst(full.count))
        }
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
        // Bring a Trailer's CDN resizes on ?w=; a bare original is a 2048-wide, ~11 MB decode for a
        // 64-point cell. Its board stores a 470x318 server crop, so known resize keys are replaced; any other query
        // is left alone. Other CDNs pass through as-is (the render service can't transcode them).
        if var parts = URLComponents(string: raw), let host = parts.host?.lowercased(),
           host == "bringatrailer.com" || host.hasSuffix(".bringatrailer.com"),
           Set((parts.queryItems ?? []).map(\.name)).isSubset(of: ["w", "h", "crop", "resize", "fit", "quality"]) {
            parts.queryItems = [URLQueryItem(name: "w", value: String(width))]
            return parts.url
        }
        // Other houses' own sizes, checked 2026-12-30. Collecting Cars resizes on ?w= (a lead photo is 1 to 4 MB bare,
        // about 75 KB at 600). Purple Wave keeps a 2048-wide copy under hires/ beside its 758-wide one (24 of 24 lots).
        // Craigslist's 600x450 photo also exists at 1200x900 (35 of 35 posts).
        if let u = URL(string: raw), u.query == nil, u.fragment == nil {
            switch u.host?.lowercased() {
            case "images.collectingcars.com":
                return URL(string: raw + "?w=\(width)")
            case "d323w7klwy72q3.cloudfront.net" where width > 758 && u.path.hasPrefix("/i/a/") && !u.path.contains("/hires/"):
                return u.deletingLastPathComponent().appendingPathComponent("hires").appendingPathComponent(u.lastPathComponent)
            case "images.craigslist.org" where width > 600 && raw.hasSuffix("_600x450.jpg"):
                return URL(string: raw.dropLast("_600x450.jpg".count) + "_1200x900.jpg")
            default: break
            }
        }
        // Basta (the auction houses' asset CDN) sends originals up to 8,000 px wide and resizes on ?width=
        // (measured 2026-12-04: one lot photo 707 KB bare, 56 KB at width=600).
        if let u = URL(string: raw), u.host?.lowercased() == "assets.basta.app", u.query == nil {
            return URL(string: raw + "?width=\(width)")
        }
        return URL(string: raw)   // external CDN: use as-is (render can't transcode it)
    }
}

/// Default decoded-bitmap + HTTP cache for CachedAsyncImage. Plain SwiftUI
/// AsyncImage keeps no persistent cache and re-decodes on every re-appear; in a
/// scrolling grid that means re-download + re-decode per cell on every pass.
/// Two layers fix it: a generously sized URLCache (the HTTP bytes survive) and
/// an NSCache of already-decoded UIImages (a re-appearing cell is a dict hit).
final class RemoteImageCache {
    static let shared = RemoteImageCache()
    private let decoded = NSCache<NSString, UIImage>()
    private let session: URLSession
    private let lock = NSLock()
    private var inFlight: [NSString: Task<UIImage?, Never>] = [:]

    private init() {
        let cache = URLCache(memoryCapacity: 64 * 1024 * 1024,
                             diskCapacity: 512 * 1024 * 1024,
                             directory: nil)
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = cache
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        #if DEBUG
        if FixtureBackend.isActive && (FixtureBackend.scenario == "browse-finds" || FixtureBackend.scenario == "source-inspection" ||
            (FixtureBackend.scenario == "garage-cards" && ProcessInfo.processInfo.environment["NUKE_FIXTURE_GARAGE_ACTIVITY"] != nil) ||
            (FixtureBackend.scenario == "research-photo" && !ResearchPhotoFixtures.usesPublicImage) || AgentFixtures.isOn || CarChatFixtures.hasPhotos || PlaceFixtures.isOn) {
            cfg.protocolClasses = [FixtureURLProtocol.self]
        }
        #endif
        session = URLSession(configuration: cfg)
        decoded.countLimit = 400
        decoded.totalCostLimit = 160 * 1024 * 1024   // decoded bytes, not a count of images
    }

    /// One decoded cache per review. These previews never seed or consult
    /// the app-wide image cache, including in-flight requests and HTTP bytes.
    static func privatePreviews() -> RemoteImageCache {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        #if DEBUG
        if FixtureBackend.isActive { config.protocolClasses = [FixtureURLProtocol.self] }
        #endif
        return RemoteImageCache(previews: config)
    }

    private init(previews: URLSessionConfiguration) {
        session = URLSession(configuration: previews)
        decoded.totalCostLimit = 16 * 1024 * 1024
    }

    deinit { session.invalidateAndCancel() }

    /// The longest side a decoded bitmap may have. Sources that cannot resize on request
    /// (most dealer and classified CDNs) send originals; decoding a 4032-pixel original for a
    /// 64-point cell or a 393-point screen was the "loads full res" cost (owner, 2026-10-15).
    static let defaultMaxPixel: CGFloat = 2048

    private func key(_ url: URL, _ maxPixel: CGFloat) -> NSString { "\(url.absoluteString)#\(Int(maxPixel))" as NSString }

    /// Synchronous decoded-cache hit (lets the view show instantly, no flash).
    func cached(_ url: URL, maxPixel: CGFloat = RemoteImageCache.defaultMaxPixel) -> UIImage? {
        decoded.object(forKey: key(url, maxPixel))
    }

    /// Fetch (HTTP-cached) and decode once off the main thread, downsampled so the longest side is
    /// at most `maxPixel`; memoize the bitmap, costed by its decoded bytes.
    func image(_ url: URL, maxPixel: CGFloat = RemoteImageCache.defaultMaxPixel) async -> UIImage? {
        #if DEBUG
        if FixtureBackend.isActive, url == FixtureBackend.baseURL.appendingPathComponent("cover.jpg") { return nil }
        #endif
        let k = key(url, maxPixel)
        if let hit = decoded.object(forKey: k) { return hit }
        // One fetch and decode per image however many ask: a card that scrolls in while its prefetch is still
        // running waits on that work instead of downloading and decoding the same photo a second time.
        let (work, started): (Task<UIImage?, Never>, Bool) = lock.withLock {
            if let running = inFlight[k] { return (running, false) }
            let fresh = Task<UIImage?, Never> { [session, decoded] in
                guard let (data, _) = try? await session.data(from: url),
                      let img = Self.downsample(data, maxPixel: maxPixel) else { return nil }
                let cost = img.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
                decoded.setObject(img, forKey: k, cost: cost)
                return img
            }
            inFlight[k] = fresh
            return (fresh, true)
        }
        let img = await work.value
        if started { lock.withLock { inFlight[k] = nil } }
        return img
    }

    /// ImageIO thumbnail decode: reads only what the target size needs and applies EXIF
    /// orientation, so a portrait iPhone photo stands up and fits.
    private static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return UIImage(data: data) }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg)
    }
}

/// Drop-in replacement for AsyncImage(url:content:placeholder:) with a real
/// cache. Same call shape, so the four scrolling surfaces swap 1:1.
struct CachedAsyncImage<Content: View, Placeholder: View>: View {
    let url: URL?
    let maxPixel: CGFloat
    private let cache: RemoteImageCache
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    private let onFailure: (@MainActor () -> Void)?
    @State private var image: UIImage?

    init(url: URL?, maxPixel: CGFloat = RemoteImageCache.defaultMaxPixel, cache: RemoteImageCache = .shared,
         onFailure: (@MainActor () -> Void)? = nil,
         @ViewBuilder content: @escaping (Image) -> Content,
         @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.maxPixel = maxPixel
        self.cache = cache
        self.onFailure = onFailure
        self.content = content
        self.placeholder = placeholder
        // Seed from the decoded cache so a re-appearing cell paints with no flash.
        if let url, let hit = cache.cached(url, maxPixel: maxPixel) {
            _image = State(initialValue: hit)
        }
    }

    var body: some View {
        Group {
            if let image {
                content(Image(uiImage: image))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else { image = nil; onFailure?(); return }
            if let hit = cache.cached(url, maxPixel: maxPixel) { image = hit; return }
            image = nil
            let loaded = await cache.image(url, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            image = loaded
            if loaded == nil { onFailure?() }
        }
    }
}
