// CareerDays.swift — the single days behind a year: one car's work days, and everything on one day.

import SwiftUI

/// One car in one year, day by day. The same two marks, for one day at a time.
struct CareerCarDays: View {
    let model: CareerModel
    let pick: CareerCarPick
    @State private var opened: CareerRecord.Session?

    var body: some View {
        let car = model.years.first { $0.year == pick.year }?.cars.first { $0.id == pick.car }
        List {
            if let car, let row = car.owner.car {
                Section {
                    NavigationLink { VehicleDetailView(vehicleId: row.id, embedInNavigationStack: false) } label: {
                        NukeVehicleCard(size: .row, photoURL: NukeImage.thumb(row.photo, width: 300), maxPixel: 300,
                                        name: CareerWords.name(car.owner), year: row.year, make: row.make, model: row.model,
                                        detail: CareerWords.days(car))
                    }
                } footer: { CareerReadings(sessions: car.sessions) }
                Section {
                    ForEach(car.sessions) { session in
                        CareerSessionRow(model: model, session: session, title: CareerWords.day(session.day), place: model.record?.label(session.place)) {
                            opened = session
                        }
                    }
                }
            }
        }
        .navigationTitle(String(pick.year))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { CareerPhotosOfDay(session: $0) }
    }
}

/// One day: the cars worked on, and this phone's own photos of it.
struct CareerDaySheet: View {
    let model: CareerModel
    let day: Int
    @State private var opened: CareerRecord.Session?
    @State private var library = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let work = model.years.first { $0.year == CareerDay.year(day) }?.cars.flatMap { car in
            car.sessions.filter { $0.day == day }.map { Work(owner: car.owner, session: $0) }
        } ?? []
        // Each place once, over the cars worked on there; work without a place last.
        let places = Dictionary(grouping: work) { model.record?.label($0.session.place) }
        let photos = model.phone?.day(day)?.photos ?? 0
        if work.isEmpty, photos > 0, let phone = model.phone {
            PhotoDaySheet(days: phone, day: day)
        } else {
            NavigationStack {
                List {
                    ForEach(places.keys.sorted(by: Self.before), id: \.self) { place in
                        Section {
                            ForEach(places[place] ?? []) { row in
                                CareerSessionRow(model: model, session: row.session, title: CareerWords.name(row.owner), car: row.owner.car) {
                                    opened = row.session
                                }
                            }
                        } header: {
                            if let place { Text(place) }
                        } footer: {
                            if place == places.keys.max(by: Self.before) { CareerReadings(sessions: work.map(\.session)) }
                        }
                    }
                    if photos > 0 {
                        Button { library = true } label: {
                            Label("\(CareerWords.photos(photos)) on this phone", systemImage: "photo.on.rectangle")
                        }
                        .accessibilityIdentifier("career.day.photos")
                    }
                    if work.isEmpty, photos == 0 {
                        Text(place.map { "Photos at \($0). No work on record." } ?? "Photos, and no work on record.").foregroundStyle(.secondary)
                    }
                }
                .navigationTitle(PhotoDaysWords.dayTitle(day))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .sheet(item: $opened) { CareerPhotosOfDay(session: $0) }
                .sheet(isPresented: $library) { if let phone = model.phone { PhotoDaySheet(days: phone, day: day) } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private static func before(_ a: String?, _ b: String?) -> Bool { (a ?? "\u{10FFFF}") < (b ?? "\u{10FFFF}") }

    private struct Work: Identifiable {
        let owner: CareerRecord.Owner
        let session: CareerRecord.Session
        var id: String { session.id }
    }

    private var place: String? {
        guard case .place(let id) = model.years.first(where: { $0.year == CareerDay.year(day) })?.marks[day]?.spot else { return nil }
        return model.record?.label(id)
    }
}

private struct CareerSessionRow: View {
    let model: CareerModel
    let session: CareerRecord.Session
    let title: String
    var car: CareerRecord.Car? = nil
    /// Left out where the list already says it.
    var place: String? = nil
    let open: () -> Void
    @State private var whole = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let detail = [place, session.photos > 0 ? CareerWords.photos(session.photos) : nil].compactMap { $0 }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: NukeSpace.xs) {
            HStack(spacing: NukeSpace.sm) {
                Button(action: open) {
                    if let car {
                        NukeVehicleCard(size: .row, photoURL: NukeImage.thumb(car.photo, width: 300), maxPixel: 300, name: title,
                                        year: car.year, make: car.make, model: car.model, detail: detail) {
                            CareerSaid(model: model, sessions: [session], key: session.id)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title).monospacedDigit()
                            if !detail.isEmpty { Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                            CareerSaid(model: model, sessions: [session], key: session.id)
                        }
                        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("career.session.\(session.id)")
                CareerMarks(model: model, sessions: [session], key: session.id, what: "\(title), \(CareerWords.day(session.day))")
            }
            // What the day is said to have been about, so there is something to answer. A tap shows the rest of it.
            if let words = session.title {
                Text(words).font(.footnote).lineLimit(whole ? nil : type.isAccessibilitySize ? 6 : 3)
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.snappy) { whole.toggle() } }
                    .accessibilityIdentifier("career.reading")
            }
        }
    }
}

/// Says once where the words under the days come from.
private struct CareerReadings: View {
    let sessions: [CareerRecord.Session]

    var body: some View {
        if sessions.contains(where: { $0.title != nil }) {
            Text("Descriptions are read from the photos.").accessibilityIdentifier("career.readings")
        }
    }
}

/// The car's own photos of that day, through the garage's day sheet.
private struct CareerPhotosOfDay: View {
    let session: CareerRecord.Session

    var body: some View {
        DayDrillSheet(vehicleId: session.car, day: DayRecord(day: CareerDay.key(session.day), photos: session.photos),
                      analyze: { VehicleDetailView.analyzedPhoto($0, vehicleId: session.car) })
    }
}

/// The map's own terms, as the server words them.
struct CareerTerms: View {
    let definitions: [String: String]

    var body: some View {
        List {
            ForEach(CareerWords.terms.filter { definitions[$0.key] != nil }, id: \.key) { term in
                VStack(alignment: .leading, spacing: 2) {
                    Text(term.title).font(.headline)
                    Text(definitions[term.key] ?? "").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("How it’s counted")
        .navigationBarTitleDisplayMode(.inline)
    }
}
