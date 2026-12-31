// CardCounty.swift — the card's location door: the car's county on a small map, and that county's numbers.
//
// Skylar, 2026-12-04: tapping the location on a card "should open a small map of that county with that county's
// analytics". One read, `card_county(p_vehicle_id)` (anon): the county the listing places the car in (a photo's GPS gives
// the county only, never its ZIP), and the county's card_county_stats rows, folded every 6 hours by card_county_fold_run
// (cron card-county-fold): located public cars, sales of the last 365 days (count, p25 / p50 / p75 of the winning bid or
// hammer), the board's live lots and asks there, for every make and for the car's make, and located cars per ZIP.
// The shapes are the ones the market map draws: the county from the bundled county file, its ZIPs from Nuke's storage
// (CountyZIPGeometry). The phone shades and places; it computes no figure.

import MapKit
import SwiftUI

/// One card_county_stats row as card_county returns it.
struct CardCountyStats: Decodable, Equatable {
    let located: Int
    let sold_12m: Int
    let sold_p25: Double?
    let sold_p50: Double?
    let sold_p75: Double?
    let live_now: Int
    let asks_now: Int
    let zips: [String: Int]?
    let folded_at: String?
}

/// card_county(p_vehicle_id).
struct CardCountyRead: Decodable, Equatable {
    let vehicle_id: String?
    let county_fips: String?
    let county_name: String?
    let region_code: String?
    let zip: String?
    let located_by: String?
    let located_kind: String?
    let located_at: String?
    let make: String?
    let all_makes: CardCountyStats?
    let same_make: CardCountyStats?

    /// "Erie County, NY"; "Orleans Parish, LA" and the like keep their own word when the name carries it.
    var title: String? {
        guard let name = county_name, !name.isEmpty else { return nil }
        let words = ["county", "parish", "borough", "census area", "municipality", "city"]
        let named = words.contains { name.lowercased().hasSuffix($0) } ? name : name + " County"
        return [named, region_code].compactMap { $0 }.joined(separator: ", ")
    }

    /// The band the card's price is set against: the car's make when it has five sales or more, else every make.
    var band: (label: String, stats: CardCountyStats)? {
        if let m = same_make, m.sold_12m >= 5, m.sold_p25 != nil, m.sold_p75 != nil {
            return ((make ?? "Same make") + " sales", m)
        }
        if let a = all_makes, a.sold_12m >= 5, a.sold_p25 != nil, a.sold_p75 != nil { return ("Sales, every make", a) }
        return nil
    }

    static func read(_ vehicleId: UUID) async throws -> CardCountyRead {
        try await SupabaseService.client
            .rpc("card_county", params: ["p_vehicle_id": vehicleId.uuidString.lowercased()])
            .execute().value
    }
}

enum CardCountyFormat {
    static func money(_ v: Double?) -> String {
        guard let v else { return "–" }
        if v >= 1_000_000 { return "$" + (v / 1_000_000).formatted(.number.precision(.fractionLength(0...1))) + "M" }
        if v >= 10_000 { return "$" + (v / 1_000).formatted(.number.precision(.fractionLength(0))) + "k" }
        return v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }

    static func count(_ n: Int?) -> String { n.map { $0.formatted() } ?? "–" }

    /// "folded 2h ago"
    static func age(_ iso: String?, now: Date = Date()) -> String? {
        guard let iso, let d = ISO8601DateFormatter.flexible(iso) else { return nil }
        let m = max(0, Int(now.timeIntervalSince(d) / 60))
        if m < 60 { return "\(m)m ago" }
        if m < 48 * 60 { return "\(m / 60)h ago" }
        return "\(m / 1440)d ago"
    }

    /// Fill for a ZIP by how many located cars it holds, against the county's busiest ZIP: a square root so one
    /// crowded ZIP does not leave every other one blank.
    static func shade(_ n: Int, max top: Int) -> Double {
        guard top > 0, n > 0 else { return 0 }
        return 0.08 + 0.5 * (Double(n) / Double(top)).squareRoot()
    }
}

