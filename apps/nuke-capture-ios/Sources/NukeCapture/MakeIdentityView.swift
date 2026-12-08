// Attributed make lettering from the same catalogue as the web's MakeIdentity.
// Regenerate assets/provenance with scripts/generate_make_wordmarks.py; no network or WebView.
//
// A mark is drawn as a chrome mask (MarkFinish.swift), never in its own colours: the catalogue's `rendering` value
// no longer selects brand colour. A dated car gets a mark only when that wordmark is known to have been in use by
// its model year (make-wordmark-eras.json); otherwise the make prints as its name.
import SwiftUI
import UIKit

struct MakeIdentityView: View {
    let make: String
    /// The car's model year, when the mark is printed for one car. Nil for pickers and maps, which are not dated.
    var year: Int? = nil
    var height: CGFloat = 18
    var maxWidth: CGFloat = 140
    var artwork: VehicleIdentityArtwork.Mark?
    var allowsBundledFallback: Bool

    init(make: String, year: Int? = nil, height: CGFloat = 18, maxWidth: CGFloat = 140,
         artwork: VehicleIdentityArtwork.Mark? = nil, allowsBundledFallback: Bool = true) {
        self.make = make; self.year = year; self.height = height; self.maxWidth = maxWidth
        self.artwork = artwork
        self.allowsBundledFallback = allowsBundledFallback
    }

    private var label: String {
        let trimmed = make.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Make unrecorded" : trimmed
    }

    @Environment(\.markGround) private var ground

    private var entry: MakeWordmarkCatalogue.Entry? {
        if let year { return MakeWordmarkCatalogue.entry(for: make, year: year) }
        return MakeWordmarkCatalogue.entry(for: make)
    }

    /// Every bundled mark is a mask. The catalogue's "original" marks are one-colour wordmarks in the make's brand
    /// colour; that colour is not printed.
    static func renderingMode(for entry: MakeWordmarkCatalogue.Entry) -> Image.TemplateRenderingMode { .template }

    var body: some View {
        Group {
            if let artwork, artwork.names(label) {
                VehicleIdentityMarkView(mark: artwork, height: height, maxWidth: maxWidth) {
                    Text(label).lineLimit(1).minimumScaleFactor(0.5)
                }
            } else if allowsBundledFallback, let entry, UIImage(named: entry.asset) != nil {
                // The mark's own strokes and spaces decide whether it is drawn at this size (MarkFinishRule.form).
                let geometry = MarkGeometry.of(key: entry.key, asset: entry.asset)
                switch MarkFinishRule.form(thinStroke: geometry?.thinStroke, thinGap: geometry?.thinGap,
                                           aspect: entry.aspectRatio, textWidth: MarkFinishRule.textWidth(label),
                                           height: height, maxWidth: maxWidth, ground: ground) {
                case .vector(let drawn):
                    MarkChrome(asset: entry.asset, height: drawn, lines: geometry?.lines ?? [])
                        .frame(maxWidth: min(maxWidth, height * entry.aspectRatio), alignment: .leading)
                        .frame(height: height, alignment: .leading)
                case .chromeText(let size):
                    MarkChrome(text: label, size: size).frame(height: height, alignment: .leading)
                case .plainText:
                    Text(label).lineLimit(1).minimumScaleFactor(0.5)
                }
            } else {
                // A make with no wordmark asset, or none for this car's year, prints its name whole: it scales into
                // the mark's width, never cut.
                Text(label).lineLimit(1).minimumScaleFactor(0.5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

// One bundled registry for every consumer; additions need no view-specific brand list.
enum MakeWordmarkCatalogue {
    struct Entry: Decodable {
        let key: String
        let asset: String
        let rendering: String
        let aspectRatio: CGFloat
        /// The make's own name from the bundled catalogue, when present.
        let brand: String?
    }
    private struct Catalogue: Decodable {
        let aliases: [String: String]
        let makes: [Entry]
    }
    private static let catalogue: Catalogue? = {
        guard let url = Bundle.main.url(forResource: "make-wordmarks", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Catalogue.self, from: data)
    }()
    private static let entries = Dictionary((catalogue?.makes ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })

    static func entry(for make: String) -> Entry? {
        let key = make.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: "-")
        return entries[catalogue?.aliases[key] ?? key]
    }

    /// Every bundled wordmark, in catalogue order, for pickers that show real marks only.
    static var allEntries: [Entry] { catalogue?.makes ?? [] }

    // MARK: Era

    /// The first model year a bundled wordmark applies to, with the page that says so (make-wordmark-eras.json,
    /// kept by hand beside the generated catalogue). A make with no cited year has no row.
    struct Era: Decodable, Equatable {
        let firstYear: Int?
        let source: String?
        let basis: String?
    }
    private struct Eras: Decodable { let eras: [String: Era] }
    private static let eras: [String: Era] = {
        guard let url = Bundle.main.url(forResource: "make-wordmark-eras", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode(Eras.self, from: data))?.eras ?? [:]
    }()

    /// The cited era of a make's bundled wordmark, if any.
    static func era(for make: String) -> Era? { entry(for: make).flatMap { eras[$0.key] } }

    /// The bundled mark for a car of this model year: only when the wordmark's first year is cited and is at or
    /// before the car's year. An older car, or a wordmark with no cited year, gets nil and prints the make's name.
    static func entry(for make: String, year: Int) -> Entry? {
        guard let entry = entry(for: make) else { return nil }
        return applies(firstYear: eras[entry.key]?.firstYear, to: year) ? entry : nil
    }

    static func applies(firstYear: Int?, to year: Int) -> Bool {
        guard let firstYear else { return false }
        return firstYear <= year
    }
}
