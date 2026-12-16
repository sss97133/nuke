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
