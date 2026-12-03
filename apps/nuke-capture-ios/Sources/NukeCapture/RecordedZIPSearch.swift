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
    let clear: () -> Void
    let searchAll: () -> Void

    struct Hit: Identifiable, Decodable {
        let vehicle: VehicleHeaderRow
        let source: String
        var id: UUID { vehicle.id }

        init(vehicle: VehicleHeaderRow, source: String) {
            self.vehicle = vehicle
            self.source = source
        }

        init(from decoder: Decoder) throws {
            enum Field: String, CodingKey { case source }
            let field = try decoder.container(keyedBy: Field.self)
            let value = try field.decode(String.self, forKey: .source)
            self.init(vehicle: try VehicleHeaderRow(from: decoder), source: value)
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
        return ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.md) {
                ViewThatFits(in: .horizontal) {
                    HStack { scopeLinks }
                    VStack(alignment: .leading, spacing: 4) { scopeLinks }
                }
                HStack {
                    Text([make, window == .all ? "All recorded dates" : window.displayLabel + " · auction closes (UTC)"]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    if !results.isEmpty || (pageReady && !otherRecords.isEmpty) { ExploreSearchDensityControl() }
                }

                if !pageReady {
                    ProgressView("Reading ZIP \(zip)").padding(.vertical, 8)
                } else if failed {
                    Text("Couldn’t finish reading this area.")
                    Button("Retry") { retry += 1 }.buttonStyle(.glass)
                } else if results.isEmpty && nextPage == nil {
                    Text(window == .all ? "No matching vehicles recorded in this ZIP." : "No matching auction close in this window.")
                        .font(.headline)
                }
                if !results.isEmpty { cards(results) }
                if pageReady && !failed && results.isEmpty && window != .all && !otherRecords.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Also recorded in ZIP \(zip)").font(.headline)
                        Text("These vehicles match your search without the auction-date filter.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    cards(otherRecords)
                }
                if window != .all {
                    Button("All recorded dates in ZIP \(zip)", action: showAllDates)
                        .buttonStyle(.glass)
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
            .padding(.horizontal, NukeSpace.lg).padding(.vertical, NukeSpace.sm)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.systemGroupedBackground))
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

    @ViewBuilder private var scopeLinks: some View {
        Button(action: clear) {
            Label("ZIP \(zip)", systemImage: "chevron.backward").fontWeight(.semibold)
        }.buttonStyle(.glass).accessibilityHint("Return to the selected map area")
        Spacer(minLength: 0)
        Button("Search all areas", action: searchAll).buttonStyle(.glass)
    }

    private func cards(_ rows: [Hit]) -> some View {
        ExploreSearchResultGrid {
            ForEach(rows) { hit in
                NavigationLink(value: hit.vehicle) {
                    ExploreSearchResultCard(vehicle: hit.vehicle, evidence: hit.evidenceLabel)
                }.buttonStyle(.plain)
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
