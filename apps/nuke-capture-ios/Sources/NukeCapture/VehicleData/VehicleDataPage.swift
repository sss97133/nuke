// VehicleDataPage.swift — the data side of a vehicle (iPhone Duo phase 2).
//
// Postgres, at the user's end, is rarely the end point of one datum; it is the visualizer of the large
// groups of data behind it. So the page is two layers:
//   1. THIS CAR — one compact layer: the field's value, where it came from (source, date; origin is
//      the only proven fact), its status (verified, decoded, claimed, missing) and, for every gap, one
//      concrete action that fills it. Limitations collapse to a short label; the detail is a tap away.
//   2. THE POPULATION — the cohort behind the field, drawn from reads that already exist:
//        market_pulse_filtered  how the cohort spreads over the field (years, models, colors, miles)
//        price_histogram        the cohort's price shape, this car marked (CohortDistributionCard)
//        treemap_sales          recorded sales: the spread, the source mix, the latest comparables
//        vehicle_cohort_field_coverage  how well the cohort is backed (PENDING migration; until it
//                               ships the layer says "Needs data" and draws nothing)
// Every number on the page is a row count or value one of those reads returned. Nothing is estimated.

import Charts
import SwiftUI

struct VehicleDataPage: View {
    let vehicleId: String
    /// nil = the overview (no field chosen yet).
    let drill: TokenDrill?
    @Environment(\.vehicleFieldContext) private var context
    @State private var located: [FacetItem]?
    @State private var locationError: String?

    private var readsOnOpen: Bool { drill?.dimension == "location" }
    private var items: [FacetItem] {
        guard let drill else { return [] }
        return readsOnOpen ? (located ?? []) : (context?.tokenItems?[drill.dimension] ?? [])
    }

    /// The field's own value (for the population's "this car" highlight).
    private var leadValue: String? {
        let lead = items.first { $0.lead && ItemText.valueText($0.value, unit: $0.unit) != nil }
            ?? items.first { ItemText.valueText($0.value, unit: $0.unit) != nil }
        return lead.flatMap { ItemText.valueText($0.value, unit: nil) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.lg) {
                if let drill {
                    VehicleFieldOriginLayer(vehicleId: vehicleId, drill: drill, items: items,
                                            readSource: readsOnOpen ? "vehicle_facet_items" : "vehicle_profile_read",
                                            loading: readsOnOpen && located == nil && locationError == nil,
                                            failure: locationError)
                }
                if drill == nil, let context {
                    VehicleGraphCard(context: context)
                }
                if let context {
                    VehiclePopulationLayer(context: context, dimension: drill?.dimension, fieldValue: leadValue)
                }
            }
            .padding(NukeSpace.lg)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .vehiclePageTitle(drill?.title ?? "Behind this car")
        .accessibilityIdentifier("vehicle-data-\(drill?.dimension ?? "overview")")
        .task(id: drill?.id) { if readsOnOpen && located == nil { await loadLocation() } }
    }

    /// Location's sources are photo areas the profile read does not carry; read them on open, as the web does.
    private func loadLocation() async {
        do {
            let list: LossyList<FacetItem> = try await SupabaseService.client
                .rpc("vehicle_facet_items", params: ["p_vehicle_id": vehicleId, "p_dimension": "location"])
                .execute().value
            located = list.items
        } catch {
            locationError = "Location read failed: " + ReadFailure.text(error)
        }
    }
}

// ─── Layer 1: this car ─────────────────────────────────────────────────────────

/// The reader's status in plain words, on the trust ladder's colors.
enum FieldStatus {
    case verified, decoded, claimed, reading, conflict, missing

    init(item: FacetItem) {
        switch item.status {
        case "established": self = item.facet == "decode" ? .decoded : .verified
        case "reading": self = .reading
        case "conflict": self = .conflict
        case "missing": self = .missing
        default: self = .claimed
        }
    }

    var word: String {
        switch self {
        case .verified: return "Verified"
        case .decoded: return "Decoded"
        case .claimed: return "Claimed"
        case .reading: return "Reading"
        case .conflict: return "Conflict"
        case .missing: return "Missing"
        }
    }

    var tint: Color {
        switch self {
        case .verified, .decoded: return .green
        case .claimed, .reading: return .secondary
        case .conflict: return .orange
        case .missing: return .red
        }
    }

    var symbol: String {
        switch self {
        case .verified, .decoded: return "checkmark.seal.fill"
        case .claimed: return "quote.bubble"
        case .reading: return "hourglass"
        case .conflict: return "exclamationmark.triangle.fill"
        case .missing: return "circle.dashed"
        }
    }
}

