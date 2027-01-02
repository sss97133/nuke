// GlassCardGround.swift — a car's photo made into the ground of its card.
//
// The phone cuts the car out of the photo (Apple's own cut-out, on the phone), sets it whole into the place its card gives it, lets
// the photo's colours run on over the rest of the card with no drawing in them, and lays the card's shades over it. Out come two
// pictures, with the car and without it, and the car's outline. This is how the photo is printed, not a reading of it: nothing of
// it is stored or sent.

import CoreGraphics
import Foundation
import Metal
import simd
import Vision

final class GlassCardGround: @unchecked Sendable {
    /// Which photo, in which place, under which shades.
    let key: String
    /// The whole ground of the card with the car in it, and the same without the car.
    let picture: MTLTexture, scenery: MTLTexture
    /// The car's outline, card mm. The whole photo's where no car could be cut out.
    let car: CGPath
    let isCut: Bool

    /// Pixels a millimetre: about what a card one across takes on a phone with three pixels a point.
    static let px: CGFloat = 17
    var weight: Int { picture.allocatedSize + scenery.allocatedSize }

    /// Takes some tenths of a second: call it off the main thread. `size` is the card's, mm.
    init?(photo: CGImage, key: String, place: CGRect, shades: [GlassCardRows.Shade], size: CGSize, cut given: GlassCardCut? = nil) {
        let w = Int((size.width * Self.px).rounded()), h = Int((size.height * Self.px).rounded())
        guard let engine = GlassCardEngine.shared, photo.width > 8, photo.height > 8, place.width > 0, place.height > 0, w > 64, h > 64,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        // Both pictures in memory of our own: a context may go as soon as it has drawn, and its memory with it.
        let with = UnsafeMutablePointer<UInt32>.allocate(capacity: w * h), without = UnsafeMutablePointer<UInt32>.allocate(capacity: w * h)
        defer {
            with.deallocate()
            without.deallocate()
        }
        with.initialize(repeating: 0, count: w * h)
        guard let canvas = CGContext(data: with, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let cut = given ?? GlassCardCut(photo)
        let whole = CGRect(x: 0, y: 0, width: photo.width, height: photo.height), box = cut?.box ?? whole
        let k = min(place.width / box.width, place.height / box.height)    // mm a pixel of the photo
        let corner = CGPoint(x: place.midX - box.midX * k, y: place.midY - box.midY * k)
        let there = CGRect(x: corner.x, y: corner.y, width: whole.width * k, height: whole.height * k)
        let round = min(0.8, there.width / 2, there.height / 2)    // a path's corner may not be more than half a side
        car = cut?.outline(scale: k, corner: corner) ?? CGPath(roundedRect: there, cornerWidth: round, cornerHeight: round, transform: nil)
        isCut = cut != nil
        self.key = key

        // The photo in its place, its edges running on over the rest of the card.
        let d = there.applying(CGAffineTransform(scaleX: Self.px, y: Self.px))
        canvas.interpolationQuality = .high
        canvas.draw(photo, in: CGRect(x: d.minX, y: CGFloat(h) - d.maxY, width: d.width, height: d.height))
        let x0 = min(max(Int(d.minX.rounded(.up)), 0), w - 1), x1 = max(min(Int(d.maxX.rounded(.down)), w), x0 + 1)
        let y0 = min(max(Int(d.minY.rounded(.up)), 0), h - 1), y1 = max(min(Int(d.maxY.rounded(.down)), h), y0 + 1)
        for y in y0 ..< y1 {
            let row = with + y * w
            if x0 > 0 { row.update(repeating: row[x0], count: x0) }
            if x1 < w { (row + x1).update(repeating: row[x1 - 1], count: w - x1) }
        }
        for y in 0 ..< y0 { (with + y * w).update(from: with + y0 * w, count: w) }
        for y in y1 ..< h { (with + y * w).update(from: with + (y1 - 1) * w, count: w) }

        // The same without the car.
        without.initialize(from: with, count: w * h)
        if isCut { Self.fill(car, in: without, w, h) }

        guard let picture = engine.texture(.rgba8Unorm_srgb, w, h, target: false),
              let scenery = engine.texture(.rgba8Unorm_srgb, w, h, target: false) else { return nil }
        self.picture = picture
        self.scenery = scenery
        // A photo printed whole stands on its own colours; a car cut out stands in its own photo.
        let stands = isCut ? car.boundingBoxOfPath : nil
        Self.finish(with, w, h, photo: there, car: stands, sharp: true, shades).withUnsafeBytes {
            picture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 4)
        }
        Self.finish(without, w, h, photo: there, car: stands, sharp: isCut, shades).withUnsafeBytes {
            scenery.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 4)
        }
    }

    // MARK: Light

    /// Every byte of an sRGB picture in linear light, and back from 4096 steps of it.
    private static let linear: [Float] = (0 ..< 256).map { (i: Int) -> Float in
        let v = Double(i) / 255
        return Float(v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4))
    }
    private static let byte: [UInt8] = (0 ..< 4096).map { (i: Int) -> UInt8 in
        let v = Double(i) / 4095
        let s: Double = v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
        return UInt8((255 * s).rounded())
    }

    @inline(__always) private static func light(_ p: UInt32, _ l: UnsafePointer<Float>) -> SIMD4<Float> {
        let r = Int(p & 255), g = Int((p >> 8) & 255), b = Int((p >> 16) & 255)
        return SIMD4<Float>(l[r], l[g], l[b], 1)
    }
    @inline(__always) private static func pixel(_ c: SIMD4<Float>, _ b: UnsafePointer<UInt8>) -> UInt32 {
        let v: SIMD4<Float> = c.clamped(lowerBound: .zero, upperBound: .one) * 4095 + 0.5
        let r = UInt32(b[Int(v.x)]), g = UInt32(b[Int(v.y)]), blue = UInt32(b[Int(v.z)])
        return 0xFF00_0000 | (blue << 16) | (g << 8) | r
    }

    /// A small picture read between its pixels.
    private struct Small {
        var w: Int, h: Int, c: [SIMD4<Float>]
        /// The row at `y` (in its own pixels, their middles at whole numbers).
        func row(_ y: Float) -> [SIMD4<Float>] {
            let v = min(max(y, 0), Float(h - 1)), a = Int(v), b = min(a + 1, h - 1), t = v - Float(a)
            return (0 ..< w).map { (x: Int) -> SIMD4<Float> in
                let from = c[a * w + x], to = c[b * w + x]
                return from + (to - from) * t
            }
        }
        static func at(_ row: UnsafeBufferPointer<SIMD4<Float>>, _ x: Float) -> SIMD4<Float> {
            let v = min(max(x, 0), Float(row.count - 1)), a = Int(v), b = min(a + 1, row.count - 1)
            return row[a] + (row[b] - row[a]) * (v - Float(a))
        }
    }

    /// `p` at a `step`th of its size, in linear light. `weigh` says how much a small pixel counts; what counts for nothing stays empty.
    private static func small(_ p: UnsafePointer<UInt32>, _ w: Int, _ h: Int, step: Int, weigh: (Int) -> Float = { _ in 1 }) -> Small {
        var s = Small(w: (w + step - 1) / step, h: (h + step - 1) / step, c: [])
        s.c.reserveCapacity(s.w * s.h)
        linear.withUnsafeBufferPointer { l in
            for y in 0 ..< s.h {
                for x in 0 ..< s.w {
                    let much = weigh(y * s.w + x)
                    guard much > 0 else { s.c.append(.zero); continue }
                    var sum = SIMD4<Float>.zero, n: Float = 0
                    for v in stride(from: y * step, to: min((y + 1) * step, h), by: 2) {
                        for u in stride(from: x * step, to: min((x + 1) * step, w), by: 2) { sum += light(p[v * w + u], l.baseAddress!); n += 1 }
                    }
                    s.c.append(sum / n * much)
                }
            }
        }
        return s
    }

    /// The photo's colours with no drawing in them: a soft blur 2.6 mm wide.
    private static func soft(_ p: UnsafePointer<UInt32>, _ w: Int, _ h: Int) -> Small {
        let step = 8
        var s = small(p, w, h, step: step)
        let wide = 2.6 * Float(px) / Float(step), n = Int((3 * wide).rounded(.up))
        var kernel = (-n ... n).map { (i: Int) -> Float in exp(-Float(i * i) / (2 * wide * wide)) }
        let sum = kernel.reduce(0, +)
        kernel = kernel.map { $0 / sum }
        for across in [true, false] {
            let from = s.c, count = across ? s.w : s.h
            for y in 0 ..< s.h {
                for x in 0 ..< s.w {
                    var c = SIMD4<Float>.zero
                    let i = across ? x : y
                    for j in -n ... n {
                        let at = min(max(i + j, 0), count - 1)
                        c += from[across ? y * s.w + at : at * s.w + x] * kernel[j + n]
                    }
                    s.c[y * s.w + x] = c
                }
            }
        }
        return s
    }

    // MARK: The ground without the car

    /// Takes the car out of the picture: every point under it gets the colours round it, the nearest first, a little beyond its outline.
    private static func fill(_ car: CGPath, in p: UnsafeMutablePointer<UInt32>, _ w: Int, _ h: Int) {
        let step = 4, sw = (w + step - 1) / step, sh = (h + step - 1) / step, room = CGFloat(0.3)
        let hole = UnsafeMutablePointer<UInt8>.allocate(capacity: sw * sh)
        defer { hole.deallocate() }
        hole.initialize(repeating: 0, count: sw * sh)
        guard let c = CGContext(data: hole, width: sw, height: sh, bitsPerComponent: 8, bytesPerRow: sw, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        c.translateBy(x: 0, y: CGFloat(sh))
        c.scaleBy(x: px / CGFloat(step), y: -px / CGFloat(step))
        c.setFillColor(gray: 1, alpha: 1)
        c.setStrokeColor(gray: 1, alpha: 1)
        c.setLineWidth(room * 2)
        c.setLineJoin(.round)
        c.addPath(car)
        c.fillPath(using: .winding)
        c.addPath(car)
        c.strokePath()
        let near = filled(small(p, w, h, step: step) { hole[$0] == 0 ? 1 : 0 })
        let cover = Small(w: sw, h: sh, c: (0 ..< sw * sh).map { SIMD4(repeating: Float(hole[$0]) / 255) })
        let box = car.boundingBoxOfPath.insetBy(dx: -room - 0.6, dy: -room - 0.6)
        let top = min(max(Int(box.minY * px), 0), h), end = min(max(Int(box.maxY * px) + 1, top), h)
        let left = min(max(Int(box.minX * px), 0), w), right = min(max(Int(box.maxX * px) + 1, left), w)
        linear.withUnsafeBufferPointer { l in
            byte.withUnsafeBufferPointer { b in
                for y in top ..< end {
                    let v = (Float(y) + 0.5) / Float(step) - 0.5, row = p + y * w
                    near.row(v).withUnsafeBufferPointer { near in
                        cover.row(v).withUnsafeBufferPointer { cover in
                            for x in left ..< right {
                                let u = (Float(x) + 0.5) / Float(step) - 0.5, much = Small.at(cover, u).x
                                guard much > 0 else { continue }
                                let own = light(row[x], l.baseAddress!)
                                row[x] = pixel(own + (Small.at(near, u) - own) * much, b.baseAddress!)
                            }
                        }
                    }
                }
            }
        }
    }

    /// The empty points of `s` filled from ever smaller copies of it. Each colour carries how much of it is there.
    private static func filled(_ s: Small) -> Small {
        guard s.w > 1 || s.h > 1 else { return Small(w: 1, h: 1, c: [s.c[0].w > 0 ? s.c[0] / s.c[0].w : SIMD4(0, 0, 0, 1)]) }
        var half = Small(w: (s.w + 1) / 2, h: (s.h + 1) / 2, c: [])
        half.c = Array(repeating: .zero, count: half.w * half.h)
        for y in 0 ..< s.h { for x in 0 ..< s.w { half.c[y / 2 * half.w + x / 2] += s.c[y * s.w + x] } }
        for i in half.c.indices where half.c[i].w > 1 { half.c[i] /= half.c[i].w }
        let under = filled(half)
        var out = s
        for y in 0 ..< s.h {
            under.row((Float(y) + 0.5) / 2 - 0.5).withUnsafeBufferPointer { row in
                for x in 0 ..< s.w {
                    let i = y * s.w + x, have = s.c[i].w
                    if have < 1 { out.c[i] = s.c[i] + Small.at(row, (Float(x) + 0.5) / 2 - 0.5) * (1 - have) }
                }
            }
        }
        return out
    }

    // MARK: The whole card's picture

    /// How much of the photo itself is printed at `v`, along one direction of the card: none beyond its edges `from` and `to`, all of
    /// it 5 mm inside them, or from where the car begins and ends when that is nearer. No car: all of it from edge to edge.
    private static func share(_ v: Float, _ from: CGFloat, _ to: CGFloat, car: (from: CGFloat, to: CGFloat)?) -> Float {
        let before = v - Float(from), after = Float(to) - v
        guard before > 0, after > 0 else { return 0 }
        guard let car else { return 1 }
        let first = Float(min(max(car.from - from, 0.4), 5)), last = Float(min(max(to - car.to, 0.4), 5))
        return min(1, before / first) * min(1, after / last)
    }

    /// `p` as it is printed: beyond the photo its colours go on with no drawing in them, the change between its edge and the `car`,
    /// and the shades lie over it. Not `sharp`: only the colours.
    private static func finish(_ p: UnsafePointer<UInt32>, _ w: Int, _ h: Int, photo: CGRect, car: CGRect?, sharp: Bool, _ shades: [GlassCardRows.Shade]) -> [UInt32] {
        let ground = soft(p, w, h), wide = CGFloat(w) / px, frame: CGFloat = 2
        // A side of the photo under the card's frame, or beyond the card, is no edge.
        let left: CGFloat = photo.minX > frame ? photo.minX : -99, right: CGFloat = photo.maxX < wide - frame ? photo.maxX : wide + 99
        var across: [Float]?
        if let car, left > 0 || right < wide {
            across = (0 ..< w).map { (x: Int) -> Float in share((Float(x) + 0.5) / Float(px), left, right, car: (from: car.minX, to: car.maxX)) }
        }
        let inks = shades.map { SIMD4($0.start, $0.end, $0.share, 0) }, colours = shades.map { SIMD4(GlassCardFace.linear($0.ink), 0) }
        func smooth(_ v: Float) -> Float { let t = min(max(v, 0), 1); return t * t * (3 - 2 * t) }
        return [UInt32](unsafeUninitializedCapacity: w * h) { out, count in
            linear.withUnsafeBufferPointer { l in
                byte.withUnsafeBufferPointer { b in
                    for y in 0 ..< h {
                        let at = (Float(y) + 0.5) / Float(px)
                        let down: Float = sharp ? share(at, photo.minY, photo.maxY, car: car.map { (from: $0.minY, to: $0.maxY) }) : 0
                        var keep: Float = 1, over = SIMD4<Float>.zero
                        for (s, ink) in zip(inks, colours) where s.x != s.y {
                            let u = smooth((at - s.x) / (s.y - s.x)) * s.z
                            keep *= 1 - u
                            over = over * (1 - u) + ink * u
                        }
                        let from = p + y * w, to = out.baseAddress! + y * w
                        if down > 0.999, keep > 0.999, across == nil {
                            to.initialize(from: from, count: w)
                            continue
                        }
                        ground.row((Float(y) + 0.5) / 8 - 0.5).withUnsafeBufferPointer { row in
                            let even = smooth(down)
                            for x in 0 ..< w {
                                var c = Small.at(row, (Float(x) + 0.5) / 8 - 0.5)
                                let own: Float = across.map { smooth(down * $0[x]) } ?? even
                                if own > 0 { c += (light(from[x], l.baseAddress!) - c) * own }
                                (to + x).initialize(to: pixel(c * keep + over, b.baseAddress!))
                            }
                        }
                    }
                }
            }
            count = w * h
        }
    }
}

