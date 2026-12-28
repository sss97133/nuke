import SwiftUI

/// The entry does not wait on the live board or request the history on every board refresh.
struct MarketWeekendLink: View {
    var showsChevron = false

    var body: some View {
        NavigationLink(value: MarketWeekend.Request()) {
            HStack(spacing: NukeSpace.md) {
                if let mark = VehicleFirstScreen.sourceMarkURL(label: MarketWeekend.House.bat.name) {
                    NukeSourceLogo(url: mark, name: MarketWeekend.House.bat.name, height: 28, plainFallback: true, bare: true)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: NukeSpace.xs) {
                    Text("Bidding and sales").font(.headline)
                    Text("Bring a Trailer · Christmas 2026").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if showsChevron {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            .frame(minHeight: NukeSize.minTap).contentShape(Rectangle())
        }
        .accessibilityIdentifier("weekend.open")
    }
}

struct MarketWeekendView: View {
    typealias Story = MarketWeekend
    @State private var request: Story.Request

    init(request: Story.Request) {
        _request = State(initialValue: request)
    }
    @State private var read: Story?
    @State private var previous: Story?
    @State private var inspect: Story.Measure?
    @State private var jump = 0
    @State private var preview: Story.Preview?
    @State private var failure: String?
    @State private var retrying = false
    @State private var retry = 0
    @State private var make: String?
    private var against: Story.Side { request.against }
    @State private var side = Story.Side.current
    @State private var selected: UUID?
    @State private var filter: Story.Filter?
    @State private var limit = 16
    @State private var hour = 48
    @State private var pickingMake = false
    @State private var comparingCounts = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        ScrollViewReader { reader in
            content
                .onChange(of: jump) { reader.scrollTo("weekend.auctions", anchor: .top) }
                .onChange(of: request.p_view) { reader.scrollTo("weekend.controls", anchor: .top) }
        }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: NukeSpace.sm) {
                title.id("weekend.controls")
                if let read, read.matches(request) {
                    storyBody(read)
                } else if let failure {
                    previewBoard
                    controls
                    ContentUnavailableView {
                        Label("Comparison unavailable", systemImage: "chart.bar")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("Try again") { retry += 1 }.buttonStyle(NukePrimaryButtonStyle())
                    }
                } else {
                    previewBoard
                    controls
                    ProgressView(retrying ? "The request timed out. Trying once more…" : "Reading the two weeks…")
                        .frame(maxWidth: .infinity).padding(.vertical, NukeSpace.xxl)
                }
            }
            .padding(.horizontal).padding(.bottom, NukeSpace.xxl)
            .frame(maxWidth: 700).frame(maxWidth: .infinity)
        }
        .navigationTitle(request.p_source.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                calendar
            }
            ToolbarItem(placement: .topBarTrailing) {
                if let url = Story.link(request, make: make, side: side, event: selected, filter: filter, hour: hour) {
                    let issuer = make.map { $0 + " · " + request.p_source.short } ?? request.p_source.name
                    let title = Text(issuer + " · " + Story.day(request.p_sunday, "MMM d, yyyy") + " · Nuke")
                    ShareLink(item: url, subject: title, message: shareMessage,
                              preview: SharePreview(title, image: Self.shareIcon, icon: Self.shareIcon))
                        .accessibilityLabel("Share this comparison")
                }
            }
        }
        .task(id: request) {
            let sunday = request.p_sunday
            let source = request.p_source
            guard request.p_view == .bids, make == nil, preview?.sunday != sunday || preview?.source != source,
                  read?.sunday != sunday || read?.source != source else { return }
            if let brief = try? await Story.Preview.fetch(sunday, source), !Task.isCancelled { preview = brief }
        }
        .task(id: request.p_sunday + request.wireView + request.p_source.rawValue + String(retry)) {
            let query = request
            if read?.matches(query) == true { return }
            failure = nil
            retrying = false
            // A quick round trip between Bidding and Sales needs no second full read.
            if let cached = previous, cached.matches(query), ServerClock.now().timeIntervalSince1970 - cached.asOf < 120 {
                previous = read
                read = cached
                return
            }
            do {
                let fresh = try await Story.fetch(query, onRetry: {
                    if !Task.isCancelled && query == request { retrying = true }
                })
                guard !Task.isCancelled, query == request else { return }
                previous = read
                read = fresh
            } catch {
                if !Task.isCancelled && query == request {
                    failure = ReadFailure.text(error, fallback: "The weekend records didn’t load.")
                }
            }
        }
        .sheet(isPresented: $pickingMake) {
            if let read {
                MakePickerSheet(selected: $make, makes: [], additionalMakes: Set(read.makes),
                                showsCounts: false, title: "Auction makes")
            }
        }
        .onChange(of: request) { reset() }
        .onChange(of: make) { reset() }
        .onChange(of: request.p_source) { make = nil }
        .accessibilityIdentifier("weekend.story")
    }

    // Use the installed app’s mark in the system preview. No auction image is exported.
    private static let shareIcon: Image = {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let files = primary?["CFBundleIconFiles"] as? [String]
        if let name = files?.last, let icon = UIImage(named: name) { return Image(uiImage: icon) }
        return Image(systemName: "chart.bar.xaxis")
    }()

    private var shareMessage: Text? {
        guard let read, read.matches(request) else { return nil }
        if hour != 48, let point = read.total(side, make: make)?.hours?[hour],
           let period = read.periods.first(where: { $0.key == side }) {
            let time = Story.stamp(period.cut - Double(48-hour) * 3600)
            if let selected, let lot = read.lots.first(where: { $0.id == selected && $0.key == side }) {
                let bids = lot.timedBids(through: hour, cut: period.cut).count
                let noun = bids == 1 ? "bid" : "bids"
                return Text("\(lot.name) · Through \(time) Pacific · \(bids.formatted()) \(noun)")
            }
            return Text("Through \(time) Pacific · \(point.bids.formatted()) recorded bids")
        }
        if let selected, let lot = read.lots.first(where: { $0.id == selected && $0.key == side }),
           let period = read.periods.first(where: { $0.key == side }) {
            let note = read.hasPosts(side) ? lot.reading : "No timed data this weekend"
            return Text(lot.name + " · " + period.range(read.view) + " · " + note)
        }
        let context = make.map { $0 + " · " } ?? ""
        return Text(context + read.shareReading(make: make, against: against))
    }

    @ViewBuilder private var previewBoard: some View {
        if let preview, preview.sunday == request.p_sunday && preview.source == request.p_source && request.p_view == .bids && make == nil {
            WeekendBoard(board: preview.board, house: preview.source)
        }
    }

    private func reset() { choose(.current); comparingCounts = false }

    private func choose(_ period: Story.Side, _ metric: Story.Measure? = nil, subset: Story.Filter? = nil) {
        side = period
        inspect = metric
        filter = subset
        selected = nil
        limit = 16
        hour = 48
    }

    private var calendar: some View {
        Menu {
            Section(Story.day(request.p_sunday, "MMMM d, yyyy")) {
                step(-1)
                step(1)
                Button("Christmas 2026") { request.p_sunday = Story.christmas }
                Button("Latest weekend") { request.p_sunday = Story.latestSunday(ServerClock.now()) }
            }
            Picker("Auction house", selection: $request.p_source) {
                ForEach(Story.House.allCases, id: \.self) { Text($0.name).tag($0) }
            }
        } label: {
            HStack(spacing: NukeSpace.sm) {
                if let mark = VehicleFirstScreen.sourceMarkURL(label: request.p_source.name) {
                    NukeSourceLogo(url: mark, name: request.p_source.name, height: 28, plainFallback: true, bare: true)
                } else { Text(request.p_source.short) }
                Text(Story.day(request.p_sunday, "MMM d, yyyy")).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption2)
            }.frame(minHeight: NukeSize.minTap)
        }
        .accessibilityLabel(request.p_source.name + " · " + Story.day(request.p_sunday, "MMM d, yyyy"))
        .accessibilityHint("Choose a weekend or auction house")
        .accessibilityIdentifier("weekend.house")
    }

    private func step(_ count: Int) -> some View {
        let next = Story.shift(request.p_sunday, weeks: count)
        return Button(count < 0 ? "Previous weekend" : "Next weekend") {
            if let next { request.p_sunday = next }
        }
        .disabled((next ?? "") < "2000-01-01" || (next ?? "") > Story.latestSunday(ServerClock.now()))
    }

    private var title: some View {
        let layout = type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout())
        return layout {
            Text(request.p_view == .bids ? "Bids per vehicle" : "Share sold")
                .font(.headline).accessibilityAddTraits(.isHeader)
            if type < .xxLarge { Spacer(minLength: NukeSpace.sm) }
            if let read, read.matches(request), !read.makes.isEmpty || make != nil {
                Button { pickingMake = true } label: {
                    HStack(spacing: NukeSpace.xs) {
                        if let make { MakeIdentityView(make: make, height: 18) }
                        else { Text("All makes") }
                        Image(systemName: "chevron.down").font(.caption2)
                    }.font(.subheadline).frame(minHeight: NukeSize.minTap)
                }
                .accessibilityLabel(make ?? "All makes")
                .accessibilityIdentifier("weekend.make")
            }
        }.frame(minHeight: NukeSize.minTap)
    }

    private var controls: some View {
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout(spacing: NukeSpace.md))
        return layout {
            Picker("Measure", selection: $request.p_view) {
                ForEach(Story.Lens.allCases, id: \.self) { Text($0.name).tag($0) }
            }.pickerStyle(.segmented)
            if request.p_view == .sales {
                Menu {
                    Picker("Compare with", selection: $request.reference) {
                        Text("Prior week").tag(Story.Side.prior)
                        Text("Year earlier").tag(Story.Side.year)
                    }
                } label: {
                    HStack(spacing: NukeSpace.xs) {
                        Text(against == .year ? "Year earlier" : "Prior week")
                        Image(systemName: "chevron.down").font(.caption2)
                    }.fixedSize(horizontal: true, vertical: false).font(.subheadline)
                }.accessibilityIdentifier("weekend.compare")
            }
        }.frame(minHeight: NukeSize.minTap)
    }

    @ViewBuilder private func leadChart(_ read: Story) -> some View {
        let a = read.total(against, make: make)
        let b = read.total(.current, make: make)
        if let gap = read.comparisonGap(make: make, against: against) {
            Text("No comparison").font(.title2.bold())
            Text(gap).font(.subheadline).foregroundStyle(.secondary)
        } else if read.view == .bids, let a, let b, let first = a.hours, let second = b.hours,
                  let prior = read.periods.first(where: { $0.key == against }),
                  let current = read.periods.first(where: { $0.key == .current }) {
            MarketWeekendPace(current: second, reference: first, currentLots: b.lots, referenceLots: a.lots,
                              currentDate: current, referenceDate: prior, change: a.changes?.perLot, hour: $hour) { key, chosen in
                choose(key)
                hour = chosen
                jump += 1
            }
            .onChange(of: hour) { _, h in
                if h < 48 { inspect = nil; filter = nil; selected = nil; limit = 16 }
            }
        } else {
            // A cached pre-series read still has the two endpoint rates.
            let sales = read.view == .sales
            let change = sales ? a?.changes?.sellThrough : a?.changes?.perLot
            let value = sales ? b?.sellThrough : b?.perLot
            let maxRate = max(a?.perLot ?? 0, b?.perLot ?? 0)
            Button {
                choose(.current, subset: b?.outcomeSubset)
                jump += 1
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: NukeSpace.sm) {
                    if let value {
                        Text(value.formatted(.number.precision(.fractionLength(sales ? 1 : 2))) + (sales ? "%" : ""))
                            .font(.largeTitle.bold().monospacedDigit())
                    }
                    if let delta = Story.movement(change, points: sales) {
                        Text(delta).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
                    }
                }.frame(minHeight: NukeSize.minTap).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(sales ? "Show all known outcomes" : "Show eligible auctions")
            .accessibilityIdentifier("weekend.result")
            ForEach([Story.Side.current, against], id: \.self) { key in
                if let p = read.periods.first(where: { $0.key == key }), let t = read.total(key, make: make),
                   let amount = sales ? t.sellThrough : t.perLot {
                    Button {
                        choose(key, subset: t.outcomeSubset)
                        jump += 1
                    } label: {
                        VStack(alignment: .leading, spacing: NukeSpace.sm) {
                            let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) :
                                AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                            layout {
                                Text(p.range(read.view))
                                if type < .xxLarge { Spacer() }
                                if let sold = t.sold, let known = t.known {
                                    Text("\(sold.formatted()) of \(known.formatted())").foregroundStyle(.secondary)
                                }
                                Text(amount.formatted(.number.precision(.fractionLength(sales ? 1 : 2))) + (sales ? "%" : ""))
                                    .fontWeight(.semibold)
                            }.font(.subheadline.monospacedDigit())
                            GeometryReader { box in
                                if sales || maxRate > 0 {
                                    Rectangle().fill(key == .current ? Color.accentColor : Color.secondary)
                                        .frame(width: box.size.width * amount / (sales ? 100 : maxRate))
                                }
                            }.frame(height: NukeSpace.sm).background(Color(.quaternarySystemFill))
                        }
                        .frame(minHeight: NukeSize.minTap).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("weekend.sample." + key.rawValue)
                }
            }
            if sales { Text(read.saleBasis(make: make)).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func countSummary(_ read: Story) -> String {
        guard let current = read.total(.current, make: make),
              read.comparisonGap(make: make, against: against) == nil else { return "Recorded counts" }
        let changes = read.total(against, make: make)?.changes
        if let bids = current.bids {
            func delta(_ percent: Double?) -> String {
                Story.movement(percent).map { " (\($0))" } ?? ""
            }
            return bids.formatted() + (bids == 1 ? " bid" : " bids") + delta(changes?.bids)
                + " on " + current.lots.formatted() + (current.lots == 1 ? " vehicle" : " vehicles") + delta(changes?.lots)
        }
        if let amount = current.display(.volume, hasWindow: true), current.priced != nil, current.sold != nil {
            return "\(amount) · USD confirmed for \(priced(current))"
        }
        if let n = current.sold { return "\(n.formatted()) sold · No confirmed USD prices" }
        return "Recorded sales"
    }

    @ViewBuilder private func comparison(_ read: Story) -> some View {
        let prior = read.total(against, make: make)
        let comparable = read.comparisonGap(make: make, against: against) == nil
        let measures: [Story.Measure] = read.view == .sales ? [.lots, .sold, .volume] : [.lots, .bids, .accounts, .reach]
        let wide = type >= .xxLarge
        if let earlier = read.periods.first(where: { $0.key == against }),
           let latest = read.periods.first(where: { $0.key == .current }) {
            Grid(alignment: .trailing, horizontalSpacing: NukeSpace.sm, verticalSpacing: 0) {
                if !wide {
                    GridRow {
                        Text(read.view == .bids ? "48 hours" : "Closings")
                            .font(.caption).foregroundStyle(.secondary).gridCellAnchor(.leading)
                        periodButton(latest, read.view)
                        periodButton(earlier, read.view)
                        Text("Change").font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(measures, id: \.self) { metric in
                    let delta = change(metric, prior?.changes, comparable: comparable)
                    Divider().gridCellColumns(wide ? 2 : 4)
                    if wide {
                        GridRow {
                            Text(metric.rawValue).font(.subheadline.bold()).gridCellAnchor(.leading)
                            Text(delta ?? "").font(.subheadline.monospacedDigit())
                        }.padding(.top, NukeSpace.sm)
                        ForEach([latest,earlier], id: \.key) { p in
                            GridRow {
                                periodButton(p, read.view).gridCellAnchor(.leading)
                                cell(read, metric, p)
                            }
                        }
                    } else {
                        GridRow {
                            Text(metric.rawValue).font(.subheadline).gridCellAnchor(.leading)
                            cell(read, metric, latest)
                            cell(read, metric, earlier)
                            Text(delta ?? "—").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    if inspect == metric, let t = read.total(side, make: make) {
                        Button { jump += 1 } label: {
                            HStack {
                                Text(metric.explain(t)).font(.footnote).multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "arrow.down")
                            }.padding(NukeSpace.sm).frame(minHeight: NukeSize.minTap)
                                .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: NukeRadius.small))
                        }.accessibilityIdentifier("weekend.jump")
                            .gridCellColumns(wide ? 2 : 4)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            if read.view == .sales {
                if let prior {
                    Text("\(earlier.range(.sales)) · USD confirmed for \(priced(prior)).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Only linked bidder accounts count.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func periodButton(_ period: Story.Period, _ lens: Story.Lens) -> some View {
        Button {
            choose(period.key)
            jump += 1
        } label: {
            Text(period.range(lens)).font(.caption.weight(.semibold))
                .foregroundStyle(side == period.key ? Color.accentColor : Color.secondary)
                .frame(minWidth: NukeSize.minTap, minHeight: NukeSize.minTap, alignment: .trailing)
                .multilineTextAlignment(.trailing)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(side == period.key ? .isSelected : [])
        .accessibilityHint("Show this period’s auctions")
        .accessibilityIdentifier("weekend.period." + period.key.rawValue)
    }

    private func priced(_ total: Story.Total?) -> String {
        guard let n = total?.priced, let sales = total?.sold else { return "—" }
        return "\(n.formatted()) of \(sales.formatted())" + (sales == 1 ? " sale" : " sales")
    }

    private func change(_ m: Story.Measure, _ c: Story.Changes?, comparable: Bool) -> String? {
        guard let c else { return nil }
        if m == .lots { return Story.movement(c.lots) }
        guard comparable else { return nil }
        switch m {
        case .bids: return Story.movement(c.bids)
        case .accounts: return Story.movement(c.people)
        case .reach: return Story.movement(c.activeShare, points: true)
        case .sold: return Story.movement(c.sold)
        case .volume: return Story.movement(c.volume)
        case .lots: return nil
        }
    }

    private func cell(_ read: Story, _ metric: Story.Measure, _ period: Story.Period) -> some View {
        let t = read.total(period.key, make: make)
        let value = t?.display(metric, hasWindow: read.hasPosts(period.key))
        let active = inspect == metric && side == period.key
        return Button {
            guard let t else { return }
            if active { choose(period.key) }
            else { choose(period.key, metric, subset: metric.subset(of: t)) }
        } label: {
            Text(value ?? "—").monospacedDigit().font(.subheadline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.78)
                .frame(minWidth: NukeSize.minTap, maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .trailing)
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(value == nil)
        .accessibilityLabel(metric.rawValue + " · " + period.range(read.view))
        .accessibilityValue(value ?? "Unavailable")
        .accessibilityHint("Show the evidence for this value")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("weekend.value.\(metric.rawValue).\(period.key.rawValue)")
    }

    private func evidence(_ read: Story) -> some View {
        DisclosureGroup("How Nuke counted") {
            VStack(alignment: .leading, spacing: NukeSpace.sm) {
                Text("Nuke records public \(read.source.name) vehicle auctions. The fraction of all auctions covered is unknown. These comparisons require a model year and a dated close. They exclude withdrawals, ambiguous listings, parts, memorabilia and ticket lots.")
                if read.view == .bids {
                    Text("Open lots include everything on Nuke’s board. Bids per vehicle uses auctions already tracked on Friday, closing Monday–Thursday. Every eligible vehicle counts, even with no recorded bids.")
                    Text("Nuke counts distinct bids by posting time. A log can include earlier bids. Linked accounts count once across vehicles. One account may represent several people.")
                    ForEach([Story.Side.current, against], id: \.self) { key in
                        if let row = read.total(key, make: make), let p = read.periods.first(where: { $0.key == key }) {
                            let late = row.late ?? 0
                            let noun = late == 1 ? "bid" : "bids"
                            Text("\(p.range(.bids)) · Bid logs for \(row.logged ?? 0) of \(row.lots) vehicles. \(late) \(noun) reached Nuke after the cutoff.")
                            if (row.unidentified ?? 0) > 0 {
                                Text("Some posts have no linked account.")
                            }
                        }
                    }
                } else {
                    Text("The share sold uses sales and confirmed reserve misses. Unknown results stay out of both counts. Later deals can count as sold. Percentage point changes use the unrounded shares.")
                    Text("A timed close uses Pacific time. Nuke keeps date-only records on their reported day. Sales totals include winning bids in confirmed USD. They exclude fees, standing bids and other currencies.")
                }
                Text("Nuke records read \(Story.stamp(read.asOf, "MMM d, yyyy h:mm a")) Pacific.")
            }.font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, NukeSpace.sm)
        }
        .font(.subheadline).frame(minHeight: NukeSize.minTap)
    }

    @ViewBuilder private func filters(_ total: Story.Total, _ hasWindow: Bool) -> some View {
        let options = total.filters(hasWindow: hasWindow)
        if !options.isEmpty {
            Menu {
                ForEach([Story.Filter?.none] + options.map(Optional.some), id: \.self) { choice in
                    let count = choice.map(total.count) ?? total.lots
                    Button((choice?.title ?? "All") + " · " + count.formatted()) {
                        choose(side, subset: choice)
                    }.accessibilityIdentifier("weekend.filter." + (choice?.rawValue ?? "all"))
                }
            } label: {
                HStack(spacing: NukeSpace.xs) {
                    Text((filter?.title ?? "All") + " · " + (filter.map(total.count) ?? total.lots).formatted())
                    Image(systemName: "chevron.down").font(.caption2)
                }.font(.subheadline).frame(minHeight: NukeSize.minTap)
            }.accessibilityIdentifier("weekend.filters")
        }
    }

    @ViewBuilder private func storyBody(_ read: Story) -> some View {
        if let period = read.periods.first(where: { $0.key == side }) {
            let rows = read.lots.filter { $0.key == side && (make == nil || $0.make == make) }
            let shown = hour < 48
                ? rows.filter { !$0.timedBids(through: hour, cut: period.cut).isEmpty }
                : filter.map { rows.filter($0.includes) } ?? rows
            leadChart(read)
            if read.view == .bids && read.comparisonGap(make: make, against: against) == nil {
                Text("Vehicles closing Monday–Thursday").font(.caption).foregroundStyle(.secondary)
            }
            controls
            if hour == 48 {
                DisclosureGroup(isExpanded: $comparingCounts) {
                    comparison(read)
                } label: {
                    Text(countSummary(read)).monospacedDigit().foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
                }.font(.subheadline.weight(.medium))
            }
            if read.view == .bids && make == nil && read.board.contains(where: { $0.lots != nil }) {
                Divider()
                DisclosureGroup {
                    WeekendBoard(board: read.board, house: read.source, compact: true)
                } label: {
                    HStack {
                        Text("Open lots · 2 weeks")
                        Spacer()
                        if let a = read.board.first?.lots, let b = read.board.last?.lots, type < .xxLarge {
                            Text(a.formatted() + " → " + b.formatted()).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Text(Story.boardChange(read.board) ?? "—").bold().monospacedDigit()
                    }.foregroundStyle(Color.primary).frame(minHeight: NukeSize.minTap)
                }
                .font(.subheadline)
                .accessibilityIdentifier("weekend.board")
            }
            Divider()
            evidence(read)
            Divider()
            let heading = (read.view == .bids ? "Bidding · " : "Closings · ") + period.range(read.view)
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(heading).font(.headline).fixedSize()
                    Spacer()
                    if let total = read.total(side, make: make), hour == 48 {
                        filters(total, read.hasPosts(side)).fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: NukeSpace.xs) {
                    Text(heading).font(.headline)
                    if let total = read.total(side, make: make), hour == 48 {
                        filters(total, read.hasPosts(side))
                    }
                }
            }.id("weekend.auctions")
            if hour < 48, let point = read.total(side, make: make)?.hours?[hour] {
                Text(point.bids.formatted() + (point.bids == 1 ? " bid through " : " bids through ")
                     + Story.stamp(period.cut - Double(48-hour)*3600) + " Pacific")
                    .font(.subheadline)
                Button("All 48 hours") { hour = 48 }
                    .frame(minHeight: NukeSize.minTap)
            }
            if shown.isEmpty {
                Text(hour < 48 ? "No recorded bids by this hour." : "No eligible auctions for this selection.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(shown.prefix(limit)) { lot in
                Divider()
                auction(lot, period)
                if selected == lot.id { details(lot, period) }
            }
            if limit < shown.count {
                Button("More auctions · \(limit) of \(shown.count)") { limit += 32 }
                    .frame(maxWidth: .infinity, minHeight: NukeSize.minTap)
            }
        }
    }

    private func auction(_ lot: Story.Lot, _ period: Story.Period) -> some View {
        let hasWindow = read?.hasPosts(lot.key) == true
        let ticks = lot.timedBids(through: hour, cut: period.cut)
        let short = ticks.count.formatted() + (ticks.count == 1 ? " bid" : " bids") + " in \(hour)h"
        let reading = hasWindow ? (hour < 48 ? short : lot.reading) : "No timed data this weekend"
        return Button {
            selected = selected == lot.id ? nil : lot.id
        } label: {
            VStack(alignment: .leading, spacing: NukeSpace.xs) {
                NukeVehicleCard(size: .row, photoURL: NukeImage.thumb(lot.image, width: 240),
                                name: lot.name, year: lot.year, make: lot.make, model: lot.model,
                                detail: reading, vehicleId: lot.vehicle.uuidString, showsChevron: true)
                if hasWindow && !ticks.isEmpty { WeekendBidLine(ticks: ticks, cutoff: period.cut) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(lot.name + ", " + reading)
        .accessibilityHint("Inspect this auction")
        .accessibilityIdentifier("weekend.lot." + lot.slug)
    }

    private func details(_ lot: Story.Lot, _ period: Story.Period) -> some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            Text("\(request.p_source.name) · \(lot.closingLabel)").foregroundStyle(.secondary)
            if lot.ticks != nil {
                let ticks = lot.timedBids(through: hour, cut: period.cut)
                if hour == 48 {
                    RootedValueView(label: "Bidder accounts", value: read?.hasPosts(lot.key) == true && lot.logged == true ? lot.people?.formatted() ?? "—" : "—", status: .recorded)
                }
                if let first = ticks.first, let last = ticks.last {
                    Text("First bid in window \(Story.stamp(first))." + (ticks.count > 1 ? " Last bid \(Story.stamp(last))." : ""))
                } else {
                    if let prior = lot.before { Text("Earlier bid · " + Story.stamp(prior)) }
                    if let after = lot.after {
                        Text("The next bid came \(Story.bidDelay(after - period.cut)) after the cutoff.")
                    }
                }
                if hour == 48, let late = lot.late, late > 0 { Text("Recorded after cutoff · \(late)") }
            } else {
                RootedValueView(label: "Reported outcome", value: lot.reading, status: .recorded)
            }
            NavigationLink(value: lot.vehicleRow) {
                Label("Open vehicle in Nuke", systemImage: "car").frame(minHeight: NukeSize.minTap)
            }
            .accessibilityIdentifier("weekend.vehicle")
            if let url = lot.source {
                Link(destination: url) {
                    Label("Original \(request.p_source.short) auction", systemImage: "arrow.up.right.square").frame(minHeight: NukeSize.minTap)
                }.accessibilityIdentifier("weekend.source")
            }
        }
        .font(.subheadline).padding(NukeSpace.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: NukeRadius.small))
    }
}

private struct WeekendBoard: View {
    let board: [MarketWeekend.Board]
    let house: MarketWeekend.House
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            if !compact { HStack {
                Text("Open lots on Nuke’s \(house.short) board").font(.subheadline.weight(.semibold))
                Spacer()
                Text(MarketWeekend.boardChange(board) ?? "—").font(.title2.bold().monospacedDigit())
            } }
            let peak = max(1, board.compactMap(\.lots).max() ?? 1)
            Grid(horizontalSpacing: NukeSpace.sm, verticalSpacing: NukeSpace.sm) {
                ForEach(board, id: \.day) { point in
                    GridRow {
                        Text(MarketWeekend.day(point.day)).gridCellAnchor(.leading)
                        GeometryReader { box in
                            if let n = point.lots {
                                Rectangle().fill(point.day == board.last?.day ? Color.accentColor : Color.secondary)
                                    .frame(width: box.size.width * CGFloat(n) / CGFloat(peak))
                            }
                        }.frame(height: NukeSpace.sm)
                        Text(point.lots?.formatted() ?? "—").monospacedDigit().gridCellAnchor(.trailing)
                    }
                    .font(.caption).accessibilityElement(children: .combine)
                }
            }
            Text("Sunday at 10:15 AM Pacific · all tracked lots").font(.caption).foregroundStyle(.secondary)
            if board.contains(where: { $0.lots == nil }) {
                Text("A dash means Nuke has no unique snapshot at that time.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct WeekendBidLine: View {
    let ticks: [TimeInterval]
    let cutoff: TimeInterval
    var body: some View {
        Canvas { context, size in
            let axis = CGRect(x: 0, y: size.height / 2, width: size.width, height: 1)
            context.fill(Path(axis), with: .color(.secondary.opacity(0.35)))
            for tick in ticks {
                let fraction = 1 - (cutoff - tick) / 172800
                let x = max(0, min(size.width - 2, size.width * fraction))
                context.fill(Path(CGRect(x: x, y: 0, width: 2, height: size.height)), with: .color(.accentColor))
            }
        }
        .frame(height: NukeSpace.lg)
        .accessibilityHidden(true)
    }
}
