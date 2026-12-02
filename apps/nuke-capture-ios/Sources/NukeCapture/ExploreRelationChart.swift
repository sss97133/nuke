// ExploreRelationChart.swift — the lead of the price sheet (ExploreWhySheet): one Swift Chart of where this
// amount sits against the range the card drew, with the range's origin mark. No headline number: the amount is
// small and always named ("Current bid $5,800"); the band and the marker carry the meaning. Drag to read any
// point on the scale.
//
// Every value comes from the rail the card already built (FinishBoard estimate or the ask's AskPosition sold
// slice). Metrics that need reads Nuke doesn't have yet sit behind ExploreFlags and draw nothing while off.

import SwiftUI
import Charts

/// Analytic sheet sections waiting on new database objects. Off until Skylar's yes/no on each read.
enum ExploreFlags {
    /// TODO(db): needs a cohort price-distribution read (sale counts per price bin plus p10/p25/p50/p75/p90 and
    /// sell-through, sliced by region and mileage band). Today stack_cohort_prices carries a median and a lot count
    /// only, and AskPosition carries p25/p50/p75 for one slice. Proposed: a cohort_price_distribution view.
    static let cohortDistribution = false
    /// TODO(db): market parts comps (titled frame, cab, drivetrain sales) and a photo condition score, so a
    /// parts-value *market* read can run. Off: do not invent comps. A named expert note may already show
    /// "Worth more as parts" on the card when 2WD + flatbed are known from existing fields; the ~$500 titled
    /// frame plus solid cab figure for 1967–72 GM one-ton 2WD flatbeds is Skylar's expert note, not Nuke data.
    /// Proposed: a parts_comps view / expert_notes table (see the DB batch list).
    static let partsValue = false
}

struct ExploreRelationChart: View {
    let item: ExploreFeedItem
    let rail: ExplorePriceRail
    @State private var scrub: Double?

    private struct Band { let low: Double; let high: Double; let rough: Bool }
    private var band: Band? {
        if rail.hasBand, let lo = rail.low, let hi = rail.high { return Band(low: lo, high: hi, rough: false) }
        if let r = rail.rough { return Band(low: r.low, high: r.high, rough: true) }
        return nil
    }

    var body: some View {
        if let band, let amount = item.amount, amount.isFinite, amount > 0 {
            let lo = min(band.low, amount) * 0.85
            let hi = max(band.high, amount) * 1.1
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if let url = item.sourceLogoURL {
                        ExploreOriginMark(url: url, name: item.source, height: 20)
                    } else {
                        Text(item.source).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    Text(rail.phrase ?? "")
                        .font(.subheadline.weight(.semibold))
                    if rail.looseMatch {
                        Label("Loose match", systemImage: "equal.circle")
                            .font(.caption).foregroundStyle(.secondary)
                            .labelStyle(.titleAndIcon)
                    }
                }
                Chart {
                    BarMark(xStart: .value("Low", band.low), xEnd: .value("High", band.high),
                            y: .value("Range", "range"), height: .fixed(18))
                        .cornerRadius(9)
                        .foregroundStyle(band.rough
                                         ? AnyShapeStyle(Color.secondary.opacity(0.25))
                                         : AnyShapeStyle(LinearGradient(colors: rail.basis == .projected
                                                                        ? [Color.accentColor.opacity(0.55), Color.accentColor]
                                                                        : [Color.secondary.opacity(0.35), Color.secondary.opacity(0.7)],
                                                                        startPoint: .leading, endPoint: .trailing)))
                    PointMark(x: .value("Amount", amount), y: .value("Range", "range"))
                        .symbolSize(260)
                        .foregroundStyle(item.kind == .live ? Color.red : Color.primary)
                        .annotation(position: .top, spacing: 6) {
                            Text(item.amountLabel + " " + ExplorePriceRail.compact(amount))
                                .font(.caption.monospacedDigit())
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .glassEffect(.regular, in: .capsule)
                        }
                    if let scrub {
                        RuleMark(x: .value("Reading", scrub))
                            .foregroundStyle(Color.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                            .annotation(position: .bottom, spacing: 4) {
                                Text(ExplorePriceRail.compact(scrub)).font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                    }
                }
                .chartXScale(domain: lo...hi)
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: [band.low, band.high]) { value in
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text(ExplorePriceRail.compact(v)).font(.caption.monospacedDigit())
                            }
                        }
                    }
                }
                .chartXSelection(value: $scrub)
                .frame(height: 96)
                if band.rough, let n = rail.rough?.n {
                    Text("Few sales (\(n)), rough guess").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
        }
    }
}
