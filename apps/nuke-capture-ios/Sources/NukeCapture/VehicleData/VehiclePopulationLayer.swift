// VehiclePopulationLayer.swift — the large groups of data behind one car and one field.
// Reads only what exists (see VehicleDataPage.swift for the list); a read that fails or returns too
// little says so in one quiet line and draws nothing.

import Charts
import SwiftUI

struct VehiclePopulationLayer: View {
    let context: VehicleFieldContext
    /// The field being read (nil = overview).
    let dimension: String?
    /// The field's own value, highlighted where the spread is by that value (color, model).
    let fieldValue: String?

    private var make: String? { context.make.flatMap { $0.isEmpty ? nil : $0 } }
    private var model: String? { context.model.flatMap { $0.isEmpty ? nil : $0 } }

    var body: some View {
        if let make, let model {
            VStack(alignment: .leading, spacing: NukeSpace.lg) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("THE POPULATION").font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(NukeDisplay.vehicleName(year: context.year, make: make, model: model) ?? "\(make) \(model)")
                        .font(.headline)
                }
                CohortSpreadCard(spread: CohortSpread.for(dimension: dimension, year: context.year, make: make,
                                                          model: model, fieldValue: fieldValue))
                // Fast reads first; price_histogram (the whole cohort's price shape) is the slow one.
                CohortSalesCard(make: make, model: model, year: context.year, price: context.price)
                CohortCoverageCard(make: make, model: model, year: context.year)
                CohortDistributionCard(filters: cohortFilters(make: make, model: model), mark: context.price)
            }
        } else {
            NeedsDataLine(text: "This record has no make and model yet, so it can't be placed in a population.")
                .nukeCard()
        }
    }

    private func cohortFilters(make: String, model: String) -> [String: String] {
        var f = ["make": make, "model": model]
        if let y = context.year { f["year"] = String(y) }
        return f
    }
}

/// "Needs data": an honest empty state, one line, no drawing.
struct NeedsDataLine: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "square.dashed")
            .font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// ─── How the cohort spreads over the field (market_pulse_filtered) ──────────────

struct CohortSpread: Equatable {
    let title: String
    let groupBy: String
    let filters: [String: String]
    /// The bar that is this car.
    let highlight: String?
    /// Years read in order; other groupings by count.
    var ordered: Bool { groupBy == "year" }
    /// The read behind the bars: the treemap's own year and model reads where they exist (fast,
    /// precomputed), market_pulse_filtered for the other groupings.
    var rpc: String {
        switch groupBy {
        case "year": return "treemap_years"
        case "model": return "treemap_models_by_brand"
        default: return "market_pulse_filtered"
        }
    }

    static func `for`(dimension: String?, year: Int?, make: String, model: String, fieldValue: String?) -> CohortSpread {
        let mm = ["make": make, "model": model]
        switch dimension {
        case "make":
            return CohortSpread(title: "\(make) models", groupBy: "model", filters: ["make": make], highlight: model)
        case "paint", "color", "exterior_color":
            return CohortSpread(title: "\(model) by color", groupBy: "color", filters: mm, highlight: fieldValue)
        case "odometer", "mileage":
            var f = mm; if let year { f["year"] = String(year) }
            return CohortSpread(title: "\(model) by miles", groupBy: "mileage", filters: f, highlight: nil)
        default:
            return CohortSpread(title: "\(make) \(model) by year", groupBy: "year", filters: mm, highlight: year.map(String.init))
        }
    }
}

private struct PulseFilteredParams: Encodable {
    let p_group_by: String
    let p_filters: [String: String]
    let p_limit: Int
}

struct SpreadRow: Equatable, Identifiable { let name: String; let count: Int; var id: String { name } }

struct CohortSpreadCard: View {
    let spread: CohortSpread
    @State private var rows: [SpreadRow]?
    @State private var failed = false

