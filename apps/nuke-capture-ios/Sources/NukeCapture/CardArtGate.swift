// CardArtGate.swift — choose measured whole-car art. A gate crop describes source
// composition, not permission to zoom the fetched bitmap. Browse fits the real
// image in the open art zone, including when there is no measured candidate.
// Unmeasured photos are rejected, never guessed: people_present NULL is not "no people".

import CoreGraphics
import Foundation

enum CardArtGate {
    /// The art window's width / height. 1:1 lets the art take about 70% of a portrait card.
    static let windowAspect: CGFloat = 1
    /// Smallest crop width, in source pixels, that still reads sharp in the window.
    static let minWindowPixels: CGFloat = 480
    /// The margin kept around the vehicle, as a share of its box.
    static let margin: CGFloat = 0.06
    /// A box closer than this share of the frame to an edge means the photo itself cuts the vehicle.
    static let edgeGuard: CGFloat = 0.01

    enum View: String, Decodable {
        case front, frontThreeQuarter = "front_three_quarter", side, rearThreeQuarter = "rear_three_quarter", rear, unknown
        /// Front 3/4 first, then rear 3/4: their boxes are the nearest to square, so they fill the window.
        var rank: Int {
            switch self {
            case .frontThreeQuarter: return 0
            case .rearThreeQuarter: return 1
            case .unknown: return 2
            case .front, .rear: return 3
            case .side: return 4
            }
        }
    }

    enum Shot: String, Decodable { case wholeVehicle = "whole_vehicle", partialVehicle = "partial_vehicle", detail, noVehicle = "no_vehicle" }

