// MarketNow.swift — start with the whole market. The marks select the records underneath.
import SwiftUI

@MainActor @Observable
final class MarketRead<Value> {
    private(set) var value: Value?
    private(set) var checked: Date?
    private(set) var failure: String?
    var failed: Bool { failure != nil }
    private var loading = false

    func read(_ load: () async throws -> Value) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let next = try await load()
            guard !Task.isCancelled else { return }
            value = next
            checked = ServerClock.now()
            failure = nil
        } catch {
            if !Task.isCancelled { failure = ReadFailure.text(error, fallback: "The response could not be read.") }
        }
    }
}

@MainActor @Observable
final class MarketReads {
    let tape = MarketRead<MarketTape>()
    let day = MarketRead<MarketDay>()
    let series = MarketRead<MarketSeries>()
    let bat = MarketRead<LiveBoard>()
    let houses = MarketRead<LiveHouses>()
    private(set) var window: MarketWindow?
    private(set) var dates: [MarketDay.Slot] = []
    private(set) var paused = false
    private(set) var newReports = Set<String>()

    var failure: String? {
        [series.failure, tape.failure, day.failure, bat.failure, houses.failure].compactMap { $0 }.first
    }

    var issues: [String] {
        [series.failed ? "Market history" : nil, tape.failed ? "Bids" : nil, day.failed ? "Results" : nil, bat.failed ? "Bring a Trailer" : nil,
         houses.failed ? "Other houses" : nil].compactMap { $0 }
    }

    func hasLiveList(for house: String) -> Bool {
        MarketBoardScope.hasLiveList(for: house, bat: bat.value, other: houses.value)
    }

    func awaitingLiveList(for house: String) -> Bool {
        if house == "bringatrailer" { return bat.value == nil && !bat.failed }
        return houses.value == nil && !houses.failed
    }

    var excluded: [String] {
        houses.value?.excludedLabels(chartHouses: series.value?.ordered ?? []) ?? []
    }

    private func render() {
        guard !Task.isCancelled, bat.value != nil || houses.value != nil else { return }
        window = MarketWindow(bat: bat.value?.auctions ?? [], houses: houses.value?.auctions ?? [],
                              tape: tape.value, now: ServerClock.now(), priorReadings: window?.recentHighs ?? [])
    }

    private func bids() async {
        let previous = tape.value
        await tape.read { try await MarketTape.fetch() }
        if !Task.isCancelled {
            if let next = tape.value, !tape.failed {
                newReports = next.recentReports(since: previous, retaining: newReports)
            } else { newReports = [] }
        }
        render()
    }

    private func history() async {
        let prior = series.value
        await series.read { try await MarketSeries.fetch(retaining: prior) }
    }

    private func results() async {
        await day.read { try await MarketDay.fetch() }
        dates = day.value?.calendar ?? []
    }

    func firstBoard(_ force: Bool, fetch: (TimeInterval) async throws -> LiveBoard = { try await LiveBoard.fetch(maxAge: $0) }) async {
        let prior = window
        await bat.read { try await fetch(force ? 0 : 30) }
        render()
        guard !Task.isCancelled, !bat.failed, let next = bat.value,
              prior?.missingClose(on: next, at: ServerClock.now()) == true else { return }
        // A newly extended auction can disappear between two catalog updates.
        // Publish the actual response first. Only the server can put it back.
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
        await bat.read { try await fetch(0) }
        render()
    }

    private func otherBoards(_ force: Bool) async {
        await houses.read { try await LiveHouses.fetch(maxAge: force ? 0 : 30) }
        render()
    }

    func refresh() async {
        async let recent: Void = bids()
        async let readings: Void = history()
        async let reserve: Void = results()
        async let first: Void = firstBoard(true)
        async let rest: Void = otherBoards(true)
        _ = await (recent, reserve, first, rest, readings)
    }

    // One slow or refused board must not hold up the other board or the tape. Each loop belongs
    // to the visible app task, so navigating away or backgrounding cancels all five together.
    func follow() async {
        async let recent: Void = repeatRead(15) { await self.bids() }
        async let readings: Void = repeatRead(60) { await self.history() }
        async let reserve: Void = repeatRead(60) { await self.results() }
        async let first: Void = repeatRead(60) { await self.firstBoard(false) }
        async let rest: Void = repeatRead(60) { await self.otherBoards(false) }
        _ = await (recent, reserve, first, rest, readings)
    }

    private func repeatRead(_ seconds: Int, read: () async -> Void) async {
        // Show an initial reading even on a warm phone. Suspend automatic network work while hot
        // and reduce it in Low Power Mode. Pull to refresh is an explicit, single round of reads.
        var first = true
        while !Task.isCancelled {
            paused = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            if first || !paused { await read() }
            first = false
            let interval = seconds * (ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : 1)
            do { try await Task.sleep(for: .seconds(interval)) } catch { break }
        }
    }

}

/// A full activity list starts with the same house and time selection.
/// The original screen and its chart stay in the navigation stack.
struct MarketActivityRoute: Hashable {
    let venue: String?
    let lane: MarketWindow.Lane?
    let period: MarketWindow.Period?
}

