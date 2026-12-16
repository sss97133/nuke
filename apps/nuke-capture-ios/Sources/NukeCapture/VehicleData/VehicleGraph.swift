// VehicleGraph.swift — the Postgres groups behind one car, drawn as groups (Duo step 3).
//
// The data side of the split reads three live functions, each once per car or cohort (VehicleGraphReads):
//   vehicle_graph_edges(p_vehicle_id)                  this car's keys and edges: observations by source and
//                                                      kind, timeline events by type, the organizations it
//                                                      passed through, ownership COUNTS, contributors
//   cohort_sellers(p_make, p_model, p_year, p_limit)   who sells this year/make/model, one row per
//                                                      organization and role (never summed across roles)
//   vehicle_cohort_field_coverage(p_make, p_model, p_year)  how well the cohort is backed (VehicleDataPage)
// The overview draws each group as proportional blocks or count tiles; a group's rows open as a page in
// the pane (wide) or pushed (compact). Each datum is drawn in one place: the overview shows shape and
// counts, the group page shows the rows behind them. No logos or drawn marks, no sheets.
//
// Ownership and contribution are different things and never share a number: owners are title-holder
// records, counted and never named; contributors are the public people who commented on its listings.

import SwiftUI

// MARK: - Reads

struct VehicleGraphEdges: Decodable, Equatable {
    struct Source: Decodable, Equatable {
        let slug: String
        let name: String?
        let kind: String
        let n: Int
        let latest: String?
    }
    struct Event: Decodable, Equatable {
        let event_type: String
        let n: Int
        let first_at: String?
        let last_at: String?
    }
    struct Organization: Decodable, Equatable {
        let id: String
        let name: String?
        let relationship_type: String?
        let status: String?
    }
    struct Owners: Decodable, Equatable {
        let n: Int
        let current_n: Int
        let verified_n: Int
    }
    struct Contributor: Decodable, Equatable {
        let username: String
        let n: Int
        let latest: String?
    }
    struct Contributors: Decodable, Equatable {
        let n: Int
        let comments: Int
        let top: [Contributor]
    }

    let sources: [Source]
    let events: [Event]
    let organizations: [Organization]
    let owners: Owners
    let contributors: Contributors

    private enum CodingKeys: String, CodingKey { case sources, events, organizations, owners, contributors }

    init(sources: [Source], events: [Event], organizations: [Organization], owners: Owners, contributors: Contributors) {
        self.sources = sources
        self.events = events
        self.organizations = organizations
        self.owners = owners
        self.contributors = contributors
    }

    /// A missing group decodes as empty: the function returns every key, but a partial answer must not
    /// blank the whole page.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sources = try c.decodeIfPresent([Source].self, forKey: .sources) ?? []
        events = try c.decodeIfPresent([Event].self, forKey: .events) ?? []
        organizations = try c.decodeIfPresent([Organization].self, forKey: .organizations) ?? []
        owners = try c.decodeIfPresent(Owners.self, forKey: .owners) ?? Owners(n: 0, current_n: 0, verified_n: 0)
        contributors = try c.decodeIfPresent(Contributors.self, forKey: .contributors)
            ?? Contributors(n: 0, comments: 0, top: [])
    }
}

/// One row of cohort_sellers: one organization in one role.
struct CohortSeller: Decodable, Equatable {
    let organization_id: String
    let name: String?
    let relationship_type: String?
    let vehicles: Int
    let sold: Int
    let median_price: Double?

    private enum CodingKeys: String, CodingKey { case organization_id, name, relationship_type, vehicles, sold, median_price }

    init(organization_id: String, name: String?, relationship_type: String?, vehicles: Int, sold: Int, median_price: Double?) {
        self.organization_id = organization_id
        self.name = name
        self.relationship_type = relationship_type
        self.vehicles = vehicles
        self.sold = sold
        self.median_price = median_price
    }

