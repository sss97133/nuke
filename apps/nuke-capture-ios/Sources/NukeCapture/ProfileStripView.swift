// ProfileStripView.swift — the vehicle header's document, rendered through the app's one primitive.
//
// The web's ProfileHeader renders `vehicle_profile_read`'s ProfileDocument with the kit: the
// masthead's one headline price as a Claim, then the strip of recorded facts with its coverage.
// This is the same header on the phone. Every value goes through RootedValueView (the trust
// ladder every row in the app already speaks), every clock prints the way the kit prints it, and
// the strip ends with its denominator: how many of its facts are attributed, as of when. Nothing
// here reads a table; the document is the only input, so the phone cannot show a fact the
// database did not hand it for this viewer.

import SwiftUI
import Supabase

/// Additive lot & broadcast provenance enriched from `auction_events` / `vehicle_events` (`ProfileHeader.tsx` #1823).
struct LotProvenance: Equatable {
    var sourceUrl: String?
    var lotNumber: String?
    var auctionName: String?
    var observedAt: String?
    var videoUrl: String?
    var startSeconds: Int?
    var endSeconds: Int?
}

/// Vetted, period-correct factory marque emblem, series badge, trim plate, or model script (`public.resolve_vehicle_identity_marks`).
struct VehicleIdentityMark: Decodable, Identifiable, Equatable {
    let id: String
    let brand: String
    let family: String?
    let seriesCode: String?
    let trimPackage: String?
    let bodyStyle: String?
    let yearStart: Int
    let yearEnd: Int
    let markKind: String
    let displayLabel: String
    let subLabel: String?
    let rpoCode: String?
    let fenderPlacement: String?
    let typographyStyle: String?
    let borderTreatment: String?
    let primaryColor: String?
    let secondaryColor: String?
    let accentColor: String?
    let svgMarkup: String
    let provenanceNote: String
    let vetted: Bool
    /// The mark is a public reference (`public_reference`), and the source asset it was made from
    /// (`source_asset_id`). Hand-typed rows carry neither; VehicleEraMarks draws only marks that have a source.
    let publicReference: Bool
    let sourceAssetId: String?

    private enum CodingKeys: String, CodingKey {
        case id, brand, family, vetted
        case seriesCode, series_code
        case trimPackage, trim_package
        case bodyStyle, body_style
        case yearStart, year_start
        case markKind, mark_kind
        case yearEnd, year_end
        case displayLabel, display_label
        case subLabel, sub_label
        case rpoCode, rpo_code
        case fenderPlacement, fender_placement
        case typographyStyle, typography_style
        case borderTreatment, border_treatment
        case primaryColor, primary_color
        case secondaryColor, secondary_color
        case accentColor, accent_color
        case svgMarkup, svg_markup
        case provenanceNote, provenance_note
        case publicReference, public_reference
        case sourceAssetId, source_asset_id
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let brandVal = (try? c.decode(String.self, forKey: .brand)) ?? ""
        let famVal = try? c.decodeIfPresent(String.self, forKey: .family)
        let seriesVal = (try? c.decodeIfPresent(String.self, forKey: .series_code))
            ?? (try? c.decodeIfPresent(String.self, forKey: .seriesCode))
        let trimVal = (try? c.decodeIfPresent(String.self, forKey: .trim_package))
            ?? (try? c.decodeIfPresent(String.self, forKey: .trimPackage))
        let bodyVal = (try? c.decodeIfPresent(String.self, forKey: .body_style))
            ?? (try? c.decodeIfPresent(String.self, forKey: .bodyStyle))
        let yStart = (try? c.decodeIfPresent(Int.self, forKey: .year_start))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .yearStart))
            ?? 1900
        let yEnd = (try? c.decodeIfPresent(Int.self, forKey: .year_end))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .yearEnd))
            ?? 2035
        let kindVal = (try? c.decodeIfPresent(String.self, forKey: .mark_kind))
            ?? (try? c.decodeIfPresent(String.self, forKey: .markKind))
            ?? "marque_emblem"
        let labelVal = (try? c.decodeIfPresent(String.self, forKey: .display_label))
            ?? (try? c.decodeIfPresent(String.self, forKey: .displayLabel))
            ?? brandVal

        self.id = (try? c.decodeIfPresent(String.self, forKey: .id))
            ?? "\(brandVal.lowercased())|\(famVal?.lowercased() ?? "")|\(seriesVal?.lowercased() ?? "")|\(trimVal?.lowercased() ?? "")|\(bodyVal?.lowercased() ?? "")|\(yStart)|\(yEnd)|\(kindVal)"
        self.brand = brandVal
        self.family = famVal
        self.seriesCode = seriesVal
        self.trimPackage = trimVal
        self.bodyStyle = bodyVal
        self.yearStart = yStart
        self.yearEnd = yEnd
        self.markKind = kindVal
        self.displayLabel = labelVal
        self.subLabel = (try? c.decodeIfPresent(String.self, forKey: .sub_label))
            ?? (try? c.decodeIfPresent(String.self, forKey: .subLabel))
        self.rpoCode = (try? c.decodeIfPresent(String.self, forKey: .rpo_code))
            ?? (try? c.decodeIfPresent(String.self, forKey: .rpoCode))
        self.fenderPlacement = (try? c.decodeIfPresent(String.self, forKey: .fender_placement))
            ?? (try? c.decodeIfPresent(String.self, forKey: .fenderPlacement))
        self.typographyStyle = (try? c.decodeIfPresent(String.self, forKey: .typography_style))
            ?? (try? c.decodeIfPresent(String.self, forKey: .typographyStyle))
        self.borderTreatment = (try? c.decodeIfPresent(String.self, forKey: .border_treatment))
            ?? (try? c.decodeIfPresent(String.self, forKey: .borderTreatment))
        self.primaryColor = (try? c.decodeIfPresent(String.self, forKey: .primary_color))
            ?? (try? c.decodeIfPresent(String.self, forKey: .primaryColor))
        self.secondaryColor = (try? c.decodeIfPresent(String.self, forKey: .secondary_color))
            ?? (try? c.decodeIfPresent(String.self, forKey: .secondaryColor))
        self.accentColor = (try? c.decodeIfPresent(String.self, forKey: .accent_color))
            ?? (try? c.decodeIfPresent(String.self, forKey: .accentColor))
        self.svgMarkup = (try? c.decodeIfPresent(String.self, forKey: .svg_markup))
            ?? (try? c.decodeIfPresent(String.self, forKey: .svgMarkup))
            ?? ""
        self.provenanceNote = (try? c.decodeIfPresent(String.self, forKey: .provenance_note))
            ?? (try? c.decodeIfPresent(String.self, forKey: .provenanceNote))
            ?? ""
        self.vetted = (try? c.decodeIfPresent(Bool.self, forKey: .vetted)) ?? true
        self.publicReference = ((try? c.decodeIfPresent(Bool.self, forKey: .public_reference))
            ?? (try? c.decodeIfPresent(Bool.self, forKey: .publicReference))) ?? false
        self.sourceAssetId = (try? c.decodeIfPresent(String.self, forKey: .source_asset_id))
            ?? (try? c.decodeIfPresent(String.self, forKey: .sourceAssetId))
    }

    /// Drillable model facet token (`HomePage.tsx`: `mark.trimPackage ?? mark.seriesCode ?? mark.bodyStyle`).
    var targetModel: String? {
        if let t = trimPackage, !t.isEmpty { return t }
        if let s = seriesCode, !s.isEmpty { return s }
        if let b = bodyStyle, !b.isEmpty { return b }
        return nil
    }

    /// Two-digit year range (`'73–'80`), matching `HomePage.tsx`.
    var eraShortLabel: String {
        String(format: "'%02d–'%02d", yearStart % 100, yearEnd % 100)
    }

    var yearRangeLabel: String {
        "\(yearStart)–\(yearEnd)"
    }

    var kindLabel: String {
        switch markKind {
        case "marque_emblem": return "Marque Emblem"
        case "series_badge": return "Series Badge"
        case "trim_badge": return "Trim Badge"
        case "model_wordmark": return "Model Wordmark"
        case "body_silhouette": return "Body Silhouette"
        default: return markKind.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// Calls `public.resolve_vehicle_identity_marks` and applies optional era-window filtering (`eraId = "YYYY-YYYY"`).
    static func resolve(
        brand: String?,
        family: String? = nil,
        year: Int? = nil,
        series: String? = nil,
        trim: String? = nil,
        body: String? = nil,
        eraId: String? = nil
    ) async -> [VehicleIdentityMark] {
        guard let b = brand?.trimmingCharacters(in: .whitespacesAndNewlines), !b.isEmpty else { return [] }
        var params: [String: AnyJSON] = ["p_brand": .string(b)]
        if let f = family?.trimmingCharacters(in: .whitespacesAndNewlines), !f.isEmpty {
            params["p_family"] = .string(f)
        }
        if let y = year {
            params["p_year"] = .integer(y)
        }
        if let s = series?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            params["p_series"] = .string(s)
        }
        if let t = trim?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            params["p_trim"] = .string(t)
        }
        if let bd = body?.trimmingCharacters(in: .whitespacesAndNewlines), !bd.isEmpty {
            params["p_body"] = .string(bd)
        }
        guard let data = try? await SupabaseService.client
            .rpc("resolve_vehicle_identity_marks", params: params)
            .execute()
            .data,
              let decoded = try? JSONDecoder().decode([VehicleIdentityMark].self, from: data)
        else { return [] }

        return filterByEra(decoded, year: year, eraId: eraId)
    }

    static func filterByEra(_ marks: [VehicleIdentityMark], year: Int?, eraId: String?) -> [VehicleIdentityMark] {
        if let y = year {
            return marks.filter { y >= $0.yearStart && y <= $0.yearEnd }
        }
        if let era = eraId?.trimmingCharacters(in: .whitespacesAndNewlines) {
            let parts = era.split(separator: "-")
            if parts.count == 2, let yMin = Int(parts[0]), let yMax = Int(parts[1]) {
                return marks.filter { $0.yearEnd >= yMin && $0.yearStart <= yMax }
            }
        }
        return marks
    }
}

