// WhatsNew.swift — how the house hears from the builders now. One sheet per
// build: what changed, and what is waiting on the owner, in plain words.

import SwiftUI

enum WhatsNew {
    /// Bumped with CURRENT_PROJECT_VERSION in project.yml.
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"

    static let changes: [(glyph: String, title: String, detail: String)] = [
        ("map", "The map follows you",
         "Move or zoom the map to see listings in view. Tap the arrows to fit all pins. Hold them to switch between satellite and street maps."),
        ("hand.draw", "Back to your event",
         "Tap a venue on an event page. Swipe down or use Back to return to the same event."),
        ("clock", "On island time",
         "Countdowns follow the published programme. An artist’s exact set time may still be unconfirmed. Tap the flyer or the source to check."),
        ("location", "Find your neighbourhood",
         "Choose an area near your stay or tap Near me. Distances are straight lines. Your position stays on your device."),
        ("fork.knife", "Dinner for your party",
         "Change the number of guests to see a sample total where menu prices are available. Confirm special menus and minimum spend with the house."),
        ("bag", "Before dinner",
         "Open a Gustavia dinner to see a nearby boutique when the hours fit. Choose a later dinner to compare stops."),
        ("book", "From the magazine",
         "Search the archive by cover subject or house. Follow a photo credit to the issue.")
    ]

    static let landing: [(glyph: String, title: String, detail: String)] = [
        ("calendar", "Reading restaurant calendars",
         "Table available means a time appeared when the booking page was checked. The restaurant confirms tables, admission and the size of your party."),
        ("bookmark", "Plans and requests",
         "Saving an event keeps a reminder. A table needs a separate confirmation. If the house isn’t taking requests, you can save yours on this phone."),
        ("house", "Villa calendars",
         "Dates marked taken or released reflect changes to a calendar. They cannot establish who booked or what was paid.")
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
                } header: { Text("Reading the guide") }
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
