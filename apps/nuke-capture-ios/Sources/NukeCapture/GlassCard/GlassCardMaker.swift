// GlassCardMaker.swift — a car's rows made into a face that can be drawn.
//
// It decides nothing: every shape, place, finish, colour and word is in the rows. Its own work is what needs a ruler: how wide the
// words are, how a line of them is made to fit, and how far an edge reaches round an outline.

import CoreGraphics
import Foundation
import SwiftUI

struct GlassCardMaker {
    private typealias Region = GlassCardFace.Region
    private typealias Layer = GlassCardRows.Layer

    private let card: GlassCardRows
    private let lettering: GlassCardLettering
    private let car: CGPath?
    private let now: Date
    private var regions: [Region] = []
    private var letters: [GlassCardFace.Letter] = []

    /// The face of `card` on `ground`, its photo made ready. nil when the rows hold no sheet to print on.
    static func face(_ card: GlassCardRows, ground: GlassCardGround?, rain: [Float], now: Date = Date()) -> GlassCardFace? {
        guard card.v == GlassCardRows.known, card.size.count == 2, let lettering = GlassCardLettering.shared else { return nil }
        var maker = GlassCardMaker(card: card, lettering: lettering, car: ground?.car, now: now)
        maker.lay()
        let regions = (0 ..< GlassCardScene.stand.count).flatMap { level in maker.regions.filter { $0.level == level } }
        guard regions.first?.level == 0, regions.count < 256 else { return nil }
        // The glass is worked out again only when a glass part or the photo changes: a new bid is ink.
        var glass = Hasher()
        for r in regions { r.hash(into: &glass) }
        return GlassCardFace(key: "\(card.vehicleId.uuidString.lowercased()) \(ground?.key ?? "") \(glass.finalize())", title: card.spoken(now: now),
                             size: CGSize(width: card.size[0], height: card.size[1]), rain: rain, regions: regions, panes: [], letters: maker.letters,
                             pieces: [], ground: ground)
    }

    private init(card: GlassCardRows, lettering: GlassCardLettering, car: CGPath?, now: Date) {
        self.card = card
        self.lettering = lettering
        self.car = car
        self.now = now
    }

    private mutating func lay() {
        var done = Set<Int>()
        for (i, l) in card.layers.enumerated() where !done.contains(i) {
            guard let finish = card.finishes[l.finish], GlassCardScene.stand.indices.contains(l.level), l.box.count == 4 else { continue }
            if finish.fill == "photo" {
                if let car { regions.append(Region(piece: l.key, key: l.key, level: l.level, kind: .print, outline: Path(car), fill: .picture, fillAt: [], runAt: [], runInk: [],
                                                   ridge: .smooth, ridgeAt: [], form: .flat, formAt: [], clear: 0, seam: 0, bevel: [])) }
            } else if l.type != nil || l.mark != nil || (l.unit == true && l.line != nil) {
                let mates = l.line == nil ? [i] : card.layers.indices.filter { card.layers[$0].line == l.line }
                done.formUnion(mates)
                line(mates.map { card.layers[$0] })
            } else if let d = l.d {
                let drawn = SVGPathData.path(d).cgPath, at = l.origin
                for n in 0 ..< max(1, l.times ?? 1) {
                    let x = at.x + CGFloat(n) * (l.step ?? 0)
                    var place = CGAffineTransform(translationX: x, y: at.y)
                    if l.unit == true {
                        let z = min(l.box[2], l.box[3]) / 2
                        place = CGAffineTransform(a: z, b: 0, c: 0, d: z, tx: l.box[0] + l.box[2] / 2 + x, ty: l.box[1] + l.box[3] / 2 + at.y)
                    }
                    if let there = drawn.copy(using: &place) { region(l, there, n: n) }
                }
            }
        }
    }

    // MARK: Words and marks on one line

