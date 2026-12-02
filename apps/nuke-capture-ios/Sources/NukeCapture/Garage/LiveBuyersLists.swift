// LiveBuyersLists.swift — the owner-only buyer lists under a live listing (NukeLiveStrip with showsBuyers):
// possible_buyers_v1 (PossibleBuyersList) and the in_market_buyers_v1 similar-lot matcher (InMarketBuyersList).
// Moved unchanged from LiveListingCard.swift (#4198, #4212) when the card folded into NukeVehicleCard / NukeLiveStrip.

import SwiftUI

struct PossibleBuyersList: View {
    let rows: [PossibleBuyers.Row]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Possible buyers")
                .font(.nukeCardTitle)
                .foregroundStyle(.primary)
            Text(PossibleBuyers.attribution)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: 8) {
                        VehicleSourceMark(label: row.sourceMarkLabel)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.username)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(row.evidence)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(row.confidenceLine)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("\(row.username), BaT, \(row.confidenceLine), \(row.evidence)"))
                }
            }
        }
        .padding(.top, 6)
        .accessibilityIdentifier("possibleBuyers")
    }
}


struct InMarketBuyersList: View {
    let rows: [InMarketBuyers.Row]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("In-market buyers")
                .font(.nukeCardTitle)
                .foregroundStyle(.primary)
            Text(InMarketBuyers.attribution)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: 8) {
                        VehicleSourceMark(label: row.sourceMarkLabel)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.username)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(row.displayEvidence)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(row.confidenceLine)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("\(row.username), BaT, \(row.confidenceLine), \(row.displayEvidence)"))
                }
            }
        }
        .padding(.top, 6)
        .accessibilityIdentifier("inMarketBuyers")
    }
}
