// UnitDossier.swift — every pin opens here. Sections follow the kind and the
// state: a villa shows its nights and its rates across agencies; a restaurant shows tonight against its usual night; an event shows
// when and where. Each number opens its definition. One Request control.

import SwiftUI
import CoreLocation

struct UnitDossier: View {
    let pin: IslandPin
    var onShowOnMap: ((IslandPin) -> Void)? = nil
    /// The night it was opened for, from a list of villas free on that day.
    var night: String? = nil

    @State private var live = IslandLive.shared
    @State private var listing: IslandLive.ListingRow?
    @State private var nights: [IslandLive.NightRow] = []
    @State private var rates: [IslandLive.RateRow] = []
    @State private var selectedNight: String?
    @State private var loaded = false
    @State private var reading = false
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
                    if pin.kind != .villa { request }
                    if let loadNote {
                        Text(loadNote).font(.caption).foregroundStyle(.secondary)
                        Button("Try again") { Task { loaded = false; self.loadNote = nil; await load() } }.buttonStyle(.glass)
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
        .task(id: pin.id) {
            if pin.kind == .villa { await live.refreshVillaModels() }
        }
        .accessibilityIdentifier("dossier.\(pin.kind.rawValue)")
    }

    private var request: some View {
        RequestControl(kind: pin.kind.rawValue, subject: requestSubject, unitKey: pin.id, context: requestContext)
    }

    private var displayName: String { listing?.name ?? pin.name }
    private var requestContext: [String: String] {
        var facts = ["unit_kind": pin.kind.rawValue, "name": displayName, "area": pin.area ?? ""]
        if pin.kind == .villa, let selectedNight { facts["from"] = selectedNight }
        if let start = event?.startsAt { facts["from"] = IslandDay.key(max(start, .now)) }
        return facts
    }

    private var requestSubject: String {
        switch pin.kind {
        case .villa: return "\(displayName)\(pin.area.map { " · \($0)" } ?? "")"
        case .restaurant: return "A table at \(displayName)"
        case .event: return "Entry: \(displayName)"
        case .harbour: return "A berth: \(displayName)"
        }
    }

    // ─── Hero ───────────────────────────────────────────────────────────────

