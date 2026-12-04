import SwiftUI

// The market map as one canvas you pinch and roll, not a stack of screens that snap (Skylar, 2026-12-03: "i wanna
// pinch and see stuff i dont like the snapping ... it would be like using a dough roller on the data").
//
// - The whole tree is laid out once, at a reference size. Zoom and pan are an affine map of those rects, so a cell
//   never moves relative to its neighbours while you zoom. Each container lays its own cells out at the scale where
//   it fills the screen, so they are readable when you get there.
// - What you see is a continuous function of on-screen size: fills, labels and deeper cells fade in as they grow.
//   Nothing changes when a gesture ends except a clamp back inside the canvas.
// - Where you are (the bar's path) is derived: the deepest cell that holds the screen's centre and covers 40% of it.

/// Scale and offset of the canvas: screen = reference × scale + offset.
struct ZoomViewport: Equatable {
    var scale: CGFloat = 1
    var offset: CGSize = .zero

    func screen(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * scale + offset.width, y: r.minY * scale + offset.height,
               width: r.width * scale, height: r.height * scale)
    }

    func reference(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - offset.width) / scale, y: (p.y - offset.height) / scale)
    }

    func panned(_ t: CGSize) -> ZoomViewport {
        ZoomViewport(scale: scale, offset: CGSize(width: offset.width + t.width, height: offset.height + t.height))
    }

    /// Zoom by `m` keeping the reference point under `p` (screen) under `p`.
    func zoomed(by m: CGFloat, about p: CGPoint) -> ZoomViewport {
        ZoomViewport(scale: scale * m,
                     offset: CGSize(width: p.x - (p.x - offset.width) * m, height: p.y - (p.y - offset.height) * m))
    }

    /// Inside the canvas: scale in [1, maxScale]; content always covers the screen (centred when smaller).
    /// `give` lets a gesture pull past the edge with resistance (0 = hard clamp).
    func clamped(canvas: CGSize, viewport: CGSize, maxScale: CGFloat, give: CGFloat = 0) -> ZoomViewport {
        var v = self
        if give > 0 {
            if v.scale < 1 { v.scale = 1 - (1 - v.scale) * give }
            if v.scale > maxScale { v.scale = maxScale + (v.scale - maxScale) * give }
        } else {
            v.scale = min(max(v.scale, 1), maxScale)
        }
        func axis(_ o: CGFloat, content: CGFloat, view: CGFloat) -> CGFloat {
            if content <= view { return (view - content) / 2 }
            let lo = view - content, hi: CGFloat = 0
            if o > hi { return give > 0 ? hi + (o - hi) * give : hi }
            if o < lo { return give > 0 ? lo + (o - lo) * give : lo }
            return o
        }
        v.offset = CGSize(width: axis(v.offset.width, content: canvas.width * v.scale, view: viewport.width),
                          height: axis(v.offset.height, content: canvas.height * v.scale, view: viewport.height))
        return v
    }

    /// The viewport that shows `r` (reference) whole, centred, with `margin` points around it.
    static func fitting(_ r: CGRect, viewport: CGSize, margin: CGFloat = 6) -> ZoomViewport {
        guard r.width > 0, r.height > 0 else { return ZoomViewport() }
        let s = min((viewport.width - margin * 2) / r.width, (viewport.height - margin * 2) / r.height)
        return ZoomViewport(scale: s, offset: CGSize(width: viewport.width / 2 - r.midX * s,
                                                     height: viewport.height / 2 - r.midY * s))
    }
}

/// The laid-out tree. Built once per data set and screen size; never rebuilt by a gesture.
struct ZoomTreemapModel {
    struct Node {
        let datum: TreemapDatum
        /// The cell, in reference points.
        let rect: CGRect
        /// Header band height, in reference points (0 for a leaf).
        let band: CGFloat
        let depth: Int
        let parent: Int?
        var children: [Int] = []
        /// The scale at which this node's own cells were laid out (they are readable from here).
        let readAt: CGFloat
        /// Identity colour: the make's, or its own for a make inside a remainder.
        let hue: Color
    }

