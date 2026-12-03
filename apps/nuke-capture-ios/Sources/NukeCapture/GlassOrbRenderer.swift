// GlassOrbRenderer.swift — renders the Live Activity's liquid-glass marble as a bitmap, per pixel.
//
// The widget extension can only stack SwiftUI layers; it cannot bend the pixels behind a shape, and
// bending is what makes glass read as glass (owner, 2026-12-03: "thats not liquid glass" about a
// gradient bubble). So the app does the optics here and sends the finished marble in the activity
// state (NukeWorkAttributes.ContentState.orb, ≤ orbByteCap bytes).
//
// The model: a clear glass dome over a source image.
//   * Refraction: the center magnifies slightly; toward the rim the dome's slope bends rays outward,
//     so the rim shows content from beyond the circle, stretched (the Liquid Glass edge).
//   * Dispersion: red and blue bend by slightly different amounts, only where the slope is steep.
//   * Light: a key light at `lightAngle` catches the rim as a thin bright edge; a weaker one sits
//     opposite; Fresnel brightens the grazing rim. No tint anywhere: the glass is colorless.
// Source: the photo the server just read, or with none yet, soft colored light drifting behind the
// glass (`phase`), so the marble is alive before the first frame lands.

import UIKit

enum GlassOrbRenderer {
    /// Pixel side of the rendered marble.
    static let side = 84

    static func render(photo: UIImage?, lightAngle: Double, phase: Double, side: Int = side) -> UIImage? {
        let n = side
        // Source canvas is larger than the lens so the rim can pull in content from outside it.
        let srcSide = n * 2
        guard let src = photo.flatMap({ pixels($0, side: srcSide) }) ?? glow(side: srcSide, phase: phase) else { return nil }

        var out = [UInt8](repeating: 0, count: n * n * 4)
        let lx = cos(lightAngle), ly = sin(lightAngle)
        let half = Double(n) / 2
        let srcScale = 0.62          // lens radius covers 62% of the source half-width: a slight zoom in
        let bend = 0.95              // how far the steep rim reaches outward
        let spread = 0.07            // red/blue split at the rim

        func sample(_ x: Double, _ y: Double, channel c: Int) -> Double {
            // x, y in lens units (1 = lens radius); map into the source canvas and clamp.
            let fx = (x * srcScale + 1) / 2 * Double(srcSide - 1)
            let fy = (y * srcScale + 1) / 2 * Double(srcSide - 1)
            let ix = min(max(Int(fx.rounded()), 0), srcSide - 1)
            let iy = min(max(Int(fy.rounded()), 0), srcSide - 1)
            return Double(src[(iy * srcSide + ix) * 4 + c]) / 255
        }

        for py in 0..<n {
            for px in 0..<n {
                let u = (Double(px) + 0.5 - half) / half
                let v = (Double(py) + 0.5 - half) / half
                let r = sqrt(u * u + v * v)
                let i = (py * n + px) * 4
                // Anti-aliased edge over black (the island's own color).
                let coverage = min(max((1 - r) * half + 0.5, 0), 1)
                if coverage <= 0 { out[i + 3] = 255; continue }
                let rc = min(r, 0.999)
                let h = sqrt(1 - rc * rc)               // dome height; 1 at center, 0 at rim
                let slope = 1 - h                        // 0 at center, 1 at rim
                let dirx = r > 0 ? u / r : 0, diry = r > 0 ? v / r : 0

                func refracted(_ k: Double) -> (Double, Double) {
                    let sr = r * 0.86 + k * pow(slope, 1.6)
                    return (dirx * sr, diry * sr)
                }
                let (rx, ry) = refracted(bend * (1 + spread * 10))
                let (gx, gy) = refracted(bend)
                let (bx, by) = refracted(bend * (1 - spread * 10))
                var R = sample(rx, ry, channel: 0)
                var G = sample(gx, gy, channel: 1)
                var B = sample(bx, by, channel: 2)

                // Glass body: a dark refraction band just inside the rim gives the glass its thickness.
                let band = exp(-pow(r - 0.86, 2) / 0.004) * 0.32
                let body = (1 - band) * (1 - 0.12 * pow(slope, 3))
                R *= body; G *= body; B *= body

                // Rim light: a thin ring all the way round, bright where it faces the key light, a
                // second catch opposite (light passing through the glass and out the far edge).
                let facing = dirx * lx + diry * ly
                let ring = exp(-pow(r - 0.955, 2) / 0.0009)
                let rim = ring * (0.10 + 1.3 * pow(max(0, facing), 3) + 0.6 * pow(max(0, -facing), 4))
                let fresnel = pow(slope, 5) * 0.35
                // A small soft specular bloom just inside the rim on the key-light side.
                let sx = u - lx * 0.62, sy = v - ly * 0.62
                let spec = exp(-(sx * sx + sy * sy) / 0.03) * 0.5
                let light = rim + fresnel + spec
                R = R + light * (1 - R); G = G + light * (1 - G); B = B + light * (1 - B)

                out[i] = UInt8(min(max(R * coverage, 0), 1) * 255)
                out[i + 1] = UInt8(min(max(G * coverage, 0), 1) * 255)
                out[i + 2] = UInt8(min(max(B * coverage, 0), 1) * 255)
                out[i + 3] = 255
            }
        }
        return image(out, side: n)
    }