    /// bigint and numeric can arrive as numbers or strings depending on the PostgREST path.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        organization_id = try c.decode(String.self, forKey: .organization_id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        relationship_type = try c.decodeIfPresent(String.self, forKey: .relationship_type)
        vehicles = Int(Self.number(c, .vehicles) ?? 0)
        sold = Int(Self.number(c, .sold) ?? 0)
        median_price = Self.number(c, .median_price)
    }

    private static func number(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let d = try? c.decodeIfPresent(Double.self, forKey: key) { return d }
        if let s = try? c.decodeIfPresent(String.self, forKey: key) { return Double(s) }
        return nil
    }
}

/// Each read happens once per car (or cohort) per session: the overview and the group pages share it,
/// and two views asking at once share one request. A failed read is forgotten so "Try again" reads again.
@MainActor
final class VehicleGraphReads {
    static let shared = VehicleGraphReads()

    /// One in-flight or finished read per key ("edges|id", "sellers|cohort", "coverage|cohort").
    private var reads: [String: Task<Any, Error>] = [:]

    private struct EdgesParams: Encodable { let p_vehicle_id: String }
    private struct CohortParams: Encodable { let p_make: String; let p_model: String; let p_year: Int? }
    private struct SellersParams: Encodable { let p_make: String; let p_model: String; let p_year: Int?; let p_limit: Int }

    nonisolated static let sellerLimit = 50

    nonisolated static func cohortKey(make: String, model: String, year: Int?) -> String {
        "\(make.lowercased())|\(model.lowercased())|\(year.map(String.init) ?? "*")"
    }

    /// nil = the function answered NULL: the car isn't public or live.
    func edges(_ vehicleId: String) async throws -> VehicleGraphEdges? {
        let key = vehicleId.lowercased()
        return try await shared("edges|" + key) {
            let res = try await SupabaseService.client
                .rpc("vehicle_graph_edges", params: EdgesParams(p_vehicle_id: key)).execute()
            return try VehicleGraphGroups.decodeEdges(res.data)
        }
    }

    func sellers(make: String, model: String, year: Int?) async throws -> [CohortSeller] {
        try await shared("sellers|" + Self.cohortKey(make: make, model: model, year: year)) {
            try await SupabaseService.client
                .rpc("cohort_sellers", params: SellersParams(p_make: make, p_model: model, p_year: year, p_limit: Self.sellerLimit))
                .execute().value
        }
    }

    func coverage(make: String, model: String, year: Int?) async throws -> CohortCoverage {
        try await shared("coverage|" + Self.cohortKey(make: make, model: model, year: year)) {
            try await SupabaseService.client
                .rpc("vehicle_cohort_field_coverage", params: CohortParams(p_make: make, p_model: model, p_year: year))
                .execute().value
        }
    }

    private func shared<T>(_ key: String, _ read: @escaping @MainActor () async throws -> T) async throws -> T {
        let task: Task<Any, Error>
        if let running = reads[key] {
            task = running
        } else {
            if reads.count > 96 { reads.removeAll() }
            task = Task { @MainActor in try await read() as Any }
            reads[key] = task
        }
        do {
            guard let value = try await task.value as? T else { throw CancellationError() }
            return value
        } catch {
            if reads[key] == task { reads[key] = nil }
            throw error
        }
    }
}

// MARK: - Grouping (pure, unit-tested)

enum VehicleDataGroup: String, CaseIterable {
    /// This car's observations by source and kind.
    case sources
    /// Timeline events by type.
    case timeline
    /// Organizations this car passed through.
    case organizations
    /// Ownership counts beside contributors: two groups, one page.
    case people
    /// Who sells this year/make/model.
    case sellers

    var title: String {
        switch self {
        case .sources: return "Data keys"
        case .timeline: return "Timeline"
        case .organizations: return "Organizations"
        case .people: return "Ownership and contribution"
        case .sellers: return "Who sells this cohort"
        }
    }
}

