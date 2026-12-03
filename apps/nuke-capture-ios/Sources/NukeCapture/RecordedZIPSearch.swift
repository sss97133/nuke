import Supabase
import SwiftUI

/// Search the selected map area. A postal code on a listing and a retained photo area
/// can each place the vehicle here. A photo candidate must still resolve in the public fold.
struct RecordedZIPSearch: View {
    let zip: String
    let counties: [String]
    let term: String
    let make: String?
    let window: MapObservationWindow
    let showAllDates: () -> Void
    let showMap: () -> Void
    let searchAll: () -> Void
    @Environment(\.exploreHasSideRail) private var wide

    struct Hit: Identifiable, Decodable {
        let vehicle: VehicleHeaderRow
        let source: String
        let workingConcepts: [WorkingConceptSummary.Proposal]
        var id: UUID { vehicle.id }

        init(vehicle: VehicleHeaderRow, source: String, workingConcepts: [WorkingConceptSummary.Proposal] = []) {
            self.vehicle = vehicle
            self.source = source
            self.workingConcepts = workingConcepts
        }

        init(from decoder: Decoder) throws {
            enum Field: String, CodingKey { case source, working_concepts }
            let field = try decoder.container(keyedBy: Field.self)
            let value = try field.decode(String.self, forKey: .source)
            self.init(vehicle: try VehicleHeaderRow(from: decoder), source: value,
                      workingConcepts: try field.decodeIfPresent([WorkingConceptSummary.Proposal].self, forKey: .working_concepts) ?? [])
        }

        var evidenceLabel: String {
            switch source {
            case "postal": return "Reported ZIP"
            case "area": return "Mapped ZIP area"
            case "photo": return "Located by photos"
            default: return "Location record"
            }
        }
    }
    private struct Request: Hashable {
        let zip: String
        let counties: [String]
        let query: String
        let make: String?
        let window: MapObservationWindow
    }
    private struct PageKey: Hashable {
        let request: Request
        let after: UUID?
        let retry: Int
    }
    @State private var otherRecords: [Hit] = []
    @State private var nextPage: UUID?
    @State private var pageRequest: Request?
    @State private var pageAfter: UUID?
    @State private var retry = 0
    @State private var loaded: Request?
    @State private var hits: [Hit] = []
    @State private var failure = false

    static func isVehicleTerm(_ term: String) -> Bool {
        let text = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let zipEntry = text.count <= 10 && text.allSatisfy { ($0 >= "0" && $0 <= "9") || $0 == "-" }
        return text.count >= 2 && !zipEntry && text.rangeOfCharacter(from: .alphanumerics) != nil
    }

    private var request: Request {
        Request(zip: zip, counties: counties, query: term.trimmingCharacters(in: .whitespacesAndNewlines),
                make: make, window: window)
    }