    /// The marble as a JPEG small enough for the activity state, or nil.
    static func jpeg(_ image: UIImage?) -> Data? {
        guard let image else { return nil }
        for q in [0.72, 0.6, 0.48, 0.36, 0.26] {
            if let d = image.jpegData(compressionQuality: q), d.count <= NukeWorkAttributes.ContentState.orbByteCap { return d }
        }
        return nil
    }

    // MARK: Sources

    /// Aspect-filled RGBA pixels of `image` on a square canvas.
    static func pixels(_ image: UIImage, side: Int) -> [UInt8]? {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let s = CGFloat(side)
        let square = UIGraphicsImageRenderer(size: CGSize(width: s, height: s), format: format).image { _ in
            let k = max(s / image.size.width, s / image.size.height)
            let w = image.size.width * k, h = image.size.height * k
            image.draw(in: CGRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h))
        }
        return rgba(square, side: side)
    }

    /// Soft colored light drifting on black: what the glass shows before a photo lands.
    static func glow(side: Int, phase: Double) -> [UInt8]? {
        let s = CGFloat(side)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let blobs: [(UIColor, Double)] = [
            (UIColor(red: 1.0, green: 0.35, blue: 0.55, alpha: 1), 0),
            (UIColor(red: 1.0, green: 0.62, blue: 0.25, alpha: 1), 1.9),
            (UIColor(red: 0.30, green: 0.62, blue: 1.0, alpha: 1), 3.7),
            (UIColor(red: 0.62, green: 0.40, blue: 1.0, alpha: 1), 5.0),
        ]
        let img = UIGraphicsImageRenderer(size: CGSize(width: s, height: s), format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            let cg = ctx.cgContext
            cg.setBlendMode(.screen)
            for (color, offset) in blobs {
                let a = phase + offset
                let c = CGPoint(x: s / 2 + cos(a) * s * 0.13, y: s / 2 + sin(a * 1.3) * s * 0.13)
                let colors = [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray
                guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { continue }
                cg.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: s * 0.24, options: [])
            }
        }
        return rgba(img, side: side)
    }

    private static func rgba(_ image: UIImage, side: Int) -> [UInt8]? {
        guard let cg = image.cgImage else { return nil }
        var buf = [UInt8](repeating: 0, count: side * side * 4)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return ok ? buf : nil
    }

    private static func image(_ px: [UInt8], side: Int) -> UIImage? {
        var px = px
        return px.withUnsafeMutableBytes { raw -> UIImage? in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                  let cg = ctx.makeImage() else { return nil }
            return UIImage(cgImage: cg)
        }
    }
}