    struct Box: Decodable, Equatable {
        let x1, y1, x2, y2: Double
        var rect: CGRect { CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1) }
    }

    /// One vehicle_images row as the gate reads it (the columns of `columns`).
    struct Frame: Decodable, Equatable {
        let id: String?
        let image_url: String?
        let bbox: Box?
        let pixel_width: Int?
        let pixel_height: Int?
        let people_present: Bool?
        let view_class: View?
        let shot_type: Shot?

        static let columns = "id,image_url,bbox,pixel_width,pixel_height,people_present,view_class,shot_type"
    }

    enum Treatment: Equatable { case fill, fit }

    enum Verdict: Equatable {
        /// `crop` is the part of the photo to show, normalised 0…1 to the photo.
        case eligible(treatment: Treatment, crop: CGRect, rank: Int)
        case rejected(reason: String)
    }

    static func judge(_ f: Frame, windowAspect: CGFloat = windowAspect, minWindowPixels: CGFloat = minWindowPixels) -> Verdict {
        guard let people = f.people_present, let shot = f.shot_type, let w = f.pixel_width, let h = f.pixel_height
        else { return .rejected(reason: "not measured") }
        if people { return .rejected(reason: "people in frame") }
        switch shot {
        case .noVehicle: return .rejected(reason: "no vehicle in frame")
        case .detail: return .rejected(reason: "detail shot")
        case .partialVehicle: return .rejected(reason: "vehicle cut by the frame edge")
        case .wholeVehicle: break
        }
        // CGRect standardizes negative dimensions. Reject inverted or invalid
        // source coordinates before they can become a plausible rectangle.
        guard let b = f.bbox, b.x1 < b.x2, b.y1 < b.y2,
              b.x1 >= 0, b.y1 >= 0, b.x2 <= 1, b.y2 <= 1 else { return .rejected(reason: "no vehicle box") }
        guard windowAspect.isFinite, windowAspect > 0 else { return .rejected(reason: "no window") }
        let box = b.rect
        if min(box.minX, box.minY, 1 - box.maxX, 1 - box.maxY) < edgeGuard { return .rejected(reason: "vehicle touches the frame edge") }
        let W = CGFloat(w), H = CGFloat(h)
        guard W > 0, H > 0 else { return .rejected(reason: "no pixel size") }
        let rank = (f.view_class ?? .unknown).rank
        // The box plus its margin, in pixels, kept inside the photo.
        let bw = box.width * W, bh = box.height * H
        let ex1 = max(0, box.minX * W - margin * bw), ey1 = max(0, box.minY * H - margin * bh)
        let ex2 = min(W, box.maxX * W + margin * bw), ey2 = min(H, box.maxY * H + margin * bh)
        let ew = ex2 - ex1, eh = ey2 - ey1
        let cw: CGFloat, ch: CGFloat
        if ew / eh > windowAspect { cw = ew; ch = ew / windowAspect } else { ch = eh; cw = eh * windowAspect }
        if cw <= W + 0.5, ch <= H + 0.5 {
            guard cw >= minWindowPixels else { return .rejected(reason: "too little resolution for the window") }
            let cx = min(max((ex1 + ex2) / 2, cw / 2), W - cw / 2)
            let cy = min(max((ey1 + ey2) / 2, ch / 2), H - ch / 2)
            return .eligible(treatment: .fill, crop: CGRect(x: (cx - cw / 2) / W, y: (cy - ch / 2) / H, width: cw / W, height: ch / H), rank: rank)
        }
        // Fit: as much real photo as the window's shape allows around the vehicle (the full height, the box's width at
        // least), so the blurred extension only fills the band the photo cannot.
        let fh = min(H, max(eh, ew / windowAspect)), fw = min(W, max(ew, fh * windowAspect))
        guard fw >= minWindowPixels else { return .rejected(reason: "too little resolution for the window") }
        let fx = min(max((ex1 + ex2) / 2, fw / 2), W - fw / 2), fy = min(max((ey1 + ey2) / 2, fh / 2), H - fh / 2)
        return .eligible(treatment: .fit, crop: CGRect(x: (fx - fw / 2) / W, y: (fy - fh / 2) / H, width: fw / W, height: fh / H), rank: rank)
    }

    /// Prefer useful subject resolution at the size Browse actually decodes. A tiny
    /// car in a high-resolution original can pass the native crop threshold yet
    /// be very soft on the card. Within a quality band keep composition, view
    /// and then gallery order. No unmeasured shot becomes a measured choice.
    static func choose(_ frames: [Frame], windowAspect: CGFloat = windowAspect,
                       minWindowPixels: CGFloat = minWindowPixels) -> (index: Int, treatment: Treatment, crop: CGRect)? {
        var best: (index: Int, treatment: Treatment, crop: CGRect, key: Int)?
        for (i, f) in frames.enumerated() {
            guard case let .eligible(t, crop, rank) = judge(f, windowAspect: windowAspect, minWindowPixels: minWindowPixels) else { continue }
            guard let w = f.pixel_width, let h = f.pixel_height else { continue }
            let scale = min(1, CGFloat(requestWidth) / CGFloat(w), decodeLimit / CGFloat(max(w, h)))
            let enough = crop.width * CGFloat(w) * scale >= minWindowPixels
            let key = (enough ? 0 : 20) + (t == .fill ? 0 : 10) + rank
            if best == nil || key < best!.key { best = (i, t, crop, key) }
        }
        return best.map { ($0.index, $0.treatment, $0.crop) }
    }

    static let requestWidth = 1080
    static let decodeLimit: CGFloat = 1280

    /// A width-only BaT rendition, as in LiveBoardView.heroURL. The feed
    /// often supplies a 470x318 server crop. Only replace known resize keys
    /// on the actual CDN. A signature, unknown query or different host is
    /// never evidence of another accessible version of the photo.
    static func photoURL(_ raw: String?, width requestWidth: Int = requestWidth) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        if var parts = URLComponents(string: raw), let host = parts.host?.lowercased(),
           let query = parts.queryItems, !query.isEmpty {
            let keys = Set(query.map(\.name))
            if (host == "bringatrailer.com" || host.hasSuffix(".bringatrailer.com")),
               keys.isSubset(of: ["w", "h", "crop", "resize", "fit", "quality"]) {
                parts.queryItems = [URLQueryItem(name: "w", value: String(requestWidth))]
                return parts.url
            }
            // An already-rendered public thumbnail must not be sent through
            // the bucket-relative fallback (which appends a second '?').
            if parts.path.hasPrefix("/storage/v1/render/image/public/"),
               keys.isSubset(of: ["width", "height", "quality", "resize"]) {
                parts.queryItems = [URLQueryItem(name: "width", value: String(requestWidth)),
                                    URLQueryItem(name: "quality", value: "85"),
                                    URLQueryItem(name: "resize", value: "contain")]
                return parts.url
            }
            return URL(string: raw)
        }
        return NukeImage.thumb(raw, width: requestWidth)
    }

    /// Both the detector and cache apply EXIF orientation. Permit thumbnail
    /// rounding, but never promote a different shape or a failed/tiny rendition
    /// as the measured lead. No alternate downloads or inference on a miss.
    static func matchesMeasurement(_ frame: Frame, pixels: CGSize) -> Bool {
        guard let w = frame.pixel_width, let h = frame.pixel_height, w > 0, h > 0,
              pixels.width >= minWindowPixels, pixels.height > 0 else { return false }
        let scale = min(pixels.width / CGFloat(w), pixels.height / CGFloat(h))
        return abs(pixels.width - scale * CGFloat(w)) <= 2 && abs(pixels.height - scale * CGFloat(h)) <= 2
    }

    /// The delivered pixels are authoritative for placement. A measured
    /// source and its thumbnail may have different framing or orientation.
    /// Fit both axes and never enlarge a small bitmap past one point/pixel.
    static func placement(pixels: CGSize, in opening: CGRect) -> CGRect? {
        guard pixels.width.isFinite, pixels.height.isFinite, pixels.width > 0, pixels.height > 0,
              opening.origin.x.isFinite, opening.origin.y.isFinite, opening.size.width.isFinite,
              opening.size.height.isFinite, opening.size.width > 0, opening.size.height > 0 else { return nil }
        let scale = min(1, opening.width / pixels.width, opening.height / pixels.height)
        let w = pixels.width * scale, h = pixels.height * scale
        return CGRect(x: opening.midX - w / 2, y: opening.midY - h / 2, width: w, height: h)
    }

    /// Keep the presentation URL separate from the exact gallery URL used
    /// for attribution. Different signed URLs must never be treated as aliases.
    static func orderedURLs(lead: String?, cover: String?, gallery: [String], limit: Int) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in [lead, cover].compactMap({ $0 }) + gallery {
            if result.count >= limit { break }
            // Keep the page and its source when a retained asset cannot render.
            // A malformed URL stays nil at the image loader.
            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let identity = photoURL(raw)?.absoluteString ?? raw
            if seen.insert(identity).inserted { result.append(raw) }
        }
        return result
    }
}

