// MarketChart.swift — choose the measure or a venue. The activity below follows that venue.
import SwiftUI
import Charts

struct MarketChart: View {
    let series: MarketSeries
    let names: [String: String]
    @Binding var house: String?
    let explain: () -> Void
    @State private var counts = false
    @State private var cursor: Date?
    @Environment(\.dynamicTypeSize) private var type

    private var line: MarketSeries.Line { house.flatMap { series.byHouse[$0] } ?? series.total }
    private var inspected: MarketSeries.Point? {
        guard let cursor else { return nil }
        return line.points.min { abs($0.time.timeIntervalSince(cursor)) < abs($1.time.timeIntervalSince(cursor)) }
    }

    var body: some View {
        let point = inspected ?? line.last
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if cursor != nil {
                    Button("Latest") { cursor = nil }.accessibilityIdentifier("market.current")
                } else {
                    Button(action: explain) {
                        HStack(spacing: 4) {
                            Text(house.map { names[$0] ?? LiveHouses.name($0) } ?? "\(line.houses.count) auction houses")
                            Image(systemName: "info.circle")
                        }
                    }.accessibilityIdentifier("market.series.info")
                }
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    if cursor == nil && ServerClock.now().timeIntervalSince(point.time) > LiveBoard.staleAfter {
                        Image(systemName: "clock.badge.exclamationmark").accessibilityLabel("Delayed reading")
                    }
                    Text(point.time.formatted(date: .abbreviated, time: .shortened)).monospacedDigit()
                }
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary).frame(minHeight: 36)

            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                metric(lots: false, point: point)
                metric(lots: true, point: point)
            }
            plot(line, point: point)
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
        .onChange(of: house) { _, _ in cursor = nil }
        .padding(.bottom, 4)
        .onChange(of: series.total.houses) { _, houses in
            if let key = house, !houses.contains(key) { house = nil }
        }
    }

    private func metric(lots: Bool, point: MarketSeries.Point) -> some View {
        let change = line.change(inLots: lots)
        let active = counts == lots
        return Button {
            counts = lots
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if active { Image(systemName: "chart.xyaxis.line") }
                    Text(lots ? "Open lots" : "High bids · USD")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                Text(lots ? point.lots.formatted() : LiveBoardView.bidNumber(point.dollars, compact: true))
                    .monospacedDigit()
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                if cursor == nil, let change {
                    HStack(spacing: 4) {
                        Text(change.formatted(.percent.sign(strategy: .always()).precision(.fractionLength(1))))
                            .fontWeight(.semibold)
                            .foregroundStyle(change < 0 ? Color.red : (change > 0 ? Color(uiColor: .systemGreen) : Color.primary))
                        Text("vs last week").foregroundStyle(.secondary)
                    }.font(.caption).monospacedDigit()
                } else {
                    Text(cursor == nil ? "No weekly match" : "At selection").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(lots ? "market.series.lots" : "market.series.bids")
    }

    private func houseButton(_ key: String, width: CGFloat, at time: Date) -> some View {
        let active = house == key
        let name = names[key] ?? LiveHouses.name(key)
        let point = series.byHouse[key]?.points.last { $0.time == time }
        let amount = counts ? point?.lots.formatted() ?? "—" : LiveBoardView.bidNumber(point?.dollars, compact: true)
        return Button { house = active ? nil : key } label: {
            VStack(spacing: 3) {
                Group {
                    if let url = VehicleFirstScreen.sourceMarkURL(label: name) {
                        let ratio = NukeSourceLogo.bundledMark(url: url, name: name).map { $0.size.width / max($0.size.height, 1) } ?? 2
                        NukeSourceLogo(url: url, name: name, height: min(24, (width - 4) / (ratio + 0.3)), plainFallback: true)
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
        .accessibilityValue(amount)
        .accessibilityHint(active ? "Show all houses" : "Show just this house")
        .accessibilityIdentifier("market.house." + key)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func plot(_ line: MarketSeries.Line, point: MarketSeries.Point) -> some View {
        let low = line.points.map(value).min() ?? 0
        let high = line.points.map(value).max() ?? 1
        let space = max(1, (high - low) * 0.1)
        let scale = max(0, low - space)...(high + space)
        return Chart {
            ForEach(line.points) { p in
                AreaMark(x: .value("Time", p.time), yStart: .value("Base", scale.lowerBound),
                         yEnd: .value("Reading", value(p)), series: .value("Interval", p.segment))
                    .foregroundStyle(LinearGradient(colors: [.accentColor.opacity(0.22), .accentColor.opacity(0.01)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", p.time), y: .value("Reading", value(p)), series: .value("Interval", p.segment))
                    .foregroundStyle(Color.accentColor).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
            if cursor != nil {
                RuleMark(x: .value("Selected", point.time)).foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            PointMark(x: .value("Time", point.time), y: .value("Reading", value(point)))
                .foregroundStyle(Color.accentColor).symbolSize(48)
        }
        .chartYScale(domain: scale)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: type.isAccessibilitySize ? 3 : (type >= .xxLarge ? 2 : 1))) { _ in
                AxisValueLabel(format: .dateTime.weekday(.abbreviated))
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
        // A tap and a scrub both pin the reading until Latest. The venue amounts share the same
        // instant. A nil selection on finger-up would make it impossible to study the numbers.
        .chartXSelection(value: Binding(get: { cursor }, set: { if let value = $0 { cursor = value } }))
        .chartOverlay { proxy in
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle()).onTapGesture { location in
                    guard let frame = proxy.plotFrame, geo[frame].contains(location),
                          let date: Date = proxy.value(atX: location.x - geo[frame].minX) else { return }
                    cursor = date
                }
            }
        }
        .frame(height: type.isAccessibilitySize ? 175 : 126)
        .padding(.vertical, 4)
        .accessibilityIdentifier("market.series.plot")
    }

    private func value(_ p: MarketSeries.Point) -> Double { counts ? Double(p.lots) : p.dollars }
}
