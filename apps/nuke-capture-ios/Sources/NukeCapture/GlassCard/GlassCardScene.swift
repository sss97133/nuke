// GlassCardScene.swift — a card face worked out at one size and lit for one tilt.
//
// Only the smooth inks of the ground and the frame come from a picture; a car's own card brings two, its photo with the car and
// without it. Which part owns each pixel is worked out from the outlines, the graphics chip turns the distance to each outline into
// slopes once, and every new tilt only lights those slopes. GlassCard.metal holds the maths.

import Metal
import QuartzCore
import SwiftUI
import UIKit
import simd

/// The chip's programs for the glass card, made once.
final class GlassCardEngine: @unchecked Sendable {
    static let shared: GlassCardEngine? = GlassCardEngine()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let rim, edge, bake, cast, light, show: MTLRenderPipelineState
    let nearest: MTLDepthStencilState
    /// The two maps a card is lit in, one pair for each size. Every card draws in them from the first pixel to the last and the
    /// chip takes the draws one after the other, so cards of one size share a pair.
    private var pairs: [(size: SIMD2<Int>, maps: [MTLTexture])] = []
    private let door = NSLock()

    private struct Missing: Error { let name: String }

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { return nil }
        func program(_ vertex: String, _ fragment: String, _ formats: [MTLPixelFormat], depth: Bool = false, highest: Bool = false) throws -> MTLRenderPipelineState {
            // Metal takes a pipeline without its fragment function and then draws nothing, so a missing one has to be said here.
            guard let v = library.makeFunction(name: vertex), let f = library.makeFunction(name: fragment) else { throw Missing(name: "\(vertex), \(fragment)") }
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = v
            d.fragmentFunction = f
            for (i, f) in formats.enumerated() {
                d.colorAttachments[i].pixelFormat = f
                d.colorAttachments[i].isBlendingEnabled = highest
                if highest { d.colorAttachments[i].rgbBlendOperation = .max; d.colorAttachments[i].alphaBlendOperation = .max }
            }
            if depth { d.depthAttachmentPixelFormat = .depth32Float }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        do {
            rim = try program("glassCardEdgeVertex", "glassCardRim", [.r8Unorm], highest: true)
            edge = try program("glassCardEdgeVertex", "glassCardEdge", [.rgba16Float], depth: true)
            bake = try program("glassCardQuad", "glassCardBake", [.rg16Float, .rgba8Unorm, .rgba8Unorm])
            cast = try program("glassCardQuad", "glassCardCast", [.rgba16Float])
            light = try program("glassCardQuad", "glassCardLight", [.rgba16Float])
            show = try program("glassCardQuad", "glassCardShow", [.rgba16Float])
        } catch {
            print("GlassCard: \(error)")
            return nil
        }
        let z = MTLDepthStencilDescriptor()
        z.depthCompareFunction = .less
        z.isDepthWriteEnabled = true
        guard let nearest = device.makeDepthStencilState(descriptor: z) else { return nil }
        self.device = device
        self.queue = queue
        self.nearest = nearest
    }

    func texture(_ format: MTLPixelFormat, _ w: Int, _ h: Int, levels: Int = 1, target: Bool = true) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
        d.mipmapLevelCount = levels
        d.usage = target ? [.renderTarget, .shaderRead] : .shaderRead
        d.storageMode = target ? .private : .shared
        return device.makeTexture(descriptor: d)
    }

    func pair(_ w: Int, _ h: Int) -> [MTLTexture]? {
        door.withLock {
            let size = SIMD2(w, h)
            if let had = pairs.firstIndex(where: { $0.size == size }) {
                pairs.append(pairs.remove(at: had))    // the ones used last stay longest
                return pairs.last?.maps
            }
            guard let a = texture(.rgba16Float, w, h), let b = texture(.rgba16Float, w, h) else { return nil }
            if pairs.count > 3 { pairs.removeFirst() }
            pairs.append((size, [a, b]))
            return [a, b]
        }
    }
}

/// The numbers a pass reads: the same layout as GlassCardFrame in GlassCard.metal.
private struct GlassCardFrame {
    var win = SIMD4<Float>()
    var eye = SIMD4<Float>(), lamp = SIMD4<Float>(), far = SIMD4<Float>()
    var turn = matrix_identity_float3x3
    var px: Float = 1, lod: Float = 0, depth: Float = 0, cut: Float = 0
    var level: Int32 = 0
    var headroom: Float = 1, spark: Float = 0.45, pad: Float = 0