/// Compact HUD chip model rendered in the vehicle profile header strip (`ProfileHeaderBlock`),
/// matching web `VehicleBadgeBar.tsx`.
struct ProfileHeaderHUDChip: Identifiable, Equatable {
    enum Kind: String, Equatable {
        case identityMark = "identity_mark"
        case series = "series"
        case trimFacet = "trim_facet"
        case bodyFacet = "body_facet"
    }

    let id: String
    let kind: Kind
    let prefix: String?
    let label: String
    let subLabel: String?
    let rpoCode: String?
    let mark: VehicleIdentityMark?
    /// The value's status when it is not established (a reading, a claim): printed with it. nil for a recorded value.
    var status: String? = nil

    /// Formatted HUD label matching web `VehicleBadgeBar` (e.g. `"CUSTOM DELUXE 10"` or `"SERIES · C10 (1/2-Ton 2WD)"`).
    var displayText: String {
        if let prefix, !prefix.isEmpty {
            return "\(prefix) · \(label)"
        }
        return label
    }
}

extension ProfileVehicleFacets {
    /// Orthogonal facet HUD chips (`SERIES · ...`, `TRIM · ...`, `BODY · ...`) matching web `VehicleBadgeBar`.
    var hudChips: [ProfileHeaderHUDChip] {
        var chips: [ProfileHeaderHUDChip] = []
        if let series, !series.isEmpty {
            chips.append(ProfileHeaderHUDChip(
                id: "facet:series:\(series)",
                kind: .series,
                prefix: "SERIES",
                label: ProfileVehicleFacets.joinDistinct([series]),
                subLabel: nil,
                rpoCode: nil,
                mark: nil
            ))
        }
        if let trim_facet, !trim_facet.isEmpty {
            chips.append(ProfileHeaderHUDChip(
                id: "facet:trim_facet:\(trim_facet)",
                kind: .trimFacet,
                prefix: "TRIM",
                label: ProfileVehicleFacets.joinDistinct([trim_facet]),
                subLabel: nil,
                rpoCode: nil,
                mark: nil
            ))
        }
        if let body_facet, !body_facet.isEmpty {
            chips.append(ProfileHeaderHUDChip(
                id: "facet:body_facet:\(body_facet)",
                kind: .bodyFacet,
                prefix: "BODY",
                label: ProfileVehicleFacets.joinDistinct([body_facet]),
                subLabel: nil,
                rpoCode: nil,
                mark: nil
            ))
        }
        // A facet whose every word an earlier facet's chip already holds is not a second chip: a trim recorded
        // as the series' own words, or a body of "Coupe" after "Impala SS Coupe", is said once.
        var seen = Set<String>()
        return chips.filter { chip in
            let w = ProfileVehicleFacets.words(chip.label)
            guard !w.isEmpty, !w.allSatisfy(seen.contains) else { return false }
            seen.formUnion(w)
            return true
        }
    }
}

/// A tapped claim awaiting its source sheet.
struct ClaimDrill: Identifiable {
    let title: String
    let claim: Claim
    /// The existing field-provenance drill, when the claim's dimension is a record field.
    let spec: SpecDrill?
    var id: String { title + claim.value.text }
}

