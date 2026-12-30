// CareerSquares.swift — a run of weeks: the app's day squares, coloured by place, and a line under them for the stays.
// A full square is a day with work on record. A dot is a day with photos only.

import SwiftUI

/// Three place colours and one grey, checked pair by pair for light, dark and colour-blind sight.
enum CareerTone {
    private static let light: [UInt32] = [0x257de0, 0xf47230, 0x00b894]
    private static let dark: [UInt32] = [0x338ced, 0xe76624, 0x00a888]

    /// The grey is every other place, and a day whose place isn't known.
    static func color(_ hue: Int?) -> Color {
        let day = hue.map { light[$0] } ?? 0x6b7280, night = hue.map { dark[$0] } ?? 0x6f747d
        return Color(UIColor { trait in
            let v = trait.userInterfaceStyle == .dark ? night : day
            let part = { (shift: UInt32) in CGFloat((v >> shift) & 0xff) / 255 }
            return UIColor(red: part(16), green: part(8), blue: part(0), alpha: 1)  // native-first-allow: a data colour, one per place
        })
    }
}

struct CareerSquares: View {
    let year: CareerYear
    let weeks: CareerWeeks
    let hues: [String: Int]
    /// With a place picked, only its days and stays are drawn.
    let picked: String?

    var body: some View {
        var marks: [Int: DaySquares.Mark] = [:]
        for (day, mark) in year.marks where picked == nil || mark.place == picked {
            if let square = weeks.square(day) {
                marks[square] = .init(color: CareerTone.color(mark.place.flatMap { hues[$0] }), dot: !mark.worked)
            }
        }
        return VStack(alignment: .leading, spacing: 3) {
            DaySquares(columns: weeks.columns, rows: 7, first: weeks.first, count: weeks.count, marks: marks)
            if !year.bands.isEmpty { stays }
        }
    }

    private var stays: some View {
        Canvas { context, size in
            let unit = size.width / (CGFloat(weeks.columns) - 0.16)
            for band in year.bands where picked == nil || band.place == picked {
                guard band.last >= weeks.start, band.first <= weeks.end else { continue }
                let x = weeks.position(max(band.first, weeks.start)) * unit
                let end = weeks.position(min(band.last, weeks.end) + 1) * unit
                let line = CGRect(x: x, y: 0, width: max(size.height, end - x - 1), height: size.height)
                context.fill(Path(roundedRect: line, cornerRadius: size.height / 2), with: .color(CareerTone.color(hues[band.place])))
            }
        }
        .frame(height: 3)
    }
}

/// The open year: two halves with their months, big enough to tap a day.
struct CareerYearDays: View {
    let year: CareerYear
    let hues: [String: Int]
    let picked: String?
    let open: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            ForEach(CareerWeeks.halves(year.year, length: year.length), id: \.start) { weeks in
                VStack(alignment: .leading, spacing: 2) {
                    CareerMonths(weeks: weeks)
                    CareerHalf(year: year, weeks: weeks, hues: hues, picked: picked, open: open)
                }
            }
        }
    }
}

private struct CareerHalf: View {
    let year: CareerYear
    let weeks: CareerWeeks
    let hues: [String: Int]
    let picked: String?
    let open: (Int) -> Void
    @State private var width: CGFloat = 0
    /// VoiceOver's day.
    @State private var focus: Int?

    var body: some View {
        let days = year.marks.filter { $0.key >= weeks.start && $0.key <= weeks.end && (picked == nil || $0.value.place == picked) }
            .keys.sorted()
        CareerSquares(year: year, weeks: weeks, hues: hues, picked: picked)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                guard let day = weeks.day(at: tap.location, width: width),
                      let hit = days.filter({ abs($0 - day) <= 3 }).min(by: { abs($0 - day) < abs($1 - day) }) else { return }
                open(hit)
            })
            .accessibilityElement()
            .accessibilityLabel("\(CareerWords.day(weeks.start, "MMMM")) to \(CareerWords.day(weeks.end, "MMMMyyyy")): \(CareerWords.days(days.count))")
            .accessibilityValue(focus.map { PhotoDaysWords.dayTitle($0) } ?? "")
            .accessibilityHint("Swipe up or down to pick a day. Double-tap to open it.")
            .accessibilityAdjustableAction { direction in
                guard !days.isEmpty else { return }
                let at = focus.flatMap(days.firstIndex(of:)) ?? (direction == .increment ? -1 : days.count)
                focus = days[min(max(at + (direction == .increment ? 1 : -1), 0), days.count - 1)]
            }
            .accessibilityAction { if let day = focus ?? days.last { open(day) } }
            .accessibilityIdentifier("career.days.\(year.year).\(weeks.start == year.jan1 ? 1 : 2)")
    }
}

private struct CareerMonths: View {
    let weeks: CareerWeeks

    var body: some View {
        let year = CareerDay.year(weeks.start)
        let starts = (1...12).map { BuildBarcode.epochDay(year: year, month: $0, day: 1) }.filter { $0 >= weeks.start && $0 <= weeks.end }
        Text(" ").font(.caption2).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                GeometryReader { area in
                    let unit = area.size.width / (CGFloat(weeks.columns) - 0.16)
                    ForEach(starts, id: \.self) { day in
                        Text(CareerWords.day(day, "MMM")).font(.caption2).foregroundStyle(.secondary).fixedSize()
                            .offset(x: weeks.position(day).rounded(.down) * unit)
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)   // a chart's axis; the row says the same in words
            .accessibilityHidden(true)
    }
}
