// The car's own art, chosen by Postgres (resolve_vehicle_assets) from make + model + model year + body
// + trim, not by make alone. A 1965 and a 2025 Mustang no longer share a mark: each gets the file whose
// evidenced years cover it, or the make set in type when nothing dated does (never an undated logo).
//
// Until the resolver ships, the RPC answers PGRST202 and the app keeps its earlier behavior (the bundled
// make-only wordmark, MakeIdentityView) everywhere.
import SwiftUI
import UIKit

struct ResolvedVehicleAsset: Decodable, Equatable {
    let vehicle_id: String
    let role: String
    let file_path: String?
    let mime: String?
    let tone: String?
    let viewport: String?
    let source_width: Int?
    let source_height: Int?
    let match_level: String
    let year_start: Int?
    let year_end: Int?
    let era_basis: String?
    let label: String?
    let source_url: String?
    let origin: String?

    var url: URL? { file_path.flatMap { URL(string: "https://nuke.ag" + $0) } }
    var stem: String? {
        file_path.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
    }
    var isVector: Bool { mime == "image/svg+xml" }

    /// Short, human words for the match level: what the art was chosen on.
    var matchLine: String {
        switch match_level {
        case "variant_era": return "Model, variant and year"
        case "model_body_era": return "Model, body and year"
        case "model_era": return "Model and year"
        case "make_era": return "Make, dated for this year"
        case "make_current_mark": return "The make's current mark"
        default: return "No dated art"
        }
    }

    var eraLine: String? {
        if era_basis == "current_at_pin", let s = year_start { return "model years \(s)+" }
        switch (year_start, year_end) {
        case let (s?, e?): return s == e ? "\(s)" : "\(s)–\(e)"
        case let (s?, nil): return "\(s)+"
        default: return nil
        }
    }

    /// The crop a whole-page raster carries ("x y w h" in source pixels). SVG viewBoxes are not crops.
    var crop: CGRect? {
        guard !isVector, let v = viewport else { return nil }
        let n = v.split(separator: " ").compactMap { Double($0) }
        guard n.count == 4, n[2] > 0, n[3] > 0 else { return nil }
        return CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
    }
}

enum VehicleAssetResolution: Equatable {
    /// The resolver isn't live (or the read failed): keep the bundled make-only mark.
    case unavailable
    /// Role → best art. A `make` row at match level "none" means: set the make in type.
    case resolved([String: ResolvedVehicleAsset])
}

@MainActor
final class VehicleAssetResolver {
    static let shared = VehicleAssetResolver()
    private var cache: [String: VehicleAssetResolution] = [:]
    private var inFlight: [String: Task<Void, Never>] = [:]
    /// false once the server says the function doesn't exist; no more round trips this launch.
    private var live = true

    func cached(_ id: String) -> VehicleAssetResolution? { cache[id.lowercased()] }

    func resolution(for id: String) async -> VehicleAssetResolution {
        let key = id.lowercased()
        if let hit = cache[key] { return hit }
        await prefetch([key])
        return cache[key] ?? .unavailable
    }

    /// One round trip for many cars (the feed); later lookups are cache hits.
    func prefetch(_ ids: [String]) async {
        let want = Array(Set(ids.map { $0.lowercased() })).filter { cache[$0] == nil }
        guard !want.isEmpty else { return }
        let batchKey = want.sorted().joined(separator: ",")
        if let t = inFlight[batchKey] { await t.value; return }
        let task = Task { await self.load(want) }
        inFlight[batchKey] = task
        await task.value
        inFlight[batchKey] = nil
    }

    private func load(_ ids: [String]) async {
        #if DEBUG
        if let rows = Self.debugRows() {
            store(rows, for: ids); return
        }
        #endif
        guard live else { ids.forEach { cache[$0] = .unavailable }; return }
        struct P: Encodable { let p_vehicle_ids: [String] }
        do {
            let rows: [ResolvedVehicleAsset] = try await SupabaseService.client
                .rpc("resolve_vehicle_assets", params: P(p_vehicle_ids: ids))
                .execute().value
            store(rows, for: ids)
        } catch {
            let text = String(describing: error)
            if text.contains("PGRST202") || text.contains("Could not find the function") || text.contains("404") {
                live = false
            }
            ids.forEach { cache[$0] = .unavailable }
        }
    }

    private func store(_ rows: [ResolvedVehicleAsset], for ids: [String]) {
        var by: [String: [String: ResolvedVehicleAsset]] = [:]
        for r in rows { by[r.vehicle_id.lowercased(), default: [:]][r.role] = r }
        for id in ids { cache[id] = by[id].map { .resolved($0) } ?? .unavailable }
    }

