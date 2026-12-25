// FeedViews.swift — the drawer's two lists: the latest bookings and tonight.

import SwiftUI

struct BookingFeed: View {
    let cards: [BookingCard]
    let pins: [IslandPin]
    let failure: String?
    let onOpen: (BookingCard) -> Void
    @State private var freed = false

    /// Booked stays by default, newest sighting first; freed stays on their own filter.
    private var shown: [BookingCard] {
        cards.filter { ($0.change == "released") == freed }
             .sorted { ($0.observedAt ?? .distantPast) > ($1.observedAt ?? .distantPast) }
    }

    var body: some View {
        if cards.isEmpty {
            ContentUnavailableView {
                Label(failure == nil ? "No calendar changes yet" : "Calendars didn’t load", systemImage: "calendar.badge.clock")
            } description: {
                Text(failure ?? "Villa calendars are read every morning at 05:15. New stays appear here as they turn taken.")
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    let booked = cards.filter { $0.change != "released" }.count
                    Picker("", selection: $freed) {
                        Text("Blocked \(booked)").tag(false)
                        Text("Reopened \(cards.count - booked)").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("feed.change")
                    ForEach(shown) { c in BookingCardView(card: c, onOpen: { onOpen(c) }) }
                }
                .padding(.horizontal, 12).padding(.bottom, 24)
            }
            .accessibilityIdentifier("feed.list")
        }
    }
}

struct BookingCardView: View {
    let card: BookingCard
    let onOpen: () -> Void
    @State private var valueOpen = false

