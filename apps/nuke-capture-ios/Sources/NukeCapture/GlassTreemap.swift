// GlassTreemap.swift — the one treemap the app draws.
//
// Every market map on the phone renders through this file: the confirmed-sales ledger (LedgerMapView, the
// Trends tab) and the open-lot board (LiveInventoryMapView). One node model, one squarified layout, one
// view. The groups are solid tinted blocks and the leaves inside them are flat colour: the
// map is content, so none of it is glass. Nothing here computes a market number: values arrive from the readers, and the
// only arithmetic is the share of a parent (value ÷ parent value) and the part of a parent its listed
// children do not reach (parent − Σ children), each labelled as what it is.

import SwiftUI

/// One cell of the map. `id` is unique across levels (the host prefixes it with the level); `value` is the
/// area, in the map's single unit. Children make it a group: a panel with its own cells inside.
struct TreemapDatum: Identifiable, Hashable {
    enum Kind: Hashable {
        /// A row a reader returned.
        case item
        /// Cells too small to read at this size, collected in one cell that opens them in place.
        case folded
        /// The part of the parent the listed children do not reach (a reader's row limit, a missing year).
        case unitemized
    }

    let id: String
    var label: String
    var value: Double
    var count: Int? = nil
    var children: [TreemapDatum] = []
    var kind: Kind = .item
    /// Replaces the value line (the comparison move, for example).
    var note: String? = nil
    /// A data colour (the comparison lens). nil = the group's identity colour.
    var tint: Color? = nil
    /// A make name: the cell shows its wordmark instead of plain text where one exists.
    var wordmark: String? = nil
    /// Whether tapping the cell opens it. Unitemized cells explain themselves and open nothing.
    var opens: Bool = true
}

enum TreemapLayout {
    struct Cell<T> { let item: T; let rect: CGRect }

    /// Squarified layout (Bruls, Huizing, van Wijk): near-square cells so labels stay readable. Areas are
    /// exactly proportional to `area`; items with no area are dropped; rects tile `bounds` with no overlap.
    static func squarify<T>(_ items: [(item: T, area: Double)], in bounds: CGRect) -> [Cell<T>] {
        let items = items.filter { $0.area > 0 && $0.area.isFinite }
        guard !items.isEmpty, bounds.width > 0, bounds.height > 0 else { return [] }
        let total = items.reduce(0.0) { $0 + $1.area }
        let scale = Double(bounds.width * bounds.height) / total
        let scaled = items.map { (item: $0.item, area: $0.area * scale) }
        var result: [Cell<T>] = []
        result.reserveCapacity(scaled.count)
        var rect = bounds
        var row: [(item: T, area: Double)] = []

        func worst(_ r: [(item: T, area: Double)], _ w: Double) -> Double {
            guard !r.isEmpty, w > 0 else { return .infinity }
            let s = r.reduce(0.0) { $0 + $1.area }
            let mx = r.map(\.area).max() ?? 0, mn = r.map(\.area).min() ?? 0
            guard s > 0, mn > 0 else { return .infinity }
            return max(w * w * mx / (s * s), s * s / (w * w * mn))
        }
        func layoutRow(_ r: [(item: T, area: Double)], last: Bool) {
            let s = r.reduce(0.0) { $0 + $1.area }
            guard s > 0, rect.width > 0, rect.height > 0 else { return }
            let horizontal = rect.width >= rect.height
            // A wide rect takes a column the full height; a tall one a row the full width.
            var thickness = s / Double(horizontal ? rect.height : rect.width)
            if last { thickness = Double(horizontal ? rect.width : rect.height) }   // absorb rounding
            var pos = horizontal ? Double(rect.minY) : Double(rect.minX)
            let span = Double(horizontal ? rect.height : rect.width)
            for (i, it) in r.enumerated() {
                var len = it.area / s * span
                if i == r.count - 1 { len = (horizontal ? Double(rect.maxY) : Double(rect.maxX)) - pos }
                let rr = horizontal
                    ? CGRect(x: rect.minX, y: pos, width: thickness, height: len)
                    : CGRect(x: pos, y: rect.minY, width: len, height: thickness)
                result.append(Cell(item: it.item, rect: rr))
                pos += len
            }
            rect = horizontal
                ? CGRect(x: rect.minX + thickness, y: rect.minY, width: max(0, rect.width - thickness), height: rect.height)
                : CGRect(x: rect.minX, y: rect.minY + thickness, width: rect.width, height: max(0, rect.height - thickness))
        }

        var i = 0
        while i < scaled.count {
            let it = scaled[i]
            let w = Double(min(rect.width, rect.height))
            if row.isEmpty || worst(row + [it], w) <= worst(row, w) {
                row.append(it); i += 1
            } else {
                layoutRow(row, last: false); row = []
            }
        }
        layoutRow(row, last: true)
        return result
    }

