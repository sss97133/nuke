// ExploreCardDrill.swift — the three things on an Explore card you can tap, each its own door.
//
//   • the source's mark   → which house this is and the original listing, one tap out
//   • the red countdown   → when the auction closes on the clock (local, absolute), to the second,
//                           how long it has run, and the bid count the vehicle's live row records
//   • the current bid     → the existing bid reading (HeatReadingSheet): comparable sales, the Model 33
//                           finish estimate and finish analogs — the same sheet the Market board opens
//
// Serve each fact once: the card already says the bid and "3h 4m left", so none of these sheets
// opens on those words again; each shows what the card could not. Nothing here writes, and every
// read is one the app already makes elsewhere (vehicle_pulse, live_finish_estimates).

import SwiftUI

/// Which door on a card was tapped. Identifiable so it drives one `.sheet(item:)` for the feed.
struct ExploreCardDrill: Identifiable, Equatable {
    enum Kind: String, Equatable { case source, clock, bid, county }
    let kind: Kind
    let item: ExploreFeedItem
    var id: String { kind.rawValue + "|" + item.id }

    // MARK: Plain formatting (unit-tested)

    /// The absolute close in the reader's own zone, e.g. "Tue, Nov 10, 2026 at 3:45 PM AST".
    static func absolute(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = timeZone
        f.setLocalizedDateFormatFromTemplate("EEE MMM d yyyy h:mm a zzz")
        return f.string(from: date)
    }

    /// Time left to the second, the precision the card's minute pill leaves out:
    /// "2d 03h 04m 05s", "3h 04m 05s", "4m 05s"; the recorded deadline alone does not prove closure.
    static func preciseRemaining(_ ends: Date, now: Date) -> String {
        let s = Int(ends.timeIntervalSince(now).rounded(.down))
        if s <= 0 { return ExploreClock.text(ends: ends, now: now) }
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60, sec = s % 60
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        if d > 0 { return "\(d)d \(two(h))h \(two(m))m \(two(sec))s" }
        if h > 0 { return "\(h)h \(two(m))m \(two(sec))s" }
        return "\(m)m \(two(sec))s"
    }

    /// How long the auction runs, listed → close, when both ends are recorded: "7 days", "6 days 23 hours".
    static func runLength(listed: Date?, ends: Date?) -> String? {
        guard let listed, let ends, ends > listed else { return nil }
        let hours = Int((ends.timeIntervalSince(listed) / 3600).rounded())
        let d = hours / 24, h = hours % 24
        let days = d == 1 ? "1 day" : "\(d) days"
        let hrs = h == 1 ? "1 hour" : "\(h) hours"
        if d == 0 { return hrs }
        return h == 0 ? days : "\(days) \(hrs)"
    }

    /// The listing's host as a reader would say it ("bringatrailer.com"), nil without a link.
    static func host(_ url: URL?) -> String? {
        guard let host = url?.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// VoiceOver for each door: what it is, then where it goes.
    static func accessibilityLabel(_ kind: Kind, item: ExploreFeedItem, now: Date) -> String {
        switch kind {
        case .source: return "Source, \(item.source)"
        case .clock: return "Time left, \(item.timeLeft(now: now) ?? "close time unknown")"
        case .bid: return "\(item.amountLabel), \(item.displayedAmount)"
        case .county: return "Location, \(item.location ?? "not recorded")"
        }
    }
    static func accessibilityHint(_ kind: Kind) -> String {
        switch kind {
        case .source: return "Opens the source and the original listing."
        case .clock: return "Opens the auction close time and bid count."
        case .bid: return "Opens comparable sales and the finish estimate."
        case .county: return "Opens the county on a map, with its sales and the cars there."
        }
    }
}

/// A card door: at least 44 by 44 points, a drill haptic, VoiceOver label and hint. No chrome of its
/// own — the pill, the mark or the number it wraps is the whole visible control.
struct ExploreDoor<Content: View>: View {
    let kind: ExploreCardDrill.Kind
    let item: ExploreFeedItem
    var alignment: Alignment = .leading
    let open: (ExploreCardDrill) -> Void
    @ViewBuilder let label: () -> Content