// MARK: - The cut-out

/// The car cut out of its photo: closed rings of points in the photo's pixels, the car's own edge and the holes in it, which run the
/// other way round.
struct GlassCardCut: Sendable {
    let rings: [[SIMD2<Float>]]
    let box: CGRect

    /// nil when there is no car to cut out: nothing large stands out, or the photo itself cuts it off.
    init?(_ photo: CGImage) {
        guard let (mask, w, h, step) = Self.mask(photo) else { return nil }
        self.init(mask: mask, w, h, step: step)
    }

    /// From a mask of 0 to 1 with one empty point all round it, `step` pixels of the photo a point.
    init?(mask: [Float], _ w: Int, _ h: Int, step: Int) {
        let all = Self.rings(Self.softened(Self.softened(mask, w, h), w, h), w, h), areas = all.map(Self.area)
        guard let largest = areas.max(by: { abs($0) < abs($1) }), abs(largest) > 0 else { return nil }
        // Crumbs beside the car go; a hole in it stays.
        let kept = zip(all, areas).filter { (one: ([SIMD2<Float>], Float)) -> Bool in
            let share: Float = one.1 / largest    // a hole runs the other way round, so its share is below nothing
            return share > 0.02 || share < -0.0004
        }
        var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
        for (ring, area) in kept where area * largest > 0 { for p in ring { low = simd_min(low, p); high = simd_max(high, p) } }
        // A point stands for the middle of its own patch of the photo; the first row and column are the empty ones.
        let scale = Float(step)
        func there(_ p: SIMD2<Float>) -> SIMD2<Float> { (p - 0.5) * scale }
        rings = kept.map { $0.0.map(there) }
        let a = there(low), b = there(high)
        box = CGRect(x: CGFloat(a.x), y: CGFloat(a.y), width: CGFloat(b.x - a.x), height: CGFloat(b.y - a.y))

        let wide = Float(w - 2), tall = Float(h - 2), size = high - low
        guard abs(largest) > 0.05 * wide * tall, size.x > 0.25 * wide else { return nil }
        // How much of the photo's own edges the car runs into.
        func covered(_ count: Int, _ value: (Int) -> Float) -> Float {
            var sum: Float = 0
            for i in 0 ..< count where value(i) > 0.5 { sum += 1 }
            return sum
        }
        let left = covered(h) { mask[$0 * w + 2] }, right = covered(h) { mask[$0 * w + w - 3] }
        let head = covered(w) { mask[2 * w + $0] }, foot = covered(w) { mask[(h - 3) * w + $0] }
        guard max(left, right) < 0.10 * size.y, head < 0.10 * size.x, foot < 0.20 * size.x else { return nil }
    }