    var nodes: [Node] = []
    var roots: [Int] = []
    var canvas: CGSize = .zero
    var maxScale: CGFloat = 1

    static let maxDepth = 4

    static func build(_ groups: [TreemapDatum], canvas: CGSize, viewport: CGSize) -> ZoomTreemapModel {
        var m = ZoomTreemapModel()
        m.canvas = canvas
        guard canvas.width > 0, canvas.height > 0, viewport.width > 0, viewport.height > 0 else { return m }
        m.roots = m.place(groups, in: CGRect(origin: .zero, size: canvas), readAt: 1, parent: nil, depth: 0,
                          hue: nil, viewport: viewport, foldID: "root#fold")
        // Deep enough that the smallest laid container fills the screen, with room to spare.
        m.maxScale = max(4, (m.nodes.map(\.readAt).max() ?? 1) * 1.6)
        return m
    }

    /// Lay `items` out inside `r` as they would be read at `readAt` (fold thresholds are on-screen points there),
    /// then recurse into every cell that has cells of its own.
    private mutating func place(_ items: [TreemapDatum], in r: CGRect, readAt k: CGFloat, parent: Int?, depth: Int,
                                hue: Color?, viewport: CGSize, foldID: String) -> [Int] {
        guard r.width > 0, r.height > 0, !items.isEmpty else { return [] }
        let local = CGRect(x: 0, y: 0, width: r.width * k, height: r.height * k)
        let laid = TreemapLayout.foldAndLay(items, in: local, minCellArea: 40 * 28, minSide: 32,
                                            noun: "more", id: foldID)
        var out: [Int] = []
        for c in laid {
            let gap: CGFloat = (depth == 0 ? 5 : 1) / k
            let ref = CGRect(x: r.minX + c.rect.minX / k, y: r.minY + c.rect.minY / k,
                             width: c.rect.width / k, height: c.rect.height / k)
                .insetBy(dx: gap / 2, dy: gap / 2)
            guard !ref.isNull, ref.minX.isFinite, ref.minY.isFinite, ref.width > 0, ref.height > 0 else { continue }
            let d = c.item
            let own: Color = d.tint ?? (hue == nil || d.wordmark != nil
                ? (d.kind == .item ? TreemapLayout.hue(for: d.wordmark ?? d.label) : .secondary)
                : hue!)
            let container = !d.children.isEmpty && depth < Self.maxDepth
            let band = container ? min(22 / k, ref.height * 0.22) : 0
            let idx = nodes.count
            let inner = CGRect(x: ref.minX + 3 / k, y: ref.minY + band,
                               width: ref.width - 6 / k, height: ref.height - band - 3 / k)
            let kc = max(k, min(viewport.width / max(inner.width, 0.001), viewport.height / max(inner.height, 0.001)))
            nodes.append(Node(datum: d, rect: ref, band: band, depth: depth, parent: parent, readAt: kc, hue: own))
            out.append(idx)
            if container, inner.width > 0, inner.height > 0 {
                let kids = place(d.children, in: inner, readAt: kc, parent: idx, depth: depth + 1,
                                 hue: d.kind == .item ? own : nil, viewport: viewport, foldID: "\(d.id)#fold")
                nodes[idx].children = kids
            }
        }
        return out
    }

    /// The cells under a reference point, outermost first.
    func chain(at p: CGPoint) -> [Int] {
        var out: [Int] = []
        var level = roots
        while let i = level.first(where: { nodes[$0].rect.contains(p) }) {
            out.append(i)
            level = nodes[i].children
        }
        return out
    }

    /// Where you are: the deepest cells that hold the screen's centre and are zoomed to at least 80% of the scale
    /// that fits them. Judged by each cell's own fit, not by screen share: a wide make fitted by its width covers a
    /// third of a tall screen and is still the place you are in.
    func focus(_ v: ZoomViewport, viewport: CGSize) -> [Int] {
        let centre = v.reference(CGPoint(x: viewport.width / 2, y: viewport.height / 2))
        return Array(chain(at: centre).prefix { i in
            v.scale >= ZoomViewport.fitting(nodes[i].rect, viewport: viewport).scale * 0.8
        })
    }