/// The location door's sheet.
struct CardCountySheet: View {
    let item: ExploreFeedItem
    @Environment(\.dismiss) private var dismiss
    @State private var read: CardCountyRead?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NukeSpace.lg) {
                    if let read, read.county_fips != nil {
                        CardCountyMap(read: read)
                            .frame(height: 230)
                            .clipShape(RoundedRectangle(cornerRadius: NukeRadius.card, style: .continuous))
                        CardCountyNumbers(read: read, item: item)
                    } else if read != nil || failed {
                        VStack(alignment: .leading, spacing: NukeSpace.sm) {
                            Label(item.location ?? "Location not recorded", systemImage: "mappin.and.ellipse")
                                .font(.headline)
                            Text(failed ? "The county could not be read. Pull the feed to try again."
                                        : "No county is recorded for this car yet: the listing gives no place a county can be keyed from.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("card-county-absent")
                    } else {
                        NukeSkeletonBlock(height: 230)
                        NukeSkeletonBlock(height: 120)
                    }
                }
                .padding(NukeSpace.lg)
            }
            .navigationTitle(read?.title ?? item.location ?? "Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task {
            guard let id = item.vehicleId else { failed = true; return }
            do { read = try await CardCountyRead.read(id) } catch { failed = true }
        }
        .accessibilityIdentifier("card-county-sheet")
    }
}

/// The county outline, its ZIPs shaded by located cars, and the car's ZIP drawn heavier with its pin.
struct CardCountyMap: View {
    let read: CardCountyRead
    @State private var outline: [MKPolygon] = []
    @State private var zips: [(zip: String, polygon: MKPolygon)] = []
    @State private var pin: CLLocationCoordinate2D?
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        let counts = read.all_makes?.zips ?? [:]
        let top = counts.values.max() ?? 0
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            ForEach(Array(zips.enumerated()), id: \.offset) { _, z in
                let mine = z.zip == read.zip
                MapPolygon(z.polygon)
                    .foregroundStyle(Color.accentColor.opacity(CardCountyFormat.shade(counts[z.zip] ?? 0, max: top)))
                    .stroke(mine ? Color.primary : Color.accentColor.opacity(0.25), lineWidth: mine ? 2 : 0.5)
            }
            ForEach(Array(outline.enumerated()), id: \.offset) { _, p in
                MapPolygon(p).foregroundStyle(.clear).stroke(Color.accentColor, lineWidth: 1.5)
            }
            if let pin {
                Annotation(read.zip ?? "", coordinate: pin, anchor: .bottom) {
                    Image(systemName: "car.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(Color.accentColor, in: Circle())
                        .accessibilityLabel(Text("This car, ZIP \(read.zip ?? "")"))
                }
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .accessibilityIdentifier("card-county-map")
        .task(id: read.county_fips) { await load() }
    }

    private func load() async {
        guard let fips = read.county_fips else { return }
        guard let county = try? CountyZIPGeometry.county(fips) else { return }
        outline = county.outline.flatMap(Self.polygons)
        position = .rect(county.bounds.insetBy(dx: -county.bounds.width * 0.08, dy: -county.bounds.height * 0.08))
        if let areas = try? await county.areas(fips: fips) {
            zips = areas.overlays.flatMap { o in Self.polygons(o).map { ((o as? MKShape)?.title ?? "", $0) } }
            pin = areas.labels.first { $0.zip == read.zip }?.coordinate
        }
    }

    static func polygons(_ shape: MKOverlay) -> [MKPolygon] {
        if let p = shape as? MKPolygon { return [p] }
        if let m = shape as? MKMultiPolygon { return m.polygons }
        return []
    }
}

/// The county's numbers: every make beside the car's make, the car's price against the county's sales, and the source.
struct CardCountyNumbers: View {
    let read: CardCountyRead
    let item: ExploreFeedItem

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            if let all = read.all_makes {
                if let band = read.band, item.currency == "USD", let amount = item.amount, amount > 0 {
                    CardCountyBand(label: band.label, stats: band.stats, amount: amount, amountLabel: item.amountLabel)
                }
                grid(all: all, make: read.same_make)
            } else {
                Text("This county's numbers are being folded; card-county-fold refreshes each county every 6 hours.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("card-county-pending")
            }
            Text(source)
                .font(.caption2).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("card-county-numbers")
    }