/// The header block: identity marks, the recorded configuration and the description. The headline
/// price is not here: it leads the page's first screen (`VehiclePriceHeadline`), stated once.
struct ProfileHeaderBlock: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let vehicleId: String
    let read: ProfileRead
    /// Record rows the configuration table has no token for (VIN, interior), drawn inside the same table so
    /// the screen has one table of the car's facts, not two.
    var extraRows: AnyView? = nil
    /// The auction's measured items (an open lot's counts and estimate, or the reader's auction form items): the
    /// table's first rows, under their own label.
    var auctionRows: AnyView? = nil
    /// The title words above this block that open their own token's line items (year, make, model): the table
    /// does not say such a value again, because its door is up there.
    var titleTokens: [VehicleFirstScreen.TitleToken] = []

    /// Every field opens through the vehicle's router (VehicleDetailView): the data pane beside the card on a
    /// wide window, a pushed page on a compact one. Never a sheet.
    @Environment(\.openVehicleField) private var openField
    @State private var descriptionExpanded = false
    @State private var identityMarks: [VehicleIdentityMark] = []
    @State private var identityArtwork: IdentityArtworkRead?
    @State private var identityVehicleId: String?

    private func open(_ kind: VehicleFieldRoute.Kind) {
        openField?(VehicleFieldRoute(vehicleId: vehicleId, kind: kind))
    }

    /// Builds the ordered HUD chips (`identityMarks` up to 4 + orthogonal `SERIES`, `TRIM`, `BODY` facets)
    /// rendered in the vehicle profile header strip, matching web `VehicleBadgeBar`.
    static func hudChips(read: ProfileRead, runtimeMarks: [VehicleIdentityMark] = []) -> [ProfileHeaderHUDChip] {
        let marks = !runtimeMarks.isEmpty ? runtimeMarks : read.resolvedIdentityMarks
        var chips: [ProfileHeaderHUDChip] = marks.prefix(4).map { mark in
            ProfileHeaderHUDChip(
                id: "mark:\(mark.id)",
                kind: .identityMark,
                prefix: nil,
                label: mark.displayLabel,
                subLabel: mark.eraShortLabel,
                rpoCode: mark.rpoCode,
                mark: mark
            )
        }
        let stated = read.recordedFacets
        chips.append(contentsOf: read.resolvedFacets.hudChips.map { chip in
            var qualified = chip
            let field = token(for: chip.kind)
            // A strip value can be a claim even without a gap. Use its
            // actual lead, e.g. an SUV with no dated source for the body.
            if let field, let head = read.masthead?.tokenItems[field].first(where: \.lead),
               let word = ItemText.valueText(head.value, unit: head.unit), head.status != "conflict" {
                return ProfileHeaderHUDChip(id: chip.id, kind: chip.kind, prefix: chip.prefix,
                                            label: word, subLabel: nil, rpoCode: nil, mark: nil,
                                            status: head.status == "established" ? nil : head.status)
            }
            let direct: String? = switch chip.kind {
            case .series: stated.series
            case .trimFacet: stated.trim
            case .bodyFacet: stated.body
            case .identityMark: nil
            }
            if direct != chip.label { qualified.status = "group" }
            return qualified
        })
        return stating(chips, gaps: read.strip?.gaps ?? [], conflicted: conflictedTokens(read: read))
    }

    /// The header token a facet chip states. A series chip is the model's cohort key, not a token of its own.
    static func token(for kind: ProfileHeaderHUDChip.Kind) -> String? {
        switch kind {
        case .trimFacet: return "trim"
        case .bodyFacet: return "body_style"
        case .identityMark, .series: return nil
        }
    }

    /// One datum, one statement. Where the read lists a chip's token as not established (a gap), the chip does
    /// not print a value of its own: with the gap's lead (a reading, a claim) it prints that value whole with
    /// its status, and without one it is not drawn.
    static func stating(_ chips: [ProfileHeaderHUDChip], gaps: [ProfileSection.Gap],
                        conflicted: Set<String> = []) -> [ProfileHeaderHUDChip] {
        chips.compactMap { chip in
            guard let token = token(for: chip.kind) else { return chip }
            // A token whose items disagree is said by its table row ("Conflicting evidence"), whatever its lead:
            // the chip would print one side and the row it replaces is the warning.
            if conflicted.contains(token) { return nil }
            guard let gap = gaps.first(where: { tokenDimension(for: $0.dimension) == token }) else { return chip }
            guard let lead = gap.lead, let value = ItemText.valueText(lead.value) else { return nil }
            let status = lead.status.flatMap { $0.isEmpty || $0 == "established" ? nil : $0 }
            return ProfileHeaderHUDChip(id: chip.id, kind: chip.kind, prefix: chip.prefix, label: value,
                                        subLabel: nil, rpoCode: nil, mark: nil, status: status)
        }
    }

    /// The header tokens with a conflicting item among their line items (`status == "conflict"`, with or without
    /// a value). The nothing-twice filters never take such a token's row out of the table: a conflict is not
    /// removed by deduplication.
    static func conflictedTokens(read: ProfileRead) -> Set<String> {
        guard let items = read.masthead?.tokenItems else { return [] }
        return Set(items.tokens.filter { token in items[token].contains { $0.status == "conflict" } })
    }

    /// The table's gap rows: the gaps no chip states. A gap whose lead a chip prints is said once, by the chip.
    static func tableGaps(_ strip: ProfileSection.Strip, chips: [ProfileHeaderHUDChip]) -> [ProfileSection.Gap] {
        let stated = Set(chips.compactMap { token(for: $0.kind) })
        return strip.gaps.filter { !stated.contains(tokenDimension(for: $0.dimension)) }
    }

    /// Where a value the table leaves out can still be opened.
    enum Door: Equatable {
        /// The title word for this token: it opens the token's line items.
        case title(String)
        /// A chip that prints the value: it opens its own sheet.
        case chip(String)
    }

    /// A value already on screen: a title word's own text, or a chip's label (or one field of a chip that
    /// joins two).
    static func isOnScreen(_ value: String, titleTokens: [VehicleFirstScreen.TitleToken], chipLabels: [String]) -> Bool {
        let v = ProfileVehicleFacets.words(value)
        guard !v.isEmpty else { return false }
        if titleTokens.contains(where: { ProfileVehicleFacets.words($0.text) == v }) { return true }
        return chipLabels.flatMap { [$0] + $0.components(separatedBy: " · ") }
            .contains { ProfileVehicleFacets.words($0) == v }
    }

    /// The door a table row keeps if the row is left out: the title word of the row's own token, else the chip
    /// that prints the row's value. nil when the value is not on screen, or is on screen with nothing to open.
    /// A row is left out of the table only when this is not nil, so no value loses its evidence by being said once.
    static func door(token: String, value: String, titleTokens: [VehicleFirstScreen.TitleToken],
                     chipLabels: [String]) -> Door? {
        guard isOnScreen(value, titleTokens: titleTokens, chipLabels: chipLabels) else { return nil }
        if titleTokens.contains(where: { $0.dimension == token }) { return .title(token) }
        let v = ProfileVehicleFacets.words(value)
        return chipLabels.first(where: { label in
            ([label] + label.components(separatedBy: " · ")).contains { ProfileVehicleFacets.words($0) == v }
        }).map(Door.chip)
    }

    /// The table's identity rows: the tokens whose value is not already on screen with a door.
    static func tableIdentityTokens(read: ProfileRead, titleTokens: [VehicleFirstScreen.TitleToken], chipLabels: [String]) -> [String] {
        let conflicted = conflictedTokens(read: read)
        return identityTokens(read: read).filter {
            conflicted.contains($0)
                || door(token: $0, value: identityValue($0, read: read).value, titleTokens: titleTokens, chipLabels: chipLabels) == nil
        }
    }

    /// The table's facet rows: the strip's facets whose value is not already on screen with a door.
    static func tableFacets(_ strip: ProfileSection.Strip, titleTokens: [VehicleFirstScreen.TitleToken],
                            chipLabels: [String], conflicted: Set<String> = []) -> [ProfileSection.Facet] {
        strip.facets.filter {
            conflicted.contains(tokenDimension(for: $0.dimension))
                || door(token: tokenDimension(for: $0.dimension), value: $0.label, titleTokens: titleTokens, chipLabels: chipLabels) == nil
        }
    }

    /// The destination chosen by this chip. A trim may open its matching artwork instead of vehicle evidence.
    static func artworkMark(for chip: ProfileHeaderHUDChip, marks: [VehicleIdentityMark]) -> VehicleIdentityMark? {
        if let mark = chip.mark { return mark }
        guard chip.kind == .trimFacet else { return nil }
        return marks.first { $0.trimPackage?.localizedCaseInsensitiveCompare(chip.label) == .orderedSame }
    }

    static func evidenceChips(_ chips: [ProfileHeaderHUDChip], marks: [VehicleIdentityMark]) -> [ProfileHeaderHUDChip] {
        chips.filter { artworkMark(for: $0, marks: marks) == nil }
    }

    /// The recorded-configuration table draws when the strip has a fact, a reading, a gap or an identity token.
    static func drawsStripCard(read: ProfileRead) -> Bool {
        guard let strip = read.strip else { return false }
        return !strip.facets.isEmpty || strip.odometer != nil || !strip.gaps.isEmpty || !identityTokens(read: read).isEmpty
    }

    private var currentMarks: [VehicleIdentityMark] { eraAnswered ? identityMarks : [] }

    private var headerHUDChips: [ProfileHeaderHUDChip] {
        Self.hudChips(read: read, runtimeMarks: currentMarks)
    }

    /// The strip's dimensions map onto record fields the spec table also knows; the
    /// table drops those rows when the strip owns them (state each datum once).
    static func field(for dimension: String) -> String? {
        switch dimension {
        case "series", "series_facet": return "series"
        case "trim", "trim_facet": return "trim"
        case "body_style", "body_facet": return "body_style"
        case "engine": return "engine_size"
        case "transmission": return "transmission"
        case "drivetrain": return "drivetrain"
        default: return nil
        }
    }

    private static func name(for dimension: String) -> String {
        switch dimension {
        case "year": return "Year"
        case "make": return "Make"
        case "model": return "Model"
        case "series", "series_facet": return "Series"
        case "trim", "trim_facet": return "Trim"
        case "body_style", "body_facet": return "Body"
        case "engine": return "Engine"
        case "transmission": return "Transmission"
        case "drivetrain": return "Drivetrain"
        case "location": return "Location"
        default: return dimension.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// The tokens `vehicle_facet_items` reads (the web's TOKEN_DIMENSIONS). A strip dimension the
    /// reader has no token for (series, package) is trim; the engine field is the engine token.
    static let tokenDimensions: [String] = ["year", "make", "model", "trim", "body_style", "engine", "transmission", "drivetrain", "location"]

    static func tokenDimension(for dimension: String) -> String {
        if dimension == "engine_type" || dimension == "engine_size" { return "engine" }
        if dimension == "body_facet" || dimension == "body_style_facet" { return "body_style" }
        return tokenDimensions.contains(dimension) ? dimension : "trim"
    }

    /// Tokens the read carries items for that no strip row or gap already opens (on the web they are
    /// the title's year, make, model and identity variants). Each becomes a header row of its own.
    static func identityTokens(read: ProfileRead) -> [String] {
        guard let items = read.masthead?.tokenItems, !items.isEmpty else { return [] }
        let strip = read.strip
        let covered = Set((strip?.facets.map { tokenDimension(for: $0.dimension) } ?? [])
            + (strip?.gaps.map { tokenDimension(for: $0.dimension) } ?? []))
        let known = tokenDimensions.filter { !items[$0].isEmpty && !covered.contains($0) }
        let others = items.tokens.filter { !tokenDimensions.contains($0) && !items[$0].isEmpty && !covered.contains($0) }
        return known + others
    }

    /// The row's value for an identity token: the reader's headline item, else the masthead's own word.
    static func identityValue(_ token: String, read: ProfileRead) -> (value: String, item: FacetItem?) {
        let items = read.masthead?.tokenItems[token] ?? []
        if let conflict = items.first(where: { $0.status == "conflict" }) {
            return ("Conflicting evidence", conflict)
        }
        if let head = ItemText.headline(items), let v = ItemText.valueText(head.value, unit: head.unit) {
            return (v, head)
        }
        let m = read.masthead
        let fallback: String? = switch token {
        case "year": (m?.year ?? m?.identity_source.year).map(String.init)
        case "make": m?.make ?? m?.identity_source.make
        case "model": m?.model ?? m?.identity_source.model
        default: nil
        }
        return (fallback ?? "Not established", nil)
    }

    private func openToken(_ dimension: String, title: String, claim: Claim? = nil, spec: SpecDrill? = nil) {
        open(.token(TokenDrill(dimension: Self.tokenDimension(for: dimension), title: title, claim: claim, spec: spec)))
    }

    /// True when a strip dimension opens its line items (the read carries them, or location reads them on open).
    private func opensItems(_ dimension: String) -> Bool {
        let token = Self.tokenDimension(for: dimension)
        return token == "location" || !(read.masthead?.tokenItems[token].isEmpty ?? true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !headerHUDChips.isEmpty {
                vehicleBadgeStrip
            }
            // The auction's rows are rows of this table, so the table also draws for them alone when the strip
            // has nothing of its own to state. There is no second card for them.
            let strip = Self.drawsStripCard(read: read) ? read.strip : nil
            if strip != nil || auctionRows != nil {
                let evidenceChips = Self.evidenceChips(headerHUDChips, marks: currentMarks)
                let chipLabels = evidenceChips.map(\.label)
                let tokens = strip == nil ? [] : Self.tableIdentityTokens(read: read, titleTokens: titleTokens, chipLabels: chipLabels)
                let facets = strip.map { Self.tableFacets($0, titleTokens: titleTokens, chipLabels: chipLabels,
                                                          conflicted: Self.conflictedTokens(read: read)) } ?? []
                let gaps = strip.map { Self.tableGaps($0, chips: evidenceChips) } ?? []
                // With every row already said above and nothing else to hold, the table is not drawn.
                if !tokens.isEmpty || !facets.isEmpty || strip?.odometer != nil || !gaps.isEmpty || extraRows != nil || auctionRows != nil {
                    stripCard(strip, tokens: tokens, facets: facets, gaps: gaps)
                }
            }
            if let desc = read.description, !desc.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                descriptionCard(desc)
            }
        }
        .task(id: vehicleId) {
            identityMarks = []
            identityArtwork = nil
            identityVehicleId = nil
            #if DEBUG
            // Screenshot loop: NUKE_DEBUG_TOKEN=<token> opens that token's line items (DEBUG only).
            if let token = ProcessInfo.processInfo.environment["NUKE_DEBUG_TOKEN"], !token.isEmpty {
                let label = read.strip?.facets.first { Self.tokenDimension(for: $0.dimension) == token }?.label ?? Self.name(for: token)
                openToken(token, title: label)
            }
            #endif
            async let art: IdentityArtworkRead? = try? SupabaseService.client
                .rpc("vehicle_identity_artwork", params: ["p_vehicle_id": vehicleId]).execute().value
            await loadIdentityMarks()
            let newArtwork = await art
            guard !Task.isCancelled else { return }
            identityArtwork = newArtwork
            identityVehicleId = vehicleId
            #if DEBUG
            if ProcessInfo.processInfo.environment["NUKE_DEBUG_IDENTITY_MARK"] == "1" {
                if let mark = identityMarks.first(where: { $0.markKind == "trim_badge" }) ?? identityMarks.first {
                    open(.identity(mark))
                }
            }
            #endif
        }
    }

    /// Seeds decoded `identityMarks` from `vehicle_profile_read` when present, and otherwise
    /// resolves vetted era emblems and fender badges from `public.resolve_vehicle_identity_marks`.
    private func loadIdentityMarks() async {
        let embedded = read.resolvedIdentityMarks
        if !embedded.isEmpty {
            identityMarks = embedded
            return
        }
        guard let m = read.masthead else { return }
        let facets = read.resolvedFacets
        let brand = m.make ?? m.identity_source.make
        let family = m.identity_source.normalized_model ?? m.model ?? m.identity_source.model
        let year = m.year ?? m.identity_source.year
        let series = m.identity_source.series ?? facets.series
        let trim = m.identity_source.trim ?? facets.trim_facet
        let body = read.strip?.facets.first(where: { $0.dimension == "body_style" })?.label ?? facets.body_facet
        let resolved = await VehicleIdentityMark.resolve(
            brand: brand,
            family: family,
            year: year,
            series: series,
            trim: trim,
            body: body
        )
        guard !Task.isCancelled else { return }
        identityMarks = resolved
    }

    // The identity row. No heading: the chips are the identity. Every chip is one height and one style (owner,
    // 2026-12-04: the make's chip was a large card beside small ones), and a chip that names something with a
    // mark draws the mark instead of the word.
    @ViewBuilder private var vehicleBadgeStrip: some View {
        VehicleIdentityArtworkReader(subject: .init(vehicleID: vehicleId, year: recordedYear,
                                                    make: recordedMake,
                                                    model: read.masthead?.identity_source.normalized_model ?? read.masthead?.model),
                                     batch: true) { art in
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) { identityButtons(art) }
                } else {
                    // The chips wrap onto a further line: a chip is never cut by the screen's edge.
                    FlowLayout(spacing: 8) { identityButtons(art) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                }
            }
            .padding(.horizontal, NukeSpace.lg)
            .padding(.vertical, NukeSpace.sm)
        }
    }

    /// The make as the record states it, for telling the make's chip from the others.
    private var recordedMake: String? {
        NukeDisplay.text(read.masthead?.make)
    }

    /// The car's year, which decides whether a dated mark may be drawn on it.
    private var recordedYear: Int? {
        read.masthead?.year ?? read.masthead?.identity_source.year
    }

    /// The two mark readers have answered for this car. Until then every chip is its word, so a car never
    /// shows a mark from the wrong era while the dated one is on its way.
    private var eraAnswered: Bool { identityVehicleId == vehicleId }

    /// Every mark the two readers hold for this car, with its cut-out when there is one.
    private var eraCandidates: [VehicleEraMarks.Candidate] {
        guard eraAnswered else { return [] }
        return VehicleEraMarks.candidates(marks: identityMarks, artwork: identityArtwork)
    }

    @ViewBuilder private func identityButtons(_ artwork: VehicleIdentityArtwork) -> some View {
        ForEach(headerHUDChips) { chip in
            if let mark = chip.mark {
                Button { open(.identity(mark)) } label: {
                    identityChipLabel(eraAnswered
                                        ? Self.chipLettering(chip: chip, make: recordedMake, year: recordedYear, candidates: eraCandidates)
                                        : .text(Self.isMakeChip(chip, make: recordedMake) ? (recordedMake ?? chip.label) : chip.label),
                                      caption: nil,
                                      identityChip: chip, artwork: artwork)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(chip.label))
                .accessibilityIdentifier("vehicle-identity-mark-\(mark.id)")
            } else {
                let matched = Self.artworkMark(for: chip, marks: currentMarks)
                Button {
                    if let matched {
                        open(.identity(matched))
                    } else {
                        // A series groups models. It is not a trim.
                        let dimension = Self.token(for: chip.kind) ?? "model"
                        let claim = read.strip?.facets.first(where: { Self.tokenDimension(for: $0.dimension) == dimension })?.member
                        openToken(dimension, title: chip.label, claim: claim)
                    }
                } label: {
                    identityChipLabel(VehicleEraMarks.chipLettering(mark: matched, label: chip.label, year: recordedYear, candidates: eraCandidates),
                                      caption: chip.prefix.map { prefix in
                                          // A value that is not established says so beside its name.
                                          chip.status.map { "\(prefix.capitalized) · \($0)" } ?? "Recorded \(prefix.lowercased())"
                                      })
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text([chip.prefix?.capitalized, chip.label, chip.status].compactMap { $0 }.joined(separator: ", ")))
                .accessibilityIdentifier("vehicle-facet-\(chip.kind.rawValue)")
            }
        }
    }

    /// The make's chip is the marque's own mark (`mark_kind = marque_emblem`), or a mark labelled with the make.
    static func isMakeChip(_ chip: ProfileHeaderHUDChip, make: String?) -> Bool {
        guard let mark = chip.mark else { return false }
        if mark.markKind == "marque_emblem" { return true }
        guard let make else { return false }
        return chip.label.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(make) == .orderedSame
    }

    /// What one identity chip draws, by the car's year (VehicleEraMarks): the make's chip takes the make's
    /// order (source-backed dated mark, bundled wordmark when it applies to the year, the make's name); every
    /// other chip draws a source-backed dated mark when one covers the year, else its word.
    static func chipLettering(chip: ProfileHeaderHUDChip, make: String?, year: Int?, candidates: [VehicleEraMarks.Candidate],
                              bundledApplies: (String, Int?) -> Bool = VehicleEraMarks.bundledWordmarkApplies) -> VehicleEraLettering {
        if isMakeChip(chip, make: make) {
            let name = NukeDisplay.text(chip.mark?.brand) ?? make ?? chip.label
            return VehicleEraMarks.makeLettering(make: name, year: year, candidates: candidates, bundledApplies: bundledApplies)
        }
        return VehicleEraMarks.chipLettering(mark: chip.mark, label: chip.label, year: year, candidates: candidates)
    }

    /// Which of the binding or the era lettering an identity chip draws (IdentityChipFace).
    private func identityFace(_ chip: ProfileHeaderHUDChip?, artwork: VehicleIdentityArtwork?, makeName: String,
                              lettering: VehicleEraLettering) -> IdentityChipFace {
        guard let chip, let artwork else { return .lettering(lettering) }
        let model = read.masthead?.identity_source.normalized_model ?? read.masthead?.model
        let modelMatches = model.map {
            ItemText.modelArtworkMatches(value: chip.label, canonical: $0, recorded: read.masthead?.model)
        } ?? false
        return IdentityChipFace.resolve(
            isMakeChip: Self.isMakeChip(chip, make: recordedMake),
            isModelWordmark: chip.mark?.markKind == "model_wordmark",
            boundMakeNamesIt: artwork.make?.names(makeName.trimmingCharacters(in: .whitespacesAndNewlines)) == true,
            boundModelNamesIt: modelMatches && model.map { artwork.model?.names($0) == true } == true,
            model: model, allowsBundledMake: artwork.allowsBundledMake, lettering: lettering)
    }

    /// One chip's face, at the row's single height: what the record calls the value, over the value itself (its
    /// dated mark in the chip's own ink, the make's wordmark in chrome, or the word). The chips are glass on the
    /// page, so a wordmark's ground is light or dark with the colour scheme.
    @ViewBuilder private func identityChipLabel(_ lettering: VehicleEraLettering, caption: String?,
                                               identityChip: ProfileHeaderHUDChip? = nil,
                                               artwork: VehicleIdentityArtwork? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
            Group {
                let makeName = recordedMake ?? identityChip?.mark?.brand ?? identityChip?.label ?? ""
                switch identityFace(identityChip, artwork: artwork, makeName: makeName, lettering: lettering) {
                case .boundMake:
                    MakeIdentityView(make: makeName, year: recordedYear,
                                     height: caption == nil ? 22 : 16, maxWidth: 120,
                                     artwork: artwork?.make, allowsBundledFallback: artwork?.allowsBundledMake ?? true)
                case .boundModel(let model):
                    VehicleModelIdentityView(model: model, artwork: artwork?.model,
                                             height: caption == nil ? 22 : 16, maxWidth: 120, title: identityChip?.label)
                case .lettering(let face):
                    VehicleEraLetteringView(lettering: face, year: recordedYear, height: caption == nil ? 22 : 16, maxWidth: 120)
                }
            }
            .font(.subheadline.weight(.medium))
            .markGroundFollowsScheme()
        }
        .frame(minHeight: Self.identityChipHeight)
        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, alignment: .leading)
        .padding(.horizontal, NukeSpace.lg).padding(.vertical, NukeSpace.md)
        .fixedSize(horizontal: false, vertical: true)
        // A fact that opens its evidence: content, so a solid tile, not a glass button.
        .nukeSurface(radius: 16)
        .contentShape(Rectangle())
    }

    /// The row's one chip height: a caption line over a value line.
    static let identityChipHeight: CGFloat = 38

    @ViewBuilder private func descriptionCard(_ desc: ProfileDescription) -> some View {
        let trimmed = desc.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceLabel = desc.source.label ?? desc.source.kind.displayName
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("RECORDED DESCRIPTION")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let url = desc.source.openableURL {
                    Link("Source ↗", destination: url)
                        .font(.system(.caption2, design: .monospaced))
                }
            }
            Text(trimmed)
                .font(.footnote)
                .foregroundStyle(.primary)
                .lineLimit(descriptionExpanded ? nil : 5)
            if trimmed.count > 240 {
                Button(descriptionExpanded ? "Show less" : "Read full description (\(desc.length.formatted()) chars)") {
                    descriptionExpanded.toggle()
                }
                .font(.caption2.monospaced())
            }
            let attrParts = [
                sourceLabel,
                desc.source.method,
                ProfileClock.day(desc.observed_at).map { "observed \($0)" }
            ].compactMap { $0 }.filter { !$0.isEmpty }
            Text(attrParts.joined(separator: " · "))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
        .nukeCard()
    }

    /// `strip` is nil when the read's strip states nothing; the table then holds the auction's rows alone.
    @ViewBuilder private func stripCard(_ strip: ProfileSection.Strip?, tokens: [String],
                                        facets: [ProfileSection.Facet], gaps: [ProfileSection.Gap]) -> some View {
        let holdsConfiguration = !tokens.isEmpty || !facets.isEmpty || strip?.odometer != nil || !gaps.isEmpty || extraRows != nil
        VStack(alignment: .leading, spacing: 0) {
            if let auctionRows {
                Text("AUCTION")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)
                auctionRows.padding(.bottom, holdsConfiguration ? 12 : 0)
            }
            if holdsConfiguration {
                Text("RECORDED CONFIGURATION")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)
            }
            VStack(spacing: 0) {
                // Identity tokens (year, make, model, trim) the title and chips have not drawn: each opens its
                // line items. The table starts at the first fact not yet on screen.
                ForEach(tokens, id: \.self) { token in
                    let name = Self.name(for: token)
                    let shown = Self.identityValue(token, read: read)
                    RootedValueView(
                        label: name,
                        value: shown.value,
                        status: shown.item.map { ItemText.rootStatus($0.status) } ?? .pending,
                        onDrill: { openToken(token, title: name) }
                    )
                    .accessibilityIdentifier("header-token-\(token)")
                    Divider()
                }
                if let odo = strip?.odometer {
                    claimRow(label: "Odometer", value: Self.odometer(odo), claim: odo,
                             spec: SpecDrill(label: "Odometer", value: Self.odometer(odo), field: "mileage"))
                    Divider()
                }
                ForEach(facets, id: \.dimension) { f in
                    let name = Self.name(for: f.dimension)
                    let spec = Self.field(for: f.dimension).map { SpecDrill(label: name, value: f.label, field: $0) }
                    if opensItems(f.dimension) {
                        // A header token opens its line items; the strip's claim stays one tap inside.
                        let conflict = read.masthead?.tokenItems[Self.tokenDimension(for: f.dimension)]
                            .contains { $0.status == "conflict" } == true
                        RootedValueView(label: name, value: conflict ? "Conflicting evidence" : f.label,
                                        status: conflict ? .conflicting : f.member.rootStatus, decay: f.member.decayLine,
                                        onDrill: { openToken(f.dimension, title: name, claim: f.member, spec: spec) })
                            .accessibilityIdentifier("header-token-\(Self.tokenDimension(for: f.dimension))")
                    } else {
                        claimRow(label: name, value: f.label, claim: f.member, spec: spec)
                    }
                    Divider()
                }
                // Gaps: tokens with no established member, muted, opening what would establish them.
                ForEach(gaps, id: \.dimension) { g in
                    // A gap with a lead shows it ("RWD · reading"); the row still opens the token's items.
                    let conflict = read.masthead?.tokenItems[Self.tokenDimension(for: g.dimension)]
                        .first(where: { $0.status == "conflict" })
                    RootedValueView(label: g.label, value: conflict != nil ? "Conflicting evidence" : (g.leadText ?? "Not established"),
                                    status: conflict != nil ? .conflicting : (g.leadText != nil ? ItemText.rootStatus(g.lead?.status ?? "") : .pending),
                                    onDrill: { openToken(g.dimension, title: g.label) })
                        .accessibilityIdentifier("header-gap-\(g.dimension)")
                    Divider()
                }
                if let extraRows { extraRows }
            }
            // The denominator, always last and always present: a strip without coverage does not exist.
            if let strip {
                Text(strip.coverage.sentence)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
            }
        }
        .nukeCard()
    }

    @ViewBuilder private func claimRow(label: String, value: String, claim: Claim, spec: SpecDrill?) -> some View {
        RootedValueView(
            label: label,
            value: value,
            status: claim.rootStatus,
            decay: claim.decayLine,
            onDrill: { open(.claim(ClaimDrill(title: label, claim: claim, spec: spec))) }
        )
    }

    /// USD gets a dollar sign. US-based platforms (Facebook Marketplace, Craigslist, KSL)
    /// default to USD when currency is unrecorded. Other sources show the bare number.
    static func money(_ claim: Claim) -> String {
        guard let n = claim.value.number else { return claim.value.text }
        if claim.source.method == "bid" {
            // A missing unit stays missing, including on an American venue.
            let unit = NukeDisplay.text(claim.unit)?.uppercased() ?? ""
            return LiveMoney.text(n, currency: LiveMoney.verifiedCode(unit))
        }
        if claim.unit == "USD" || Self.isUSPlatform(claim.source) {
            return n.formatted(.currency(code: "USD").precision(.fractionLength(0)))
        }
        return Int(n.rounded()).formatted()
    }

    /// True if the source is a US-based classified platform where prices are assumed USD.
    private static func isUSPlatform(_ source: ClaimSource) -> Bool {
        let label = (source.label ?? "").lowercased()
        let url = (source.url ?? "").lowercased()
        let combined = label + " " + url
        let usMarkets = ["facebook marketplace", "craigslist", "ksl", "facebook.com/marketplace", "autotrader", "cargurus", "cars.com", "carfax"]
        return usMarkets.contains { combined.contains($0) }
    }

    static func odometer(_ claim: Claim) -> String {
        guard let n = claim.value.number else { return claim.value.text }
        return "\(Int(n.rounded()).formatted()) \(claim.unit ?? "mi")"
    }
}