/// The one action that fills a gap, wired to a flow the app already has.
enum FieldGapAction: Equatable {
    /// Paperwork's document camera (PaperworkScanView): the VIN plate as a page the reader decodes.
    case scanVIN
    /// Paperwork's document camera: the title or registration.
    case photographTitle
    /// What you know, saved as your testimony (record_interaction kind=specification), reviewed,
    /// never replacing what is recorded. The same write as the card's "Know something" chips.
    case addValue(field: String)

    var label: String {
        switch self {
        case .scanVIN: return "Scan VIN plate"
        case .photographTitle: return "Photograph title"
        case .addValue: return "Add what you know"
        }
    }

    var symbol: String {
        switch self {
        case .scanVIN: return "barcode.viewfinder"
        case .photographTitle: return "doc.viewfinder"
        case .addValue: return "plus.circle"
        }
    }

    /// Weak or missing items only; an established item needs nothing.
    static func action(for item: FacetItem, dimension: String) -> FieldGapAction? {
        guard item.status != "established" else { return nil }
        let key = item.key.lowercased()
        let needed = (item.needed ?? "").lowercased()
        if item.facet == "decode" || key.contains("vin") || needed.hasPrefix("vin") { return .scanVIN }
        if key.contains("title") || key.contains("registration") || needed.contains("photo of the title") {
            return .photographTitle
        }
        return .addValue(field: dimension)
    }
}

struct VehicleFieldOriginLayer: View {
    let vehicleId: String
    let drill: TokenDrill
    let items: [FacetItem]
    let readSource: String
    let loading: Bool
    let failure: String?

    @Environment(\.openVehicleField) private var openField
    @State private var scanning = false
    @State private var adding = false
    @State private var addText = ""
    @State private var addBusy = false
    @State private var addDone = false
    @State private var addFailed = false

