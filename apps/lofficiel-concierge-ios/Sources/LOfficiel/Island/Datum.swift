// Datum.swift — every number on the island is a Datum, and every Datum opens.
//
// Owner ruling 07-22: every datum is tappable and opens a plain-word definition
// sheet with its cite and as-of time. One primitive carries the value, what it
// means, where it came from, when it was observed, and whether it is an
// estimate. Nothing renders a bare number.

import SwiftUI

struct Datum: Identifiable, Hashable {
    var id: String { key }
    /// Stable key, e.g. "header.stays_booked".
    let key: String
    /// Short label shown under the value ("stays booked").
    let label: String
    /// The value as shown ("12", "$1.9M", "47%").
    let value: String
    /// Plain words: what this number is.
    let definition: String
    /// Where it comes from: the table or view and the job that writes it.
    let cite: String
    /// When the underlying rows were observed (nil = unknown, said so).
    let asOf: Date?
    /// True when the number is modelled rather than observed.
    let isEstimate: Bool
    /// Optional method line (how it is computed).
    var method: String? = nil
    /// Optional external source page.
    var sourceURL: URL? = nil

    /// The face value with the estimate mark. Estimates never appear unlabelled.
    var face: String { isEstimate ? "≈\(value)" : value }

    static func unknown(_ key: String, _ label: String, definition: String, cite: String) -> Datum {
        Datum(key: key, label: label, value: "—", definition: definition, cite: cite, asOf: nil, isEstimate: false)
    }
}

enum AsOf {
    private static let rel: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()
    private static let abs: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM, HH:mm"
        f.timeZone = TimeZone(identifier: "America/St_Barthelemy")
        return f
    }()
    /// "2 h ago" style, against now.
    static func relative(_ d: Date?) -> String {
        guard let d else { return "time unknown" }
        // Under a minute, and a server clock a second ahead of the phone's, both read as now.
        return Swift.abs(d.timeIntervalSinceNow) < 60 ? "just now" : rel.localizedString(for: d, relativeTo: .now)
    }
    /// "Wed 9 Dec, 05:15" in island time.
    static func absolute(_ d: Date?) -> String {
        guard let d else { return "time unknown" }
        return abs.string(from: d) + " island time"
    }
    /// Hours since the observation.
    static func ageHours(_ d: Date?) -> Double? {
        guard let d else { return nil }
        return Date.now.timeIntervalSince(d) / 3600
    }
}

/// The plain-word definition sheet.
struct DefinitionSheet: View {
    let datum: Datum
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(datum.face)
                            .font(.system(size: 44, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(datum.label).font(.headline).foregroundStyle(.secondary)
                        if datum.isEstimate {
                            Label("Estimate", systemImage: "wand.and.sparkles")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Color(uiColor: .secondarySystemFill), in: .capsule)
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section("What it means") {
                    Text(datum.definition).fixedSize(horizontal: false, vertical: true)
                }
                if let method = datum.method {
                    Section("How it is worked out") {
                        Text(method).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section("Source") {
                    Text(datum.cite).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if let url = datum.sourceURL {
                        Link(destination: url) {
                            Text(url.host() ?? url.absoluteString)
                        }
                    }
                }
                Section("As of") {
                    LabeledContent("Observed", value: AsOf.absolute(datum.asOf))
                    LabeledContent("Age", value: AsOf.relative(datum.asOf))
                }
            }
            .navigationTitle(datum.label.capitalizedFirst)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