    /// The card leaned by `tilt` degrees (x: right side away, y: top away) under two lamps that stay where they are.
    mutating func lean(_ tilt: SIMD2<Float>) {
        let x = tilt.y * .pi / 180, y = tilt.x * .pi / 180, cx = cos(x), sx = sin(x), cy = cos(y), sy = sin(y)
        turn = simd_float3x3(rows: [SIMD3(cy, sy * sx, sy * cx), SIMD3(0, cx, -sx), SIMD3(-sy, cy * sx, cy * cx)])
        let back = turn.transpose
        eye = SIMD4(back * SIMD3(0, 0, 560), 0)
        lamp = SIMD4(back * SIMD3(-150, -330, 900), 0)
        far = SIMD4(back * SIMD3(420, 520, 1000), 0)
    }
}

/// Which outlines a strip pass draws, and how wide: the same layout as GlassCardStrip in GlassCard.metal.
private struct GlassCardStrip { var first: UInt32; var reach: Float }

/// A window of a card face at one size, ready to be lit.
final class GlassCardScene: @unchecked Sendable {
    private struct Level { let index: Int; let slope, owner, cut, shade: MTLTexture }
    private struct Outline { let level: Int, part: UInt8, pieces: Range<Int> }

    let width: Int, height: Int
    private let engine: GlassCardEngine
    private var frame = GlassCardFrame()
    private let rows, runs: MTLBuffer
    private let picture, plain, rain: MTLTexture
    private var levels: [Level] = []
    private let lit: [MTLTexture]

    /// What its own maps take in memory, bytes.
    var weight: Int {
        var bytes = 0
        for level in levels { for map in [level.slope, level.owner, level.cut, level.shade] { bytes += map.allocatedSize } }
        return bytes
    }

    /// How far each level stands off the one under it, mm: the length of the shade it throws.
    static let stand: [Float] = [0, 3.2, 2.2, 1.1]