/// The read's timeline section (#1033): the record's dated events by day and kind, with its
/// coverage. The build instrument above it is the owner's work rhythm (photos and sessions);
/// this is the record's event ledger (service, maintenance, modification, repair, pending
/// analysis), the same grain the web's day pages read. Renders the kind totals, the latest
/// days, and the denominator last; nothing is shown that the document did not carry.
struct ProfileTimelineCard: View {
    let timeline: ProfileSection.Timeline
    /// How many days to list before the rest is stated as a count.
    var shownDays = 6
    /// The card's heading, when its screen gives it one.
    var title: String? = nil
    var showsCoverage = true
    /// The count of earlier days is a button that lists them.
    var expandable = false
    @State private var showAll = false
    private var shown: Int { showAll ? timeline.days.count : shownDays }

    private var kindTotals: [(kind: String, n: Int)] {
        var totals: [String: Int] = [:]
        for d in timeline.days { for (k, n) in d.kinds { totals[k, default: 0] += n } }
        return totals.map { (kind: $0.key, n: $0.value) }.sorted { $0.n == $1.n ? $0.kind < $1.kind : $0.n > $1.n }
    }

    private static func name(_ kind: String) -> String {
        kind.replacingOccurrences(of: "_", with: " ")
    }

    private static func day(_ s: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: s) else { return s }
        let out = DateFormatter(); out.locale = Locale(identifier: "en_US_POSIX"); out.timeZone = TimeZone(identifier: "UTC")
        out.dateFormat = "MMM d, yyyy"
        return out.string(from: d)
    }

    var body: some View {
        if !timeline.days.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    Text(title).font(.nukeCardTitle).padding(.bottom, NukeSpace.xs)
                }
                VStack(spacing: 0) {
                    ForEach(Array(timeline.days.prefix(shown)), id: \.day) { d in
                        LabeledContent {
                            Text(d.kinds.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                                    .map { Self.name($0.key) }.joined(separator: ", "))
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.trailing)
                        } label: {
                            Text(Self.day(d.day)).font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                        if d.day != timeline.days.prefix(shown).last?.day {
                            Divider()
                        }
                    }
                }
                if timeline.days.count > shown {
                    let more = "\(timeline.days.count - shown) earlier days"
                    if expandable {
                        Button("Show \(more)") { showAll = true }
                            .font(.footnote.weight(.medium))
                            .padding(.top, 8)
                            .accessibilityIdentifier("vehicle.recorded-events.more")
                    } else {
                        Text(more)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 6)
                    }
                }
                if showsCoverage {
                    Text(timeline.coverage.sentence)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                }
            }
            .nukeCard()
        }
    }
}