    var body: some View {
        Button {
            Haptics.drill(depth: 1)
            open(ExploreCardDrill(kind: kind, item: item))
        } label: {
            label()
                .frame(minWidth: 44, minHeight: 44, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(ExploreCardDrill.accessibilityLabel(kind, item: item, now: Date())))
        .accessibilityHint(Text(ExploreCardDrill.accessibilityHint(kind)))
        .accessibilityAddTraits(.isButton)
    }
}

/// The sheet for a tapped door.
struct ExploreCardDrillSheet: View {
    let drill: ExploreCardDrill
    /// The open lot behind a live card (the bid door needs its band and id); nil for a classified.
    let lot: LiveAuction?

    var body: some View {
        switch drill.kind {
        case .source: ExploreSourceSheet(item: drill.item)
        case .clock: ExploreClockSheet(item: drill.item)
        case .bid:
            if let lot { ExploreBidSheet(lot: lot) } else { ExploreSourceSheet(item: drill.item) }
        case .county: CardCountySheet(item: drill.item)
        }
    }
}

/// The board supplies drive from the vehicle and offer evidence separately. Never infer condition from an asking price
/// or treat a state, a seller rating or an odometer reading as a percentile.
struct ListingQualifier: Equatable, Identifiable {
    let label: String
    let value: String
    let decal: String
    var id: String { label }

    static func read(_ row: AskRow) -> [Self] {
        var result: [Self] = []
        if let note = row.odometerNote {
            let text = row.odometer == "rolled_over" ? "ROLLOVER" : row.odometer == "broken" ? "ODO BROKEN" : "EXEMPT"
            result.append(Self(label: "Odometer", value: note, decal: text))
        }
        let absent = NukeDisplay.text(row.condition)?.lowercased() == "no engine or transmission"
        switch absent ? nil : row.drivetrain?.lowercased() {
        case "4wd", "4x4", "4×4": result.append(Self(label: "Drive", value: "Four-wheel drive", decal: "4×4"))
        case "awd": result.append(Self(label: "Drive", value: "All-wheel drive", decal: "AWD"))
        default: break
        }
        switch absent ? nil : row.transmission?.lowercased() {
        case "automatic": result.append(Self(label: "Transmission", value: "Automatic", decal: "AUTO"))
        case "manual": result.append(Self(label: "Transmission", value: "Manual", decal: "MANUAL"))
        default: break
        }
        if let region = row.region?.uppercased(), region.count == 2, region.allSatisfy({ $0.isASCII && $0.isLetter }) {
            result.append(Self(label: "Region", value: region, decal: region))
        }
        return result
    }
}

extension ExploreFeedItem {
    /// A listing can include a trim after the recorded family. The artwork reader still
    /// checks the vehicle, year, make and model against the identity snapshot.
    var cardSubject: VehicleIdentityArtwork.Subject {
        let family = position?.family.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let qualified = vehicleId != nil && position?.family_id != nil && !family.isEmpty
            && model?.lowercased().hasPrefix(family.lowercased() + " ") == true
        return .init(vehicleID: vehicleId?.uuidString, year: year, make: make, model: qualified ? family : model)
    }

    struct VenueAsks {
        let family: String
        let count: Int
        let median: Double
        let date: Date
    }

    func comparableAsks(at now: Date) -> VenueAsks? {
        guard kind == .classified, let amount, amount > 0, let position,
              let asks = position.asked, asks.thin == false, asks.n >= 10,
              let year, asks.year_from == year, asks.year_to == year,
              let family = NukeDisplay.text(position.family),
              let median = asks.p50, median.isFinite, median > 0,
              let date = ProfileClock.date(asks.as_of), (0...172800).contains(now.timeIntervalSince(date))
        else { return nil }
        guard let total = asks.askDistributionCount else { return nil }
        return VenueAsks(family: "\(year) \(family)", count: total, median: median, date: date)
    }

