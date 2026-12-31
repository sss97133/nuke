// GarageDayGrid.swift — one car's recorded activity as day squares, the web garage card's MiniBarcode:
// seven rows (Monday to Sunday), one column per week, the last 53 weeks ending today (UTC days). Every day
// that has happened is a heat-0 square; an active day steps through heat 3 … 6 at the garage-wide quartiles
// (GarageAxis), so two cards compare. The day of the photo on screen is outlined.
//
// Not BarcodeTimeline: that one is Sunday-anchored, scrolls and scales per car.

import SwiftUI

struct GarageDayGrid: View {
    let timeline: GarageTimeline?
    let axis: GarageAxis
    /// The day of the photo showing in the card's pager, when it falls in the window.
    var litDay: String? = nil

    private var heat: [Int: Int] {
        var out: [Int: Int] = [:]
        for d in timeline?.days ?? [] {
            guard d.total > 0, let square = square(d.day) else { continue }
            out[square] = axis.heat(d.total)
        }
        return out
    }

    private func square(_ day: String) -> Int? {
        BuildBarcode.epochDay(day).flatMap(axis.cell).map { $0.column * 7 + $0.row }
    }

    var body: some View {
        let heat = heat
        let activeDaysInWindow = heat.count
        DaySquares(columns: GarageAxis.weeks, rows: 7, count: axis.dayCount, heat: heat,
                   outlines: litDay.flatMap(square).map { [(square: $0, color: Color.primary)] } ?? [])
        .accessibilityElement()
        .accessibilityLabel(Text("\(activeDaysInWindow) active \(activeDaysInWindow == 1 ? "day" : "days") recorded in the last year"))
    }
}

extension GarageTimelineDay: Identifiable {
    var id: String { day }

    var record: DayRecord { DayRecord(day: day, photos: photos, events: events, work: work) }

    /// The barcode uses a single count for all non-photo, non-labor activity.
    /// The date list and inspection sheet retain the separate source counts.
    var barcode: DayRecord {
        DayRecord(day: day, photos: photos, events: events + documents, work: work)
    }

    var counts: String {
        [(photos, "photo", "photos"), (work, "work entry", "work entries"),
         (events, "event", "events"), (documents, "document", "documents")]
            .compactMap { count, one, many in count > 0 ? "\(count) \(count == 1 ? one : many)" : nil }
            .joined(separator: " · ")
    }
}

/// The card stays on the garage's common 53-week scale. Open it for all dates
/// on this car, including days that have only work, events or paperwork.
struct GarageRecordedDays: View {
    let vehicle: GarageVehicle
    private let dates: [GarageTimelineDay]
    private let barcode: [DayRecord]
    private let scale: BarcodeScale
    @State private var selected: GarageTimelineDay?

    init(vehicle: GarageVehicle, timeline: GarageTimeline, axis: GarageAxis) {
        scale = .records(steps: axis.steps)
        self.vehicle = vehicle
        dates = timeline.days.filter { $0.total > 0 }.sorted { $0.day > $1.day }
        barcode = dates.map(\.barcode)
    }

    var body: some View {
        List {
            Section {
                Text(vehicle.title.isEmpty ? "Unknown vehicle" : vehicle.title).font(.headline)
                BarcodeTimeline(days: barcode, timeZone: .gmt, scale: scale) { pick in
                    selected = dates.first { $0.day == pick.day }
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8))
            }
            Section {
                ForEach(dates) { day in
                    Button { selected = day } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(Self.displayDate(day.day)).font(.body.weight(.medium))
                                Text(day.counts).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("garage.day.\(day.day)")
                }
            } header: {
                Text("\(dates.count) recorded \(dates.count == 1 ? "day" : "days") · UTC")
            }
        }
        .navigationTitle("Recorded days")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selected) { date in
            DayDrillSheet(vehicleId: vehicle.vehicle_id, day: date.record,
                          analyze: { VehicleDetailView.analyzedPhoto($0, vehicleId: vehicle.vehicle_id) },
                          documents: date.documents)
        }
    }

    private static func displayDate(_ key: String) -> String {
        guard let day = BuildBarcode.epochDay(key) else { return key }
        var format = Date.FormatStyle(date: .abbreviated, time: .omitted)
        format.timeZone = TimeZone(secondsFromGMT: 0)!
        return Date(timeIntervalSince1970: TimeInterval(day) * 86_400).formatted(format)
    }
}
