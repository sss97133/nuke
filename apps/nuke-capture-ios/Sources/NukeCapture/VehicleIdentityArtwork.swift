// The same public reference artwork as the web profile. A visual identifies the
// recorded make/model; it does not assert equipment or an installed badge.
import CryptoKit
import ImageIO
import SwiftUI
import UIKit

struct VehicleIdentityArtwork {
    struct Subject: Hashable {
        let vehicleID: String?
        let year: Int?
        let make: String?
        let model: String?

        var unlinkedArtwork: VehicleIdentityArtwork {
            guard vehicleID == nil, let year,
                  let make = NukeDisplay.text(make), let model = NukeDisplay.text(model)
            else { return .textOnly }
            return .catalogue(year: year, make: make, model: model)
        }
    }

    struct Mark: Equatable {
        let label: String
        let url: URL
        let sha256: Data
        let width: Int
        let height: Int
        let crop: CGRect?
        let monochrome: Bool
        let sourceURL: URL?
        let sourceDescription: String

        fileprivate init?(label: String, path: String, sha256: String, width: Int, height: Int,
                          crop: CGRect? = nil, monochrome: Bool, sourceURL: URL?, sourceDescription: String) {
            guard let url = Self.publicImageURL(path),
                  let hash = Data(base64Encoded: sha256), hash.count == 32,
                  (1...10_000).contains(width), (1...10_000).contains(height),
                  width * height <= 24_000_000 else { return nil }
            self.label = label
            self.url = url
            self.sha256 = hash
            self.width = width
            self.height = height
            self.crop = crop
            self.monochrome = monochrome
            self.sourceURL = sourceURL
            self.sourceDescription = sourceDescription
        }

        fileprivate static func publicImageURL(_ path: String?) -> URL? {
            guard let path, path.range(of: #"^/stacks/makes/(emblems/)?[a-z0-9][a-z0-9._-]+\.(png|jpe?g|webp)$"#,
                                       options: .regularExpression) != nil else { return nil }
            return URL(string: "https://nuke.ag" + path)
        }

        func names(_ value: String) -> Bool {
            VehicleIdentityArtwork.key(label) == VehicleIdentityArtwork.key(value)
        }
    }

    let make: Mark?
    let model: Mark?
    let allowsBundledMake: Bool

    static let textOnly = Self(make: nil, model: nil, allowsBundledMake: false)

