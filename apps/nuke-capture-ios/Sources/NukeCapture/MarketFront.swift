// MarketFront.swift — a good day or a bad day for the market, and the day as it goes by.
// nuke.ag opens on the same reading (MarketDay.tsx). market_day_read() decides the state; this only draws it.
import SwiftUI

struct MarketFront: View {
    let day: MarketDay
    let dates: [MarketDay.Slot]
    let reads: MarketReads
    @Binding var dateID: String?
    let explain: () -> Void
    @State private var width: CGFloat = 361
    @State private var column: Int?
    /// The car at the front of the row, and whether a hand put it there.
    @State private var card: UUID?
    @State private var held = false

    static func ink(_ state: String?) -> Color {
        switch state {
        case "up", "up_slight": .init(uiColor: .systemGreen)
        case "down", "down_slight": .init(uiColor: .systemRed)
        default: .secondary
        }
    }

    private var today: MarketDay.Slot? { dates.last }
    /// The day the headline is about: the one tapped, else the newest with a result. Before a day's first close
    /// that is the last finished day, so the page never opens on an empty verdict.
    private var shown: MarketDay.Slot? {
        dates.first { $0.id == dateID } ?? dates.last { $0.result != nil } ?? today
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            headline
            if dateID == nil || dateID == today?.id {
                goingBy
            } else if let result = shown?.result {
                // The reader keeps a past day's totals, not its lots: the same squares, without a clock.
                MarketTally(result: result)
                MarketKey(counts: [.met: result.met, .unmet: result.unmet])
                if let id = shown?.id { pastCars(id) }
            }
            MarketDayRow(dates: dates, selected: shown?.id, dateID: $dateID)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: dateID) { _, _ in letGo() }
        .onChange(of: day.day) { _, _ in letGo() }
        .sensoryFeedback(.selection, trigger: column) { _, next in next != nil }
        .padding(.bottom, NukeSpace.sm)
    }

    private func letGo() {
        column = nil
        held = false
        card = nil
    }

    /// A finger on the squares: the row goes to the first car that closes there.
    private func touch(_ next: Int?, _ track: MarketDayTrack) {
        guard next != column else { return }
        column = next
        held = next != nil
        guard let cars = reads.cars.value else { return }
        let target = next.map { cars.car(from: track.range($0).lowerBound) } ?? cars.rest(ServerClock.now())
        go(to: target, in: cars.cars)
    }

    /// Near cards slide by. A far one is simply there: a hundred pictures rushing past show nothing.
    private func go(to car: MarketCars.Car?, in cars: [MarketCars.Car]) {
        guard let car, car.id != card else { return }
        let from = cars.firstIndex { $0.id == card }, to = cars.firstIndex { $0.id == car.id }
        let near = from.flatMap { a in to.map { abs($0 - a) <= 6 } } ?? false
        withAnimation(near ? .snappy(duration: 0.25) : nil) { card = car.id }
    }

    /// Today's cars in closing order. Until someone moves the row it stands at the next car to close.
    @ViewBuilder private func todaysCars(_ track: MarketDayTrack) -> some View {
        if let cars = reads.cars.value, cars.day == day.day, !cars.cars.isEmpty {
            MarketCarRow(cars: cars.cars, finish: reads.finish, card: $card) { car in
                held = true
                column = track.column(car.ends)
            }
            .task(id: cars.cars) {
                // As cars close the row moves on by itself.
                while !Task.isCancelled {
                    if !held { go(to: cars.rest(ServerClock.now()), in: cars.cars) }
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        } else if reads.cars.value == nil, !reads.cars.failed {
            MarketCarRow.space
        }
    }

    /// A past day has no clock, so its highest sales come first.
    @ViewBuilder private func pastCars(_ id: String) -> some View {
        Group {
            if let read = reads.pastCars[id] {
                if let cars = read?.byPrice, !cars.isEmpty { MarketCarRow(cars: cars, finish: nil, card: $card) }
            } else {
                MarketCarRow.space
            }
        }
        .task(id: id) { await reads.openDay(id) }
    }

    private var headline: some View {
        HStack(alignment: .top) {
            Button(action: explain) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(shown?.result?.word ?? "No results.")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .foregroundStyle(Self.ink(shown?.result?.state))
                    Text(MarketFront.sentence(shown, today: today, day: day))
                        .font(.subheadline).foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows how the day is measured")
            .accessibilityIdentifier("market.verdict")
            Spacer(minLength: NukeSpace.sm)
            if dateID != nil {
                Button("Latest") { dateID = nil }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .accessibilityIdentifier("market.latest")
            }
        }
    }

    /// Both shares in one unit. The counts stand in the key, beside their squares.
    static func sentence(_ slot: MarketDay.Slot?, today: MarketDay.Slot?, day: MarketDay) -> String {
        guard let slot else { return "" }
        let name = slot.name(asOf: today)
        guard let result = slot.result, let share = result.share else { return "\(name): no reserve auctions closed." }
        func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }
        guard slot.id == day.day else {
            let against = result.comparison.map { ", " + $0.lowercased() } ?? ""
            return "\(name): \(percent(share)) of reserves met\(against)."
        }
        let left = (day.upcoming ?? 0) + (day.upcoming_no_reserve ?? 0)
        let usual = day.usual_share.map { ", usually \(percent($0))" } ?? ""
        return "\(name)\(left > 0 ? " so far" : ""): \(percent(share)) of reserves met\(usual)."
    }

    /// Today, one square per lot at its closing time.
    @ViewBuilder private var goingBy: some View {
        let lots = day.lots?.elements ?? []
        if let track = MarketDayTrack(lots, limit: max(12, Int(width / MarketSquares.step))) {
            if shown?.id != today?.id, let today {
                // The headline is still about the last finished day, so these squares say whose they are.
                TimelineView(.periodic(from: .now, by: 1)) { clock in
                    let now = ServerClock.now(clock.date)
                    let wait = track.first.timeIntervalSince(now)
                    Text(wait > 0 ? "\(today.name(asOf: today)): first close in \(Self.left(wait))"
                         : "\(today.name(asOf: today)): waiting for the first result")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                .accessibilityIdentifier("market.firstClose")
            }
            MarketDayStrip(track: track, usual: day.usual_share, ink: Self.ink(day.state), column: column) { touch($0, track) }
            HStack {
                Text(track.first, style: .time)
                Spacer(minLength: NukeSpace.sm)
                if let column, track.columns.indices.contains(column) {
                    Text(Self.reading(track, column)).foregroundStyle(.primary).multilineTextAlignment(.center)
                        .accessibilityIdentifier("market.day.reading")
                    Spacer(minLength: NukeSpace.sm)
                }
                Text(track.last, style: .time)
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            MarketKey(counts: Dictionary(grouping: lots, by: { $0.result == .openNoReserve ? .open : $0.result }).mapValues(\.count))
            todaysCars(track)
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
    let column: Int?
    let touch: (Int?) -> Void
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
                        touch(column == next ? nil : next)
                    }
                    .gesture(MarketScrub { x in touch(min(max(Int(x / step), 0), track.columns.count - 1)) })
            }
        }
        .frame(height: Self.band + 6 + tall * MarketSquares.step)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("market.day")
        .accessibilityLabel("Auctions in closing order")
        .accessibilityValue(column.map { MarketFront.reading(track, $0) } ?? "")
        .accessibilityAdjustableAction { direction in
            let next = (column ?? -1) + (direction == .increment ? 1 : -1)
            if track.columns.indices.contains(next) { touch(next) }
        }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, step: CGFloat, now: Date) {
        // The scale is the share itself, 20% to 100%, as on the website: usual sits where it is, not in a middle.
        func y(_ share: Double) -> CGFloat { 3 + (1 - min(1, max(0, (share - 0.2) / 0.8))) * (Self.band - 6) }
        if let usual {
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y(usual)))
            line.addLine(to: CGPoint(x: size.width, y: y(usual)))
            context.stroke(line, with: .color(.secondary), style: .init(lineWidth: 1, dash: [3, 3]))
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

/// Every make's confirmed sales in one picture. A make opens the sold map at that make.
struct MarketMakes: View {
    let makes: [LedgerNode]
    let openMake: (String) -> Void
    let openAll: () -> Void

    var body: some View {
        let tiles = LedgerMapScale.makes(makes)
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Sold by make").font(.title3.bold())
                Spacer(minLength: NukeSpace.sm)
                Button("All \(makes.count.formatted())", action: openAll)
                    .font(.subheadline).frame(minHeight: 44)
                    .accessibilityLabel("All \(makes.count.formatted()) makes")
                    .accessibilityIdentifier("market.makes.all")
            }
            GlassTreemapView(nodes: tiles, scope: TreemapDatum(id: "root", label: "Sold", value: tiles.reduce(0) { $0 + $1.value }),
                             root: true, onOpen: { tile, _ in
                if tile.id.hasPrefix("b:") { openMake(String(tile.id.dropFirst(2))) }
            })
            .aspectRatio(1.15, contentMode: .fit)
            .frame(maxHeight: 560)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("market.makes")
            Text("Size is dollars sold, all years. Color is cars sold in the last 12 months against the 12 before.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, NukeSpace.md)
    }
}
