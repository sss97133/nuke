// MarketSoldView.swift — what the market bought in the stretch of time you pick, down to the cars themselves.
//
// One choice drives the page. A period, a bar of it, or a box of the map: each one changes the total, the bars, the map
// and the cars together, because all four are drawn from one answer (MarketSlice.swift).
import SwiftUI

struct MarketSoldView: View {
    let sales: MarketSales
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var place = ScrollPosition(edge: .top)
    @State private var geo = ""
    static let kind = ProcessInfo.processInfo.environment["NUKE_SOLD_PROBE"] ?? "a"

    private var path: [MarketStep] { sales.choice.path }

    private static func title(_ path: [MarketStep]) -> String {
        guard let make = path.first, let last = path.last else { return "Sold" }
        return path.count == 1 ? make.name : make.name + " " + last.name
    }

    var body: some View {
        page.modifier(SoldHold(kind: Self.kind, choice: sales.choice, place: $place, geo: $geo) { periods })
        .overlay(alignment: .bottomLeading) { Text(geo).font(.caption2).accessibilityIdentifier("probe.geo").allowsHitTesting(false) }
        .refreshable { await sales.refresh() }
        .task(id: sales.choice) {
            await sales.follow { change in withAnimation(still || Self.kind == "g" ? nil : ExploreGlassMotion.curve) { change() } }
        }
        .task(id: sales.wanted) {
            // A finger on the bars passes many of them: read the cars where it stops.
            if sales.listed != nil { try? await Task.sleep(for: .milliseconds(200)) }
            if !Task.isCancelled { await sales.list() }
        }
        .navigationTitle(Self.title(path))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(!path.isEmpty)
        .toolbar {
            if !path.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button { sales.up() } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Back to \(path.count == 1 ? "every make" : Self.title(path.dropLast()))")
                        .accessibilityIdentifier("sold.up")
                }
            }
            if path.count == 1 {
                ToolbarItem(placement: .principal) {
                    MakeIdentityView(make: path[0].key, height: 18, maxWidth: 170).markGroundFollowsScheme()
                        .font(.headline).accessibilityAddTraits(.isHeader)
                }
            }
        }
        .gesture(MarketEdgeBack(on: !path.isEmpty) { sales.up() })
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.md) {
                if let failure = sales.failure, sales.shown != nil {
                    Text(failure + " This is still the last answer.").font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("sold.failure")
                }
                if let slice = sales.shown {
                    VStack(alignment: .leading, spacing: NukeSpace.md) {
                        headline(slice)
                        MarketBars(slice: slice, picked: sales.bar) { sales.pick($0) }
                        map(slice)
                    }
                    .opacity(sales.waiting ? 0.35 : 1)
                    cars
                } else if let failure = sales.failure {
                    ContentUnavailableView {
                        Label("Sales unavailable", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("Try again") { Task { await sales.refresh() } }.buttonStyle(NukePrimaryButtonStyle())
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 420)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, NukeSpace.xl)
            .frame(maxWidth: 800)
            .frame(maxWidth: .infinity)
        }
    }

    private var periods: some View {
        Picker("Period", selection: Binding(get: { sales.choice.range }, set: { sales.choose($0) })) {
            ForEach(MarketRange.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.bottom, NukeSpace.xs)
        .frame(maxWidth: 800)
        .accessibilityIdentifier("sold.periods")
    }

    // MARK: The total

    private func headline(_ slice: MarketSlice) -> some View {
        let sum = slice.sum(sales.bar)
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                Text(sum.cars > 0 ? LedgerMap.money(sum.dollars) : "No sales")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text([sum.cars > 0 ? Self.cars(sum.cars) : nil, slice.dates(sales.bar)].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("sold.total")
            Spacer(minLength: NukeSpace.sm)
            if sales.bar != nil {
                Button(Self.whole(slice.range)) { withAnimation(still ? nil : ExploreGlassMotion.curve) { sales.pick(nil) } }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .accessibilityIdentifier("sold.whole")
            }
        }
    }

    static func cars(_ n: Int) -> String { n == 1 ? "1 car" : n.formatted() + " cars" }

    static func whole(_ range: MarketRange) -> String {
        switch range {
        case .w1: "Whole week"
        case .m1: "All 30 days"
        case .m3: "All 3 months"
        case .y1: "Whole year"
        case .y5: "All 5 years"
        case .all: "All years"
        }
    }

    // MARK: The map

    @ViewBuilder private func map(_ slice: MarketSlice) -> some View {
        let tiles = MarketTiles(slice, bar: sales.bar)
        // One box says nothing the total above it doesn't.
        if tiles.nodes.count > 1 {
            GlassTreemapView(nodes: tiles.nodes, scope: tiles.scope, root: slice.path.isEmpty, titled: false, countNoun: "cars", valueTitle: "Sold",
                             onOpen: { tile, _ in if let path = tiles.path(to: tile) { sales.choose(path: path) } },
                             onZoomOut: { sales.up() })
                .aspectRatio(1.05, contentMode: .fit)
                .frame(maxHeight: 620)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("sold.map")
        }
    }

    // MARK: The cars

    @ViewBuilder private var cars: some View {
        if let failure = sales.carsFailure {
            HStack {
                Text(failure).foregroundStyle(.secondary)
                Spacer(minLength: NukeSpace.sm)
                Button("Try again") { Task { await sales.list() } }.frame(minHeight: 44)
            }
            .font(.subheadline)
        } else if let listed = sales.listed, listed.cars > 0 {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let middle = sales.middle, listed.cars > 3 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Middle price \(Self.price(middle[1]))").font(.title3.bold())
                        Text("Half sold between \(Self.price(middle[0])) and \(Self.price(middle[2])).")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .monospacedDigit()
                    .padding(.vertical, NukeSpace.sm)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("sold.middle")
                }
                ForEach(sales.cars) { car in
                    NavigationLink(value: car.link) { MarketSoldRow(car: car) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("sold.car." + car.id.uuidString.lowercased())
                    Divider()
                }
                if sales.hasMore {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 60)
                        .task(id: sales.next) { await sales.more() }
                }
            }
            // The cars of the last choice, until this one's are here.
            .opacity(sales.waiting || sales.listed != sales.wanted ? 0.35 : 1)
        } else if sales.listed == nil {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    static func price(_ dollars: Double) -> String { "$" + Int(dollars.rounded()).formatted() }
}

