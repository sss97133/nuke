import Supabase
import SwiftUI

/// Page membership, order and dated evidence are returned together by the public ZIP reader.
struct ZIPBrowsePage: Decodable {
    struct Match: Decodable, Identifiable {
        let hit: RecordedZIPSearch.Hit
        let close: Date?
        let listing: URL?
        var id: UUID { hit.id }

        private enum CodingKeys: String, CodingKey { case auction_close, source_url }
        init(from decoder: Decoder) throws {
            hit = try RecordedZIPSearch.Hit(from: decoder)
            let c = try decoder.container(keyedBy: CodingKeys.self)
            close = try c.decodeIfPresent(String.self, forKey: .auction_close).flatMap(AuctionLocationClock.day)
            let raw = try c.decodeIfPresent(String.self, forKey: .source_url)
            listing = AuctionLocationClock.sourceKey(raw) == nil ? nil : raw.flatMap(URL.init(string:))
        }
    }

    struct Scope: Hashable {
        let zip: String
        let counties: [String]
        let make: String?
        let window: MapObservationWindow
        let viewer: String?
    }

    let vehicles: [Match]
    let after: String?

    static func read(_ scope: Scope, after: String?) async throws -> Self {
        struct Params: Encodable {
            let mode = "zip_vehicles"
            let zip: String
            let counties: [String]
            let make: String?
            let start: String?
            let end: String?
            let after: String?
        }
        let utcDay = Date.ISO8601FormatStyle().year().month().day()
        let params = Params(zip: scope.zip, counties: scope.counties, make: scope.make,
                            start: scope.window.start?.formatted(utcDay), end: scope.window.end?.formatted(utcDay),
                            after: after)
        let page: Self = try await SupabaseService.client.functions.invoke("map-vehicles", options: .init(body: params))
        try page.validate(window: scope.window, requestedAfter: after)
        return page
    }

    func validate(window: MapObservationWindow, requestedAfter: String?) throws {
        if let cursor = after, cursor == requestedAfter || cursor.isEmpty || vehicles.isEmpty {
            throw URLError(.cannotParseResponse)
        }
        // Never label an unqualified response from an earlier reader as a set of auction closes.
        if let start = window.start, let end = window.end,
           !vehicles.allSatisfy({ match in
               guard let close = match.close, ["postal", "area"].contains(match.hit.source) else { return false }
               return close >= start && close < end
           }) { throw URLError(.cannotParseResponse) }
    }
}

/// One keyed request serves the selected map control and its sheet. A later-page
/// failure keeps the rows already returned for this exact ZIP, viewer and filter.
@MainActor final class ZIPBrowseResults: ObservableObject {
    struct Request: Hashable {
        let scope: ZIPBrowsePage.Scope
        var after: String?
        var attempt = 0
    }
    @Published private(set) var scope: ZIPBrowsePage.Scope?
    @Published private(set) var rows: [ZIPBrowsePage.Match] = []
    @Published private(set) var makes = Set<String>()
    @Published private(set) var next: String?
    @Published private(set) var completed: Request?
    @Published private(set) var failed = false
    @Published private var requested: Request?

    func request(for scope: ZIPBrowsePage.Scope?) -> Request? {
        guard let scope else { return nil }
        return requested?.scope == scope ? requested : Request(scope: scope)
    }

    func advance(_ scope: ZIPBrowsePage.Scope) {
        guard let completed, completed.scope == scope else { return }
        requested = Request(scope: scope, after: failed ? completed.after : next, attempt: completed.attempt + 1)
    }

    func read(_ request: Request?) async {
        if scope != request?.scope {
            if scope?.zip != request?.scope.zip || scope?.viewer != request?.scope.viewer { makes = [] }
            scope = request?.scope
            rows = []
            next = nil
            completed = nil
            failed = false
            requested = nil
        }
        guard let request, request != completed else { return }
        do {
            let page = try await ZIPBrowsePage.read(request.scope, after: request.after)
            try Task.checkCancellation()
            guard scope == request.scope else { return }
            var seen = Set(rows.map(\.id))
            rows.append(contentsOf: page.vehicles.filter { seen.insert($0.id).inserted })
            makes.formUnion(page.vehicles.compactMap { NukeDisplay.text($0.hit.vehicle.make) })
            next = page.after
            failed = false
        } catch {
            guard !Task.isCancelled, scope == request.scope else { return }
            failed = true
        }
        completed = request
    }

    func countLabel(for wanted: ZIPBrowsePage.Scope?) -> String {
        guard let wanted, scope == wanted, completed != nil else { return "View vehicles" }
        if rows.isEmpty && failed { return "View vehicles" }
        if next != nil { return "\(rows.count.formatted())+ vehicles" }
        return NukeDisplay.count(rows.count, "vehicle")
    }
}

struct ZIPAreaVehicles: View {
    let scope: ZIPBrowsePage.Scope
    @ObservedObject var results: ZIPBrowseResults
    @Binding var make: String?
    @Binding var window: MapObservationWindow
    let makes: [ZIPActivityFold.Count]
    let showActivity: () -> Void
    let fit: (CGFloat?) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editing: Filter?
    private enum Filter: Int, Identifiable { case make, dates; var id: Int { rawValue } }

