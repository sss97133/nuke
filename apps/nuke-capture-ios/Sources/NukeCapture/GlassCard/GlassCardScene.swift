// GlassCardScene.swift — a card face worked out at one size and lit for one tilt.
//
// Nothing here is a picture of the card. The graphics chip finds which part owns each pixel and how far it is from that part's
// outline, turns that into slopes once, and every new tilt only lights those slopes. GlassCard.metal holds the maths.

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
    let fan, own, rim, edge, bake, cast, light, show: MTLRenderPipelineState
    /// flip: turn the stencil over. take: draw where it is set and clear it. plain: draw everywhere. nearest: the closest outline wins.
    let flip, take, plain, nearest: MTLDepthStencilState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { return nil }
        func program(_ vertex: String, _ fragment: String, _ formats: [MTLPixelFormat], depth: Bool = false, writes: Bool = true) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            for (i, f) in formats.enumerated() {
                d.colorAttachments[i].pixelFormat = f
                if !writes { d.colorAttachments[i].writeMask = [] }
            }
            if depth {
                d.depthAttachmentPixelFormat = .depth32Float_stencil8
                d.stencilAttachmentPixelFormat = .depth32Float_stencil8
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        do {
            fan = try program("glassCardFan", "glassCardOwner", [.r8Unorm], depth: true, writes: false)
            own = try program("glassCardBox", "glassCardOwner", [.r8Unorm], depth: true)
            rim = try program("glassCardEdgeVertex", "glassCardRim", [.r8Unorm], depth: true)
            edge = try program("glassCardEdgeVertex", "glassCardEdge", [.rgba16Float], depth: true)
            bake = try program("glassCardQuad", "glassCardBake", [.rg16Float, .rgba8Unorm])
            cast = try program("glassCardQuad", "glassCardCast", [.rgba16Float])
            light = try program("glassCardQuad", "glassCardLight", [.rgba16Float])
            show = try program("glassCardQuad", "glassCardShow", [.rgba16Float])
        } catch {
            print("GlassCard: \(error)")
            return nil
        }
        func stencil(_ compare: MTLCompareFunction, _ then: MTLStencilOperation) -> MTLDepthStencilState? {
            let face = MTLStencilDescriptor(), d = MTLDepthStencilDescriptor()
            face.stencilCompareFunction = compare
            face.depthStencilPassOperation = then
            face.readMask = 1
            face.writeMask = 1
            d.frontFaceStencil = face
            d.backFaceStencil = face
            return device.makeDepthStencilState(descriptor: d)
        }
        let z = MTLDepthStencilDescriptor()
        z.depthCompareFunction = .less
        z.isDepthWriteEnabled = true
        guard let flip = stencil(.always, .invert), let take = stencil(.notEqual, .zero), let plain = stencil(.always, .keep),
              let nearest = device.makeDepthStencilState(descriptor: z) else { return nil }
        self.device = device
        self.queue = queue
        self.flip = flip
        self.take = take
        self.plain = plain
        self.nearest = nearest
    }

    func texture(_ format: MTLPixelFormat, _ w: Int, _ h: Int, levels: Int = 1, target: Bool = true) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
        d.mipmapLevelCount = levels
        d.usage = target ? [.renderTarget, .shaderRead] : .shaderRead
        d.storageMode = target ? .private : .shared
        return device.makeTexture(descriptor: d)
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

/// One part's place in the list of straight outline pieces: the same layout as GlassCardPart in GlassCard.metal.
private struct GlassCardPart {
    var box: SIMD4<Float>
    var anchor: SIMD2<Float>
    var id: Float, reach: Float
    var first: UInt32
}

/// A window of a card face at one size, ready to be lit.
final class GlassCardScene: @unchecked Sendable {
    private struct Level { let index: Int; let slope, owner, shade: MTLTexture }

    let width: Int, height: Int
    private let engine: GlassCardEngine
    private var frame = GlassCardFrame()
    private let rows, runs: MTLBuffer
    private let picture, rain: MTLTexture
    private var levels: [Level] = []
    private let lit: [MTLTexture]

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
        frame.win = SIMD4(Float(window.minX), Float(window.minY), Float(window.width), Float(window.height))
        frame.px = Float(w) / Float(window.width)
        frame.lod = log2(63 / Float(window.width))
        frame.cut = sheetOnly ? 0 : 1

        // The tables: seven rows and sixty-four colours a part. Part 0 is nothing.
        let table = [SIMD4<Float>](repeating: .zero, count: 7) + parts.flatMap(\.rows)
        let colours = [SIMD4<Float>](repeating: .zero, count: 64) + parts.flatMap(\.run)
        let stride = MemoryLayout<SIMD4<Float>>.stride
        guard parts.count < 256, let rows = engine.device.makeBuffer(bytes: table, length: table.count * stride),
              let runs = engine.device.makeBuffer(bytes: colours, length: colours.count * stride),
              let picture = Self.picture(engine, "glass-card-\(face.key)-ground"), let rain = Self.rain(engine, face.rain),
              let a = engine.texture(.rgba16Float, w, h), let b = engine.texture(.rgba16Float, w, h),
              let near = engine.texture(.rgba16Float, w, h), let depth = engine.texture(.depth32Float_stencil8, w, h) else { return nil }
        self.rows = rows
        self.runs = runs
        self.picture = picture
        self.rain = rain
        lit = [a, b]