/// The boxes of a cut as the treemap's cells, and the way back from a cell to the step it stands for.
struct MarketTiles {
    let scope: TreemapDatum
    let nodes: [TreemapDatum]
    private let path: [MarketStep]
    private var steps: [String: [MarketStep]] = [:]

    init(_ slice: MarketSlice, bar: Int?) {
        path = slice.path
        let place = slice.path.map(\.key).joined(separator: "/"), sum = slice.sum(bar)
        // The scope's id is the whole choice: a remainder opened under another one closes.
        scope = TreemapDatum(id: "\(slice.range.rawValue)|\(bar.map(String.init) ?? "")|\(place)",
                             label: slice.path.count > 1 ? slice.path.map(\.name).joined(separator: " ") : slice.path.first?.name ?? "all sales",
                             value: sum.dollars, count: sum.cars,
                             // A family keeps its make's colour.
                             tint: slice.path.first.map { TreemapLayout.hue(for: $0.key) })
        var steps: [String: [MarketStep]] = [:]
        func tile(_ box: MarketSlice.Box, under above: [MarketStep], in id: String) -> TreemapDatum {
            let own = id + "/" + (box.key ?? "*")
            var node = TreemapDatum(id: own, label: box.name ?? box.key ?? "", value: box.sum.dollars, count: box.sum.cars)
            if let key = box.key, key != "more" {
                // "other": the make is known and no family is recorded. An empty key: the family is known and no model is.
                let unsorted = key == "other" || key.isEmpty
                let step = MarketStep(key: key, name: unsorted ? "Other" : node.label)
                steps[own] = above + [step]
                if unsorted { node.kind = .unitemized; node.label = "Other" }
                if above.isEmpty { node.wordmark = key }
                node.children = box.parts.map { tile($0, under: above + [step], in: own) }
            } else {
                node.kind = .unitemized
                node.opens = false
                node.label = box.key == nil && above.isEmpty ? "Other makes" : "Smaller ones"
            }
            return node
        }
        nodes = slice.boxes(bar).map { tile($0, under: slice.path, in: place) }
        self.steps = steps
    }

    func path(to tile: TreemapDatum) -> [MarketStep]? { steps[tile.id] }
}

/// One bar for each day, week, month or year; as tall as the dollars it sold. Touch one, or slide along them.
private struct MarketBars: View {
    let slice: MarketSlice
    let picked: Int?
    let pick: (Int?) -> Void
    private static let height: CGFloat = 88

    var body: some View {
        let most = max(1, slice.bars.map(\.sum.dollars).max() ?? 1), count = slice.bars.count
        VStack(spacing: 3) {
            GeometryReader { geo in
                let step = geo.size.width / CGFloat(count)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(slice.bars.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: min(4, step / 5))
                            .fill(Color.accentColor.opacity(picked == nil || picked == i ? 1 : 0.3))
                            .frame(width: max(1.5, step * 0.74), height: max(slice.bars[i].sum.cars > 0 ? 2 : 0, Self.height * slice.bars[i].sum.dollars / most))
                            .frame(width: step, height: Self.height, alignment: .bottom)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { spot in
                    let next = Self.index(spot.x, step, count)
                    pick(picked == next ? nil : next)
                }
                .gesture(MarketScrub { x in pick(Self.index(x, step, count)) })
            }
            .frame(height: Self.height)
            labels
        }
        .id(slice.range)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("sold.bars")
        .accessibilityLabel("Dollars sold by \(slice.unit.rawValue)")
        .accessibilityValue(picked.map { "\(slice.dates($0)), \(MarketSoldView.cars(slice.bars[$0].sum.cars)), \(LedgerMap.money(slice.bars[$0].sum.dollars))" } ?? "All")
        .accessibilityAdjustableAction { direction in
            let next = (picked ?? (direction == .increment ? -1 : count)) + (direction == .increment ? 1 : -1)
            if slice.bars.indices.contains(next) { pick(next) }
        }
    }