    /// Keep the largest cells that stay readable in `area` square points; collect the rest into one folded
    /// cell that holds them. Nothing is dropped: the folded cell's value is the sum of what it holds.
    static func fold(_ nodes: [TreemapDatum], area: CGFloat, minCellArea: CGFloat, noun: String,
                     id: String) -> [TreemapDatum] {
        // Real cells first, largest first; every remainder (a reader's "rest" row, an earlier fold) goes last, so
        // squarify lays it bottom-right and the top-left slot, the one read first, is always a real thing.
        let positive = nodes.filter { $0.value > 0 }
        let sorted = positive.filter { $0.kind == .item }.sorted { $0.value > $1.value }
        let rest = positive.filter { $0.kind != .item }.sorted { $0.value > $1.value }
        let total = positive.reduce(0.0) { $0 + $1.value }
        guard total > 0, area > 0, sorted.count > 3 else { return sorted + rest }
        var cut = sorted.firstIndex { CGFloat($0.value / total) * area < minCellArea } ?? sorted.count
        // A fold of one or two cells hides more than it saves; keep at least the largest cell.
        guard cut < sorted.count - 2 else { return sorted + rest }
        cut = max(1, cut)
        let folded = Array(sorted[cut...])
        guard folded.count > 1 else { return sorted + rest }
        let cell = TreemapDatum(id: id, label: "+\(folded.count) \(noun)",
                                value: folded.reduce(0) { $0 + $1.value },
                                count: folded.allSatisfy { $0.count != nil } ? folded.reduce(0) { $0 + ($1.count ?? 0) } : nil,
                                children: folded, kind: .folded)
        return Array(sorted[..<cut]) + [cell] + rest
    }

    /// Fold, then lay out; when a kept cell comes out as a sliver (a side under `minSide`), fold harder.
    /// Area alone lets a long thin strip through at the end of a squarified row.
    static func foldAndLay(_ nodes: [TreemapDatum], in rect: CGRect, minCellArea: CGFloat, minSide: CGFloat,
                           noun: String, id: String) -> [Cell<TreemapDatum>] {
        var minArea = minCellArea
        var laid: [Cell<TreemapDatum>] = []
        for _ in 0..<6 {
            let kept = fold(nodes, area: rect.width * rect.height, minCellArea: minArea, noun: noun, id: id)
            laid = squarify(kept.map { (item: $0, area: $0.value) }, in: rect)
            let sliver = laid.contains { $0.item.kind == .item && min($0.rect.width, $0.rect.height) < minSide }
            if !sliver { break }
            minArea *= 1.6
        }
        return laid
    }

    /// Append the part of a parent its children do not reach, when it is more than 0.2% of the parent.
    /// Both sides come from readers (the parent's row and the children's rows); the cell is labelled with why.
    static func reconcile(_ children: [TreemapDatum], parentValue: Double?, parentCount: Int?,
                          label: String, id: String) -> [TreemapDatum] {
        guard let pv = parentValue, pv > 0 else { return children }
        let listed = children.reduce(0.0) { $0 + max(0, $1.value) }
        let gap = pv - listed
        guard gap > pv * 0.002 else { return children }
        let listedCount = children.reduce(0) { $0 + ($1.count ?? 0) }
        let missingCount = parentCount.map { max(0, $0 - listedCount) }
        return children + [TreemapDatum(id: id, label: label, value: gap, count: missingCount,
                                        kind: .unitemized, opens: false)]
    }