        // The outlines as straight pieces, all parts in one list.
        var lines: [SIMD4<Float>] = [], outlines: [(level: Int, part: GlassCardPart, count: Int)] = []
        for (i, r) in parts.enumerated() where r.level > 0 {
            let path = r.outline.cgPath, box = path.boundingBox, first = lines.count
            Self.straighten(path, turn: r.form == .pillow ? 0.026 : 0) { lines.append($0) }
            guard lines.count > first, box.intersects(window) else { continue }
            let part = GlassCardPart(box: SIMD4(Float(box.minX), Float(box.minY), Float(box.maxX), Float(box.maxY)), anchor: SIMD2(Float(box.midX), Float(box.midY)),
                                     id: Float(i + 1), reach: r.rows[5].w, first: UInt32(first))
            outlines.append((r.level, part, lines.count - first))
        }
        guard let outline = engine.device.makeBuffer(bytes: lines.isEmpty ? [.zero] : lines, length: max(lines.count, 1) * stride),
              let fat = engine.texture(.r8Unorm, w, h), let own = engine.texture(.r8Unorm, w, h) else { return nil }

        for level in 0 ..< 4 where level == 0 || outlines.contains(where: { $0.level == level }) {
            let mine = outlines.filter { $0.level == level }
            guard let slope = engine.texture(.rg16Float, w, h), let owner = engine.texture(.rgba8Unorm, w, h) else { return nil }
            let sw = 256, sh = max(1, Int((256 * window.height / window.width).rounded()))
            guard let shade = engine.texture(.rgba16Float, sw, sh, levels: 7.clamped(to: 1 ... Int(log2(Double(max(sw, sh)))) + 1)) else { return nil }
            var f = frame
            f.level = Int32(level)
            func each(_ e: MTLRenderCommandEncoder, _ draw: (GlassCardPart, Int) -> Void) {
                e.setVertexBytes(&f, length: MemoryLayout<GlassCardFrame>.stride, index: 0)
                e.setVertexBuffer(outline, offset: 0, index: 1)
                for (_, part, count) in mine { draw(part, count) }
            }
            func set(_ e: MTLRenderCommandEncoder, _ part: GlassCardPart) {
                var p = part
                e.setVertexBytes(&p, length: MemoryLayout<GlassCardPart>.stride, index: 2)
                e.setFragmentBytes(&p, length: MemoryLayout<GlassCardPart>.stride, index: 2)
            }
            if level > 0 {
                for map in [own, fat] {
                    Self.pass(queue, [map], depth: depth, clear: MTLClearColorMake(0, 0, 0, 0)) { e in
                        each(e) { part, count in
                            set(e, part)
                            e.setRenderPipelineState(engine.fan)
                            e.setDepthStencilState(engine.flip)
                            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3, instanceCount: count)
                            e.setRenderPipelineState(engine.own)
                            e.setDepthStencilState(engine.take)
                            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                            guard map === fat else { return }
                            var rim = part
                            rim.reach = 0.5 / f.px
                            set(e, rim)
                            e.setRenderPipelineState(engine.rim)
                            e.setDepthStencilState(engine.plain)
                            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
                        }
                    }
                }
                Self.pass(queue, [near], depth: depth, clear: MTLClearColorMake(9, 0, 0, 0)) { e in
                    e.setRenderPipelineState(engine.edge)
                    e.setDepthStencilState(engine.nearest)
                    e.setFragmentTexture(fat, index: 0)
                    each(e) { part, count in
                        set(e, part)
                        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
                    }
                }
            }
            Self.pass(queue, [slope, owner]) { e in
                e.setRenderPipelineState(engine.bake)
                e.setFragmentBytes(&f, length: MemoryLayout<GlassCardFrame>.stride, index: 0)
                e.setFragmentBuffer(rows, offset: 0, index: 1)
                e.setFragmentTextures([fat, own, near], range: 0 ..< 3)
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
            levels.append(Level(index: level, slope: slope, owner: owner, shade: shade))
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
                e.setFragmentTextures([picture, lit[1 - (i & 1)], level.shade, rain, level.slope, level.owner], range: 0 ..< 6)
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

    private static func pass(_ queue: MTLCommandBuffer, _ targets: [MTLTexture], depth: MTLTexture? = nil, clear: MTLClearColor? = nil, _ body: (MTLRenderCommandEncoder) -> Void) {
        let d = MTLRenderPassDescriptor()
        for (i, t) in targets.enumerated() {
            d.colorAttachments[i].texture = t
            d.colorAttachments[i].loadAction = clear == nil ? .dontCare : .clear
            d.colorAttachments[i].storeAction = .store
            if let clear { d.colorAttachments[i].clearColor = clear }
        }
        if let depth {
            d.depthAttachment.texture = depth
            d.depthAttachment.loadAction = .clear
            d.depthAttachment.storeAction = .dontCare
            d.depthAttachment.clearDepth = 1
            d.stencilAttachment.texture = depth
            d.stencilAttachment.loadAction = .clear
            d.stencilAttachment.storeAction = .dontCare
            d.stencilAttachment.clearStencil = 0
        }
        guard let e = queue.makeRenderCommandEncoder(descriptor: d) else { return }
        body(e)
        e.endEncoding()
    }

    /// An outline as straight pieces, fine enough that a bevel along a curve shows no corners.
    private static func straighten(_ path: CGPath, turn: Double, _ add: (SIMD4<Float>) -> Void) {
        var p = CGPoint.zero, start = CGPoint.zero
        func line(_ q: CGPoint) {
            if hypot(q.x - p.x, q.y - p.y) > 1e-5 { add(SIMD4(Float(p.x), Float(p.y), Float(q.x), Float(q.y))) }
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
