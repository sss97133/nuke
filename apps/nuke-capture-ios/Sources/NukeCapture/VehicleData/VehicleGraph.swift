// VehicleGraph.swift — the car as the keys and edges Postgres holds around it, and the folds behind each
// (iPhone Duo phase 3).
//
// One graph: this car at the center; every record group it connects to is a node sized by its row count
// (sources, timeline events, organizations, people, comparables, cohort, art). A node opens its fold as
// the next page of the trail (the split's data pane on the open Duo, a pushed page folded), and each fold
// opens deeper aggregates: Cohort → a year → that year's recorded sales → the organizations selling them.
//
// Reads: vehicle_graph_edges (PENDING migration) carries every group exactly. Until it ships the graph
// draws what it can read directly, as bounded samples labelled so, and says "Needs data" for the rest
// (organizations aren't readable signed out).

import SwiftUI
import Supabase

// ─── Folds: the pages a node opens ─────────────────────────────────────────────

enum GraphFold: Hashable {
    case sources
    case source(id: String?, slug: String, name: String, kind: String)
    case events
    case organizations
    case people
    case person(username: String)
    case cohort
    case cohortYear(Int)
    case art

    var key: String {
        switch self {
        case .sources: return "sources"
        case .source(let id, let slug, _, let kind): return "source:\(id ?? slug):\(kind)"
        case .events: return "events"
        case .organizations: return "organizations"
        case .people: return "people"
        case .person(let u): return "person:" + u   // handles are case-sensitive in auction_comments
        case .cohort: return "cohort"
        case .cohortYear(let y): return "cohort:\(y)"
        case .art: return "art"
        }
    }

    var title: String {
        switch self {
        case .sources: return "Sources"
        case .source(_, _, let name, let kind): return "\(name) · \(kind.replacingOccurrences(of: "_", with: " "))"
        case .events: return "Timeline"
        case .organizations: return "Organizations"
        case .people: return "People"
        case .person(let u): return "@" + u
        case .cohort: return "Cohort"
        case .cohortYear(let y): return "\(y) sales"
        case .art: return "Art"
        }
    }
}

extension GraphFold {
    /// The inverse of `key` for the folds a link or the screenshot loop can name.
    init?(key: String) {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        switch (parts.first ?? "", parts.count > 1 ? parts[1] : nil) {
        case ("sources", nil): self = .sources
        case ("events", nil): self = .events
        case ("organizations", nil): self = .organizations
        case ("people", nil): self = .people
        case ("cohort", nil): self = .cohort
        case ("art", nil): self = .art
        case ("cohort", let y?): guard let year = Int(y) else { return nil }; self = .cohortYear(year)
        case ("person", let u?): guard !u.isEmpty else { return nil }; self = .person(username: u)
        default: return nil
        }
    }

    /// "overview,cohort,cohort:1965" → the route kinds of that trail (unknown steps dropped).
    static func debugTrail(_ chain: String) -> [VehicleFieldRoute.Kind] {
        chain.split(separator: ",").compactMap { step -> VehicleFieldRoute.Kind? in
            let s = step.trimmingCharacters(in: .whitespaces)
            if s == "overview" { return .overview }
            return GraphFold(key: s).map { .graph($0) }
        }
    }
}

// ─── The edges ────────────────────────────────────────────────────────────────

struct VehicleGraphEdges: Decodable, Equatable {
    struct Source: Decodable, Equatable, Hashable {
        let source_id: String?
        let slug: String
        let name: String
        let kind: String
        let n: Int
        let latest: String?
    }
    struct Event: Decodable, Equatable { let event_type: String; let n: Int; let first_at: String?; let last_at: String? }
    struct Org: Decodable, Equatable {
        let id: String
        let name: String?
        let logo_url: String?
        let slug: String?
        let relationship_type: String?
        let status: String?
        let sale_date: String?
        let sale_price: Double?
    }
    struct Owners: Decodable, Equatable { let n: Int; let current_n: Int; let verified_n: Int }
    struct Contributor: Decodable, Equatable { let username: String; let n: Int; let latest: String? }
    struct Contributors: Decodable, Equatable { let n: Int; let comments: Int; let top: [Contributor] }

    var sources: [Source]
    var events: [Event]
    /// nil = not readable here (signed out, until the aggregate ships).
    var organizations: [Org]?
    var owners: Owners?
    var contributors: Contributors?

