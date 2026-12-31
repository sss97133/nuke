// MarketChart.swift — choose the measure or a venue. The activity above follows that venue.
import SwiftUI
import Charts

struct MarketChart: View {
    let series: MarketSeries
    let names: [String: String]
    @Binding var house: String?
    let explain: () -> Void
    @State private var counts = false
    @State private var cursor: Date?
    @State private var showingComparison = false
    @Environment(\.dynamicTypeSize) private var type

    private var line: MarketSeries.Line { house.flatMap { series.byHouse[$0] } ?? series.total }
    private var inspected: MarketSeries.Point? {
        guard let cursor else { return nil }
        return line.point(at: cursor)
    }

    var body: some View {
        let point = inspected ?? line.last
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if cursor != nil {
                    Button("Latest") { cursor = nil }
                        .foregroundStyle(Color.accentColor)
                        .accessibilityIdentifier("market.current")
                    if let house { Text(names[house] ?? LiveHouses.name(house)).lineLimit(1) }
                } else {
                    Button(action: explain) {
                        HStack(spacing: 4) {
                            Text(house.map { names[$0] ?? LiveHouses.name($0) } ?? (line.houses.count == 1 ? "1 auction house" : "\(line.houses.count) auction houses"))
                            Image(systemName: "info.circle")
                        }
                    }.accessibilityIdentifier("market.series.info")
                }
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    if cursor == nil && ServerClock.now().timeIntervalSince(point.time) > LiveBoard.staleAfter {
                        Image(systemName: "clock.badge.exclamationmark").accessibilityLabel("Delayed reading")
                    }
                    Text(point.time.formatted(.dateTime.month(.abbreviated).day().hour().minute())).monospacedDigit()
                }
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary).frame(minHeight: 36)

            if type >= .xxLarge {
                VStack(alignment: .leading) {
                    metric(lots: false, point: point)
                    metric(lots: true, point: point)
                }
                plot(line, point: point)
                comparison(point)
            } else {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 10) {
                        metric(lots: false, point: point, compact: true)
                        metric(lots: true, point: point, compact: true)
                    }
                    .frame(width: 120, alignment: .leading)
                    plot(line, point: point)
                }
                comparison(point)
            }
            GeometryReader { geo in
                let needed = CGFloat(max(1, series.ordered.count))
                let width = max(type.isAccessibilitySize ? 100 : 48, (geo.size.width + 4) / needed - 4)
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(series.ordered, id: \.self) { key in
                            houseButton(key, width: width, at: point.time)
                        }
                    }
                }.scrollIndicators(.hidden)
            }.frame(height: type.isAccessibilitySize ? 82 : 58)
        }
        .sheet(isPresented: $showingComparison) {
            MarketComparisonTable(series: series, names: names, point: point, counts: counts, house: $house)
        }
        .onChange(of: house) { _, _ in clearMissingSelection() }
        .onChange(of: series.total.last.time) { _, _ in clearMissingSelection() }
        .padding(.bottom, 4)
        .onChange(of: series.total.houses) { _, houses in
            if let key = house, !houses.contains(key) { house = nil }
        }
    }

    private func clearMissingSelection() {
        // Changing house must not silently move a pinned reading to another hour.
        if cursor != nil && inspected == nil { cursor = nil }
    }

    private func pin(_ time: Date) {
        if let nearest = line.nearest(to: time), nearest.time != cursor { cursor = nearest.time }
    }

    private func metric(lots: Bool, point: MarketSeries.Point, compact: Bool = false) -> some View {
        let change = line.change(inLots: lots, at: point)
        let active = counts == lots
        return Button {
            counts = lots
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if active, !compact { Image(systemName: "chart.xyaxis.line") }
                    Text(lots ? "Open lots" : "Open bids · USD")
                }
                .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.medium))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                Text(lots ? point.lots.formatted() : LiveBoardView.bidNumber(point.dollars, compact: true))
                    .monospacedDigit()
                    .font(.system(compact ? .title2 : .largeTitle, design: .rounded, weight: .bold))
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                if !lots, let note = line.comparison(at: point.time).bidGap {
                    Text(note).font(compact ? .caption2 : .caption).foregroundStyle(.secondary)
                } else if let change {
                    HStack(spacing: 4) {
                        Text(change.formatted(.percent.sign(strategy: .always()).precision(.fractionLength(1))))
                            .fontWeight(.semibold)
                        let matched = line.reference(at: point.time)?.time == point.time.addingTimeInterval(-MarketSeries.weekLength)
                        Text(matched ? "vs 7d" : "vs ~7d").foregroundStyle(.secondary)
                    }.font(compact ? .caption2 : .caption).monospacedDigit().foregroundStyle(.secondary)
                } else {
                    Text(line.reference(at: point.time) == nil ? "No weekly match" : "No weekly rate").font(compact ? .caption2 : .caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(lots ? "market.series.lots" : "market.series.bids")
    }

    private func houseButton(_ key: String, width: CGFloat, at time: Date) -> some View {
        let active = house == key
        let name = names[key] ?? LiveHouses.name(key)
        let point = series.byHouse[key]?.point(at: time)
        let amount = counts ? point?.lots.formatted() ?? "—" : LiveBoardView.bidNumber(point?.dollars, compact: true)
        return Button { house = active ? nil : key } label: {
            VStack(spacing: 3) {
                Group {
                    if let url = VehicleFirstScreen.sourceMarkURL(label: name) {
                        NukeSourceLogo(url: url, name: name, height: 24, maxWidth: width - 8)
                            .font(.caption2.weight(.semibold)).minimumScaleFactor(0.65)
                    } else { Text(name).font(.caption2.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.65) }
                }
                .frame(width: width, height: type.isAccessibilitySize ? 42 : 30)
                Text(amount)
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(active ? Color.accentColor : Color.primary)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Rectangle().fill(active ? Color.accentColor : Color.clear).frame(height: 2)
            }
            .frame(width: width)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(NukeDisplay.joined([amount, counts ? nil : point?.omission]) ?? amount)
        .accessibilityHint(active ? "Show all houses" : "Show just this house")
        .accessibilityIdentifier("market.house." + key)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func plot(_ line: MarketSeries.Line, point: MarketSeries.Point) -> some View {
        MarketTrace(line: line, counts: counts, type: type).equatable()
            // A tap or a horizontal drag pins one real reading. Vertical drags still scroll the page.
            .chartOverlay { proxy in
                GeometryReader { geo in
                    if let anchor = proxy.plotFrame {
                        let frame = geo[anchor]
                        if let x = proxy.position(forX: point.time), let y = proxy.position(forY: point.value(lots: counts)) {
                            if cursor != nil {
                                Path { path in
                                    path.move(to: CGPoint(x: frame.minX + x, y: frame.minY))
                                    path.addLine(to: CGPoint(x: frame.minX + x, y: frame.maxY))
                                }.stroke(Color.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                if let previous = line.reference(at: point.time),
                                   previous.time.addingTimeInterval(MarketSeries.weekLength) == point.time,
                                   let py = proxy.position(forY: previous.value(lots: counts)) {
                                    Circle().fill(Color.secondary).frame(width: 6, height: 6)
                                        .position(x: frame.minX + x, y: frame.minY + py)
                                }
                            }
                            Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                                .position(x: frame.minX + x, y: frame.minY + y)
                        }
                        Color.clear.contentShape(Rectangle())
                            .frame(width: frame.width, height: frame.height)
                            .onTapGesture { location in
                                if let date: Date = proxy.value(atX: location.x) { pin(date) }
                            }
                            .gesture(MarketScrub { x in
                                if let date: Date = proxy.value(atX: min(max(x, 0), frame.width)) { pin(date) }
                            })
                            .offset(x: frame.minX, y: frame.minY)
                    }
                }
            }
            .frame(height: type.isAccessibilitySize ? 175 : 118)
            .padding(.vertical, 4)
            // The area and line describe the same values. Expose one adjustable reading,
            // with both actual dates, instead of announcing each mark twice.
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("market.series.plot")
            .accessibilityLabel(counts ? "Open lots over seven days" : "High bids in US dollars over seven days")
            .accessibilityValue(spoken(point, prior: line.reference(at: point.time)))
            .accessibilityHint("Adjust to move between recorded times.")
            .accessibilityAdjustableAction { direction in
                guard let index = line.points.firstIndex(where: { $0.time == point.time }) else { return }
                let next = index + (direction == .increment ? 1 : -1)
                if line.points.indices.contains(next) { cursor = line.points[next].time }
            }
    }

    private func spoken(_ point: MarketSeries.Point, prior: MarketSeries.Point?) -> String {
        func reading(_ mark: MarketSeries.Point) -> String {
            let time = mark.time.formatted(date: .abbreviated, time: .shortened)
            let amount = counts ? mark.lots.formatted() : LiveBoardView.bidNumber(mark.dollars)
            return NukeDisplay.joined([time, amount, counts ? nil : mark.omission], separator: ", ") ?? amount
        }
        let comparison = prior.map { "Previous week, " + reading($0) } ?? "No weekly match"
        return reading(point) + ". " + comparison
    }

    private func comparison(_ point: MarketSeries.Point) -> some View {
        let prior = line.reference(at: point.time)
        let priorValue = counts ? prior?.lots.formatted() ?? "—" : LiveBoardView.bidNumber(prior?.dollars, compact: true)
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 10))
        return Button { showingComparison = true } label: {
            layout {
                HStack(spacing: 5) {
                    Capsule().fill(Color.accentColor).frame(width: 17, height: 2)
                    Text("Past 7d")
                }
                HStack(spacing: 5) {
                    HStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { _ in
                            Capsule().fill(Color.secondary).frame(width: 4, height: 2)
                        }
                    }
                    Text("Prior 7d")
                    Text(priorValue).monospacedDigit().foregroundStyle(.primary)
                }
                if type < .xxLarge { Spacer(minLength: 0) }
                HStack(spacing: 3) {
                    Text("Compare")
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                }.foregroundStyle(Color.accentColor)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("market.series.compare")
        .accessibilityHint("Show the two readings for each auction house")
    }
}

/// Scrubbing changes only the cursor and readouts. Keep the two traces, area and axes
/// unchanged while the user moves through hundreds of readings.
private struct MarketTrace: View, Equatable {
    let line: MarketSeries.Line
    let counts: Bool
    let type: DynamicTypeSize

    private func value(_ p: MarketSeries.Point) -> Double { p.value(lots: counts) }

    var body: some View {
        let plotted = (line.points + line.earlier).map(value)
        let low = plotted.min() ?? 0
        let high = plotted.max() ?? 1
        let space = max(1, (high - low) * 0.1)
        let scale = max(0, low - space)...(high + space)
        return Chart {
            ForEach(line.earlier) { prior in
                LineMark(x: .value("Time", prior.time.addingTimeInterval(MarketSeries.weekLength)),
                         y: .value("Reading", value(prior)), series: .value("Interval", -prior.segment - 1))
                    .foregroundStyle(Color.secondary.opacity(0.82))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [4, 3]))
            }
            ForEach(line.points) { p in
                AreaMark(x: .value("Time", p.time), yStart: .value("Base", scale.lowerBound),
                         yEnd: .value("Reading", value(p)), series: .value("Interval", p.segment))
                    .foregroundStyle(LinearGradient(colors: [.accentColor.opacity(0.22), .accentColor.opacity(0.01)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", p.time), y: .value("Reading", value(p)), series: .value("Interval", p.segment))
                    .foregroundStyle(Color.accentColor).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
            if !counts {
                ForEach(line.points.filter(\.partial)) { p in
                    PointMark(x: .value("Time", p.time), y: .value("Reading", p.dollars))
                        .symbol(.diamond).symbolSize(28).foregroundStyle(Color.primary)
                }
                ForEach(line.earlier.filter(\.partial)) { p in
                    PointMark(x: .value("Time", p.time.addingTimeInterval(MarketSeries.weekLength)),
                              y: .value("Reading", p.dollars))
                        .symbol(.diamond).symbolSize(24).foregroundStyle(Color.secondary)
                }
            }
            ForEach(MarketSeries.Line.isolated(in: line.earlier)) { prior in
                PointMark(x: .value("Time", prior.time.addingTimeInterval(MarketSeries.weekLength)),
                          y: .value("Reading", value(prior)))
                    .foregroundStyle(Color.secondary).symbolSize(10)
            }
            ForEach(MarketSeries.Line.isolated(in: line.points)) { p in
                PointMark(x: .value("Time", p.time), y: .value("Reading", value(p)))
                    .foregroundStyle(Color.accentColor).symbolSize(12)
            }
        }
        .chartXScale(domain: line.last.time.addingTimeInterval(-MarketSeries.weekLength)...line.last.time)
        .chartYScale(domain: scale)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: type.isAccessibilitySize ? 3 : 2)) { tick in
                if let date = tick.as(Date.self) {
                    AxisValueLabel {
                        Text(date.formatted(.dateTime.weekday(.abbreviated))).fixedSize()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { axis in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.4, dash: [3, 3]))
                if let v = axis.as(Double.self) {
                    AxisValueLabel { Text(counts ? Int(v).formatted() : LiveBoardView.bidNumber(v, compact: true)).monospacedDigit() }
                }
            }
        }
    }
}

/// Decide the direction before recognizing the touch. Reacting to the horizontal part of
/// a SwiftUI drag after it has started can leave the enclosing vertical scroll view stuck.
struct MarketScrub: UIGestureRecognizerRepresentable {
    let move: (CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: nil)
            return abs(velocity.x) > abs(velocity.y)
        }

        /// A slide to the right along the days is a reading, not the way back: the stack's own swipe waits for this one.
        func gestureRecognizer(_ pan: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            var next: UIResponder? = pan.view
            while let responder = next, !(responder is UINavigationController) { next = responder.next }
            return other === (next as? UINavigationController)?.interactiveContentPopGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.state == .began || pan.state == .changed || pan.state == .ended {
            move(context.converter.location(in: .local).x)
        }
    }
}

/// The same historical mark broken out by house. A house can have a reading when
/// the complete group cannot be summed. Its absent neighbors must remain absent.
private struct MarketComparisonTable: View {
    let series: MarketSeries
    let names: [String: String]
    let point: MarketSeries.Point
    let counts: Bool
    @Binding var house: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type

    private func number(_ item: MarketSeries.Point?) -> String {
        guard let item else { return "—" }
        return counts ? item.lots.formatted() : LiveBoardView.bidNumber(item.dollars)
    }

    private func signed(_ difference: Double) -> String {
        let amount = counts ? Int(abs(difference)).formatted() : LiveBoardView.bidNumber(abs(difference), compact: true)
        return (difference < 0 ? "−" : difference > 0 ? "+" : "") + amount
    }

    var body: some View {
        let latest = point.time == series.total.last.time
        let reference = latest ? series.total.week?.time : point.time.addingTimeInterval(-MarketSeries.weekLength)
        let total = series.total.comparison(at: point.time)
        let pairs = series.byHouse.mapValues { $0.comparison(at: point.time) }
        let order = pairs.keys.sorted { a, b in
            let x = pairs[a]?.difference(inLots: counts).map(abs) ?? -1
            let y = pairs[b]?.difference(inLots: counts).map(abs) ?? -1
            return x == y ? a < b : x > y
        }
        let extent = pairs.values.compactMap { $0.difference(inLots: counts).map(abs) }.max() ?? 0
        NavigationStack {
            List {
                Section {
                    row(nil, pair: total, extent: nil)
                    ForEach(order, id: \.self) { key in
                        if let pair = pairs[key] { row(key, pair: pair, extent: extent) }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let reference {
                            let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                            layout {
                                Text(reference.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                                Image(systemName: type >= .xxLarge ? "arrow.down" : "arrow.right")
                                Text(point.time.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                            }
                        } else {
                            Text(point.time.formatted(date: .abbreviated, time: .shortened))
                        }
                        Text(counts ? "Change in open lots" : "Change in open high bids")
                            .font(.headline).foregroundStyle(.primary)
                    }
                    .textCase(nil)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Tap a house to see its auctions. Bars show the size of the change in \(counts ? "lots" : "USD") on one scale.")
                        if !counts {
                            Text("Each reading adds the high bids on open lots. When a lot closes, its high bid leaves the total.")
                        }
                        Text("Totals require all \(series.total.houses.count) houses at one time. A dash means no reading. Readings are paired seven days apart. For the latest reading only, the source’s nearest weekly reference can fill a missing match. Its time is shown above.")
                    }
                }
            }
            .navigationTitle(counts ? "Open lots" : "Open bids · USD")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func row(_ key: String?, pair: MarketSeries.Comparison, extent: Double?) -> some View {
        let name = key.map { names[$0] ?? LiveHouses.name($0) } ?? "All houses"
        let active = house == key
        let difference = pair.difference(inLots: counts)
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
        return Button {
            house = key
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                layout {
                    HStack(spacing: 6) {
                        Text(name)
                        if active { Image(systemName: "checkmark").foregroundStyle(Color.accentColor).font(.caption.bold()) }
                    }
                    if !stacked { Spacer(minLength: 0) }
                    if let difference { Text(signed(difference)).monospacedDigit() }
                }.font(.subheadline.weight(.semibold))
                layout {
                    Text(number(pair.previous)).accessibilityLabel("Prior " + number(pair.previous))
                    Image(systemName: stacked ? "arrow.down" : "arrow.right")
                        .font(.caption2).accessibilityHidden(true)
                    Text(number(pair.current)).accessibilityLabel("Selected " + number(pair.current))
                    if !stacked { Spacer(minLength: 0) }
                    if let change = pair.change(inLots: counts) {
                        Text(change.formatted(.percent.sign(strategy: .always()).precision(.fractionLength(1))))
                    }
                }
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                if !counts, let gap = pair.bidGap {
                    Text(gap).font(.caption).foregroundStyle(.secondary)
                }
                if let extent, extent > 0, let difference {
                    // Absolute contributions use the same zero and maximum. A large percentage
                    // at a small venue can explain very little of the movement across all houses.
                    GeometryReader { geo in
                        let middle = geo.size.width / 2
                        let length = middle * difference / extent
                        Rectangle().fill(Color.secondary.opacity(0.13)).frame(height: 1).offset(y: 4)
                        Rectangle().fill(difference < 0 ? Color.secondary : Color.accentColor)
                            .frame(width: abs(length), height: 5)
                            .offset(x: middle + min(length, 0), y: 2)
                        Rectangle().fill(Color.primary).frame(width: 1, height: 9).offset(x: middle)
                    }.frame(height: 9).accessibilityHidden(true)
                }
                if point.time == series.total.last.time, let previous = pair.previous, previous.time != series.total.week?.time {
                    Text("Compared with " + previous.time.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle()).padding(.vertical, 3)
        }.buttonStyle(.plain)
        .accessibilityIdentifier("market.compare." + (key ?? "all"))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