    static func share(_ part: Double, of whole: Double) -> String {
        guard whole > 0 else { return "—" }
        let p = part / whole * 100
        if p >= 10 { return "\(Int(p.rounded()))%" }
        if p >= 0.1 { return String(format: "%.1f%%", p) }
        return "<0.1%"
    }

    /// Stable identity hue for a group: the same make is the same colour on every screen and every launch.
    /// No green and no red: those say met or not met, up or down.
    static func hue(for key: String) -> Color {
        let palette: [Color] = [.blue, .teal, .orange, .pink, .purple, .indigo, .mint, .cyan, .yellow, .brown]
        var h: UInt64 = 1469598103934665603
        for b in key.lowercased().utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return palette[Int(h % UInt64(palette.count))]
    }
}

/// The map. `scope` is what is being divided: its label and value head the frame and are the denominator
/// for every share. At the root (`nested`), each top cell with children is a glass group with its own
/// cells inside; below the root the scope itself is the one glass frame and its children are the cells.
struct GlassTreemapView: View {
    let nodes: [TreemapDatum]
    let scope: TreemapDatum
    var root: Bool = false
    /// Below the root the frame writes the scope's name and value. False where the page above the map already says both.
    var titled: Bool = true
    var loading: Bool = false
    var unit: (Double) -> String = LedgerMap.money
    var countNoun: String = "sales"
    var valueTitle: String = "Confirmed sales"
    /// The whole market, for the inspector's third share (the reference's "% of Total"); nil at the root.
    var market: TreemapDatum? = nil
    var onOpen: (TreemapDatum, TreemapDatum?) -> Void = { _, _ in }
    /// Pinch in below the root: up one level (the host's back).
    var onZoomOut: () -> Void = {}

    @Namespace private var ns
    @State private var openedFold: TreemapDatum?
    @Environment(\.horizontalSizeClass) private var hClass

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let wide = size.width >= 600
            ZStack(alignment: .topLeading) {
                if let fold = openedFold {
                    frame(fold, parent: scope, in: CGRect(origin: .zero, size: size), wide: wide, back: true)
                } else if root {
                    rootLayer(size: size, wide: wide)
                } else {
                    frame(scope, parent: nil, in: CGRect(origin: .zero, size: size), wide: wide, back: false)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .simultaneousGesture(MagnifyGesture(minimumScaleDelta: 0.06).onEnded { pinch($0, size: size, wide: wide) })
        }
        .onChange(of: scope.id) { _, _ in openedFold = nil }
        .animation(ExploreGlassMotion.curve, value: openedFold?.id)
    }

    // MARK: Root: groups side by side

    @ViewBuilder private func rootLayer(size: CGSize, wide: Bool) -> some View {
        let gap: CGFloat = wide ? 8 : 5
        let laid = rootLaid(size: size, wide: wide)
        ForEach(laid, id: \.item.id) { cell in
            let r = cell.rect.insetBy(dx: gap / 2, dy: gap / 2)
            // Only a real make is a group; a remainder ("Other makes", "+N more") is one tile that opens in place.
            if !Self.drawable(r) {
                EmptyView()
            } else if rootForm(cell.item, r, wide: wide) == .group {
                group(cell.item, in: r, wide: wide)
            } else if rootForm(cell.item, r, wide: wide) == .bucket {
                // A remainder big enough to read: a plain ground (no make's colour), its makes inside in their own.
                group(cell.item, in: r, wide: wide, bucket: true)
            } else {
                glassTile(cell.item, parent: scope, in: r)
            }
        }
    }

