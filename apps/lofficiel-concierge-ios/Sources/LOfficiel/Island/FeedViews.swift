// FeedViews.swift — the drawer's list: tonight.

import SwiftUI

// ─── Tonight ────────────────────────────────────────────────────────────────

struct TonightList: View {
    let live: IslandLive
    let onOpen: (IslandPin) -> Void

    /// One calendar read for each service, with its own observation time.
    private var restaurants: [VenueNight] {
        live.venues.filter { $0.date == IslandDay.key(.now) }.sorted {
            if $0.venue == $1.venue { return ($0.shift ?? "") < ($1.shift ?? "") }
            return $0.venue.localizedStandardCompare($1.venue) == .orderedAscending
        }
    }
    private func pin(for n: VenueNight) -> IslandPin? {
        live.pins.first { n.matches($0) }
    }

    var body: some View {
        if restaurants.isEmpty && live.tonight.isEmpty {
            let failed = live.failures["pulse"] != nil || live.failures["venues"] != nil
            ContentUnavailableView {
                Text(failed ? "Tonight’s list didn’t load" : "Nothing listed for tonight yet")
            } description: {
                Text(failed ? "Check your connection." : "Restaurant tables appear from 16:00, parties as they’re announced.")
            } actions: {
                if failed { Button("Try again") { Task { await live.refreshAll() } }.buttonStyle(.glass) }
            }
        } else {
            List {
                let parties = live.tonight.filter { !$0.isNotice }
                if !parties.isEmpty {
                    Section("Parties and events") {
                        ForEach(parties) { e in
                            Button { open(event: e) } label: { EventRow(event: e) }.buttonStyle(.plain)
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
                        Text("Restaurant calendars")
                    } footer: {
                        Text("Read from public booking pages. A table can go, or be for another time or party size. Only the restaurant can confirm one.")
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
        let id = "pulse:\(e.id)"
        onOpen(live.pins.first { $0.id == id }
               ?? IslandPin(id: id, kind: .event, name: e.headline, area: e.area, lat: e.lat ?? 0, lon: e.lon ?? 0,
                            bedrooms: nil, state: .live, metric: nil, asOf: nil, orgId: e.orgId))
    }
}

struct EventRow: View {
    /// "All day" when the source gives only the date (island midnight to midnight), else the start time.
    private var timeWords: String {
        guard let s = event.startsAt else { return "—" }
        return event.allDay ? "All day" : Self.t.string(from: s)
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
    private var tint: Color { night.reading == "By request" ? Color.orange : .secondary }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "fork.knife").foregroundStyle(tint).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.weight(.semibold))
                Text([area, night.shift?.capitalized, night.platform].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            VStack(alignment:.trailing,spacing:4) {
                Text(night.reading).font(.footnote.weight(.semibold)).multilineTextAlignment(.trailing)
                Text(night.readTime(.now)).font(.caption2).foregroundStyle(.secondary)
                if !night.readToday(.now) { Text("Not checked today").font(.caption) }
            }
        }
        .contentShape(Rectangle())
    }
}