    var body: some View {
        let ready = results.scope == scope && results.completed != nil
        let short = results.next == nil && results.rows.count <= 2 && typeSize < .xxLarge
        ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.lg) {
                ViewThatFits(in: .horizontal) {
                    HStack { filters }.fixedSize()
                    VStack(alignment: .leading) { filters }
                }
                ZIPMatchList(scope: scope, results: results, allDates: { window = .all }, showActivity: showActivity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, NukeSpace.sm)
            .onGeometryChange(for: CGFloat?.self) { proxy in
                guard ready else { return 0 }
                guard short else { return nil }
                return proxy.size.height
            } action: { height in
                if height != 0 { fit(height) }
            }
        }
        .navigationDestination(for: WorkingConceptRoute.self) { $0.destination }
        .sheet(item: $editing) { [choices = results.makes] filter in
            switch filter {
            case .make:
                MakePickerSheet(selected: $make, makes: makes, additionalMakes: choices, showsCounts: false)
            case .dates: MapDateWindowPicker(window: $window, earliest: nil, latest: nil, undatedRecords: nil)
            }
        }
    }

    @ViewBuilder private var filters: some View {
        Button { editing = .make } label: { Label(make ?? "All makes", systemImage: "car") }
            .accessibilityIdentifier("map.report.make")
            .buttonStyle(.glass).controlSize(.large)
        Button { editing = .dates } label: {
            Label(window == .all ? "All recorded dates" : window.displayLabel, systemImage: "calendar")
        }
        .accessibilityHint("Change the auction close window in UTC")
        .accessibilityIdentifier("map.report.dates")
        .buttonStyle(.glass).controlSize(.large)
    }
}

private struct ZIPMatchList: View {
    let scope: ZIPBrowsePage.Scope
    @ObservedObject var results: ZIPBrowseResults
    let allDates: () -> Void
    let showActivity: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let ready = results.scope == scope
        let rows = ready ? results.rows : []
        let busy = !ready || results.completed == nil || results.request(for: scope) != results.completed
        VStack(alignment: .leading, spacing: NukeSpace.lg) {
            if !rows.isEmpty {
                let minimumWidth: CGFloat = typeSize >= .xxLarge ? 300 : 164
                LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: NukeSpace.lg, alignment: .topLeading)],
                          alignment: .leading, spacing: NukeSpace.lg) {
                    ForEach(rows) { match in matchCard(match) }
                }
            }
            if busy {
                ProgressView(rows.isEmpty ? "Finding vehicles…" : "Loading more vehicles…")
            } else if results.failed {
                VStack(alignment: .leading, spacing: NukeSpace.sm) {
                    Text(rows.isEmpty ? "Couldn’t load vehicles in this ZIP." : "Couldn’t load more vehicles.")
                    Button("Try again", systemImage: "arrow.clockwise") { results.advance(scope) }
                        .buttonStyle(.glass)
                }
            } else if rows.isEmpty {
                VStack(alignment: .leading, spacing: NukeSpace.sm) {
                    Text(scope.window == .all ? "No recorded vehicles match these filters." : "No matching auction closes in this window.")
                        .font(.headline)
                    if scope.window != .all { Button("Show all recorded dates", action: allDates).buttonStyle(.glass) }
                }
            } else if results.next != nil {
                Button("More vehicles") { results.advance(scope) }
                    .buttonStyle(.glass)
            }
            Divider()
            Button(action: showActivity) {
                HStack {
                    Label("Area activity", systemImage: "chart.bar")
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(minHeight: NukeSize.minTap)
                .contentShape(.rect)
            }
            .accessibilityHint("Explore sellers, businesses and location evidence")
            .buttonStyle(.plain)
        }
    }

    private func matchCard(_ match: ZIPBrowsePage.Match) -> some View {
        let vehicle = match.hit.vehicle
        let base = NukeDisplay.vehicleName(year: vehicle.year, make: vehicle.make, model: vehicle.model)
        let trim = NukeDisplay.text(vehicle.trim).flatMap { trim in
            vehicle.model?.localizedCaseInsensitiveContains(trim) == true ? nil : trim
        }
        let name = NukeDisplay.joined([base, trim], separator: " ") ?? "Vehicle record"
        let evidence = match.close.map { "Auction close · " + AuctionLocationClock.label($0) + " UTC" } ?? match.hit.evidenceLabel
        let source = match.listing?.host?.replacingOccurrences(of: "www.", with: "", options: .anchored)
        let sourceName = source == "bringatrailer.com" ? "Bring a Trailer" : source == "carsandbids.com" ? "Cars & Bids" : source
        return VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: vehicle) {
                NukeVehicleCard(size: .tile, photoURL: NukeImage.thumb(vehicle.primary_image_url, width: 640),
                                name: name, year: vehicle.year, make: vehicle.make, model: vehicle.model,
                                vehicleId: vehicle.id.uuidString, expandsIdentity: true) {
                    Text(evidence).font(.caption).foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let sourceName {
                        VehicleSourceMark(label: sourceName, prefersBundledMark: true)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([name, evidence, sourceName].compactMap { $0 }.joined(separator: ", "))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("map.report.vehicle.\(match.id.uuidString.lowercased())")
            .contextMenu {
                if let listing = match.listing { Link("Open auction listing", destination: listing) }
            }
            WorkingConceptCardLink(hit: match.hit)
        }
    }
}