/// The frame geometry of a vehicle's candidate photos, for the gate: the card reel's source, filters and order
/// (ExploreCardReads.photos), narrowed in the query to measured whole-vehicle photos with no people, at most
/// `limit` rows, so a card costs one small indexed read. The gate still judges every row. nil when the read fails.
@MainActor
enum CardArtReads {
    private static let cache = CoalescingCache<[CardArtGate.Frame]>(ttl: 300, limit: 200)

    static let limit = 12

    static func frames(_ vehicleId: String) async -> [CardArtGate.Frame]? {
        let viewer = SupabaseService.currentUserId
        let fetch: () async throws -> [CardArtGate.Frame] = {
            guard SupabaseService.currentUserId == viewer else { throw CancellationError() }
            return try await VehicleGalleryImage.eligible(SupabaseService.client
                .from(VehicleImageLoader.source(signedIn: viewer != nil))
                .select(CardArtGate.Frame.columns)
                .eq("vehicle_id", value: vehicleId))
                .not("is_sensitive", operator: .is, value: "true")
                .eq("shot_type", value: "whole_vehicle")
                .eq("people_present", value: false)
                .order("is_primary", ascending: false, nullsFirst: false)
                .order("position", ascending: true, nullsFirst: false)
                .order("created_at", ascending: true)
                .limit(limit)
                .execute().value
        }
        do {
            let rows = try await (viewer == nil ? cache.value(vehicleId + "|visitor", fetch: fetch) : fetch())
            guard SupabaseService.currentUserId == viewer else { return nil }
            return rows
        } catch { return nil }
    }
}