    private var valueDatum: Datum {
        Datum(key: "booking.value.\(card.id)", label: "rate estimate", value: Fmt.usd(card.valueUSD),
              definition: "The length of this calendar change multiplied by the agency’s published nightly rate. A blocked date may be a hold, a private stay or a reservation."
                + (card.valueUSD == nil ? " No published rate covers these nights, so there is no value." : ""),
              cite: "booking_event, priced from \(card.rateSource ?? "the agency rate tables")",
              asOf: card.observedAt, isEstimate: true)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: { Haptics.touch(); onOpen() }) {
                HStack(spacing: 12) {
                    Image(systemName: card.change == "released" ? "circle.dashed" : "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(card.change == "released" ? Color.secondary : Color.lofficielRed)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text([card.bedrooms.map { "\($0)-bed" }, card.area].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline.weight(.semibold))
                        Text("\(Fmt.span(card.nightStart, card.nightEnd))\(card.nights.map { " · \($0) night\($0 == 1 ? "" : "s")" } ?? "")")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("\(card.change == "released" ? "Reopened" : "Marked unavailable") · seen \(AsOf.relative(card.observedAt))")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("feed.card")

            Button { Haptics.touch(); valueOpen = true } label: {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(card.valueUSD == nil ? "—" : "≈\(Fmt.usd(card.valueUSD))")
                        .font(.system(.subheadline, design: .rounded).weight(.semibold)).monospacedDigit()
                    Text("estimate").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .tint(.primary)
            .accessibilityIdentifier("feed.value")
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .sheet(isPresented: $valueOpen) { DefinitionSheet(datum: valueDatum) }
    }
}

// ─── Tonight ────────────────────────────────────────────────────────────────

struct TonightList: View {
    let live: IslandLive
    let onOpen: (IslandPin) -> Void

    /// One calendar read for each service, with its own observation time.
    private var restaurants: [VenueNight] {
        live.tables(.now).sorted {
            if $0.venue == $1.venue { return ($0.meal ?? "") < ($1.meal ?? "") }
            return $0.venue.localizedStandardCompare($1.venue) == .orderedAscending
        }
    }
    private func pin(for n: VenueNight) -> IslandPin? {
        live.pins.first { n.matches($0) }
    }
    private var events: [IslandPin] { live.pins.filter { $0.kind == .event } }

    var body: some View {
        if restaurants.isEmpty && live.tonight.isEmpty && events.isEmpty {
            let failed = live.failures["pulse"] != nil || live.failures["venues"] != nil
            ContentUnavailableView {
                Text(failed ? "Tonight’s list didn’t load" : "Nothing listed for tonight yet")
            } description: {
                Text(failed ? "Check your connection." : "Restaurants are checked at 16:00. Parties appear as they’re announced.")
            } actions: {
                if failed { Button("Try again") { Task { await live.refreshAll() } }.buttonStyle(.glass) }
            }
        } else {
            List {
                let parties = live.tonight.filter { !$0.isNotice }
                if !parties.isEmpty || !events.isEmpty {
                    Section("Parties and events") {
                        ForEach(parties) { e in
                            Button { open(event: e) } label: { EventRow(event: e) }.buttonStyle(.plain)
                        }
                        ForEach(events.filter { p in !live.tonight.contains { "pulse:\($0.id)" == p.id } }) { p in
                            Button { onOpen(p) } label: {
                                Label(p.name, systemImage: "sparkles")
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if !restaurants.isEmpty {
                    Section {
                        ForEach(restaurants) { n in
                            if let p = pin(for: n) {
                                Button { Haptics.touch(); onOpen(p) } label: { VenueRow(name: n.venue, area: p.area, night: n) }
                                    .buttonStyle(.plain)
                            } else {
                                VenueRow(name: n.venue, area: nil, night: n)
                            }
                        }
                    } header: {
                        Text("Tables tonight")
                    } footer: {
                        Text(VenueNight.caution)
                    }
                }
                let notices = live.tonight.filter(\.isNotice)
                if !notices.isEmpty {
                    Section {
                        ForEach(notices) { e in
                            Button { open(event: e) } label: { EventRow(event: e) }.buttonStyle(.plain)
                        }
                    } header: {
                        Text("Island notices")
                    } footer: {
                        Text("Water and power notices as the utilities publish them.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .listStyle(.insetGrouped)
            .accessibilityIdentifier("tonight.list")
        }
    }

    private func open(event e: TonightEvent) {
        if let org = e.orgId, let p = live.pins.first(where: { $0.orgId == org }) { onOpen(p); return }
        onOpen(IslandPin(id: "pulse:\(e.id)", kind: .event, name: e.headline, area: e.area,
                         lat: e.lat ?? 0, lon: e.lon ?? 0, bedrooms: nil, state: .live, metric: nil,
                         asOf: e.startsAt, orgId: e.orgId))
    }
}

struct EventRow: View {
    /// "All day" when the source gives only the date (island midnight to midnight), else the start time.
    private var timeWords: String {
        guard let s = event.startsAt else { return "—" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/St_Barthelemy") ?? .current
        if let e = event.endsAt, e.timeIntervalSince(s) >= 23 * 3600,
           cal.component(.hour, from: s) == 0, cal.component(.minute, from: s) == 0 {
            return "All day"
        }
        return Self.t.string(from: s)
    }
    let event: TonightEvent
    /// Venue · area: the columns when present, else the note's first two parts.
    private var place: String {
        let cols = [event.venue, event.area].compactMap { $0 }
        if !cols.isEmpty { return cols.joined(separator: " · ") }
        return (event.note ?? "").components(separatedBy: " · ").prefix(2).joined(separator: " · ")
    }
    private static let t: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; f.timeZone = TimeZone(identifier: "America/St_Barthelemy"); return f
    }()
    var body: some View {
        HStack(spacing: 12) {
            Text(timeWords)
                .font(.system(.subheadline, design: .rounded).weight(.semibold)).monospacedDigit()
                .frame(width: 48, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.headline).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

struct VenueRow: View {
    let name: String
    let area: String?
    let night: VenueNight
    private var tint: Color { night.table == .request ? Color.orange : .secondary }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "fork.knife").foregroundStyle(tint).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.weight(.semibold))
                let detail = [area, night.meal].compactMap { $0 }.joined(separator: " · ")
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            VStack(alignment:.trailing,spacing:4) {
                Text(night.reading).font(.footnote.weight(.semibold))
                Text(night.readTime(.now)).font(.caption2).foregroundStyle(.secondary)
            }.multilineTextAlignment(.trailing)
        }
        .contentShape(Rectangle())
    }
}
