// MarkGeometry.swift — a mark's own geometry, measured from its mask, so the size it is drawn at can be checked
// against a minimum (MarkFinishRule.form) and its chrome can follow its lines of lettering. Nothing here is kept per
// make by hand: the numbers come from the vector itself.

import SwiftUI
import UIKit

/// One line of a mark's lettering, as fractions of the mark's height (0 top ... 1 bottom).
struct MarkLine: Equatable, Sendable {
    let top: Double
    let bottom: Double
}

struct MarkGeometry: Equatable, Sendable {
    /// The mark's thin strokes as a fraction of its height: nine tenths of the ink is in strokes at least this wide.
    /// A second line of small type, lettering inside a badge and a hairline script all show up here.
    let thinStroke: Double
    /// The mark's tight spaces as a fraction of its height: nine tenths of the space between strokes (counters and
    /// the gaps between letters, wherever ink bounds both ends) is at least this wide. Nil when no space is bounded.
    let thinGap: Double?
    /// The mark's lines of lettering, top to bottom, when blank rows split it into more than one. Empty for a
    /// one-line mark. Each line takes its own sky, horizon and ground (MarkFinishRule.stops).
    let lines: [MarkLine]

    /// The share of the ink (or of the space) that may be thinner than the figure: dots, hyphens, a registration mark.
    static let thinShare = 0.10
    /// The height, in pixels, a mask is measured at.
    static let measuredHeight = 96

    /// Measures a mask: `ink[y * width + x]` is true where the mark has ink, row 0 at the top. A pixel's stroke width
    /// is the shortest run of ink through it, across or down; a space's width is the shortest run of blank through
    /// it that has ink at both ends.
    static func measure(ink: [Bool], width: Int, height: Int, share: Double = thinShare) -> MarkGeometry? {
        guard width > 0, height > 0, ink.count == width * height else { return nil }
        var stroke = [Float](repeating: .greatestFiniteMagnitude, count: ink.count)
        var gap = [Float](repeating: .greatestFiniteMagnitude, count: ink.count)
        // One pass per direction: walk every line, and give each pixel the length of the run it sits in.
        // Across and down only: a diagonal run is short at every square stroke end, which is not a thin stroke.
        // A slanted stroke therefore measures a little wide (by 1/cos of its lean).
        func walk(lines: Int, length: Int, index: (Int, Int) -> Int) {
            for line in 0..<lines {
                var run: [Int] = []
                var runIsInk = false
                var inkBefore = false
                func close(inkAfter: Bool) {
                    let w = Float(run.count)
                    if runIsInk {
                        for i in run where w < stroke[i] { stroke[i] = w }
                        inkBefore = true
                    } else if inkBefore && inkAfter {
                        for i in run where w < gap[i] { gap[i] = w }
                    }
                    run.removeAll(keepingCapacity: true)
                }
                for p in 0..<length {
                    let i = index(line, p)
                    if !run.isEmpty, ink[i] != runIsInk { close(inkAfter: ink[i]) }
                    if run.isEmpty { runIsInk = ink[i] }
                    run.append(i)
                }
                if !run.isEmpty { close(inkAfter: false) }
            }
        }
        walk(lines: height, length: width) { $0 * width + $1 }
        walk(lines: width, length: height) { $1 * width + $0 }

        func thin(_ widths: [Float]) -> Double? {
            let sorted = widths.filter { $0 < .greatestFiniteMagnitude }.sorted()
            guard !sorted.isEmpty else { return nil }
            return Double(sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))]) / Double(height)
        }
        guard let thinStroke = thin(stroke) else { return nil }

        // Lines of lettering: runs of rows that hold ink.
        var rows: [MarkLine] = []
        var start: Int?
        for y in 0...height {
            let has = y < height && (0..<width).contains { ink[y * width + $0] }
            if has, start == nil { start = y }
            if !has, let s = start {
                rows.append(MarkLine(top: Double(s) / Double(height), bottom: Double(y) / Double(height)))
                start = nil
            }
        }
        return MarkGeometry(thinStroke: thinStroke, thinGap: thin(gap), lines: rows.count > 1 ? rows : [])
    }

    /// Draws an image into a bitmap `measuredHeight` tall and measures its alpha. A template asset is drawn as its
    /// own artwork here (a template draw fills by the context's colour, which is not the mask).
    static func measure(image: UIImage, share: Double = thinShare) -> MarkGeometry? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let h = measuredHeight
        let w = max(1, min(4096, Int((Double(h) * image.size.width / image.size.height).rounded())))
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = rgba.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            // UIKit draws with the origin at the top; the bitmap's first row is its top row.
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            image.withRenderingMode(.alwaysOriginal).draw(in: CGRect(x: 0, y: 0, width: w, height: h))
            UIGraphicsPopContext()
            return true
        }
        guard drawn else { return nil }
        let ink = (0..<(w * h)).map { rgba[$0 * 4 + 3] > 127 }
        return measure(ink: ink, width: w, height: h, share: share)
    }

    /// The geometry of a bundled asset: its stored row (make-wordmark-geometry.json, measured by this same code and
    /// held to the masks by MarkFinishTests), or a measurement made once when the row is missing.
    @MainActor static func of(key: String, asset: String) -> MarkGeometry? {
        if let stored = stored[key] { return stored }
        if let hit = cache[asset] { return hit }
        let made = UIImage(named: asset).flatMap { measure(image: $0) }
        cache[asset] = .some(made)
        return made
    }
    @MainActor private static var cache: [String: MarkGeometry?] = [:]

    private struct Stored: Decodable {
        let thinStroke: [String: Double]
        let thinGap: [String: Double]
        let lines: [String: [[Double]]]
    }
    static let stored: [String: MarkGeometry] = {
        guard let url = Bundle.main.url(forResource: "make-wordmark-geometry", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(Stored.self, from: data) else { return [:] }
        return file.thinStroke.reduce(into: [:]) { out, row in
            let lines = (file.lines[row.key] ?? []).filter { $0.count == 2 }.map { MarkLine(top: $0[0], bottom: $0[1]) }
            out[row.key] = MarkGeometry(thinStroke: row.value, thinGap: file.thinGap[row.key], lines: lines)
        }
    }()
}