    func index(of id: String) -> Int? { nodes.firstIndex { $0.datum.id == id } }

    enum TapResult: Equatable { case zoom(Int), open(Int), none }

    /// One step deeper than where you are: the first cell under the finger that is not already the place you are
    /// in. A container zooms to fill the screen; a cell with nothing inside opens (the next reader) once it is
    /// readable, and zooms until then. The header of the place you are in opens it.
    func tap(at screenPoint: CGPoint, _ v: ZoomViewport, viewport: CGSize) -> TapResult {
        let p = v.reference(screenPoint)
        let chain = chain(at: p)
        guard !chain.isEmpty else { return .none }
        let here = Set(focus(v, viewport: viewport))
        if let i = chain.last(where: { here.contains($0) }), !nodes[i].children.isEmpty,
           p.y < nodes[i].rect.minY + nodes[i].band {
            // Only a make has a page of its own behind its header; a remainder's header opens nothing.
            return nodes[i].datum.id.hasPrefix("b:") ? .open(i) : .none
        }
        guard let i = chain.first(where: { !here.contains($0) }) else {
            // Inside the place you are, between its cells: nothing to open. A cell with nothing inside opens.
            return nodes[chain.last!].children.isEmpty ? .open(chain.last!) : .none
        }
        let n = nodes[i]
        if n.children.isEmpty {
            let r = v.screen(n.rect)
            return min(r.width, r.height) >= 36 ? .open(i) : .zoom(i)
        }
        return .zoom(i)
    }
}

/// Where the canvas was, kept by the caller across opening a family and coming back. A plain reference the caller
/// never reads in its body, so a gesture frame redraws the canvas only, not the whole market view around it.
final class ZoomMemory {
    var viewport = ZoomViewport()
    var builtFor = ""
}

/// The canvas view.
struct ZoomTreemapView: View {
    let groups: [TreemapDatum]
    let memory: ZoomMemory
    @State private var viewport = ZoomViewport()
    /// Canvas height as a multiple of the screen's: 1 fits the market on one screen; more rolls it out to scroll.
    var roll: CGFloat = 1
    /// Set to a node id to fly there ("" = the whole market). Cleared once taken.
    @Binding var target: String?
    var onPath: ([TreemapDatum]) -> Void = { _ in }
    var onOpen: (TreemapDatum, TreemapDatum?) -> Void = { _, _ in }

    init(groups: [TreemapDatum], memory: ZoomMemory, roll: CGFloat = 1, target: Binding<String?>,
         onPath: @escaping ([TreemapDatum]) -> Void = { _ in },
         onOpen: @escaping (TreemapDatum, TreemapDatum?) -> Void = { _, _ in }) {
        self.groups = groups; self.memory = memory; self.roll = roll; self._target = target
        self.onPath = onPath; self.onOpen = onOpen
        // Start where the caller left the canvas: no frame of the whole market on the way back from a family.
        self._viewport = State(initialValue: memory.viewport)
    }

    @State private var model = ZoomTreemapModel()
    @State private var builtFor = ""
    @State private var gesture = GestureBase()

    struct GestureBase {
        var base: ZoomViewport?
        var drag: CGSize = .zero
        var dragAt: CGSize = .zero
        var mag: CGFloat = 1
        var magAt: CGFloat = 1
        var anchor: CGPoint = .zero
        var dragging = false
        var pinching = false
        /// A drag that saw a pinch is ignored until its finger lifts: a drag follows one finger, and that finger
        /// moves with the pinch, so counting it would slide the map out from under the pinch's centre.
        var dragFrozen = false
    }

