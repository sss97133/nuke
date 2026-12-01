// LiveListingCard.swift — the Live now face for a garage vehicle. Bid, time left,
// a comment count only when known, the source mark, an as-of clock and evidence
// ids. No views, no watchers, no chevron. A tap opens the garage vehicle page.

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
        if let comments = LiveListingResolve.commentsLine(listing.commentCount) {
            Text(comments)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        if let asOf = listing.bidAsOf {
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
        if let comments = LiveListingResolve.commentsLine(listing.commentCount) {
            parts.append(comments)
        }
        if let asOf = listing.bidAsOf {
            parts.append(EventTime.label(asOf, verb: "As of"))
        }
        if let evidence = LiveListingResolve.evidenceLine(listing.evidence) {
            parts.append(evidence)
        }
        return parts.joined(separator: ", ")
    }
}