enum VehicleGraphGroups {
    /// One source's observations on this car, its kinds under it.
    struct SourceKey: Equatable, Identifiable {
        let slug: String
        let name: String
        let rows: Int
        let kinds: [(kind: String, n: Int, latest: String?)]
        let latest: String?
        var id: String { slug }

        static func == (a: Self, b: Self) -> Bool {
            a.slug == b.slug && a.name == b.name && a.rows == b.rows && a.latest == b.latest
                && a.kinds.map(\.kind) == b.kinds.map(\.kind) && a.kinds.map(\.n) == b.kinds.map(\.n)
        }
    }

    /// One segment of a proportional strip.
    struct Segment: Equatable, Identifiable {
        let id: String
        let label: String
        let n: Int
        /// The folded tail ("3 more"): drawn in the secondary tint.
        let isRest: Bool
    }

    /// One organization in the cohort, each role its own row (roles overlap, so they are never summed).
    struct SellerGroup: Equatable, Identifiable {
        struct Role: Equatable { let role: String; let vehicles: Int; let sold: Int; let median: Double? }
        let id: String
        let name: String
        let roles: [Role]
        /// The largest single role, the bar's length.
        var lead: Int { roles.map(\.vehicles).max() ?? 0 }
    }

    static func decodeEdges(_ data: Data) throws -> VehicleGraphEdges? {
        let trimmed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "null" { return nil }
        return try JSONDecoder().decode(VehicleGraphEdges.self, from: data)
    }

    /// Sources by slug, biggest first; kinds biggest first inside each.
    static func sourceKeys(_ sources: [VehicleGraphEdges.Source]) -> [SourceKey] {
        var order: [String] = []
        var bySlug: [String: [VehicleGraphEdges.Source]] = [:]
        for s in sources {
            if bySlug[s.slug] == nil { order.append(s.slug) }
            bySlug[s.slug, default: []].append(s)
        }
        return order.compactMap { slug -> SourceKey? in
            guard let rows = bySlug[slug] else { return nil }
            let kinds = rows.sorted { $0.n != $1.n ? $0.n > $1.n : $0.kind < $1.kind }
                .map { (kind: $0.kind, n: $0.n, latest: $0.latest) }
            let name = rows.compactMap(\.name).first(where: { !$0.isEmpty }) ?? sourceName(slug)
            return SourceKey(slug: slug, name: name, rows: rows.reduce(0) { $0 + $1.n },
                             kinds: kinds, latest: rows.compactMap(\.latest).max())
        }
        .sorted { $0.rows != $1.rows ? $0.rows > $1.rows : $0.name < $1.name }
    }

    /// The first `max - 1` items as their own segments and the rest folded into one, so a long tail stays
    /// one honest block instead of slivers.
    static func segments(_ items: [(id: String, label: String, n: Int)], max: Int = 5) -> [Segment] {
        let positive = items.filter { $0.n > 0 }
        guard positive.count > max else {
            return positive.map { Segment(id: $0.id, label: $0.label, n: $0.n, isRest: false) }
        }
        let head = positive.prefix(max - 1).map { Segment(id: $0.id, label: $0.label, n: $0.n, isRest: false) }
        let tail = positive.dropFirst(max - 1)
        return head + [Segment(id: "rest", label: "\(tail.count) more", n: tail.reduce(0) { $0 + $1.n }, isRest: true)]
    }

