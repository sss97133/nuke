// RootedValue.swift — the single nerve ending of the whole system.
//
// One primitive renders EVERY value in the app: a spec, a dollar in the ledger,
// a market estimate, a photo's detected intent, a day on the timeline. It shows
// the value, a trust glyph placing it on ONE universal ladder, and (when the atom
// carries a date) a freshness/decay line. A value with a real root beneath it
// drills to that root; a value without one renders honestly dim and REFUSES the
// tap — an empty/false drill is worse than honesty. The component renders only
// what it is given; it cannot invent an atom.
//
// This is the root-system contract made visual. Adopt it everywhere a value lives
// so a user who learns to read one row can read every row.

import SwiftUI
import UIKit

/// The trust ladder — one status vocabulary for every value, on every surface.
enum RootStatus {
    case proven        // owner-confirmed / receipted — the firmest rung
    case attributed    // sourced to a real observation/artifact, not yet owner-confirmed
    case projected     // modeled / estimated (comp value, unconfirmed labor)
    case pending       // a root may exist but isn't surfaced yet — drill says "tracing…"
    case conflicting   // observations disagree
    case refuted       // owner flagged wrong (superseded, never deleted)
    case recorded      // the record itself, no observation beneath it — dim, but opens to say so (the kit's legacy claim)
    case facade        // NO root beneath it — renders dim, never drills

    /// The status glyph. nil → the row falls back to the plain drill chevron
    /// (pending) or to nothing (facade).
    var glyph: String? {
        switch self {
        case .proven:      return "checkmark.seal.fill"
        case .attributed:  return "checkmark.seal"
        case .projected:   return "hourglass"
        case .pending:     return nil
        case .conflicting: return "exclamationmark.2"
        case .refuted:     return "xmark"
        case .recorded:    return nil
        case .facade:      return nil
        }
    }

    var glyphColor: Color {
        switch self {
        case .proven:      return .green
        case .conflicting: return .orange
        case .refuted:     return .red
        default:           return .secondary
        }
    }

    /// The value's ink. Only a facade or a refuted claim is demoted off primary.
    var valueColor: Color {
        switch self {
        case .facade, .refuted, .recorded: return .secondary
        default:                           return .primary
        }
    }

    var strikethrough: Bool { self == .refuted }

    /// A facade has no root — it must NOT offer a drill that bottoms out in nothing.
    var isDrillable: Bool { self != .facade }

    /// The honest sub-label under a value when it isn't itself a dated fact.
    var subscriptLabel: String? { self == .facade ? "unverified" : nil }
}

/// The single rooted-atom row. secondary label · monospaced value · trust glyph ·
/// optional decay subscript · drill (or honest no-drill). Matches the spec-table
/// grammar exactly so adopting it anywhere is visually seamless.
struct RootedValueView: View {
    let label: String
    let value: String
    var status: RootStatus = .pending
    /// A freshness line shown under the value (a date, or "aged · <date>"). NEVER
    /// fabricated — pass it only when the atom genuinely carries an observed date.
    var decay: String? = nil
    var vehicleLabel: JobVehicleLabel? = nil
    var vehicleId: String? = nil
    var onDrill: (() -> Void)? = nil

    private var drillable: Bool { status.isDrillable && onDrill != nil }

    var body: some View {
        Group {
            if drillable {
                Button { onDrill?() } label: { row }.buttonStyle(.plain)
            } else {
                row
            }
        }
        .contextMenu {
            if !value.isEmpty {
                Button { UIPasteboard.general.string = value } label: {
                    Label("Copy \(label)", systemImage: "doc.on.doc")
                }
            }
        }
    }

    private var row: some View {
        LabeledContent {
            HStack(spacing: 6) {
                VStack(alignment: .trailing, spacing: 1) {
                    Group {
                        if let vehicleLabel {
                            RecordedVehicleName(label: vehicleLabel, title: value, recordID: vehicleId)
                        } else {
                            Text(value)
                        }
                    }
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(status.valueColor)
                        .strikethrough(status.strikethrough)
                        .multilineTextAlignment(.trailing)
                    if let sub = decay ?? status.subscriptLabel {
                        Text(sub)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                // The status glyph IS the affordance. A drillable row with no glyph
                // (pending) falls back to the plain chevron; a facade shows nothing.
                if let g = status.glyph {
                    Image(systemName: g).font(.caption2).foregroundStyle(status.glyphColor)
                } else if drillable {
                    Image(systemName: "chevron.right.circle").font(.caption2).foregroundStyle(.blue)
                }
            }
        } label: {
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

/// Preserve the reader's exact title whenever its structured identity does not account for every word.
struct RecordedVehicleName: View {
    let label: JobVehicleLabel
    let title: String
    var recordID: String? = nil

    private var subjectID: UUID? {
        guard let id = (recordID ?? label.vehicleId).flatMap(UUID.init(uuidString:)) else { return nil }
        if let declared = label.vehicleId, UUID(uuidString: declared) != id { return nil }
        return id
    }

    var body: some View {
        if let subjectID, let year = label.year, let make = NukeDisplay.text(label.make),
           let model = NukeDisplay.text(label.model),
           [String(year), make, model, NukeDisplay.text(label.trim)].compactMap({ $0 })
            .joined(separator: " ").caseInsensitiveCompare(title) == .orderedSame {
            VehicleIdentityArtworkReader(subject: .init(vehicleID: subjectID.uuidString, year: year, make: make, model: model),
                                         batch: true) { art in
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Text(String(year))
                        MakeIdentityView(make: make, year: year, height: 16, maxWidth: 100,
                                         artwork: art.make, allowsBundledFallback: art.allowsBundledMake)
                            .markGroundFollowsScheme()
                        VehicleModelIdentityView(model: model, artwork: art.model, height: 16,
                                                 maxWidth: 140, title: [model, NukeDisplay.text(label.trim)]
                                                    .compactMap { $0 }.joined(separator: " "))
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    Text(title).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                // The combined name must keep the plain Text's static-text type: Garage rows are
                // found and opened by their title (staticTexts[title]) in UI tests and VoiceOver
                // treats the recorded name as a label, not a control.
                .accessibilityAddTraits(.isStaticText)
            }
        } else {
            Text(title)
        }
    }
}