    fileprivate static func key(_ value: String?) -> String {
        (value ?? "").lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// For a dated cohort with a structured label, or an explicitly unmanaged
    /// vehicle. Inputs determine applicability, never a concatenated listing title.
    static func catalogue(year: Int?, make: String?, model: String?) -> Self {
        guard let year, !key(make).isEmpty else {
            return Self(make: nil, model: nil, allowsBundledMake: year == nil)
        }
        let rows = catalogueRows.filter { row in
            row.years.count == 2 && row.years[0] <= year && year <= row.years[1]
                && key(row.make) == key(make) && row.headline != "library"
                && (row.vehicleIds?.isEmpty ?? true) && (row.variants?.isEmpty ?? true)
                && (row.exceptVariants?.isEmpty ?? true)
                && (row.models.isEmpty || row.models.contains { key($0) == key(model) })
        }
        return Self(make: rows.first { $0.role == "make" }?.mark(label: make),
                    model: rows.first { $0.role == "model" && !$0.models.isEmpty }?.mark(label: model),
                    allowsBundledMake: true)
    }

    private struct CatalogueRow: Decodable {
        let make: String
        let models: [String]
        let years: [Int]
        let role: String
        let file: String
        let viewport: String
        let sourceWidth: Double
        let sourceHeight: Double
        let headline: String?
        let variants: [String]?
        let exceptVariants: [String]?
        let vehicleIds: [String]?
        let tone: String?
        let source: String
        let notes: String
        let sourceSha256Base64: String?
        let localSha256Base64: String?

        func mark(label: String?) -> Mark? {
            let rect = viewport.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
            guard let label, let sha = localSha256Base64 ?? sourceSha256Base64, rect.count == 4, rect.allSatisfy(\.isFinite),
                  (1...10_000).contains(sourceWidth), (1...10_000).contains(sourceHeight),
                  sourceWidth.rounded() == sourceWidth, sourceHeight.rounded() == sourceHeight else { return nil }
            let crop = CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
            guard !crop.isEmpty,
                  CGRect(x: 0, y: 0, width: sourceWidth, height: sourceHeight).contains(crop) else { return nil }
            return Mark(label: label, path: "/stacks/makes/" + file, sha256: sha,
                        width: Int(sourceWidth), height: Int(sourceHeight), crop: crop, monochrome: tone == "monochrome",
                        sourceURL: WebLink.url(source), sourceDescription: notes)
        }
    }

    private static let catalogueRows: [CatalogueRow] = {
        guard let url = Bundle.main.url(forResource: "vehicle-identities", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([CatalogueRow].self, from: data)) ?? []
    }()

    struct Read: Decodable, Sendable {
        struct Presentation: Decodable, Sendable {
            struct Snapshot: Decodable, Sendable {
                let year: Int?
                let make: String?
                let model: String?
            }
            struct Slot: Decodable, Sendable {
                struct Selected: Decodable, Sendable {
                    struct Asset: Decodable, Sendable {
                        struct Parameters: Decodable, Sendable {
                            struct Finish: Decodable, Sendable { let tone: String? }
                            let presentation: Finish?
                        }
                        let id: UUID
                        let source_asset_id: UUID?
                        let asset_kind: String?
                        let asset_path: String?
                        let mime_type: String?
                        let sha256_base64: String?
                        let review_state: String?
                        let width: Int?
                        let height: Int?
                        let source_url: String?
                        let source_context: String?
                        let method_parameters: Parameters?
                    }
                    let binding_id: UUID
                    let label: String
                    let asset: Asset
                    let original: Asset
                }
                let role: String
                let status: String
                let eligible_bindings: Int
                let binding_ids: [UUID]
                let selected: Selected?

                func mark(expected label: String?) -> Mark? {
                    guard let label, status == "selected", eligible_bindings == 1, let selected,
                          binding_ids == [selected.binding_id], key(selected.label) == key(label),
                          selected.asset.source_asset_id == selected.original.id,
                          selected.original.asset_kind == "source",
                          ["reference", "usable"].contains(selected.original.review_state ?? ""),
                          selected.asset.asset_kind == "raster", selected.asset.review_state == "usable",
                          ["image/png", "image/jpeg", "image/webp"].contains(selected.asset.mime_type ?? ""),
                          let path = selected.asset.asset_path, let sha = selected.asset.sha256_base64,
                          let width = selected.asset.width, let height = selected.asset.height,
                          let context = selected.asset.source_context, !context.isEmpty else { return nil }
                    return Mark(label: label, path: path, sha256: sha, width: width, height: height,
                                monochrome: selected.asset.method_parameters?.presentation?.tone == "monochrome",
                                sourceURL: WebLink.url(selected.original.source_url) ?? Mark.publicImageURL(selected.original.asset_path),
                                sourceDescription: context)
                }
            }
            let version: Int
            let managed: Bool
            let identity_snapshot: Snapshot
            let roles: [Slot]

            func mark(role: String, expected: String?) -> Mark? {
                let matches = roles.filter { $0.role == role }
                return matches.count == 1 ? matches[0].mark(expected: expected) : nil
            }
        }

        let vehicle_id: UUID
        let presentation: Presentation

        func artwork(for subject: Subject) -> VehicleIdentityArtwork {
            let snapshot = presentation.identity_snapshot
            guard vehicle_id == subject.vehicleID.flatMap(UUID.init(uuidString:)),
                  presentation.version == 1,
                  subject.year != nil,
                  snapshot.year == subject.year,
                  key(snapshot.make) == key(subject.make),
                  key(snapshot.model) == key(subject.model) else { return .textOnly }
            guard presentation.managed else {
                return catalogue(year: subject.year, make: subject.make, model: subject.model)
            }
            return VehicleIdentityArtwork(make: presentation.mark(role: "make", expected: subject.make),
                                          model: presentation.mark(role: "model", expected: subject.model),
                                          allowsBundledMake: false)
        }
    }
}

@MainActor
private enum VehicleIdentityArtworkBatch {
    // Each reader remains scoped to the session that queued its requests.
    private static var account: String?
    private static var reader = makeReader(viewer: nil)

    private static func makeReader(viewer: String?) -> VehicleBatchRead<VehicleIdentityArtwork.Read> {
        VehicleBatchRead(rpc: "vehicle_identity_artwork_batch", batchSize: 40, cacheLifetime: 45, cacheCapacity: 240,
                         scopeIsCurrent: { SupabaseService.currentUserId == viewer }) { $0.vehicle_id }
    }