    /// Each count's share of the strip. A non-zero count never draws thinner than `floor`, so one row
    /// beside ten thousand is still a visible block; the shares always sum to 1.
    static func shares(_ counts: [Int], floor: Double = 0.04) -> [Double] {
        let total = counts.reduce(0) { $0 + Swift.max($1, 0) }
        guard total > 0 else { return counts.map { _ in 0 } }
        let raw = counts.map { Double(Swift.max($0, 0)) / Double(total) }
        let small = raw.indices.filter { raw[$0] > 0 && raw[$0] < floor }
        let fixed = Double(small.count) * floor
        guard fixed < 1 else {
            let positive = raw.filter { $0 > 0 }.count
            return raw.map { $0 > 0 ? 1 / Double(positive) : 0 }
        }
        let bigSum = raw.indices.filter { !small.contains($0) }.reduce(0.0) { $0 + raw[$1] }
        return raw.indices.map { i in
            if raw[i] == 0 { return 0 }
            if small.contains(i) { return floor }
            return raw[i] / bigSum * (1 - fixed)
        }
    }

    /// Timeline events, most frequent first.
    static func timeline(_ events: [VehicleGraphEdges.Event]) -> [VehicleGraphEdges.Event] {
        events.sorted { $0.n != $1.n ? $0.n > $1.n : $0.event_type < $1.event_type }
    }

    static func eventRows(_ events: [VehicleGraphEdges.Event]) -> Int { events.reduce(0) { $0 + $1.n } }

    /// cohort_sellers rows grouped by organization, in the order the function ranked them (most vehicles
    /// in any one role first). Rows with no vehicles are dropped.
    static func sellerGroups(_ rows: [CohortSeller]) -> [SellerGroup] {
        var order: [String] = []
        var by: [String: (name: String, roles: [SellerGroup.Role])] = [:]
        for r in rows where r.vehicles > 0 {
            if by[r.organization_id] == nil {
                order.append(r.organization_id)
                by[r.organization_id] = (r.name.flatMap { $0.isEmpty ? nil : $0 } ?? "Unnamed organization", [])
            }
            by[r.organization_id]?.roles.append(.init(role: r.relationship_type ?? "listed", vehicles: r.vehicles,
                                                      sold: r.sold, median: r.median_price))
        }
        return order.compactMap { id in
            guard let g = by[id] else { return nil }
            return SellerGroup(id: id, name: g.name, roles: g.roles.sorted { $0.vehicles > $1.vehicles })
        }
        .sorted { $0.lead != $1.lead ? $0.lead > $1.lead : $0.name < $1.name }
    }

    /// The organization's role, in words. These are dealing roles, never ownership.
    static func roleWord(_ relationship: String?) -> String {
        switch relationship ?? "" {
        case "consigner": return "Consigned"
        case "sold_by": return "Sold by"
        case "auction_platform": return "Auction platform"
        case "supplier_inventory": return "Dealer inventory"
        case "": return "Listed"
        default: return words(relationship ?? "")
        }
    }

    /// A source slug in words: the app's known name, else the slug title-cased ("classic-driver" → "Classic
    /// Driver"), so two unknown sources never share the generic label.
    static func sourceName(_ slug: String) -> String {
        let known = EvidenceWords.source(label: nil, slug: slug)
        if known != EvidenceWords.source(label: nil, slug: nil) { return known }
        let parts = slug.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
        guard !parts.isEmpty else { return known }
        return parts.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// "auction_reserve_not_met" → "Auction reserve not met".
    static func words(_ snake: String) -> String {
        let s = snake.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        guard let first = s.first else { return snake }
        return first.uppercased() + s.dropFirst()
    }

    /// Ownership, in counts only: owners are never named.
    static func ownershipLine(_ o: VehicleGraphEdges.Owners) -> String {
        guard o.n > 0 else { return "No ownership records" }
        return "\(NukeDisplay.count(o.n, "ownership record")) · \(o.current_n.formatted()) current · \(o.verified_n.formatted()) verified"
    }

    /// Contribution: the public people who commented, and how much.
    static func contributionLine(_ c: VehicleGraphEdges.Contributors) -> String {
        guard c.n > 0 else { return "No public comments" }
        return "\(NukeDisplay.count(c.n, "person", "people")) · \(NukeDisplay.count(c.comments, "comment"))"
    }

    /// "2026-09-29T…" or "2026-09-29" → "Sep 29, 2026".
    static func day(_ raw: String?) -> String? {
        guard let raw, raw.count >= 10 else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: String(raw.prefix(10))) else { return nil }
        return d.formatted(.dateTime.month(.abbreviated).day().year())
    }
}

