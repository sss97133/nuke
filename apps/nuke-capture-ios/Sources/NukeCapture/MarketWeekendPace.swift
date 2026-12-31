import Charts
import SwiftUI

/// The two traces use the same zero, elapsed time and unit. Only the server
/// supplies measurements. The selection snaps to a recorded hour on both.
struct MarketWeekendPace: View {
    typealias Story = MarketWeekend
    let current: [Story.Hour]
    let reference: [Story.Hour]
    let currentLots: Int
    let referenceLots: Int
    let currentDate: Story.Period
    let referenceDate: Story.Period
    let change: Double?
    @Binding var hour: Int
    let open: (Story.Side, Int) -> Void
    @Environment(\.dynamicTypeSize) private var type

    private var limit: Double {
        max(0.01, max(current.last?.perLot ?? 0, reference.last?.perLot ?? 0))
    }

    private func rate(_ point: Story.Hour) -> String {
        point.perLot.formatted(.number.precision(.fractionLength(2)))
    }

    private func label(_ period: Story.Period) -> String {
        if hour == 48 { return period.range(.bids) }
        return Story.stamp(period.cut - Double(48 - hour) * 3600, "MMM d, h:mm a")
    }

    private var reading: String {
        "\(hour) hours. \(label(currentDate)) · \(rate(current[hour])) bids per vehicle. " +
        "\(label(referenceDate)) · \(rate(reference[hour])) bids per vehicle."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.xs) {
            let layout = type >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: NukeSpace.xs))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: NukeSpace.lg))
            layout {
                sample(currentDate, current[hour], primary: true)
                sample(referenceDate, reference[hour], primary: false)
            }
            plot
            HStack {
                if hour == 48 {
                    Text("48 hours ending Sunday at 10:15 AM Pacific")
                } else {
                    Text("\(hour)h elapsed · Pacific time")
                    Spacer()
                    Button("Full weekend") { hour = 48 }
                        .frame(minHeight: NukeSize.minTap)
                        .accessibilityIdentifier("weekend.full")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func sample(_ period: Story.Period, _ point: Story.Hour, primary: Bool) -> some View {
        let lots = primary ? currentLots : referenceLots
        let basis = point.bids.formatted() + (point.bids == 1 ? " bid / " : " bids / ") +
            lots.formatted() + (lots == 1 ? " vehicle" : " vehicles")
        return Button {
            open(period.key, hour)
        } label: {
            VStack(alignment: .leading, spacing: NukeSpace.xs) {
                HStack(alignment: .firstTextBaseline, spacing: NukeSpace.sm) {
                    Text(rate(point)).font(primary ? .largeTitle.bold() : .title2.weight(.semibold))
                        .monospacedDigit().foregroundStyle(primary ? Color.primary : Color.secondary)
                    if primary, hour == 48, let value = Story.movement(change) {
                        Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
                    }
                }
                HStack(spacing: NukeSpace.xs) {
                    if primary {
                        Rectangle().fill(Color.accentColor).frame(width: 17, height: 3)
                    } else {
                        HStack(spacing: 3) {
                            ForEach(0..<3, id: \.self) { _ in Rectangle().frame(width: 4, height: 2) }
                        }.foregroundStyle(.secondary)
                    }
                    Text(label(period)).font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
                if hour != 48 {
                    Text(basis).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(period) + " · " + rate(point) + " bids per vehicle, " + basis)
        .accessibilityHint("Show the recorded bids and auctions through this hour")
        .accessibilityIdentifier("weekend.sample." + period.key.rawValue)
    }

    private var plot: some View {
        Chart {
            ForEach(0..<49, id: \.self) { index in
                LineMark(x: .value("Hours", index), y: .value("Bids per vehicle", reference[index].perLot),
                         series: .value("Weekend", "Prior"))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineJoin: .round, dash: [5, 4]))
                LineMark(x: .value("Hours", index), y: .value("Bids per vehicle", current[index].perLot),
                         series: .value("Weekend", "Selected"))
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            }
            if hour != 48 {
                RuleMark(x: .value("Hour", hour)).foregroundStyle(Color.secondary)
            }
            PointMark(x: .value("Hours", hour), y: .value("Bids per vehicle", reference[hour].perLot))
                .symbolSize(34).foregroundStyle(Color.secondary)
            PointMark(x: .value("Hours", hour), y: .value("Bids per vehicle", current[hour].perLot))
                .symbolSize(46).foregroundStyle(Color.accentColor)
        }
        .chartXScale(domain: 0...48, range: .plotDimension(startPadding: 4, endPadding: 6))
        .chartYScale(domain: 0...(limit * 1.09))
        .chartXAxis {
            AxisMarks(values: [0, 12, 24, 36, 48]) { value in
                if let x = value.as(Int.self) {
                    AxisValueLabel(anchor: x == 0 ? .topLeading : x == 48 ? .topTrailing : .top) {
                        Text("\(x)h").font(.caption2).monospacedDigit()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let anchor = proxy.plotFrame {
                    let frame = geo[anchor]
                    Color.clear.contentShape(Rectangle())
                        .frame(width: frame.width, height: frame.height)
                        .onTapGesture { location in pin(location.x, proxy) }
                        .gesture(MarketScrub { x in pin(min(max(x,0), frame.width), proxy) })
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
        }
        .frame(height: type.isAccessibilitySize ? 190 : 148)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cumulative bids per vehicle")
        .accessibilityValue(reading)
        .accessibilityIdentifier("weekend.pace")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: hour = min(hour + 1, 48)
            case .decrement: hour = max(hour - 1, 0)
            @unknown default: break
            }
        }
    }

    private func pin(_ x: CGFloat, _ proxy: ChartProxy) {
        guard let value: Double = proxy.value(atX: x) else { return }
        hour = min(48, max(0, Int(value.rounded())))
    }
}