    private var signedIn: Bool { SupabaseService.currentUserId != nil }
    /// The value the page leads with: the lead item, else the first with a value.
    private var lead: FacetItem? {
        items.first { $0.lead && ItemText.valueText($0.value, unit: $0.unit) != nil }
            ?? items.first { ItemText.valueText($0.value, unit: $0.unit) != nil }
    }
    /// One action per kind, in the order the gaps appear.
    private var actions: [FieldGapAction] {
        var out: [FieldGapAction] = []
        for item in items {
            if let a = FieldGapAction.action(for: item, dimension: drill.dimension), !out.contains(a) { out.append(a) }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("THIS CAR").font(.system(.caption2, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(readSource).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
                    .accessibilityLabel("Read from \(readSource)")
            }
            if let lead, let value = ItemText.valueText(lead.value, unit: lead.unit) {
                HStack(alignment: .firstTextBaseline, spacing: NukeSpace.sm) {
                    Text(value).font(.system(.title2, design: .monospaced).weight(.semibold))
                    FieldStatusTag(status: FieldStatus(item: lead))
                }
            }
            if loading {
                Text("Reading…").font(.footnote).foregroundStyle(.secondary)
            } else if let failure {
                Text(failure).font(.footnote).foregroundStyle(.secondary)
            } else if items.isEmpty {
                Text("Nothing recorded for \(drill.title.lowercased()) yet.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                FieldItemLine(item: item)
            }
            if let claim = drill.claim {
                Button {
                    openField?(.claim(ClaimDrill(title: drill.title, claim: claim, spec: drill.spec)))
                } label: {
                    Label("Header value · \(claim.sourceLine)", systemImage: "doc.text.magnifyingglass")
                        .font(.footnote)
                }
                .accessibilityIdentifier("token-items-header-claim")
            }
            if !actions.isEmpty {
                actionBar
            }
        }
        .nukeCard()
        .fullScreenCover(isPresented: $scanning) { PaperworkScanView() }
    }

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: NukeSpace.sm) { actionButtons }
                VStack(alignment: .leading, spacing: NukeSpace.sm) { actionButtons }
            }
            if adding { addField }
            if !signedIn {
                Text("Sign in to add a source.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.top, NukeSpace.xs)
    }

    @ViewBuilder private var actionButtons: some View {
        ForEach(actions, id: \.label) { action in
            Button {
                switch action {
                case .scanVIN, .photographTitle: scanning = true
                case .addValue: withAnimation(.easeInOut(duration: 0.2)) { adding.toggle() }
                }
            } label: {
                Label(action.label, systemImage: action.symbol)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(.accentColor)
            .disabled(!signedIn || (addDone && action == .addValue(field: drill.dimension)))
            .accessibilityIdentifier("field-action-\(action.label)")
        }
    }

    /// Inline, never a sheet: the value, Save, and the promise the card's chips make.
    private var addField: some View {
        VStack(alignment: .leading, spacing: NukeSpace.xs) {
            HStack(spacing: NukeSpace.sm) {
                TextField(drill.title, text: $addText)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { Task { await addValue() } }
                Button("Save") { Task { await addValue() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(addBusy || addText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(addFailed ? "Couldn't save. Try again."
                 : "Saved as coming from you, reviewed, never quietly replacing what's recorded.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func addValue() async {
        let value = addText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        addBusy = true
        defer { addBusy = false }
        struct P: Encodable {
            let p_kind = "specification"; let p_target_type = "vehicle"
            let p_target_id: String; let p_payload: [String: String]
        }
        do {
            _ = try await SupabaseService.client
                .rpc("record_interaction", params: P(p_target_id: vehicleId, p_payload: ["field": drill.dimension, "value": value]))
                .execute()
            addFailed = false
            addDone = true
            adding = false
        } catch {
            addFailed = true
        }
    }
}

struct FieldStatusTag: View {
    let status: FieldStatus
    var body: some View {
        Label(status.word, systemImage: status.symbol)
            .font(.caption2.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(status.tint)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(status.tint.opacity(0.12)))
    }
}

/// One line item: what it is, its value and status, then its origins. Long limitation and
/// rule text folds to a short label; the detail opens in place.
struct FieldItemLine: View {
    let item: FacetItem
    @State private var detailOpen = false

    private var origins: [FacetItemSource] { item.sides.isEmpty ? item.sources : item.sides.flatMap(\.sources) }
    private var limitations: [String] { origins.compactMap(\.limitation).filter { !$0.isEmpty } }
    private var detailLines: [String] {
        var out = limitations.map { "Limitation: \($0)" }
        if let stated = item.stated { out.append("Stated: \(stated)") }
        if let rule = item.rule { out.append("Rule: \(ItemText.ruleText(rule))") }
        if let eq = ItemText.equationLine(item.equation) { out.append(eq) }
        if let needed = item.needed, item.status != "established" { out.append("What would establish it: \(needed)") }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: NukeSpace.sm) {
                Text(ItemText.itemLabel(item)).font(.footnote)
                Spacer(minLength: 4)
                if let v = ItemText.valueText(item.value, unit: item.unit) {
                    Text(v).font(.system(.footnote, design: .monospaced))
                }
                FieldStatusTag(status: FieldStatus(item: item))
            }
            ForEach(Array(origins.enumerated()), id: \.offset) { _, s in FieldOriginLine(source: s) }
            if !detailLines.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { detailOpen.toggle() }
                } label: {
                    Label(limitations.isEmpty ? "Detail" : (limitations.count == 1 ? "1 limitation" : "\(limitations.count) limitations"),
                          systemImage: detailOpen ? "chevron.up" : "info.circle")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                if detailOpen {
                    ForEach(detailLines, id: \.self) { line in
                        Text(line).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("token-item-\(item.key)")
    }
}

/// An origin: the source (its logo when it has one; tappable when it has a page), the day it was
/// captured, and the kind of record it is. Origin is the only proven fact, so it is never dropped.
struct FieldOriginLine: View {
    let source: FacetItemSource

    var body: some View {
        HStack(spacing: NukeSpace.sm) {
            sourceMark
            Text(ItemText.day(source.observed_at)).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
            if let kind = source.kind, !kind.isEmpty {
                Text(kind.replacingOccurrences(of: "_", with: " "))
                    .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var sourceMark: some View {
        let name = ItemText.sourceName(source)
        let mark = Group {
            if let slug = source.slug, Self.logoSlugs.contains(slug) {
                SourceLogo(source: slug).frame(height: 16).accessibilityLabel(name)
            } else {
                Text(name).font(.caption.weight(.semibold))
            }
        }
        if let raw = source.url, raw.lowercased().hasPrefix("http"), let url = WebLink.url(raw) {
            Link(destination: url) { mark }
        } else {
            mark
        }
    }

    /// Sources with a hosted mark (SourceLogo's table).
    static let logoSlugs: Set<String> = ["bat", "cars_and_bids", "carsandbids", "pcarmarket", "ebay", "ebay_motors",
                                         "facebook", "facebook_marketplace", "craigslist", "hemmings", "mecum",
                                         "barrett_jackson", "barrett-jackson", "rm_sothebys", "rm-sothebys",
                                         "gooding", "bonhams", "collecting_cars", "collecting-cars"]
}