    private var shown: [SpreadRow] {
        guard let rows else { return [] }
        if spread.ordered {
            return rows.filter { Int($0.name) != nil }.sorted { (Int($0.name) ?? 0) < (Int($1.name) ?? 0) }
        }
        return Array(rows.sorted { $0.count > $1.count }.prefix(12))
    }
    private var total: Int { (rows ?? []).reduce(0) { $0 + $1.count } }
    private func isThisCar(_ n: SpreadRow) -> Bool {
        guard let h = spread.highlight else { return false }
        return n.name.caseInsensitiveCompare(h) == .orderedSame
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(spread.title).font(.subheadline.weight(.semibold))
                Spacer()
                if total > 0 {
                    Text(NukeDisplay.count(total, "record")).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            if failed {
                NeedsDataLine(text: "The spread didn't load.")
            } else if rows == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            } else if shown.count < 2 {
                NeedsDataLine(text: "Too few records to draw a spread.")
            } else {
                chart.frame(height: 150)
                if let h = spread.highlight, let me = shown.first(where: isThisCar) {
                    Text("This car's \(spread.groupBy == "year" ? "year" : spread.groupBy), \(h): \(NukeDisplay.count(me.count, "record")) of \(total)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("\(spread.rpc) · by \(spread.groupBy)")
                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
        }
        .nukeCard()
        .task(id: spread.title + spread.groupBy) { await load() }
    }

    private var chart: some View {
        Chart(shown) { n in
            BarMark(x: .value(spread.groupBy, n.name), y: .value("records", n.count))
                .foregroundStyle(isThisCar(n) ? Color.accentColor : Color.secondary.opacity(0.35))
                .cornerRadius(2)
        }
        .chartXAxis {
            AxisMarks { v in
                if let name = v.as(String.self), axisLabels.contains(name) {
                    AxisValueLabel(name).font(.system(.caption2, design: .monospaced))
                }
            }
        }
        .chartYAxis(.hidden)
        .accessibilityLabel("\(spread.title): \(shown.count) groups, \(total) records")
    }

    /// Extremes and this car only, so a long year axis never crowds.
    private var axisLabels: [String] {
        guard spread.ordered else { return shown.map(\.name) }
        // This car's bar is always labelled; an end label that would sit on top of it gives way.
        let names = shown.map(\.name)
        let me = names.firstIndex { n in spread.highlight.map { n.caseInsensitiveCompare($0) == .orderedSame } ?? false }
        let gap = max(3, names.count / 8)
        var out: [String] = []
        if let f = names.first, me.map({ $0 >= gap }) ?? true { out.append(f) }
        if let me { out.append(names[me]) }
        if let l = names.last, !out.contains(l), me.map({ names.count - 1 - $0 >= gap }) ?? true { out.append(l) }
        return out
    }

    private func load() async {
        do {
            let make = spread.filters["make"] ?? "", model = spread.filters["model"] ?? ""
            switch spread.groupBy {
            case "year":
                rows = try await LedgerMap.years(make: make, model: model).map { SpreadRow(name: $0.name, count: $0.count) }
            case "model":
                rows = try await LedgerMap.models(make: make).map { SpreadRow(name: $0.name, count: $0.count) }
            default:
                let nodes: [TreemapNode] = try await SupabaseService.client
                    .rpc("market_pulse_filtered",
                         params: PulseFilteredParams(p_group_by: spread.groupBy, p_filters: spread.filters, p_limit: 120))
                    .execute().value
                rows = nodes.map { SpreadRow(name: $0.name, count: $0.count) }
            }
            failed = false
        } catch {
            failed = true
        }
    }
}

// ─── Recorded sales: price spread, how each price was recorded, top comparables (treemap_sales) ─────

struct CohortSalesCard: View {
    let make: String
    let model: String
    let year: Int?
    let price: Double?
    @State private var sales: [LedgerVehicle]?
    @State private var failed = false

    private func amount(_ v: LedgerVehicle) -> Double? { v.sold_price ?? v.sale_price }
    private var priced: [LedgerVehicle] { (sales ?? []).filter { (amount($0) ?? 0) > 0 } }
    private var mix: [(source: String, n: Int)] {
        Dictionary(grouping: sales ?? [], by: { ($0.source ?? "unknown").lowercased() })
            .map { ($0.key, $0.value.count) }.sorted { $0.n > $1.n }
    }
    /// The cohort's comparables nearest this car's price (treemap_sales carries no sale date).
    private var latest: [LedgerVehicle] {
        let ps = priced
        guard let price, price > 0 else {
            return Array(ps.sorted { (amount($0) ?? 0) > (amount($1) ?? 0) }.prefix(5))
        }
        return Array(ps.sorted { abs(log10(amount($0) ?? 1) - log10(price)) < abs(log10(amount($1) ?? 1) - log10(price)) }.prefix(5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("Recorded sales").font(.subheadline.weight(.semibold))
                Spacer()
                if let sales, !sales.isEmpty {
                    Text(NukeDisplay.count(sales.count, "sale")).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            if failed {
                NeedsDataLine(text: "Sales didn't load.")
            } else if sales == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80)
            } else if (sales ?? []).isEmpty {
                NeedsDataLine(text: "No recorded sales for this cohort yet.")
            } else {
                if priced.count >= 2 { spreadStrip.frame(height: 54) }
                sourceMix
                VStack(alignment: .leading, spacing: 6) {
                    Text(price != nil ? "Nearest this car's price" : "Highest recorded")
                        .font(.caption.weight(.semibold))
                    ForEach(latest) { v in comparableRow(v) }
                }
            }
            Text("treemap_sales · \(NukeDisplay.vehicleName(year: year, make: make, model: model) ?? model)\((sales?.count ?? 0) >= 200 ? " · top 200 by price" : "")")
                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
        }
        .nukeCard()
        .task(id: "\(make)|\(model)|\(year ?? 0)") { await load() }
    }

    /// Every priced sale as a dot on a log price line; this car's price is the accent rule.
    private var spreadStrip: some View {
        Chart {
            ForEach(priced) { v in
                PointMark(x: .value("price", log10(amount(v) ?? 1)), y: .value("", 0))
                    .symbolSize(28)
                    .foregroundStyle(Color.secondary.opacity(0.45))
            }
            if let price, price > 0 {
                RuleMark(x: .value("this car", log10(price)))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .foregroundStyle(Color.accentColor)
                    .annotation(position: .top, alignment: .center) {
                        Text("this car").font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor)
                    }
            }
        }
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: priceTicks) { v in
                AxisValueLabel {
                    if let x = v.as(Double.self) { Text(NukeDisplay.money(pow(10, x)) ?? "").font(.system(.caption2, design: .monospaced)) }
                }
            }
        }
        .accessibilityLabel("\(priced.count) priced sales\(price.map { ", this car at \(NukeDisplay.money($0) ?? "")" } ?? "")")
    }

    private var priceTicks: [Double] {
        let xs = priced.compactMap(amount).map(log10)
        guard let lo = xs.min(), let hi = xs.max() else { return [] }
        return lo == hi ? [lo] : [lo, hi]
    }

    /// How each price was recorded (treemap_sales.sale_basis: a hammer result, an asking status…), one bar.
    private var sourceMix: some View {
        let total = max(1, mix.reduce(0) { $0 + $1.n })
        return VStack(alignment: .leading, spacing: 6) {
            Text("Price recorded as").font(.caption.weight(.semibold))
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(mix.enumerated()), id: \.offset) { i, m in
                        mixSegment(index: i, width: Self.segmentWidth(m.n, of: total, in: geo.size.width))
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            FlowLayoutRow(spacing: NukeSpace.sm) {
                ForEach(Array(mix.prefix(6).enumerated()), id: \.offset) { _, m in
                    HStack(spacing: 4) {
                        if FieldOriginLine.logoSlugs.contains(m.source) {
                            SourceLogo(source: m.source).frame(height: 14)
                        } else {
                            Text(m.source.replacingOccurrences(of: "_", with: " ")).font(.caption2.weight(.semibold))
                        }
                        Text("\(m.n)").font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Price recorded as: " + mix.map { "\($0.source) \($0.n)" }.joined(separator: ", "))
    }

    private static func segmentWidth(_ n: Int, of total: Int, in width: CGFloat) -> CGFloat {
        let share: CGFloat = CGFloat(n) / CGFloat(total)
        return max(3, width * share - 2)
    }

    private func mixSegment(index: Int, width: CGFloat) -> some View {
        let opacity: Double = max(0.18, 0.85 - Double(index) * 0.16)
        return Rectangle().fill(Color.accentColor.opacity(opacity)).frame(width: width)
    }

    @ViewBuilder private func comparableRow(_ v: LedgerVehicle) -> some View {
        let row = HStack(spacing: NukeSpace.sm) {
            if let s = v.source?.lowercased(), FieldOriginLine.logoSlugs.contains(s) {
                SourceLogo(source: s).frame(width: 44, height: 14, alignment: .leading)
            }
            Text(v.listing_title ?? v.bat_listing_title ?? NukeDisplay.vehicleName(year: v.year, make: v.make, model: v.model) ?? "Sale")
                .font(.footnote).lineLimit(1)
            Spacer(minLength: 4)
            if let a = amount(v) { Text(NukeDisplay.money(a) ?? "").font(.system(.footnote, design: .monospaced)) }
            if let m = v.mileage, m > 0 {
                Text(NukeDisplay.count(Int(m), "mi", "mi")).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
            }
        }
        if let raw = v.url, raw.lowercased().hasPrefix("http"), let url = WebLink.url(raw) {
            Link(destination: url) { row }.buttonStyle(.plain)
        } else {
            row
        }
    }

    private func load() async {
        do {
            sales = try await LedgerMap.sales(make: make, model: model, year: year)
            failed = false
        } catch {
            failed = true
        }
    }
}

/// A row of chips that wraps.
struct FlowLayoutRow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); maxX = max(maxX, x)
        }
        return CGSize(width: min(maxX, width), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

// ─── How well the cohort is backed (vehicle_cohort_field_coverage, PENDING) ─────

struct CohortCoverage: Decodable {
    let population: Int
    let vin_recorded: Int
    let vin_from_photo: Int
    let year_sourced: Int
    let year_conf_median: Double?
    let title_recorded: Int
    struct SourceCount: Decodable { let source: String; let n: Int }
    let source_mix: [SourceCount]?
}

private struct CoverageParams: Encodable { let p_make: String; let p_model: String; let p_year: Int? }

struct CohortCoverageCard: View {
    let make: String
    let model: String
    let year: Int?
    private enum Phase { case loading, ready(CohortCoverage), pending, failed }
    @State private var phase: Phase = .loading

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            Text("How well the cohort is backed").font(.subheadline.weight(.semibold))
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, minHeight: 40)
            case .pending:
                NeedsDataLine(text: "Needs data: VIN, year-source, title coverage and the source mix come from vehicle_cohort_field_coverage, written in this change but not live yet.")
            case .failed:
                NeedsDataLine(text: "Coverage didn't load.")
            case .ready(let c):
                if c.population == 0 {
                    NeedsDataLine(text: "No public records in this cohort.")
                } else {
                    coverageBar("VIN recorded", c.vin_recorded, of: c.population)
                    coverageBar("VIN read from a photo", c.vin_from_photo, of: c.population)
                    coverageBar("Year with a source", c.year_sourced, of: c.population)
                    coverageBar("Title status recorded", c.title_recorded, of: c.population)
                    if let mix = c.source_mix, !mix.isEmpty {
                        Text("Where the records came from").font(.caption.weight(.semibold)).padding(.top, 4)
                        FlowLayoutRow(spacing: NukeSpace.sm) {
                            ForEach(mix, id: \.source) { m in
                                HStack(spacing: 4) {
                                    if FieldOriginLine.logoSlugs.contains(m.source.lowercased()) {
                                        SourceLogo(source: m.source.lowercased()).frame(height: 14)
                                    } else {
                                        Text(m.source.replacingOccurrences(of: "_", with: " ")).font(.caption2.weight(.semibold))
                                    }
                                    Text("\(m.n)").font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Text("vehicle_cohort_field_coverage · public.vehicles")
                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
        }
        .nukeCard()
        .task(id: "\(make)|\(model)|\(year ?? 0)") { await load() }
    }

    private func coverageBar(_ label: String, _ n: Int, of total: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).font(.caption)
                Spacer()
                Text("\(n) of \(total)").font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(n), total: Double(max(total, 1))).tint(.accentColor)
        }
    }

    private func load() async {
        do {
            let c: CohortCoverage = try await SupabaseService.client
                .rpc("vehicle_cohort_field_coverage", params: CoverageParams(p_make: make, p_model: model, p_year: year))
                .execute().value
            phase = .ready(c)
        } catch {
            // PGRST202 / 404: the function isn't deployed yet — the honest "needs data" state.
            let text = String(describing: error)
            phase = (text.contains("PGRST202") || text.contains("404") || text.contains("Could not find the function")) ? .pending : .failed
        }
    }
}
