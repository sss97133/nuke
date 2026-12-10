// CardArtGate.swift — which photo may be a trading card's art, and how it is cropped.
//
// The art window is portrait-card art: square by default (CardArtGate.windowAspect). A photo is card art only when
// the stored frame geometry (vehicle_images.bbox, pixel_width/height, people_present, shot_type, view_class; written
// by scripts/card-art/detect-vehicle-frame.py, migration 20261208215000) says the whole vehicle is in it, no person
// is in it, and a crop from the vehicle box keeps the vehicle plus margin inside the window's safe area.
//
//   fill → a crop of the window's shape holds the whole vehicle plus margin: the photo fills the window.
//   fit  → the vehicle is whole but wider than any window-shaped crop: the widest real region around it (full photo
//          height, at least the box plus margin) is fitted into the window over a blurred, scaled-up copy of the same
//          photo (the card's defined fallback; never a bad crop).
//   rejected → not card art (no box measured, people, cut by the frame edge, detail, interior or document, too small).
//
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
        guard let box = f.bbox?.rect, box.width > 0, box.height > 0 else { return .rejected(reason: "no vehicle box") }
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

    /// The card art: the best filling photo (by view rank, then gallery order); else the best fitted one; nil when no
    /// photo passes, and the card shows its no-art state.
    static func choose(_ frames: [Frame], windowAspect: CGFloat = windowAspect,
                       minWindowPixels: CGFloat = minWindowPixels) -> (index: Int, treatment: Treatment, crop: CGRect)? {
        var best: (index: Int, treatment: Treatment, crop: CGRect, key: Int)?
        for (i, f) in frames.enumerated() {
            guard case let .eligible(t, crop, rank) = judge(f, windowAspect: windowAspect, minWindowPixels: minWindowPixels) else { continue }
            let key = (t == .fill ? 0 : 10) + rank
            if best == nil || key < best!.key { best = (i, t, crop, key) }
        }
        return best.map { ($0.index, $0.treatment, $0.crop) }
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
            try await VehicleGalleryImage.eligible(SupabaseService.client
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
