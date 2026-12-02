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
    let observations: [CountyLocationRow]
    let datesComplete: Bool
    let datesFailed: Bool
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
        // nil searches all dates. A dated search uses only the listing observations
        // whose source-linked close fell inside this window.
        let datedObservations: [UUID]?
        let waitingForDates: Bool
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
        let words = Self.words(term)
        let waiting = window != .all && !datesComplete
        let ids: [UUID]? = window == .all ? nil : waiting ? [] : observations.compactMap { row in
            guard row.source_type == "listing", row.isEligible, window.includes(row),
                  let county = row.county_fips, counties.contains(county) else { return nil }
            let title = row.vehicles.title.lowercased()
            return words.allSatisfy { title.contains($0) } ? row.id : nil
        }.sorted { $0.uuidString < $1.uuidString }
        return Request(zip: zip, counties: counties, words: words, make: make, datedObservations: ids, waitingForDates: waiting)
    }

    var body: some View {
        let current = request
        let key = PageKey(request: current, after: pageRequest == current ? pageAfter : nil, retry: retry)
        let pageReady = loaded == current
        let results = pageReady ? hits : []
        let finished = pageReady && !current.waitingForDates
        let failed = (pageReady && failure) || (window != .all && datesFailed)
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
            if !finished && !failed { ProgressView("Reading ZIP \(zip)").padding() }
            if failed {
                Text("Couldn’t finish reading this area.").foregroundStyle(.secondary).padding(.horizontal)
                if failure { Button("Retry") { retry += 1 }.padding(.horizontal) }
            } else if finished && results.isEmpty && nextPage == nil {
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
                guard !current.waitingForDates else { return }
                try await Task.sleep(for: .milliseconds(250))
                let query = current.words.joined(separator: " ")
                let page: Page
                if let observations = current.datedObservations {
                    // Check each dated witness in the same public ZIP membership query,
                    // before its result cap. A batch cannot match more vehicles than witnesses.
                    var byVehicle: [UUID: Hit] = [:]
                    for start in stride(from: 0, to: observations.count, by: 36) {
                        try Task.checkCancellation()
                        let ids = Array(observations[start..<min(start + 36, observations.count)])
                        let batch = try await Self.page(zip: current.zip, counties: current.counties,
                                                        term: query, make: current.make, after: nil, observations: ids)
                        guard batch.after == nil else { throw URLError(.cannotParseResponse) }
                        for hit in batch.vehicles { byVehicle[hit.id] = hit }
                    }
                    page = Page(vehicles: byVehicle.values.sorted { $0.id.uuidString < $1.id.uuidString }, after: nil)
                } else {
                    page = try await Self.page(zip: current.zip, counties: current.counties,
                                               term: query, make: current.make, after: key.after, observations: nil)
                }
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