    var sourceRows: Int { sources.reduce(0) { $0 + $1.n } }
    var eventRows: Int { events.reduce(0) { $0 + $1.n } }
    var people: Int { (owners?.n ?? 0) + (contributors?.n ?? 0) }
}

enum GraphBasis: Equatable {
    /// vehicle_graph_edges answered: every count is exact.
    case exact
    /// DEBUG screenshot preview: the pending aggregate's output, run read-only against production.
    case preview
    /// Direct table reads, each capped; a capped group says so.
    case sample(capped: Set<String>)

    var line: String {
        switch self {
        case .exact: return "vehicle_graph_edges"
        case .preview: return "Preview · vehicle_graph_edges (pending), run read-only"
        case .sample(let c): return c.isEmpty ? "Direct reads" : "Direct reads · first 1,000 rows of " + c.sorted().joined(separator: ", ")
        }
    }
}

@MainActor
final class VehicleGraphStore {
    static let shared = VehicleGraphStore()
    private var cache: [String: (VehicleGraphEdges, GraphBasis)] = [:]
    private var aggregateLive = true
    static let cap = 1000

    func edges(for vehicleId: String) async -> (VehicleGraphEdges, GraphBasis)? {
        let key = vehicleId.lowercased()
        if let hit = cache[key] { return hit }
        var out: (VehicleGraphEdges, GraphBasis)?
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["NUKE_DEBUG_PENDING_DIR"],
           let data = FileManager.default.contents(atPath: "\(dir)/vehicle_graph_edges.\(key).json"),
           let e = try? JSONDecoder().decode(VehicleGraphEdges.self, from: data) {
            out = (e, .preview)
        }
        #endif
        if out == nil, aggregateLive {
            do {
                let res = try await SupabaseService.client
                    .rpc("vehicle_graph_edges", params: ["p_vehicle_id": key]).execute()
                if let e = try? JSONDecoder().decode(VehicleGraphEdges.self, from: res.data) { out = (e, .exact) }
            } catch {
                let t = String(describing: error)
                if t.contains("PGRST202") || t.contains("Could not find the function") { aggregateLive = false }
            }
        }
        if out == nil { out = await direct(key) }
        if let out { cache[key] = out }
        return out
    }