    static let fling = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.55)

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let key = buildKey(size)
            ZoomTreemapCanvas(model: model, vp: viewport, size: size, activate: { activate($0, size: size) })
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap($0.location, size: size) })
                .simultaneousGesture(dragGesture(size))
                .simultaneousGesture(magnifyGesture(size))
                .onAppear {
                    builtFor = memory.builtFor.isEmpty ? "" : "restored"
                    rebuild(key, size: size)
                    onPath(model.focus(viewport, viewport: size).map { model.nodes[$0].datum })
                }
                .onChange(of: key) { _, k in rebuild(k, size: size) }
                .onChange(of: target) { _, t in fly(to: t, size: size) }
                .onChange(of: viewport) { _, v in memory.viewport = v }
                .onChange(of: model.focus(viewport, viewport: size).map { model.nodes[$0].datum.id }) { _, ids in
                    onPath(ids.compactMap { id in model.index(of: id).map { model.nodes[$0].datum } })
                }
        }
        .clipped()
    }

    private func buildKey(_ size: CGSize) -> String {
        "\(Int(size.width))x\(Int(size.height))|\(roll)|\(groups.count)|\(groups.map(\.id).joined(separator: ","))|\(Int(groups.reduce(0) { $0 + $1.value }))|\(Self.styleKey(groups))"
    }

    /// Turning the comparison on changes only notes and tints, not ids or values; the canvas must still redraw.
    static func styleKey(_ items: [TreemapDatum]) -> Int {
        var h = Hasher()
        func walk(_ ds: [TreemapDatum]) {
            for d in ds { h.combine(d.note); h.combine(d.tint != nil); walk(d.children) }
        }
        walk(items)
        return h.finalize()
    }

    private func rebuild(_ key: String, size: CGSize) {
        guard key != builtFor, size.width > 0, size.height > 0 else { return }
        // Coming back from a family keeps where you were, unless the screen changed size meanwhile.
        let sameScreen = builtFor.isEmpty || builtFor == "restored"
            ? memory.builtFor.split(separator: "|").first == key.split(separator: "|").first || memory.builtFor.isEmpty
            : builtFor.split(separator: "|").first == key.split(separator: "|").first
        builtFor = key
        memory.builtFor = key
        model = ZoomTreemapModel.build(groups, canvas: CGSize(width: size.width, height: size.height * max(1, roll)),
                                       viewport: size)
        // New data on the same screen keeps where you were; a new screen size starts at the whole map.
        if !sameScreen { viewport = ZoomViewport() }
        viewport = viewport.clamped(canvas: model.canvas, viewport: size, maxScale: model.maxScale)
    }

    private func settle(_ v: ZoomViewport, size: CGSize) -> ZoomViewport {
        v.clamped(canvas: model.canvas, viewport: size, maxScale: model.maxScale)
    }

    private func live(size: CGSize) -> ZoomViewport {
        guard let b = gesture.base else { return viewport }
        let d = CGSize(width: gesture.drag.width - gesture.dragAt.width, height: gesture.drag.height - gesture.dragAt.height)
        let m = gesture.mag / gesture.magAt
        let a = CGPoint(x: gesture.anchor.x + d.width, y: gesture.anchor.y + d.height)
        return b.panned(d).zoomed(by: m, about: a)
            .clamped(canvas: model.canvas, viewport: size, maxScale: model.maxScale, give: 0.35)
    }

    /// One gesture ended while the other goes on: fold what it did into the base so nothing jumps.
    private func rebase(size: CGSize) {
        guard gesture.base != nil else { return }
        gesture.base = live(size: size)
        gesture.dragAt = gesture.drag
        gesture.magAt = gesture.mag
    }

    private func dragGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                if gesture.base == nil { gesture.base = viewport; gesture.drag = .zero; gesture.dragAt = .zero; gesture.mag = 1; gesture.magAt = 1 }
                if !gesture.dragging { gesture.dragging = true; rebase(size: size); gesture.drag = v.translation; gesture.dragAt = v.translation }
                if gesture.pinching || gesture.dragFrozen { gesture.dragFrozen = true; return }
                gesture.drag = v.translation
                viewport = live(size: size)
            }
            .onEnded { v in
                let now = live(size: size)
                let frozen = gesture.dragFrozen
                gesture.dragging = false
                gesture.dragFrozen = false
                if gesture.pinching { rebase(size: size); return }
                gesture = GestureBase()
                viewport = now
                guard !frozen else {
                    withAnimation(ExploreGlassMotion.curve) { viewport = settle(now, size: size) }
                    return
                }
                // Momentum: carry on where the finger was heading, then ease to rest inside the canvas.
                let carry = CGSize(width: (v.predictedEndTranslation.width - v.translation.width) * 0.8,
                                   height: (v.predictedEndTranslation.height - v.translation.height) * 0.8)
                withAnimation(Self.fling) { viewport = settle(now.panned(carry), size: size) }
            }
    }

    private func magnifyGesture(_ size: CGSize) -> some Gesture {
        MagnifyGesture(minimumScaleDelta: 0)
            .onChanged { v in
                if gesture.base == nil { gesture.base = viewport; gesture.drag = .zero; gesture.dragAt = .zero }
                if !gesture.pinching {
                    gesture.pinching = true
                    rebase(size: size)
                    gesture.dragAt = gesture.drag
                    gesture.mag = v.magnification; gesture.magAt = v.magnification
                    // The point between the fingers (the anchor), not the first finger's location.
                    gesture.anchor = CGPoint(x: v.startAnchor.x * size.width, y: v.startAnchor.y * size.height)
                }
                gesture.mag = v.magnification
                viewport = live(size: size)
            }
            .onEnded { _ in
                let now = live(size: size)
                gesture.pinching = false
                if gesture.dragging { rebase(size: size); gesture.dragFrozen = true; return }
                gesture = GestureBase()
                viewport = now
                withAnimation(ExploreGlassMotion.curve) { viewport = settle(now, size: size) }
            }
    }

    private func tap(_ p: CGPoint, size: CGSize) {
        switch model.tap(at: p, viewport, viewport: size) {
        case .zoom(let i):
            Haptics.tick()
            withAnimation(ExploreGlassMotion.curve) {
                viewport = settle(.fitting(model.nodes[i].rect, viewport: size), size: size)
            }
        case .open(let i):
            let n = model.nodes[i]
            onOpen(n.datum, n.parent.map { model.nodes[$0].datum })
        case .none:
            break
        }
    }

    /// VoiceOver's activate on a cell: a container flies there, a cell with nothing inside opens.
    private func activate(_ i: Int, size: CGSize) {
        let n = model.nodes[i]
        if n.children.isEmpty {
            onOpen(n.datum, n.parent.map { model.nodes[$0].datum })
        } else {
            withAnimation(ExploreGlassMotion.curve) { viewport = settle(.fitting(n.rect, viewport: size), size: size) }
        }
    }

    private func fly(to id: String?, size: CGSize) {
        guard let id else { return }
        defer { target = nil }
        let goal: ZoomViewport
        if id.isEmpty { goal = ZoomViewport() }
        else if let i = model.index(of: id) { goal = .fitting(model.nodes[i].rect, viewport: size) }
        else { return }
        withAnimation(ExploreGlassMotion.curve) { viewport = settle(goal, size: size) }
    }
}