    @ViewBuilder private var hero: some View {
        if pin.kind == .villa, let villa = live.villaModels.first(where: { $0.id == pin.id }) {
            ExteriorModelView(villa: villa).id(villa.model_sha256)
        }
        if let photos = listing?.photos?.compactMap(URL.init(string:)), photos.count > 1 {
            PhotoPages(urls: photos, title: displayName, credit: listing?.lead_image_source, id: "dossier.photos")
        } else if let img = listing?.lead_image, let src = listing?.lead_image_source, !src.isEmpty,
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
                pin.area ?? listing?.area,
            ].compactMap { $0 }
            if !shape.isEmpty { Text(shape.joined(separator: " · ")).foregroundStyle(.secondary) }
        }
    }

    /// The night the page is about: the one chosen in the calendar, or tonight.
    private var nightKey: String { selectedNight ?? IslandDay.key(.now) }
    private var nightWords: String { nightKey == IslandDay.key(.now) ? "tonight" : IslandDay.label(nightKey, "EEE d MMM") }
    /// The pin with that night's state from its calendar. Until the calendar loads, a pin off the map keeps its own.
    private var shown: IslandPin {
        guard pin.kind == .villa, let n = nights.first(where: { $0.night == nightKey }) else {
            return nightWords == "tonight" ? pin : with(.unknown, pin.asOf)
        }
        return with(PinState(loose: n.state), LooseDate.parse(n.as_of))
    }
    private func with(_ state: PinState, _ asOf: Date?) -> IslandPin {
        IslandPin(id: pin.id, kind: pin.kind, name: pin.name, area: pin.area, lat: pin.lat, lon: pin.lon,
                  bedrooms: pin.bedrooms, state: state, metric: pin.metric, asOf: asOf, orgId: pin.orgId)
    }

    private var stateLine: some View {
        Button {
            openDatum = Datum(key: "unit.tonight", label: nightWords, value: shown.stateWords(nightWords),
                              definition: stateDefinition, cite: stateCite, asOf: shown.asOf, isEstimate: false)
        } label: {
            HStack(spacing: 8) {
                Circle().fill(shown.stateColor).frame(width: 10, height: 10)
                Text(shown.stateWords(nightWords).capitalizedFirst).font(.subheadline.weight(.semibold))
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
        case .villa: return "Whether \(nightWords) is blocked on the calendars we can read for this villa (agency and booking-site calendars). Unknown means no calendar we read covers tonight."
        case .restaurant: return "A public calendar observation. Only the restaurant can confirm a table for your party."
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
        if reading && nights.isEmpty && rates.isEmpty { ProgressView("Reading calendars and rates…") }
        if !nights.isEmpty {
            NightStrip(nights: nights, selection: $selectedNight) { openDatum = $0 }
        }
        request
        if !rates.isEmpty {
            VillaRates(rates: rates, bedrooms: listing?.bedrooms ?? pin.bedrooms,
                       date: selectedNight ?? IslandDay.key(.now)) { openDatum = $0 }
        }
        if let by = listing?.listed_by, !by.isEmpty {
            SectionCard(title: "Listed by") {
                FlowRow(items: by) { a in
                    Text(a).font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .glassEffect(.regular, in: .capsule)
                }
            }
        }

    }

    // ─── Restaurant ─────────────────────────────────────────────────────────

    @ViewBuilder private var restaurantSections: some View {
        let services = live.tables(.now).filter { $0.matches(pin) }
        SectionCard(title: "Tables tonight") {
            VStack(alignment:.leading,spacing:10) {
                if services.isEmpty {
                    Text("No table was checked for tonight. Ask the restaurant.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(services) { night in
                    VenueRow(name:night.venue,area:pin.area,night:night)
                }
                if !services.isEmpty {
                    Text(VenueNight.caution).font(.footnote).foregroundStyle(.secondary)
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

    private var event: TonightEvent? { live.tonight.first { "pulse:\($0.id)" == pin.id } }

    @ViewBuilder private var eventSections: some View {
        if let e = event {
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
        if selectedNight == nil { selectedNight = night }
        let t0 = Date()
        guard pin.kind == .villa else { Diagnostics.mark("dossier.open", since: t0); return }
        reading = true
        defer { reading = false }
        async let l = live.listing(unit: pin.id)
        async let n = live.nights(unit: pin.id)
        async let r = live.rates(unit: pin.id)
        // The three reads are independent. Retain every successful section if a retry fails.
        var missing: [String] = []
        do { nights = try await n } catch { missing.append("calendar") }
        do { rates = try await r } catch { missing.append("rates") }
        do { listing = try await l } catch { missing.append("listing") }
        if Task.isCancelled { loaded = false; return }
        if !missing.isEmpty { loadNote = "Couldn’t refresh the " + missing.formatted() + "." }
        Diagnostics.mark("dossier.open", since: t0, count: nights.count + rates.count)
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

/// Two weeks at a time, with a date and a separate target for every reported night.
struct NightStrip: View {
    let nights: [IslandLive.NightRow]
    @Binding var selection: String?
    let onTap: (Datum) -> Void
    private static func explanation(_ n: IslandLive.NightRow, state: PinState) -> String {
        guard let count = n.calendars, count > 0 else { return "No calendar covers this night." }
        let coverage = count == 1 ? "One listing calendar covers this night." : "\(count) listing calendars cover this night."
        switch state {
        case .taken: return coverage + " At least one marks it unavailable. A block can be a hold, a private stay or a reservation."
        case .closed: return coverage + " At least one marks this date closed or off sale."
        case .free: return coverage + " We saw no block. Ask the agency to confirm availability."
        default: return coverage + " The status is unknown."
        }
    }

    private static let wd: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE d MMM"; f.timeZone = TimeZone(identifier: "UTC"); return f }()

    @State private var offset = 0
    private let pageSize = 14
    private static let monthDay: DateFormatter = {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "d MMM"
        return f
    }()
    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "EEE"
        return f
    }()

    private func dateLabel(_ row: IslandLive.NightRow) -> String {
        LooseDate.parse(row.night).map { Self.monthDay.string(from: $0) } ?? row.night
    }

    private func night(_ row: IslandLive.NightRow) -> some View {
        let state = PinState(loose: row.state)
        let date = LooseDate.parse(row.night)
        let title = date.map { Self.wd.string(from: $0) } ?? row.night
        let label = state == .taken ? "Marked unavailable" : state == .free ? "Marked free" : state == .closed ? "Closed" : "Unknown"
        let selected = (selection ?? IslandDay.key(.now)) == row.night
        let color: Color = state == .taken ? .lofficielRed : state == .free ? .green : .secondary
        return Button {
            selection = row.night
            onTap(Datum(key: "night.\(row.night)", label: title, value: label,
                        definition: Self.explanation(row, state: state),
                        cite: "Agency and listing calendars · latest read for this night", asOf: LooseDate.parse(row.as_of), isEstimate: false))
        } label: {
            VStack(spacing: 2) {
                Text(date.map { Self.weekday.string(from: $0) } ?? "–")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.65)
                Text(Int(row.night.suffix(2)).map(String.init) ?? "–")
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .strikethrough(state == .taken || state == .closed, color: color)
                Capsule().fill(color).frame(width: 14, height: 3)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(color.opacity(0.08), in: .rect(cornerRadius: 8))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary, lineWidth: 1.5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("night.\(row.night)")
    }

    var body: some View {
        let taken = nights.filter { PinState(loose: $0.state) == .taken }.count
        let known = nights.filter { PinState(loose: $0.state) != .unknown }.count
        let start = min(offset, max(0, nights.count - 1) / pageSize * pageSize)
        let page = nights.dropFirst(start).prefix(pageSize)
        SectionCard(title: "Next \(nights.count) nights") {
            VStack(alignment: .leading, spacing: 8) {
                if let first = page.first, let last = page.last {
                    HStack {
                        Button { offset = max(0, start - pageSize) } label: {
                            Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .disabled(start == 0)
                        .accessibilityLabel("Earlier nights")
                        Spacer()
                        Text(first.night == last.night ? dateLabel(first) : dateLabel(first) + " – " + dateLabel(last))
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button { offset = start + pageSize } label: {
                            Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .disabled(start + pageSize >= nights.count)
                        .accessibilityLabel("Later nights")
                    }.buttonStyle(.plain)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 4) {
                    ForEach(page, id: \.night) { row in night(row) }
                }
                Text("Choose a night to see its calendars and rates.").font(.caption).foregroundStyle(.secondary)
                Button {
                    onTap(Datum(key: "nights.taken", label: "nights marked unavailable in the next \(nights.count)",
                                value: "\(taken) of \(known)",
                                definition: "Nights blocked on the calendars we read, out of the nights those calendars cover. Nights no calendar covers are left out.",
                                cite: "v_unit_nights · agency and listing calendars", asOf: nights.compactMap { LooseDate.parse($0.as_of) }.max(), isEstimate: false))
                } label: {
                    Text(known == 0 ? "No nights covered" : "\(taken) of \(known) nights marked unavailable").font(.caption).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                if taken > 0 {
                    Text("Dates may be blocked for a hold, a private stay or a reservation.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            if let selection, let at = nights.firstIndex(where: { $0.night == selection }) { offset = at / pageSize * pageSize }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dossier.nights")
    }
}

/// Only an explicit date range and matching bedroom count support the lead price list.
/// Preserve overlapping seasons and currencies without inferring which one applies.
struct VillaRates: View {
    private struct Offer: Identifiable {
        let id: Int
        let rate: IslandLive.RateRow
        let rooms: Int?
        var agency: String { rate.agency ?? rate.host ?? "Agency" }
    }
    let rates: [IslandLive.RateRow]
    let bedrooms: Int?
    let date: String
    let onTap: (Datum) -> Void

    private var groups: (matched: [Offer], unknown: [Offer], other: [Offer]) {
        var matched: [Offer] = [], unknown: [Offer] = [], other: [Offer] = []
        for (index, r) in rates.enumerated() {
            let item = Offer(id: index, rate: r, rooms: r.roomCount)
            if !r.covers(date) { other.append(item) }
            else if bedrooms == nil || item.rooms == nil { unknown.append(item) }
            else if item.rooms == bedrooms { matched.append(item) }
            else { other.append(item) }
        }
        return (matched, unknown, other)
    }

    var body: some View {
        let result = groups
        SectionCard(title: "Rates by agency · " + IslandDay.label(date, "EEE d MMM")) {
            if rates.count >= 1000 { Text("Showing the first 1,000 published rates.").font(.caption) }
            if result.matched.isEmpty {
                Text("No rate confirms both this date and bedroom count.").font(.subheadline)
            } else {
                offers(result.matched)
            }
            if !result.unknown.isEmpty {
                DisclosureGroup("For this date, bedrooms unconfirmed (\(result.unknown.count))") {
                    offers(result.unknown)
                }.font(.subheadline)
            }
            if !result.other.isEmpty {
                DisclosureGroup("Other dates or configurations (\(result.other.count))") {
                    offers(result.other)
                }.font(.subheadline)
            }
            Text("Agencies can publish overlapping seasons. Confirm the applicable rate, minimum stay and fees before booking.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dossier.rates")
    }

    private func offers(_ list: [Offer]) -> some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(list) { item in
                offer(item)
            }
        }
    }

    private func offer(_ item: Offer) -> some View {
        let r = item.rate
        let rooms = item.rooms.map { "\($0) " + ($0 == 1 ? "bedroom" : "bedrooms") } ?? "Bedrooms unspecified"
        let dates = r.season_start.flatMap { start in r.season_end.map { end in
            IslandDay.label(start, start.prefix(4) == end.prefix(4) ? "d MMM" : "d MMM yyyy") + " – " + IslandDay.label(end, "d MMM yyyy")
        } } ?? "Dates unconfirmed"
        let minimum = r.min_nights.map { "Minimum \($0) " + ($0 == 1 ? "night" : "nights") }
        let terms = [rooms, r.season_label, minimum].compactMap { $0 }.joined(separator: " · ")
        let value = price(r.rate_per_night?.value, r.currency) + " / night"
        let total = price(r.rate?.value, r.currency) + (r.rate_unit.map { " / " + $0 } ?? "")
        return Button {
            onTap(Datum(key: "rate.\(item.id)", label: item.agency + " rate", value: value,
                        definition: [terms, dates, total].joined(separator: "\n"),
                        cite: item.agency + " rate table", asOf: LooseDate.parse(r.observed_at), isEstimate: false,
                        sourceURL: r.source_url.flatMap(URL.init(string:))))
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.agency).font(.subheadline.weight(.semibold))
                Text(value).monospacedDigit().font(.subheadline)
                Text(terms).font(.caption).foregroundStyle(.secondary)
                Text(dates).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("rate." + String(item.id))
    }

    private func price(_ value: Double?, _ currency: String?) -> String {
        guard let value else { return "—" }
        return (currency ?? "Currency unknown") + " " + value.formatted(.number.precision(.fractionLength(0...2)))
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