    /// What a client can read itself, capped, until the aggregate ships.
    private func direct(_ id: String) async -> (VehicleGraphEdges, GraphBasis)? {
        let db = SupabaseService.client
        var capped = Set<String>()
        struct Obs: Decodable { let source_id: String?; let kind: String?; let observed_at: String? }
        struct Src: Decodable { let id: String; let slug: String?; let display_name: String? }
        struct Ev: Decodable { let event_type: String?; let event_date: String? }
        struct Com: Decodable { let author_username: String?; let posted_at: String? }
        struct Own: Decodable { let is_current: Bool?; let verification_id: String?; let superseded_at: String? }
        struct OV: Decodable {
            let organization_id: String; let relationship_type: String?; let status: String?
            let sale_date: String?; let sale_price: Double?; let hidden_from_public: Bool?
        }
        struct O: Decodable { let id: String; let business_name: String?; let logo_url: String?; let slug: String? }

        let obs: [Obs] = (try? await db.from("vehicle_observations").select("source_id,kind,observed_at")
            .eq("vehicle_id", value: id).limit(Self.cap).execute().value) ?? []
        if obs.count >= Self.cap { capped.insert("observations") }
        let srcIds = Array(Set(obs.compactMap(\.source_id)))
        let srcs: [Src] = srcIds.isEmpty ? [] : ((try? await db.from("observation_sources").select("id,slug,display_name")
            .in("id", values: srcIds).execute().value) ?? [])
        let srcBy = Dictionary(srcs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var groups: [String: VehicleGraphEdges.Source] = [:]
        for o in obs {
            let s = o.source_id.flatMap { srcBy[$0] }
            let slug = s?.slug ?? "source"
            let k = "\(o.source_id ?? "-")|\(o.kind ?? "observation")"
            let prev = groups[k]
            let latest = [prev?.latest, o.observed_at].compactMap { $0 }.max()
            groups[k] = .init(source_id: o.source_id, slug: slug, name: s?.display_name ?? s?.slug ?? "Unnamed source",
                              kind: o.kind ?? "observation", n: (prev?.n ?? 0) + 1, latest: latest)
        }

        let evs: [Ev] = (try? await db.from("vehicle_timeline_events").select("event_type,event_date")
            .eq("vehicle_id", value: id).limit(Self.cap).execute().value) ?? []
        if evs.count >= Self.cap { capped.insert("events") }
        let evGroups = Dictionary(grouping: evs, by: { $0.event_type ?? "event" }).map { k, v in
            VehicleGraphEdges.Event(event_type: k, n: v.count, first_at: v.compactMap(\.event_date).min(),
                                    last_at: v.compactMap(\.event_date).max())
        }

        let coms: [Com] = (try? await db.from("auction_comments").select("author_username,posted_at")
            .eq("vehicle_id", value: id).limit(Self.cap).execute().value) ?? []
        if coms.count >= Self.cap { capped.insert("comments") }
        let named = coms.filter { !($0.author_username ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        let byAuthor = Dictionary(grouping: named, by: { $0.author_username! })
        let top = byAuthor.map { VehicleGraphEdges.Contributor(username: $0.key, n: $0.value.count,
                                                               latest: $0.value.compactMap(\.posted_at).max()) }
            .sorted { $0.n > $1.n }

        let owns: [Own]? = try? await db.from("vehicle_ownerships").select("is_current,verification_id,superseded_at")
            .eq("vehicle_id", value: id).limit(200).execute().value
        let live = (owns ?? []).filter { $0.superseded_at == nil }

        var orgs: [VehicleGraphEdges.Org]?
        if let links: [OV] = try? await db.from("organization_vehicles")
            .select("organization_id,relationship_type,status,sale_date,sale_price,hidden_from_public")
            .eq("vehicle_id", value: id).limit(50).execute().value, !links.isEmpty {
            let shown = links.filter { $0.hidden_from_public != true }
            let os: [O] = (try? await db.from("organizations").select("id,business_name,logo_url,slug")
                .in("id", values: Array(Set(shown.map(\.organization_id)))).eq("is_public", value: true).execute().value) ?? []
            let oBy = Dictionary(os.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            orgs = shown.compactMap { l in
                guard let o = oBy[l.organization_id] else { return nil }
                return .init(id: o.id, name: o.business_name, logo_url: o.logo_url, slug: o.slug,
                             relationship_type: l.relationship_type, status: l.status,
                             sale_date: l.sale_date, sale_price: l.sale_price)
            }
            if orgs?.isEmpty == true { orgs = nil }   // links we can't name: not "none"
        }

        let e = VehicleGraphEdges(
            sources: groups.values.sorted { $0.n > $1.n },
            events: evGroups.sorted { $0.n > $1.n },
            organizations: orgs,
            owners: owns == nil ? nil : .init(n: live.count, current_n: live.filter { $0.is_current == true }.count,
                                              verified_n: live.filter { $0.verification_id != nil }.count),
            contributors: .init(n: byAuthor.count, comments: named.count, top: Array(top.prefix(12))))
        return (e, .sample(capped: capped))
    }
}

// ─── The graph ────────────────────────────────────────────────────────────────

/// One node around the car.
struct GraphNode: Identifiable, Equatable {
    let id: String
    let label: String
    /// nil = needs data (drawn dashed, still opens its fold to say why).
    let count: Int?
    let detail: String?
    let fold: GraphFold

    /// Diameter by log count: 1 row and 10,000 rows both stay legible.
    var diameter: CGFloat {
        guard let count, count > 0 else { return 40 }
        return min(84, 40 + 11 * CGFloat(log10(Double(count) + 1)))
    }

    static func nodes(edges: VehicleGraphEdges?, cohort: Int?, comparables: Int?, art: ResolvedVehicleAsset?,
                      artResolved: Bool, year: Int?) -> [GraphNode] {
        var out: [GraphNode] = []
        let e = edges
        out.append(GraphNode(id: "sources", label: "Sources", count: e?.sourceRows,
                             detail: e.map { NukeDisplay.count(Set($0.sources.map(\.slug)).count, "source") }, fold: .sources))
        out.append(GraphNode(id: "events", label: "Timeline", count: e?.eventRows,
                             detail: e.map { NukeDisplay.count($0.events.count, "type") }, fold: .events))
        out.append(GraphNode(id: "organizations", label: "Organizations", count: e?.organizations?.count,
                             detail: e?.organizations == nil ? "Needs data" : nil, fold: .organizations))
        out.append(GraphNode(id: "people", label: "People", count: e?.people,
                             detail: e?.contributors.map { NukeDisplay.count($0.comments, "comment") }, fold: .people))
        if let year {
            out.append(GraphNode(id: "comparables", label: "\(year) sales", count: comparables, detail: nil, fold: .cohortYear(year)))
        }
        out.append(GraphNode(id: "cohort", label: "Cohort", count: cohort, detail: nil, fold: .cohort))
        let artCount: Int? = artResolved ? (art?.file_path == nil ? 0 : 1) : nil
        out.append(GraphNode(id: "art", label: "Art", count: artCount,
                             detail: artResolved ? (art?.matchLine ?? "No dated art") : "Pending resolver", fold: .art))
        return out
    }
}

struct VehicleGraphCard: View {
    let context: VehicleFieldContext
    @Environment(\.openVehicleField) private var open
    @State private var edges: VehicleGraphEdges?
    @State private var basis: GraphBasis?
    @State private var cohort: Int?
    @State private var comparables: Int?
    @State private var assets: VehicleAssetResolution?

    private var art: ResolvedVehicleAsset? {
        if case .resolved(let r)? = assets { return r["make"] }
        return nil
    }
    private var artResolved: Bool { if case .resolved? = assets { return true } else { return false } }

    private var nodes: [GraphNode] {
        GraphNode.nodes(edges: edges, cohort: cohort, comparables: comparables, art: art,
                        artResolved: artResolved, year: context.year)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("What this car connects to").font(.subheadline.weight(.semibold))
                Spacer()
            }
            GraphRadial(center: NukeDisplay.vehicleName(year: context.year, make: context.make, model: context.model) ?? "This car",
                        nodes: nodes) { open?(.graph($0)) }
                .frame(height: 300)
            Text(basis?.line ?? "Reading…")
                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
        }
        .nukeCard()
        .accessibilityIdentifier("vehicle-graph")
        .task(id: context.vehicleId) {
            assets = await VehicleAssetResolver.shared.resolution(for: context.vehicleId)
        }
        .task(id: context.vehicleId + "|edges") {
            if let (e, b) = await VehicleGraphStore.shared.edges(for: context.vehicleId) { edges = e; basis = b }
        }
        .task(id: cohortKey) { await loadCohort() }
    }

    private var cohortKey: String { "\(context.make ?? "")|\(context.model ?? "")|\(context.year ?? 0)" }

    private func loadCohort() async {
        guard let make = context.make, let model = context.model else { return }
        do {
            let years = try await LedgerMap.years(make: make, model: model)
            cohort = years.reduce(0) { $0 + $1.count }
        } catch { NSLog("NukeCapture graph cohort read failed: %@", String(describing: error)) }
        guard let y = context.year else { return }
        do {
            comparables = try await LedgerMap.sales(make: make, model: model, year: y).count
        } catch { NSLog("NukeCapture graph sales read failed: %@", String(describing: error)) }
    }
}

/// The car in the middle, each group on a ring; an edge's weight is its row count. Lines only, no arrows.
struct GraphRadial: View {
    let center: String
    let nodes: [GraphNode]
    let onOpen: (GraphFold) -> Void

    private func point(_ i: Int, in size: CGSize) -> CGPoint {
        let n = max(nodes.count, 1)
        let a = -Double.pi / 2 + Double(i) * 2 * .pi / Double(n)
        let rx = size.width / 2 - 52, ry = size.height / 2 - 46
        return CGPoint(x: size.width / 2 + rx * cos(a), y: size.height / 2 + ry * sin(a))
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            ZStack {
                Canvas { ctx, _ in
                    for (i, node) in nodes.enumerated() {
                        var p = Path()
                        p.move(to: mid)
                        p.addLine(to: point(i, in: size))
                        let w = 1 + CGFloat(log10(Double(node.count ?? 0) + 1))
                        let style = node.count == nil ? StrokeStyle(lineWidth: 1, dash: [3, 4]) : StrokeStyle(lineWidth: w, lineCap: .round)
                        ctx.stroke(p, with: .color(Color.secondary.opacity(node.count == nil ? 0.35 : 0.5)), style: style)
                    }
                }
                Text(center)
                    .font(.caption.weight(.bold)).multilineTextAlignment(.center).lineLimit(3)
                    .frame(width: 96, height: 96)
                    .background(Circle().fill(Color.accentColor.opacity(0.16)))
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 1.5))
                    .position(mid)
                ForEach(Array(nodes.enumerated()), id: \.element.id) { i, node in
                    GraphNodeView(node: node) { onOpen(node.fold) }
                        .position(point(i, in: size))
                }
            }
        }
    }
}

