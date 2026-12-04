// VehicleEraMark.swift — which lettering a car's make, model or trim draws, by the car's year.
//
// The owner, 2026-12-04, on a 1965 Impala wearing the modern Chevrolet wordmark: "it violates the era
// chevrolet asset visual". The order is: a dated mark from `vehicle_identity_marks` that has a source and
// whose years cover the car's year; else the bundled wordmark, only when the catalogue says it applies to
// that year; else the name as text. Whatever is drawn is one ink, the title's own, never the brand's colour.
//
// A dated mark is drawn only when it is source-backed: the row is a public reference (`public_reference`)
// and was made from a retained source (`source_asset_id`, or a `vehicle_identity_mark_assets` row). Most of
// the ledger is hand-typed SVG with neither (`vetted` does not say otherwise), and those rows are never drawn,
// so text is the usual answer for an old car until its lettering is made.

import SwiftUI

/// What one make, model or trim draws for one car.
enum VehicleEraLettering: Equatable {
    /// A source-backed mark whose years cover the car's year, and the cut-out image of it.
    case ledger(VehicleIdentityMark, image: URL)
    /// The make's bundled wordmark.
    case bundled(String)
    /// The name as text.
    case text(String)
}

enum VehicleEraMarks {
    /// One mark a reader returned for the car, with the cut-out the artwork reader holds for it, if any.
    struct Candidate: Equatable {
        let mark: VehicleIdentityMark
        let image: URL?
    }

    /// The one place that asks whether the bundled wordmark belongs on a car of this year. The catalogue
    /// states no years yet, so it cannot say its wordmark applies to any dated car, and a dated car prints the
    /// make's name ("unknown" is the answer, not the modern mark). When `MakeWordmarkCatalogue.entry(for:year:)`
    /// lands, the dated line below becomes `entry(for: make, year: year) != nil`: that is the whole switch.
    static func bundledWordmarkApplies(make: String, year: Int?) -> Bool {
        guard year == nil else { return false }
        return MakeWordmarkCatalogue.entry(for: make) != nil
    }

    /// The gate. `resolve_vehicle_identity_marks` returns every vetted row whether or not it has a source, so
    /// the rows are filtered here: a public reference, made from a source, whose years cover the car's year.
    /// A car with no year has no era, so no dated mark covers it.
    static func mayDraw(_ mark: VehicleIdentityMark, year: Int?, hasAssetRow: Bool) -> Bool {
        guard mark.publicReference, mark.sourceAssetId != nil || hasAssetRow, let year else { return false }
        return mark.yearStart <= year && year <= mark.yearEnd
    }

    /// Every mark the two readers hold for one car: the resolver's rows, and the rows `vehicle_identity_artwork`
    /// selected for the car's year, make and model. An image is a cut-out with transparency (a raster PNG);
    /// a photograph of the source is not a mark.
    static func candidates(marks: [VehicleIdentityMark], artwork: IdentityArtworkRead?) -> [Candidate] {
        func cutOut(_ asset: IdentityArtworkAsset?) -> URL? {
            guard let asset, asset.asset_kind == "raster", asset.mime_type == "image/png" else { return nil }
            return asset.imageURL
        }
        var out: [Candidate] = (artwork?.roles ?? []).compactMap { role in
            guard let mark = role.selected?.catalogue else { return nil }
            return Candidate(mark: mark, image: cutOut(role.selected?.asset))
        }
        for mark in marks where !out.contains(where: { $0.mark.id == mark.id }) {
            let assets = artwork?.marks.first { $0.identity_mark_id == mark.id }?.assets ?? []
            out.append(Candidate(mark: mark, image: assets.lazy.compactMap(cutOut).first))
        }
        return out
    }

    private static func same(_ a: String?, _ b: String?) -> Bool {
        guard let a = a?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty,
              let b = b?.trimmingCharacters(in: .whitespacesAndNewlines), !b.isEmpty else { return false }
        return a.caseInsensitiveCompare(b) == .orderedSame
    }

