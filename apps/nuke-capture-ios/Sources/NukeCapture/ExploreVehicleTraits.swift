// ExploreVehicleTraits.swift — configuration and expert notes for a discovery card, from fields the
// feed already carries. No new database read.
//
// Drivetrain and bed are taken only from explicit listing text or from a model series that encodes them
// (GM C = 2WD, K = 4WD). Condition is only the classified board's `condition` field, never inferred
// from photos or from an expert note. A position against a year/family cohort is still a loose match
// and never a buy verdict.
//
// "Worth more as parts" is shown only when a named expert note applies to this truck's class and
// configuration. The ~$500 titled-frame-plus-solid-cab figure for 1967–72 GM one-ton 2WD flatbeds is
// Skylar's expert note, not a Nuke market number. Market parts comps stay behind ExploreFlags.partsValue.

import Foundation

/// What this truck is, as far as the feed can honestly say, plus where each fact came from.
struct ExploreVehicleTraits: Equatable {
    enum Drive: String, Equatable { case two = "2WD", four = "4WD" }
    enum Bed: String, Equatable { case factory = "Factory bed", flatbed = "Flatbed" }

    struct Sourced<Value: Equatable>: Equatable {
        var value: Value
        /// "Model series", "Listing text", or "Listing condition".
        var origin: String
    }

    var drive: Sourced<Drive>?
    var bed: Sourced<Bed>?
    /// Only the classified board's condition field, when it is present.
    var condition: Sourced<String>?

    /// Compact tokens for the card (drive and bed only; condition already sits in the facts line).
    var chips: [String] {
        [drive?.value.rawValue, bed?.value.rawValue].compactMap { $0 }
    }

    var isEmpty: Bool { drive == nil && bed == nil && condition == nil }

    /// Corpus used to parse drive and bed: the listing's own title, the card title, and the model.
    /// Facts are included for tokens like "2WD", but a mileage figure in facts is not used to classify a series.
    static func of(_ item: ExploreFeedItem) -> ExploreVehicleTraits {
        var out = ExploreVehicleTraits()
        let titles = [item.listingTitle, item.title, item.model]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let titleCorpus = titles.joined(separator: " ")
        let fullCorpus = ([titleCorpus, item.facts].compactMap { $0 }).joined(separator: " ")

        out.drive = parseDrive(titleCorpus: titleCorpus, fullCorpus: fullCorpus)
        out.bed = parseBed(fullCorpus)
        if let cond = item.condition?.trimmingCharacters(in: .whitespacesAndNewlines), !cond.isEmpty {
            out.condition = Sourced(value: cond, origin: "Listing condition")
        }
        return out
    }