// MARK: - Drawing

/// A group as proportional blocks: one rounded block per segment, accent tint stepping down, the folded
/// tail in the secondary fill. Text legend underneath carries the names and counts.
struct GroupStrip: View {
    let segments: [VehicleGraphGroups.Segment]
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 14

    static func opacity(_ index: Int) -> Double { [1.0, 0.7, 0.48, 0.32, 0.2][min(index, 4)] }

    var body: some View {
        let shares = VehicleGraphGroups.shares(segments.map(\.n))
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            GeometryReader { geo in
                let gaps = CGFloat(max(segments.count - 1, 0)) * 2
                HStack(spacing: 2) {
                    ForEach(Array(segments.enumerated()), id: \.element.id) { i, s in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(s.isRest ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Color.accentColor.opacity(Self.opacity(i))))
                            .frame(width: max((geo.size.width - gaps) * shares[i], 2))
                    }
                }
            }
            .frame(height: height)
            .accessibilityHidden(true)
            ForEach(Array(segments.enumerated()), id: \.element.id) { i, s in
                HStack(spacing: NukeSpace.sm) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(s.isRest ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Color.accentColor.opacity(Self.opacity(i))))
                        .frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                    Text(s.label).font(.caption).lineLimit(1)
                    Spacer(minLength: NukeSpace.sm)
                    Text(s.n.formatted()).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A bar whose length is `n` over `of`: used for one role or one person against the group's largest.
struct GroupBar: View {
    let n: Int
    let of: Int
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(Color.accentColor)
                    .frame(width: max(geo.size.width * CGFloat(n) / CGFloat(max(of, 1)), height))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The quiet footer naming the read, as the coverage card does.
struct ReadFooter: View {
    let text: String
    var body: some View {
        Text(text).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
    }
}

/// A row that opens a group page.
private struct OpenGroupRow: View {
    let vehicleId: String
    let group: VehicleDataGroup
    let label: String

    var body: some View {
        VehicleFieldButton(route: VehicleFieldRoute(vehicleId: vehicleId, kind: .group(group))) {
            HStack {
                Text(label).font(.subheadline)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("vehicle-data-open.\(group.rawValue)")
    }
}

/// Loads this car's edges once; the overview's two cards and every group page use it.
struct VehicleEdgesLoader<Content: View>: View {
    let vehicleId: String
    @ViewBuilder let content: (VehicleGraphEdges) -> Content
    private enum Phase { case loading, ready(VehicleGraphEdges), notPublic, failed }
    @State private var phase: Phase = .loading

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, minHeight: 60)
            case .notPublic:
                NeedsDataLine(text: "This car isn’t public yet, so its keys and edges aren’t shown.").nukeCard()
            case .failed:
                VStack(alignment: .leading, spacing: NukeSpace.sm) {
                    NeedsDataLine(text: "Keys and edges didn’t load.")
                    Button("Try again") { Task { await load() } }.buttonStyle(.glass)
                }
                .nukeCard()
            case .ready(let e):
                content(e)
            }
        }
        .task(id: vehicleId) { await load() }
    }

    private func load() async {
        phase = .loading
        do {
            let e = try await VehicleGraphReads.shared.edges(vehicleId)
            guard !Task.isCancelled else { return }
            phase = e.map { .ready($0) } ?? .notPublic
        } catch {
            guard !Task.isCancelled else { return }
            NSLog("NukeCapture vehicle_graph_edges failed: %@", String(describing: error))
            phase = .failed
        }
    }
}

/// Data keys: this car's observations as one strip, by source.
struct VehicleKeysCard: View {
    let vehicleId: String
    let edges: VehicleGraphEdges

