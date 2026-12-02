// LiveListingCard.swift — the Live now face for a garage vehicle. Bid, time left,
// comment / view / watcher counts when known, an as-of clock, evidence ids, and
// (on the full card and vehicle page, owner-only) the possible_buyers_v1 list
// and the in_market_buyers_v1 similar-lot matcher.
// No chevron. A tap on the profile card opens the garage vehicle page.

import SwiftUI

struct LiveListingCard: View {
    let listing: LiveListing
    var title: String? = nil
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) { content }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(accessibility))
            .accessibilityHint(Text("Opens the vehicle profile"))
            .accessibilityIdentifier("liveListing.\(listing.garageVehicleId)")
    }

    /// A compact strip for the garage card (already inside the card chrome).
    struct Strip: View {
        let listing: LiveListing

        var body: some View {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(alignment: .leading, spacing: 4) {
                    LiveListingCard.header(listing)
                    LiveListingCard.facts(listing, now: ctx.date)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(LiveListingCard.spoken(listing, title: nil, now: Date())))
        }
    }

    /// Facts and possible buyers on the vehicle page. Not a button — this is already the page.
    struct Page: View {
        let listing: LiveListing

        var body: some View {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(alignment: .leading, spacing: 6) {
                    LiveListingCard.header(listing)
                    LiveListingCard.facts(listing, now: ctx.date)
                    if !listing.possibleBuyers.isEmpty {
                        PossibleBuyersList(rows: listing.possibleBuyers)
                    }
                    if !listing.inMarketBuyers.isEmpty {
                        InMarketBuyersList(rows: listing.inMarketBuyers)
                    }
                    if !listing.commentAnswers.isEmpty {
                        CommentsToAnswerList(items: listing.commentAnswers, vehicleId: listing.liveVehicleId ?? listing.garageVehicleId)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.06))
                .overlay(alignment: .bottom) { Divider() }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private var content: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 6) {
                LiveListingCard.header(listing)
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.nukeCardTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                LiveListingCard.facts(listing, now: ctx.date)
                if !listing.possibleBuyers.isEmpty {
                    PossibleBuyersList(rows: listing.possibleBuyers)
                }
                if !listing.inMarketBuyers.isEmpty {
                    InMarketBuyersList(rows: listing.inMarketBuyers)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: NukeRadius.card))
        }
    }

    private var accessibility: String { LiveListingCard.spoken(listing, title: title, now: Date()) }

    fileprivate static func header(_ listing: LiveListing) -> some View {
        HStack(spacing: 8) {
            Circle().fill(.red).frame(width: 8, height: 8)
            Text("LIVE NOW")
                .font(.caption2.weight(.heavy))
                .foregroundStyle(.red)
            VehicleSourceMark(label: listing.sourceMarkLabel)
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder fileprivate static func facts(_ listing: LiveListing, now: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Current bid")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(VehicleLiveBanner.bid(listing.bid))
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(listing.bid == nil ? Color.secondary : Color.primary)
            Spacer(minLength: 8)
            if let ends = listing.endsAt {
                Text(VehicleLiveBanner.countdown(ends, now: now))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
        }
        if let counts = LiveListingResolve.activityLine(listing) {
            Text(counts)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        if let asOf = listing.asOf {
            Text(EventTime.label(asOf, verb: "As of"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if let evidence = LiveListingResolve.evidenceLine(listing.evidence) {
            Text(evidence)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func spoken(_ listing: LiveListing, title: String?, now: Date) -> String {
        var parts = ["Live now", listing.sourceLabel]
        if let title, !title.isEmpty { parts.append(title) }
        parts.append("Current bid \(VehicleLiveBanner.bid(listing.bid))")
        if let ends = listing.endsAt {
            parts.append(VehicleLiveBanner.countdown(ends, now: now))
        }
        if let counts = LiveListingResolve.activityLine(listing) {
            parts.append(counts)
        }
        if let asOf = listing.asOf {
            parts.append(EventTime.label(asOf, verb: "As of"))
        }
        if !listing.possibleBuyers.isEmpty {
            parts.append("Possible buyers")
            parts.append(contentsOf: listing.possibleBuyers.prefix(8).map {
                "\($0.username), \($0.confidenceLine), \($0.evidence)"
            })
            parts.append(PossibleBuyers.attribution)
        }
        if !listing.inMarketBuyers.isEmpty {
            parts.append("In-market buyers")
            parts.append(contentsOf: listing.inMarketBuyers.prefix(8).map {
                "\($0.username), \($0.confidenceLine), \($0.displayEvidence)"
            })
            parts.append(InMarketBuyers.attribution)
        }
        if let evidence = LiveListingResolve.evidenceLine(listing.evidence) {
            parts.append(evidence)
        }
        return parts.joined(separator: ", ")
    }
}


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