    func venueAsks(at now: Date) -> VenueAsks? {
        guard let group = comparableAsks(at: now), let asks = position?.asked,
              let venue = asks.venues?[source], venue.n >= 10, venue.n <= group.count,
              venue.n == asks.by_source?[source],
              let median = venue.p50, median.isFinite, median > 0 else { return nil }
        return VenueAsks(family: group.family, count: venue.n, median: median, date: group.date)
    }
}

/// Source door: the house's mark and name, what kind of record this is, and the original listing.
struct ExploreSourceSheet: View {
    let item: ExploreFeedItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        let listingURL = WebLink.url(item.link?.absoluteString)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    let now = ServerClock.now()
                    let venue = EvidenceWords.source(label: item.source, url: listingURL)
                    HStack(spacing: 12) {
                        if let url = item.sourceLogoURL {
                            NukeSourceLogo(url: url, name: item.source, height: 32, plainFallback: true, bare: true)
                                .frame(maxWidth: 75)
                        }
                        VStack(alignment: .leading) {
                            Text(venue).font(.headline)
                            Text(item.kind == .live ? "Auction lot" : "Classified listing").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    VehiclePopupIdentity(item: item)
                    VStack(alignment: .leading, spacing: 12) {
                        if let place = NukeDisplay.text(item.location) { Label(place, systemImage: "mappin") }
                        if item.postedWord == "posted", let date = item.postedAt, date <= now {
                            LabeledContent("Posted", value: ExploreAnalytics.ago(date, now: now))
                        } else if let date = item.ingestedAt, date <= now {
                            LabeledContent("First seen by Nuke", value: ExploreAnalytics.ago(date, now: now))
                        }
                        if let price = item.amount, price > 0, !item.liveStatusUnavailable {
                            LabeledContent(item.amountLabel, value: LiveMoney.text(price, currency: item.currency))
                        } else if item.noBidsYet {
                            LabeledContent(item.amountLabel, value: item.displayedAmount)
                        }
                        if let disclosure = item.offerDisclosure {
                            LabeledContent("Listing", value: disclosure)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(item.qualifiers.filter { $0.label != "Region" || item.location == nil }) { detail in
                            LabeledContent(detail.label, value: detail.value)
                        }
                        if let group = item.comparableAsks(at: now) {
                            Divider()
                            Text(group.family).font(.headline)
                            LabeledContent("Median of \(group.count) asks", value: AskPlacement.dollars(group.median))
                            if let subset = item.venueAsks(at: now), subset.count < group.count {
                                LabeledContent("\(venue) only · \(subset.count) asks", value: AskPlacement.dollars(subset.median))
                            }
                            Text(group.date, style: .date).font(.caption).foregroundStyle(.secondary)
                        }
                        if let link = listingURL {
                            Button {
                                Haptics.drill(depth: 1)
                                openURL(link)
                            } label: {
                                Label("Open original listing", systemImage: "arrow.up.right.square")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .accessibilityLabel(Text("Original listing, \(ExploreCardDrill.host(link) ?? venue)"))
                            .buttonStyle(.glassProminent)
                            .accessibilityIdentifier("source.open-listing")
                            .accessibilityHint(Text("Opens \(item.source) in the browser."))
                        } else {
                            Text("No original listing link is recorded.").font(.body).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityIdentifier("source.content")
            .navigationTitle("Listing source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

/// Clock door: the close on the wall clock, to the second, and its bid count.
struct ExploreClockSheet: View {
    let item: ExploreFeedItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VehiclePopupIdentity(item: item)
                    if let ends = item.endsAt {
                        VStack(alignment: .leading, spacing: 12) {
                            if item.liveStatusUnavailable {
                                EvidenceSheetHeader(eyebrow: "Auction clock", title: "Status unavailable")
                                    .accessibilityElement(children: .combine)
                                    #if DEBUG
                                    .onAppear { if FixtureBackend.isActive { FixtureBackend.clockUnavailable.record() } }
                                    #endif
                            } else {
                                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                    // One combined element, as the old "Remaining" drill line was:
                                    // the remaining time and its state ("Closing", "1m 05s") are a
                                    // single reading, and accessibility finds them together.
                                    EvidenceSheetHeader(eyebrow: "Time remaining",
                                                        title: ExploreCardDrill.preciseRemaining(ends, now: ServerClock.now(ctx.date)))
                                        .accessibilityElement(children: .combine)
                                        .monospacedDigit()
                                }
                            }
                            drillLine(item.liveStatusUnavailable ? "Last recorded close" : "Scheduled close", ExploreCardDrill.absolute(ends))
                            Text("Your local time. Late bids may extend the auction.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else {
                        EvidenceSheetHeader(eyebrow: "Auction clock", title: "Close time not recorded")
                    }
                    // The lot's own reader, or nothing. vehicle_pulse carries a vehicle-level
                    // counter, not an auction-episode count. It cannot qualify this listing.
                    drillLine("Bid count", item.bidCount.map(String.init) ?? (item.noBidsYet ? "0" : "Unavailable for this listing"))
                    if let url = WebLink.url(item.link?.absoluteString) {
                        Link(destination: url) {
                            Label("Open auction", systemImage: "arrow.up.right.square")
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.glass)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityIdentifier("clock.content")
            .navigationTitle("Auction clock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Bid door: the Market board's own bid reading for this lot, without the bid line the card already shows.
struct ExploreBidSheet: View {
    let lot: LiveAuction
    @State private var estimate: FinishEstimate?

    var body: some View {
        HeatReadingSheet(lot: lot, heat: nil, finishEstimate: estimate, now: Date(), showsCurrentBid: false)
            .task {
                // The same board read the Market tab makes; a miss leaves the estimate out.
                estimate = await FinishBoard.fetch()?.byId[lot.id]
            }
    }
}

/// The same subject stays visible while a person inspects its listing or auction clock.
/// Artwork comes from the current identity binding; the listing title is never used to guess a mark.
struct VehiclePopupIdentity: View {
    let item: ExploreFeedItem
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VehicleIdentityArtworkReader(subject: item.cardSubject) { artwork in
            VStack(alignment: .leading, spacing: 12) {
                if dynamicTypeSize.isAccessibilitySize {
                    identity(artwork)
                } else {
                    HStack(alignment: .center, spacing: 16) {
                        if let image = item.image, let url = NukeImage.thumb(image, width: 320) {
                            CachedAsyncImage(url: url, maxPixel: 320) { image in
                                image.resizable().scaledToFit()
                            } placeholder: { Color.clear }
                            .frame(width: 96, height: 72)
                            .accessibilityHidden(true)
                        }
                        identity(artwork)
                    }
                }
                if artwork.make?.sourceURL != nil || artwork.model?.sourceURL != nil {
                    DisclosureGroup("Identity artwork sources") {
                        VStack(alignment: .leading, spacing: 8) {
                            if let mark = artwork.make, let url = mark.sourceURL {
                                Link("Make reference", destination: url).frame(minHeight: 44)
                            }
                            if let mark = artwork.model, let url = mark.sourceURL {
                                Link("Model reference", destination: url).frame(minHeight: 44)
                            }
                            Text("Reference artwork identifies the make or model. It does not establish which badges are fitted to this vehicle.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .font(.footnote)
                }
            }
        }
        .accessibilityIdentifier("popup.vehicle-identity")
    }

    private func identity(_ artwork: VehicleIdentityArtwork) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let year = item.year { Text(String(year)).font(.subheadline).foregroundStyle(.secondary) }
            if let make = NukeDisplay.text(item.make) {
                MakeIdentityView(make: make, year: item.year, height: 22, maxWidth: 210,
                                 artwork: artwork.make, allowsBundledFallback: artwork.allowsBundledMake)
            }
            if let model = NukeDisplay.text(item.model) {
                VehicleModelIdentityView(model: model, artwork: item.cardSubject.model == model ? artwork.model : nil, height: 30, maxWidth: 240)
                    .font(.headline)
            } else {
                Text(item.title).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private func drillLine(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        Text(value).font(.body).fixedSize(horizontal: false, vertical: true)
    }
    .padding(.vertical, 2)
    .accessibilityElement(children: .combine)
}