/// The evidence behind a claim, as the web's SourceView states it: when it was observed, who said
/// it, how far it is trusted, where to read it. A record field also opens the existing full
/// provenance drill, so the kit's popover and the app's deep drill are one path, not two.
struct ClaimSourceSheet: View {
    let vehicleId: String
    let drill: ClaimDrill
    /// true = a page in the vehicle's navigation (the data pane or a push), no sheet chrome.
    var asPage = false
    @Environment(\.dismiss) private var dismiss
    @State private var detent: PresentationDetent = .medium
    @EnvironmentObject private var session: SessionStore
    @State private var initialAccount = SupabaseService.currentUserId

    private var accountMatches: Bool {
        initialAccount == session.viewerId && initialAccount == SupabaseService.currentUserId
    }

    private var sourceName: String {
        EvidenceWords.source(label: drill.claim.source.label, kind: drill.claim.source.kind.rawValue,
                             url: drill.claim.source.openableURL)
    }

    private var value: String {
        let claim = drill.claim
        if claim.source.method == "bid" { return ProfileHeaderBlock.money(claim) }
        if claim.unit == "USD", let amount = claim.value.number {
            return amount.formatted(.currency(code: "USD").precision(.fractionLength(0...2)))
        }
        return [claim.value.text, NukeDisplay.text(claim.unit)].compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        EvidenceShell(asPage: asPage, title: accountMatches ? drill.title : "Evidence",
                      donePlacement: .confirmationAction, detent: $detent) {
            ScrollView {
                if accountMatches {
                    VStack(alignment: .leading, spacing: 22) {
                        EvidenceSheetHeader(eyebrow: drill.claim.source.kind.displayName, title: value)
                        VStack(alignment: .leading, spacing: 8) {
                            if VehicleFirstScreen.sourceMarkURL(label: sourceName, logoUrl: drill.claim.source.logoUrl) != nil {
                                VehicleSourceMark(label: sourceName, logoUrl: drill.claim.source.logoUrl)
                            }
                            Text(sourceName).font(.headline).accessibilityIdentifier("claim.source-name")
                            if let lot = drill.claim.source.lotLine { Text(lot).font(.subheadline) }
                            Label(ProfileClock.day(drill.claim.observed_at).map { "Observed " + $0 } ?? "Observation date unknown",
                                  systemImage: "calendar").font(.subheadline).foregroundStyle(.secondary)
                            if let url = drill.claim.source.openableURL {
                                Link(destination: url) { Label("Open source", systemImage: "arrow.up.right") }
                                    .buttonStyle(.glass)
                            }
                            if let url = drill.claim.source.video?.watchableURL {
                                let time = drill.claim.source.video?.startLabel.map { " at " + $0 } ?? ""
                                Link(destination: url) { Label("Watch sale moment" + time, systemImage: "play.rectangle") }
                                    .buttonStyle(.glass)
                            } else if drill.claim.isAuctionSaleClaim, let url = drill.claim.youtubeSearchURL() {
                                Link(destination: url) { Label("Find sale moment on YouTube", systemImage: "play.tv") }
                                    .buttonStyle(.glass)
                            }
                        }
                        if let qualification = drill.claim.qualification, qualification.hasContent {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("What this establishes").font(.headline).accessibilityAddTraits(.isHeader)
                                ForEach(qualification.rows, id: \.label) { row in
                                    LabeledContent(row.label, value: row.value)
                                        .accessibilityIdentifier("claim.qualification.\(row.label)")
                                }
                                if let limitation = NukeDisplay.text(qualification.limitation) {
                                    Text(limitation).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent("Source trust", value: "\(drill.claim.trustPercent)%").font(.subheadline.weight(.semibold))
                            Text(drill.claim.source.kind == .legacy
                                 ? "This value comes from the vehicle record. No underlying observation is cited."
                                 : "Trust reflects the rating for this kind of evidence or the confidence supplied by its source.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let spec = drill.spec, drill.claim.source.kind != .legacy {
                            // The full trace is the next page (pushed, or the pane's next level), never a sheet on a sheet.
                            VehicleFieldButton(route: VehicleFieldRoute(vehicleId: vehicleId, kind: .provenance(spec))) {
                                Label("Where this came from", systemImage: "doc.text.magnifyingglass")
                            }
                            .buttonStyle(.glass)
                        }
                        if let method = NukeDisplay.text(drill.claim.source.method) {
                            DisclosureGroup("Collection method") {
                                Text(method).font(.footnote.monospaced()).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                } else {
                    Text("Reopen this evidence for the current account.").foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: session.viewerId) { _, _ in if !asPage { dismiss() } }
    }
}

/// Source-backed catalog art is separate from evidence about this vehicle's equipment.
/// Only the existing reader's assets reach the visual; legacy hand-drawn SVG is not a source.
struct IdentityArtworkRead: Decodable {
    struct Mark: Decodable {
        let identity_mark_id: String
        let assets: [IdentityArtworkAsset]
    }
    let marks: [Mark]

    /// What the reader selected for this car's year, make and model: one usable binding per role, whose
    /// catalogue row is a public reference with a source asset and years that cover the car.
    struct Role: Decodable {
        struct Selected: Decodable {
            let asset: IdentityArtworkAsset?
            let catalogue: VehicleIdentityMark?
            private enum CodingKeys: String, CodingKey { case asset, catalogue }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                asset = (try? c.decodeIfPresent(IdentityArtworkAsset.self, forKey: .asset)) ?? nil
                catalogue = (try? c.decodeIfPresent(VehicleIdentityMark.self, forKey: .catalogue)) ?? nil
            }
        }
        let role: String
        let selected: Selected?
    }
    let roles: [Role]

    private enum CodingKeys: String, CodingKey { case marks, presentation }
    private struct Presentation: Decodable { let roles: [Role]? }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        marks = try c.decode([Mark].self, forKey: .marks)
        // The selection is read apart from the marks: a role this build cannot read costs that role only.
        roles = ((try? c.decodeIfPresent(Presentation.self, forKey: .presentation)) ?? nil)?.roles ?? []
    }
}

struct IdentityArtworkAsset: Decodable, Identifiable {
    let id: String
    let asset_kind: String
    let label: String
    let asset_path: String?
    let mime_type: String?
    let source_url: String?
    let source_context: String?
    let method_parameters: [String: ItemJSON]?

    var imageURL: URL? {
        guard mime_type?.hasPrefix("image/") == true, let path = asset_path else { return nil }
        return WebLink.url(path.hasPrefix("/") ? "https://nuke.ag" + path : path)
    }
    var sourceURL: URL? { WebLink.url(source_url) }
    var isReplacement: Bool { method_parameters?["purpose"]?.string == "replacement_product" }

    static func preferredVisual(in assets: [IdentityArtworkAsset]) -> IdentityArtworkAsset? {
        assets.first { $0.isReplacement && $0.imageURL != nil }
            ?? assets.first { $0.asset_kind == "raster" && $0.imageURL != nil }
            ?? assets.first { $0.imageURL != nil && $0.mime_type != "image/svg+xml" }
    }
}

/// A mark opens its visual reference, the vehicle's witnesses, and the original sources.
/// Catalog applicability never establishes a fitted badge or a vehicle's factory configuration.
struct IdentityMarkSheet: View {
    let mark: VehicleIdentityMark
    var vehicleId: String? = nil
    /// true = a page in the vehicle's navigation (the data pane or a push), no sheet chrome.
    var asPage = false
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var items: [FacetItem] = []
    @State private var assets: [IdentityArtworkAsset] = []
    @State private var loadedReadKey: String?
    @State private var loadedAccount: String?
    @State private var artworkFailed = false
    @State private var readFailed = false
    @State private var reading = false
    private struct ImageSelection: Identifiable {
        let id = UUID()
        let url: String
        let readKey: String
    }
    @State private var zoomSelection: ImageSelection?
    @State private var showAllEvidence = false
    @State private var selectedDetent: PresentationDetent = .large

    private var hasCurrentRead: Bool { loadedReadKey == readKey && loadedAccount == SupabaseService.currentUserId }
    private var evidence: [FacetItem] { hasCurrentRead ? items : [] }
    private var visibleAssets: [IdentityArtworkAsset] { hasCurrentRead ? assets : [] }
    private var readKey: String { (vehicleId ?? "catalog") + "|" + mark.id + "|" + (session.viewerId ?? "visitor") }
    private var evidenceDimension: String {
        switch mark.markKind {
        case "marque_emblem": return "make"
        case "year_wordmark": return "year"
        case "model_wordmark": return "model"
        case "body_silhouette": return "body_style"
        default: return "trim"
        }
    }
    private var witnessedItems: [FacetItem] {
        evidence.filter { $0.sources.contains { $0.witness?.kind == "image" && $0.witness?.thumb != nil } }
    }
    private var factoryReference: IdentityArtworkAsset? {
        visibleAssets.first { $0.method_parameters?["purpose"]?.string == "factory_reference" }
    }

    private var visual: IdentityArtworkAsset? {
        IdentityArtworkAsset.preferredVisual(in: visibleAssets)
    }

    var body: some View {
        EvidenceShell(asPage: asPage, title: "Identity", donePlacement: .confirmationAction, detent: $selectedDetent) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    identityHeader
                    if let visual, let url = visual.imageURL {
                        Button { zoomSelection = ImageSelection(url: url.absoluteString, readKey: readKey) } label: {
                            CachedAsyncImage(url: url, maxPixel: 1000) { image in
                                image.resizable().scaledToFit()
                            } placeholder: { Color(.secondarySystemBackground).frame(height: 160) }
                            .frame(maxWidth: .infinity).frame(minHeight: 120, maxHeight: 220)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Inspect \(visual.label)")
                        .accessibilityIdentifier("identity-mark-artwork")
                        Text(visual.label).font(.caption).foregroundStyle(.secondary)
                    }
                    if vehicleId != nil { vehicleEvidence }
                    referenceSection
                }
                .padding(20)
            }
        }
        .task(id: readKey) { await load() }
        .fullScreenCover(item: $zoomSelection) { selection in
            // Carry the image into presentation atomically, and remove the
            // viewer immediately if this read's account or mark changes.
            if hasCurrentRead, selection.readKey == readKey {
                FullScreenGalleryView(images: [selection.url])
            }
        }
    }

    private var identityHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(mark.brand.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(mark.displayLabel).font(.largeTitle.weight(.semibold)).textSelection(.enabled)
                .accessibilityIdentifier("identity-mark-title")
            Text(mark.kindLabel).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var vehicleEvidence: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("On this vehicle").font(.title2.weight(.semibold))
            ForEach(Array(witnessedItems.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(ItemText.facetTitle(item.facet)).font(.subheadline.weight(.semibold))
                        Spacer()
                        ItemStatusChip(status: item.status)
                    }
                    if let value = ItemText.valueText(item.value, unit: item.unit) {
                        Text(value).font(.title3.weight(.medium)).textSelection(.enabled)
                    }
                    ForEach(Array(item.sources.enumerated()), id: \.offset) { _, source in
                        if source.witness?.kind == "image", let raw = source.witness?.thumb {
                            evidencePhoto(raw, source: source)
                        } else {
                            ItemSourceLine(source: source)
                        }
                    }
                }
            }
            if witnessedItems.isEmpty {
                Text(reading ? "Reading this vehicle’s evidence…" : (readFailed ? "Vehicle evidence could not be loaded." : "No source photo is available in this view."))
                    .foregroundStyle(.secondary)
                if readFailed { Button("Try again") { Task { await load() } }.buttonStyle(.glass) }
            }
            if evidence.contains(where: { $0.status == "conflict" }) {
                Label("Identity evidence disagrees", systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text("Some readings disagree. Open the evidence below to compare their sources.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if !evidence.isEmpty {
                DisclosureGroup("All \(evidenceDimension.replacingOccurrences(of: "_", with: " ")) evidence", isExpanded: $showAllEvidence) {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(ItemText.groups(evidence).enumerated()), id: \.offset) { _, group in
                            Text(ItemText.facetTitle(group.facet)).font(.headline).padding(.top, 12)
                            ForEach(Array(group.items.enumerated()), id: \.offset) { _, item in TokenItemRow(item: item) }
                        }
                    }
                }
                .accessibilityIdentifier("identity-mark-evidence")
            }
        }
    }

    private func evidencePhoto(_ raw: String, source: FacetItemSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { zoomSelection = ImageSelection(url: raw, readKey: readKey) } label: {
                CachedAsyncImage(url: NukeImage.thumb(raw, width: 900), maxPixel: 1000) { image in
                    image.resizable().scaledToFit()
                } placeholder: { Color(.secondarySystemBackground).frame(height: 180) }
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .padding(10).glassEffect().padding(8) // glass-control: enlarge-photo button
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open source photo: \(ItemText.sourceName(source))")
            .accessibilityIdentifier("identity-mark-witness")
            Text(ItemText.sourceName(source)).font(.subheadline.weight(.semibold))
            if let said = ItemText.said(source) { Text(said).font(.body).textSelection(.enabled) }
            Text(ItemText.day(source.observed_at)).font(.caption.monospaced()).foregroundStyle(.secondary)
            if let limitation = source.limitation {
                Text(limitation).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var referenceSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Divider()
            Text("Reference").font(.title2.weight(.semibold))
            if let reference = factoryReference {
                if let code = reference.method_parameters?["rpo_code"]?.string {
                    Text("RPO \(code)").font(.title3.monospaced().weight(.semibold))
                }
                if let url = reference.imageURL {
                    Button { zoomSelection = ImageSelection(url: url.absoluteString, readKey: readKey) } label: {
                        HStack(spacing: 16) {
                            CachedAsyncImage(url: url, maxPixel: 400) { image in
                                image.resizable().scaledToFit()
                            } placeholder: { Color(.secondarySystemBackground) }
                            .frame(width: 58, height: 80)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Read factory reference").font(.headline)
                                Text(reference.label).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("identity-mark-factory-page")
                }
                if let context = reference.source_context { Text(context).font(.body).textSelection(.enabled) }
            }
            Text("The reference describes the emblem and equipment. It does not establish that a badge is fitted to this vehicle today.")
                .font(.footnote).foregroundStyle(.secondary)
            if vehicleId != nil && !reading {
                if artworkFailed {
                    Text("Reference artwork could not be loaded.").font(.footnote).foregroundStyle(.secondary)
                    Button("Reload reference") { Task { await load() } }.buttonStyle(.glass)
                } else if hasCurrentRead && visibleAssets.isEmpty {
                    Text("No reference artwork is available in this view.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            DisclosureGroup("Earlier catalog notes") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("These catalog notes have no linked source document. They are not this vehicle’s equipment record.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !mark.provenanceNote.isEmpty { Text(mark.provenanceNote).textSelection(.enabled) }
                    Text(mark.yearRangeLabel + (mark.fenderPlacement.map { " · " + $0 } ?? ""))
                    if let sub = mark.subLabel, !sub.isEmpty { Text(sub) }
                }
                .font(.subheadline).padding(.top, 8)
            }
            ForEach(visibleAssets.filter { $0.sourceURL != nil }) { asset in
                VStack(alignment: .leading, spacing: 8) {
                    if asset.id != factoryReference?.id, let context = asset.source_context, !context.isEmpty {
                        DisclosureGroup(asset.label) {
                            Text(context).font(.body).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                        }
                    }
                    if let url = asset.sourceURL {
                        Link(destination: url) {
                            Label(asset.isReplacement ? "View replacement" : "Original document", systemImage: asset.isReplacement ? "cart" : "arrow.up.right")
                        }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier(asset.isReplacement ? "identity-mark-replacement" : "identity-mark-reference")
                    }
                }
            }
        }
    }

    private func load() async {
        guard let vehicleId else { return }
        let key = readKey
        let account = SupabaseService.currentUserId
        loadedReadKey = nil
        reading = true
        artworkFailed = false
        readFailed = false
        items = []
        assets = []
        zoomSelection = nil
        async let read: LossyList<FacetItem>? = try? SupabaseService.client
            .rpc("vehicle_facet_items", params: ["p_vehicle_id": vehicleId, "p_dimension": evidenceDimension]).execute().value
        async let artwork: IdentityArtworkRead? = try? SupabaseService.client
            .rpc("vehicle_identity_artwork", params: ["p_vehicle_id": vehicleId]).execute().value
        let (newItems, newArt) = await (read, artwork)
        guard !Task.isCancelled, key == readKey, account == SupabaseService.currentUserId else { return }
        loadedReadKey = key
        loadedAccount = account
        items = newItems?.items ?? []
        assets = newArt?.marks.first { $0.identity_mark_id == mark.id }?.assets ?? []
        readFailed = newItems == nil
        artworkFailed = newArt == nil
        reading = false
    }
}