    /// Of the marks that pass the gate and can be drawn: the narrowest span of years, then the later start,
    /// then the id, so two rows that both cover a year always resolve the same way.
    private static func pick(_ candidates: [Candidate], year: Int?, where keep: (VehicleIdentityMark) -> Bool)
        -> (mark: VehicleIdentityMark, image: URL)? {
        candidates
            .compactMap { c -> (mark: VehicleIdentityMark, image: URL)? in
                guard let image = c.image, keep(c.mark), mayDraw(c.mark, year: year, hasAssetRow: true) else { return nil }
                return (c.mark, image)
            }
            .min { a, b in
                let (sa, sb) = (a.mark.yearEnd - a.mark.yearStart, b.mark.yearEnd - b.mark.yearStart)
                if sa != sb { return sa < sb }
                if a.mark.yearStart != b.mark.yearStart { return a.mark.yearStart > b.mark.yearStart }
                return a.mark.id < b.mark.id
            }
    }

    /// The make's lettering, in the order above.
    static func makeLettering(make: String, year: Int?, candidates: [Candidate],
                              bundledApplies: (String, Int?) -> Bool = VehicleEraMarks.bundledWordmarkApplies) -> VehicleEraLettering {
        if let hit = pick(candidates, year: year, where: { $0.markKind == "marque_emblem" && same($0.brand, make) }) {
            return .ledger(hit.mark, image: hit.image)
        }
        if bundledApplies(make, year) { return .bundled(make) }
        return .text(make)
    }

    /// A model, series or trim chip: its own mark when that passes the gate, else the mark of the same kind the
    /// artwork reader selected for this car, else the word.
    static func chipLettering(mark: VehicleIdentityMark?, label: String, year: Int?, candidates: [Candidate]) -> VehicleEraLettering {
        guard let mark else { return .text(label) }
        if let own = pick(candidates, year: year, where: { $0.id == mark.id }) { return .ledger(own.mark, image: own.image) }
        if let kin = pick(candidates, year: year, where: {
            $0.markKind == mark.markKind && same($0.brand, mark.brand) && (same($0.family, mark.family) || same($0.displayLabel, label))
        }) { return .ledger(kin.mark, image: kin.image) }
        return .text(label)
    }
}

/// Any mark in one ink: the view's own pixels become a mask over the foreground style, so a wordmark bundled
/// in its brand colour prints in the title's colour.
struct SingleInkMark<Mark: View>: View {
    @ViewBuilder var mark: Mark

    var body: some View {
        // The mask is drawn opaque, so the ink's own opacity is applied once, not twice.
        mark.hidden().overlay { Rectangle().fill(.foreground).mask { mark.foregroundStyle(.black) } }
    }
}

/// One lettering, drawn in the ink of wherever it sits: the dated mark's cut-out, the bundled wordmark, or the word.
struct VehicleEraLetteringView: View {
    let lettering: VehicleEraLettering
    var height: CGFloat = 22
    var maxWidth: CGFloat = 150

    var body: some View {
        switch lettering {
        case .ledger(let mark, let image):
            // The cut-out is transparent around the lettering, so a template draw is the lettering in one ink.
            // The word holds the place until the image is in, and stays if it never arrives.
            CachedAsyncImage(url: image, maxPixel: 600) { loaded in
                loaded.renderingMode(.template).resizable().scaledToFit()
                    .frame(maxWidth: maxWidth).frame(height: height)
            } placeholder: {
                Text(mark.displayLabel).lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(mark.displayLabel)
        case .bundled(let make):
            SingleInkMark { MakeIdentityView(make: make, height: height, maxWidth: maxWidth) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(make)
        case .text(let word):
            // No line limit here: the title sets its own, and a chip prints its word whole.
            Text(word)
        }
    }
}