    /// Works out the part of `face` inside `window` (card mm) at `scale` pixels a millimetre. With `pieces`, only those pieces, cut
    /// out of the card with the sheet they lie on. Takes some tens of milliseconds: call it off the main thread.
    init?(face: GlassCardFace, pieces: Set<String>? = nil, window: CGRect, scale: CGFloat) {
        guard let engine = GlassCardEngine.shared, let queue = engine.queue.makeCommandBuffer(), window.width > 0 else { return nil }
        self.engine = engine
        let w = min(max(Int((window.width * scale).rounded()), 8), 4096), h = min(max(Int((window.height * scale).rounded()), 8), 4096)
        width = w
        height = h
        let parts = face.regions.filter { r in r.level == 0 || pieces.map { $0.contains(r.piece) } ?? true }
        let sheetOnly = pieces.map { $0.allSatisfy { id in !face.regions.contains { $0.piece == id && $0.level > 0 } } } ?? true
        // One scale for both ways: the height is what the whole rows cover, or the layers would drift apart towards the foot.
        frame.px = Float(w) / Float(window.width)
        frame.win = SIMD4(Float(window.minX), Float(window.minY), Float(window.width), Float(h) / frame.px)
        frame.lod = log2(63 / Float(window.width))
        frame.cut = sheetOnly ? 0 : 1

        // The tables: seven rows and sixty-four colours a part. Part 0 is nothing.
        let table = [SIMD4<Float>](repeating: .zero, count: 7) + parts.flatMap(\.rows)
        let colours = [SIMD4<Float>](repeating: .zero, count: 64) + parts.flatMap(\.run)
        let stride = MemoryLayout<SIMD4<Float>>.stride
        guard parts.count < 256, let rows = engine.device.makeBuffer(bytes: table, length: table.count * stride),
              let runs = engine.device.makeBuffer(bytes: colours, length: colours.count * stride),
              let picture = face.ground?.picture ?? Self.picture(engine, "glass-card-\(face.key)-ground"),
              let rain = Self.rain(engine, face.rain), let lit = engine.pair(w, h),
              let near = engine.texture(.rgba16Float, w, h), let depth = engine.texture(.depth32Float, w, h) else { return nil }
        self.rows = rows
        self.runs = runs
        self.picture = picture
        plain = face.ground?.scenery ?? picture
        self.rain = rain
        self.lit = lit

        // The outlines as straight pieces, all parts in one list, with each piece's part and how far that part reaches in from it.
        var lines: [SIMD4<Float>] = [], marks: [SIMD2<Float>] = [], outlines: [Outline] = []
        for (i, r) in parts.enumerated() where r.level > 0 {
            let path = r.outline.cgPath, first = lines.count
            guard path.boundingBox.intersects(window) else { continue }
            Self.straighten(path, turn: r.form == .pillow ? 0.026 : 0) { lines.append($0) }
            marks += Array(repeating: SIMD2(Float(i + 1), r.rows[5].w), count: lines.count - first)
            outlines.append(Outline(level: r.level, part: UInt8(i + 1), pieces: first ..< lines.count))
        }
        let some = max(lines.count, 1)
        guard let strips = engine.device.makeBuffer(bytes: lines.isEmpty ? [.zero] : lines, length: some * stride),
              let owned = engine.device.makeBuffer(bytes: marks.isEmpty ? [.zero] : marks, length: some * MemoryLayout<SIMD2<Float>>.stride),
              let fat = engine.texture(.r8Unorm, w, h) else { return nil }

        for level in 0 ..< 4 where level == 0 || outlines.contains(where: { $0.level == level }) {
            let mine = outlines.filter { $0.level == level }
            guard let own = engine.texture(.r8Unorm, w, h, target: false), let slope = engine.texture(.rg16Float, w, h),
                  let owner = engine.texture(.rgba8Unorm, w, h), let cut = engine.texture(.rgba8Unorm, w, h) else { return nil }
            let sw = 256, sh = max(1, Int((256 * window.height / window.width).rounded()))
            guard let shade = engine.texture(.rgba16Float, sw, sh, levels: 7.clamped(to: 1 ... Int(log2(Double(max(sw, sh)))) + 1)) else { return nil }
            var f = frame
            f.level = Int32(level)
            let map = Self.owners(mine, lines, from: SIMD2(f.win.x, f.win.y), px: f.px, w, h)
            own.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: map, bytesPerRow: w)
            if let from = mine.first?.pieces.lowerBound, let to = mine.last?.pieces.upperBound, let blit = queue.makeBlitCommandEncoder() {
                blit.copy(from: own, to: fat)
                blit.endEncoding()
                func strip(_ e: MTLRenderCommandEncoder, reach: Float) {
                    var which = GlassCardStrip(first: UInt32(from), reach: reach)
                    e.setVertexBytes(&f, length: MemoryLayout<GlassCardFrame>.stride, index: 0)
                    e.setVertexBuffer(strips, offset: 0, index: 1)
                    e.setVertexBuffer(owned, offset: 0, index: 2)
                    e.setVertexBytes(&which, length: MemoryLayout<GlassCardStrip>.stride, index: 3)
                    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: to - from)
                }
                Self.pass(queue, [fat], keep: true) { e in
                    e.setRenderPipelineState(engine.rim)
                    strip(e, reach: 0.5 / f.px)
                }
                Self.pass(queue, [near], depth: depth, clear: MTLClearColorMake(9, 0, 0, 0)) { e in
                    e.setRenderPipelineState(engine.edge)
                    e.setDepthStencilState(engine.nearest)
                    e.setFragmentTexture(fat, index: 0)
                    strip(e, reach: 0)
                }
            }
            Self.pass(queue, [slope, owner, cut]) { e in
                e.setRenderPipelineState(engine.bake)
                e.setFragmentBytes(&f, length: MemoryLayout<GlassCardFrame>.stride, index: 0)
                e.setFragmentBuffer(rows, offset: 0, index: 1)
                e.setFragmentTextures([level > 0 ? fat : own, own, near], range: 0 ..< 3)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            f.px = Float(sw) / Float(window.width)
            Self.pass(queue, [shade], clear: MTLClearColor()) { e in
                guard level > 0 else { return }
                e.setRenderPipelineState(engine.cast)
                e.setFragmentBytes(&f, length: MemoryLayout<GlassCardFrame>.stride, index: 0)
                e.setFragmentBuffer(rows, offset: 0, index: 1)
                e.setFragmentBuffer(runs, offset: 0, index: 2)
                e.setFragmentTextures([picture, owner], range: 0 ..< 2)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            if shade.mipmapLevelCount > 1, let blit = queue.makeBlitCommandEncoder() {
                blit.generateMipmaps(for: shade)
                blit.endEncoding()
            }
            levels.append(Level(index: level, slope: slope, owner: owner, cut: cut, shade: shade))
        }
        queue.commit()
    }