    var body: some View {
        let keys = VehicleGraphGroups.sourceKeys(edges.sources)
        let rows = keys.reduce(0) { $0 + $1.rows }
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Data keys").font(.subheadline.weight(.semibold))
                Spacer()
                Text(NukeDisplay.count(rows, "observation")).font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if keys.isEmpty {
                NeedsDataLine(text: "No observations on this car yet.")
            } else {
                GroupStrip(segments: VehicleGraphGroups.segments(keys.map { (id: $0.slug, label: $0.name, n: $0.rows) }))
                OpenGroupRow(vehicleId: vehicleId, group: .sources,
                             label: "By source and kind")
            }
            ReadFooter(text: "vehicle_graph_edges · vehicle_observations")
        }
        .nukeCard()
        // A container id, so the tiles and rows inside keep their own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle-data-keys")
    }
}

/// Edges: the timeline, the organizations, and ownership beside contribution, as count tiles.
struct VehicleEdgesCard: View {
    let vehicleId: String
    let edges: VehicleGraphEdges
    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            Text("Edges").font(.subheadline.weight(.semibold))
            // Two rows: what happened to the car, then who holds it beside who worked on its record.
            Grid(alignment: .topLeading, horizontalSpacing: NukeSpace.sm, verticalSpacing: NukeSpace.sm) {
                GridRow {
                    tile(.timeline, "Timeline", "calendar", VehicleGraphGroups.eventRows(edges.events),
                         NukeDisplay.count(edges.events.count, "type"))
                    tile(.organizations, "Organizations", "building.2", edges.organizations.count,
                         edges.organizations.isEmpty ? "none recorded" : "dealing roles")
                }
                GridRow {
                    tile(.people, "Ownership", "key", edges.owners.n,
                         edges.owners.n == 0 ? "no records" : "\(edges.owners.verified_n) verified", id: "ownership")
                    tile(.people, "Contribution", "text.bubble", edges.contributors.n,
                         NukeDisplay.count(edges.contributors.comments, "comment"), id: "contribution")
                }
            }
            Text("Ownership counts title-holder records and never names them. Contribution is the public people who commented on its listings.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ReadFooter(text: "vehicle_graph_edges · events, organizations, ownerships, comments")
        }
        .nukeCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle-data-edges")
    }

    private func tile(_ group: VehicleDataGroup, _ label: String, _ symbol: String, _ n: Int, _ detail: String,
                      id: String? = nil) -> some View {
        VehicleFieldButton(route: VehicleFieldRoute(vehicleId: vehicleId, kind: .group(group))) {
            VStack(alignment: .leading, spacing: 2) {
                Label(label, systemImage: symbol).font(.caption).foregroundStyle(.secondary)
                Text(n.formatted()).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(.primary)
                Text(detail).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NukeSpace.md)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vehicle-data-edge.\(id ?? group.rawValue)")
    }
}

/// Who sells this cohort: each organization's biggest role as a bar against the leader.
struct CohortSellersCard: View {
    let vehicleId: String
    let make: String
    let model: String
    let year: Int?
    static let shown = 4

