import SwiftUI
import Supabase

/// The SQL scale selects each tier. Native code draws the tier at card size.
enum CardProductionTier: String, CaseIterable {
    case common, uncommon, rare, ultra, grail, oneOff = "one_off"

    var title: String { self == .oneOff ? "One-off" : rawValue.capitalized }
}

struct CardProductionMark: View {
    let tier: CardProductionTier
    let height: CGFloat

    var body: some View {
        let metal = tier == .grail || tier == .oneOff ? CardMetal.gold : CardMetal.silver
        HStack(spacing: 0) {
            switch tier {
            case .common: Image(systemName: "circle.fill")
            case .uncommon: Image(systemName: "diamond.fill")
            case .rare, .ultra, .grail:
                let stars = tier == .rare ? 1 : tier == .ultra ? 2 : 3
                ForEach(0..<stars, id: \.self) { _ in Image(systemName: "star.fill") }
            case .oneOff:
                Image(systemName: "seal.fill")
                    .overlay { Text(verbatim: "1").font(.system(size: height * 0.53, weight: .black)).foregroundStyle(CardInk.black) }
            }
        }
        .font(.system(size: height * 0.8, weight: .bold))
        .foregroundStyle(metal.sheen)
        .padding(.horizontal, height * 0.16)
        .frame(height: height)
        .background(CardInk.black, in: RoundedRectangle(cornerRadius: height * 0.16))
        .overlay { RoundedRectangle(cornerRadius: height * 0.16).strokeBorder(CardInk.silverLo, lineWidth: 0.5) }
        .accessibilityLabel(Text("Vehicle production: \(tier.title)"))
    }
}

struct CardProductionEvidence: Decodable, Identifiable {
    let vehicle_id, production_row_id: UUID
    let reported_count: Int
    let scope_status, period_kind, geography, uncertainty: String
    let scope_label: String?
    let source_url: String
    let tier: String?

    var id: UUID { production_row_id }
    var selectedTier: CardProductionTier? {
        guard scope_status == "selected", reported_count > 0, source != nil, let tier else { return nil }
        return CardProductionTier(rawValue: tier)
    }
    var source: URL? { Self.sourceURL(source_url) }
    static func sourceURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return url
    }
    var explanation: String {
        switch scope_status {
        case "selected": "Applies to this vehicle"
        case "variant_unconfirmed": "This vehicle’s trim or package does not establish a match."
        case "family_unconfirmed": "The recorded model family does not establish a match."
        case "body_unconfirmed": "The body style required by this source is unconfirmed."
        case "region_unconfirmed": "This vehicle’s production region is unconfirmed."
        case "conflicting_sources": "Equally specific sources disagree on the count."
        case "corroborating_source": "Corroborates the selected count."
        case "broader_reference": "A more specific count applies to this vehicle."
        case "unreviewed": "This source revision still needs a scope review."
        default: "Retained as a reference for this model family."
        }
    }
    var scopeText: String? {
        guard let scope = NukeDisplay.text(scope_label) else { return nil }
        return scope.hasPrefix("scope: ") ? String(scope.dropFirst(7)) : scope
    }
    var scopeDetails: String {
        let period = period_kind.replacingOccurrences(of: "_", with: " ")
        return [period_kind == "unknown" || scopeText?.localizedCaseInsensitiveContains(period) == true ? nil : period,
         ["not_assessed", "not_stated", "unknown"].contains(geography) ? nil : geography.replacingOccurrences(of: "_", with: " "),
         ["reported", "unreviewed"].contains(uncertainty) ? nil : uncertainty.replacingOccurrences(of: "_", with: " ")]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

struct CardProductionEvidencePanel: View {
    let vehicle: UUID
    @State private var rows: [CardProductionEvidence]?
    @State private var failed = false
    @State private var retry = 0
    @State private var showReferences = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if failed {
                Text("The production sources could not be loaded.").font(.footnote)
                Button("Try again") { retry += 1 }.buttonStyle(NukePrimaryButtonStyle())
            } else if let rows {
                if let row = rows.first(where: { $0.selectedTier != nil }), let tier = row.selectedTier {
                    HStack {
                        CardProductionMark(tier: tier, height: 17)
                        Text("\(tier.title) · \(row.reported_count.formatted()) built").font(.headline)
                    }
                    entry(row)
                } else {
                    Text("Production rarity unrated").font(.headline)
                    if rows.isEmpty { Text("No cited production count for this model and year.").font(.footnote) }
                }
                let references = rows.filter { $0.selectedTier == nil }
                if !references.isEmpty {
                    DisclosureGroup("Reference counts (\(references.count))", isExpanded: $showReferences) {
                        ForEach(references) { row in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Reported count · \(row.reported_count.formatted())").font(.footnote.weight(.semibold))
                                entry(row)
                            }.padding(.vertical, 4)
                        }
                    }
                    .font(.footnote)
                }
            } else { ProgressView().controlSize(.small) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("production-evidence")
        .task(id: retry) {
            failed = false
            rows = nil
            do {
                let result: [CardProductionEvidence] = try await SupabaseService.client
                    .rpc("vehicle_card_production_evidence", params: ["p_vehicle_ids": [vehicle.uuidString]])
                    .execute().value
                guard !Task.isCancelled else { return }
                let own = result.filter { $0.vehicle_id == vehicle }
                showReferences = !own.contains(where: { $0.selectedTier != nil })
                rows = own
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func entry(_ row: CardProductionEvidence) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let scope = row.scopeText { Text(scope).font(.footnote) }
            if !row.scopeDetails.isEmpty { Text(row.scopeDetails).font(.caption).foregroundStyle(.secondary) }
            if row.scope_status != "selected" { Text(row.explanation).font(.caption) }
            if let url = row.source {
                Link(destination: url) {
                    Label("Source · \(url.host ?? "production record")", systemImage: "arrow.up.right.square")
                        .font(.footnote.weight(.semibold)).frame(minHeight: 32)
                }
                .tint(.primary)
                .accessibilityIdentifier("production-source-\(row.id.uuidString.lowercased())")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
