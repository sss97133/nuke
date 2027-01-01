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
        await tape.read { try await MarketTape.fetch() }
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
    // to the visible app task, so navigating away or backgrounding cancels them all together.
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
            column {
                if !fullList { front }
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
        .sheet(isPresented: $showDetails) { MarketCoverage(reads: reads, venue: venue) }
        .accessibilityIdentifier(fullList ? "market.activity" : "market.now")
    }

    /// The Market page is short, so all of it exists at once; the full activity list is built as it scrolls.
    @ViewBuilder private func column(@ViewBuilder _ content: () -> some View) -> some View {
        if fullList { LazyVStack(alignment: .leading, spacing: 0, content: content) }
        else { VStack(alignment: .leading, spacing: 0, content: content) }
    }

    /// The day. It keeps its place while it is first read, so nothing moves under a tap.
    @ViewBuilder private var front: some View {
        if let day = reads.day.value, !reads.dates.isEmpty {
            MarketFront(day: day, dates: reads.dates, dateID: $dateID)
        } else if !reads.day.failed {
            ProgressView().frame(maxWidth: .infinity, minHeight: 260)
        }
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
        // Bids that a house reports one by one. A house that only shows its standing high is read again hours later,
        // so a higher price there is no bid of the last half hour: it updates the car's price and is not counted.
        let bids = market.track(.bids, house: venue)
        let closing = market.track(.closing, house: venue)
        let active = period?.lane ?? selected ?? (bids.rows.isEmpty ? .closing : .bids)
        let track = active == .closing ? closing : bids
        let interval = period?.range
        let all = track.entries(during: interval)
        let shown = fullList ? all : MarketWindow.overview(all)
        let vertical = type >= .xxLarge
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            measure(bids, active: active)
            measure(closing, active: active)
        }
        MarketActivityChart(track: track, focus: Binding(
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
            let noBids = reads.tape.value == nil ? "The bids could not be read." : "No bids seen in the last 30 minutes."
            let empty = active == .bids ? noBids : "Nothing closes in the next 24 hours."
            Text(waiting ? "Waiting for this auction house." : period == nil ? empty :
                 "No open cars at this time. Clear the time to see the latest.")
                .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 8)
        }
        ForEach(shown) { row in
            NavigationLink(value: row.vehicle) { MarketEntry(entry: row) }
                .orbCar(row.lot.vehicleUUID?.uuidString, [row.lot.year.map(String.init), row.lot.make, row.lot.model])
                .buttonStyle(.plain)
                .accessibilityIdentifier("market.lot." + row.lot.id)
            Divider()
        }
    }

    private func title(for lane: Lane) -> String { lane == .closing ? "Closing next" : "Latest bids" }

    private func measure(_ track: MarketWindow.Track, active: Lane?) -> some View {
        let lane = track.lane
        let on = lane == active
        let count = track.rows.count
        // The houses' feeds can fall silent without a sign, so an empty half hour is a dash and never a zero.
        let missing = lane != .closing && (reads.tape.value == nil || count == 0)
        let label = lane == .closing ? "end in 24h" : count == 1 ? "bid in 30 min" : "bids in 30 min"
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
        .accessibilityValue(missing ? (reads.tape.value == nil ? "Unavailable" : "None seen") : count.formatted())
        .accessibilityIdentifier("market." + lane.rawValue)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One bar a minute for the bids of the last half hour, or one an hour for the closes of the next day.
/// The tile above says which of the two and how long, so the axis only has its two ends.
private struct MarketActivityChart: View {
    let track: MarketWindow.Track
    @Binding var focus: DateInterval?

    static func color(_ lane: MarketWindow.Lane) -> Color { lane == .closing ? .primary : .blue }

    var body: some View {
        let bins = track.bins
        let peak = max(1, bins.max() ?? 0)
        let occupied = bins.indices.filter { bins[$0] > 0 }
        let closing = track.lane == .closing
        let firstDate = track.lane.interval(0, now: track.anchor).start
        let lastDate = track.lane.interval(bins.count - 1, now: track.anchor).end
        let cursor = track.cursor(for: focus)
        VStack(spacing: 3) {
            GeometryReader { geo in
                let step = max(1, geo.size.width / CGFloat(bins.count))
                Canvas { context, size in
                    let scale = size.height / CGFloat(peak)
                    if let focus {
                        let x = step * focus.start.timeIntervalSince(firstDate) / track.lane.span
                        let band = CGRect(x: x, y: 0, width: step, height: size.height)
                        context.fill(Path(band), with: .color(.primary.opacity(0.09)))
                    }
                    for i in bins.indices {
                        let x = step * CGFloat(i)
                        let fade = focus.map { range in
                            let slot = track.lane.interval(i, now: track.anchor)
                            return range.start >= slot.end || range.end <= slot.start
                        } ?? false
                        let width = max(1, step - 2)
                        let baseline = CGRect(x: x, y: size.height - 2, width: width, height: 2)
                        context.fill(Path(baseline), with: .color(.secondary.opacity(0.18)))
                        guard bins[i] > 0 else { continue }
                        let h = max(3, CGFloat(bins[i]) * scale)
                        let bar = Path(roundedRect: CGRect(x: x, y: size.height - h, width: width, height: h), cornerRadius: 1)
                        context.fill(bar, with: .color(Self.color(track.lane).opacity(fade ? 0.25 : 1)))
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { location in
                    let i = min(max(0, Int(location.x / step)), bins.count - 1)
                    focus = occupied.contains(i) && cursor != i ? track.interval(for: i) : nil
                }
            }
            .frame(height: 52)
            HStack(spacing: 6) {
                Text(firstDate, style: .time)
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
        .accessibilityIdentifier("market.bars." + track.lane.rawValue)
        .accessibilityLabel(closing ? "Closes per hour" : "Bids per minute")
        .accessibilityValue(description(unit: closing ? "hour" : "minute"))
        .accessibilityAdjustableAction { direction in
            let index = direction == .increment
                ? occupied.first { $0 > (cursor ?? -1) }
                : occupied.last { $0 < (cursor ?? bins.count) }
            focus = track.interval(for: index)
        }
    }

    private func description(unit: String) -> String {
        guard let focus else { return "All " + unit + "s" }
        return "\(focus.start.formatted(date: .omitted, time: .standard)), \(track.entries(during: focus).count)"
    }
}

private struct MarketEntry: View {
    let entry: MarketWindow.Entry
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let lot = entry.lot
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
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { price }
                    VStack(alignment: .leading, spacing: 3) { price }
                }
                if entry.receipt != nil {
                    sourceLine("Bid " + entry.time.formatted(date: .omitted, time: .shortened))
                } else {
                    TimelineView(ExploreClockSchedule(ends: entry.time)) { context in
                        sourceLine(LiveBoardView.countdown(entry.time, now: ServerClock.now(context.date)))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var price: some View {
        let lot = entry.lot
        if let amount = entry.amount, amount > 0, amount < 10_000_000_000 {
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
                        Text("The word compares the share of reserves met with what is usual for that weekday and mix of houses. Green is above, red below. An outline is a day with no results.")
                        Text("On the day itself each square is one lot at its closing time. The line is the share met so far, the dashes are the usual share. No-reserve sales and houses without a baseline are left out of the share.")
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
