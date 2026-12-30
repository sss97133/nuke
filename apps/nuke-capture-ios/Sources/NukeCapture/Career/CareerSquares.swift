// CareerSquares.swift — a run of weeks: the app's day squares, coloured by place. A full square is a day with work on
// record. A dot is a day with photos only.

import SwiftUI

/// Three places, elsewhere and unknown: five colours that stay apart for every pair, in light, dark and colour-blind
/// sight, and from the empty square.
enum CareerTone {
    private static let places: [(light: UInt32, dark: UInt32)] = [(0x257de0, 0x338ced), (0xf47230, 0xe76624), (0x00b894, 0x00a888)]
    static let elsewhere = color(0x9a42ae, 0xc142ba)
    static let unknown = color(0x7a808c, 0x5d6169)

    static func color(_ spot: CareerYear.Spot, _ hues: [String: Int]) -> Color {
        switch spot {
        case .place(let id): hues[id].map { color(places[$0].light, places[$0].dark) } ?? elsewhere
        case .elsewhere: elsewhere
        case .unknown: unknown
        }
    }

    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { trait in
            let v = trait.userInterfaceStyle == .dark ? dark : light
            let part = { (shift: UInt32) in CGFloat((v >> shift) & 0xff) / 255 }
            return UIColor(red: part(16), green: part(8), blue: part(0), alpha: 1)  // native-first-allow: a data colour, one per place
        })
    }
}

struct CareerSquares: View {
    let year: CareerYear
    let weeks: CareerWeeks
    let hues: [String: Int]
    /// With a colour picked, only its days are drawn.
    let picked: CareerYear.Spot?

    var body: some View {
        var marks: [Int: DaySquares.Mark] = [:]
        for (day, mark) in year.marks where CareerFold.belongs(mark.spot, to: picked, hues: hues) {
            if let square = weeks.square(day) { marks[square] = .init(color: CareerTone.color(mark.spot, hues), dot: !mark.worked) }
        }
        return DaySquares(columns: weeks.columns, rows: 7, first: weeks.first, count: weeks.count, marks: marks)
    }
}

/// When a person was at one place, along the weeks of a year. Places overlap (two in one week is normal), so each has
/// its own line and none is drawn over another.
struct CareerStayLine: View {
    let spans: [CareerRecord.Span]
    let weeks: CareerWeeks
    let color: Color

    var body: some View {
        Canvas { context, size in
            let unit = size.width / (CGFloat(weeks.columns) - 0.16)
            func line(_ from: Double, _ to: Double) -> Path {
                Path(roundedRect: CGRect(x: from * unit, y: 0, width: max(size.height, (to - from) * unit - 1), height: size.height),
                     cornerRadius: size.height / 2)
            }
            context.fill(line(weeks.position(weeks.start), weeks.position(weeks.end + 1)), with: .color(HeatRamp.color(0)))
            for span in spans { context.fill(line(weeks.position(span.first), weeks.position(span.last + 1)), with: .color(color)) }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// The open year: two halves with their months, big enough to tap a day.
struct CareerYearDays: View {
    let year: CareerYear
    let hues: [String: Int]
    let picked: CareerYear.Spot?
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
    let picked: CareerYear.Spot?
    let open: (Int) -> Void
    @State private var width: CGFloat = 0
    /// VoiceOver's day.
    @State private var focus: Int?

    var body: some View {
        let days = year.marks.filter {
            $0.key >= weeks.start && $0.key <= weeks.end && CareerFold.belongs($0.value.spot, to: picked, hues: hues)
        }.keys.sorted()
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
