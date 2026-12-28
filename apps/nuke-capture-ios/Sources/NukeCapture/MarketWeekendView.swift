import SwiftUI

/// The entry does not wait on the live board or request the history on every board refresh.
struct MarketWeekendLink: View {
    var showsChevron = false

    var body: some View {
        NavigationLink(value: MarketWeekend.Request()) {
            HStack(spacing: NukeSpace.md) {
                Image(systemName: "chart.bar.xaxis").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: NukeSpace.xs) {
                    Text("Did the holiday bidders leave?").font(.headline)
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
    @State private var failed = false
    @State private var retry = 0
    @State private var make: String?
    private var against: Story.Side { request.against }
    @State private var side = Story.Side.current
    @State private var selected: UUID?
    @State private var filter: Story.Filter?
    @State private var limit = 16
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
            LazyVStack(alignment: .leading, spacing: NukeSpace.lg) {
                controls.id("weekend.controls")
                if let read, read.matches(request) {
                    scope(read)
                    storyBody(read)
                } else if failed {
                    previewBoard
                    ContentUnavailableView {
                        Label("Comparison unavailable", systemImage: "chart.bar")
                    } description: {
                        Text("The weekend records didn’t load.")
                    } actions: {
                        Button("Try again") { retry += 1 }.buttonStyle(NukePrimaryButtonStyle())
                    }
                } else {
                    previewBoard
                    ProgressView("Reading the two weeks…")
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
                Menu {
                    Picker("Auction house", selection: $request.p_source) {
                        ForEach(Story.House.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                } label: {
                    HStack(spacing: NukeSpace.xs) {
                        Text(request.p_source.name).font(.headline)
                        Image(systemName: "chevron.down").font(.caption2)
                    }.frame(minHeight: NukeSize.minTap)
                }.accessibilityIdentifier("weekend.house")
            }
            ToolbarItem(placement: .topBarTrailing) {
                if let url = Story.link(request, make: make, side: side, event: selected, filter: filter) {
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
            failed = false
            // A quick round trip between Bidding and Sales needs no second full read.
            if let cached = previous, cached.matches(query), ServerClock.now().timeIntervalSince1970 - cached.asOf < 120 {
                previous = read
                read = cached
                return
            }
            do {
                let fresh = try await Story.fetch(query)
                guard !Task.isCancelled, query == request else { return }
                previous = read
                read = fresh
            } catch {
                if !Task.isCancelled && query == request { failed = true }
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
        if let selected, let lot = read.lots.first(where: { $0.id == selected && $0.key == side }),
           let period = read.periods.first(where: { $0.key == side }) {
            let note = read.hasPosts(side) ? lot.reading : "No timed data this weekend"
            return Text(lot.name + " · " + period.label(read.view) + " · " + note)
        }
        let title = read.headline(make: make, against: against)
        let context = make.map { title.hasPrefix($0 + " ") ? "" : $0 + " · " } ?? ""
        return Text(context + title + (read.summary(make: make, against: against).map { " " + $0 } ?? ""))
    }

    @ViewBuilder private var previewBoard: some View {
        if let preview, preview.sunday == request.p_sunday && preview.source == request.p_source && request.p_view == .bids && make == nil {
            WeekendBoard(board: preview.board, house: preview.source)
        }
    }

    private func reset() { choose(.current) }

    private func choose(_ period: Story.Side, _ metric: Story.Measure? = nil, subset: Story.Filter? = nil) {
        side = period
        inspect = metric
        filter = subset
        selected = nil
        limit = 16
    }

    private var controls: some View {
        VStack(spacing: NukeSpace.sm) {
            HStack {
                step(-1)
                Spacer()
                Menu {
                    Button("Christmas 2026") { request.p_sunday = Story.christmas }
                    Button("Latest weekend") { request.p_sunday = Story.latestSunday(ServerClock.now()) }
                } label: {
                    Label(Story.day(request.p_sunday, "MMM d, yyyy"), systemImage: "calendar")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: NukeSize.minTap)
                }
                Spacer()
                step(1)
            }
            Picker("Compare", selection: $request.p_view) {
                ForEach(Story.Lens.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            if request.p_view == .sales {
                Picker("Compare sales with", selection: $request.reference) {
                    Text("Prior week").tag(Story.Side.prior)
                    Text("Year earlier").tag(Story.Side.year)
                }.pickerStyle(.segmented)
            }
        }
    }

    private func step(_ count: Int) -> some View {
        let next = Story.shift(request.p_sunday, weeks: count)
        return Button {
            if let next { request.p_sunday = next }
        } label: {
            Image(systemName: count < 0 ? "chevron.left" : "chevron.right")
                .frame(width: NukeSize.minTap, height: NukeSize.minTap)
        }
        .disabled((next ?? "") < "2000-01-01" || (next ?? "") > Story.latestSunday(ServerClock.now()))
        .accessibilityLabel(count < 0 ? "Previous weekend" : "Next weekend")
    }

    private func scope(_ read: Story) -> some View {
        let makes = read.makes
        let featured = ["Ferrari", "Porsche"].filter(makes.contains)
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: NukeSpace.xs))
            : AnyLayout(FlowLayout(spacing: NukeSpace.sm))
        return layout {
            makeChoice(nil)
            ForEach(featured, id: \.self) { brand in
                makeChoice(brand)
            }
            Menu {
                Picker("Make", selection: $make) {
                    Text("All makes").tag(String?.none)
                    ForEach(makes, id: \.self) { Text($0).tag(Optional($0)) }
                }
            } label: {
                Label(make.flatMap { featured.contains($0) ? nil : $0 } ?? "More", systemImage: "chevron.down")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: NukeSize.minTap)
            }
        }
    }

    private func makeChoice(_ choice: String?) -> some View {
        Button {
            make = choice
        } label: {
            Text(choice ?? "All makes")
                .font(.subheadline.weight(choice == make ? .bold : .regular))
                .frame(minHeight: NukeSize.minTap)
                .padding(.horizontal, NukeSpace.sm)
                .background(make == choice ? Color(.secondarySystemFill) : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(choice == make ? .isSelected : [])
        .accessibilityIdentifier("weekend.make." + (choice ?? "all"))
    }

    private func leadChart(_ read: Story) -> some View {
        let sales = read.view == .sales
        let first = read.total(against, make: make)
        let second = read.total(.current, make: make)
        let difference = sales ? first?.changes?.sellThrough : first?.changes?.perLot
        let scale = sales ? 100 : max(first?.perLot ?? 0, second?.perLot ?? 0)
        return VStack(alignment: .leading, spacing: NukeSpace.xs) {
            HStack {
                Text(sales ? "Share sold" : "Bids per vehicle")
                Spacer()
                Text(Story.movement(difference, points: sales) ?? "—").monospacedDigit()
            }.font(.subheadline.bold())
            ForEach(read.periods.filter { $0.key == against || $0.key == .current }, id: \.key) { p in
                let t = read.total(p.key, make: make)
                let bids = read.hasPosts(p.key) && (t?.logged ?? 0) > 0 ? t?.perLot : nil
                let n = sales ? t?.sellThrough : bids
                Button { choose(p.key) } label: {
                    // Keep the scale identical when one date also carries a year.
                    VStack(spacing: NukeSpace.xs) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(p.label(read.view)).underline(side == p.key)
                            Spacer()
                            Text(n.map { $0.formatted(.number.precision(.fractionLength(sales ? 1 : 2))) + (sales ? "%" : "") } ?? "—")
                                .monospacedDigit().fixedSize()
                        }
                        GeometryReader { box in
                            if let n, scale > 0 {
                                Rectangle().fill(p.key == .current ? Color.accentColor : Color.secondary)
                                    .frame(width: box.size.width * min(1,n/scale))
                            }
                        }.frame(height: NukeSpace.sm).background(Color(.quaternarySystemFill))
                    }
                    .font(.subheadline).frame(minHeight: NukeSize.minTap).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(p.key == side ? .isSelected : [])
                .accessibilityHint("Show this period’s auctions")
                .accessibilityIdentifier("weekend.chart." + p.key.rawValue)
            }
            Text(sales ? read.saleBasis(make: make) + " Choose a date to see its auctions." :
                "48 hours per weekend · Monday–Thursday closings. Choose a date to see its auctions.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func comparison(_ read: Story) -> some View {
        let left = read.total(against, make: make)
        let right = read.total(.current, make: make)
        if let prior = read.periods.first(where: { $0.key == against }),
           let current = read.periods.first(where: { $0.key == .current }) {
            VStack(alignment: .leading, spacing: NukeSpace.md) {
                if read.view == .bids {
                    Text(make == nil ? "48 hours ending Sunday at 10:15 AM Pacific. Vehicles due to close Monday through Thursday." :
                            "Both windows end Sunday at 10:15 AM Pacific.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("By recorded closing date. Later deals can count as sold.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                HStack(spacing: NukeSpace.lg) {
                    periodButton(prior, read.view)
                    periodButton(current, read.view)
                }
                Text("Choose a value to see how it was counted and which auctions contributed.")
                    .font(.caption).foregroundStyle(.secondary)
                metric(.lots, left?.lots, right?.lots, left?.changes?.lots)
                if read.view == .bids {
                    let a = read.hasPosts(against) && (left?.logged ?? 0) > 0 ? left : nil
                    let b = read.hasPosts(.current) && (right?.logged ?? 0) > 0 ? right : nil
                    metric(.bids, a?.bids, b?.bids, a?.changes?.bids)
                    metric(.accounts, a?.people, b?.people, a?.changes?.people)
                    if make == nil { metric(.average, a?.perLot, b?.perLot, a?.changes?.perLot, precision: 2) }
                    metric(.reach, a?.activeShare, b?.activeShare, a?.changes?.activeShare, precision: 1, unit: "%")
                } else {
                    metric(.sold, left?.sold, right?.sold, left?.changes?.sold)
                    metric(.volume, left?.volume, right?.volume, left?.changes?.volume, unit: "$")
                    Text("USD amounts confirmed for \(priced(left)) and \(priced(right)) sales, respectively.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if left == nil || right == nil {
                    Text("A dash means no eligible records. Try another make or week.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func periodButton(_ period: Story.Period, _ lens: Story.Lens) -> some View {
        Button {
            choose(period.key)
        } label: {
            HStack {
                Text(period.label(lens)).font(.subheadline.weight(.semibold))
                if side == period.key { Image(systemName: "checkmark") }
            }
            .frame(maxWidth: .infinity, minHeight: NukeSize.minTap)
            .background(side == period.key ? Color(.secondarySystemFill) : .clear, in: RoundedRectangle(cornerRadius: NukeRadius.small))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(side == period.key ? .isSelected : [])
        .accessibilityHint("Show this period’s auctions")
        .accessibilityIdentifier("weekend.period." + period.key.rawValue)
    }

    private func priced(_ total: Story.Total?) -> String {
        guard let n = total?.priced, let sales = total?.sold else { return "—" }
        return "\(n) of \(sales)"
    }

    private func metric(_ measure: Story.Measure, _ a: Int?, _ b: Int?, _ movement: Double?) -> some View {
        metric(measure, a.map(Double.init), b.map(Double.init), movement, precision: 0)
    }

    private func metric(_ measure: Story.Measure, _ a: Double?, _ b: Double?, _ movement: Double?, precision: Int = 0, unit: String = "") -> some View {
        let maximum = max(a ?? 0, b ?? 0)
        let scale = unit == "%" ? 100 : maximum
        let delta = a == nil || b == nil ? nil : Story.movement(movement, points: unit == "%")
        return VStack(alignment: .leading, spacing: NukeSpace.xs) {
            HStack {
                Text(measure.rawValue).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let delta { Text(delta).font(.caption.bold().monospacedDigit()) }
            }
            let stack = measure == .volume && type >= .xxLarge
            let layout = stack ? AnyLayout(VStackLayout(alignment: .leading, spacing: NukeSpace.md)) :
                AnyLayout(HStackLayout(spacing: NukeSpace.lg))
            layout {
                ForEach([against, .current], id: \.self) { period in
                    let value = period == .current ? b : a
                    let active = inspect == measure && side == period
                    let dated = read?.periods.first(where: { $0.key == period })?.label(request.p_view) ?? ""
                    Button {
                        guard let group = read?.total(period, make: make) else { return }
                        if active { choose(period) }
                        else { choose(period, measure, subset: measure.subset(of: group)) }
                    } label: {
                        VStack(alignment: .leading, spacing: NukeSpace.xs) {
                            if stack { Text(dated).font(.caption).foregroundStyle(.secondary) }
                            bar(value, scale: scale, precision: precision, unit: unit, fill: period == .current ? .accentColor : .secondary)
                        }
                        .frame(minHeight: NukeSize.minTap)
                        .background(active ? Color(.secondarySystemFill) : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(value == nil)
                    .accessibilityHint("Show \(dated) auctions for \(measure.rawValue)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier("weekend.value.\(measure.rawValue).\(period.rawValue)")
                }
            }
            if inspect == measure, let group = read?.total(side, make: make),
               let period = read?.periods.first(where: { $0.key == side }) {
                VStack(alignment: .leading, spacing: NukeSpace.xs) {
                    Text(period.label(request.p_view) + " · " + measure.explain(group)).font(.subheadline)
                    Button { jump += 1 } label: {
                        Label("See auctions", systemImage: "arrow.down").frame(minHeight: NukeSize.minTap)
                    }
                    .accessibilityIdentifier("weekend.jump")
                }.padding(.horizontal, NukeSpace.sm).padding(.top, NukeSpace.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: NukeRadius.small))
            }
        }
    }

    private func bar(_ value: Double?, scale: Double, precision: Int, unit: String, fill: Color) -> some View {
        let label = value.map { unit == "$" ? Story.cash($0) : $0.formatted(.number.precision(.fractionLength(precision))) + unit }
        return VStack(alignment: .leading, spacing: NukeSpace.xs) {
            Text(label ?? "—").font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            GeometryReader { box in
                if let value, scale > 0 {
                    Rectangle().fill(fill).frame(width: box.size.width * min(1, value / scale))
                }
            }
            .frame(height: NukeSpace.sm).background(Color(.quaternarySystemFill))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func evidence(_ read: Story) -> some View {
        DisclosureGroup("How Nuke counted") {
            VStack(alignment: .leading, spacing: NukeSpace.sm) {
                Text("Public \(read.source.name) vehicles with a model year and a dated auction. Nuke excludes withdrawals, ambiguous listings and recognized parts, memorabilia and ticket lots. Coverage varies by week.")
                Text("Nuke uses Pacific time for timed closes. At midnight UTC, Nuke keeps the recorded date unless the listing confirms a closing time.")
                if read.view == .bids {
                    Text("The board counts all tracked lots, including non-vehicles. The bid comparison includes only vehicles already recorded when the 48 hours began, including those without a bid during that window.")
                    Text("Nuke counts distinct bid posts by posting time. An account bidding on multiple vehicles counts once. Only linked accounts count. An account may represent more than one person.")
                    if let left = read.total(against, make: make), let right = read.total(.current, make: make) {
                        Text("Nuke found bid history around the cutoff for \(left.logged ?? 0) of \(left.lots) and \(right.logged ?? 0) of \(right.lots) vehicles. A log can include bids outside the 48 hours.")
                        Text("\(left.late ?? 0) and \(right.late ?? 0) bids were recorded after the cutoff. Their posting times put them in the comparison.")
                        if (left.unidentified ?? 0) + (right.unidentified ?? 0) > 0 {
                            Text("Some bid posts have no linked account. Account counts are lower bounds.")
                        }
                    }
                } else {
                    Text("Share sold compares sales with sales plus confirmed reserve misses. Incomplete results stay unknown. Dollar totals use winning bids recorded in USD. Foreign and unconfirmed currencies are omitted. No fees or standing bids are added.")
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
            if type.isAccessibilitySize {
                VStack(alignment: .leading) { choices(total, options) }
            } else {
                FlowLayout(spacing: NukeSpace.xs) { choices(total, options) }
            }
        }
    }

    private func choices(_ total: Story.Total, _ options: [Story.Filter]) -> some View {
        ForEach([Story.Filter?.none] + options.map(Optional.some), id: \.self) { choice in
            let count = choice.map(total.count) ?? total.lots
            Button { choose(side, subset: choice) } label: {
                Text((choice?.title ?? "All") + " · " + count.formatted())
                    .font(.subheadline.weight(choice == filter ? .bold : .regular))
                    .frame(minHeight: NukeSize.minTap)
                    .padding(.horizontal, NukeSpace.sm)
                    .background(filter == choice ? Color(.secondarySystemFill) : .clear, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(choice == filter ? .isSelected : [])
            .accessibilityIdentifier("weekend.filter." + (choice?.rawValue ?? "all"))
        }
    }

    @ViewBuilder private func storyBody(_ read: Story) -> some View {
        if let period = read.periods.first(where: { $0.key == side }) {
            let rows = read.lots.filter { $0.key == side && (make == nil || $0.make == make) }
            // A filtered list must still have a contributing row below its controls.
            let pair = !type.isAccessibilitySize && rows.count >= 3 && rows.prefix(2).allSatisfy { $0.image != nil } &&
                rows.prefix(3).allSatisfy { ($0.ticks?.count ?? 0) > 0 || $0.usd != nil }
            VStack(alignment: .leading, spacing: NukeSpace.sm) {
                if let make, !["Ferrari","Porsche"].contains(make) { MakeIdentityView(make: make, height: 22) }
                Text(read.headline(make: make, against: against))
                    .font(.title.bold()).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let summary = read.summary(make: make, against: against) {
                    Text(summary).font(.body).fixedSize(horizontal: false, vertical: true)
                }
            }
            if read.view == .bids && make == nil {
                WeekendBoard(board: read.board, house: read.source)
            } else {
                leadChart(read)
            }
            if pair {
                VStack(alignment: .leading, spacing: NukeSpace.sm) {
                    Text((read.view == .bids ? "Most bids" : "Highest confirmed USD sales") + " · " + period.label(read.view))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(alignment: .top, spacing: NukeSpace.md) {
                        ForEach(rows.prefix(2)) { lot in
                            auction(lot, period, tile: true)
                        }
                    }
                    if let group = read.total(side, make: make), let bids = group.bids, let top = group.pairBids {
                        Text("These two drew \(top.formatted()) of \(bids.formatted()) bids.")
                            .font(.subheadline)
                    }
                }
                if let lot = rows.prefix(2).first(where: { $0.id == selected }) { details(lot, period) }
                Divider()
            }
            comparison(read)
            if read.view == .bids, make == nil, read.hasPosts(.current), read.hasPosts(.prior) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Two weekends can’t establish a seasonal pattern. See how sales compared on the same dates last year.")
                        .font(.subheadline)
                    Button {
                        request.p_view = .sales
                        request.reference = .year
                    } label: {
                        HStack {
                            Text("Compare sales a year apart")
                            Image(systemName: "arrow.right")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: NukeSize.minTap)
                    }
                    .accessibilityIdentifier("weekend.annual")
                }
            }
            evidence(read)
            let shown = filter.map { rows.filter($0.includes) } ?? rows
            let skipPair = pair && shown.first?.id == rows.first?.id
            VStack(alignment: .leading, spacing: NukeSpace.xs) {
                Text("Auctions · " + period.label(read.view)).font(.headline)
                if let totals = read.total(side, make: make) {
                    if let active = totals.active {
                        if read.hasPosts(side), (totals.logged ?? 0) > 0 {
                            Text("\(active) of \(totals.lots) vehicles drew recorded bids. Each mark is one bid, from Friday to Sunday.")
                        } else {
                            Text("Nuke recorded no timed bids in this window. These are the eligible vehicles.")
                        }
                    } else if let sold = totals.sold, let misses = totals.unsold, let unknown = totals.unknown {
                        Text("\(sold) sold · \(misses) unsold · \(unknown) unknown")
                    }
                    Text((skipPair ? "The first two are pictured above. " : "") + "Tap a vehicle for its record.")
                        .foregroundStyle(.secondary)
                } else { Text("No eligible auctions for this selection.") }
            }.font(.footnote).id("weekend.auctions")
            if let totals = read.total(side, make: make) { filters(totals, read.hasPosts(side)) }
            ForEach(shown.prefix(limit).dropFirst(skipPair ? 2 : 0)) { lot in
                Divider()
                auction(lot, period, tile: false)
                if selected == lot.id { details(lot, period) }
            }
            if limit < shown.count {
                Button("More auctions · \(limit) of \(shown.count)") { limit += 32 }
                    .frame(maxWidth: .infinity, minHeight: NukeSize.minTap)
            }
        }
    }

    private func auction(_ lot: Story.Lot, _ period: Story.Period, tile: Bool) -> some View {
        let hasWindow = read?.hasPosts(lot.key) == true
        let reading = hasWindow ? lot.reading : "No timed data this weekend"
        return Button {
            if tile, let active = filter, !active.includes(lot) { filter = nil; inspect = nil }
            selected = selected == lot.id ? nil : lot.id
        } label: {
            VStack(alignment: .leading, spacing: NukeSpace.sm) {
                NukeVehicleCard(size: tile ? .tile : .row,
                                photoURL: NukeImage.thumb(lot.image, width: tile ? 600 : 240),
                                name: lot.name, year: lot.year, make: lot.make, model: lot.model,
                                detail: reading, vehicleId: lot.vehicle.uuidString, showsChevron: !tile)
                if hasWindow, let ticks = lot.ticks {
                    WeekendBidLine(ticks: ticks, cutoff: period.cut)
                }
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
            Text(lot.name).font(.headline)
            Text("\(request.p_source.name) · \(lot.closingLabel)").foregroundStyle(.secondary)
            if let ticks = lot.ticks {
                RootedValueView(label: "Bidder accounts", value: read?.hasPosts(lot.key) == true && lot.logged == true ? lot.people?.formatted() ?? "—" : "—", status: .recorded)
                if let first = ticks.first, let last = ticks.last {
                    Text("First bid in window \(Story.stamp(first))." + (ticks.count > 1 ? " Last bid \(Story.stamp(last))." : ""))
                } else {
                    if let prior = lot.before { Text("Earlier bid · " + Story.stamp(prior)) }
                    if let after = lot.after {
                        Text("The next bid came \(Story.bidDelay(after - period.cut)) after the cutoff.")
                    }
                }
                if let late = lot.late, late > 0 { Text("Recorded after cutoff · \(late)") }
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
    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            HStack {
                Text("Open lots on Nuke’s \(house.short) board").font(.subheadline.weight(.semibold))
                Spacer()
                Text(MarketWeekend.boardChange(board) ?? "—").font(.title2.bold().monospacedDigit())
            }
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
