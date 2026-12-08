import SwiftUI

/// Outcome evidence for the exact same seller-listed vehicles as the open map query.
struct MapSaleTiming: View {
    let query: [String: String]
    let openProfile: (UUID) -> Void
    let openSource: (UUID, URL) -> Void
    @State private var clock = "posted"
    @State private var grain = "weekday"
    @State private var metric = TimingMeasure.listings
    @State private var source = ""
    @State private var bucket: Int?
    @State private var offset = 0
    @State private var snapshot: String?
    @State private var retry = 0
    @State private var response: TimingReply?
    @State private var failed = false
    @State private var loaded: TimingLoad?
    @State private var returnTo: UUID?

    private var labels: [String] {
        grain == "weekday" ? ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"] :
            ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    }
    private func label(_ bucket: Int) -> String {
        labels.indices.contains(bucket - 1) ? labels[bucket - 1] : "Date unknown"
    }
    private var request: TimingRequest {
        TimingRequest(p_query: query.filter { !["p_limit", "p_offset"].contains($0.key) },
                      p_grain: grain, p_clock: clock, p_source: source.isEmpty ? nil : source,
                      p_metric: metric.rawValue, p_bucket: bucket, p_offset: offset, p_snapshot: snapshot)
    }
    private func firstPage(_ selected: Int? = nil) {
        bucket = selected
        offset = 0
        snapshot = nil
        response = nil
        failed = false
        retry += 1
    }

    var body: some View {
        ScrollViewReader { scroll in
            chart
                .task(id: TimingLoad(request: request, revision: retry)) {
                    let key = TimingLoad(request: request, revision: retry)
                    if loaded != key || response == nil { await load(key) }
                    guard !Task.isCancelled, let id = returnTo else { return }
                    await Task.yield()
                    scroll.scrollTo(id, anchor: .center)
                    returnTo = nil
                }
        }
    }