struct GraphNodeView: View {
    let node: GraphNode
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    if node.count == nil {
                        Circle().strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    } else {
                        Circle().fill(Color(uiColor: .secondarySystemGroupedBackground))
                        Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1)
                    }
                    Text(node.count.map { $0.formatted(.number.notation(.compactName)) } ?? "—")
                        .font(.system(.footnote, design: .monospaced).weight(.semibold))
                }
                .frame(width: node.diameter, height: node.diameter)
                Text(node.label).font(.caption2.weight(.semibold)).lineLimit(1)
                if let d = node.detail {
                    Text(d).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: 96)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("graph-node-\(node.id)")
        .accessibilityLabel("\(node.label), \(node.count.map(String.init) ?? "needs data")")
    }
}

// ─── Fold pages ───────────────────────────────────────────────────────────────

struct GraphFoldPage: View {
    let vehicleId: String
    let fold: GraphFold
    @Environment(\.vehicleFieldContext) private var context
    @State private var edges: VehicleGraphEdges?
    @State private var basis: GraphBasis?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.lg) {
                content
                if let basis, usesEdges {
                    Text(basis.line).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
                }
            }
            .padding(NukeSpace.lg)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .vehiclePageTitle(fold.title)
        .accessibilityIdentifier("graph-fold-\(fold.key)")
        .task(id: vehicleId) {
            if usesEdges, let (e, b) = await VehicleGraphStore.shared.edges(for: vehicleId) { edges = e; basis = b }
        }
    }

    private var usesEdges: Bool {
        switch fold {
        case .sources, .events, .organizations, .people: return true
        default: return false
        }
    }

    @ViewBuilder private var content: some View {
        switch fold {
        case .sources: SourcesFold(edges: edges)
        case .source(let id, _, _, let kind): SourceObservationsFold(vehicleId: vehicleId, sourceId: id, kind: kind)
        case .events: EventsFold(vehicleId: vehicleId, edges: edges)
        case .organizations: OrganizationsFold(edges: edges)
        case .people: PeopleFold(edges: edges)
        case .person(let u): PersonFold(username: u, vehicleId: vehicleId)
        case .cohort: CohortYearsFold(context: context)
        case .cohortYear(let y): CohortYearFold(context: context, year: y)
        case .art: ArtFold(vehicleId: vehicleId, make: context?.make, year: context?.year)
        }
    }
}