struct MarketNowView: View {
    let visible: Bool
    let reads: MarketReads
    let openAuctions: () -> Void
    let fullList: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @State private var selected: Lane?
    @State private var dateID: String?
    @State private var showDetails = false
    @State private var venue: String?
    @State private var period: MarketWindow.Period?
    @State private var receipt: MarketWindow.Entry?
    private typealias Lane = MarketWindow.Lane

    init(visible: Bool, reads: MarketReads, activity: MarketActivityRoute? = nil, openAuctions: @escaping () -> Void) {
        self.visible = visible
        self.reads = reads
        self.openAuctions = openAuctions
        fullList = activity != nil
        _venue = State(initialValue: activity?.venue)
        _selected = State(initialValue: activity?.lane)
        _period = State(initialValue: activity?.period)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if reads.window == nil && reads.bat.failed && reads.houses.failed {
                    ContentUnavailableView {
                        Label("Auctions unavailable", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(reads.bat.failure ?? reads.houses.failure ?? "")
                    } actions: {
                        Button("Try again") { Task { await reads.refresh() } }
                            .buttonStyle(NukePrimaryButtonStyle())
                        auctions
                    }
                }
                if reads.window != nil || !reads.bat.failed || !reads.houses.failed {
                    status
                }
                if let house = venue, !reads.hasLiveList(for: house) {
                    if reads.awaitingLiveList(for: house) {
                        ProgressView("Reading auctions…").frame(maxWidth: .infinity).padding(.vertical, 60)
                    } else {
                        unavailable(house)
                    }
                } else if let market = reads.window {
                    activity(market)
                } else if !reads.bat.failed || !reads.houses.failed {
                    // Leave room for the first two lots. A quicker historical
                    // response should not move an unrelated link under a tap.
                    ProgressView("Reading auctions…").frame(maxWidth: .infinity, minHeight: 350)
                }
                if !fullList, let series = reads.series.value {
                    MarketChart(series: series, names: reads.window?.names ?? [:], house: $venue, explain: { showDetails = true })
                    Divider()
                }
                if !fullList, reads.window != nil || (reads.bat.failed && reads.houses.failed),
                   venue == nil || venue == "bringatrailer" {
                    MarketWeekendLink(showsChevron: true)
                        .buttonStyle(.plain)
                        .padding(.vertical, NukeSpace.sm)
                    Divider()
                }
                if !fullList, reads.window != nil || (reads.bat.failed && reads.houses.failed),
                   let day = reads.day.value, !reads.dates.isEmpty {
                    Divider().padding(.vertical, 12)
                    if venue != nil {
                        Text("All houses · Pacific days").font(.caption).foregroundStyle(.secondary)
                    }
                    ReserveHistory(day: day, dates: reads.dates, dateID: $dateID, explain: { showDetails = true })
                }
            }
            .padding(.horizontal)
            .frame(maxWidth: 800)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: venue) { _, _ in selected = nil; period = nil }
        .refreshable { await reads.refresh() }
        // A sheet leaves the presenting tab mounted. Do not restart the public readers
        // while the owner is in Profile, including the on-device Photo days viewer.
        .task(id: visible && phase == .active) {
            if visible && phase == .active { await reads.follow() }
        }
        .sheet(item: $receipt) { MarketReceipt(entry: $0) }
        .sheet(isPresented: $showDetails) { MarketCoverage(reads: reads, venue: venue) }
        .accessibilityIdentifier(fullList ? "market.activity" : "market.now")
    }

    private var auctions: some View {
        Button(action: openAuctions) {
            Label("Auctions", systemImage: "hammer").labelStyle(.titleOnly)
                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
        }.accessibilityIdentifier("market.auctions")
    }

    private func unavailable(_ house: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Live lots unavailable", systemImage: "clock.badge.exclamationmark")
                .font(.headline)
                .accessibilityIdentifier("market.noLots")
            Text("The chart still includes \(LiveHouses.name(house)).")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Show all houses") { venue = nil }
                .frame(minHeight: 44)
                .accessibilityIdentifier("market.allHouses")
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private var status: some View {
        let checked = ProfileClock.date(reads.tape.value?.as_of)
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Button { showDetails = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                    if let checked {
                        Text("Checked \(checked.formatted(date: .omitted, time: .standard))").monospacedDigit()
                    } else { Text("Market coverage") }
                }
                .font(.caption)
                .frame(minHeight: 44)
            }.foregroundStyle(.secondary).accessibilityIdentifier("market.coverage")
            if type < .xxLarge { Spacer(minLength: 0) }
            if let checked, let market = reads.window,
               let reports = MarketReports(window: market, checked: checked, house: venue, marked: reads.newReports) {
                NavigationLink(value: reports) {
                    HStack(spacing: 3) {
                        Text(reports.label)
                        Image(systemName: "chevron.right").imageScale(.small)
                    }
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(reports.label)
                .accessibilityHint("Show the cars in the order their reports reached Nuke")
                .accessibilityIdentifier("market.received")
                if type < .xxLarge { Spacer(minLength: 0) }
            }
            auctions
        }
        if let venue, reads.hasLiveList(for: venue) {
            Button { self.venue = nil } label: {
                Label(reads.window?.names[venue] ?? LiveHouses.name(venue), systemImage: "xmark.circle.fill")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .accessibilityHint("Show all auction houses")
            .accessibilityIdentifier("market.clearHouse")
        }
        if venue == nil, !reads.excluded.isEmpty {
            Text("Live counts exclude \(reads.excluded.formatted(.list(type: .and))).")
                .font(.caption).foregroundStyle(.secondary).padding(.bottom, 6)
                .accessibilityIdentifier("market.excluded")
        }
        if let venue, let note = reads.tape.value?.collectionNote(for: venue) {
            Label(note, systemImage: "clock.badge.exclamationmark")
                .font(.footnote).foregroundStyle(.secondary)
                .padding(.bottom, 8)
                .accessibilityIdentifier("market.collection.note")
        }
        if reads.paused {
            Label("Automatic updates paused while the phone cools.", systemImage: "thermometer.medium")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if let failure = reads.failure {
            Button { Task { await reads.refresh() } } label: {
                Label("Retry \(reads.issues.joined(separator: ", ")). \(failure)", systemImage: "arrow.clockwise")
                    .font(.footnote).multilineTextAlignment(.leading).frame(minHeight: 44)
            }.accessibilityIdentifier("market.retry")
        }
    }

    @ViewBuilder private func activity(_ market: MarketWindow) -> some View {
        let bids = market.track(.bids, house: venue)
        let highs = market.track(.highs, house: venue)
        let closing = market.track(.closing, house: venue)
        let active = period == nil ? selected ?? defaultLane(bids: bids, highs: highs) : period?.lane
        let track = active == .closing ? closing : active == .highs ? highs : bids
        let together = active == nil
        let interval = period?.range
        let all = together ? (bids.entries(during: interval) + highs.entries(during: interval)).sorted {
            $0.time == $1.time ? $0.id < $1.id : $0.time > $1.time
        } : track.entries(during: interval)
        let shown = fullList ? all : MarketWindow.overview(all)
        let vertical = type >= .xxLarge
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            measure(bids, active: active)
            measure(highs, active: active)
            measure(closing, active: active)
        }
        MarketActivityChart(first: track, second: together ? highs : nil, focus: Binding(
            get: { period?.range },
            set: { range in period = range.map { MarketWindow.Period(lane: active, range: $0) } }
        ))
        let heading = vertical || interval != nil
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 4))
        heading {
            if let period {
                Button {
                    self.period = nil
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(period.times)
                            Text(period.range.start.formatted(.dateTime.month(.abbreviated).day()) + " · " +
                                 period.label + " (\(all.count.formatted()))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Image(systemName: "xmark.circle.fill")
                    }
                    .font(.subheadline.weight(.semibold))
                }.accessibilityIdentifier("market.clearTime")
            } else {
                Text(title(for: active)).font(.title3.bold())
            }
            HStack(spacing: 10) {
                if !vertical, interval == nil { Spacer(minLength: 0) }
                if period == nil || !all.isEmpty {
                    let chosen = period.map { MarketBoardScope.Selection(period: $0, rows: all) }
                    NavigationLink(value: MarketBoardScope(house: venue, label: venue.flatMap { market.names[$0] },
                                                           reports: market.updates, selection: chosen)) {
                        Label("By make", systemImage: "square.grid.3x2.fill")
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(chosen == nil ? "Open lots by make" : "Selected lots by make")
                    .accessibilityIdentifier("market.byMake")
                }
                if shown.count < all.count {
                    NavigationLink(value: MarketActivityRoute(venue: venue, lane: active, period: period)) {
                        Text("All \(all.count.formatted())")
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("market.more")
                }
            }
            .font(.subheadline)
        }.frame(minHeight: 44)
        if all.isEmpty {
            let missingBoard = venue == "bringatrailer" ? reads.bat.value == nil : reads.houses.value == nil
            let waiting = venue != nil && missingBoard
            let noBids = reads.tape.value == nil ? "Individual bids unavailable." : "No individual bids reported for these lots in this window."
            let noHighs = reads.tape.value == nil ? "High readings unavailable." : "No standing highs reported for these lots in this window."
            let empty = active == .highs ? noHighs : (active == .bids ? noBids : "No scheduled closes in this window.")
            Text(waiting ? "Waiting for this auction house." : period == nil ? empty :
                 "No open lots match this time. Clear the time to see the latest activity.")
                .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 8)
        }
        ForEach(shown) { row in
            MarketRow(row: row, newReport: row.receipt != nil && reads.newReports.contains(row.id), receipt: $receipt)
            Divider()
        }
    }

    /// If both kinds of evidence are arriving, order their rows by source
    /// time. Their counts, labels and clocks stay separate.
    private func defaultLane(bids: MarketWindow.Track, highs: MarketWindow.Track) -> Lane? {
        if bids.rows.isEmpty { return highs.rows.isEmpty ? .closing : .highs }
        return highs.rows.isEmpty ? .bids : nil
    }

    private func title(for lane: Lane?) -> String {
        switch lane {
        case .bids: "Latest bids"
        case .highs: "High bids seen"
        case .closing: "Closing next"
        case nil: "Latest activity"
        }
    }

    private func measure(_ track: MarketWindow.Track, active: Lane?) -> some View {
        let lane = track.lane
        let on = lane == active || (active == nil && lane != .closing)
        let count = track.rows.count
        let missing = lane != .closing && (reads.tape.value == nil || count == 0)
        let label = lane == .bids ? "Bids placed" : lane == .highs ? "Highs seen" : "End in 24h"
        let ink = on ? MarketActivityChart.color(lane) : Color.secondary
        let large = type >= .xxLarge
        let layout = large ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        return Button {
            selected = selected == lane && period == nil ? nil : lane
            period = nil
        } label: {
            layout {
                HStack(spacing: 6) {
                    if on {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(ink).frame(width: 6, height: 18)
                            .accessibilityHidden(true)
                    }
                    Text(missing ? "—" : count.formatted())
                        .font(.title2.bold()).monospacedDigit()
                }
                Text(label).font(.subheadline.weight(.medium))
            }
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(missing ? (reads.tape.value == nil ? "Unavailable" : "No reports") : count.formatted())
        .accessibilityIdentifier("market." + lane.rawValue)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A timestamp has the same horizontal position for a placed bid and a high
/// observed at that time. The two counts have a common scale and never add.
/// Choosing closing lots switches the entire axis to future hours.
private struct MarketActivityChart: View {
    let first: MarketWindow.Track
    let second: MarketWindow.Track?
    @Binding var focus: DateInterval?
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityDifferentiateWithoutColor) private var distinguish
    typealias Lane = MarketWindow.Lane

    static func color(_ lane: MarketWindow.Lane) -> Color {
        switch lane {
        case .bids: .blue
        case .highs: .purple
        case .closing: .primary
        }
    }

    var body: some View {
        let bins = first.bins
        let other = second?.bins
        let peak = max(1, bins.max() ?? 0, other?.max() ?? 0)
        let occupied = bins.indices.filter { bins[$0] > 0 || (other?[$0] ?? 0) > 0 }
        let closing = first.lane == .closing
        let unit = closing ? "hour" : "minute"
        let firstDate = first.lane.interval(0, now: first.anchor).start
        let lastDate = first.lane.interval(bins.count - 1, now: first.anchor).end
        let cursor = first.cursor(for: focus)
        VStack(spacing: 3) {
            GeometryReader { geo in
                let step = max(1, geo.size.width / CGFloat(bins.count))
                Canvas { context, size in
                    let scale = size.height / CGFloat(peak)
                    if let focus {
                        let x = step * focus.start.timeIntervalSince(firstDate) / first.lane.span
                        let band = CGRect(x: x, y: 0, width: step, height: size.height)
                        context.fill(Path(band), with: .color(.primary.opacity(0.09)))
                    }
                    for i in bins.indices {
                        let x = step * CGFloat(i)
                        let fade = focus.map { range in
                            let slot = first.lane.interval(i, now: first.anchor)
                            return range.start >= slot.end || range.end <= slot.start
                        } ?? false
                        let groupWidth = max(1, step - 2)
                        let width = other == nil ? groupWidth : max(1, (groupWidth - 1) / 2)
                        let baseline = CGRect(x: x, y: size.height - 2, width: groupWidth, height: 2)
                        context.fill(Path(baseline), with: .color(.secondary.opacity(0.18)))
                        for lane in 0..<(other == nil ? 1 : 2) {
                            let n = lane == 0 ? bins[i] : other?[i] ?? 0
                            guard n > 0 else { continue }
                            let h = max(3, CGFloat(n) * scale)
                            let rect = CGRect(x: x + CGFloat(lane) * (width + 1), y: size.height - h, width: width, height: h)
                            let ink = Self.color(lane == 0 ? first.lane : .highs).opacity(fade ? 0.25 : 1)
                            let bar = Path(roundedRect: rect, cornerRadius: 1)
                            if distinguish && lane == 1 { context.stroke(bar, with: .color(ink), lineWidth: 1.5) }
                            else { context.fill(bar, with: .color(ink)) }
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { location in
                    let i = min(max(0, Int(location.x / step)), bins.count - 1)
                    focus = occupied.contains(i) && cursor != i ? first.interval(for: i) : nil
                }
            }
            .frame(height: 52)
            HStack(spacing: 6) {
                Text(firstDate, style: .time)
                Spacer(minLength: 0)
                if type < .xxLarge { Text(closing ? "Next 24 hours" : "Last 30 minutes") }
                Spacer(minLength: 0)
                if Calendar.current.isDate(firstDate, inSameDayAs: lastDate) {
                    Text(lastDate, style: .time)
                } else {
                    Text(lastDate.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                }
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("market.bars." + (second == nil ? first.lane.rawValue : "activity"))
        .accessibilityLabel(closing ? "Closes per hour" : second != nil ? "Placed bids and observed highs per minute" :
                                first.lane == .bids ? "Placed bids per minute" : "Observed highs per minute")
        .accessibilityValue(description(unit: unit))
        .accessibilityAdjustableAction { direction in
            let index = direction == .increment
                ? occupied.first { $0 > (cursor ?? -1) }
                : occupied.last { $0 < (cursor ?? bins.count) }
            focus = first.interval(for: index)
        }
    }

    private func description(unit: String) -> String {
        guard let focus else { return "All " + unit + "s" }
        let start = focus.start.formatted(date: .omitted, time: .standard)
        let count = first.entries(during: focus).count
        guard let second else { return "\(start), \(count)" }
        return "\(start), \(count) bids, \(second.entries(during: focus).count) highs"
    }
}

/// Capture the reports that were tappable at this check. Navigating away
/// pauses polling. A later check must never change the batch under a finger.
struct MarketReports: Hashable {
    let checked: Date
    let house: String?
    let name: String?
    let added: [MarketWindow.Recorded]
    let other: [MarketWindow.Recorded]
    var label: String {
        switch added.count {
        case 0: return "Reports"
        case 1: return "1 new report"
        default: return "\(added.count.formatted()) new reports"
        }
    }

    init?(window: MarketWindow, checked: Date, house: String?, marked: Set<String>) {
        let items = window.recorded.filter { house == nil || $0.entry.house == house }
        guard !items.isEmpty else { return nil }
        self.checked = checked
        self.house = house
        name = house.map { window.names[$0] ?? LiveHouses.name($0) }
        added = items.filter { marked.contains($0.id) }
        other = items.filter { !marked.contains($0.id) }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.checked == rhs.checked && lhs.house == rhs.house &&
        lhs.added.map(\.id) == rhs.added.map(\.id) && lhs.other.map(\.id) == rhs.other.map(\.id)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(checked)
        hasher.combine(house)
    }
}

struct MarketReportsView: View {
    let reports: MarketReports
    @State private var receipt: MarketWindow.Entry?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let name = reports.name { Text(name).font(.headline) }
                Text("As of \(reports.checked.formatted(date: .abbreviated, time: .standard))")
                    .font(.subheadline.monospacedDigit())
                Text("Bids and standing highs from the last 30 minutes, ordered by when Nuke recorded them.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 4)
                if !reports.added.isEmpty {
                    section(reports.label, items: reports.added, new: true)
                }
                if !reports.other.isEmpty {
                    section(reports.added.isEmpty ? "Latest reports" : "Other reports", items: reports.other, new: false)
                }
            }
            .padding(.horizontal)
            .frame(maxWidth: 800)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Reports")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $receipt) { MarketReceipt(entry: $0) }
        .accessibilityIdentifier("market.reports")
    }

    @ViewBuilder private func section(_ title: String, items: [MarketWindow.Recorded], new: Bool) -> some View {
        Text(title).font(.title3.bold()).padding(.top, 16).accessibilityAddTraits(.isHeader)
        ForEach(items) { report in
            MarketRow(row: report.entry, newReport: new, receipt: $receipt, recorded: report.date)
            Divider()
        }
    }
}

private struct MarketRow: View {
    let row: MarketWindow.Entry
    let newReport: Bool
    @Binding var receipt: MarketWindow.Entry?
    var recorded: Date?

    var body: some View {
        HStack(spacing: 4) {
            NavigationLink(value: row.vehicle) { MarketEntry(entry: row, newReport: newReport, recorded: recorded) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("market.lot." + row.lot.id)
            Button {
                receipt = row
            } label: {
                Image(systemName: "info.circle").font(.body).frame(width: 44, height: 58).contentShape(Rectangle())
            }
            .foregroundStyle(.secondary)
            .accessibilityLabel("Auction evidence for " + row.lot.headline)
            .accessibilityIdentifier("market.evidence." + row.id)
        }
    }
}

private struct MarketEntry: View {
    let entry: MarketWindow.Entry
    let newReport: Bool
    let recorded: Date?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let lot = entry.lot
        let amount = entry.amount
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            CachedAsyncImage(url: NukeImage.thumb(lot.imageUrl, width: 360), maxPixel: 440) { photo in
                photo.resizable().scaledToFill()
            } placeholder: {
                Color(uiColor: .secondarySystemFill).overlay {
                    if let make = lot.make { MakeIdentityView(make: make, year: lot.year, height: 18, maxWidth: 88).markGroundFollowsScheme() }
                    else { VehicleVenueMark(name: entry.venue) }
                }
            }
            .frame(width: 92, height: 70)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(lot.headline.isEmpty ? "Auction lot" : lot.headline)
                    .font(.subheadline.weight(.semibold)).lineLimit(type.isAccessibilitySize ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                let priceLayout = type >= .xxLarge || entry.bidChange != nil && lot.noReserve
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                    : AnyLayout(HStackLayout(spacing: 6))
                priceLayout {
                    if let amount, amount > 0, amount < 10_000_000_000 {
                        Text(LiveMoney.text(amount, currency: lot.currency)).font(.headline.monospacedDigit())
                    } else { Text("No bid shown").font(.subheadline) }
                    if let delta = entry.bidChange {
                        let change = (delta > 0 ? "+" : "−") + LiveMoney.text(abs(delta), currency: lot.currency)
                        Text(change)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                            .accessibilityLabel(change + " since previous reported bid")
                            .accessibilityIdentifier("market.bidChange." + entry.id)
                    }
                    if lot.noReserve {
                        Text("No reserve").font(.caption2.weight(.semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 4).padding(.vertical, 2).background(.yellow, in: RoundedRectangle(cornerRadius: 3))
                    }
                }
                if entry.receipt != nil {
                    let time = entry.time.formatted(date: .omitted, time: .shortened)
                    let label = (entry.isHigh ? "High seen " : "Bid ") + time
                    sourceLine(label)
                } else {
                    TimelineView(ExploreClockSchedule(ends: entry.time)) { context in
                        sourceLine(LiveBoardView.countdown(entry.time, now: ServerClock.now(context.date)))
                    }
                }
                if let delta = entry.observedChange {
                    let change = (delta > 0 ? "+" : "−") + LiveMoney.text(abs(delta), currency: lot.currency)
                    Text(change + " since prior reading")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                        .accessibilityIdentifier("market.change." + entry.id)
                }
                if let recorded {
                    Text("Recorded \(recorded.formatted(date: .omitted, time: .standard))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(newReport ? Color.accentColor : Color.secondary)
                } else if entry.observedChange == nil, let delay = entry.reportDelay, newReport || delay >= 60 {
                    let seconds = Int(delay.rounded())
                    let lag = seconds < 60 ? "\(seconds)s" : "\(Int((delay / 60).rounded()))m"
                    Text(seconds == 0 ? "Recorded in under a second" : "Recorded \(lag) later")
                        .font(.caption.weight(newReport ? .semibold : .regular))
                        .foregroundStyle(newReport ? Color.accentColor : Color.secondary)
                } else if newReport {
                    Text("New report").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    private func sourceLine(_ label: String) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(entry.venue + " · " + label).fixedSize()
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.venue)
                Text(label)
            }
        }
        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
    }
}

private struct ReserveHistory: View {
    let day: MarketDay
    let dates: [MarketDay.Slot]
    @Binding var dateID: String?
    let explain: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private func ink(_ state: String?) -> Color {
        switch state {
        case "up", "up_slight": .init(uiColor: .systemGreen)
        case "down", "down_slight": .init(uiColor: .systemRed)
        default: .secondary
        }
    }

    var body: some View {
        let latest = dates.last { $0.result != nil } ?? dates.last
        let current = dates.first { $0.id == dateID } ?? latest
        let result = current?.result
        let color = ink(result?.state)
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .center))
        VStack(alignment: .leading, spacing: 6) {
            layout {
                Text(result?.share?.formatted(.percent.precision(.fractionLength(0))) ?? "—")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Met reserve").font(.headline)
                    if let result {
                        Text("\(result.met) of \(result.count) · \(current?.label ?? "")").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text("No results · \(current?.label ?? "")").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if dateID != nil {
                    Button("Latest") { dateID = nil }.font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44).accessibilityIdentifier("market.latest")
                } else if let comparison = result?.comparison {
                    Button(action: explain) {
                        HStack(spacing: 4) {
                            Circle().fill(color).frame(width: 8, height: 8)
                            Text(comparison)
                        }
                        .font(.caption.weight(.medium)).frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
            }
            GeometryReader { geo in
                let step = geo.size.width / CGFloat(dates.count)
                Canvas { ctx, size in
                    for (i, slot) in dates.enumerated() {
                        let share = slot.result?.share
                        let h = max(2, size.height * (share ?? 0))
                        let box = CGRect(x: CGFloat(i) * step, y: size.height - h, width: max(1, step - 2), height: h)
                        let bar = Path(roundedRect: box, cornerRadius: 1.5)
                        let marked = current?.id == slot.id
                        let tint = share == nil ? Color.secondary.opacity(0.25) : ink(slot.result?.state)
                        ctx.fill(bar, with: .color(tint.opacity(!marked && dateID != nil ? 0.45 : 1)))
                        if marked { ctx.stroke(bar, with: .color(.primary), lineWidth: 1.5) }
                        if differentiate && slot.result?.state.hasPrefix("down") == true {
                            ctx.fill(Path(CGRect(x: box.minX, y: box.midY, width: box.width, height: 2)), with: .color(.white))
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { location in
                    let i = min(max(Int(location.x / max(1, step)), 0), dates.count - 1)
                    dateID = dates[i].id
                }
            }
            .frame(height: 52)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("market.history")
            .accessibilityLabel("Share meeting reserve by Pacific day")
            .accessibilityValue((current?.label ?? "") + ", " + (result?.share?.formatted(.percent) ?? "No results"))
            .accessibilityAdjustableAction { direction in
                let i = dates.firstIndex { $0.id == current?.id } ?? 0
                let next = i + (direction == .increment ? 1 : -1)
                if dates.indices.contains(next) { dateID = dates[next].id }
            }
            HStack {
                Text(dates.first?.label ?? "")
                Spacer()
                if let share = day.usual_share, day.day == current?.id {
                    Text("Usual \(share.formatted(.percent.precision(.fractionLength(0))))")
                } else if let comparison = result?.comparison, dateID != nil {
                    Text(comparison)
                }
                Spacer()
                Text(dates.last?.label ?? "")
            }.font(.caption2).foregroundStyle(.secondary)
        }.padding(.bottom, 12)
    }
}

private struct MarketCoverage: View {
    let reads: MarketReads
    let venue: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let series = reads.series.value {
                    Section("Open auctions · past week") {
                        Text("Each point adds the high bids on open lots at those houses. The total changes when lots open or close, even if nobody bids. Older readings can include foreign bids counted as dollars on Bring a Trailer. Each reading keeps the rates used that day.")
                        Text("Gaps mark incomplete readings. New readings usually arrive every 15 minutes. The dashed line shows the prior seven days. Readings are paired seven days apart. Only the latest can use the nearest weekly reference when an exact match is missing.")
                        if series.total.points.contains(where: { $0.partial }) || series.total.earlier.contains(where: { $0.partial }) {
                            Text("Diamonds mark dollar totals that leave out high bids with no known currency or exchange rate. The lots still count.")
                        }
                        stamp("Latest", series.total.last.time)
                        LabeledContent("High bids", value: LiveBoardView.bidNumber(series.total.last.dollars))
                        if let omitted = series.total.last.omission {
                            LabeledContent("USD coverage", value: omitted)
                        }
                        if let prior = series.total.week {
                            stamp("Week earlier", prior.time)
                            if let omitted = prior.omission { LabeledContent("Prior USD coverage", value: omitted) }
                            LabeledContent("Then", value: LiveBoardView.bidNumber(prior.dollars) + " · " + prior.lots.formatted() + " lots")
                        }
                        ForEach(series.ordered, id: \.self) { key in
                            if let line = series.byHouse[key] {
                                LabeledContent {
                                    VStack(alignment: .trailing) {
                                        Text(LiveBoardView.bidNumber(line.last.dollars))
                                        Text("\(line.last.lots.formatted()) lots").font(.caption)
                                    }.monospacedDigit()
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(reads.window?.names[key] ?? LiveHouses.name(key))
                                        if let note = reads.tape.value?.collectionNote(for: key) {
                                            Text(note).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                Section("Bids · last 30 minutes") {
                    Text("Individual bids on open lots that match the same vehicle, auction, house and currency. Times are when bids happened. Late reports can fill earlier minutes.")
                    Text("Checks every 15 seconds while active, every 30 in Low Power Mode. Reports can arrive late. Snapshots of a standing bid or price stay out of the count.")
                    stamp("Checked", ProfileClock.date(reads.tape.value?.as_of))
                    if let window = reads.window, reads.tape.value != nil {
                        let rows = window.track(.bids, house: venue).rows
                        let label = venue.map { window.names[$0] ?? LiveHouses.name($0) } ?? "All houses"
                        if let venue, !reads.hasLiveList(for: venue) {
                            LabeledContent(label, value: "Live lots unavailable")
                        } else {
                            LabeledContent(label, value: rows.isEmpty ? "No reports" : rows.count.formatted())
                        }
                        if let newest = rows.first {
                            stamp("Latest bid", newest.time)
                            stamp("Recorded", ProfileClock.date(newest.receipt?.ingested_at))
                            LabeledContent("Recovered from history", value: rows.filter { $0.receipt?.recovered == true }.count.formatted())
                        }
                    }
                }
                Section("Highs observed · last 30 minutes") {
                    Text("Each lot appears once at its latest observed high. A change compares two readings of the same listing in its own currency. The exact bid time may be unknown.")
                    if let window = reads.window, reads.tape.value != nil,
                       venue.map({ reads.hasLiveList(for: $0) }) ?? true {
                        let rows = window.track(.highs, house: venue).rows
                        LabeledContent("Open lots with readings", value: rows.isEmpty ? "No reports" : rows.count.formatted())
                        if let newest = rows.first { stamp("Last high observed", newest.time) }
                    }
                }
                Section("Closing · next 24 hours") {
                    Text("Each bar shows one hour of scheduled closes. A newer bid or standing high on the same listing can update the amount and extend a deadline. A snapshot never counts as a new bid.")
                    stamp("BaT checked", reads.bat.checked)
                    stamp("Other houses checked", reads.houses.checked)
                    if let window = reads.window {
                        LabeledContent("Open lots shown", value: window.open.count.formatted())
                        if !reads.excluded.isEmpty {
                            LabeledContent("Live list unavailable", value: reads.excluded.formatted(.list(type: .and)))
                        }
                        if window.overlappingRows > 0 {
                            LabeledContent("Rows with a repeated vehicle ID", value: window.overlappingRows.formatted())
                            Text("The live list shows each vehicle once. Bring a Trailer takes priority when two houses share a vehicle ID.")
                        }
                    }
                }
                if let day = reads.day.value {
                    Section("Reserve results · Pacific days") {
                        Text("Each bar shows the share of comparable lots meeting reserve. Green is above usual for that weekday and mix of houses, red below. Missing days stay blank.")
                        Text("No-reserve sales and houses without a baseline are counted separately.")
                        stamp("Results", ProfileClock.date(day.as_of))
                        LabeledContent("Results day", value: day.day)
                        LabeledContent("Met reserve", value: day.met.formatted())
                        LabeledContent("Reserve unmet", value: day.unmet.formatted())
                        LabeledContent("No reserve sold", value: day.no_reserve_sold.formatted())
                        LabeledContent("Without baseline", value: day.unscored.formatted())
                        LabeledContent("Pending", value: day.awaiting.formatted())
                    }
                    ForEach(day.houses, id: \.source) { house in
                        Section(house.label) {
                            LabeledContent("Met reserve", value: "\(house.met) of \(house.met + house.unmet)")
                            if let usual = house.usual_share {
                                LabeledContent("Usual", value: usual.formatted(.percent.precision(.fractionLength(1))))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Market coverage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func stamp(_ title: String, _ date: Date?) -> some View {
        LabeledContent(title, value: date?.formatted(date: .abbreviated, time: .standard) ?? "Unavailable")
    }
}

struct MarketReceipt: View {
    let entry: MarketWindow.Entry
    var recordPrice: Claim? = nil
    var latest: MarketWindow.Entry? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let latest {
                    Section {
                        LabeledContent("High bid", value: LiveMoney.text(latest.amount, currency: latest.lot.currency))
                            .monospacedDigit()
                        let kind = latest.standing?.event_kind
                        stamp(kind == "bid" ? "Bid placed" : kind == "bid_snapshot" ? "High observed" : "Lot record updated",
                              latest.observedAt)
                        if let end = latest.lot.endsAtDate, end != entry.lot.endsAtDate {
                            let extended = entry.lot.endsAtDate.map { $0 < end } == true
                            stamp(extended ? "Extended to" : "Scheduled close", end)
                        }
                    } header: {
                        Text("Latest report · " + latest.venue)
                    }
                }
                Section {
                    Text(entry.lot.headline).font(.headline)
                    if let bid = entry.receipt {
                        if entry.isHigh {
                            LabeledContent("Recorded high", value: LiveMoney.text(bid.amount, currency: bid.currency)).monospacedDigit()
                            if let count = bid.bid_count { LabeledContent("Bids at reading", value: count.formatted()) }
                            stamp("High observed", entry.time)
                            if let prior = entry.priorHigh {
                                LabeledContent("Previous high", value: LiveMoney.text(prior.amount, currency: prior.currency))
                                stamp("Previous reading", ProfileClock.date(prior.bid_at))
                            }
                            Text("The clock shows when the high was observed. The listing may have changed before that.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            LabeledContent("Bid", value: LiveMoney.text(bid.amount, currency: bid.currency)).monospacedDigit()
                            stamp("Bid placed", entry.time)
                        }
                        stamp("Received", ProfileClock.date(bid.received_at))
                        stamp("Recorded", ProfileClock.date(bid.ingested_at))
                        if !entry.isHigh && bid.recovered == true {
                            Label("Recovered from bid history", systemImage: "clock.arrow.circlepath").font(.subheadline)
                        }
                    } else if let amount = entry.lot.currentBid, amount > 0, amount < 10_000_000_000 {
                        LabeledContent("Recorded high", value: LiveMoney.text(amount, currency: entry.lot.currency))
                        if let standing = entry.standing {
                            stamp(standing.event_kind == "bid" ? "Bid placed" : "High observed", ProfileClock.date(standing.bid_at))
                            stamp("Recorded", ProfileClock.date(standing.ingested_at))
                        }
                    }
                    if let previous = entry.priorBid, entry.bidChange != nil {
                        LabeledContent("Previous reported bid", value: LiveMoney.text(previous.amount, currency: previous.currency))
                        stamp("Previous bid placed", ProfileClock.date(previous.bid_at))
                    }
                    if let updated = ProfileClock.date(entry.lot.updatedAt) {
                        stamp("Lot record updated", updated)
                    }
                    stamp("Scheduled close", entry.lot.endsAtDate)
                } header: {
                    Text(latest == nil ? entry.venue : "Report you opened")
                }
                if let recordPrice, let value = recordPrice.value.number, value != entry.amount,
                   recordPrice.source.kind == .listing, recordPrice.source.method == "bid",
                   let key = MarketTape.Receipt.listing(entry.lot.listingUrl),
                   key == MarketTape.Receipt.listing(recordPrice.source.url) {
                    Section("Vehicle record") {
                        LabeledContent("Bid on file", value: ProfileHeaderBlock.money(recordPrice))
                        if let date = ProfileClock.date(recordPrice.observed_at) { stamp("Observed", date) }
                        else { Text("Observation time unknown").font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                if let url = WebLink.url(entry.receipt?.source_url ?? entry.lot.listingUrl) {
                    Link(destination: url) {
                        Label("Open original listing", systemImage: "arrow.up.right.square")
                    }.accessibilityIdentifier("market.original")
                }
            }
            .navigationTitle(entry.isHigh ? "Observed high" : (entry.receipt == nil ? "Auction" : "Bid history"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents(entry.receipt == nil && entry.standing == nil && entry.priorBid == nil && recordPrice == nil ? [.medium, .large] : [.large])
    }

    @ViewBuilder private func stamp(_ title: String, _ date: Date?) -> some View {
        if let date { LabeledContent(title, value: date.formatted(date: .abbreviated, time: .standard)) }
    }
}
