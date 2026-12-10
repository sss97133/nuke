// UnitDossier.swift — every pin opens here. Sections follow the kind and the
// state: a villa shows its nights, its rates across agencies and its booking
// history; a restaurant shows tonight against its usual night; an event shows
// when and where. Each number opens its definition. One Request control.

import SwiftUI
import CoreLocation

struct UnitDossier: View {
    let pin: IslandPin
    var onShowOnMap: ((IslandPin) -> Void)? = nil

    @State private var live = IslandLive.shared
    @State private var listing: IslandLive.ListingRow?
    @State private var nights: [IslandLive.NightRow] = []
    @State private var rates: [IslandLive.RateRow] = []
    @State private var history: [BookingCard] = []
    @State private var loaded = false
    @State private var loadNote: String?
    @State private var openDatum: Datum?
    @State private var orgProfile: ConciergeService.MapPin?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    hero
                    stateLine
                    switch pin.kind {
                    case .villa: villaSections
                    case .restaurant: restaurantSections
                    case .event: eventSections
                    case .harbour: harbourSections
                    }
                    nearby
                    RequestControl(kind: pin.kind.rawValue, subject: requestSubject, unitKey: pin.id,
                                   context: ["unit_kind": pin.kind.rawValue, "name": displayName, "area": pin.area ?? ""])
                    if let loadNote {
                        Text(loadNote).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(16)
            }
            .navigationTitle(displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if pin.lat != 0, let onShowOnMap {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { onShowOnMap(pin) } label: { Image(systemName: "mappin.and.ellipse") }
                            .accessibilityLabel("Show on map")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close").accessibilityIdentifier("dossier.close")
                }
            }
            .sheet(item: $openDatum) { DefinitionSheet(datum: $0) }
            .sheet(item: $orgProfile) { p in DossierSheet(pin: p).presentationDetents([.large]) }
        }
        .task { await load() }
        .accessibilityIdentifier("dossier.\(pin.kind.rawValue)")
    }

    private var displayName: String { listing?.name ?? pin.name }
    private var requestSubject: String {
        switch pin.kind {
        case .villa: return "\(displayName)\(pin.area.map { " · \($0)" } ?? "")"
        case .restaurant: return "A table at \(displayName) tonight"
        case .event: return "Entry: \(displayName)"
        case .harbour: return "A berth: \(displayName)"
        }
    }

    // ─── Hero ───────────────────────────────────────────────────────────────

    @ViewBuilder private var hero: some View {
        if let img = listing?.lead_image, let src = listing?.lead_image_source, !src.isEmpty,
           !src.lowercased().contains("airbnb"), let url = URL(string: img) {
            Color.clear
                .aspectRatio(16 / 10, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    CachedAsyncImage(url: url) { $0.resizable().scaledToFill() }
                        placeholder: { Rectangle().fill(.secondary.opacity(0.15)) }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(alignment: .bottomLeading) {
                    Text("Photo: \(src)").font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .glassEffect(.regular, in: .capsule).padding(8)
                }
                .accessibilityIdentifier("dossier.photo")
        }
        VStack(alignment: .leading, spacing: 4) {
            Text(displayName).font(.title2.weight(.semibold))
            let shape = [
                (listing?.bedrooms ?? pin.bedrooms).map { "\($0) bedrooms" },
                listing?.guests.map { "sleeps \($0)" },
                listing?.area ?? pin.area,
            ].compactMap { $0 }
            if !shape.isEmpty { Text(shape.joined(separator: " · ")).foregroundStyle(.secondary) }
        }
    }

    /// The pin as opened; a villa opened from a booking card has no map state, so tonight
    /// comes from the first square of its night strip (same reader, v_unit_nights).
    private var shown: IslandPin {
        guard pin.kind == .villa, pin.state == .unknown, let n = nights.first,
              n.night == LooseDate.dayString(Date().addingTimeInterval(-4 * 3600)) else { return pin }
        return IslandPin(id: pin.id, kind: pin.kind, name: pin.name, area: pin.area, lat: pin.lat, lon: pin.lon,
                         bedrooms: pin.bedrooms, state: PinState(loose: n.state), metric: pin.metric,
                         asOf: LooseDate.parse(n.as_of), orgId: pin.orgId)
    }

    private var stateLine: some View {
        Button {
            openDatum = Datum(key: "unit.tonight", label: "tonight", value: shown.stateWords,
                              definition: stateDefinition, cite: stateCite, asOf: shown.asOf, isEstimate: false)
        } label: {
            HStack(spacing: 8) {
                Circle().fill(shown.stateColor).frame(width: 10, height: 10)
                Text(shown.stateWords.capitalizedFirst).font(.subheadline.weight(.semibold))
                Spacer()
                Text(AsOf.relative(shown.asOf)).font(.caption).foregroundStyle(.secondary)
                Image(systemName: "info.circle").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.roundedRectangle(radius: 14))
        .tint(.primary)
        .accessibilityIdentifier("dossier.state")
    }

    private var stateDefinition: String {
        switch pin.kind {
        case .villa: return "Whether tonight is blocked on the calendars we can read for this villa (agency and booking-site calendars). Unknown means no calendar we read covers tonight."
        case .restaurant: return "How full tonight's online booking page is for this restaurant. Request only means it takes requests, not instant bookings."
        case .event: return "This event is on tonight, from the island's party and event schedule."
        case .harbour: return "Harbour capacity from the port's published figures."
        }
    }
    private var stateCite: String {
        switch pin.kind {
        case .villa: return "island.calendar_span: newest read of each listing's public calendar"
        case .restaurant: return "restaurant covers snapshot (SevenRooms, Zenchef, read daily 16:00)"
        case .event: return "concierge_pulse (party schedule)"
        case .harbour: return "harbour capacity (Port de Gustavia)"
        }
    }

    // ─── Villa ──────────────────────────────────────────────────────────────

    @ViewBuilder private var villaSections: some View {
        if !nights.isEmpty { NightStrip(nights: nights) { openDatum = $0 } }
        if !rates.isEmpty { RateSpread(rates: rates) { openDatum = $0 } }
        if let by = listing?.listed_by, !by.isEmpty {
            SectionCard(title: "Listed by") {
                FlowRow(items: by) { a in
                    Text(a).font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .glassEffect(.regular, in: .capsule)
                }
            }
        }
        if !history.isEmpty {
            SectionCard(title: "Booking history") {
                VStack(spacing: 8) {
                    ForEach(history.prefix(12)) { c in
                        Button {
                            openDatum = Datum(key: "history.\(c.id)", label: c.change == "released" ? "stay freed" : "stay booked",
                                              value: c.valueUSD == nil ? "unpriced" : Fmt.usd(c.valueUSD),
                                              definition: "Seen on the calendars \(AsOf.absolute(c.observedAt)): \(Fmt.span(c.nightStart, c.nightEnd)), \(c.nights ?? 0) nights. The value is nights × the agency's published rate, an estimate.",
                                              cite: "booking_event · priced from \(c.rateSource ?? "agency rates")", asOf: c.observedAt, isEstimate: true)
                        } label: {
                            HStack {
                                Image(systemName: c.change == "released" ? "minus.circle" : "checkmark.circle.fill")
                                    .foregroundStyle(c.change == "released" ? Color.secondary : Color.lofficielRed)
                                Text(Fmt.span(c.nightStart, c.nightEnd)).font(.subheadline)
                                Text("\(c.nights ?? 0)n").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text(c.valueUSD == nil ? "—" : "≈\(Fmt.usd(c.valueUSD))").monospacedDigit().font(.subheadline)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .accessibilityIdentifier("dossier.history")
        }
    }

    // ─── Restaurant ─────────────────────────────────────────────────────────

    @ViewBuilder private var restaurantSections: some View {
        let night = live.venues.first { ($0.orgId != nil && $0.orgId == pin.orgId) || $0.unitId == pin.id }
        SectionCard(title: "Tonight") {
            VStack(spacing: 10) {
                if night?.requestOnly == true || pin.state == .requestOnly {
                    Text("This restaurant takes requests only. The Request below goes to the house, who asks the restaurant.")
                        .font(.callout)
                }
                if night == nil {
                    Text("No booking page read for tonight. The house can still ask.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let m = night?.coversFill ?? pin.metric {
                    DatumRow(datum: Datum(key: "venue.fill", label: "tables taken tonight", value: Fmt.pct(m),
                                          definition: "Share of the tables \(displayName) publishes online for tonight that are already taken.",
                                          cite: "restaurant covers snapshot (\(night?.platform ?? "booking page"))",
                                          asOf: night?.observedAt ?? pin.asOf, isEstimate: false))
                }
                if let b = night?.baselineFill {
                    DatumRow(datum: Datum(key: "venue.baseline", label: "usual for this restaurant", value: Fmt.pct(b),
                                          definition: "Average share of tables taken on quiet nights well ahead (a March window read the same day), for this restaurant. Tonight is compared with it, not with other restaurants.",
                                          cite: "restaurant covers baseline (same booking page)", asOf: night?.observedAt, isEstimate: false))
                }
            }
        }
        if let org = pin.orgId {
            Button { orgProfile = .bare(orgId: org, name: displayName, category: "dining") } label: {
                Label("The house's record of \(displayName)", systemImage: "text.book.closed")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .buttonStyle(.glass)
        }
    }

    // ─── Event ──────────────────────────────────────────────────────────────

    @ViewBuilder private var eventSections: some View {
        if let e = live.tonight.first(where: { "pulse:\($0.id)" == pin.id || ($0.orgId != nil && $0.orgId == pin.orgId) }) {
            SectionCard(title: "When and where") {
                VStack(alignment: .leading, spacing: 8) {
                    EventRow(event: e)
                    if let n = e.note { Text(n).font(.callout).foregroundStyle(.secondary) }
                    if let s = e.source { Text("Source: \(s)").font(.caption2).foregroundStyle(.tertiary) }
                }
            }
        }
    }

    @ViewBuilder private var harbourSections: some View {
        SectionCard(title: "Harbour") {
            Text("Berths are assigned by the harbour office in order of arrival. A request goes to the house, who arranges it with the port.")
                .font(.callout)
        }
    }

    // ─── Nearby ─────────────────────────────────────────────────────────────

    @ViewBuilder private var nearby: some View {
        if pin.lat != 0 {
            let here = CLLocation(latitude: pin.lat, longitude: pin.lon)
            let near = live.pins
                .filter { $0.id != pin.id && ($0.kind == .restaurant || $0.kind == .event) }
                .map { ($0, CLLocation(latitude: $0.lat, longitude: $0.lon).distance(from: here)) }
                .sorted { $0.1 < $1.1 }.prefix(5)
            if !near.isEmpty {
                SectionCard(title: "Nearest dining and events") {
                    VStack(spacing: 8) {
                        ForEach(Array(near), id: \.0.id) { p, d in
                            NavigationLink { UnitDossier(pin: p) } label: {
                                HStack {
                                    Image(systemName: p.kind.glyph).foregroundStyle(p.stateColor).frame(width: 22)
                                    Text(p.name).font(.subheadline).lineLimit(1)
                                    Spacer()
                                    Text(d < 1000 ? "\(Int(d / 10) * 10) m" : String(format: "%.1f km", d / 1000))
                                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // ─── Load ───────────────────────────────────────────────────────────────

    private func load() async {
        guard !loaded else { return }
        loaded = true
        let t0 = Date()
        guard pin.kind == .villa else { Diagnostics.mark("dossier.open", since: t0); return }
        async let l = try? live.listing(unit: pin.id)
        async let n = try? live.nights(unit: pin.id)
        async let r = try? live.rates(unit: pin.id)
        async let h = try? live.history(unit: pin.id)
        let (L, N, R, H) = await (l, n, r, h)
        listing = L ?? nil
        nights = N ?? []
        rates = R ?? []
        history = H ?? []
        if L == nil && N == nil && R == nil { loadNote = "Couldn't reach the island's records for this villa. Pull to retry." }
        Diagnostics.mark("dossier.open", since: t0, count: nights.count + rates.count + history.count)
    }
}

// ─── Pieces ─────────────────────────────────────────────────────────────────

struct SectionCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }
}

/// The next nights as squares: red taken, green free, grey unknown. Tap a night for its record.
struct NightStrip: View {
    let nights: [IslandLive.NightRow]
    let onTap: (Datum) -> Void
    private static let wd: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE d MMM"; f.timeZone = TimeZone(identifier: "UTC"); return f }()

    var body: some View {
        let taken = nights.filter { PinState(loose: $0.state) == .taken }.count
        let known = nights.filter { PinState(loose: $0.state) != .unknown }.count
        SectionCard(title: "Next \(nights.count) nights") {
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 15), spacing: 3) {
                    ForEach(nights, id: \.night) { n in
                        let s = PinState(loose: n.state)
                        Button {
                            let d = LooseDate.parse(n.night)
                            onTap(Datum(key: "night.\(n.night)", label: d.map { Self.wd.string(from: $0) } ?? n.night,
                                        value: s == .taken ? "taken" : s == .free ? "free" : "unknown",
                                        definition: "Whether this villa is blocked on this night on the calendars we read. Taken means at least one calendar blocks it; unknown means no calendar we read covers it.",
                                        cite: "availability_observation", asOf: LooseDate.parse(n.as_of), isEstimate: false))
                        } label: {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(s == .taken ? Color.lofficielRed : s == .free ? Color.green.opacity(0.55) : Color.secondary.opacity(0.25))
                                .aspectRatio(1, contentMode: .fit)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Button {
                    onTap(Datum(key: "nights.taken", label: "nights taken of the next \(nights.count)",
                                value: "\(taken) of \(known)",
                                definition: "Nights blocked on the calendars we read, out of the nights those calendars cover. Nights no calendar covers are left out.",
                                cite: "availability_observation", asOf: nights.compactMap { LooseDate.parse($0.as_of) }.max(), isEstimate: false))
                } label: {
                    Text("\(taken) of \(known) known nights taken").font(.caption).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityIdentifier("dossier.nights")
    }
}

/// Rates from every agency, side by side, for the season that covers tonight (or the next one).
struct RateSpread: View {
    let rates: [IslandLive.RateRow]
    let onTap: (Datum) -> Void

    private var current: [IslandLive.RateRow] {
        let today = LooseDate.dayString(Date().addingTimeInterval(-4 * 3600))
        let covering = rates.filter { ($0.season_start ?? "") <= today && today <= ($0.season_end ?? "9999") }
        if !covering.isEmpty { return covering }
        let next = rates.filter { ($0.season_start ?? "") > today }.map { $0.season_start ?? "" }.min()
        return rates.filter { $0.season_start == next }
    }

    var body: some View {
        // One line per agency: the whole-villa rate (most bedrooms) for this season, per night.
        let rows = Dictionary(grouping: current, by: { $0.agency ?? "agency" })
            .compactMap { agency, rs -> (String, IslandLive.RateRow)? in
                let top = rs.map { $0.bedrooms ?? 0 }.max() ?? 0
                guard let r = rs.filter({ ($0.bedrooms ?? 0) == top })
                    .min(by: { ($0.rate_per_night?.value ?? .infinity) < ($1.rate_per_night?.value ?? .infinity) }) else { return nil }
                return (agency, r)
            }
            .sorted { ($0.1.rate_per_night?.value ?? 0) < ($1.1.rate_per_night?.value ?? 0) }
        let usd = rows.filter { $0.1.currency == "USD" }.compactMap { $0.1.rate_per_night?.value }
        let vals = usd.count > 1 ? usd : rows.compactMap { $0.1.rate_per_night?.value }
        SectionCard(title: current.first?.season_label.map { "Rates · \($0.components(separatedBy: " / ").first ?? $0)" } ?? "Rates") {
            VStack(spacing: 8) {
                ForEach(rows, id: \.0) { agency, r in
                    Button {
                        onTap(Datum(key: "rate.\(agency)", label: "\(agency) rate",
                                    value: "\(r.currency ?? "") \(Fmt.count(r.rate_per_night?.value)) / night",
                                    definition: "The rate \(agency) publishes for this villa\(r.bedrooms.map { " with \($0) bedrooms open" } ?? "") for \(r.season_label ?? "this season") (\(r.season_start ?? "?") to \(r.season_end ?? "?")): \(r.currency ?? "") \(Fmt.count(r.rate?.value)) per \(r.rate_unit ?? "week"), shown per night. Published, before any negotiation.",
                                    cite: "agency rate table, \(agency)", asOf: LooseDate.parse(r.observed_at), isEstimate: false,
                                    sourceURL: r.source_url.flatMap(URL.init(string:))))
                    } label: {
                        HStack {
                            Text(agency).font(.subheadline)
                            Spacer()
                            Text("\(r.currency ?? "") \(Fmt.count(r.rate_per_night?.value))").monospacedDigit().font(.subheadline.weight(.semibold))
                            Text("/ night").font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if vals.count > 1, let lo = vals.min(), let hi = vals.max(), lo > 0 {
                    Button {
                        onTap(Datum(key: "rate.spread", label: "spread between agencies",
                                    value: "\(Int(((hi - lo) / lo * 100).rounded()))%",
                                    definition: "How much more the highest agency asks than the lowest, per night, for the same villa and season (compared in one currency).",
                                    cite: "agency rate tables", asOf: current.compactMap { LooseDate.parse($0.observed_at) }.max(), isEstimate: false))
                    } label: {
                        HStack {
                            Text("Spread").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(((hi - lo) / lo * 100).rounded()))%").font(.caption.weight(.semibold)).monospacedDigit()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .accessibilityIdentifier("dossier.rates")
    }
}

/// Wrapping row of chips.
struct FlowRow<Item: Hashable, V: View>: View {
    let items: [Item]
    @ViewBuilder let content: (Item) -> V
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { ForEach(items, id: \.self) { content($0) } }
            VStack(alignment: .leading, spacing: 6) { ForEach(items, id: \.self) { content($0) } }
        }
    }
}
