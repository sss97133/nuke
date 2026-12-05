// WorthBracketView.swift — worth as a HONEST modeled estimate, never a confident
// bracket that bypasses its own (often threadbare) backing.
//
// The make-or-break surface. A value backed by 1 input and 7 of 8 empty signals
// must NOT render as bold "$45,500 · 77% confident" — that's a facade, the cardinal
// sin on a provenance platform. So the headline reads honest-low when the model is
// thin (dim, "~", coverage stated), and the whole thing DRILLS into its machinery:
// the 8 signals (which fired, which are empty), the deal/heat scores, the method,
// the freshness. The absence of power becomes the disclosure. Renders nothing
// without a real value (honest blank).

import SwiftUI

struct WorthBracketView: View {
    let valuation: VehicleValuation
    /// compact = the hero title-card overlay (white on a dark scrim); full = the
    /// standalone profile section.
    var compact: Bool = false
    /// The vehicle identity scopes the related-sales lookup.
    var make: String? = nil
    var model: String? = nil
    var year: Int? = nil
    var excludeId: String? = nil

    @State private var showDetail = false

    private var ink: Color { compact ? .white : .primary }
    private var dim: Color { compact ? .white.opacity(0.65) : .secondary }
    private var thin: Bool { valuation.isThin }

    var body: some View {
        if let mid = valuation.value, mid > 0 {
            Button { showDetail = true } label: {
                // BLOCKED: a comps-only / threadbare model must NOT put a price on a
                // documented build. Showing a wrong number is a liability (you don't
                // undervalue someone's belongings — Zillow-scale backlash). No number
                // until the analysis is real; until then, point at the documented
                // investment (the defensible figure) instead.
                if valuation.isThin { blockedContent } else { content(mid) }
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showDetail) {
                ValuationDetailSheet(valuation: valuation, make: make, model: model,
                                     year: year, excludeId: excludeId)
            }
        }
    }

