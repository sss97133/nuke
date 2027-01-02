// GlassCardPanel.swift — what a place on the card says, where it comes from, and the rule that put it there.

import SwiftUI

extension GlassCardRows {
    /// What is known at a layer's place: the facts of its axis, or of its zone.
    func facts(at l: Layer) -> [Fact] { facts.filter { l.axis == nil ? $0.zone == l.zone : $0.axis == l.axis } }

    /// The layer a finger meant, `at` in card mm: the nearest small part within 3 mm, so a line of small print can be hit, else the
    /// photo under it. nil: the card itself, or a part with nothing behind it.
    func layer(at: CGPoint) -> Layer? {
        var small: (layer: Layer, off: CGFloat, area: CGFloat)?, large: (layer: Layer, area: CGFloat)?
        for l in layers where l.zone != nil {
            guard let f = l.frame, !facts(at: l).isEmpty else { continue }
            let dx: CGFloat = max(f.minX - at.x, 0, at.x - f.maxX), dy: CGFloat = max(f.minY - at.y, 0, at.y - f.maxY)
            let off = hypot(dx, dy), area = f.width * f.height
            if area > 1100 {    // a fifth of the card: the photo. The board and the frame are no place of their own
                if off == 0, l.datum != nil, area < large?.area ?? .infinity { large = (l, area) }
            } else if off < 3, small.map({ (off, area) < ($0.off, $0.area) }) ?? true {
                small = (l, off, area)
            }
        }
        return small?.layer ?? large?.layer
    }
}

/// One place on a card, opened.
struct GlassCardPlace: Identifiable {
    let layer: GlassCardRows.Layer
    var id: String { "\(layer.zone ?? "") \(layer.axis ?? "")" }

    var name: String {
        switch layer.zone {
        case "state"?: return "Listing status"
        case "name"?, "make"?: return "Name"
        case "figure"?: return "Power"
        case "info"?, "specs"?: return "The car"
        case "set"?: return "Set"
        case "rule"?: return "Case"
        case "source"?: return "Listed on"
        case "imprint"?: return "Design"
        default: return (layer.axis ?? layer.zone ?? "card").capitalized
        }
    }
}

struct GlassCardPanel: View {
    let card: GlassCardRows
    let place: GlassCardPlace
    @Environment(\.dismiss) private var dismiss

    /// The place's facts, the one that was tapped first.
    private var facts: [GlassCardRows.Fact] {
        let l = place.layer, mine = card.facts(at: l)
        return mine.filter { $0.datum == l.datum } + mine.filter { $0.datum != l.datum }
    }
    /// The case is the sum of the axes; any other place shows its own.
    private var axes: [GlassCardRows.Axis] { (card.axes ?? []).filter { place.layer.zone == "rule" || $0.axis == place.layer.axis } }
    private var rules: [String] {
        var said: [String] = []
        for l in card.layers where l.zone == place.layer.zone && l.axis == place.layer.axis && l.datum != nil {
            if let why = l.why, !said.contains(why) { said.append(why) }
        }
        return said
    }
    private var readers: [String] { Array(Set(facts.compactMap(\.source))).sorted() }

    var body: some View {
        NavigationStack {
            List {
                Section { ForEach(facts, id: \.datum) { GlassCardFact(fact: $0) } }
                if !axes.isEmpty {
                    Section(place.layer.zone == "rule" ? "What it scored" : "What it counts for") {
                        ForEach(axes, id: \.axis) { a in
                            VStack(alignment: .leading, spacing: 2) {
                                LabeledContent(a.axis.capitalized, value: a.points.map { abs($0) == 1 ? "\($0) point" : "\($0) points" } ?? "Not scored yet")
                                if let rule = a.says ?? a.rule { Text(rule).font(.footnote).foregroundStyle(.secondary) }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if !rules.isEmpty || !readers.isEmpty {
                    Section {
                        DisclosureGroup("How this is shown") {
                            ForEach(rules, id: \.self) { Text($0).font(.footnote) }
                            ForEach(readers, id: \.self) { Text($0).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled) }
                        }
                    }
                }
            }
            .navigationTitle(place.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("glass-card-panel")
    }
}

/// One fact: its value, what it means, where it comes from and when it was read.
private struct GlassCardFact: View {
    let fact: GlassCardRows.Fact

    private var name: String { fact.label ?? fact.datum.replacingOccurrences(of: "_", with: " ").capitalized }
    /// nil: the label says it all ("No bids yet").
    private var value: String? {
        if let words = fact.words { return words }
        if let moment = fact.moment.flatMap(GlassCardRows.date) { return moment.formatted(date: .abbreviated, time: .shortened) }
        return fact.which == "unknown" ? "Not on record" : nil
    }
    private var origin: String? {
        let basis = fact.basis.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        let read = fact.asOf.flatMap(GlassCardRows.date).map { "read " + $0.formatted(date: .abbreviated, time: .shortened) }
        let said = [basis, read].compactMap { $0 }.joined(separator: ", ")
        return said.isEmpty ? nil : said
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let value { LabeledContent(name, value: value) } else { Text(name) }
            if let note = fact.note { Text(note).font(.subheadline) }
            if let origin { Text(origin).font(.footnote).foregroundStyle(.secondary) }
            if let url = fact.url.flatMap(URL.init(string:)) {
                Link(destination: url) { Label("Open the source", systemImage: "arrow.up.right.square").font(.footnote.weight(.semibold)) }
                    .frame(minHeight: 44)
            }
        }
        .accessibilityElement(children: .contain)
    }
}
