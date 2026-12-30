// CareerDays.swift — the single days behind a year: one car's work days, and everything on one day.

import SwiftUI

/// One car in one year, day by day. The same two marks, for one day at a time.
struct CareerCarDays: View {
    let model: CareerModel
    let pick: CareerCarPick
    @State private var opened: CareerOpenedDay?

    var body: some View {
        let car = model.years.first { $0.year == pick.year }?.cars.first { $0.id == pick.car }
        let days = car.map { car in car.days.map { CareerOpenedDay(owner: car.owner, work: $0) } } ?? []
        List {
            if let car, let row = car.owner.car {
                NavigationLink { VehicleDetailView(vehicleId: row.id, embedInNavigationStack: false) } label: {
                    NukeVehicleCard(size: .row, photoURL: NukeImage.thumb(row.photo, width: 300), maxPixel: 300,
                                    name: CareerWords.name(car.owner), year: row.year, make: row.make, model: row.model,
                                    detail: CareerWords.days(car.days))
                }
                let first = days.first { !$0.work.titles(alone: false).isEmpty }?.id
                Section {
                    ForEach(days) { day in
                        CareerDayRow(model: model, day: day, title: CareerWords.day(day.work.day), place: model.record?.label(day.work.place),
                                     readings: day.work.titles(alone: false), explains: day.id == first) { opened = day }
                    }
                }
            }
        }
        .task(id: days.map(\.shots)) { await model.count(days.map(\.shots)) }
        .navigationTitle(String(pick.year))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { CareerPhotosOfDay(model: model, day: $0) }
    }
}

/// One day: the cars worked on, and this phone's own photos of it.
struct CareerDaySheet: View {
    let model: CareerModel
    let day: Int
    @State private var opened: CareerOpenedDay?
    @State private var library = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let work = model.years.first { $0.year == CareerDay.year(day) }?.cars.flatMap { car in
            car.days.filter { $0.day == day }.map { CareerOpenedDay(owner: car.owner, work: $0) }
        } ?? []
        // Each place once, over the cars worked on there; work without a place last.
        let places = Dictionary(grouping: work) { model.record?.label($0.work.place) }
        let order = places.keys.sorted(by: Self.before)
        let first = order.lazy.flatMap { places[$0] ?? [] }.first { !$0.work.titles(alone: true).isEmpty }?.id
        let photos = model.phone?.day(day)?.photos ?? 0
        if work.isEmpty, photos > 0, let phone = model.phone {
            PhotoDaySheet(days: phone, day: day)
        } else {
            NavigationStack {
                List {
                    ForEach(order, id: \.self) { place in
                        Section {
                            ForEach(places[place] ?? []) { row in
                                CareerDayRow(model: model, day: row, title: CareerWords.name(row.owner), car: row.owner.car,
                                             readings: row.work.titles(alone: true), explains: row.id == first) { opened = row }
                            }
                        } header: {
                            if let place { Text(place) }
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
                .task(id: work.map(\.shots)) { await model.count(work.map(\.shots)) }
                .sheet(item: $opened) { CareerPhotosOfDay(model: model, day: $0) }
                .sheet(isPresented: $library) { if let phone = model.phone { PhotoDaySheet(days: phone, day: day) } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private static func before(_ a: String?, _ b: String?) -> Bool { (a ?? "\u{10FFFF}") < (b ?? "\u{10FFFF}") }

    private var place: String? {
        guard case .place(let id) = model.years.first(where: { $0.year == CareerDay.year(day) })?.marks[day]?.spot else { return nil }
        return model.record?.label(id)
    }
}

/// One car on one day, under the car's name or under the day's.
private struct CareerDayRow: View {
    let model: CareerModel
    let day: CareerOpenedDay
    let title: String
    var car: CareerRecord.Car? = nil
    /// Left out where the list already says it.
    var place: String? = nil
    let readings: [String]
    /// The first row with a description says where descriptions come from.
    let explains: Bool
    let open: () -> Void
    @State private var whole = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let work = day.work
        let removed = if case .removed = day.owner { true } else { false }
        // Only a number the sheet shows too.
        let detail = [removed ? "Removed record" : nil, place, model.photos[day.shots].map(CareerWords.photos)].compactMap { $0 }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: NukeSpace.xs) {
            CareerLine(beside: .center) {
                Button(action: open) {
                    if let car {
                        NukeVehicleCard(size: .row, photoURL: NukeImage.thumb(car.photo, width: 300), maxPixel: 300, name: title,
                                        year: car.year, make: car.make, model: car.model, detail: detail) {
                            CareerSaid(model: model, days: [work], key: day.id)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title).monospacedDigit()
                            if !detail.isEmpty { Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                            CareerSaid(model: model, days: [work], key: day.id)
                        }
                        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("career.workday.\(day.id)")
                CareerMarks(model: model, days: [work], key: day.id, what: car == nil ? title : "\(title), \(CareerWords.day(work.day))")
            }
            // What the day is said to have been about, so there is something to answer. A tap shows the rest of it.
            if !readings.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    if explains {
                        Text("Read from the photos").font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("career.readings")
                    }
                    ForEach(Array(readings.enumerated()), id: \.offset) { _, words in
                        Text(words).font(.footnote).lineLimit(whole ? nil : type.isAccessibilitySize ? 6 : 3)
                            .accessibilityIdentifier("career.reading")
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.snappy) { whole.toggle() } }
            }
        }
    }
}

/// The person's photos of that day on the car, over every record it was kept on, through the garage's day sheet. That
/// sheet's own reading is by UTC day, which would open an evening on the next day's photos.
private struct CareerPhotosOfDay: View {
    let model: CareerModel
    let day: CareerOpenedDay
    @State private var filed: String?

    var body: some View {
        let shots = day.shots
        DayDrillSheet(vehicleId: shots.cars.first ?? "", day: DayRecord(day: CareerDay.key(day.work.day)),
                      analyze: { VehicleDetailView.analyzedPhoto($0, vehicleId: $0.vehicle_id ?? "") }, note: filed,
                      read: {
                          let read = try await model.photos(of: shots)
                          filed = read.filed
                          return read.photos
                      })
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