    /// A word or a mark at its natural size.
    private struct Member {
        let layer: Layer
        let width: CGFloat
        /// The word that joins it to the one before, with the gap after it.
        let join: String?, joinWidth: CGFloat
        /// The smallest share of its size that may be printed.
        let least: CGFloat
        let gap: CGFloat
        var room: CGFloat { gap + joinWidth + width }
    }

    private func member(_ l: Layer, first: Bool) -> Member? {
        guard l.box.count == 4 else { return nil }
        let gap = first ? 0 : l.gap ?? 0
        if let type = l.type {
            guard let t = card.types[type], lettering.has(t.lettering), let word = text(l, t), !word.isEmpty else { return nil }
            let join = first ? nil : l.join
            return Member(layer: l, width: lettering.width(t.lettering, word, cap: t.cap, track: t.track ?? 0),
                          join: join, joinWidth: join.map { lettering.width(t.lettering, $0, cap: t.cap) + gap } ?? 0, least: t.min, gap: gap)
        }
        guard let mark = markSize(l) else { return nil }
        return Member(layer: l, width: mark.width, join: nil, joinWidth: 0, least: 0.6, gap: gap)
    }

    private func text(_ l: Layer, _ t: GlassCardRows.Lettering) -> String? {
        let said = l.say ?? l.moment.flatMap { GlassCardRows.clock($0, now: now) }
        return t.upper == true ? said?.uppercased() : said
    }

    /// A mark fills its box from top to bottom, or from side to side when it is a wide one standing alone.
    private func markSize(_ l: Layer) -> CGSize? {
        let wide = l.unit == true ? 1 : l.aspect ?? 0
        guard wide > 0, l.box[3] > 0 else { return nil }
        let height = l.line == nil ? min(l.box[3], l.box[2] / wide) : l.box[3]
        return CGSize(width: height * wide, height: height)
    }

    /// Words that share a line are set together: narrower first, then smaller, then without the last one. A word that does not fit is
    /// read on the panel; never a piece of one.
    private mutating func line(_ layers: [Layer]) {
        var members: [Member] = []
        for l in layers { if let m = member(l, first: members.isEmpty) { members.append(m) } }
        guard let first = members.first?.layer else { return }
        let at = first.origin, room = first.box[2]
        var need: CGFloat = 0, fit: CGFloat = 1
        while true {
            need = members.reduce(0) { $0 + $1.room }
            guard need > 0 else { return }
            fit = min(1, room / need)
            if fit >= members.map(\.least).min() ?? 0 || members.count == 1 { break }
            members.removeLast()
        }
        let narrow = max(fit, 0.9), scale = fit / narrow, side: CGFloat = first.align == "middle" ? 0.5 : first.align == "right" ? 1 : 0
        var x = first.box[0] + at.x + side * (room - need * fit)
        for m in members {
            let l = m.layer, foot = l.box[1] + l.box[3] + at.y
            x += m.gap * fit
            if let type = l.type, let t = card.types[type], let word = text(l, t) {
                let cap = t.cap * scale, ink = card.finishes[l.finish]?.surface == "print", run = ink ? 6 : Int.max
                if let join = m.join {
                    put(l, lettering.outline(t.lettering, join, cap: cap, foot: CGPoint(x: x, y: foot), narrow: narrow, run: run))
                    x += m.joinWidth * fit
                }
                put(l, lettering.outline(t.lettering, word, cap: cap, foot: CGPoint(x: x, y: foot), narrow: narrow, track: (t.track ?? 0) * scale, slant: t.slant ?? 0, run: run))
            } else if let size = markSize(l), let d = l.mark ?? l.d {
                // A mark is 100 units high from its own top left; a drawing in a line shows its middle eight tenths.
                let height = size.height * fit, top = foot - (l.box[3] - size.height) / 2 - height, z = l.mark == nil ? height / 1.6 : height / 100
                var place = CGAffineTransform(a: z, b: 0, c: 0, d: z, tx: x + (l.mark == nil ? 0.8 * z : 0), ty: top + (l.mark == nil ? 0.8 * z : 0))
                if let there = SVGPathData.path(d).cgPath.copy(using: &place) { region(l, there) }
            }
            x += m.width * fit
        }
    }