    private static func index(_ x: CGFloat, _ step: CGFloat, _ count: Int) -> Int { min(max(Int(x / step), 0), count - 1) }

    @ViewBuilder private var labels: some View {
        Group {
            if slice.range == .w1 {
                HStack(spacing: 0) {
                    ForEach(slice.bars.indices, id: \.self) { i in
                        Text(slice.bars[i].first.formatted(MarketSlice.style.weekday(.abbreviated))).frame(maxWidth: .infinity)
                            .foregroundStyle(picked == i ? .primary : .secondary)
                    }
                }
            } else if let first = slice.bars.first?.first, let last = slice.bars.last?.last {
                HStack {
                    Text(first.formatted(style))
                    Spacer()
                    Text(last.formatted(style))
                }
            }
        }
        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
    }

    private var style: Date.FormatStyle {
        switch slice.unit {
        case .day, .week: slice.range == .y1 ? MarketSlice.style.month(.abbreviated).day().year() : MarketSlice.style.month(.abbreviated).day()
        case .month: MarketSlice.style.month(.abbreviated).year()
        case .year: MarketSlice.style.year()
        }
    }
}

/// A sold car on a line of its own: what it is, where and when, and its price.
private struct MarketSoldRow: View {
    let car: MarketSold.Car

    var body: some View {
        HStack(spacing: NukeSpace.md) {
            Color(uiColor: .secondarySystemFill)
                .frame(width: 96, height: 64)
                .overlay {
                    CachedAsyncImage(url: NukeImage.thumb(car.image, width: 300), maxPixel: 320) { photo in
                        photo.resizable().scaledToFill()
                    } placeholder: {
                        if car.image == nil, let make = car.make { MakeIdentityView(make: make, year: car.year, height: 16, maxWidth: 80).markGroundFollowsScheme() }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(car.name).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(car.receipt()).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: NukeSpace.sm)
            Text(MarketSoldView.price(car.usd)).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).layoutPriority(1)
        }
        .padding(.vertical, NukeSpace.sm)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Below every make the page keeps its own way back, so a swipe from the edge goes up one box too.
private struct MarketEdgeBack: UIGestureRecognizerRepresentable {
    /// At every make the swipe is the system's, back to the Market page.
    let on: Bool
    let back: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let pan = UIScreenEdgePanGestureRecognizer()
        pan.edges = .left
        pan.isEnabled = on
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) { pan.isEnabled = on }

    func handleUIGestureRecognizerAction(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) {
        if pan.state == .ended, pan.translation(in: pan.view).x > 60 || pan.velocity(in: pan.view).x > 400 { back() }
    }
}


/// The probe: ways of holding the page still, told apart by a letter.
private struct SoldHold<Bar: View>: ViewModifier {
    let kind: String
    let choice: MarketSales.Choice
    @Binding var place: ScrollPosition
    @Binding var geo: String
    @ViewBuilder let bar: Bar

    private struct Read: Equatable { var y, inset, height, box: CGFloat }

    @ViewBuilder private func held(_ content: Content) -> some View {
        switch kind {
        case "b": content.safeAreaBar(edge: .top) { bar }
        case "c": content.id(choice).safeAreaBar(edge: .top) { bar }
        case "d": content.scrollPosition($place).onChange(of: choice) { place.scrollTo(edge: .top) }.safeAreaBar(edge: .top) { bar }
        case "e": content.safeAreaInset(edge: .top) { bar.background(.background) }
        case "f": content.safeAreaBar(edge: .top, spacing: 0) { bar }
        case "h": content.scrollPosition($place).onChange(of: choice) { place.scrollTo(y: 0) }.safeAreaBar(edge: .top, spacing: 0) { bar }
        default: content.scrollPosition($place).defaultScrollAnchor(.top, for: .sizeChanges)
                .onChange(of: choice) { place.scrollTo(edge: .top) }.safeAreaBar(edge: .top) { bar }
        }
    }

    func body(content: Content) -> some View {
        held(content)
            .onScrollGeometryChange(for: Read.self) { g in
                Read(y: g.contentOffset.y, inset: g.contentInsets.top, height: g.contentSize.height, box: g.containerSize.height)
            } action: { _, now in
                geo = String(format: "y %.1f inset %.1f height %.0f box %.0f", now.y, now.inset, now.height, now.box)
            }
    }
}