/// A row that opens the next fold.
struct FoldRow<Leading: View>: View {
    let title: String
    var detail: String? = nil
    var count: Int? = nil
    let leading: Leading
    let action: (() -> Void)?

    init(title: String, detail: String? = nil, count: Int? = nil, action: (() -> Void)?, @ViewBuilder leading: () -> Leading) {
        self.title = title; self.detail = detail; self.count = count; self.action = action; self.leading = leading()
    }

    var body: some View {
        let row = HStack(spacing: NukeSpace.sm) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 4)
            if let count { Text(count.formatted()).font(.system(.footnote, design: .monospaced)) }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        if let action {
            Button(action: action) { row }.buttonStyle(.plain)
        } else {
            row
        }
    }
}

private func shortDate(_ raw: String?) -> String? {
    guard let raw, raw.count >= 10 else { return raw }
    return String(raw.prefix(10))
}

struct SourcesFold: View {
    let edges: VehicleGraphEdges?
    @Environment(\.openVehicleField) private var open

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let edges {
                if edges.sources.isEmpty { NeedsDataLine(text: "No observations recorded for this car.") }
                ForEach(edges.sources, id: \.self) { s in
                    FoldRow(title: s.name, detail: [s.kind.replacingOccurrences(of: "_", with: " "), shortDate(s.latest).map { "latest \($0)" }]
                                .compactMap { $0 }.joined(separator: " · "),
                            count: s.n,
                            action: { open?(.graph(.source(id: s.source_id, slug: s.slug, name: s.name, kind: s.kind))) }) {
                        if FieldOriginLine.logoSlugs.contains(s.slug) {
                            SourceLogo(source: s.slug).frame(width: 44, height: 16, alignment: .leading)
                        }
                    }
                }
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 80) }
        }
        .nukeCard()
    }
}

