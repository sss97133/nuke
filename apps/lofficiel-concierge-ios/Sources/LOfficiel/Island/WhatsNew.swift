// WhatsNew.swift — how the house hears from the builders now. One sheet per
// build: what changed, and what is waiting on the owner, in plain words.

import SwiftUI

enum WhatsNew {
    /// Bumped with CURRENT_PROJECT_VERSION in project.yml.
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"

    static let changes: [(glyph: String, title: String, detail: String)] = [
        ("circle", "St Barth",
         "The app is now St Barth. The glass ball top left is its mark: tap it for this page."),
        ("checkmark.circle.fill", "Bookings: booked first",
         "The drawer opens on stays newly booked, newest first. Stays that came free again are under Freed."),
        ("moon.stars", "Tonight, with times",
         "Tonight's parties and events with their start time (All day when the source gives only the date), then each restaurant's tables against its usual night, then island notices (water, power)."),
        ("map", "The island, framed",
         "The map opens on St Barth itself, in the plain map. The globe mark switches to satellite."),
        ("hand.tap", "Every mark answers",
         "Each button at the top and each filter now opens on the first tap."),
        ("rectangle.3.group", "The island's numbers, live",
         "Stays booked since the last calendar read and their value, villas taken on New Year's Eve, tables taken tonight, people on the island on New Year's Eve. Checked every minute; tap any number for what it means, its source and when it was read. Estimates are marked ≈."),
        ("house", "Villa pages",
         "Next nights as squares, each agency's rate side by side with the spread, who lists it, its booking history, nearby dining and events, and Request."),
        ("hand.raised", "Request in one tap",
         "Request goes to the house at once and shows its status in the tray. Nothing is booked or paid until you confirm with the house."),
    ]

    /// What is still landing, in plain words, so an empty corner reads as "not yet", not "broken".
    static let landing: [(glyph: String, title: String, detail: String)] = [
        ("dollarsign.circle", "Booking values",
         "Only stays seen on the newest calendar read carry a value so far; older ones show a dash."),
        ("fork.knife", "Restaurant tables",
         "17 restaurants publish their tables online and are read daily at 16:00; the rest show grey until they do."),
        ("car", "Rental cars", "Read daily; not on the map yet."),
        ("sailboat", "Yachts and the harbour", "Not read yet."),
    ]

    /// Items waiting on the owner. Empty: nothing here needs him.
    static let waiting: [(glyph: String, title: String, detail: String)] = []
}

struct WhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(WhatsNew.changes, id: \.title) { c in
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.title).font(.headline)
                                Text(c.detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: c.glyph).foregroundStyle(Color.lofficielRed) }
                        .padding(.vertical, 4)
                    }
                } header: { Text("In this build") }
                Section {
                    ForEach(WhatsNew.landing, id: \.title) { w in
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(w.title).font(.headline)
                                Text(w.detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: w.glyph).foregroundStyle(.secondary) }
                        .padding(.vertical, 4)
                    }
                } header: { Text("Still landing") }
                if !WhatsNew.waiting.isEmpty {
                    Section {
                        ForEach(WhatsNew.waiting, id: \.title) { w in
                            Label {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(w.title).font(.headline)
                                    Text(w.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: w.glyph) }
                            .padding(.vertical, 4)
                        }
                    } header: { Text("Waiting on you") }
                }
                Section {
                    LabeledContent("Build", value: WhatsNew.build)
                }
            }
            .navigationTitle("What's new")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
        }
        .accessibilityIdentifier("whatsnew")
    }
}