    var body: some View {
        let current = request
        let key = PageKey(request: current, after: pageRequest == current ? pageAfter : nil, retry: retry)
        let pageReady = loaded == current
        let results = pageReady ? hits : []
        let failed = pageReady && failure
        let showAlternatives = pageReady && !failed && results.isEmpty && window != .all && !otherRecords.isEmpty
        let showDensity = results.count > 1 || (showAlternatives && otherRecords.count > 1)
        return ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.md) {
                if !wide || showDensity {
                    HStack {
                        if !wide { scopeDates }
                        Spacer(minLength: 0)
                        if showDensity { ExploreSearchDensityControl() }
                    }
                }

                if !pageReady {
                    ProgressView("Reading ZIP \(zip)").padding(.vertical, 8)
                } else if failed {
                    Text("Couldn’t finish reading this area.")
                    Button("Try again") { retry += 1 }.buttonStyle(NukePrimaryButtonStyle())
                } else if results.isEmpty && nextPage == nil {
                    Text(window == .all ? "No matching vehicles recorded in this ZIP." : "No matching auction close in this window.")
                        .font(.headline)
                }
                if !results.isEmpty { cards(results, featureSingle: nextPage == nil) }
                if window != .all {
                    Button("All recorded dates in ZIP \(zip)", action: showAllDates)
                        .buttonStyle(.glass)
                }
                if showAlternatives {
                    Text("Also recorded in ZIP \(zip)").font(.subheadline.weight(.semibold))
                    cards(otherRecords, featureSingle: true)
                }
                if pageReady, let nextPage {
                    if key.after == nextPage {
                        if !failure { ProgressView() }
                    } else {
                        Button("More vehicles") { pageRequest = current; pageAfter = nextPage }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NukeSpace.lg)
            .padding(.top, wide ? 0 : NukeSpace.sm)
            .padding(.bottom, NukeSpace.sm)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    mapLink
                    if wide { scopeDates }
                    Spacer(minLength: 0)
                    allAreasLink
                }
                VStack(alignment: .leading, spacing: 0) {
                    mapLink
                    if wide { scopeDates }
                    allAreasLink
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, NukeSpace.lg)
            .background(Color(.systemGroupedBackground))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.systemGroupedBackground))
        .navigationDestination(for: WorkingConceptRoute.self) { $0.destination }
        .onChange(of: current) { _, _ in
            pageRequest = nil
            pageAfter = nil
        }
        .task(id: key) {
            do {
                try await Task.sleep(for: .milliseconds(250))
                let seen = key.after != nil && loaded == current ? Set(hits.map(\.id)) : []
                let (page, alternatives) = try await Self.search(current, after: key.after, seen: seen)
                try Task.checkCancellation()
                if let after = key.after, loaded == current {
                    guard page.after != after else { throw URLError(.cannotParseResponse) }
                    let previous = Set(hits.map(\.id))
                    hits.append(contentsOf: page.vehicles.filter { !previous.contains($0.id) })
                } else {
                    hits = page.vehicles
                    otherRecords = alternatives
                }
                nextPage = page.after
                failure = false
                loaded = current
            } catch {
                guard !Task.isCancelled else { return }
                if key.after == nil { hits = []; nextPage = nil }
                failure = true
                loaded = current
            }
        }
    }

    private var mapLink: some View {
        Button(action: showMap) {
            Label("ZIP \(zip)", systemImage: "map")
                .fontWeight(.semibold)
                .frame(minHeight: NukeSize.minTap)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("explore.search.zipMap")
        .accessibilityHint("Show the selected area on the map")
    }

    private var allAreasLink: some View {
        Button(action: searchAll) {
            Text("Search all areas").frame(minHeight: NukeSize.minTap)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }

    private var scopeDates: some View {
        Text([make, window == .all ? "All recorded dates" : window.displayLabel + " · auction closes (UTC)"]
            .compactMap { $0 }.joined(separator: " · "))
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private func cards(_ rows: [Hit], featureSingle: Bool) -> some View {
        if featureSingle, rows.count == 1, let hit = rows.first {
            VStack {
                RecordedVehicleCard(hit: hit).id(hit.id)
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        } else {
            ExploreSearchResultGrid {
                ForEach(rows) { hit in
                    VStack(alignment: .leading, spacing: 0) {
                        NavigationLink(value: hit.vehicle) {
                            ExploreSearchResultCard(vehicle: hit.vehicle, evidence: hit.evidenceLabel)
                        }.buttonStyle(.plain)
                        WorkingConceptCardLink(hit: hit)
                    }
                }
            }
        }
    }

    struct Page: Decodable {
        let vehicles: [Hit]
        let after: UUID?
    }

    // Start with public matching vehicles in this ZIP. A photo-only placement has
    // no listing observation to contribute an auction close. Other placements use
    // the map's source-matched auction clock, then recheck those exact witnesses.
    private static func search(_ request: Request, after: UUID?, seen: Set<UUID>) async throws -> (page: Page, otherRecords: [Hit]) {
        func members(after cursor: UUID?, observations: [UUID]? = nil) async throws -> Page {
            try await page(zip: request.zip, counties: request.counties, term: request.query,
                           make: request.make, after: cursor, observations: observations)
        }
        var cursor = after
        var alternatives: [Hit] = []
        while true {
            try Task.checkCancellation()
            let batch = try await members(after: cursor)
            if request.window == .all { return (batch, []) }
            // The ZIP reader has already verified these records. Keep a short preview for
            // a completed first search with no date matches, including photo-only vehicles.
            if after == nil && alternatives.count < 3 {
                alternatives.append(contentsOf: batch.vehicles.prefix(3 - alternatives.count))
            }
            let ids = batch.vehicles.filter { $0.source != "photo" && !seen.contains($0.id) }.map(\.id)
            var qualified: [UUID: Hit] = [:]
            if !ids.isEmpty {
                let witnesses = try await ZIPLocationReader.datedListingWitnesses(
                    vehicles: ids, counties: request.counties, window: request.window)
                for start in stride(from: 0, to: witnesses.count, by: 36) {
                    try Task.checkCancellation()
                    let chunk = Array(witnesses[start..<min(start + 36, witnesses.count)])
                    let verified = try await members(after: nil, observations: chunk)
                    guard verified.after == nil else { throw URLError(.cannotParseResponse) }
                    for hit in verified.vehicles { qualified[hit.id] = hit }
                }
            }
            if batch.after == nil || !qualified.isEmpty {
                let page = Page(vehicles: batch.vehicles.compactMap { qualified[$0.id] }, after: batch.after)
                return (page, page.vehicles.isEmpty ? alternatives : [])
            }
            guard batch.after != cursor else { throw URLError(.cannotParseResponse) }
            cursor = batch.after
        }
    }

    static func page(zip: String, counties: [String], term: String, make: String?, after: UUID?, observations: [UUID]?) async throws -> Page {
        struct Params: Encodable {
            let mode = "zip_vehicles"
            let zip: String
            let counties: [String]
            let query: String
            let make: String?
            let after: UUID?
            let observations: [UUID]?
        }
        return try await SupabaseService.client.functions.invoke(
            "map-vehicles", options: FunctionInvokeOptions(body: Params(
                zip: zip, counties: counties, query: term, make: make, after: after, observations: observations)))
    }
}

private struct RecordedVehicleCard: View {
    let hit: RecordedZIPSearch.Hit
    @EnvironmentObject private var session: SessionStore
    @State private var gallery: [VehicleGalleryImage] = []
    @State private var galleryViewer: String?
    @State private var showPhotos = false

    private var photos: [VehicleGalleryImage] {
        galleryViewer == session.viewerId ? gallery : []
    }

    var body: some View {
        NukeSearchRecordFrame(vehicle: hit.vehicle) {
            VStack(spacing: 0) {
                NavigationLink(value: hit.vehicle) {
                    ExploreSearchResultCard(vehicle: hit.vehicle, evidence: hit.evidenceLabel, featured: true)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, NukeSpace.lg)
                        .padding(.vertical, NukeSpace.sm + 2)
                        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("explore.search.vehicleRecord")
                if !hit.workingConcepts.isEmpty {
                    Divider()
                    WorkingConceptCardLink(hit: hit).padding(.horizontal, NukeSpace.lg)
                }
                if !photos.isEmpty {
                    Divider()
                    photoPreview
                }
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .overlay { Rectangle().strokeBorder(.quaternary, lineWidth: 1).allowsHitTesting(false) }
        .task(id: session.viewerId) {
            let viewer = session.viewerId
            showPhotos = false
            gallery = []
            guard SupabaseService.currentUserId == viewer,
                  let loaded = try? await VehicleImageLoader.galleryPreview(vehicleId: hit.id.uuidString.lowercased(), limit: 6),
                  !Task.isCancelled, session.viewerId == viewer else { return }
            gallery = loaded
            galleryViewer = viewer
        }
        .fullScreenCover(isPresented: $showPhotos) {
            FullScreenGalleryView(photos: photos)
        }
    }

    private var photoPreview: some View {
        Button {
            showPhotos = true
        } label: {
            HStack(spacing: NukeSpace.md) {
                Image(systemName: "photo.on.rectangle")
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.viewerId == nil ? "Public photo records" : "Vehicle photos")
                        .font(.subheadline.weight(.semibold))
                    Text("Preview · \(NukeDisplay.count(photos.count, "photo"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, NukeSpace.lg)
            .padding(.vertical, NukeSpace.sm)
            .frame(minHeight: NukeSize.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("explore.search.publicPhotos")
    }
}