    /// A word in plain ink is laid on last, sharp at any size; any other is a part of the glass.
    private mutating func put(_ l: Layer, _ outlines: [CGPath]) {
        guard let finish = card.finishes[l.finish], !outlines.isEmpty else { return }
        guard finish.surface == "print" else {
            for o in outlines { region(l, o) }
            return
        }
        letters.append(GlassCardFace.Letter(piece: l.key, outlines: outlines.map { Path($0) }, ink: GlassCardFace.color(l.fill?.first?.ink ?? "#FFFFFF"), run: nil,
                                            edge: l.edge.map(GlassCardFace.color), edgeWidth: finish.edgeMM ?? 0))
    }

    // MARK: One part of the glass

    private mutating func region(_ l: Layer, _ path: CGPath, n: Int = 0) {
        guard let f = card.finishes[l.finish], !path.isEmpty else { return }
        let b = path.boundingBoxOfPath, x = Float(b.midX), y = Float(b.midY)
        var runAt = (l.fill ?? []).map(\.at), runInk = (l.fill ?? []).map { GlassCardFace.linear($0.ink) }
        func flat(_ hex: String) { runAt = [0, 1]; runInk = Array(repeating: GlassCardFace.linear(hex), count: 2) }

        var fill = Region.Fill.flat, fillAt: [Float] = []
        switch f.fill {
        case "ground": fill = .scenery
        case "straight":
            let a = (f.fillDeg ?? 90) * .pi / 180, reach = abs(cos(a)) * b.width + abs(sin(a)) * b.height, long = reach > 0 ? reach : 1
            fill = .linear
            fillAt = [x, y, Float(cos(a) / long), Float(sin(a) / long)]
        case "round":
            fill = .radial
            fillAt = [x, y, Float(1 / max(b.width / 2, 0.1))]
        default: flat(l.fill?.first?.ink ?? "#FFFFFF")
        }
        var ridge = Region.Ridge.smooth, ridgeAt: [Float] = []
        switch f.ridge {
        case "zebra":
            ridge = .zebra
            ridgeAt = [f.ridgeDeg ?? 0, f.ridgeMM ?? 0.42, f.ridgeShare ?? 0.5, f.ridgeBend ?? 0]
        case "arcs":
            ridge = .arcs
            ridgeAt = [x, y, f.ridgeMM ?? 0.42]
        case "era":
            let e = card.foil
            ridge = e.ridge == "zebra" ? .zebra : .cells
            ridgeAt = e.ridge == "zebra" ? [e.turn.truncatingRemainder(dividingBy: 180), e.mm, e.share ?? 0.5, e.cell]
                : [e.pattern, e.mm, e.cell, e.turn.truncatingRemainder(dividingBy: 90), e.x, e.y]
        default: break
        }
        var form = Region.Form.flat, formAt: [Float] = []
        switch f.form {
        case "pillow":
            form = .pillow
            formAt = [f.formMM ?? 0.3, f.formRise ?? 0.1]
        case "dome":
            form = .dome
            formAt = [x, y, f.formMM ?? Float(b.width / 2), f.formRise ?? 0.4]
        default: break
        }

        // The edge lies under the part and reaches out round it.
        if let mm = f.edgeMM, mm > 0, let edge = l.edge {
            let ink = GlassCardFace.linear(edge)
            regions.append(Region(piece: l.key, key: "\(l.key) edge \(n)", level: l.level, kind: Region.Kind(rawValue: f.edgeSurface ?? "") ?? .ink, outline: Path(Self.grown(path, by: mm)),
                                  fill: .flat, fillAt: [], runAt: [0, 1], runInk: [ink, ink], ridge: .smooth, ridgeAt: [], form: .pillow, formAt: [Float(min(mm, 0.2)), 0.05],
                                  clear: 0, seam: nil, bevel: []))
        }
        var part = Region(piece: l.key, key: "\(l.key) \(n)", level: l.level, kind: Region.Kind(rawValue: f.surface) ?? .ink, outline: Path(path), fill: fill, fillAt: fillAt,
                          runAt: runAt, runInk: runInk, ridge: ridge, ridgeAt: ridgeAt, form: form, formAt: formAt, clear: f.clear ?? 0, seam: f.seamMM, bevel: [])
        part.height = f.reliefMM
        part.milk = f.milk ?? 0
        regions.append(l.level == 0 ? sheet(part) : part)
    }