    static func row(_ id: String, viewer: String?) async -> VehicleIdentityArtwork.Read? {
        guard viewer == SupabaseService.currentUserId else { return nil }
        if account != viewer {
            reader = makeReader(viewer: viewer)
            account = viewer
        }
        return await reader.row(id)
    }
}

/// Mount once with the opened vehicle's identity, then share its result across
/// the person's make/model actions. Every re-open reads the current binding.
struct VehicleIdentityArtworkReader<Content: View>: View {
    let subject: VehicleIdentityArtwork.Subject
    var batch = false
    @ViewBuilder let content: (VehicleIdentityArtwork) -> Content

    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var loaded: (ReadKey, VehicleIdentityArtwork)?

    private struct ReadKey: Equatable {
        let subject: VehicleIdentityArtwork.Subject
        let viewer: String?
        let active: Bool
    }

    private var readKey: ReadKey {
        ReadKey(subject: subject, viewer: session.viewerId, active: scenePhase == .active)
    }

    var body: some View {
        let key = readKey
        let boundArtwork = loaded?.0 == key && key.viewer == SupabaseService.currentUserId ? loaded?.1 : nil
        content(boundArtwork ?? key.subject.unlinkedArtwork)
            .task(id: key) {
                loaded = nil
                guard key.active, let id = key.subject.vehicleID, UUID(uuidString: id) != nil else { return }
                repeat {
                    let read: VehicleIdentityArtwork.Read?
                    if batch {
                        read = await VehicleIdentityArtworkBatch.row(id, viewer: key.viewer)
                    } else {
                        read = try? await SupabaseService.client
                            .rpc("vehicle_identity_artwork", params: ["p_vehicle_id": id]).execute().value
                    }
                    guard !Task.isCancelled, key == readKey, key.viewer == SupabaseService.currentUserId else { return }
                    loaded = (key, read?.artwork(for: key.subject) ?? .textOnly)
                    try? await Task.sleep(for: .seconds(60))
                } while !Task.isCancelled
            }
    }
}

struct VehicleModelIdentityView: View {
    let model: String
    var artwork: VehicleIdentityArtwork.Mark? = nil
    var height: CGFloat = 22
    var maxWidth: CGFloat = 260
    /// When the displayed title carries a trim or other trailing identification,
    /// only the exact leading model word or phrase can take the reference.
    var title: String? = nil

    private var suffix: String? {
        guard let title else { return "" }
        guard let match = title.range(of: model, options: [.anchored, .caseInsensitive]) else { return nil }
        let tail = title[match.upperBound...]
        guard tail.isEmpty || tail.first?.isWhitespace == true else { return nil }
        return tail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Group {
            if let artwork, artwork.names(model), let suffix {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    VehicleIdentityMarkView(mark: artwork, height: height, maxWidth: maxWidth) { Text(model) }
                    if !suffix.isEmpty { Text(suffix) }
                }
            } else {
                Text(title ?? model)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title ?? model)
    }
}

struct VehicleIdentityMarkView<Fallback: View>: View {
    let mark: VehicleIdentityArtwork.Mark
    let height: CGFloat
    let maxWidth: CGFloat
    @ViewBuilder let fallback: () -> Fallback

    @State private var loaded: (VehicleIdentityArtwork.Mark, UIImage)?

    var body: some View {
        Group {
            if let loaded, loaded.0 == mark {
                Image(uiImage: loaded.1)
                    .renderingMode(mark.monochrome ? .template : .original)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: min(maxWidth, height * loaded.1.size.width / loaded.1.size.height),
                           maxHeight: height, alignment: .leading)
                    .accessibilityIdentifier("vehicle-identity-reference-art")
            } else {
                fallback()
            }
        }
        .task(id: mark) {
            let requested = mark
            let image = await Self.load(requested)
            guard !Task.isCancelled else { return }
            loaded = image.map { (requested, $0) }
        }
    }

    nonisolated private static func load(_ mark: VehicleIdentityArtwork.Mark) async -> UIImage? {
        guard let (data, response) = try? await URLSession.shared.data(from: mark.url),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.url?.host == "nuke.ag",
              data.count <= 8_000_000, Data(SHA256.hash(data: data)) == mark.sha256,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil),
              decoded.width == mark.width, decoded.height == mark.height else { return nil }
        if let crop = mark.crop {
            return decoded.cropping(to: crop).map { UIImage(cgImage: $0) }
        }
        return UIImage(cgImage: decoded)
    }
}