    var body: some View {
        CohortSellersLoader(make: make, model: model, year: year) { groups in
            let lead = groups.first?.lead ?? 0
            VStack(alignment: .leading, spacing: NukeSpace.sm) {
                Text("Who sells this cohort").font(.subheadline.weight(.semibold))
                if groups.isEmpty {
                    NeedsDataLine(text: "No organization has sold or listed this cohort.")
                } else {
                    ForEach(groups.prefix(Self.shown)) { g in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(g.name).font(.caption).lineLimit(1)
                                Spacer()
                                Text(NukeDisplay.count(g.lead, "car")).font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            GroupBar(n: g.lead, of: lead)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    OpenGroupRow(vehicleId: vehicleId, group: .sellers,
                                 label: groups.count > Self.shown ? "All \(groups.count) sellers, by role" : "By role")
                }
                ReadFooter(text: "cohort_sellers · organization_vehicles")
            }
            .nukeCard()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle-data-sellers")
    }
}

struct CohortSellersLoader<Content: View>: View {
    let make: String
    let model: String
    let year: Int?
    @ViewBuilder let content: ([VehicleGraphGroups.SellerGroup]) -> Content
    private enum Phase { case loading, ready([VehicleGraphGroups.SellerGroup]), failed }
    @State private var phase: Phase = .loading

    var body: some View {
        Group {
            switch phase {
            case .loading: ProgressView().frame(maxWidth: .infinity, minHeight: 60)
            case .failed:
                VStack(alignment: .leading, spacing: NukeSpace.sm) {
                    NeedsDataLine(text: "Sellers didn’t load.")
                    Button("Try again") { Task { await load() } }.buttonStyle(.glass)
                }
                .nukeCard()
            case .ready(let g): content(g)
            }
        }
        .task(id: VehicleGraphReads.cohortKey(make: make, model: model, year: year)) { await load() }
    }

    private func load() async {
        phase = .loading
        do {
            let rows = try await VehicleGraphReads.shared.sellers(make: make, model: model, year: year)
            guard !Task.isCancelled else { return }
            phase = .ready(VehicleGraphGroups.sellerGroups(rows))
        } catch {
            guard !Task.isCancelled else { return }
            NSLog("NukeCapture cohort_sellers failed: %@", String(describing: error))
            phase = .failed
        }
    }
}

// MARK: - Group pages

/// One group opened out: the rows behind the overview's blocks and tiles.
struct VehicleDataGroupPage: View {
    let vehicleId: String
    let group: VehicleDataGroup
    @Environment(\.vehicleFieldContext) private var context

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.md) {
                switch group {
                case .sellers:
                    if let make = context?.make, !make.isEmpty, let model = context?.model, !model.isEmpty {
                        CohortSellersLoader(make: make, model: model, year: context?.year) { SellersRows(groups: $0) }
                    } else {
                        NeedsDataLine(text: "This record has no make and model yet, so it has no cohort.").nukeCard()
                    }
                default:
                    VehicleEdgesLoader(vehicleId: vehicleId) { edges in
                        switch group {
                        case .sources: SourcesRows(keys: VehicleGraphGroups.sourceKeys(edges.sources))
                        case .timeline: TimelineRows(events: VehicleGraphGroups.timeline(edges.events))
                        case .organizations: OrganizationRows(orgs: edges.organizations)
                        default: PeopleRows(owners: edges.owners, contributors: edges.contributors)
                        }
                    }
                }
            }
            .padding(.vertical, NukeSpace.lg)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .vehiclePageTitle(group.title)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle-data-group.\(group.rawValue)")
    }
}

private struct CountRow: View {
    let title: String
    let detail: String?
    let count: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: NukeSpace.sm)
            Text(count).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

private struct SourcesRows: View {
    let keys: [VehicleGraphGroups.SourceKey]
    var body: some View {
        if keys.isEmpty { NeedsDataLine(text: "No observations on this car yet.").nukeCard() }
        ForEach(keys) { k in
            VStack(alignment: .leading, spacing: NukeSpace.xs) {
                Text(k.name).font(.subheadline.weight(.semibold))
                ForEach(k.kinds, id: \.kind) { kind in
                    CountRow(title: VehicleGraphGroups.words(kind.kind),
                             detail: VehicleGraphGroups.day(kind.latest).map { "latest \($0)" },
                             count: kind.n.formatted())
                }
            }
            .nukeCard()
        }
    }
}

