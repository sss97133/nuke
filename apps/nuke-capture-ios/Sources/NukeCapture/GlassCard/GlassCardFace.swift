// GlassCardFace.swift — one card face as drawings and numbers.
//
// Every glass part in painter's order with its outline, its colour run, the way its lines are cut and its form, and the solid
// lettering that is laid on last. A car's face is made from its rows and its photo (GlassCardMaker, GlassCardGround). The first
// face, with zone words and no car, is a file: glass-card-<key>.json and the picture of its smooth inks, written out from our
// drawings of the card's pieces, with the pieces it is made of and the zone numbers of docs/design/card-anatomy. Lengths are card
// millimetres on a 63 x 88 card.

import SwiftUI

struct GlassCardFace: Sendable {
    /// A named part of the card that can be shown alone: the frame, the tray, a type mark.
    struct Piece: Decodable, Sendable, Identifiable {
        let id: String
        /// The zone number in the card anatomy (docs/design/card-anatomy/zones).
        let zone: Int
        let name: String
        /// x, y, width, height on the card.
        let box: [CGFloat]
        let finish: String
        var frame: CGRect { CGRect(x: box[0], y: box[1], width: box[2], height: box[3]) }
    }

    /// One drawn part with one colour run, one form and one way its lines run.
    struct Region: Sendable {
        enum Kind: String, Decodable, CaseIterable, Sendable { case sheet, glass, ink, line, chrome, white, print }
        enum Fill: String, Decodable, CaseIterable, Sendable { case picture, linear, radial, flat, scenery }
        enum Ridge: String, Decodable, CaseIterable, Sendable { case smooth, lines, arcs, zebra, ball, along, strokes, cells }
        enum Form: String, Decodable, CaseIterable, Sendable { case flat, sphere, facet, pillow, dome }

        let piece: String
        let key: String
        /// 0 the sheet, 1 frame, ball and signs, 2 the subject, 3 plates and marks.
        let level: Int
        let kind: Kind
        let outline: Path
        let fill: Fill, fillAt: [Float], runAt: [Float], runInk: [SIMD3<Float>]
        let ridge: Ridge, ridgeAt: [Float]
        let form: Form, formAt: [Float]
        /// How much of what lies under the part shows through it.
        let clear: Float
        /// The lines stop this far from the outline.
        let seam: Float?
        /// On the sheet: how strong its foil is, nothing, how much of its rainbow it keeps, how far it takes the ink.
        let bevel: [Float]
        /// How high the lines stand, mm. nil: 0.0135, the pressed texture of a real card.
        var height: Float?
        /// How much of the part's own colour lies on top of what comes through it.
        var milk: Float = 0
    }

    /// Where a pane of Apple's own glass lies over a smooth plate.
    struct Pane: Sendable {
        let piece: String
        let outline: Path
    }

    /// Solid ink, laid on last: the light does not move on it.
    struct Letter: Sendable {
        struct Run: Sendable { let gradient: Gradient, from: CGPoint, to: CGPoint }
        let piece: String
        /// A few letters each: late in one outline of a whole line, some 700 curves on, SwiftUI's canvas drops pixels.
        let outlines: [Path]
        let ink: Color?
        let run: Run?
        let edge: Color?
        let edgeWidth: CGFloat
    }

    let key: String
    let title: String
    let size: CGSize
    /// The film's colours by angle, 256 steps of red, green, blue in linear light.
    let rain: [Float]
    let regions: [Region]
    let panes: [Pane]
    let letters: [Letter]
    let pieces: [Piece]
    /// The pictures of a car's own card. nil: the picture of the smooth inks that is in the app with the face.
    var ground: GlassCardGround?

    /// The part of the card to show for one piece alone: its box, with room for the shade it throws.
    func window(of piece: Piece) -> CGRect {
        let own = regions.filter { $0.piece == piece.id }
        if let sheet = own.first, sheet.level == 0 { return piece.frame }
        let room = 0.5 + 0.7 * CGFloat(own.map { GlassCardScene.stand[$0.level] }.max() ?? 0)
        return piece.frame.insetBy(dx: -room, dy: -room)
    }

    /// The film's colours alone, from the file of the first face: every card has the same film.
    static func rain() -> [Float] {
        struct Film: Decodable { let rain: [Float] }
        guard let url = Bundle.main.url(forResource: "glass-card-dark-metal", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode(Film.self, from: data))?.rain ?? []
    }

    /// The bundled face, read once. Reading takes a few hundredths of a second, so it runs off the main thread.
    static func named(_ key: String) async -> GlassCardFace? { await Store.shared.face(key) }

    private actor Store {
        static let shared = Store()
        private var faces: [String: GlassCardFace] = [:]
        func face(_ key: String) -> GlassCardFace? {
            if let hit = faces[key] { return hit }
            guard let url = Bundle.main.url(forResource: "glass-card-\(key)", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let face = try? GlassCardFace(key: key, json: data) else { return nil }
            faces[key] = face
            return face
        }
    }
}

// MARK: - Reading the file

extension GlassCardFace {
    private struct File: Decodable {
        struct Region: Decodable {
            let piece, key, d: String
            let level: Int
            let kind: GlassCardFace.Region.Kind
            let fill: GlassCardFace.Region.Fill, fillAt: [Float]?, runAt: [Float]?, runInk: [String]?
            let ridge: GlassCardFace.Region.Ridge?, ridgeAt: [Float]?
            let form: GlassCardFace.Region.Form?, formAt: [Float]?
            let clear, seam: Float?
            let bevel: [Float]?
        }
        struct Pane: Decodable { let piece, d: String }
        struct Letter: Decodable {
            let piece: String
            let d: [String]
            let ink, edge: String?
            let edgeWidth: CGFloat?
            let fillAt: [CGFloat]?, runAt: [CGFloat]?, runInk: [String]?
        }
        let title: String
        let size: [CGFloat]
        let rain: [Float]
        let regions: [Region]
        let panes: [Pane]
        let letters: [Letter]
        let pieces: [Piece]
    }

