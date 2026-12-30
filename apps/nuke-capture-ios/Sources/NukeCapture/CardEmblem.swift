// CardEmblem.swift — a card's emblems as vector files rendered in Liquid Glass.
//
// An emblem is an SVG in Sources/NukeCapture/Emblems (emblem-<key>.svg, 100 x 100 box) with two groups:
//   <g id="glass">   the silhouette. It is filled with Apple's glass (glassEffect in the emblem's own shape), so the
//                    glass bends whatever is printed under it and keeps its edge light along the emblem's outline.
//   <g id="detail">  the engraving on the glass: fill="none" paths are stroked at their stroke-width, others filled.
// Paths are read with M L H V C S Q T Z (absolute or relative). Arcs are not read: export arcs as curves.
// Edit an emblem in any vector tool, save over the file, and the canvas (TradingCardPreviews, "Glass emblems")
// redraws it. The era sets' first drafts come from apps/nuke-capture-ios/Emblems/make_emblems.py.

import SwiftUI

struct CardEmblem: Sendable {
    struct Detail: Sendable {
        let path: Path
        /// nil: filled. Otherwise the stroke width in the 100-unit box.
        let stroke: CGFloat?
    }

    let key: String
    let silhouette: Path
    let details: [Detail]

    /// The bundled emblem-<key>.svg, read once.
    @MainActor static func named(_ key: String) -> CardEmblem? {
        if let hit = cache[key] { return hit }
        guard let url = Bundle.main.url(forResource: "emblem-\(key)", withExtension: "svg"),
              let data = try? Data(contentsOf: url),
              let emblem = parse(key: key, svg: data) else { return nil }
        cache[key] = emblem
        return emblem
    }

    @MainActor private static var cache: [String: CardEmblem] = [:]

    static func parse(key: String, svg: Data) -> CardEmblem? {
        let reader = SVGGroups()
        let parser = XMLParser(data: svg)
        parser.delegate = reader
        guard parser.parse() else { return nil }
        var silhouette = Path()
        for d in reader.glass { silhouette.addPath(SVGPathData.path(d)) }
        guard !silhouette.isEmpty else { return nil }
        return CardEmblem(key: key, silhouette: silhouette,
                          details: reader.detail.map { Detail(path: SVGPathData.path($0.d), stroke: $0.stroke) })
    }
}

/// The emblem's silhouette as a shape, scaled from its 100-unit box to fit the rect (aspect kept, centred).
struct CardEmblemShape: Shape {
    let path: Path

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 100
        let t = CGAffineTransform(translationX: rect.midX - 50 * s, y: rect.midY - 50 * s).scaledBy(x: s, y: s)
        return path.applying(t)
    }
}

/// An emblem in Liquid Glass: the silhouette is glass, tinted with the card's ink when given; the engraving sits on
/// the glass in `engraving`.
struct GlassEmblem: View {
    let emblem: CardEmblem
    var tint: Color? = nil
    var engraving: Color = .primary
    var interactive = false

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height) / 100
            ZStack {
                Color.clear
                    .glassEffect(glass, in: CardEmblemShape(path: emblem.silhouette)) // native-first-allow: card artwork, drawn only in the card previews
                ForEach(Array(emblem.details.enumerated()), id: \.offset) { _, d in
                    let shape = CardEmblemShape(path: d.path)
                    if let w = d.stroke {
                        shape.stroke(engraving, style: StrokeStyle(lineWidth: w * s, lineCap: .round, lineJoin: .round))
                    } else {
                        shape.fill(engraving)
                    }
                }
                .blendMode(.plusLighter)
                .opacity(0.75)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private var glass: Glass {
        var g = Glass.regular
        if let tint { g = g.tint(tint) }
        if interactive { g = g.interactive() }
        return g
    }
}

/// Collects the d attributes under <g id="glass"> and <g id="detail">.
private final class SVGGroups: NSObject, XMLParserDelegate {
    var glass: [String] = []
    var detail: [(d: String, stroke: CGFloat?)] = []
    private var stack: [String?] = []

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if name == "g" { stack.append(attributes["id"]) }
        guard name == "path", let d = attributes["d"] else { return }
        switch stack.compactMap({ $0 }).last {
        case "glass": glass.append(d)
        case "detail":
            let stroked = attributes["fill"] == "none"
            detail.append((d, stroked ? CGFloat(Double(attributes["stroke-width"] ?? "1") ?? 1) : nil))
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "g", !stack.isEmpty { stack.removeLast() }
    }
}