struct SourceObservationsFold: View {
    let vehicleId: String
    let sourceId: String?
    let kind: String
    struct Row: Decodable, Identifiable {
        let id: String; let kind: String?; let observed_at: String?; let content_text: String?
        let source_url: String?; let confidence_score: Double?
    }
    @State private var rows: [Row]?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            if failed { NeedsDataLine(text: "Observations didn't load.") }
            else if let rows {
                if rows.isEmpty { NeedsDataLine(text: "No readable observations for this source.") }
                ForEach(rows) { r in row(r) }
                Text("vehicle_observations · newest \(rows.count)").font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 80) }
        }
        .nukeCard()
        .task { await load() }
    }

    @ViewBuilder private func row(_ r: Row) -> some View {
        let body = VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(shortDate(r.observed_at) ?? "undated").font(.system(.caption, design: .monospaced))
                Spacer()
                if let c = r.confidence_score { Text("conf \(c.formatted(.number.precision(.fractionLength(2))))").font(.caption2).foregroundStyle(.secondary) }
            }
            if let t = r.content_text, !t.isEmpty { Text(t).font(.footnote).lineLimit(3) }
        }
        .padding(.vertical, 4)
        if let raw = r.source_url, raw.lowercased().hasPrefix("http"), let url = WebLink.url(raw) {
            Link(destination: url) { body }.buttonStyle(.plain)
        } else { body }
        Divider()
    }

    private func load() async {
        do {
            var q = SupabaseService.client.from("vehicle_observations")
                .select("id,kind,observed_at,content_text,source_url,confidence_score")
                .eq("vehicle_id", value: vehicleId).eq("kind", value: kind)
            if let sourceId { q = q.eq("source_id", value: sourceId) }
            rows = try await q.order("observed_at", ascending: false).limit(40).execute().value
        } catch { failed = true }
    }
}

struct EventsFold: View {
    let vehicleId: String
    let edges: VehicleGraphEdges?
    struct Row: Decodable, Identifiable { let id: String; let event_type: String?; let title: String?; let event_date: String?; let source: String? }
    @State private var rows: [Row]?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let rows {
                if rows.isEmpty { NeedsDataLine(text: "No timeline events recorded for this car.") }
                ForEach(rows) { r in
                    FoldRow(title: r.title ?? (r.event_type ?? "event").replacingOccurrences(of: "_", with: " "),
                            detail: [shortDate(r.event_date), r.source].compactMap { $0 }.joined(separator: " · "), action: nil) { EmptyView() }
                }
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 80) }
        }
        .nukeCard()
        .task {
            rows = (try? await SupabaseService.client.from("vehicle_timeline_events").select("id,event_type,title,event_date,source")
                .eq("vehicle_id", value: vehicleId).order("event_date", ascending: false).limit(100).execute().value) ?? []
        }
    }
}

struct OrgLogo: View {
    let url: String?
    var body: some View {
        if let raw = url, let u = URL(string: raw), u.scheme == "https" {
            AsyncImage(url: u) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                .frame(width: 44, height: 16, alignment: .leading)
        }
    }
}

struct OrganizationsFold: View {
    let edges: VehicleGraphEdges?
    @Environment(\.openVehicleField) private var open

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let edges {
                if let orgs = edges.organizations {
                    ForEach(orgs, id: \.id) { o in
                        FoldRow(title: o.name ?? "Organization",
                                detail: [o.relationship_type?.replacingOccurrences(of: "_", with: " "), o.status, shortDate(o.sale_date),
                                         NukeDisplay.money(o.sale_price)].compactMap { $0 }.joined(separator: " · "),
                                action: { open?(.actor(ActorRoute(kind: "organization", id: o.id, name: o.name))) }) {
                            OrgLogo(url: o.logo_url)
                        }
                    }
                } else {
                    NeedsDataLine(text: "Needs data: organizations aren't readable signed out until vehicle_graph_edges ships.")
                }
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 80) }
        }
        .nukeCard()
    }
}

struct PeopleFold: View {
    let edges: VehicleGraphEdges?
    @Environment(\.openVehicleField) private var open

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            if let edges {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Owners").font(.subheadline.weight(.semibold))
                    if let o = edges.owners {
                        Text("\(NukeDisplay.count(o.n, "ownership record")) · \(o.current_n) current · \(o.verified_n) verified")
                            .font(.system(.footnote, design: .monospaced))
                        Text("Owners are counted, never named.").font(.caption).foregroundStyle(.secondary)
                    } else { NeedsDataLine(text: "Ownership records aren't readable here.") }
                }
                .nukeCard()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Contributors").font(.subheadline.weight(.semibold))
                    if let c = edges.contributors, c.n > 0 {
                        Text("\(NukeDisplay.count(c.n, "person", "people")) · \(NukeDisplay.count(c.comments, "comment"))")
                            .font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
                        ForEach(c.top, id: \.username) { p in
                            FoldRow(title: "@" + p.username, detail: shortDate(p.latest).map { "latest \($0)" }, count: p.n,
                                    action: { open?(.graph(.person(username: p.username))) }) { EmptyView() }
                        }
                    } else { NeedsDataLine(text: "No public comments on this car.") }
                }
                .nukeCard()
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 80) }
        }
    }
}

