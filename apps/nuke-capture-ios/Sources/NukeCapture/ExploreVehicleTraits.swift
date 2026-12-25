// ExploreVehicleTraits.swift — configuration for a discovery card, from fields the feed already carries.
// No new database read.
//
// Drivetrain and bed are taken only from explicit listing text or from a model series that encodes them
// (GM C = 2WD, K = 4WD). Condition is only the classified board's `condition` field, never inferred
// from photos. A position against a year/family cohort is still a loose match and never a buy verdict.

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

/// A named person's note, attributed and never mixed in as Nuke data. None is written into the app: a note
/// has to come from the database, dated and signed, and no reader serves one yet.
struct ExploreUserNote: Equatable {
    let author: String
    let kind: String
    let text: String
    /// Optional parts floor, still the author's figure, not a computed market number.
    let partsFloor: Double?

    var credit: String { kind + " · " + author }

    static func matching(_ item: ExploreFeedItem) -> ExploreUserNote? { nil }
}

/// The one short phrase on the card: the rail's relationship.
enum ExploreCardCopy {
    static func phrase(item: ExploreFeedItem, rail: ExplorePriceRail) -> String? { rail.phrase }

    /// The amount, small, always next to what it means.
    static func inline(item: ExploreFeedItem, rail: ExplorePriceRail) -> String {
        var parts = [item.displayedAmount]
        if let phrase = rail.phrase { parts.append(phrase) }
        if rail.looseMatch { parts.append("loose match") }
        return parts.joined(separator: " · ")
    }
}