private struct TimelineRows: View {
    let events: [VehicleGraphEdges.Event]
    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.xs) {
            if events.isEmpty { NeedsDataLine(text: "No timeline events on this car yet.") }
            ForEach(events, id: \.event_type) { e in
                let first = VehicleGraphGroups.day(e.first_at)
                let last = VehicleGraphGroups.day(e.last_at)
                CountRow(title: VehicleGraphGroups.words(e.event_type),
                         detail: first == last ? first : [first, last].compactMap { $0 }.joined(separator: " – "),
                         count: e.n.formatted())
            }
            ReadFooter(text: "vehicle_graph_edges · timeline_events")
        }
        .nukeCard()
    }
}

private struct OrganizationRows: View {
    let orgs: [VehicleGraphEdges.Organization]
    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.xs) {
            if orgs.isEmpty { NeedsDataLine(text: "No organization is recorded with this car.") }
            ForEach(Array(orgs.enumerated()), id: \.offset) { _, o in
                CountRow(title: o.name ?? "Unnamed organization",
                         detail: o.status.map { VehicleGraphGroups.words($0) },
                         count: VehicleGraphGroups.roleWord(o.relationship_type))
            }
            Text("These are dealing roles (consigned, sold, listed), not ownership.")
                .font(.caption).foregroundStyle(.secondary)
            ReadFooter(text: "vehicle_graph_edges · organization_vehicles")
        }
        .nukeCard()
    }
}

private struct PeopleRows: View {
    let owners: VehicleGraphEdges.Owners
    let contributors: VehicleGraphEdges.Contributors

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.xs) {
            Label("Ownership", systemImage: "key").font(.subheadline.weight(.semibold))
            Text(VehicleGraphGroups.ownershipLine(owners)).font(.system(.footnote, design: .monospaced))
            Text("Owners are counted, never named.").font(.caption).foregroundStyle(.secondary)
            ReadFooter(text: "vehicle_graph_edges · vehicle_ownerships")
        }
        .nukeCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle-data-ownership")
        VStack(alignment: .leading, spacing: NukeSpace.xs) {
            Label("Contribution", systemImage: "text.bubble").font(.subheadline.weight(.semibold))
            Text(VehicleGraphGroups.contributionLine(contributors)).font(.system(.footnote, design: .monospaced))
            let lead = contributors.top.map(\.n).max() ?? 0
            ForEach(contributors.top, id: \.username) { p in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("@" + p.username).font(.caption).lineLimit(1)
                        Spacer()
                        Text(NukeDisplay.count(p.n, "comment")).font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    GroupBar(n: p.n, of: lead)
                }
                .accessibilityElement(children: .combine)
            }
            if contributors.n > contributors.top.count {
                Text("Top \(contributors.top.count) of \(contributors.n.formatted())").font(.caption).foregroundStyle(.secondary)
            }
            Text("Commenting is contribution, not ownership.").font(.caption).foregroundStyle(.secondary)
            ReadFooter(text: "vehicle_graph_edges · auction_comments")
        }
        .nukeCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle-data-contribution")
    }
}

private struct SellersRows: View {
    let groups: [VehicleGraphGroups.SellerGroup]
    var body: some View {
        if groups.isEmpty { NeedsDataLine(text: "No organization has sold or listed this cohort.").nukeCard() }
        ForEach(groups) { g in
            VStack(alignment: .leading, spacing: NukeSpace.xs) {
                Text(g.name).font(.subheadline.weight(.semibold))
                ForEach(g.roles, id: \.role) { r in
                    CountRow(title: VehicleGraphGroups.roleWord(r.role),
                             detail: [NukeDisplay.count(r.sold, "sold", "sold"),
                                      NukeDisplay.money(r.median).map { "median \($0)" }]
                                .compactMap { $0 }.joined(separator: " · "),
                             count: NukeDisplay.count(r.vehicles, "car"))
                }
            }
            .nukeCard()
        }
        if !groups.isEmpty {
            Text("A car can pass through one organization in more than one role, so roles are not added up.")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, NukeSpace.xl)
        }
    }
}