/// A commenter: the other cars they commented on, and their measures when the identity is recorded.
struct PersonFold: View {
    let username: String
    let vehicleId: String
    @Environment(\.openVehicleField) private var open
    struct Car: Decodable, Identifiable { let id: String; let year: Int?; let make: String?; let model: String? }
    @State private var cars: [(Car, Int)]?
    @State private var identity: String?
    @State private var capped = false

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            if let identity {
                FoldRow(title: "@\(username) on Bring a Trailer", detail: "Measures among peers",
                        action: { open?(.actor(ActorRoute(kind: "identity", id: identity, name: "@" + username))) }) {
                    SourceLogo(source: "bat").frame(width: 44, height: 16, alignment: .leading)
                }
                .nukeCard()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Other cars they commented on").font(.subheadline.weight(.semibold))
                if let cars {
                    if cars.isEmpty { NeedsDataLine(text: "No other cars with their comments.") }
                    ForEach(cars, id: \.0.id) { car, n in
                        FoldRow(title: NukeDisplay.vehicleName(year: car.year, make: car.make, model: car.model) ?? "Vehicle",
                                count: n, action: nil) { EmptyView() }
                    }
                    Text("auction_comments\(capped ? " · newest 500 comments" : "")")
                        .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
                } else { ProgressView().frame(maxWidth: .infinity, minHeight: 60) }
            }
            .nukeCard()
        }
        .task { await load() }
    }

    private func load() async {
        struct C: Decodable { let vehicle_id: String? }
        struct I: Decodable { let id: String }
        let db = SupabaseService.client
        if let ids: [I] = try? await db.from("external_identities").select("id").eq("platform", value: "bat")
            .eq("handle", value: username).limit(1).execute().value { identity = ids.first?.id }
        let rows: [C] = (try? await db.from("auction_comments").select("vehicle_id").eq("author_username", value: username)
            .order("posted_at", ascending: false).limit(500).execute().value) ?? []
        capped = rows.count >= 500
        var counts: [String: Int] = [:]
        for r in rows { if let v = r.vehicle_id?.lowercased(), v != vehicleId.lowercased() { counts[v, default: 0] += 1 } }
        let top = counts.sorted { $0.value > $1.value }.prefix(30)
        guard !top.isEmpty else { cars = []; return }
        let found: [Car] = (try? await db.from("vehicles").select("id,year,make,model").in("id", values: top.map(\.key))
            .execute().value) ?? []
        let by = Dictionary(found.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        cars = top.compactMap { k, n in by[k].map { ($0, n) } }
    }
}

struct CohortYearsFold: View {
    let context: VehicleFieldContext?
    @Environment(\.openVehicleField) private var open
    @State private var years: [LedgerNode]?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let years {
                let maxN = max(years.map(\.count).max() ?? 1, 1)
                ForEach(years) { y in
                    let year = Int(y.name)
                    Button { if let year { open?(.graph(.cohortYear(year))) } } label: {
                        HStack(spacing: NukeSpace.sm) {
                            Text(y.name).font(.system(.footnote, design: .monospaced).weight(year == context?.year ? .bold : .regular))
                                .frame(width: 44, alignment: .leading)
                            GeometryReader { g in
                                Capsule().fill(year == context?.year ? Color.accentColor : Color.secondary.opacity(0.35))
                                    .frame(width: max(3, g.size.width * CGFloat(y.count) / CGFloat(maxN)))
                            }
                            .frame(height: 8)
                            Text(y.count.formatted()).font(.system(.caption, design: .monospaced)).frame(width: 52, alignment: .trailing)
                        }
                        .padding(.vertical, 3).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Text("treemap_years · \(NukeDisplay.vehicleName(year: nil, make: context?.make, model: context?.model) ?? "")")
                    .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 80) }
        }
        .nukeCard()
        .task {
            guard let make = context?.make, let model = context?.model else { years = []; return }
            let ys = (try? await LedgerMap.years(make: make, model: model)) ?? []
            years = ys.sorted { $0.name < $1.name }
        }
    }
}

struct CohortSeller: Decodable, Identifiable {
    let organization_id: String
    let name: String?
    let logo_url: String?
    let relationship_type: String?
    let vehicles: Int
    let sold: Int
    let median_price: Double?
    var id: String { organization_id + "|" + (relationship_type ?? "") }
}