    /// A group: a solid panel, its header (name, value, share) opens it; its cells open themselves.
    @ViewBuilder private func group(_ node: TreemapDatum, in r: CGRect, wide: Bool, bucket: Bool = false) -> some View {
        let hue = bucket ? Color.secondary : (node.tint ?? TreemapLayout.hue(for: node.wordmark ?? node.label))
        let headH: CGFloat = r.width >= 150 ? 26 : 22
        let laid = groupLaid(node, size: r.size, wide: wide)
        ZStack(alignment: .topLeading) {
            Button { open(node, parent: nil) } label: {
                header(node, parent: scope, width: r.width, height: headH)
            }
            .buttonStyle(.plain)
            .contextMenu { openButton(node, parent: nil) } preview: { inspector(node, parent: scope) }
            .accessibilityLabel(accessibility(node, parent: scope))
            ForEach(laid, id: \.item.id) { c in
                let cr = c.rect.insetBy(dx: 0.5, dy: 0.5)
                let own = bucket && c.item.kind == .item ? TreemapLayout.hue(for: c.item.wordmark ?? c.item.label) : hue
                if Self.drawable(cr) { leaf(c.item, parent: node, hue: own, in: cr) }
            }
        }
        .frame(width: r.width, height: r.height, alignment: .topLeading)
        // Cells inside follow the group's corners; the group follows the screen's (or its frame's).
        .containerShape(.rect(cornerRadius: 12))
        .clipShape(Self.shape(minimum: 12))
        // The ground is the group itself, so its header and cells ride on top of it.
        .background { Self.ground(hue.opacity(bucket ? 0.04 : 0.14), in: Self.shape(minimum: 12)) }
        .matchedGeometryEffect(id: node.id, in: ns)
        .padding(.leading, r.minX).padding(.top, r.minY)
    }

    // MARK: Below the root: the scope is the frame

