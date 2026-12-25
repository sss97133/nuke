// GarageSections.swift — how the garage groups and words the server's relationships.
//
// Ownership is the server's word, never inferred: a vehicle is owned only when get_user_garage says
// "owner". The account's own statements ("I own this") show beside the relationship as testimony and
// can take a car out of Owned (dispute, transfer pending), never put one in. Photographing or contributing to a vehicle makes
// it a contribution; the web keeps the same split (useVehiclesDashboard: OWNED vs CONTRIBUTED).

import Foundation

enum GarageRelation {
    static func isOwned(_ v: GarageVehicle) -> Bool { v.relationship == "owner" }

    /// Theirs by their own word: a car they reported, or one the garage knows only because they said "This is my car".
    static func isReported(_ v: GarageVehicle) -> Bool {
        v.relationship == "owner_reported" || (v.relationship == "relationship_review" && v.relationshipStatement?.saysMine == true)
    }

    static func line(_ v: GarageVehicle) -> String {
        if isReported(v) { return "Reported owner" }
        switch v.relationship {
        case "owner": return "Owned"
        case "previously_owned": return "Previously owned"
        case "contributor": return "Your photos or records"
        case "documenting": return "You're documenting it"
        case "profile_record": return "Added by you"
        default: return v.relationshipLabel
        }
    }

    /// What the vehicle's Work card offers before its reader states vehicle_access.
    static func postEntry(_ v: GarageVehicle, signedIn: Bool) -> VehicleWorkCard.PostEntry {
        VehicleWorkSection.postEntry(signedIn: signedIn, ownerContext: isOwned(v), jobs: .loading)
    }
}

extension GarageRelationshipStatement {
    /// "This is my car", with nothing in the same statement against it.
    var saysMine: Bool {
        roles == ["owner_current"] && !ownership_denied && !disputed && ["unknown", "reported_in_name"].contains(title_status)
    }
}

struct GarageSections {
    struct Interest: Identifiable {
        let relationship: String
        let label: String
        let vehicles: [GarageVehicle]
        var id: String { relationship }
    }

    let owned: [GarageVehicle]
    /// Interests that are neither title nor contribution (consignment, claims, review), in a stable order.
    let other: [Interest]
    let previouslyOwned: [GarageVehicle]
    let contributed: [GarageVehicle]
    /// Vehicles the account documents (e.g. a dealer's inventory it photographs): beside contributions, never owned.
    let documenting: [GarageVehicle]

    init(_ vehicles: [GarageVehicle]) {
        owned = vehicles.filter { $0.relationship == "owner" }
        previouslyOwned = vehicles.filter { $0.relationship == "previously_owned" }
        contributed = vehicles.filter { $0.relationship == "contributor" }
        documenting = vehicles.filter { $0.relationship == "documenting" }
        let rest = Dictionary(grouping: vehicles.filter { !["owner", "previously_owned", "contributor", "documenting"].contains($0.relationship) },
                              by: \.relationship)
        other = rest.keys.sorted().map { key in
            Interest(relationship: key, label: rest[key]?.first?.relationshipLabel ?? key, vehicles: rest[key] ?? [])
        }
    }

    /// Search the records already read for this account, including zero-photo
    /// profiles, by year, make, model and relationship. The VIN is not a search key: the garage is
    /// browsed by what the car is, not looked up by serial.
    static func matching(_ vehicles: [GarageVehicle], query: String) -> [GarageVehicle] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return vehicles }
        return vehicles.filter { vehicle in
            let text = [vehicle.title, vehicle.relationshipLabel].joined(separator: " ")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }

    var total: Int { owned.count + other.reduce(0) { $0 + $1.vehicles.count } + previouslyOwned.count + contributed.count + documenting.count }

    /// Approved title verifications for this account (TitleBackedOwnership). Nil: not read, the
    /// server relationship stands.
    var titleIds: Set<String>? = nil

    /// Vehicles counted as owned: title-backed when the title rows were read, else the server's "owner".
    var ownedCount: Int {
        guard let titleIds else { return owned.count }
        let all = owned + other.flatMap(\.vehicles) + previouslyOwned + contributed + documenting
        return Set(all.filter { titleIds.contains($0.vehicle_id.lowercased()) }.map { $0.vehicle_id.lowercased() }).count
    }

    /// Garage vehicles the server calls owner but no title backs: said apart, never as owned.
    var ownedWithoutTitle: Int { max(owned.count - owned.filter { titleIds?.contains($0.vehicle_id.lowercased()) ?? true }.count, 0) }

    /// "6 owned · 7 previously owned · 117 contributed"; zero parts are left out. A car the account typed in is said
    /// as that, never counted as owned.
    var parts: String {
        let interests = other.flatMap(\.vehicles)
        let reported = interests.filter(GarageRelation.isReported).count
        let added = interests.filter { $0.relationship == "profile_record" }.count
        let otherCount = interests.count - reported - added + ownedWithoutTitle
        let said: [String?] = [
            ownedCount > 0 ? "\(ownedCount.formatted()) owned" : nil,
            reported > 0 ? "\(reported.formatted()) reported as yours" : nil,
            added > 0 ? "\(added.formatted()) added by you" : nil,
            otherCount > 0 ? "\(otherCount.formatted()) other interest\(otherCount == 1 ? "" : "s")" : nil,
            previouslyOwned.isEmpty ? nil : "\(previouslyOwned.count.formatted()) previously owned",
            contributed.isEmpty ? nil : "\(contributed.count.formatted()) contributed",
            documenting.isEmpty ? nil : "\(documenting.count.formatted()) documenting",
        ]
        return said.compactMap { $0 }.joined(separator: " · ")
    }

    /// The list's denominator: every vehicle related to the account, and when it was read.
    func coverage(readAt: Date?, cachedAt: Date? = nil) -> String {
        let head = "\(total.formatted()) vehicle\(total == 1 ? "" : "s") in your garage: \(parts)"
        if let cachedAt {
            return head + " · saved \(cachedAt.formatted(date: .abbreviated, time: .shortened)), may be out of date"
        }
        return head + " · as of \(readAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "unknown time")"
    }
}

enum GarageCopy {
    static let organizeScope = "Review groups photos this app uploaded, with a capture date, by day and place. Photos from other sources or without a date still count here."
    static let documentingFooter = "Vehicles you're documenting, such as inventory you photograph for a business. Documenting a vehicle doesn't make it yours."
    static let contributedFooter = "Vehicles you photographed or added records to. The record doesn't state you own them, so their Work card offers an inspection, not a job post."

    static func visibility(_ row: GarageVehicleRow) -> String {
        row.isPublic ? "Public — anyone can open its profile" : "Private — only you and accounts it's shared with"
    }

    static func removal(_ row: GarageVehicleRow) -> String? {
        if row.merged_into_vehicle_id != nil { return "Merged into another vehicle record" }
        if let at = row.deleted_at { return "Removed from the record on \(at.prefix(10))" }
        return nil
    }
}