    init(key: String, json: Data) throws {
        let f = try JSONDecoder().decode(File.self, from: json)
        self.key = key
        title = f.title
        size = CGSize(width: f.size[0], height: f.size[1])
        rain = f.rain
        pieces = f.pieces
        regions = f.regions.map { r in
            Region(piece: r.piece, key: r.key, level: r.level, kind: r.kind, outline: SVGPathData.path(r.d),
                   fill: r.fill, fillAt: r.fillAt ?? [], runAt: r.runAt ?? [], runInk: (r.runInk ?? []).map(Self.linear),
                   ridge: r.ridge ?? .smooth, ridgeAt: r.ridgeAt ?? [], form: r.form ?? .flat, formAt: r.formAt ?? [],
                   clear: r.clear ?? 0, seam: r.seam, bevel: r.bevel ?? (r.level == 0 ? [1, 0, 1, 0] : []))
        }
        panes = f.panes.map { Pane(piece: $0.piece, outline: SVGPathData.path($0.d)) }
        letters = f.letters.map { t in
            var run: Letter.Run?
            if let a = t.fillAt, a.count == 4, let at = t.runAt, let ink = t.runInk {
                let l = a[2] * a[2] + a[3] * a[3], half = CGPoint(x: a[2] / l / 2, y: a[3] / l / 2)
                run = Letter.Run(gradient: Gradient(stops: zip(at, ink).map { Gradient.Stop(color: Self.color($1), location: $0) }),
                                 from: CGPoint(x: a[0] - half.x, y: a[1] - half.y), to: CGPoint(x: a[0] + half.x, y: a[1] + half.y))
            }
            return Letter(piece: t.piece, outlines: t.d.map(SVGPathData.path), ink: t.ink.map(Self.color), run: run,
                          edge: t.edge.map(Self.color), edgeWidth: t.edgeWidth ?? 0)
        }
    }

    private static func parts(_ hex: String) -> SIMD3<Double> {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return SIMD3(Double(v >> 16 & 255), Double(v >> 8 & 255), Double(v & 255)) / 255
    }
    static func color(_ hex: String) -> Color {
        let c = parts(hex)
        return Color(.sRGB, red: c.x, green: c.y, blue: c.z)
    }
    /// An ink in linear light, the way the shader mixes it.
    static func linear(_ hex: String) -> SIMD3<Float> {
        let c = parts(hex)
        func l(_ v: Double) -> Float { Float(v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)) }
        return SIMD3(l(c.x), l(c.y), l(c.z))
    }
}

// MARK: - What the shader reads

extension GlassCardFace.Region {
    /// Seven rows of four numbers, as GlassCard.metal lists them under "one region's numbers".
    var rows: [SIMD4<Float>] {
        func four(_ a: ArraySlice<Float>) -> SIMD4<Float> { var v = SIMD4<Float>(); for (i, x) in a.prefix(4).enumerated() { v[i] = x }; return v }
        let deep: [Float] = [0, 1.6, 1.5, 0.9]
        var ridge = four(ridgeAt.dropFirst(4))
        ridge.z = height ?? 0.0135
        ridge.w = seam ?? (level == 0 ? -1 : 0.06)
        // How far from its outline the part still feels it: the edge pass draws no farther than this.
        let edges: [Float] = [form == .pillow ? formAt[0] : 0, self.ridge == .along ? 2.6 : 0, seam ?? 0, bevel.first ?? 0, 0.2]
        let reach: Float = (edges.max() ?? 0) + 0.1
        return [SIMD4(kind.code, fill.code, self.ridge.code, form.code), four(fillAt[...]), four(ridgeAt[...]), ridge, four(formAt[...]),
                SIMD4(deep[level], clear, milk, reach), four(bevel[...])]
    }

    /// The colour run in 64 even steps, linear light.
    var run: [SIMD4<Float>] {
        (0 ..< 64).map { i in
            guard let first = runInk.first, let last = runInk.last else { return SIMD4(1, 1, 1, 1) }
            let t = Float(i) / 63
            guard let j = runAt.firstIndex(where: { $0 >= t }) else { return SIMD4(last, 1) }
            guard j > 0 else { return SIMD4(first, 1) }
            let k = (t - runAt[j - 1]) / max(runAt[j] - runAt[j - 1], 1e-5)
            return SIMD4(runInk[j - 1] + (runInk[j] - runInk[j - 1]) * k, 1)
        }
    }
}

private extension CaseIterable where Self: Equatable {
    /// The case's place in the list: the number the shader knows it by.
    var code: Float { Float(Array(Self.allCases).firstIndex(of: self) ?? 0) }
}