    #if DEBUG
    /// Screenshot preview of the unapplied resolver: NUKE_DEBUG_PENDING_DIR/resolve_vehicle_assets.json holds
    /// rows produced by running the migration's SELECT read-only against production.
    static func debugRows() -> [ResolvedVehicleAsset]? {
        guard let dir = ProcessInfo.processInfo.environment["NUKE_DEBUG_PENDING_DIR"],
              let data = FileManager.default.contents(atPath: dir + "/resolve_vehicle_assets.json") else { return nil }
        return try? JSONDecoder().decode([ResolvedVehicleAsset].self, from: data)
    }
    #endif
}

/// The make in a vehicle's title: the art Postgres resolved for this car, else the make in type; off a
/// vehicle (brand tiles, markets) or before the resolver is live, the bundled make mark as before.
struct VehicleMakeMark: View {
    let make: String
    var height: CGFloat = 22
    var maxWidth: CGFloat = 150
    @Environment(\.vehicleFieldContext) private var context
    @State private var resolution: VehicleAssetResolution?

    var body: some View {
        Group {
            switch resolution {
            case .resolved(let roles):
                if let a = roles["make"], a.file_path != nil {
                    VehicleAssetArt(asset: a, make: make, height: height, maxWidth: maxWidth)
                } else {
                    Text(make)
                }
            case .unavailable, .none:
                MakeIdentityView(make: make, height: height, maxWidth: maxWidth)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(make)
        .task(id: context?.vehicleId) {
            guard let id = context?.vehicleId else { resolution = .unavailable; return }
            if let hit = VehicleAssetResolver.shared.cached(id) { resolution = hit; return }
            resolution = await VehicleAssetResolver.shared.resolution(for: id)
        }
    }
}

/// One resolved file, drawn the way its catalogue says: bundled vector when we carry it, the bundled
/// current wordmark for current marks, else the served raster (cropped to its recorded viewport).
struct VehicleAssetArt: View {
    let asset: ResolvedVehicleAsset
    let make: String
    var height: CGFloat = 22
    var maxWidth: CGFloat = 150

    private var template: Bool { asset.tone == "monochrome" }

    var body: some View {
        if let stem = asset.stem, let entry = MakeWordmarkCatalogue.entry(for: make), stem == entry.key + "-wordmark",
           UIImage(named: entry.asset) != nil {
            Image(entry.asset)
                .renderingMode(template ? .template : (entry.rendering == "template" ? .template : .original))
                .resizable().scaledToFit()
                .frame(width: min(maxWidth, height * entry.aspectRatio), height: height, alignment: .leading)
        } else if let stem = asset.stem, let ui = UIImage(named: "DatedIdentity-" + stem), ui.size.height > 0 {
            Image("DatedIdentity-" + stem)
                .renderingMode(template ? .template : .original)
                .resizable().scaledToFit()
                .frame(width: min(maxWidth, height * ui.size.width / ui.size.height), height: height, alignment: .leading)
        } else if !asset.isVector, let url = asset.url {
            RemoteAssetImage(url: url, crop: asset.crop,
                             sourceSize: CGSize(width: asset.source_width ?? 0, height: asset.source_height ?? 0),
                             template: template, height: height, maxWidth: maxWidth)
        } else {
            Text(make)   // a vector we don't carry: type, not a stand-in
        }
    }
}

/// A served raster at a line's height, cropped to a recorded viewport when the file is a whole page.
struct RemoteAssetImage: View {
    let url: URL
    let crop: CGRect?
    let sourceSize: CGSize
    let template: Bool
    let height: CGFloat
    let maxWidth: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                if let crop, sourceSize.width > 0, sourceSize.height > 0 {
                    let scale = height / crop.height
                    image.renderingMode(template ? .template : .original).resizable()
                        .frame(width: sourceSize.width * scale, height: sourceSize.height * scale)
                        .offset(x: -crop.minX * scale, y: -crop.minY * scale)
                        .frame(width: min(maxWidth, crop.width * scale), height: height, alignment: .topLeading)
                        .clipped()
                } else {
                    image.renderingMode(template ? .template : .original).resizable().scaledToFit()
                        .frame(maxWidth: maxWidth, maxHeight: height, alignment: .leading)
                }
            } else {
                Color.clear.frame(width: height * 2, height: height)
            }
        }
    }
}
