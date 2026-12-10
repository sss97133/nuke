// FeedViews.swift — the drawer's two lists: the latest bookings and tonight.

import SwiftUI

struct BookingFeed: View {
    let cards: [BookingCard]
    let pins: [IslandPin]
    let failure: String?
    let onOpen: (BookingCard) -> Void

    var body: some View {
        if cards.isEmpty {
            ContentUnavailableView {
                Label(failure == nil ? "No bookings read yet" : "Bookings didn't load", systemImage: "calendar.badge.clock")
            } description: {
                Text(failure ?? "Villa calendars are read every morning at 05:15. New stays appear here as they turn taken.")
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(cards) { c in BookingCardView(card: c, onOpen: { onOpen(c) }) }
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
        Datum(key: "booking.value.\(card.id)", label: "stay value (estimate)", value: Fmt.usd(card.valueUSD),
              definition: "The nights of this stay × the agency's published nightly rate for that season. The price actually agreed is private, so this is an estimate."
                + (card.valueUSD == nil ? " No published rate covers these nights, so there is no value." : ""),
              cite: "booking_event, priced from \(card.rateSource ?? "the agency rate tables")",
              asOf: card.observedAt, isEstimate: true)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: { Haptics.touch(); onOpen() }) {
                HStack(spacing: 12) {
                    Image(systemName: card.change == "released" ? "calendar.badge.minus" : "calendar.badge.checkmark")
                        .font(.title3)
                        .foregroundStyle(card.change == "released" ? Color.secondary : Color.lofficielRed)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text([card.bedrooms.map { "\($0)-bed" }, card.area].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline.weight(.semibold))
                        Text("\(Fmt.span(card.nightStart, card.nightEnd))\(card.nights.map { " · \($0) nights" } ?? "")")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("\(card.change == "released" ? "Freed" : "Booked") · seen \(AsOf.relative(card.observedAt))")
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
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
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

    private var restaurants: [IslandPin] {
        live.pins.filter { $0.kind == .restaurant && $0.state != .unknown }
            .sorted { ($0.metric ?? -1) > ($1.metric ?? -1) }
    }
    private var events: [IslandPin] { live.pins.filter { $0.kind == .event } }

    var body: some View {
        if restaurants.isEmpty && live.tonight.isEmpty && events.isEmpty {
            ContentUnavailableView("Nothing read for tonight yet", systemImage: "moon.stars",
                                   description: Text("Restaurant tables are read at 16:00; parties as they are announced."))
        } else {
            List {
                if !live.tonight.isEmpty || !events.isEmpty {
                    Section("Parties and events") {
                        ForEach(live.tonight) { e in
                            Button { open(event: e) } label: { EventRow(event: e) }.buttonStyle(.plain)
                        }
                        ForEach(events.filter { p in !live.tonight.contains { $0.id == p.id } }) { p in
                            Button { onOpen(p) } label: {
                                Label(p.name, systemImage: "sparkles")
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if !restaurants.isEmpty {
                    Section {
                        ForEach(restaurants) { p in
                            Button { Haptics.touch(); onOpen(p) } label: { VenueRow(pin: p, night: live.venues.first { $0.unitId == p.id }) }
                                .buttonStyle(.plain)
                        }
                    } header: {
                        Text("Tables tonight")
                    } footer: {
                        Text("Covers booked against each restaurant's own usual night. Read at 16:00 from the booking pages.")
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
            Text(event.startsAt.map { Self.t.string(from: $0) } ?? "—")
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
    let pin: IslandPin
    let night: VenueNight?
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "fork.knife").foregroundStyle(pin.stateColor).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(pin.name).font(.subheadline.weight(.semibold))
                Text(pin.state == .requestOnly ? "Request only" : (pin.area ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if pin.state == .requestOnly {
                Text("request only").font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3).glassEffect(.regular, in: .capsule)
            } else if let m = pin.metric {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Fmt.pct(m)).font(.system(.subheadline, design: .rounded).weight(.semibold)).monospacedDigit()
                    if let b = night?.baselineFill {
                        let d = m - b
                        Text("\(d >= 0 ? "+" : "−")\(Int(abs(d) * 100)) vs usual")
                            .font(.caption2).foregroundStyle(d >= 0 ? Color.lofficielRed : Color.secondary)
                    }
                }
                FillBar(value: m, baseline: night?.baselineFill).frame(width: 54, height: 6)
            }
        }
        .contentShape(Rectangle())
    }
}

/// A thin bar: fill tonight, with a tick at the venue's usual fill.
struct FillBar: View {
    let value: Double
    let baseline: Double?
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.2))
                Capsule().fill(Color.lofficielRed).frame(width: g.size.width * min(max(value, 0), 1))
                if let b = baseline {
                    Rectangle().fill(.primary).frame(width: 1.5, height: g.size.height + 4)
                        .offset(x: g.size.width * min(max(b, 0), 1) - 0.75)
                }
            }
        }
    }
}
