// GlassCardLettering.swift — words set from outlines.
//
// Chrome lettering is cut from its outline, so the card needs the letters as drawings: glass-card-letters.json holds the six styles
// a card is set in (scripts/card-art/letter-shapes.py makes it), the same file a press sets the card from.

import CoreGraphics
import Foundation

final class GlassCardLettering: @unchecked Sendable {
    static let shared: GlassCardLettering? = GlassCardLettering()

    private struct Glyph: Decodable {
        let advance: CGFloat, d: String
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            advance = try row.decode(CGFloat.self)
            d = try row.decode(String.self)
        }
    }

    private struct Style: Decodable {
        /// The height of a capital in the letters' own units.
        let cap: CGFloat
        let glyphs: [String: Glyph]
        let kern: [String: CGFloat]
    }

    private let styles: [String: Style]
    /// The outlines read so far, by style and letter.
    private var read: [String: CGPath] = [:]
    private let door = NSLock()

    private init?() {
        guard let url = Bundle.main.url(forResource: "glass-card-letters", withExtension: "json"), let data = try? Data(contentsOf: url),
              let styles = try? JSONDecoder().decode([String: Style].self, from: data) else { return nil }
        self.styles = styles
    }

    func has(_ style: String) -> Bool { styles[style] != nil }
    /// Whether every letter of `word` is in the file. One that is not prints as a dash.
    func canSet(_ word: String, in style: String) -> Bool { styles[style].map { s in word.allSatisfy { s.glyphs[String($0)] != nil } } ?? false }

    /// How far each letter of `word` moves the pen, capitals `cap` high: its own width, the kerning with the next and `track`.
    private func steps(_ s: Style, _ word: [String], cap: CGFloat, track: CGFloat) -> [CGFloat] {
        let u = cap / s.cap
        return word.indices.map { i in
            let own = (s.glyphs[word[i]] ?? s.glyphs["-"])?.advance ?? 0
            guard i + 1 < word.count else { return own * u }
            return (own + (s.kern[word[i] + word[i + 1]] ?? 0)) * u + track
        }
    }

    func width(_ style: String, _ word: String, cap: CGFloat, track: CGFloat = 0) -> CGFloat {
        guard let s = styles[style] else { return 0 }
        return steps(s, word.map(String.init), cap: cap, track: track).reduce(0, +)
    }

    /// The word as outlines from `foot`, the left end of its base line: `narrow` squeezes it sideways, `slant` leans it. It comes in
    /// runs of `run` letters, or in one piece.
    func outline(_ style: String, _ word: String, cap: CGFloat, foot: CGPoint, narrow: CGFloat = 1, track: CGFloat = 0, slant: CGFloat = 0, run: Int = .max) -> [CGPath] {
        guard let s = styles[style] else { return [] }
        let u = cap / s.cap, letters = word.map(String.init)
        var out: [CGMutablePath] = [], x: CGFloat = 0
        for (i, step) in steps(s, letters, cap: cap, track: track).enumerated() {
            if out.isEmpty || i.isMultiple(of: run) { out.append(CGMutablePath()) }
            if let glyph = outline(style, s, letters[i]) {
                out[out.count - 1].addPath(glyph, transform: CGAffineTransform(a: u * narrow, b: 0, c: u * slant, d: -u, tx: foot.x + x * narrow, ty: foot.y))
            }
            x += step
        }
        return out.filter { !$0.isEmpty }
    }

    private func outline(_ style: String, _ s: Style, _ letter: String) -> CGPath? {
        let name = s.glyphs[letter] == nil ? "-" : letter
        return door.withLock {
            if let had = read[style + name] { return had }
            let path = s.glyphs[name].map { SVGPathData.path($0.d).cgPath }
            read[style + name] = path
            return path
        }
    }
}