    /// The board under everything: the case says how strong its foil is, the make's ink or gold what the foil leans to.
    private func sheet(_ r: Region) -> Region {
        let e = card.foil, gold = e.gold >= e.ink, ink = GlassCardFace.linear(gold ? "#FFD98A" : Self.lit(card.ink))
        var s = Region(piece: r.piece, key: r.key, level: 0, kind: .sheet, outline: r.outline, fill: r.fill, fillAt: r.fillAt, runAt: [0, 1], runInk: [ink, ink],
                       ridge: r.ridge, ridgeAt: r.ridgeAt, form: r.form, formAt: r.formAt, clear: r.clear, seam: r.seam, bevel: [e.strength, 0, e.colour, gold ? e.gold : e.ink])
        s.height = 0.0135 * min(1, 0.45 + 0.75 * e.strength)
        return s
    }

    /// An ink as a light tint of itself: the foil is seen through it.
    static func lit(_ hex: String) -> String {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        let c = [Double(v >> 16 & 255), Double(v >> 8 & 255), Double(v & 255)]
        let most = max(c.max() ?? 0, 1)
        return "#" + c.map { one in String(format: "%02X", Int((255 * (0.25 + 0.75 * one / most)).rounded())) }.joined()
    }

    /// What an outline covers, grown by `mm` all round with round corners. Worked out a hundred times as large, because the union of
    /// two paths loses points of a few hundredths.
    static func grown(_ path: CGPath, by mm: CGFloat) -> CGPath {
        var large = CGAffineTransform(scaleX: 100, y: 100), back = CGAffineTransform(scaleX: 0.01, y: 0.01)
        guard let own = path.copy(using: &large)?.normalized(using: .winding) else { return path }
        let rim = own.copy(strokingWithWidth: mm * 200, lineCap: .round, lineJoin: .round, miterLimit: 4)
        return own.union(rim, using: .winding).copy(using: &back) ?? path
    }
}

extension GlassCardRows {
    /// What a screen reader says: the car's name, then the words of the card in the order they are printed.
    func spoken(now: Date) -> String {
        let name = ["year", "make", "model", "trim"]
        var said = [name.compactMap(words).joined(separator: " ")]
        for l in layers where !name.contains(l.datum ?? "") {
            guard let word = l.say ?? l.moment.flatMap({ Self.clock($0, now: now) }), !said.contains(word) else { continue }
            said.append(word)
        }
        return said.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

private extension GlassCardFace.Region {
    /// Everything the worked-out maps depend on.
    func hash(into h: inout Hasher) {
        for row in rows { h.combine(row) }
        h.combine(level)
        h.combine(runAt)
        for ink in runInk { h.combine(ink) }
        outline.cgPath.applyWithBlock { e in
            let count = switch e.pointee.type {
            case .moveToPoint, .addLineToPoint: 1
            case .addQuadCurveToPoint: 2
            case .addCurveToPoint: 3
            default: 0
            }
            for i in 0 ..< count { h.combine(e.pointee.points[i].x); h.combine(e.pointee.points[i].y) }
        }
    }
}