/// Draws the model through a viewport. Animatable, so a fly-to or a fling redraws every frame in between.
struct ZoomTreemapCanvas: View, Animatable {
    let model: ZoomTreemapModel
    var vp: ZoomViewport
    let size: CGSize
    var activate: (Int) -> Void = { _ in }

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(vp.scale, AnimatablePair(vp.offset.width, vp.offset.height)) }
        set { vp = ZoomViewport(scale: newValue.first, offset: CGSize(width: newValue.second.first, height: newValue.second.second)) }
    }

    /// 0 below `lo` on-screen points, 1 above `hi`, smooth between.
    static func ramp(_ x: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        let t = min(max((x - lo) / (hi - lo), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Cells big enough to carry a wordmark or an accessibility element, largest first.
    private var labelled: [(i: Int, r: CGRect)] {
        let bounds = CGRect(origin: .zero, size: size)
        var out: [(Int, CGRect)] = []
        func walk(_ ids: [Int]) {
            for i in ids {
                let r = vp.screen(model.nodes[i].rect)
                guard r.intersects(bounds), min(r.width, r.height) >= 24 else { continue }
                out.append((i, r))
                walk(model.nodes[i].children)
            }
        }
        walk(model.roots)
        return Array(out.sorted { $0.1.width * $0.1.height > $1.1.width * $1.1.height }.prefix(90))
    }

    /// Top-level groups on screen: Apple's glass under them (the canvas draws their cells on top).
    private var glassed: [(i: Int, r: CGRect)] {
        let bounds = CGRect(origin: .zero, size: size)
        return model.roots.compactMap { i in
            let r = vp.screen(model.nodes[i].rect)
            guard r.intersects(bounds), min(r.width, r.height) >= 12 else { return nil }
            return (i, r)
        }
    }

    var body: some View {
        let shown = labelled
        // The glass stays inside the map: a panel slid under the bar joined the bar's own glass and took its taps.
        // A group running off the screen is cut at the screen's edge, where its corner follows the screen's.
        GlassEffectContainer(spacing: 4) {
            ZStack(alignment: .topLeading) {
                ForEach(glassed, id: \.i) { g in
                    let n = model.nodes[g.i]
                    let remainder = n.datum.kind != .item
                    let v = g.r.intersection(CGRect(origin: .zero, size: size))
                    let shape = RoundedRectangle(cornerRadius: min(14, min(v.width, v.height) / 4), style: .continuous)
                    Color.clear
                        .frame(width: v.width, height: v.height)
                        .glassEffect(.regular.tint((remainder ? Color.secondary : n.hue).opacity(remainder ? 0.04 : 0.14)), in: shape)
                        .offset(x: v.minX, y: v.minY)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay { canvas(shown) }
    }

    private func canvas(_ shown: [(i: Int, r: CGRect)]) -> some View {
        Canvas { ctx, size in
            for i in model.roots { draw(i, in: ctx, bounds: CGRect(origin: .zero, size: size)) }
        }
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                // Wordmarks ride their cells (clipped by the canvas); they say nothing to VoiceOver on their own.
                ForEach(shown, id: \.i) { item in
                    let n = model.nodes[item.i]
                    let bandH = n.band * vp.scale
                    if wordmarkShown(n, item.r), let make = n.datum.wordmark {
                        MakeIdentityView(make: make, height: min(26, max(12, bandH * 0.55)), maxWidth: min(item.r.width * 0.55, 200)).markGroundFollowsScheme()
                            .font(.system(size: min(20, max(12, bandH * 0.55)), weight: .semibold))
                            .lineLimit(1)
                            .frame(height: bandH)
                            .padding(.leading, 8 + min(max(0, -item.r.minX), max(0, item.r.width - 120)))
                            .frame(width: item.r.width, height: item.r.height, alignment: .topLeading)
                            .offset(x: item.r.minX, y: item.r.minY)
                            .accessibilityHidden(true)
                    }
                }
                // One element per readable cell, cut to the part on screen: an element reaching past the map (under
                // the bar) took the taps meant for the bar's back button.
                ForEach(shown, id: \.i) { item in
                    let n = model.nodes[item.i]
                    let v = item.r.intersection(CGRect(origin: .zero, size: size))
                    Color.clear
                        .frame(width: max(1, v.width), height: max(1, v.height))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(accessibilityText(n))
                        .accessibilityIdentifier("treemap.cell.\(n.datum.id)")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { activate(item.i) }
                        .offset(x: v.minX, y: v.minY)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .allowsHitTesting(false)
        }
    }

    private func accessibilityText(_ n: ZoomTreemapModel.Node) -> String {
        var s = "\(n.datum.label), \(LedgerMap.money(n.datum.value))"
        if let c = n.datum.count { s += ", \(c.formatted()) sales" }
        if let p = n.parent {
            s += ", \(TreemapLayout.share(n.datum.value, of: model.nodes[p].datum.value)) of \(model.nodes[p].datum.label)"
        }
        return s
    }

    private func wordmarkShown(_ n: ZoomTreemapModel.Node, _ r: CGRect) -> Bool {
        n.datum.wordmark != nil && !n.children.isEmpty && n.band * vp.scale >= 14 && r.width >= 110
            && MakeWordmarkCatalogue.entry(for: n.datum.wordmark!).map { UIImage(named: $0.asset) != nil } == true
    }

    private func draw(_ i: Int, in ctx: GraphicsContext, bounds: CGRect) {
        let n = model.nodes[i]
        let r = vp.screen(n.rect)
        guard r.intersects(bounds) else { return }
        let side = min(r.width, r.height)
        guard side >= 1.5 else { return }
        let presence = Self.ramp(side, 1.5, 10)
        let container = !n.children.isEmpty
        let radius = container ? min(12, side / 4) : min(4, side / 6)
        let path = Path(roundedRect: r, cornerRadius: radius, style: .continuous)
        let remainder = n.datum.kind != .item
        let fill: Color = remainder ? Color.secondary : n.hue
        let alpha: CGFloat = container ? (remainder ? 0.06 : 0.16) : (remainder ? 0.10 : 0.26)
        // A top-level group is glass (drawn under the canvas); every cell inside is a flat fill on it.
        let glass = n.depth == 0 && container && side >= 12
        if !glass { ctx.fill(path, with: .color(fill.opacity(alpha * presence))) }
        if !glass && (container || side >= 8) {
            ctx.stroke(path, with: .color(fill.opacity((container ? 0.35 : 0.18) * presence)), lineWidth: 0.5)
        }
        if container {
            var inner = ctx
            inner.clip(to: path)
            for c in n.children { draw(c, in: inner, bounds: bounds) }
            header(n, r, in: ctx)
        } else {
            cellLabel(n, r, in: ctx)
        }
    }

    private func header(_ n: ZoomTreemapModel.Node, _ r: CGRect, in ctx: GraphicsContext) {
        let bandH = n.band * vp.scale
        let a = Self.ramp(bandH, 9, 14) * Self.ramp(r.width, 30, 60)
        guard a > 0.01 else { return }
        let size = min(20, max(10, bandH * 0.55))
        let pad: CGFloat = 8
        // The name rides the screen's leading edge while its cell runs off it, as a map keeps a street name in view.
        var x = min(max(r.minX, 0), max(r.minX, r.maxX - 120)) + pad
        if !wordmarkShown(n, r) {
            let t = ctx.resolve(Text(n.datum.label).font(.system(size: size, weight: .semibold)).foregroundStyle(.primary.opacity(a)))
            let m = t.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
            guard m.width <= r.maxX - x - pad else { return }
            ctx.draw(t, at: CGPoint(x: x, y: r.minY + bandH / 2), anchor: .leading)
            x += m.width + 6
        } else {
            x += min(r.width * 0.55, 200) + 6
        }
        let v = ctx.resolve(Text(n.datum.note ?? LedgerMap.money(n.datum.value))
            .font(.system(size: max(9, size * 0.72), design: .monospaced)).foregroundStyle(.secondary.opacity(a)))
        if x + v.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity)).width <= r.maxX - pad {
            ctx.draw(v, at: CGPoint(x: x, y: r.minY + bandH / 2), anchor: .leading)
        }
    }

    private func cellLabel(_ n: ZoomTreemapModel.Node, _ r: CGRect, in ctx: GraphicsContext) {
        let a = Self.ramp(r.width, 26, 44) * Self.ramp(r.height, 14, 22)
        guard a > 0.01 else { return }
        let big = min(r.width, r.height * 2.2)
        let size = min(22, max(10, big / 7))
        let pad = max(4, size * 0.4)
        let remainder = n.datum.kind != .item
        let t = ctx.resolve(Text(n.datum.label)
            .font(.system(size: size, weight: remainder ? .regular : .semibold))
            .foregroundStyle((remainder ? Color.secondary : Color.primary).opacity(a)))
        let m = t.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
        guard m.width <= r.width - pad * 2 || r.width >= 60 else { return }
        var c = ctx
        c.clip(to: Path(r.insetBy(dx: pad / 2, dy: 1)))
        c.draw(t, at: CGPoint(x: r.minX + pad, y: r.minY + pad), anchor: .topLeading)
        if r.height >= m.height + size * 1.6 + pad, r.width >= 56 {
            let v = c.resolve(Text(n.datum.note ?? LedgerMap.money(n.datum.value))
                .font(.system(size: max(9, size * 0.72), design: .monospaced)).foregroundStyle(.secondary.opacity(a)))
            c.draw(v, at: CGPoint(x: r.minX + pad, y: r.minY + pad + m.height + 1), anchor: .topLeading)
        }
    }
}
