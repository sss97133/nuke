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
        let words: [String]
        let make: String?
        let window: MapObservationWindow
    }
    private struct PageKey: Hashable {
        let request: Request
        let after: UUID?
        let retry: Int
    }
    @State private var nextPage: UUID?
    @State private var pageRequest: Request?
    @State private var pageAfter: UUID?
    @State private var retry = 0
    @State private var loaded: Request?
    @State private var hits: [Hit] = []
    @State private var failure = false

    static func words(_ term: String) -> [String] {
        term.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    static func isVehicleTerm(_ term: String) -> Bool {
        let text = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let zipEntry = text.count <= 10 && text.allSatisfy { ($0 >= "0" && $0 <= "9") || $0 == "-" }
        return text.count >= 2 && !zipEntry && !words(text).isEmpty
    }

    private var request: Request {
        Request(zip: zip, counties: counties, words: Self.words(term), make: make, window: window)
    }

    var body: some View {
        let current = request
        let key = PageKey(request: current, after: pageRequest == current ? pageAfter : nil, retry: retry)
        let pageReady = loaded == current
        let results = pageReady ? hits : []
        let failed = pageReady && failure
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(action: clear) { Label("ZIP \(zip)", systemImage: "chevron.backward") }
                Spacer()
                Button("Search all areas", action: searchAll)
            }
            .padding(.horizontal)
            Text([make, window == .all ? "Recorded vehicles · all dates" : window.displayLabel + " · auction closes"].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
            if window != .all {
                Button("All recorded dates in ZIP \(zip)", action: showAllDates)
                    .buttonStyle(.bordered).padding(.horizontal)
            }
            if !pageReady { ProgressView("Reading ZIP \(zip)").padding() }
            if failed {
                Text("Couldn’t finish reading this area.").foregroundStyle(.secondary).padding(.horizontal)
                Button("Retry") { retry += 1 }.padding(.horizontal)
            } else if pageReady && results.isEmpty && nextPage == nil {
                Text("No matching vehicles recorded in this ZIP for these filters.")
                    .foregroundStyle(.secondary).padding()
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 142, maximum: 260), spacing: 10)], spacing: 14) {
                    ForEach(results) { hit in
                        NavigationLink(value: hit.vehicle) {
                            NukeVehicleCard(size: .tile, photoURL: NukeImage.thumb(hit.vehicle.primary_image_url, width: 450),
                                            name: hit.vehicle.title, year: hit.vehicle.year, make: hit.vehicle.make,
                                            detail: hit.evidenceLabel, vehicleId: hit.id.uuidString.lowercased())
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
                if loaded == current, let nextPage {
                    if key.after == nextPage {
                        if !failure { ProgressView() }
                    } else {
                        Button("More vehicles") { pageRequest = current; pageAfter = nextPage }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background)
        .onChange(of: current) { _, _ in
            pageRequest = nil
            pageAfter = nil
        }
        .task(id: key) {
            do {
                try await Task.sleep(for: .milliseconds(250))
                let seen = key.after != nil && loaded == current ? Set(hits.map(\.id)) : []
                let page = try await Self.search(current, after: key.after, seen: seen)
                try Task.checkCancellation()
                if let after = key.after, loaded == current {
                    guard page.after != after else { throw URLError(.cannotParseResponse) }
                    let previous = Set(hits.map(\.id))
                    hits.append(contentsOf: page.vehicles.filter { !previous.contains($0.id) })
                } else {
                    hits = page.vehicles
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

    struct Page: Decodable {
        let vehicles: [Hit]
        let after: UUID?
    }

    // Start with public matching vehicles in this ZIP. A photo-only placement has
    // no listing observation to contribute an auction close. Other placements use
    // the map's source-matched auction clock, then recheck those exact witnesses.
    private static func search(_ request: Request, after: UUID?, seen: Set<UUID>) async throws -> Page {
        let query = request.words.joined(separator: " ")
        func members(after cursor: UUID?, observations: [UUID]? = nil) async throws -> Page {
            try await page(zip: request.zip, counties: request.counties, term: query,
                           make: request.make, after: cursor, observations: observations)
        }
        var cursor = after
        while true {
            try Task.checkCancellation()
            let batch = try await members(after: cursor)
            if request.window == .all { return batch }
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
                return Page(vehicles: batch.vehicles.compactMap { qualified[$0.id] }, after: batch.after)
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
