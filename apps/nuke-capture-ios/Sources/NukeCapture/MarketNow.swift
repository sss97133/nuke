// MarketNow.swift — start with the whole market. The marks select the records underneath.
import SwiftUI

@MainActor @Observable
private final class MarketRead<Value> {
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
private final class MarketReads {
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
        guard let series = series.value, houses.value != nil else { return [] }
        return series.ordered.filter { $0 != "bringatrailer" && !hasLiveList(for: $0) }
            .map { LiveHouses.name($0) }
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
                newReports = next.newReports(since: previous).union(next.newReports(since: previous, kind: "bid_snapshot"))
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

    private func firstBoard(_ force: Bool) async {
        await bat.read { try await LiveBoard.fetch(maxAge: force ? 0 : 30) }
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

struct MarketNowView: View {
    let visible: Bool
    let openAuctions: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @State private var reads = MarketReads()
    @State private var selected: Lane?
    @State private var dateID: String?
    @State private var showDetails = false
    @State private var venue: String?
    @State private var expanded = false
    // A selected bar moves with the rolling window. Its label and rows use the very same anchor.
    @State private var selectedBin: Int?
    @State private var receipt: MarketWindow.Entry?
    private typealias Lane = MarketWindow.Lane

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
                if let series = reads.series.value {
                    MarketChart(series: series, names: reads.window?.names ?? [:], house: $venue, explain: { showDetails = true })
                    Divider()
                }
                if venue == nil || venue == "bringatrailer" {
                    MarketWeekendLink(showsChevron: true)
                        .buttonStyle(.plain)
                        .padding(.vertical, NukeSpace.sm)
                    Divider()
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
                    ProgressView("Reading auctions…").frame(maxWidth: .infinity).padding(.vertical, 60)
                }
                if let day = reads.day.value, !reads.dates.isEmpty {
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
        .onChange(of: venue) { _, _ in selected = nil; expanded = false; selectedBin = nil }
        .refreshable { await reads.refresh() }
        // A sheet leaves the presenting tab mounted. Do not restart the public readers
        // while the owner is in Profile, including the on-device Photo days viewer.
        .task(id: visible && phase == .active) {
            if visible && phase == .active { await reads.follow() }
        }
        .sheet(item: $receipt) { MarketReceipt(entry: $0) }
        .sheet(isPresented: $showDetails) { MarketCoverage(reads: reads, venue: venue) }
        .accessibilityIdentifier("market.now")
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
        let matches = reads.window?.bids.rows.filter { venue == nil || $0.house == venue } ?? []
        let highs = reads.window?.highs.rows.filter { venue == nil || $0.house == venue } ?? []
        let added = (matches + highs).filter { reads.newReports.contains($0.id) }.count
        HStack {
            Button { showDetails = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                    if let checked = ProfileClock.date(reads.tape.value?.as_of) {
                        Text("Checked \(checked.formatted(date: .omitted, time: .standard))").monospacedDigit()
                        if added > 0 {
                            Text(added == 1 ? "1 new report" : "\(added) new reports")
                                .fontWeight(.semibold).foregroundStyle(Color.accentColor)
                                .accessibilityIdentifier("market.received")
                        } else if let latest = [matches.first, highs.first].compactMap({ $0 }).max(by: { $0.time < $1.time }),
                                  checked >= latest.time, !reads.tape.failed {
                            let age = Int(checked.timeIntervalSince(latest.time) / 60)
                            let kind = latest.isHigh ? "High seen" : "Bid"
                            Text(age == 0 ? "· \(kind) <1m ago" : "· \(kind) \(age)m ago")
                        }
                    } else { Text("Market coverage") }
                }
                .font(.caption)
                .frame(minHeight: 44)
            }.foregroundStyle(.secondary).accessibilityIdentifier("market.coverage")
            Spacer()
            auctions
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
        let active = selected ?? defaultLane(bids: bids, highs: highs)
        let track = active.map { market.track($0, house: venue) }
        let interval = track?.interval(for: selectedBin)
        let all = track?.entries(in: selectedBin) ?? (bids.rows + highs.rows).sorted {
            $0.time == $1.time ? $0.id < $1.id : $0.time > $1.time
        }
        let vertical = type >= .xxLarge
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
        layout {
            measure(bids, active: active)
            measure(highs, active: active)
            measure(closing, active: active)
        }
        HStack(alignment: .firstTextBaseline) {
            if let interval {
                Button {
                    selectedBin = nil
                    expanded = false
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(interval.start.formatted(date: .omitted, time: .shortened) + " – " +
                                 interval.end.formatted(date: .omitted, time: .shortened))
                            Text(interval.start.formatted(.dateTime.month(.abbreviated).day()) + " · " +
                                 (active == .bids ? "\(all.count) bids" : (active == .highs ? "\(all.count) highs" : "\(all.count) closing")))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Image(systemName: "xmark.circle.fill")
                    }
                    .font(.subheadline.weight(.semibold))
                }.accessibilityIdentifier("market.clearTime")
            } else {
                Text(title(for: active)).font(.title3.bold())
            }
            Spacer(minLength: 4)
            NavigationLink(value: MarketBoardScope(house: venue, label: venue.flatMap { market.names[$0] },
                                                          reports: market.updates)) {
                Label("By make", systemImage: "square.grid.3x2.fill").font(.subheadline)
            }.accessibilityLabel("Open lots by make").accessibilityIdentifier("market.byMake")
        }.frame(minHeight: 44)
        if all.isEmpty {
            let missingBoard = venue == "bringatrailer" ? reads.bat.value == nil : reads.houses.value == nil
            let waiting = venue != nil && missingBoard
            let noBids = reads.tape.value == nil ? "Individual bids unavailable." : "No individual bids reported for these lots in this window."
            let noHighs = reads.tape.value == nil ? "High readings unavailable." : "No standing highs reported for these lots in this window."
            let empty = active == .highs ? noHighs : (active == .bids ? noBids : "No scheduled closes in this window.")
            Text(waiting ? "Waiting for this auction house." : empty)
                .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 8)
        }
        ForEach(all.prefix(expanded ? all.count : 5)) { row in
            HStack(spacing: 4) {
                NavigationLink(value: row.vehicle) { MarketEntry(entry: row, newReport: row.receipt != nil && reads.newReports.contains(row.id)) }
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
            Divider()
        }
        if all.count > 5 {
            Button(expanded ? "Show fewer" : "Show all \(all.count.formatted())") { expanded.toggle() }
                .frame(maxWidth: .infinity, minHeight: 44)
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
        case .highs: "Highs observed"
        case .closing: "Closing next"
        case nil: "Latest activity"
        }
    }

    private func measure(_ track: MarketWindow.Track, active: Lane?) -> some View {
        let lane = track.lane, bins = track.bins
        let selectedLane = lane == active || (active == nil && lane != .closing)
        let count = track.rows.count
        let unknown = lane != .closing && (reads.tape.value == nil || count == 0)
        let unit = lane == .bids ? (count == 1 ? "bid" : "bids") : (lane == .highs ? (count == 1 ? "high" : "highs") : "closing")
        let ink = selectedLane ? Color.accentColor : Color.secondary
        let focus = selectedLane ? selectedBin : nil
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                if selected == lane && selectedBin == nil {
                    selected = nil
                    expanded = false
                } else {
                    focusTrack(lane, bin: nil)
                }
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(lane == .closing ? "Next 24 hours" : "Last 30 min")
                        .font(.caption).foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(unknown ? "—" : count.formatted()).font(.title.bold()).monospacedDigit()
                            Text(unit).font(.subheadline.weight(.medium))
                        }.fixedSize()
                        Text((unknown ? "—" : count.formatted()) + " " + unit).font(.headline)
                    }
                    .frame(minHeight: 36)
                    .foregroundStyle(selectedLane ? Color.accentColor : Color.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(unknown ? (reads.tape.value == nil ? "Unavailable" : "No reports") : count.formatted())
            .accessibilityIdentifier("market." + lane.rawValue)
            .accessibilityAddTraits(selectedLane ? .isSelected : [])
            GeometryReader { geo in
                let step = max(1, geo.size.width / CGFloat(bins.count))
                Canvas { context, size in
                    let scale = size.height / CGFloat(max(1, bins.max() ?? 1))
                    for (i, bin) in bins.enumerated() {
                        let h = max(2, CGFloat(bin) * scale)
                        let bar = CGRect(x: CGFloat(i) * step, y: size.height - h, width: max(1, step - 1.5), height: h)
                        let faded = bin == 0 || (focus != nil && focus != i)
                        context.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(faded ? ink.opacity(0.23) : ink))
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { location in
                    let bin = min(max(0, Int(location.x / step)), bins.count - 1)
                    focusTrack(lane, bin: bins[bin] > 0 && bin != focus ? bin : nil)
                }
            }
            .frame(height: 44)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("market.bars." + lane.rawValue)
            .accessibilityLabel(lane == .bids ? "Bids per minute" : (lane == .highs ? "Highs observed per minute" : "Closes per hour"))
            .accessibilityValue(focus.map { "\(bins[$0])" } ?? "All")
            .accessibilityAdjustableAction { direction in
                let filled = bins.indices.filter { bins[$0] > 0 }
                let next = direction == .increment
                    ? filled.first { $0 > (focus ?? -1) }
                    : filled.last { $0 < (focus ?? bins.count) }
                focusTrack(lane, bin: next)
            }
            Rectangle().fill(selectedLane ? Color.accentColor : Color.clear).frame(height: 2)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func focusTrack(_ lane: Lane, bin: Int?) {
        selected = lane
        selectedBin = bin
        expanded = false
    }

}

private struct MarketEntry: View {
    let entry: MarketWindow.Entry
    let newReport: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let lot = entry.lot
        let amount = entry.receipt?.amount ?? lot.currentBid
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
            .frame(width: 100, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(lot.headline.isEmpty ? "Auction lot" : lot.headline)
                    .font(.subheadline.weight(.semibold)).lineLimit(type.isAccessibilitySize ? nil : 2)
                HStack(spacing: 6) {
                    if let amount, amount > 0, amount < 10_000_000_000 {
                        Text(LiveMoney.text(amount, currency: lot.currency)).font(.headline.monospacedDigit())
                    } else { Text("No bid shown").font(.subheadline) }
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
                } else if let delay = entry.reportDelay, newReport || delay >= 60 {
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
        .padding(.vertical, 10)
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
                        Text("Each point adds the high bids on open lots across the same houses. A close takes a lot off the board. Amounts use each reading’s published currency rates.")
                        Text("Gaps mark incomplete readings. New readings usually arrive every 15 minutes. The dashed line shows the prior seven days. Readings are paired seven days apart. Only the latest can use the nearest weekly reference when an exact match is missing.")
                        stamp("Latest", series.total.last.time)
                        LabeledContent("High bids", value: LiveBoardView.bidNumber(series.total.last.dollars))
                        if let prior = series.total.week {
                            stamp("Week earlier", prior.time)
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

private struct MarketReceipt: View {
    let entry: MarketWindow.Entry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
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
                    if let updated = ProfileClock.date(entry.lot.updatedAt) {
                        stamp("Lot record updated", updated)
                    }
                    stamp("Scheduled close", entry.lot.endsAtDate)
                } header: {
                    Text(entry.venue)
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
        .presentationDetents(entry.receipt == nil && entry.standing == nil ? [.medium, .large] : [.large])
    }

    @ViewBuilder private func stamp(_ title: String, _ date: Date?) -> some View {
        if let date { LabeledContent(title, value: date.formatted(date: .abbreviated, time: .standard)) }
    }
}
