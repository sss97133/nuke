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
    @State private var named = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    picture
                    VStack(alignment: .leading, spacing: 0) {
                        PageHead(title: displayName, line: shape, id: "dossier.title", passed: $named)
                        stateLine.padding(.top, 8)
                        switch pin.kind {
                        case .villa: villaSections
                        case .restaurant: restaurantSections
                        case .event: eventSections
                        case .harbour: harbourSections
                        }
                        nearby
                        if pin.kind != .villa { request.padding(.top, 26) }
                        if let loadNote {
                            Text(loadNote).font(.caption).foregroundStyle(.secondary).padding(.top, 18)
                            Button("Try again") { Task { loaded = false; self.loadNote = nil; await load() } }.frame(minHeight: 44)
                        }
                    }
                    .padding(.horizontal, Edition.margin).padding(.top, 18).padding(.bottom, 32)
                }
            }
            .background(Color.roomBackground)
            .pageBar(displayName, named: named)
            .toolbar {
                if pin.lat != 0, let onShowOnMap {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { onShowOnMap(pin) } label: { Image(systemName: "mappin.and.ellipse") }
                            .accessibilityLabel("Show on map")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.tint(.primary)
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

    // ─── Picture and name ───────────────────────────────────────────────────

    /// Its 3D exterior when there is one, then its photographs. A photo from Airbnb is never shown.
    @ViewBuilder private var picture: some View {
        if pin.kind == .villa, let villa = live.villaModels.first(where: { $0.id == pin.id }) {
            ExteriorModelView(villa: villa).id(villa.model_sha256)
        }
        if let photos = listing?.photos?.compactMap(URL.init(string:)), photos.count > 1 {
            PhotoPages(urls: photos, title: displayName, credit: listing?.lead_image_source, id: "dossier.photos")
        } else if let img = listing?.lead_image, let src = listing?.lead_image_source, !src.isEmpty,
           !src.lowercased().contains("airbnb"), let url = URL(string: img) {
            PhotoPages(urls: [url], title: displayName, credit: src, id: "dossier.photos")
        }
    }

    private var shape: String {
        [(listing?.bedrooms ?? pin.bedrooms).map { "\($0) bedrooms" }, listing?.guests.map { "sleeps \($0)" }, pin.area ?? listing?.area]
            .compactMap { $0 }.joined(separator: " · ")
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
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        if reading && nights.isEmpty && rates.isEmpty { ProgressView("Reading calendars and rates…").padding(.top, 26) }
        if nights.contains(where: { PinState(loose: $0.state) != .unknown }) || (!rates.isEmpty && !nights.isEmpty) {
            NightStrip(nights: nights, selection: $selectedNight) { openDatum = $0 }
        } else if !nights.isEmpty {
            // Sixty grey squares would say the same thing sixty times.
            Text("No agency publishes this villa’s calendar. The house can ask for your dates.")
                .font(.subheadline).padding(.top, 18).accessibilityIdentifier("dossier.noCalendar")
        }
        request.padding(.top, 18)
        if !rates.isEmpty {
            VillaRates(rates: rates, bedrooms: listing?.bedrooms ?? pin.bedrooms,
                       date: selectedNight ?? IslandDay.key(.now)) { openDatum = $0 }
        }
        if let by = listing?.listed_by, !by.isEmpty {
            PagePart(label: "Listed by", gap: 10) {
                Text(by.joined(separator: " · ")).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // ─── Restaurant ─────────────────────────────────────────────────────────

    @ViewBuilder private var restaurantSections: some View {
        let services = live.tables(.now).filter { $0.matches(pin) }
        PagePart(label: "Tables tonight", gap: 10) {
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
                    .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.top, 10)
        }
    }

    // ─── Event ──────────────────────────────────────────────────────────────

    private var event: TonightEvent? { live.tonight.first { "pulse:\($0.id)" == pin.id } }

    @ViewBuilder private var eventSections: some View {
        if let e = event {
            PagePart(label: "When and where", gap: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    EventRow(event: e)
                    if let n = e.note { Text(n).font(.callout).foregroundStyle(.secondary) }
                    if let s = e.source { Text("Source: \(s)").font(.caption2).foregroundStyle(.tertiary) }
                }
            }
        }
    }

    @ViewBuilder private var harbourSections: some View {
        PagePart(label: "Harbour", gap: 10) {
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
                PagePart(label: "Nearest dining and events", gap: 10) {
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
        PagePart(label: "Next \(nights.count) nights", gap: 10) {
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
    /// One agency's price for one season. The same season in a second currency is the same line.
    private struct Offer: Identifiable {
        let id: Int
        var rates: [IslandLive.RateRow]
        let rooms: Int?
        var rate: IslandLive.RateRow { rates[0] }
        var agency: String { rate.agency ?? rate.host ?? "Agency" }
        func takes(_ r: IslandLive.RateRow, rooms: Int?) -> Bool {
            r.currency != nil && !rates.contains { $0.currency == r.currency } && self.rooms == rooms
                && r.agency == rate.agency && r.host == rate.host && r.season_label == rate.season_label
                && r.season_start == rate.season_start && r.season_end == rate.season_end && r.min_nights == rate.min_nights
        }
    }
    let rates: [IslandLive.RateRow]
    let bedrooms: Int?
    let date: String
    let onTap: (Datum) -> Void

    private var groups: (matched: [Offer], unknown: [Offer], other: [Offer]) {
        var matched: [Offer] = [], unknown: [Offer] = [], other: [Offer] = []
        func add(_ r: IslandLive.RateRow, _ index: Int, to list: inout [Offer]) {
            let rooms = r.roomCount
            if let at = list.firstIndex(where: { $0.takes(r, rooms: rooms) }) { list[at].rates.append(r) }
            else { list.append(Offer(id: index, rates: [r], rooms: rooms)) }
        }
        for (index, r) in rates.enumerated() {
            if !r.covers(date) { add(r, index, to: &other) }
            else if bedrooms == nil || r.roomCount == nil { add(r, index, to: &unknown) }
            else if r.roomCount == bedrooms { add(r, index, to: &matched) }
            else { add(r, index, to: &other) }
        }
        return (cheapestFirst(matched), unknown, other)
    }

    /// In the currency most of them quote. An agency that quotes only another one comes after.
    private func cheapestFirst(_ list: [Offer]) -> [Offer] {
        let quoted = Dictionary(grouping: list.flatMap(\.rates).compactMap(\.currency)) { $0 }.mapValues(\.count)
        let common = quoted.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        func amount(_ item: Offer) -> Double { item.rates.first { $0.currency == common }?.rate_per_night?.value ?? .infinity }
        return list.sorted { (amount($0), $0.id) < (amount($1), $1.id) }
    }

    var body: some View {
        let result = groups
        PagePart(label: "Price a night · " + IslandDay.label(date, "EEE d MMM"), gap: 10) {
            if rates.count >= 1000 { Text("Showing the first 1,000 published rates.").font(.caption) }
            if result.matched.isEmpty {
                Text("No rate confirms both this date and bedroom count.").font(.subheadline)
            } else {
                offers(result.matched, sameRooms: true)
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

    private func offers(_ list: [Offer], sameRooms: Bool = false) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(list) { item in
                offer(item, sameRooms: sameRooms)
                Divider()
            }
        }
    }

    private func offer(_ item: Offer, sameRooms: Bool) -> some View {
        let r = item.rate
        let rooms = item.rooms.map { "\($0) " + ($0 == 1 ? "bedroom" : "bedrooms") } ?? "Bedrooms unspecified"
        let dates = r.season_start.flatMap { start in r.season_end.map { end in
            IslandDay.label(start, start.prefix(4) == end.prefix(4) ? "d MMM" : "d MMM yyyy") + " – " + IslandDay.label(end, "d MMM yyyy")
        } } ?? "Dates unconfirmed"
        let minimum = r.min_nights.flatMap { $0 > 1 ? "Minimum \($0) nights" : nil }
        let terms = [rooms, r.season_label, minimum].compactMap { $0 }.joined(separator: " · ")
        // Every price here is for the page's own bedroom count, so a line doesn't repeat it.
        let line = [sameRooms ? nil : rooms, r.season_label, minimum, dates].compactMap { $0 }.joined(separator: " · ")
        let night = item.rates.map { price($0.rate_per_night?.value, $0.currency) }.joined(separator: " · ")
        let value = night + " / night"
        let total = item.rates.map { price($0.rate?.value, $0.currency) + ($0.rate_unit.map { " / " + $0 } ?? "") }.joined(separator: "\n")
        return Button {
            onTap(Datum(key: "rate.\(item.id)", label: item.agency + " rate", value: value,
                        definition: [terms, dates, total].joined(separator: "\n"),
                        cite: item.agency + " rate table", asOf: LooseDate.parse(r.observed_at), isEstimate: false,
                        sourceURL: r.source_url.flatMap(URL.init(string:))))
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(item.agency).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(night).fontWeight(.semibold).lineLimit(1)
                    }
                    VStack(alignment: .leading, spacing: 2) { Text(item.agency); Text(night).fontWeight(.semibold) }
                }.font(.subheadline).monospacedDigit()
                Text(line).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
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