    private func grid(all: CardCountyStats, make: CardCountyStats?) -> some View {
        let makeName = read.make ?? "This make"
        let rows: [(String, String, String?)] = [
            ("Cars located", CardCountyFormat.count(all.located), make.map { CardCountyFormat.count($0.located) }),
            ("Sold, 12 months", CardCountyFormat.count(all.sold_12m), make.map { CardCountyFormat.count($0.sold_12m) }),
            ("Median sale", CardCountyFormat.money(all.sold_p50), make.map { CardCountyFormat.money($0.sold_p50) }),
            ("Middle half", range(all), make.map(range)),
            ("Live now", CardCountyFormat.count(all.live_now), make.map { CardCountyFormat.count($0.live_now) }),
            ("For sale now", CardCountyFormat.count(all.asks_now), make.map { CardCountyFormat.count($0.asks_now) }),
        ]
        return Grid(alignment: .leading, horizontalSpacing: NukeSpace.md, verticalSpacing: NukeSpace.sm) {
            GridRow {
                Text("")
                Text("Every make").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .gridColumnAlignment(.trailing)
                Text(makeName).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                    .gridColumnAlignment(.trailing)
            }
            Divider()
            ForEach(rows, id: \.0) { r in
                GridRow {
                    Text(r.0).font(.subheadline).foregroundStyle(.secondary)
                    Text(r.1).font(.subheadline.monospacedDigit().weight(.semibold))
                    Text(r.2 ?? "–").font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(r.2 == nil ? .tertiary : .primary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(NukeSpace.md)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: NukeRadius.card, style: .continuous))
    }

    private func range(_ s: CardCountyStats) -> String {
        guard s.sold_p25 != nil, s.sold_p75 != nil else { return "–" }
        return CardCountyFormat.money(s.sold_p25) + "–" + CardCountyFormat.money(s.sold_p75)
    }

    private var source: String {
        let place = read.located_kind == "exif" ? "photo GPS (county only)" : "the listing's location"
        let by = read.located_by.map { " (\($0))" } ?? ""
        let age = CardCountyFormat.age(read.all_makes?.folded_at).map { " · folded \($0)" } ?? ""
        return "County from \(place)\(by). Sales: auction results, winning bid or hammer, last 365 days. "
            + "Live and for sale: the cards on the board now\(age)."
    }
}

/// The car's price on the county's middle half of sales: the band p25–p75, its median tick, and the car's mark.
struct CardCountyBand: View {
    let label: String
    let stats: CardCountyStats
    let amount: Double
    let amountLabel: String

    var body: some View {
        let lo = stats.sold_p25 ?? amount, hi = stats.sold_p75 ?? amount
        let a = min(lo, amount) * 0.85, b = max(hi, amount) * 1.15
        let x: (Double, CGFloat) -> CGFloat = { v, w in CGFloat((v - a) / max(b - a, 1)) * w }
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(label) here, 12 months").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("\(stats.sold_12m) sold").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.15)).frame(height: 8)
                    Capsule().fill(Color.accentColor.opacity(0.45))
                        .frame(width: max(2, x(hi, w) - x(lo, w)), height: 8).offset(x: x(lo, w))
                    if let p50 = stats.sold_p50 {
                        Rectangle().fill(Color.accentColor).frame(width: 2, height: 14).offset(x: x(p50, w) - 1)
                    }
                    Circle().fill(Color.primary).frame(width: 12, height: 12)
                        .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                        .offset(x: min(max(x(amount, w) - 6, 0), w - 12))
                }
                .frame(height: 16)
            }
            .frame(height: 16)
            HStack {
                Text(CardCountyFormat.money(stats.sold_p25)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Text("\(amountLabel) \(CardCountyFormat.money(amount))").font(.caption.weight(.semibold).monospacedDigit())
                Spacer()
                Text(CardCountyFormat.money(stats.sold_p75)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(NukeSpace.md)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: NukeRadius.card, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("card-county-band")
    }
}
