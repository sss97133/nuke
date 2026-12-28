// WhatsNew.swift — how the house hears from the builders now. One sheet per
// build: what changed, and what is waiting on the owner, in plain words.

import SwiftUI

enum WhatsNew {
    /// Bumped with CURRENT_PROJECT_VERSION in project.yml.
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"

    static let changes: [(glyph: String, title: String, detail: String)] = [
        ("cube", "Villas in 3D",
         "On Map, tap Villas in 3D. Choose a home, drag to turn it, pinch for detail or tap From above. The exterior is an estimate from photographs."),
        ("ferry", "Yachts in 3D",
         "On today’s map, tap the yacht count and choose 3D only. Past visits have their own list. The last signal shows when a yacht was heard here."),
        ("calendar", "Check a night",
         "Tap a villa’s calendar to see how many listings cover the date. Rates follow your selection and show which bedroom count the agency published."),
        ("tray", "Requests on this phone",
         "If the house is unavailable, you can save a request on your phone. Open Requests in Plans to send it later or remove it.")
    ]

    static let landing: [(glyph: String, title: String, detail: String)] = [
        ("calendar", "Reading restaurant calendars",
         "Slot seen means a time appeared when the booking page was checked. The restaurant confirms tables, admission and the size of your party."),
        ("bookmark", "Plans and requests",
         "Saving an event keeps a reminder. A table needs a separate confirmation. If the desk is offline you can copy your enquiry without sending it."),
        ("house", "Villa calendars",
         "A date may be blocked for a hold, a private stay or a reservation. The agency confirms the terms.")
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