    private var chart: some View {
        List {
            Section {
                Picker("Date", selection: $clock) {
                    Text("Seller posted").tag("posted")
                    Text("Reported close").tag("result")
                }
                Picker("Group by", selection: $grain) {
                    Text("Weekday").tag("weekday")
                    Text("Month").tag("month")
                }
                Picker("Measure", selection: $metric) {
                    ForEach(TimingMeasure.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if let sources = response?.sources, sources.count > 1 || !source.isEmpty {
                    Picker("Source", selection: $source) {
                        Text("All sources").tag("")
                        ForEach(sources, id: \.self) { Text($0).tag($0) }
                    }
                }
            } footer: {
                Text("Compare dates in UTC. Share sold uses known sale and no-sale outcomes. Prices use recorded USD hammer amounts.")
            }
            if failed {
                Section { Text("Sale timing could not load."); Button("Retry") { retry += 1 } }
            } else if let response {
                switch response.status {
                case "ready":
                    comparison(response)
                case "narrow_search":
                    Text("Narrow the map by place, year or posting dates to compare up to 2,000 listings.")
                case "indexing":
                    Text("Listing coverage is updating.")
                    Button("Refresh") { retry += 1 }
                case "changed":
                    Text("The matching records changed.")
                    Button("Reload results") { firstPage(bucket) }
                default:
                    Text("Sale timing unavailable.")
                }
            } else {
                ProgressView("Reading outcomes…")
            }
        }
        .navigationTitle("Sale timing")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: clock) { _, _ in firstPage() }
        .onChange(of: grain) { _, _ in firstPage() }
        .onChange(of: metric) { _, _ in firstPage() }
        .onChange(of: source) { _, _ in firstPage() }
        .onChange(of: query) { _, _ in source = ""; firstPage() }
    }

    @ViewBuilder private func comparison(_ reply: TimingReply) -> some View {
        let rows = reply.buckets ?? []
        let maximum = max(1, rows.compactMap { $0.value(metric) }.max() ?? 0)
        let total = reply.total ?? 0
        Section {
            ForEach(rows, id: \.bucket) { row in
                Button {
                    firstPage(row.bucket)
                } label: {
                    HStack {
                        Text(label(row.bucket))
                        Spacer()
                        if let value = row.value(metric) {
                            ProgressView(value: value, total: maximum)
                                .frame(maxWidth: 60).accessibilityHidden(true)
                        }
                        VStack(alignment: .trailing) {
                            Text(metric.format(row.value(metric))).monospacedDigit()
                            Text(row.support(metric) == 1 ? "1 record" : "\(row.support(metric)) records").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.disabled(row.support(metric) == 0)
            }
        } header: {
            Text("\(total.formatted()) matching \(total == 1 ? "listing" : "listings") · \(metric.title)")
        } footer: {
            if let date = ProfileClock.date(reply.as_of) {
                Text("Calculated " + date.formatted(.iso8601).prefix(16).replacingOccurrences(of: "T", with: " ") + " UTC")
            } else {
                Text("Calculation time unrecorded")
            }
        }
        if let bucket {
            Section("\(label(bucket)) · \(metric.title)") {
                ForEach(reply.records ?? []) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Button(row.title.isEmpty ? "Vehicle record" : row.title) {
                            returnTo = row.id
                            openProfile(row.id)
                        }
                            .accessibilityIdentifier("timing.vehicle.\(row.id.uuidString.lowercased())")
                        Text([row.group_day ?? "Date unknown",
                              row.outcome ?? "Outcome unknown"].joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                        if metric == .hammer { Text(metric.format(row.hammer_usd)) }
                        if metric == .days { Text("\(metric.format(row.days_to_sale)) days") }
                        if let url = URL(string: row.listing_url), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                            Button("Original listing · \(row.source)") { openSource(row.id, url) }.font(.callout)
                        }
                    }.buttonStyle(.borderless).id(row.id)
                }
                if offset > 0 {
                    Button("Previous") { offset = max(0, offset - 20); snapshot = reply.snapshot }
                }
                if let next = reply.next_offset {
                    Button("Next records") { offset = next; snapshot = reply.snapshot }
                }
            }
        }
    }

    private func load(_ key: TimingLoad) async {
        let ticket = key.request
        failed = false
        response = nil
        do {
            let result: TimingReply = try await SupabaseService.client.rpc("map_sale_timing", params: ticket).execute().value
            guard !Task.isCancelled, ticket == request else { return }
            response = result
            loaded = key
        } catch {
            guard !Task.isCancelled, ticket == request else { return }
            failed = true
        }
    }
}

private enum TimingMeasure: String, CaseIterable {
    case listings, share = "sold_share", hammer, days
    var title: String {
        switch self {
        case .listings: "Listings"
        case .share: "Share sold"
        case .hammer: "Median hammer (USD)"
        case .days: "Median days to sale"
        }
    }
    func format(_ value: Double?) -> String {
        guard let value else { return "—" }
        if self == .hammer { return value.formatted(.currency(code: "USD").precision(.fractionLength(0))) }
        let number = value.formatted(.number.precision(.fractionLength(0...1)))
        return self == .share ? number + "%" : number
    }
}

private struct TimingRequest: Encodable, Equatable {
    let p_query: [String: String]
    let p_grain: String
    let p_clock: String
    let p_source: String?
    let p_metric: String
    let p_bucket: Int?
    let p_offset: Int
    let p_snapshot: String?
}
private struct TimingLoad: Equatable {
    let request: TimingRequest
    let revision: Int
}
private struct TimingReply: Decodable {
    let status: String
    let sources: [String]?
    let buckets: [TimingBucket]?
    let records: [TimingRecord]?
    let total: Int?
    let as_of: String?
    let next_offset: Int?
    let snapshot: String?
}
private struct TimingBucket: Decodable {
    let bucket, listings, known, priced, timed: Int
    let sold_share, hammer, days: Double?
    func value(_ metric: TimingMeasure) -> Double? {
        switch metric {
        case .listings: Double(listings)
        case .share: sold_share
        case .hammer: hammer
        case .days: days
        }
    }
    func support(_ metric: TimingMeasure) -> Int {
        switch metric {
        case .listings: listings
        case .share: known
        case .hammer: priced
        case .days: timed
        }
    }
}
private struct TimingRecord: Decodable, Identifiable {
    let id: UUID
    let title, source, listing_url: String
    let group_day, outcome: String?
    let days_to_sale, hammer_usd: Double?
}
