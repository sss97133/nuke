// WhatsNew.swift — how the house hears from the builders now. One sheet per
// build: what changed, and what is waiting on the owner, in plain words.

import SwiftUI

enum WhatsNew {
    /// Bumped with CURRENT_PROJECT_VERSION in project.yml.
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"

    static let changes: [(glyph: String, title: String, detail: String)] = [
        ("map", "The island is the front page",
         "Every villa, restaurant table, tonight's events and the harbour are pins on one map. Pins group when zoomed out; tap a group to open it up, tap a pin for its page."),
        ("circle.lefthalf.filled", "Pins show tonight",
         "Red: taken or full tonight. Green: free or open. Orange: the restaurant takes requests only. Grey: no calendar we read covers tonight."),
        ("rectangle.3.group", "The island's numbers, live",
         "The glass bar at the top: stays booked since the last read and their value, New Year's Eve villa fill, tables taken tonight, people on the island. Tap any number for what it means, where it comes from and when it was read. Estimates are marked ≈."),
        ("list.bullet.rectangle", "Latest bookings",
         "Pull up the drawer: each new stay with area, bedrooms, dates and its estimated value. Tap one to open the villa."),
        ("house", "Villa pages",
         "Next nights as squares, every agency's rate side by side with the spread, who lists it, its booking history, and the nearest dining and events."),
        ("moon.stars", "Tonight",
         "Parties and events, and each restaurant's tables tonight against its own usual night. Request-only restaurants are marked."),
        ("hand.tap", "Request in one tap",
         "Every page has Request. It goes to the house straight away and shows its status here, in the tray at the top. Nothing is booked or paid until you confirm with the house."),
        ("books.vertical", "The reading room",
         "Still one tap away (the books mark) and always comes back to the map."),
    ]

    /// Items waiting on the owner. Plain words; nothing here is a question we could answer ourselves.
    static let waiting: [(glyph: String, title: String, detail: String)] = [
        ("signature", "Distribution certificate",
         "TestFlight builds need an Apple Distribution certificate on the Mac (Xcode → Settings → Accounts → Manage Certificates → + Apple Distribution)."),
    ]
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