    @ViewBuilder private func frame(_ node: TreemapDatum, parent: TreemapDatum?, in r: CGRect, wide: Bool, back: Bool) -> some View {
        let hue = node.tint ?? TreemapLayout.hue(for: node.wordmark ?? node.label)
        let headH: CGFloat = wide ? 40 : 34
        let source = back ? node.children : nodes
        let laid = frameLaid(node, source: source, size: r.size, wide: wide)
        ZStack(alignment: .topLeading) {
            if back || titled {
                HStack(spacing: 8) {
                    if back {
                        Button { openedFold = nil } label: {
                            Image(systemName: "chevron.left").font(.subheadline.weight(.semibold))
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Back to \(scope.label)")
                    }
                    header(node, parent: parent, width: r.width - (back ? 44 : 0), height: headH, large: true)
                }
                .padding(.leading, back ? 6 : 0)
            }
            if loading && source.isEmpty {
                ProgressView().frame(width: r.width, height: r.height)
            } else {
                ForEach(laid, id: \.item.id) { c in
                    let cr = c.rect.insetBy(dx: 0.75, dy: 0.75)
                    // An opened remainder holds other things (makes, families): each keeps its own colour.
                    let own = back && c.item.kind == .item ? TreemapLayout.hue(for: c.item.wordmark ?? c.item.label) : hue
                    if Self.drawable(cr) { leaf(c.item, parent: node, hue: own, in: cr) }
                }
            }
        }
        .frame(width: r.width, height: r.height, alignment: .topLeading)
        .containerShape(.rect(cornerRadius: wide ? 18 : 14))
        .clipShape(Self.shape(minimum: wide ? 18 : 14))
        .background { Self.ground(hue.opacity(0.12), in: Self.shape(minimum: wide ? 18 : 14)) }
        .matchedGeometryEffect(id: node.id, in: ns)
        .transition(.opacity)
    }

    // MARK: Cells

    @ViewBuilder private func header(_ node: TreemapDatum, parent: TreemapDatum?, width: CGFloat, height: CGFloat, large: Bool = false) -> some View {
        HStack(spacing: 6) {
            if let make = node.wordmark, width >= 110 {
                MakeIdentityView(make: make, height: large ? 18 : 13, maxWidth: max(40, width * 0.5)).markGroundFollowsScheme()
                    .font(.system(size: large ? 17 : 13, weight: .semibold))
                    .lineLimit(1)
            } else {
                Text(node.label)
                    .font(.system(size: large ? 17 : 13, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            if width >= 120, node.value > 0 {
                Text(unit(node.value))
                    .font(.system(size: large ? 13 : 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            Spacer(minLength: 0)
            if large, let p = parent, width >= 260 {
                let pct = TreemapLayout.share(node.value, of: p.value)
                ViewThatFits(in: .horizontal) {
                    Text("\(pct) of \(p.label)").fixedSize()
                    Text(pct).fixedSize()
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, large ? 12 : 8)
        .frame(width: max(0, width), height: height, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// A cell standing alone at the root (a group too small to show its own cells, or a fold).
    @ViewBuilder private func glassTile(_ node: TreemapDatum, parent: TreemapDatum, in r: CGRect) -> some View {
        let hue = node.tint ?? TreemapLayout.hue(for: node.wordmark ?? node.label)
        Button { open(node, parent: nil) } label: {
            Color.clear
                .overlay(alignment: .topLeading) { cellLabel(node, parent: parent, size: r.size, ink: .primary) }
                .frame(width: max(0, r.width), height: max(0, r.height), alignment: .topLeading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A tint that says something (a rise, a fall) shows at its own strength, as in the flat cells. A name's hue is a
        // wash, and a remainder (a fold, "Other makes") is fainter still: it is where the rest went, not a thing of its own.
        .background {
            Self.ground(node.tint ?? hue.opacity(node.kind == .item ? 0.16 : 0.05),
                        in: Self.shape(minimum: min(12, min(r.width, r.height) / 3)))
        }
        .contextMenu { openButton(node, parent: nil) } preview: { inspector(node, parent: parent) }
        .accessibilityLabel(accessibility(node, parent: parent))
        .matchedGeometryEffect(id: node.id, in: ns)
        .padding(.leading, r.minX).padding(.top, r.minY)
    }

    /// A flat cell inside a glass group or frame: the colour the glass sits over.
    @ViewBuilder private func leaf(_ node: TreemapDatum, parent: TreemapDatum, hue: Color, in r: CGRect) -> some View {
        let fill: Color = {
            if let t = node.tint { return t }
            switch node.kind {
            case .item: return hue.opacity(0.30)
            case .folded: return hue.opacity(0.14)
            case .unitemized: return Color.secondary.opacity(0.10)
            }
        }()
        Button { if node.opens { open(node, parent: parent) } } label: {
            fill
                .overlay(alignment: .topLeading) {
                    cellLabel(node, parent: parent, size: r.size, ink: node.kind == .unitemized ? .secondary : .primary)
                }
                .frame(width: max(0, r.width), height: max(0, r.height), alignment: .topLeading)
                // Square inside, rounded only where the cell meets its group's corner.
                .clipShape(ConcentricRectangle())
                .overlay(ConcentricRectangle().stroke(hue.opacity(node.kind == .unitemized ? 0.15 : 0.35), lineWidth: 0.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if node.opens { openButton(node, parent: parent) }
        } preview: { inspector(node, parent: parent) }
        .accessibilityLabel(accessibility(node, parent: parent))
        .accessibilityAddTraits(node.opens ? .isButton : [])
        .matchedGeometryEffect(id: node.id, in: ns)
        .padding(.leading, r.minX).padding(.top, r.minY)
    }

    @ViewBuilder private func cellLabel(_ node: TreemapDatum, parent: TreemapDatum, size: CGSize, ink: Color) -> some View {
        let big = size.width >= 150 && size.height >= 86
        // A cell that holds a large share of its frame names itself at a size that reads across the room;
        // the price stays small beside it (Codex: a price is small and sits next to its label).
        let huge = size.width >= 260 && size.height >= 180
        let mid = size.width >= 70 && size.height >= 40
        let small = size.width >= 26 && size.height >= 15
        let tiny = !mid && (size.width < 44 || size.height < 24)
        if small {
            VStack(alignment: .leading, spacing: 2) {
                if let make = node.wordmark, size.width >= 96, size.height >= 34 {
                    MakeIdentityView(make: make, height: huge ? 26 : (big ? 18 : 12), maxWidth: max(30, size.width - 14)).markGroundFollowsScheme()
                        .font(.system(size: huge ? 24 : (big ? 16 : 12), weight: .semibold))
                        .lineLimit(1)
                } else {
                    Text(node.label)
                        .font(.system(size: huge ? 24 : (big ? 16 : (mid ? 13 : (tiny ? 8 : 10))), weight: .semibold))
                        .lineLimit(big ? 2 : 1).minimumScaleFactor(0.7)
                        .foregroundStyle(ink)
                }
                if mid {
                    Text(node.note ?? unit(node.value))
                        .font(.system(size: huge ? 13 : (big ? 12 : 10), design: .monospaced))
                        .foregroundStyle(ink.opacity(0.7))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                if big, node.kind == .folded, !node.children.isEmpty {
                    Text(node.children.prefix(5).map(\.label).joined(separator: ", ") + (node.children.count > 5 ? ", …" : ""))
                        .font(.system(size: 11))
                        .foregroundStyle(ink.opacity(0.6))
                        .lineLimit(3)
                } else if big, let c = node.count {
                    Text("\(counted(c)) · \(TreemapLayout.share(node.value, of: parent.value))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ink.opacity(0.55))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .padding(huge ? 14 : (big ? 9 : (tiny ? 2 : 5)))
        }
    }

    // MARK: Inspector (long press): the reference's hover card

    @ViewBuilder private func inspector(_ node: TreemapDatum, parent: TreemapDatum) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let make = node.wordmark {
                MakeIdentityView(make: make, height: 22, maxWidth: 220).font(.title3.weight(.semibold)).markGroundFollowsScheme()
            } else {
                Text(node.label).font(.title3.weight(.semibold)).lineLimit(2)
            }
            row(node.kind == .unitemized ? "Not itemized" : valueTitle, unit(node.value))
            if let c = node.count { row(countNoun.capitalized, c.formatted()) }
            row("Share of \(parent.label)", TreemapLayout.share(node.value, of: parent.value))
            if parent.id != scope.id {
                row("Share of \(scope.label)", TreemapLayout.share(node.value, of: scope.value))
            }
            if let m = market, m.id != parent.id, m.id != scope.id, m.value > 0 {
                row("Share of \(m.label)", TreemapLayout.share(node.value, of: m.value))
            }
            if let note = node.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
            if node.kind == .unitemized {
                Text(node.opens ? "The rest of \(parent.label), together. Open \(parent.label) to see each one."
                                : "The part of \(parent.label) its listed rows do not reach.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if node.kind == .folded {
                Text("\(node.children.count) cells too small to read here. Open to see them.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(width: 300, alignment: .leading)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(v).font(.system(.subheadline, design: .monospaced).weight(.semibold)).monospacedDigit()
        }
    }

    @ViewBuilder private func openButton(_ node: TreemapDatum, parent: TreemapDatum?) -> some View {
        Button { open(node, parent: parent) } label: { Label("Open \(node.label)", systemImage: "arrow.up.left.and.arrow.down.right") }
    }

    private func accessibility(_ node: TreemapDatum, parent: TreemapDatum) -> String {
        var s = "\(node.label), \(unit(node.value))"
        if let c = node.count { s += ", " + counted(c) }
        s += ", \(TreemapLayout.share(node.value, of: parent.value)) of \(parent.label)"
        return s
    }

    /// Corners concentric with the container (the screen at the root, the frame inside it): a group in the
    /// screen's corner takes the screen's curve less the gap; anywhere else it takes `minimum`.
    // MARK: Layout, shared by drawing and by the pinch's hit test

    /// The root: a cell's shorter side must clear the gap with room for a label, or it folds.
    private func rootLaid(size: CGSize, wide: Bool) -> [TreemapLayout.Cell<TreemapDatum>] {
        TreemapLayout.foldAndLay(nodes, in: CGRect(origin: .zero, size: size), minCellArea: wide ? 54 * 36 : 40 * 28,
                                 minSide: wide ? 40 : 32, noun: "more", id: "\(scope.id)#fold")
    }

    /// "1 car", "12 cars".
    private func counted(_ n: Int) -> String {
        n == 1 && countNoun.hasSuffix("s") ? "1 " + countNoun.dropLast() : "\(n.formatted()) \(countNoun)"
    }

    private func groupLaid(_ node: TreemapDatum, size: CGSize, wide: Bool) -> [TreemapLayout.Cell<TreemapDatum>] {
        let headH: CGFloat = size.width >= 150 ? 26 : 22
        let pad: CGFloat = 4
        let inner = CGRect(x: pad, y: headH, width: max(0, size.width - pad * 2), height: max(0, size.height - headH - pad))
        return TreemapLayout.foldAndLay(node.children, in: inner, minCellArea: wide ? 30 * 20 : 22 * 16,
                                        minSide: 8, noun: "more", id: "\(node.id)#fold")
    }

    enum RootForm { case group, bucket, tile }

    /// How a root cell draws. A make with room is a group of its families. A remainder is a bucket only when its own
    /// layout keeps at least three real cells; otherwise a box would hold one "+N more" box, which says nothing.
    func rootForm(_ node: TreemapDatum, _ r: CGRect, wide: Bool) -> RootForm {
        guard !node.children.isEmpty, r.width >= 66, r.height >= 58 else { return .tile }
        if node.kind == .item { return .group }
        guard node.kind == .folded else { return .tile }
        let real = groupLaid(node, size: r.size, wide: wide).filter { $0.item.kind == .item }.count
        return real >= 3 ? .bucket : .tile
    }

    private func frameLaid(_ node: TreemapDatum, source: [TreemapDatum], size: CGSize, wide: Bool) -> [TreemapLayout.Cell<TreemapDatum>] {
        let pad: CGFloat = wide ? 6 : 4
        let headH: CGFloat = titled || node.id != scope.id ? (wide ? 40 : 34) : pad
        let inner = CGRect(x: pad, y: headH, width: max(0, size.width - pad * 2), height: max(0, size.height - headH - pad))
        return TreemapLayout.foldAndLay(source, in: inner, minCellArea: wide ? 34 * 22 : 26 * 18,
                                        minSide: wide ? 12 : 9, noun: "more", id: "\(node.id)#fold")
    }

    /// Pinch is zoom, as on a map: spread two fingers over a cell and it opens (the cell the pinch started on);
    /// pinch in and the map goes up one level (an opened remainder first, then the parent).
    private func pinch(_ v: MagnifyGesture.Value, size: CGSize, wide: Bool) {
        if v.magnification < 0.8 {
            if openedFold != nil {
                Haptics.tick()
                withAnimation(ExploreGlassMotion.curve) { openedFold = nil }
            } else if !root {
                Haptics.tick()
                onZoomOut()
            }
            return
        }
        guard v.magnification > 1.25 else { return }
        let p = v.startLocation
        if let fold = openedFold ?? (root ? nil : scope) {
            let source = openedFold != nil ? fold.children : nodes
            guard let c = frameLaid(fold, source: source, size: size, wide: wide).first(where: { $0.rect.contains(p) }) else { return }
            open(c.item, parent: fold)
        } else if let c = rootLaid(size: size, wide: wide).first(where: { $0.rect.contains(p) }) {
            // Same target a tap would hit: a family inside a make's group, else the cell itself.
            let gap: CGFloat = wide ? 8 : 5
            let r = c.rect.insetBy(dx: gap / 2, dy: gap / 2)
            let local = CGPoint(x: p.x - r.minX, y: p.y - r.minY)
            if rootForm(c.item, r, wide: wide) != .tile,
               let inner = groupLaid(c.item, size: r.size, wide: wide).first(where: { $0.rect.contains(local) }),
               inner.item.opens || inner.item.kind == .folded {
                open(inner.item, parent: c.item)
            } else {
                open(c.item, parent: nil)
            }
        }
    }

    /// A cell under 2 pt a side is not drawn. Insetting a thinner rect returns CGRect.null (origin at infinity), and
    /// padding by it turned the whole group's layout to NaN: BMW's 0.8 pt "No family recorded" blanked BMW.
    static func drawable(_ r: CGRect) -> Bool {
        !r.isNull && r.minX.isFinite && r.minY.isFinite && r.width >= 2 && r.height >= 2
    }

    /// A block's ground: the solid card colour with the block's own tint over it. The map is content, so no glass.
    static func ground(_ tint: Color, in shape: some Shape) -> some View {
        shape.fill(Color(.secondarySystemGroupedBackground)).overlay(shape.fill(tint))
    }

    static func shape(minimum: CGFloat) -> ConcentricRectangle {
        ConcentricRectangle(corners: .concentric(minimum: .fixed(minimum)), isUniform: false)
    }

    private func open(_ node: TreemapDatum, parent: TreemapDatum?) {
        Haptics.tick()
        if node.kind == .folded {
            withAnimation(ExploreGlassMotion.curve) { openedFold = node }
            return
        }
        guard node.opens else { return }
        onOpen(node, parent)
    }
}