/// SVG path data (the d attribute) to a Path: M L H V C S Q T Z, absolute and relative.
enum SVGPathData {
    static func path(_ d: String) -> Path {
        var p = Path()
        var tokens = Tokens(d)
        var cmd: Character = "M"
        var cur = CGPoint.zero, start = CGPoint.zero, lastCtrl: CGPoint?, lastQuad: CGPoint?
        while let next = tokens.peekCommand() ?? (tokens.hasNumber ? cmd : nil) {
            if tokens.peekCommand() != nil { tokens.skipCommand() }
            cmd = next
            let rel = cmd.isLowercase
            func pt() -> CGPoint? {
                guard let x = tokens.number(), let y = tokens.number() else { return nil }
                return rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
            }
            switch cmd.lowercased().first! {
            case "m":
                guard let q = pt() else { return p }
                p.move(to: q); cur = q; start = q
                cmd = rel ? "l" : "L"  // further pairs after M are lines
                lastCtrl = nil; lastQuad = nil
            case "l":
                guard let q = pt() else { return p }
                p.addLine(to: q); cur = q; lastCtrl = nil; lastQuad = nil
            case "h":
                guard let x = tokens.number() else { return p }
                cur = CGPoint(x: rel ? cur.x + x : x, y: cur.y); p.addLine(to: cur); lastCtrl = nil; lastQuad = nil
            case "v":
                guard let y = tokens.number() else { return p }
                cur = CGPoint(x: cur.x, y: rel ? cur.y + y : y); p.addLine(to: cur); lastCtrl = nil; lastQuad = nil
            case "c":
                guard let c1 = pt(), let c2 = pt(), let q = pt() else { return p }
                p.addCurve(to: q, control1: c1, control2: c2); cur = q; lastCtrl = c2; lastQuad = nil
            case "s":
                let c1 = lastCtrl.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                guard let c2 = pt(), let q = pt() else { return p }
                p.addCurve(to: q, control1: c1, control2: c2); cur = q; lastCtrl = c2; lastQuad = nil
            case "q":
                guard let c = pt(), let q = pt() else { return p }
                p.addQuadCurve(to: q, control: c); cur = q; lastQuad = c; lastCtrl = nil
            case "t":
                let c = lastQuad.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                guard let q = pt() else { return p }
                p.addQuadCurve(to: q, control: c); cur = q; lastQuad = c; lastCtrl = nil
            case "z":
                p.closeSubpath(); cur = start; lastCtrl = nil; lastQuad = nil
            default:
                return p  // arcs and unknown commands end the read
            }
        }
        return p
    }

    private struct Tokens {
        let s: [Character]
        var i = 0
        init(_ d: String) { s = Array(d) }

        mutating func skipSeparators() { while i < s.count, s[i] == " " || s[i] == "," || s[i] == "\n" || s[i] == "\t" { i += 1 } }
        mutating func peekCommand() -> Character? {
            skipSeparators()
            guard i < s.count, s[i].isLetter, s[i] != "e", s[i] != "E" else { return nil }
            return s[i]
        }
        mutating func skipCommand() { i += 1 }
        var hasNumber: Bool {
            mutating get { skipSeparators(); return i < s.count && (s[i].isNumber || s[i] == "-" || s[i] == "+" || s[i] == ".") }
        }
        mutating func number() -> CGFloat? {
            skipSeparators()
            var j = i, seenDot = false, seenExp = false
            if j < s.count, s[j] == "-" || s[j] == "+" { j += 1 }
            while j < s.count {
                let c = s[j]
                if c.isNumber { j += 1 }
                else if c == ".", !seenDot, !seenExp { seenDot = true; j += 1 }
                else if c == "e" || c == "E", !seenExp { seenExp = true; j += 1; if j < s.count, s[j] == "-" || s[j] == "+" { j += 1 } }
                else { break }
            }
            guard j > i, let v = Double(String(s[i..<j])) else { return nil }
            i = j
            return CGFloat(v)
        }
    }
}