    /// Lights the card for one tilt and puts it on `target`.
    func draw(tilt: SIMD2<Float>, headroom: Float, on target: MTLRenderPassDescriptor, present drawable: MTLDrawable) {
        guard let queue = engine.queue.makeCommandBuffer() else { return }
        var f = frame, last = lit[0]
        f.lean(tilt)
        f.headroom = max(1, headroom)
        for (i, level) in levels.enumerated() {
            let to = lit[i & 1]
            f.level = Int32(level.index)
            f.depth = Self.stand[level.index]
            Self.pass(queue, [to]) { e in
                e.setRenderPipelineState(engine.light)
                e.setFragmentBytes(&f, length: MemoryLayout<GlassCardFrame>.stride, index: 0)
                e.setFragmentBuffer(rows, offset: 0, index: 1)
                e.setFragmentBuffer(runs, offset: 0, index: 2)
                e.setFragmentTextures([picture, lit[1 - (i & 1)], level.shade, rain, level.slope, level.owner, level.cut, plain], range: 0 ..< 8)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            last = to
        }
        if let e = queue.makeRenderCommandEncoder(descriptor: target) {
            e.setRenderPipelineState(engine.show)
            e.setFragmentBytes(&f, length: MemoryLayout<GlassCardFrame>.stride, index: 0)
            e.setFragmentTextures([last, levels.last?.shade], range: 0 ..< 2)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
        queue.present(drawable)
        queue.commit()
    }

    // MARK: Making the maps

    private static func pass(_ queue: MTLCommandBuffer, _ targets: [MTLTexture], depth: MTLTexture? = nil, clear: MTLClearColor? = nil, keep: Bool = false, _ body: (MTLRenderCommandEncoder) -> Void) {
        let d = MTLRenderPassDescriptor()
        for (i, t) in targets.enumerated() {
            d.colorAttachments[i].texture = t
            d.colorAttachments[i].loadAction = keep ? .load : clear == nil ? .dontCare : .clear
            d.colorAttachments[i].storeAction = .store
            if let clear { d.colorAttachments[i].clearColor = clear }
        }
        if let depth {
            d.depthAttachment.texture = depth
            d.depthAttachment.loadAction = .clear
            d.depthAttachment.storeAction = .dontCare
            d.depthAttachment.clearDepth = 1
        }
        guard let e = queue.makeRenderCommandEncoder(descriptor: d) else { return }
        body(e)
        e.endEncoding()
    }

    /// Which part owns each pixel of one level, by the pixel's centre: along every row the outlines are crossed from left to right,
    /// and the part is where more of them ran down than up, or more up than down, so two strokes of one part may overlap. Later
    /// parts lie on top.
    private static func owners(_ parts: [Outline], _ lines: [SIMD4<Float>], from: SIMD2<Float>, px: Float, _ w: Int, _ h: Int) -> [UInt8] {
        var map = [UInt8](repeating: 0, count: w * h), crossings: [Int] = []
        map.withUnsafeMutableBufferPointer { map in
            guard let start = map.baseAddress else { return }
            for part in parts {
                crossings.removeAll(keepingCapacity: true)
                for line in lines[part.pieces] {
                    let x0 = (line.x - from.x) * px, y0 = (line.y - from.y) * px, x1 = (line.z - from.x) * px, y1 = (line.w - from.y) * px
                    let top = max(Int((min(y0, y1) - 0.5).rounded(.up)), 0), end = min(Int((max(y0, y1) - 0.5).rounded(.up)), h)
                    guard top < end else { continue }
                    let lean = (x1 - x0) / (y1 - y0), down = y1 > y0 ? 1 : 0
                    for row in top ..< end {
                        let x = x0 + (Float(row) + 0.5 - y0) * lean
                        crossings.append((row * (w + 1) + min(max(Int((x - 0.5).rounded(.up)), 0), w)) << 1 | down)
                    }
                }
                crossings.sort()
                var row = -1, from = 0, turns = 0
                for crossing in crossings {
                    let at = (crossing >> 1) % (w + 1), here = (crossing >> 1) / (w + 1)
                    if here != row { row = here; turns = 0 }
                    if turns != 0, at > from { (start + row * w + from).update(repeating: part.part, count: at - from) }
                    turns += crossing & 1 == 1 ? 1 : -1
                    from = at
                }
            }
        }
        return map
    }

    /// An outline as straight pieces, fine enough that a bevel along a curve shows no corners.
    private static func straighten(_ path: CGPath, turn: Double, _ add: (SIMD4<Float>) -> Void) {
        var p = CGPoint.zero, start = CGPoint.zero
        func line(_ q: CGPoint) {
            guard hypot(q.x - p.x, q.y - p.y) > 1e-5 else { return }
            add(SIMD4(Float(p.x), Float(p.y), Float(q.x), Float(q.y)))
            p = q
        }
        func curve(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) {
            let o = p
            let one: CGFloat = abs(o.x - 2 * a.x + b.x) + abs(o.y - 2 * a.y + b.y)
            let two: CGFloat = abs(a.x - 2 * b.x + c.x) + abs(a.y - 2 * b.y + c.y)
            let sag = max(one, two)
            var n = Int((sag * 0.75 / 0.004).squareRoot()) + 1
            if turn > 0 {
                let u = a == o ? b : a, v = b == c ? a : b
                let from: CGFloat = atan2(u.y - o.y, u.x - o.x), to: CGFloat = atan2(c.y - v.y, c.x - v.x)
                let bend = Double(to - from).remainder(dividingBy: 2 * Double.pi)
                n = max(n, Int(abs(bend) / turn) + 1)
            }
            n = min(n, 64)
            for i in 1 ... n {
                let t = CGFloat(i) / CGFloat(n), k = 1 - t
                let e0: CGFloat = k * k * k, e1: CGFloat = 3 * k * k * t, e2: CGFloat = 3 * k * t * t, e3: CGFloat = t * t * t
                let x: CGFloat = e0 * o.x + e1 * a.x + e2 * b.x + e3 * c.x
                let y: CGFloat = e0 * o.y + e1 * a.y + e2 * b.y + e3 * c.y
                line(CGPoint(x: x, y: y))
            }
        }
        path.applyWithBlock { e in
            let q = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: p = q[0]; start = p
            case .addLineToPoint: line(q[0])
            case .addQuadCurveToPoint:
                let c = q[0], z = q[1], o = p
                curve(CGPoint(x: o.x + (c.x - o.x) * 2 / 3, y: o.y + (c.y - o.y) * 2 / 3), CGPoint(x: z.x + (c.x - z.x) * 2 / 3, y: z.y + (c.y - z.y) * 2 / 3), z)
            case .addCurveToPoint: curve(q[0], q[1], q[2])
            case .closeSubpath: line(start)
            @unknown default: break
            }
        }
    }

    /// The smooth inks of the ground and the frame, a small picture that the chip reads in linear light.
    private static func picture(_ engine: GlassCardEngine, _ name: String) -> MTLTexture? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"), let image = UIImage(contentsOfFile: url.path)?.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let t = engine.texture(.rgba8Unorm_srgb, image.width, image.height, target: false) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = c.data else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: data, bytesPerRow: c.bytesPerRow)
        return t
    }

    private static func rain(_ engine: GlassCardEngine, _ values: [Float]) -> MTLTexture? {
        let n = values.count / 3
        guard n > 1, let t = engine.texture(.rgba16Float, n, 1, target: false) else { return nil }
        var halves: [Float16] = []
        for i in 0 ..< n {
            for c in 0 ..< 3 { halves.append(Float16(values[i * 3 + c])) }
            halves.append(1)
        }
        t.replace(region: MTLRegionMake2D(0, 0, n, 1), mipmapLevel: 0, withBytes: halves, bytesPerRow: n * 8)
        return t
    }
}

private extension Int {
    func clamped(to r: ClosedRange<Int>) -> Int { Swift.min(Swift.max(self, r.lowerBound), r.upperBound) }
}