    /// The outline on the card: `scale` mm a pixel, the photo's corner at `corner`. A smooth curve through the middle of every side of
    /// the simplified ring, so no corner shows.
    func outline(scale: CGFloat, corner: CGPoint) -> CGPath {
        let path = CGMutablePath(), k = Float(scale), o = SIMD2(Float(corner.x), Float(corner.y))
        for ring in rings {
            let p = Self.simplified(ring.map { $0 * k + o }, 0.035)
            guard p.count > 2, abs(Self.area(p)) > 0.5 else { continue }
            func middle(_ i: Int) -> CGPoint { let m = (p[i] + p[(i + 1) % p.count]) / 2; return CGPoint(x: CGFloat(m.x), y: CGFloat(m.y)) }
            path.move(to: middle(p.count - 1))
            for i in p.indices { path.addQuadCurve(to: middle(i), control: CGPoint(x: CGFloat(p[i].x), y: CGFloat(p[i].y))) }
            path.closeSubpath()
        }
        return path
    }

    // MARK: The mask

    /// The largest thing near the middle of the photo, as Apple's cut-out sees it, at no more than 1024 points a side.
    private static func mask(_ photo: CGImage) -> (mask: [Float], w: Int, h: Int, step: Int)? {
        let on = VNImageRequestHandler(cgImage: photo, options: [:])
        func look(_ ask: VNGenerateForegroundInstanceMaskRequest) throws -> VNInstanceMaskObservation? {
            try on.perform([ask])
            return ask.results?.first
        }
        var seen: VNInstanceMaskObservation?
        do { seen = try look(VNGenerateForegroundInstanceMaskRequest()) } catch {
            // Without its usual chip Vision gives up; the processor can do it too (as in VisionEngine).
            let again = VNGenerateForegroundInstanceMaskRequest()
            do {
                guard let cpu = try again.supportedComputeStageDevices[.main]?.first(where: { if case .cpu = $0 { return true } else { return false } }) else { throw error }
                again.setComputeDevice(cpu, for: .main)
                seen = try look(again)
            } catch { print("GlassCard: no cut-out, \(error.localizedDescription)") }
        }
        guard let found = seen, let car = subject(found.instanceMask),
              let whole = try? found.generateScaledMaskForImage(forInstances: IndexSet(integer: car), from: on) else { return nil }
        CVPixelBufferLockBaseAddress(whole, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(whole, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(whole) == kCVPixelFormatType_OneComponent32Float, let base = CVPixelBufferGetBaseAddress(whole) else { return nil }
        let pw = CVPixelBufferGetWidth(whole), ph = CVPixelBufferGetHeight(whole), row = CVPixelBufferGetBytesPerRow(whole) / 4
        let from = base.assumingMemoryBound(to: Float.self), step = max(1, (max(pw, ph) + 1023) / 1024), w = pw / step + 2, h = ph / step + 2
        guard pw == photo.width, ph == photo.height, w > 16, h > 16 else { return nil }
        var mask = [Float](repeating: 0, count: w * h)
        for y in 1 ..< h - 1 {
            for x in 1 ..< w - 1 {
                var sum: Float = 0
                for v in 0 ..< step { for u in 0 ..< step { sum += from[((y - 1) * step + v) * row + (x - 1) * step + u] } }
                mask[y * w + x] = sum / Float(step * step)
            }
        }
        return (mask, w, h, step)
    }

    /// The number of the thing that is largest, one near the middle before one at the side.
    private static func subject(_ labels: CVPixelBuffer) -> Int? {
        CVPixelBufferLockBaseAddress(labels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(labels, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(labels) == kCVPixelFormatType_OneComponent8, let base = CVPixelBufferGetBaseAddress(labels) else { return nil }
        let w = CVPixelBufferGetWidth(labels), h = CVPixelBufferGetHeight(labels), row = CVPixelBufferGetBytesPerRow(labels), p = base.assumingMemoryBound(to: UInt8.self)
        var points = [SIMD3<Float>](repeating: .zero, count: 256)
        for y in 0 ..< h { for x in 0 ..< w where p[y * row + x] != 0 { points[Int(p[y * row + x])] += SIMD3(Float(x), Float(y), 1) } }
        func weight(_ s: SIMD3<Float>) -> Float {
            guard s.z > 0 else { return 0 }
            let off = SIMD2(s.x / s.z / Float(w) - 0.5, s.y / s.z / Float(h) - 0.5)
            return s.z * (1 - 0.8 * min(1, simd_length(off)))
        }
        guard let best = points.indices.max(by: { weight(points[$0]) < weight(points[$1]) }), points[best].z > 0 else { return nil }
        return best
    }

    /// Each point with half of its neighbours', a quarter from each side, both ways.
    private static func softened(_ m: [Float], _ w: Int, _ h: Int) -> [Float] {
        var a = m, b = m
        for y in 1 ..< h - 1 { for x in 1 ..< w - 1 { let i = y * w + x; a[i] = (m[i - 1] + 2 * m[i] + m[i + 1]) / 4 } }
        for y in 1 ..< h - 1 { for x in 1 ..< w - 1 { let i = y * w + x; b[i] = (a[i - w] + 2 * a[i] + a[i + w]) / 4 } }
        return b
    }

    // MARK: The edge

    /// Where `m` passes one half, as closed rings with the inside always on the same hand.
    static func rings(_ m: [Float], _ w: Int, _ h: Int) -> [[SIMD2<Float>]] {
        // A side of the grid has a number: twice that of the point it starts from, one more when it goes down instead of across.
        // Where a ring comes in over a side, `next` holds the side it goes out over.
        var next = [Int32](repeating: -1, count: 2 * w * h)
        for y in 0 ..< h - 1 {
            for x in 0 ..< w - 1 {
                let i = y * w + x, a = m[i], b = m[i + 1], c = m[i + w + 1], d = m[i + w]
                let code = (a >= 0.5 ? 1 : 0) | (b >= 0.5 ? 2 : 0) | (c >= 0.5 ? 4 : 0) | (d >= 0.5 ? 8 : 0)
                if code == 0 || code == 15 { continue }
                let head = 2 * i, left = 2 * i + 1, right = 2 * i + 3, foot = 2 * (i + w), joined = a + b + c + d >= 2
                switch code {
                case 1: next[head] = Int32(left)
                case 2: next[right] = Int32(head)
                case 3: next[right] = Int32(left)
                case 4: next[foot] = Int32(right)
                case 6: next[foot] = Int32(head)
                case 7: next[foot] = Int32(left)
                case 8: next[left] = Int32(foot)
                case 9: next[head] = Int32(foot)
                case 11: next[right] = Int32(foot)
                case 12: next[left] = Int32(right)
                case 13: next[head] = Int32(right)
                case 14: next[left] = Int32(head)
                case 5: next[head] = Int32(joined ? right : left); next[foot] = Int32(joined ? left : right)
                default: next[left] = Int32(joined ? head : foot); next[right] = Int32(joined ? foot : head)
                }
            }
        }
        func point(_ side: Int) -> SIMD2<Float> {
            let i = side / 2, down = side % 2 == 1, a = m[i], b = m[down ? i + w : i + 1], t = (0.5 - a) / (b - a)
            return SIMD2(Float(i % w) + (down ? 0 : t), Float(i / w) + (down ? t : 0))
        }
        var out: [[SIMD2<Float>]] = []
        for start in next.indices where next[start] >= 0 {
            var ring: [SIMD2<Float>] = [], side = start
            while next[side] >= 0 {
                let to = Int(next[side])
                next[side] = -1
                ring.append(point(side))
                side = to
            }
            if ring.count > 7 { out.append(ring) }
        }
        return out
    }

    static func area(_ p: [SIMD2<Float>]) -> Float {
        var sum: Float = 0
        for i in p.indices { let a = p[i], b = p[(i + 1) % p.count]; sum += a.x * b.y - b.x * a.y }
        return sum / 2
    }

    /// The ring with the points left out that lie within `near` of the line without them.
    static func simplified(_ ring: [SIMD2<Float>], _ near: Float) -> [SIMD2<Float>] {
        guard ring.count > 3, let from = ring.indices.min(by: { ring[$0].x < ring[$1].x }) else { return ring }
        let p = Array(ring[from...] + ring[...from])    // closed: it ends on the point it begins with
        guard let far = p.indices.max(by: { simd_distance_squared(p[$0], p[0]) < simd_distance_squared(p[$1], p[0]) }) else { return ring }
        var keep = [Bool](repeating: false, count: p.count), work = [(0, far), (far, p.count - 1)]
        keep[0] = true
        keep[far] = true
        while let (a, b) = work.popLast() {
            guard b - a > 1 else { continue }
            let line = p[b] - p[a], long = simd_length(line)
            var most: Float = 0, at = a
            for i in a + 1 ..< b {
                let q = p[i] - p[a], off = long > 1e-9 ? abs(q.x * line.y - q.y * line.x) / long : simd_length(q)
                if off > most { most = off; at = i }
            }
            if most > near { keep[at] = true; work += [(a, at), (at, b)] }
        }
        return p.indices.dropLast().filter { keep[$0] }.map { p[$0] }
    }
}
