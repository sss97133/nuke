// DensityContours.swift — THERMAL: the island as a living heat signature.
//
// The operator's spec (2026-07-02, with FLIR + Helsinki tourism references):
// "heatmaps usually capture LIFE. heat radiating from vibrant living spots."
// Not a wash, not cartography — RADIANCE. The KDE field renders as emitted
// light over the DARK map: dim ember at the edges, orange body, yellow-hot
// cores where the island actually lives. Additive blend on a dark ground =
// thermal camera. Zoom in and daylight returns with the particles.
//
// Field is log-compressed (Gustavia's centroid spike is orders beyond
// St Jean's; linear range would leave one blob) and computed only when the
// camera rests.

import MapKit
import SwiftUI

enum DensityField {
    struct Grid {
        let values: [Double]   // log-normalized 0…1
        let w: Int
        let h: Int
    }

    /// Gaussian-splat KDE on a grid, log-compressed, normalized to peak.
    static func grid(pins: [ConciergeService.MapPin],
                     region: MKCoordinateRegion) -> Grid {
        let W = 128, H = 84
        var field = [Double](repeating: 0, count: W * H)

        let latMin = region.center.latitude - region.span.latitudeDelta / 2
        let lonMin = region.center.longitude - region.span.longitudeDelta / 2

        // Kernel constant on the ground (~360m) — tight enough that radiance
        // hugs its sources instead of bathing the island.
        let kernelLat = 0.0033
        let sigmaCells = max(1.4, kernelLat / region.span.latitudeDelta * Double(H))
        let reach = Int(sigmaCells * 3)

        for pin in pins {
            let gx = (pin.lon - lonMin) / region.span.longitudeDelta * Double(W)
            let gy = (1 - (pin.lat - latMin) / region.span.latitudeDelta) * Double(H)
            guard gx > -Double(reach), gx < Double(W + reach),
                  gy > -Double(reach), gy < Double(H + reach) else { continue }
            let x0 = max(0, Int(gx) - reach), x1 = min(W - 1, Int(gx) + reach)
            let y0 = max(0, Int(gy) - reach), y1 = min(H - 1, Int(gy) + reach)
            if x0 > x1 || y0 > y1 { continue }
            for cy in y0...y1 {
                for cx in x0...x1 {
                    let dx = (Double(cx) - gx) / sigmaCells
                    let dy = (Double(cy) - gy) / sigmaCells
                    let d2 = dx * dx + dy * dy
                    if d2 < 9 { field[cy * W + cx] += exp(-d2 / 2) }
                }
            }
        }

        for i in field.indices { field[i] = log1p(field[i]) }
        let peak = field.max() ?? 0
        if peak > 0.3 {
            for i in field.indices { field[i] /= peak }
        }
        return Grid(values: field, w: W, h: H)
    }
}

/// The radiance: each field cell emits thermal light (plusLighter over the
/// dark map). Ember → orange → yellow-hot, alpha riding the density.
struct ThermalLayer: View {
    let grid: DensityField.Grid
    let intensity: Double
    /// The sources themselves — drawn as hot cores INSIDE the field (pre-blur)
    /// so a real place reads as an emission spike, never a sticker on top.
    let pins: [ConciergeService.MapPin]

    /// FLIR ramp. v is log-normalized density 0…1.
    private static func thermal(_ v: Double) -> (r: Double, g: Double, b: Double, a: Double) {
        // SDK-native heat (operator's correction: ironbow violated C5) —
        // the Apple-Weather register: deep umber → orange → warm white,
        // the brand's own temperature. No violet, no alien palette.
        let stops: [(Double, (Double, Double, Double))] = [
            (0.17, (0.38, 0.20, 0.06)),
            (0.50, (0.85, 0.45, 0.08)),
            (0.75, (1.00, 0.68, 0.15)),
            (1.00, (1.00, 0.95, 0.78)),
        ]
        var color = stops[0].1
        for i in 1..<stops.count {
            let (t0, c0) = stops[i - 1], (t1, c1) = stops[i]
            if v <= t1 {
                let t = max(0, (v - t0) / (t1 - t0))
                color = (c0.0 + (c1.0 - c0.0) * t, c0.1 + (c1.1 - c0.1) * t, c0.2 + (c1.2 - c0.2) * t)
                break
            }
            color = c1
        }
        // Heat permeates FROM ITS SOURCE only (operator's law): empty land is
        // as cold as the sea. Hard floor, then emission rises with density.
        let a = v < 0.17 ? 0 : min(0.88, pow((v - 0.17) / 0.83, 0.75) * 0.88)
        return (color.0, color.1, color.2, a)
    }

    /// The land in screen space — heat exists only where life can (the water
    /// is cold: infrared truth, operator's law). Same linear transform as the
    /// field; clipped AFTER the blur so the shoreline stays a hard thermal edge.
    let region: MKCoordinateRegion

    private func coastPath(_ size: CGSize) -> Path {
        let latMin = region.center.latitude - region.span.latitudeDelta / 2
        let lonMin = region.center.longitude - region.span.longitudeDelta / 2
        var path = Path()
        for ring in IslandCoast.rings {
            guard let first = ring.first else { continue }
            func pt(_ p: [Double]) -> CGPoint {
                CGPoint(
                    x: (p[1] - lonMin) / region.span.longitudeDelta * size.width,
                    y: (1 - (p[0] - latMin) / region.span.latitudeDelta) * size.height
                )
            }
            path.move(to: pt(first))
            for p in ring.dropFirst() { path.addLine(to: pt(p)) }
            path.closeSubpath()
        }
        return path
    }

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
                let cw = size.width / CGFloat(grid.w - 1)
                let ch = size.height / CGFloat(grid.h - 1)
                for cy in 0..<grid.h {
                    for cx in 0..<grid.w {
                        let v = grid.values[cy * grid.w + cx]
                        let c = Self.thermal(v)
                        guard c.a > 0.01 else { continue }
                        let rect = CGRect(x: CGFloat(cx) * cw - cw / 2,
                                          y: CGFloat(cy) * ch - ch / 2,
                                          width: cw * 1.6, height: ch * 1.6)
                        ctx.fill(Path(ellipseIn: rect),
                                 with: .color(Color(red: c.r, green: c.g, blue: c.b)
                                    .opacity(c.a * intensity)))
                    }
                }
                // Emission spikes: each source is a hot point in the field.
                // Featured burn brighter. Blurred with everything — one physics.
                let latMin = region.center.latitude - region.span.latitudeDelta / 2
                let lonMin = region.center.longitude - region.span.longitudeDelta / 2
                for pin in pins {
                    let x = (pin.lon - lonMin) / region.span.longitudeDelta * size.width
                    let y = (1 - (pin.lat - latMin) / region.span.latitudeDelta) * size.height
                    guard x > -10, x < size.width + 10, y > -10, y < size.height + 10 else { continue }
                    let r: CGFloat = pin.isFeatured ? 5 : 2.5
                    let a: Double = (pin.isFeatured ? 0.85 : 0.4) * intensity
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                        with: .radialGradient(
                            Gradient(colors: [Color(red: 1, green: 0.98, blue: 0.85).opacity(a), .clear]),
                            center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r
                        )
                    )
                }
            }
            .blur(radius: 9)
            .clipShape(coastPath(geo.size))
            .blendMode(.plusLighter)   // emitted light over the dark ground
        }
        .allowsHitTesting(false)
    }
}