    /// One-ton (1-ton / 3500 / C30 / C35) in the name or model, not in a facts mileage figure.
    static func isOneTon(_ item: ExploreFeedItem) -> Bool {
        let text = [item.listingTitle, item.title, item.model]
            .compactMap { $0?.lowercased() }.joined(separator: " ")
        guard !text.isEmpty else { return false }
        if text.range(of: #"\b(1[\s-]?ton|one[\s-]?ton)\b"#, options: .regularExpression) != nil { return true }
        return text.range(of: #"\b([ckrv]-?(30|35|3500)|3500)\b"#, options: .regularExpression) != nil
    }

    // MARK: Parsing (pure)

    private static func parseDrive(titleCorpus: String, fullCorpus: String) -> Sourced<Drive>? {
        let explicit = explicitDrive(in: fullCorpus)
        if explicit.conflict { return nil }
        if let d = explicit.drive { return Sourced(value: d, origin: "Listing text") }
        if let d = seriesDrive(in: titleCorpus) { return Sourced(value: d, origin: "Model series") }
        return nil
    }

    private static func explicitDrive(in text: String) -> (drive: Drive?, conflict: Bool) {
        let t = text.lowercased()
        let four = t.range(of: #"\b(4x4|4wd|four[\s-]?wheel(?:[\s-]?drive)?)\b"#, options: .regularExpression) != nil
        let two = t.range(of: #"\b(2wd|two[\s-]?wheel(?:[\s-]?drive)?)\b"#, options: .regularExpression) != nil
        if four && two { return (nil, true) }
        if four { return (.four, false) }
        if two { return (.two, false) }
        return (nil, false)
    }

    /// GM C/R = 2WD, K/V = 4WD, including the K5 Blazer. A bare "F-250" or "3500" does not imply a drive.
    private static func seriesDrive(in text: String) -> Drive? {
        let t = text.lowercased()
        let four = t.range(of: #"\b(k-?5|k5\b|k-?(10|15|20|25|30|35|1500|2500|3500)|v-?(30|3500))\b"#,
                           options: .regularExpression) != nil
        let two = t.range(of: #"\b(c-?(10|15|20|25|30|35|1500|2500|3500)|r-?(10|15|20|25|30|1500|2500|3500))\b"#,
                          options: .regularExpression) != nil
        if four && two { return nil }
        if four { return .four }
        if two { return .two }
        return nil
    }

    private static func parseBed(_ text: String) -> Sourced<Bed>? {
        let t = text.lowercased()
        let flat = t.range(of: #"\b(flatbed|stake(?:\s*bed)?|chassis\s*cab|cab\s*(&|and)\s*chassis)\b"#,
                           options: .regularExpression) != nil
        let factory = t.range(of: #"\b(fleetside|stepside|factory\s*bed|long\s*bed|short\s*bed)\b"#,
                              options: .regularExpression) != nil
        if flat && factory { return nil }
        if flat { return Sourced(value: .flatbed, origin: "Listing text") }
        if factory { return Sourced(value: .factory, origin: "Listing text") }
        return nil
    }
}

/// A named expert note, attributed and never mixed in as Nuke data. Catalogued in the app until a
/// notes table exists (see ExploreFlags / the DB batch list).
struct ExploreUserNote: Equatable {
    let author: String
    let kind: String
    let text: String
    /// Optional parts floor, still the author's figure, not a computed market number.
    let partsFloor: Double?

    var credit: String { kind + " · " + author }

    /// The 1967–72 GM one-ton 2WD flatbed class. Applies only when year, make, one-ton series, 2WD and
    /// flatbed are all known from the record or its series coding.
    static let gmOneTonCabFrame = ExploreUserNote(
        author: "Skylar",
        kind: "Expert note",
        text: "Worth more as parts. A titled frame and a solid cab for this class run about $500; buying those and building the rest is the better buy.",
        partsFloor: 500
    )

    static func matching(_ item: ExploreFeedItem) -> ExploreUserNote? {
        let traits = ExploreVehicleTraits.of(item)
        guard let year = item.year, (1967...1972).contains(year) else { return nil }
        let make = (item.make ?? "").lowercased()
        guard make == "chevrolet" || make == "chevy" || make == "gmc" else { return nil }
        guard ExploreVehicleTraits.isOneTon(item) else { return nil }
        guard traits.drive?.value == .two, traits.bed?.value == .flatbed else { return nil }
        return gmOneTonCabFrame
    }

    static func partsVerdict(for item: ExploreFeedItem) -> Bool { matching(item) != nil }
}

/// The one short phrase on the card: a parts verdict from an expert note, otherwise the rail's relationship.
enum ExploreCardCopy {
    static func phrase(item: ExploreFeedItem, rail: ExplorePriceRail) -> String? {
        if ExploreUserNote.partsVerdict(for: item) { return "Worth more as parts" }
        return rail.phrase
    }

    /// The amount, small, always next to what it means. A parts verdict replaces the cohort phrase (and
    /// "loose match") on the card; the sheet still explains the cohort.
    static func inline(item: ExploreFeedItem, rail: ExplorePriceRail) -> String {
        let amount = LiveBoardView.bidNumber(item.amount)
        if ExploreUserNote.partsVerdict(for: item) {
            return amount + " · Worth more as parts"
        }
        var parts = [amount]
        if let phrase = rail.phrase { parts.append(phrase) }
        if rail.looseMatch { parts.append("loose match") }
        return parts.joined(separator: " · ")
    }
}