    @ViewBuilder private var blockedContent: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 5) {
            if !compact {
                HStack(spacing: 6) {
                    Text("MARKET ESTIMATE")
                        .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.system(.caption2, weight: .semibold)).foregroundStyle(.tertiary)
                }
            }
            Text("Not priced yet")
                .font(compact ? .body.weight(.medium) : .title3.weight(.medium))
                .foregroundStyle(ink)
            if !compact {
                Text("This car has documented build work, so similar-car prices don't apply. We'll show a value once that work is counted. See the spending below.")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("a build, not a comp")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(dim)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private func content(_ mid: Double) -> some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 5) {
            if !compact {
                HStack(spacing: 6) {
                    Text("MARKET ESTIMATE")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.system(.caption2, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            // The headline. When the model is THIN, the mid number is NOT bold ink
            // — it's dim, prefixed "~", so it can never pose as a firm price.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text((thin ? "~" : "") + money0(mid))
                    .font(headlineFont)
                    .monospacedDigit()
                    .foregroundStyle(thin ? dim : ink)
                Image(systemName: "hourglass").font(.caption2).foregroundStyle(dim)
            }
            // The band, always dim.
            if let lo = valuation.value_low, let hi = valuation.value_high, lo > 0, hi > 0 {
                Text("\(money0(lo)) – \(money0(hi))")
                    .font(.caption).monospacedDigit().foregroundStyle(dim)
            }
            // HONEST basis — signal coverage + inputs + freshness, NOT a misleading
            // "300 comps · 77% confident" (300 is the category pool, not 300 comps,
            // and the confidence is unjustified when 7/8 signals are empty).
            basisText
                .font(.system(.caption2, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
    }

    private var headlineFont: Font {
        if thin { return compact ? .body.weight(.regular) : .title3.weight(.regular) }
        return compact ? .title3.weight(.semibold) : .title2.weight(.semibold)
    }

    private var basisText: Text {
        var parts: [String] = [thin ? "rough est" : "est"]
        if valuation.signalsTotal > 0 {
            parts.append("\(valuation.signalsFired) of \(valuation.signalsTotal) signals")
        }
        if let n = valuation.input_count { parts.append("\(n) input\(n == 1 ? "" : "s")") }
        if valuation.is_stale != true, let at = valuation.calculated_at {
            parts.append("modeled \(String(at.prefix(10)))")
        }
        var t = Text(parts.joined(separator: " · ")).foregroundColor(dim)
        if valuation.is_stale == true {
            t = t + Text(" · stale").foregroundColor(compact ? .white.opacity(0.85) : .orange)
        }
        t = t + Text(" · tap").foregroundColor(dim)
        return t
    }

    private func money0(_ v: Double) -> String {
        v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }
}

// ─── The drill — the machinery the headline used to bury. Every signal, the deal
// and heat scores, the method, the freshness, the integrity flags. The honest
// answer to "where does this number come from."
private struct ValuationDetailSheet: View {
    let valuation: VehicleValuation
    var make: String? = nil
    var model: String? = nil
    var year: Int? = nil
    var excludeId: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var compsSignal: VehicleValuation.Signal?   // the signal being drilled

    /// The comparison lookup can only run with the subject year and make.
    private func canDrill(_ signal: VehicleValuation.Signal) -> Bool {
        signal.name == "comps" && signal.fired == true && NukeDisplay.text(make) != nil && year != nil
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if valuation.isThin {
                        EvidenceSheetHeader(eyebrow: "Market estimate", title: "Not priced yet",
                                            detail: "This estimate needs better evidence from comparable builds.")
                    } else if let mid = valuation.value {
                        EvidenceSheetHeader(eyebrow: "Market estimate", title: money0(mid), detail: estimateRange)
                    }
                }

                Section {
                    ForEach(valuation.signals ?? []) { s in
                        if canDrill(s) {
                            // The lookup is keyed on vehicle identity, independent of the stored estimate run.
                            Button { compsSignal = s } label: {
                                HStack(spacing: 8) {
                                    signalRow(s)
                                    Image(systemName: "chevron.right")
                                        .font(.system(.caption2, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                        } else {
                            signalRow(s)
                        }
                    }
                } header: {
                    Text("Estimate inputs · \(valuation.signalsFired) of \(valuation.signalsTotal) available")
                } footer: {
                    Text("Weights describe each input’s share of the model.")
                }

                Section {
                    if !valuation.isThin {
                        if let label = valuation.deal_score_label, let score = valuation.deal_score {
                            row("Asking price", EvidenceWords.askingPrice(label), warn: score < -50)
                        }
                        if let heat = valuation.heat_score_label {
                            row("Modeled demand", EvidenceWords.modeledDemand(heat))
                        }
                        if let confidence = valuation.confidence {
                            let range = valuation.confidence_interval_pct.flatMap { value -> String? in
                                guard value.isFinite, value >= 0 else { return nil }
                                return " · ±\(value.formatted(.number.precision(.fractionLength(0))))%"
                            } ?? ""
                            row("Model confidence", "\(confidence)%\(range)")
                        }
                    }
                    // Factual provenance — always honest to show.
                    if let at = valuation.calculated_at {
                        row("Estimate date", String(at.prefix(10)), warn: valuation.is_stale == true)
                    }
                    if valuation.is_stale == true {
                        Label("Estimate may be out of date", systemImage: "clock.badge.exclamationmark")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                    if valuation.is_circular == true {
                        Label("This model uses the vehicle’s own asking price.",
                              systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } header: { Text("Market read") }
            }
            .navigationTitle("Estimate details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .sheet(item: $compsSignal) { _ in
                CompsDrillView(make: make ?? "", model: model, year: year ?? 0, excludeId: excludeId)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var estimateRange: String? {
        guard let lo = valuation.value_low, let hi = valuation.value_high, lo > 0, hi > 0 else { return nil }
        return "\(money0(lo)) – \(money0(hi))"
    }

    /// One signal row: fired/empty mark, name, weight %, and the source count
    /// (which, for comps, is the drillable handle).
    @ViewBuilder private func signalRow(_ s: VehicleValuation.Signal) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: s.fired == true ? "checkmark.circle" : "circle.dashed")
                .foregroundStyle(s.fired == true ? .primary : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(EvidenceWords.estimateInput(s.name))
                    .font(.subheadline.weight(.semibold))
                Text(inputStatus(s)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if s.fired == true, let weight = s.weight, weight.isFinite, (0...1).contains(weight) {
                Text(weight.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption.monospacedDigit())
                    .accessibilityLabel("Model weight \(weight.formatted(.percent.precision(.fractionLength(0))))")
            }
        }
    }

    private func inputStatus(_ signal: VehicleValuation.Signal) -> String {
        guard let used = signal.fired else { return "Input status unavailable" }
        guard used else { return "No usable evidence" }
        guard let count = signal.source_count else { return "Used in estimate" }
        return count == 1 ? "1 source" : "\(count) sources"
    }

    @ViewBuilder private func row(_ label: String, _ value: String, warn: Bool = false) -> some View {
        LabeledContent(label) {
            Text(value).font(.callout).foregroundStyle(warn ? .orange : .primary)
        }
    }

    private func money0(_ v: Double) -> String {
        v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }
}

extension EvidenceWords {
    static func estimateInput(_ key: String) -> String {
        switch key {
        case "comps": return "Comparable sales"
        case "condition": return "Vehicle condition"
        case "rarity": return "Rarity"
        case "survival": return "Estimated surviving vehicles"
        case "bid_curve": return "Bidding activity"
        case "sentiment": return "Discussion sentiment"
        case "originality": return "Originality"
        case "market_trend": return "Market trends"
        default: return "Other model input"
        }
    }

    static func askingPrice(_ key: String) -> String {
        switch key {
        case "plus_3": return "Well below estimate"
        case "plus_2": return "Below estimate"
        case "plus_1": return "Slightly below estimate"
        case "fair": return "Near estimate"
        case "minus_1": return "Slightly above estimate"
        case "minus_2": return "Above estimate"
        case "minus_3": return "Well above estimate"
        default: return "Comparison unavailable"
        }
    }

    static func modeledDemand(_ key: String) -> String {
        switch key {
        case "volcanic": return "Very high"
        case "fire": return "High"
        case "hot": return "Moderate"
        case "warm": return "Low"
        case "cold": return "Very low"
        default: return "Demand tier unavailable"
        }
    }
}

// This searches for related sales by identity. The estimate reader exposes input
// counts, so it does not establish which individual sales were used in that run.
private struct Comp: Decodable, Identifiable {
    let vehicle_id: String?
    let yr: Int?
    let mk: String?
    let mdl: String?
    let tr: String?
    let sale_price: Double?
    let miles: Int?
    let image_url: String?
    let listing_url: String?
    let platform: String?
    let sold_date: String?
    let similarity_score: Double?
    var id: String { (vehicle_id ?? listing_url ?? UUID().uuidString) }
}

/// get_comps_scored named params — optionals omit (encodeIfPresent) so the SQL
/// defaults apply (e.g. nil model → make-only).
private struct CompsParams: Encodable {
    let p_make: String
    let p_model: String?
    let p_year: Int
    let p_exclude_vehicle_id: String?
    let p_limit: Int
}

struct CompsDrillView: View {
    let make: String
    var model: String? = nil
    let year: Int
    var excludeId: String? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var comps: [Comp] = []
    @State private var loaded = false
    @State private var loadError = false

    var body: some View {
        NavigationStack {
            List {
                if !comps.isEmpty {
                    Section {
                        vehicleIdentity(year: year, make: make, model: model, vehicleId: excludeId)
                            .font(.headline)
                    }
                    Section {
                        ForEach(comps) { compRow($0) }
                    } header: {
                        Text("\(comps.count) related sales")
                    } footer: {
                        Text("Related sales are searched by vehicle identity and year range. The estimate records input counts.")
                    }
                } else if loadError {
                    ContentUnavailableView {
                        Label("Couldn't load similar sales", systemImage: "exclamationmark.triangle")
                    } description: { Text("The read failed. Retry.") } actions: {
                        Button("Retry") { Task { loaded = false; loadError = false; await load() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else if loaded {
                    Text("No related sales returned for this vehicle.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Loading comparables…").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Related sales")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task { await load() }
    }

    @ViewBuilder private func compRow(_ c: Comp) -> some View {
        let url = WebLink.url(c.listing_url)
        if let url {
            Link(destination: url) { compRowContent(c, url: url) }
        } else {
            compRowContent(c, url: nil)
        }
    }

    @ViewBuilder private func compRowContent(_ c: Comp, url: URL?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                vehicleIdentity(year: c.yr, make: c.mk, model: c.mdl, vehicleId: c.vehicle_id)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                if let trim = NukeDisplay.text(c.tr) {
                    Text(trim).font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    if c.platform != nil || url != nil {
                        Text(EvidenceWords.source(label: nil, slug: c.platform, kind: "listing", url: url))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let d = c.sold_date {
                        Text(String(d.prefix(10))).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                    }
                    if let m = c.miles, m > 0 {
                        Text("\(m.formatted()) mi").font(.caption2.monospaced()).foregroundStyle(.tertiary)
                    }
                }
            }
            Spacer()
            if let price = c.sale_price, price > 0 {
                Text(price.formatted(.currency(code: "USD").precision(.fractionLength(0))))
                    .font(.callout.monospacedDigit()).foregroundStyle(.primary)
            }
            if url != nil {
                Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder private func vehicleIdentity(
        year: Int?, make: String?, model: String?, vehicleId: String?
    ) -> some View {
        if let vehicleId {
            VehicleIdentityArtworkReader(subject: .init(vehicleID: vehicleId, year: year, make: make, model: model),
                                         batch: true) { artwork in
                identityLabel(year: year, make: make, model: model, artwork: artwork)
            }
        } else {
            identityLabel(year: year, make: make, model: model,
                          artwork: .catalogue(year: year, make: make, model: model))
        }
    }

    @ViewBuilder private func identityLabel(
        year: Int?, make: String?, model: String?, artwork: VehicleIdentityArtwork
    ) -> some View {
        let make = NukeDisplay.text(make)
        let model = NukeDisplay.text(model)
        if year == nil, make == nil, model == nil {
            Text("Vehicle identity unavailable")
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { identityParts(year: year, make: make, model: model, artwork: artwork) }
                VStack(alignment: .leading, spacing: 4) {
                    identityParts(year: year, make: make, model: model, artwork: artwork)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private func identityParts(
        year: Int?, make: String?, model: String?, artwork: VehicleIdentityArtwork
    ) -> some View {
        if let year { Text(String(year)) }
        if let make {
            MakeIdentityView(make: make, year: year, height: 15, maxWidth: 95,
                             artwork: artwork.make, allowsBundledFallback: artwork.allowsBundledMake)
        }
        if let model { VehicleModelIdentityView(model: model, artwork: artwork.model, height: 17) }
    }

    private func load() async {
        do {
            comps = try await SupabaseService.client
                .rpc("get_comps_scored",
                     params: CompsParams(p_make: make, p_model: model, p_year: year,
                                         p_exclude_vehicle_id: excludeId, p_limit: 24))
                .execute()
                .value
        } catch {
            loadError = true
            NSLog("NukeCapture comps drill failed: %@", String(describing: error))
        }
        loaded = true
    }
}
