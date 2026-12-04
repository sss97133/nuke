// MarkGeometry.swift — a mark's own geometry, measured from its mask, so the size it is drawn at can be checked
// against a minimum (MarkFinishRule.form). Nothing here is kept per make: the numbers come from the vector itself.

import SwiftUI
import UIKit

struct MarkGeometry: Equatable, Sendable {
    /// The mark's thin strokes as a fraction of its height: nine tenths of the ink is in strokes at least this wide.
    /// A second line of small type, lettering inside a badge and a hairline script all show up here.
    let thinStroke: Double

    /// The share of the ink that may be thinner than `thinStroke` (dots, hyphens, a registration mark).
    static let thinShare = 0.10
    /// The height, in pixels, a mask is measured at.
    static let measuredHeight = 96

    /// Measures a mask: `ink[y * width + x]` is true where the mark has ink. A pixel's stroke width is the shortest
    /// run of ink through it, across or down.
    static func measure(ink: [Bool], width: Int, height: Int, share: Double = thinShare) -> MarkGeometry? {
        guard width > 0, height > 0, ink.count == width * height else { return nil }
        var thick = [Float](repeating: .greatestFiniteMagnitude, count: ink.count)
        // One pass per direction: walk every line, and give each ink pixel the length of the run it sits in.
        func walk(starts: [(Int, Int)], dx: Int, dy: Int) {
            for (sx, sy) in starts {
                var x = sx, y = sy
                var run: [Int] = []
                func close() {
                    let w = Float(run.count)
                    for i in run where w < thick[i] { thick[i] = w }
                    run.removeAll(keepingCapacity: true)
                }
                while x >= 0, x < width, y >= 0, y < height {
                    let i = y * width + x
                    if ink[i] { run.append(i) } else if !run.isEmpty { close() }
                    x += dx; y += dy
                }
                if !run.isEmpty { close() }
            }
        }
        // Across and down only: a diagonal run is short at every square stroke end, which is not a thin stroke.
        // A slanted stroke therefore measures a little wide (by 1/cos of its lean).
        walk(starts: (0..<height).map { (0, $0) }, dx: 1, dy: 0)
        walk(starts: (0..<width).map { ($0, 0) }, dx: 0, dy: 1)
        let widths = thick.filter { $0 < .greatestFiniteMagnitude }.sorted()
        guard !widths.isEmpty else { return nil }
        let at = min(widths.count - 1, Int(Double(widths.count) * share))
        return MarkGeometry(thinStroke: Double(widths[at]) / Double(height))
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
        if let stored = stored[key] { return MarkGeometry(thinStroke: stored) }
        if let hit = cache[asset] { return hit }
        let made = UIImage(named: asset).flatMap { measure(image: $0) }
        cache[asset] = .some(made)
        return made
    }
    @MainActor private static var cache: [String: MarkGeometry?] = [:]

    private struct Stored: Decodable { let thinStroke: [String: Double] }
    static let stored: [String: Double] = {
        guard let url = Bundle.main.url(forResource: "make-wordmark-geometry", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode(Stored.self, from: data))?.thinStroke ?? [:]
    }()
}
