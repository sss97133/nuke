// MarketFront.swift — a good day or a bad day for the market, and the day as it goes by.
// nuke.ag opens on the same reading (MarketDay.tsx). market_day_read() decides the state; this only draws it.
import SwiftUI

struct MarketFront: View {
    let day: MarketDay
    let dates: [MarketDay.Slot]
    @Binding var dateID: String?
    @State private var width: CGFloat = 361
    @State private var column: Int?
    @State private var rule = false

    static func ink(_ state: String?) -> Color {
        switch state {
        case "up", "up_slight": .init(uiColor: .systemGreen)
        case "down", "down_slight": .init(uiColor: .systemRed)
        default: .secondary
        }
    }

    private var today: MarketDay.Slot? { dates.last }
    /// The day the headline is about: the one tapped, else the newest that has its word. Until today has one, the
    /// last finished day leads and today is one line under it. There is always something to see in the market.
    private var shown: MarketDay.Slot? {
        dates.first { $0.id == dateID } ?? dates.last { $0.result?.word != nil } ?? today
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            headline
            if shown?.id == today?.id {
                goingBy
            } else {
                if let result = shown?.result {
                    // The reader keeps a past day's totals, not its lots: the same squares, without a clock.
                    MarketTally(result: result)
                    MarketKey(counts: [.met: result.met, .unmet: result.unmet])
                }
                if dateID == nil { soFar }
            }
            MarketDayRow(dates: dates, selected: shown?.id, dateID: $dateID)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: dateID) { _, _ in column = nil }
        .onChange(of: day.day) { _, _ in column = nil }
        .padding(.bottom, NukeSpace.sm)
    }

    private var headline: some View {
        HStack(alignment: .top) {
            Button { rule.toggle() } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.word(shown, today: today, day: day))
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .foregroundStyle(Self.ink(shown?.result?.state))
                    Text(MarketFront.sentence(shown, today: today, day: day))
                        .font(.subheadline).foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if rule {
                        Text("Green: more reserves met than usual for that weekday and those houses. Red: fewer.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Says what green and red mean")
            .accessibilityIdentifier("market.verdict")
            Spacer(minLength: NukeSpace.sm)
            if dateID != nil {
                Button("Latest") { dateID = nil }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .accessibilityIdentifier("market.latest")
            }
        }
    }

    /// The answer in a word. A day with too few results for one says what is true of it instead.
    static func word(_ slot: MarketDay.Slot?, today: MarketDay.Slot?, day: MarketDay) -> String {
        if let word = slot?.result?.word { return word }
        if slot?.id == today?.id, day.open > 0 { return "\(day.open.formatted()) open." }
        return slot?.result == nil ? "No results." : "Quiet."
    }

    /// Today in a line: the clock to its first close, then what has closed and what is still to come.
    static func progress(_ day: MarketDay, name: String, first: Date, now: Date) -> String {
        let closed = day.met + day.unmet
        if closed > 0 { return "\(name): \(day.met) of \(closed) reserves met, \(day.open) open" }
        let wait = first.timeIntervalSince(now)
        return wait > 0 ? "\(name): \(day.open) cars, first close in \(left(wait))" : "\(name): waiting for the first result"
    }

    /// Both shares in one unit. The counts stand in the key, beside their squares.
    static func sentence(_ slot: MarketDay.Slot?, today: MarketDay.Slot?, day: MarketDay) -> String {
        guard let slot else { return "" }
        let name = slot.name(asOf: today)
        guard let result = slot.result, let share = result.share else {
            return slot.id == day.day && day.open > 0 ? "\(name): none closed yet." : "\(name): no reserve auctions closed."
        }
        func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }
        guard slot.id == day.day else {
            let against = result.comparison.map { ", " + $0.lowercased() } ?? ""
            return "\(name): \(percent(share)) of reserves met\(against)."
        }
        let usual = day.usual_share.map { ", usually \(percent($0))" } ?? ""
        return "\(name)\(day.open > 0 ? " so far" : ""): \(percent(share)) of reserves met\(usual)."
    }

    /// Today before it has its word. A tap opens its cars at their closing times.
    @ViewBuilder private var soFar: some View {
        if let today, let first = day.lots?.elements.map(\.ends).min() {
            Button { dateID = today.id } label: {
                HStack(spacing: NukeSpace.sm) {
                    TimelineView(.periodic(from: .now, by: 1)) { clock in
                        Text(Self.progress(day, name: today.name(asOf: today), first: first, now: ServerClock.now(clock.date)))
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows today's cars at their closing times")
            .accessibilityIdentifier("market.today")
        }
    }

    /// Today, one square per lot at its closing time.
    @ViewBuilder private var goingBy: some View {
        let lots = day.lots?.elements ?? []
        if let track = MarketDayTrack(lots, limit: max(12, Int(width / MarketSquares.step))) {
            MarketDayStrip(track: track, usual: day.usual_share, ink: Self.ink(day.state), column: $column)
            HStack {
                Text(track.first, style: .time)
                Spacer(minLength: NukeSpace.sm)
                if let column, track.columns.indices.contains(column) {
                    Text(Self.reading(track, column)).foregroundStyle(.primary).multilineTextAlignment(.center)
                        .accessibilityIdentifier("market.day.reading")
                    Spacer(minLength: NukeSpace.sm)
                } else if day.usual_share != nil {
                    // What the dashes across the strip are; the headline has the figure.
                    HStack(spacing: NukeSpace.xs) {
                        MarketDayStrip.dashes(from: CGPoint(x: 0, y: 0.5), to: CGPoint(x: 15, y: 0.5)).frame(width: 15, height: 1)
                        Text("usual")
                    }
                    .accessibilityHidden(true)
                    Spacer(minLength: NukeSpace.sm)
                }
                Text(track.last, style: .time)
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            MarketKey(counts: Dictionary(grouping: lots, by: { $0.result == .openNoReserve ? .open : $0.result }).mapValues(\.count))
        } else if day.lots != nil, let today {
            Text("No auctions close on \(today.name(asOf: today)).").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    static func left(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(0, seconds.rounded(.down))).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    static func reading(_ track: MarketDayTrack, _ column: Int) -> String {
        let counts = Dictionary(grouping: track.columns[column], by: \.result).mapValues(\.count)
        let parts: [String] = [
            counts[.met].map { "\($0) met" }, counts[.unmet].map { "\($0) not met" },
            counts[.noReserve].map { "\($0) no reserve" },
            { $0 > 0 ? "\($0) open" : nil }((counts[.open] ?? 0) + (counts[.openNoReserve] ?? 0))
        ].compactMap { $0 }
        let time = track.range(column).lowerBound.formatted(date: .omitted, time: .shortened)
        return time + ": " + (parts.isEmpty ? "none" : parts.formatted(.list(type: .and, width: .narrow)))
    }
}

/// One square per lot, one size on every screen and every day.
enum MarketSquares {
    static let step: CGFloat = 8
    static let side: CGFloat = 6.4

    static func draw(_ result: MarketDay.Lot.Result, in box: CGRect, _ context: GraphicsContext, marks: Bool) {
        let path = Path(roundedRect: box, cornerRadius: 1.2)
        switch result {
        case .met: context.fill(path, with: .color(MarketFront.ink("up")))
        case .unmet:
            context.fill(path, with: .color(MarketFront.ink("down")))
            if marks { context.fill(Path(CGRect(x: box.minX, y: box.midY - 0.8, width: box.width, height: 1.6)), with: .color(.white)) }
        case .noReserve: context.fill(path, with: .color(.secondary.opacity(0.55)))
        case .open, .openNoReserve:
            context.stroke(Path(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 1), with: .color(.secondary), lineWidth: 1)
        }
    }
}

private struct MarketDayStrip: View {
    let track: MarketDayTrack
    let usual: Double?
    let ink: Color
    @Binding var column: Int?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var marks

    /// The band the running share is drawn in, above the squares.
    private static let band: CGFloat = 34

    var body: some View {
        let tall = CGFloat(track.columns.map(\.count).max() ?? 1)
        TimelineView(.periodic(from: .now, by: 30)) { clock in
            let now = ServerClock.now(clock.date)
            GeometryReader { geo in
                let step = geo.size.width / CGFloat(track.columns.count)
                Canvas { context, size in draw(context, size, step: step, now: now) }
                    .contentShape(Rectangle())
                    .onTapGesture { spot in
                        let next = min(max(Int(spot.x / step), 0), track.columns.count - 1)
                        column = column == next ? nil : next
                    }
            }
        }
        .frame(height: Self.band + 6 + tall * MarketSquares.step)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("market.day")
        .accessibilityLabel("Auctions in closing order")
        .accessibilityValue(column.map { MarketFront.reading(track, $0) } ?? "")
        .accessibilityAdjustableAction { direction in
            let next = (column ?? -1) + (direction == .increment ? 1 : -1)
            if track.columns.indices.contains(next) { column = next }
        }
    }

    private static let dash = StrokeStyle(lineWidth: 1, dash: [3, 3])

    private static func line(from start: CGPoint, to end: CGPoint) -> Path {
        Path { $0.move(to: start); $0.addLine(to: end) }
    }

    /// The usual share's line, as the strip draws it.
    static func dashes(from start: CGPoint, to end: CGPoint) -> some View {
        line(from: start, to: end).stroke(.secondary, style: dash)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, step: CGFloat, now: Date) {
        // The scale is the share itself, 20% to 100%, as on the website: usual sits where it is, not in a middle.
        func y(_ share: Double) -> CGFloat { 3 + (1 - min(1, max(0, (share - 0.2) / 0.8))) * (Self.band - 6) }
        if let usual {
            context.stroke(Self.line(from: CGPoint(x: 0, y: y(usual)), to: CGPoint(x: size.width, y: y(usual))),
                           with: .color(.secondary), style: Self.dash)
        }
        let points = track.running.map { CGPoint(x: track.position($0.time) * size.width, y: y($0.share)) }
        if let end = points.last {
            var line = Path()
            line.addLines(points)
            context.stroke(line, with: .color(ink), style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            context.fill(Path(ellipseIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6)), with: .color(ink))
        }
        if now > track.first, now < track.last {
            let x = track.position(now) * size.width
            context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.primary.opacity(0.35)))
        }
        for (i, lots) in track.columns.enumerated() {
            let x = CGFloat(i) * step + (step - MarketSquares.side) / 2
            if i == column {
                context.fill(Path(CGRect(x: CGFloat(i) * step, y: 0, width: step, height: size.height)), with: .color(.primary.opacity(0.10)))
            }
            for (row, lot) in lots.enumerated() {
                MarketSquares.draw(lot.result, in: CGRect(x: x, y: size.height - CGFloat(row + 1) * MarketSquares.step + 1,
                                                          width: MarketSquares.side, height: MarketSquares.side), context, marks: marks)
            }
        }
    }
}

/// A finished day as counts only: met first, then not met, filled column by column.
private struct MarketTally: View {
    let result: MarketDay.ResultDay
    @Environment(\.accessibilityDifferentiateWithoutColor) private var marks
    private static let rows = 5

    var body: some View {
        Canvas { context, size in
            let columns = max(1, (result.count + Self.rows - 1) / Self.rows)
            let step = min(MarketSquares.step, size.width / CGFloat(columns))
            let side = step * MarketSquares.side / MarketSquares.step
            for i in 0..<result.count {
                MarketSquares.draw(i < result.met ? .met : .unmet,
                                   in: CGRect(x: CGFloat(i / Self.rows) * step, y: CGFloat(i % Self.rows) * step, width: side, height: side),
                                   context, marks: marks)
            }
        }
        .frame(height: CGFloat(Self.rows) * MarketSquares.step)
        .accessibilityHidden(true)
    }
}

/// The marks and how many of each: the legend and the counts are one line.
private struct MarketKey: View {
    let counts: [MarketDay.Lot.Result: Int]
    @Environment(\.accessibilityDifferentiateWithoutColor) private var marks

    var body: some View {
        let shown: [(MarketDay.Lot.Result, String)] = [(.met, "met reserve"), (.unmet, "did not"), (.noReserve, "no reserve"), (.open, "open")]
            .filter { (counts[$0.0] ?? 0) > 0 }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: NukeSpace.md) { items(shown) }
            VStack(alignment: .leading, spacing: 2) { items(shown) }
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("market.day.key")
    }

    @ViewBuilder private func items(_ shown: [(MarketDay.Lot.Result, String)]) -> some View {
        ForEach(shown, id: \.0) { result, name in
            HStack(spacing: 4) {
                Canvas { context, size in MarketSquares.draw(result, in: CGRect(origin: .zero, size: size), context, marks: marks) }
                    .frame(width: 8, height: 8)
                Text("\((counts[result] ?? 0).formatted()) \(name)").monospacedDigit().fixedSize()
            }
        }
    }
}

/// The last 31 results days, one square each. A tap makes the page's headline that day's.
private struct MarketDayRow: View {
    let dates: [MarketDay.Slot]
    let selected: String?
    @Binding var dateID: String?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var marks

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                // The chosen day's outline stands outside its square, at either end too.
                let edge: CGFloat = 1.5
                let step = (geo.size.width - 2 * edge) / CGFloat(max(1, dates.count))
                let side = min(step - 2, 14)
                Canvas { context, size in
                    for (i, slot) in dates.enumerated() {
                        let box = CGRect(x: edge + CGFloat(i) * step + (step - side) / 2, y: (size.height - side) / 2, width: side, height: side)
                        let path = Path(roundedRect: box, cornerRadius: side * 0.18)
                        if let state = slot.result?.state {
                            let faint = state == "normal" || state == "early" || state == "unknown"
                            context.fill(path, with: .color(MarketFront.ink(state).opacity(state.hasSuffix("_slight") || faint ? 0.5 : 1)))
                            if marks, state.hasPrefix("down") {
                                context.fill(Path(CGRect(x: box.minX, y: box.midY - 1, width: box.width, height: 2)), with: .color(.white))
                            }
                        } else {
                            context.stroke(path, with: .color(.secondary.opacity(0.35)), lineWidth: 1)
                        }
                        if slot.id == selected {
                            context.stroke(Path(roundedRect: box.insetBy(dx: -1.5, dy: -1.5), cornerRadius: side * 0.28), with: .color(.primary), lineWidth: 1.5)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { spot in
                    guard !dates.isEmpty else { return }
                    let next = dates[min(max(Int((spot.x - edge) / max(1, step)), 0), dates.count - 1)].id
                    dateID = next == dateID ? nil : next
                }
            }
            .frame(height: 44)
            HStack {
                Text(dates.first?.label ?? "")
                Spacer()
                Text(dates.last?.label ?? "")
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("market.history")
        .accessibilityLabel("Auction results by Pacific day")
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            let i = dates.firstIndex { $0.id == selected } ?? 0
            let next = i + (direction == .increment ? 1 : -1)
            if dates.indices.contains(next) { dateID = dates[next].id }
        }
    }

    private var value: String {
        guard let slot = dates.first(where: { $0.id == selected }) else { return "" }
        guard let result = slot.result, let share = result.share else { return slot.label + ", No results" }
        return [slot.label, share.formatted(.percent.precision(.fractionLength(0))) + " of reserves met", result.comparison]
            .compactMap { $0 }.joined(separator: ", ")
    }
}
