// GuideVessels.swift — yachts heard by radio around the island.
//
// One row of v_island_vessel per hull: where it was last heard, since when, and
// the owner a publication reports. The feed runs hours behind, so every position
// carries its time. A row says where the yacht is, never who is aboard.

import SwiftUI
import MapKit

struct IslandVessel: Codable, Identifiable, Hashable {
    let vessel_id: LooseID
    let name: String?
    let rig: String?
    let length_m: Double?
    let flag: String?
    let lat: Double
    let lon: Double
    let first_heard: String?
    let last_heard: String?
    let presence: String?
    let reported_owner: String?
    let owner_wording: String?
    let owner_source: String?
    let owner_source_url: String?
    let owner_source_date: String?
    let support_vessel_to: String?
    let position_credit: String?

    static let columns = "vessel_id,name,rig,length_m,flag,lat,lon,first_heard,last_heard,presence,reported_owner,owner_wording,owner_source,owner_source_url,owner_source_date,support_vessel_to,position_credit"

    var id: String { vessel_id.value }
    var title: String { name.map { $0.isEmpty ? "Unnamed yacht" : $0.capitalized } ?? "Unnamed yacht" }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var lastHeard: Date? { LooseDate.parse(last_heard) }
    var firstHeard: Date? { LooseDate.parse(first_heard) }
    var heardLately: Bool { presence == "heard_here" }
    var metres: Double { length_m ?? 0 }
    var shape: String {
        [length_m.map { "\(Int($0.rounded())) m" },
         rig == "sail" ? "sailing yacht" : "motor yacht",
         flag.flatMap { Locale.current.localizedString(forRegionCode: $0) }.map { "\($0) flag" }]
            .compactMap { $0 }.joined(separator: " · ")
    }
    /// Source names without their addresses, each once; the sheet carries the addresses.
    static func creditNames(_ rows: [IslandVessel]) -> String {
        var names: [String] = []
        for credit in Set(rows.compactMap(\.position_credit)).sorted() {
            let bare = credit.replacingOccurrences(of: #"\s*\(https?://[^)]*\)"#, with: "", options: .regularExpression)
            for part in bare.components(separatedBy: ". ") {
                let name = part.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                if !name.isEmpty && !names.contains(name) { names.append(name) }
            }
        }
        return names.joined(separator: ", ")
    }
    /// The words follow how strongly the source says it.
    var ownerLabel: String {
        switch owner_wording {
        case "linked": "Reportedly linked to"
        case "associated": "Associated in reports with"
        default: "Reported owner"
        }
    }
    var sourceDay: String? {
        guard let owner_source_date, let d = LooseDate.parse(owner_source_date) else { return nil }
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate("d MMM yyyy")
        return f.string(from: d)
    }
}

/// One mark per hull, sized by length, faded when it hasn't been heard for two days.
struct VesselMark: View {
    let vessel: IslandVessel
    private var side: CGFloat { vessel.metres >= 60 ? 26 : vessel.metres >= 40 ? 21 : 16 }
    var body: some View {
        Image(systemName: vessel.rig == "sail" ? "sailboat.fill" : "ferry.fill")
            .font(.system(size: side * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(Color(red: 0.07, green: 0.24, blue: 0.42), in: Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
            .opacity(vessel.heardLately ? 1 : 0.55)
            .frame(minWidth: 28, minHeight: 28)
            .contentShape(Circle())
    }
}

/// The same hull from far out: a dot, still sized by length.
struct VesselDot: View {
    let vessel: IslandVessel
    private var side: CGFloat { vessel.metres >= 60 ? 10 : vessel.metres >= 40 ? 8 : 6 }
    var body: some View {
        Circle().fill(.white).frame(width: side, height: side)
            .overlay(Circle().strokeBorder(Color(red: 0.07, green: 0.24, blue: 0.42), lineWidth: 1.5))
            .opacity(vessel.heardLately ? 1 : 0.55)
            .frame(width: 22, height: 22).contentShape(Circle())
    }
}

struct VesselSheet: View {
    let vessel: IslandVessel
    var body: some View {
        List {
            Section {
                LabeledContent("Last heard here") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(AsOf.relative(vessel.lastHeard))
                        Text(AsOf.absolute(vessel.lastHeard)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let first = vessel.firstHeard {
                    LabeledContent("Here since at least", value: first.formatted(.dateTime.day().month(.wide)))
                }
            } header: {
                Text(vessel.shape).textCase(nil).font(.subheadline)
            } footer: {
                Text(["Position from the yacht’s own radio signal. It may have moved since.", vessel.position_credit]
                    .compactMap { $0 }.joined(separator: " "))
            }
            if let owner = vessel.reported_owner {
                Section {
                    LabeledContent(vessel.ownerLabel, value: owner)
                        .accessibilityIdentifier("vessel.owner")
                    if let source = vessel.owner_source {
                        if let url = vessel.owner_source_url.flatMap(URL.init(string:)) {
                            Link(destination: url) { sourceLine(source) }
                        } else { sourceLine(source) }
                    }
                } footer: { Text("As published. This doesn’t say who is aboard.") }
            }
            if let main = vessel.support_vessel_to {
                Section { LabeledContent("Reported support vessel to", value: main) }
            }
        }
        .navigationTitle(vessel.title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("vessel.sheet")
    }
    private func sourceLine(_ source: String) -> some View {
        Text([source, vessel.sourceDay].compactMap { $0 }.joined(separator: ", ")).font(.subheadline)
    }
}

/// Every yacht on the map, longest first.
struct VesselList: View {
    let vessels: [IslandVessel]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(vessels.sorted { $0.metres > $1.metres }) { v in
                NavigationLink(value: v) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(v.title).font(.headline)
                            if let owner = v.reported_owner {
                                Text("\(v.ownerLabel) \(owner)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let m = v.length_m { Text("\(Int(m.rounded())) m").monospacedDigit().foregroundStyle(.secondary) }
                    }
                }
            }
            .navigationTitle("Yachts around the island")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: IslandVessel.self) { VesselSheet(vessel: $0) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .accessibilityIdentifier("vessel.list")
    }
}