/// Year → that year's recorded sales → the organizations selling the cohort.
struct CohortYearFold: View {
    let context: VehicleFieldContext?
    let year: Int
    @Environment(\.openVehicleField) private var open
    @State private var sellers: [CohortSeller]?
    @State private var sellersBasis: String?

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.lg) {
            if let make = context?.make, let model = context?.model {
                CohortSalesCard(make: make, model: model, year: year, price: year == context?.year ? context?.price : nil)
                sellersCard
                    .task(id: "\(make)|\(model)|\(year)") { await loadSellers(make: make, model: model) }
            } else {
                NeedsDataLine(text: "Needs the car's make and model.")
            }
        }
    }

    private var sellersCard: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Who sells this cohort").font(.subheadline.weight(.semibold))
            if let sellers {
                if sellers.isEmpty {
                    NeedsDataLine(text: "Needs data: cohort_sellers is pending; organizations aren't readable signed out.")
                }
                ForEach(sellers) { s in
                    FoldRow(title: s.name ?? "Organization",
                            detail: [s.relationship_type?.replacingOccurrences(of: "_", with: " "), "\(s.sold) sold",
                                     NukeDisplay.money(s.median_price).map { "median \($0)" }].compactMap { $0 }.joined(separator: " · "),
                            count: s.vehicles,
                            action: { open?(.actor(ActorRoute(kind: "organization", id: s.organization_id, name: s.name))) }) {
                        OrgLogo(url: s.logo_url)
                    }
                }
                if let sellersBasis {
                    Text(sellersBasis).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
                }
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 60) }
        }
        .nukeCard()
    }

    private func loadSellers(make: String, model: String) async {
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["NUKE_DEBUG_PENDING_DIR"],
           let data = FileManager.default.contents(atPath: dir + "/cohort_sellers.json"),
           let rows = try? JSONDecoder().decode([CohortSeller].self, from: data) {
            sellers = rows; sellersBasis = "Preview · cohort_sellers (pending), run read-only"; return
        }
        #endif
        struct P: Encodable { let p_make: String; let p_model: String; let p_year: Int; let p_limit: Int }
        do {
            sellers = try await SupabaseService.client.rpc("cohort_sellers", params: P(p_make: make, p_model: model, p_year: year, p_limit: 20))
                .execute().value
            sellersBasis = "cohort_sellers · \(year) \(make) \(model)"
        } catch {
            sellers = []
            sellersBasis = nil
        }
    }
}

/// The art Postgres chose for this car, what it matched on, and the gap when nothing dated exists.
struct ArtFold: View {
    let vehicleId: String
    let make: String?
    let year: Int?
    @State private var resolution: VehicleAssetResolution?

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            switch resolution {
            case .none:
                ProgressView().frame(maxWidth: .infinity, minHeight: 80)
            case .unavailable:
                NeedsDataLine(text: "Needs data: resolve_vehicle_assets is pending. Until it ships the title uses the make's bundled mark for every year.")
            case .resolved(let roles):
                ForEach(roles.keys.sorted(by: Self.roleOrder), id: \.self) { role in
                    if let a = roles[role] { row(a) }
                }
            }
        }
        .nukeCard()
        .task(id: vehicleId) { resolution = await VehicleAssetResolver.shared.resolution(for: vehicleId) }
    }

    static func roleOrder(_ a: String, _ b: String) -> Bool {
        let order = ["make", "model", "variant", "emblem", "year"]
        return (order.firstIndex(of: a) ?? 9) < (order.firstIndex(of: b) ?? 9)
    }

    @ViewBuilder private func row(_ a: ResolvedVehicleAsset) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(a.role.capitalized).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if a.file_path != nil, let make {
                VehicleAssetArt(asset: a, make: make, height: 44, maxWidth: 260)
            }
            if a.file_path == nil {
                Text("No dated \(year.map(String.init) ?? "") \(make ?? "") art in the catalogue: the make is set in type.")
                    .font(.footnote)
            }
            let line = [a.file_path == nil ? nil : a.matchLine, a.eraLine, a.label].compactMap { $0 }.joined(separator: " · ")
            if !line.isEmpty { Text(line).font(.system(.caption, design: .monospaced)) }
            if let raw = a.source_url, let url = WebLink.url(raw) {
                Link("Source", destination: url).font(.caption)
            }
        }
        .padding(.vertical, 4)
    }
}
