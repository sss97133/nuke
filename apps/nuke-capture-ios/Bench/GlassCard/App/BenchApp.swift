import SwiftUI
import MetalKit

@main struct BenchApp: App {
    init() { setvbuf(stdout, nil, _IONBF, 0) }
    var body: some Scene { WindowGroup { BenchRoot() } }
}

enum Env {
    static func s(_ k: String, _ d: String) -> String { ProcessInfo.processInfo.environment[k] ?? d }
    static let shapes: [String: String] = {
        guard let u = Bundle.main.url(forResource: "shapes", withExtension: "json"), let d = try? Data(contentsOf: u) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: d)) ?? [:]
    }()
}

/// A path in card millimetres, drawn in a rect that stands for `box` of the card.
struct MMShape: Shape {
    let path: Path
    let box: CGRect
    init(_ key: String) { path = SVGPathData.path(Env.shapes[key] ?? ""); box = path.boundingRect }
    init(circle x: CGFloat, _ y: CGFloat, _ r: CGFloat) { path = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)); box = path.boundingRect }
    func path(in rect: CGRect) -> Path {
        let u = rect.width / box.width
        return path.applying(CGAffineTransform(translationX: -box.minX, y: -box.minY).concatenating(CGAffineTransform(scaleX: u, y: u)).concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

struct Piece: View {
    let shape: MMShape
    let u: CGFloat
    let glass: Glass
    var body: some View {
        Color.clear.frame(width: shape.box.width * u, height: shape.box.height * u)
            .glassEffect(glass, in: shape)
            .position(x: shape.box.midX * u, y: shape.box.midY * u)
    }
}

let plateKeys = ["tray", "blade", "tab", "rails", "box"]
let marks: [(CGFloat, CGFloat, CGFloat)] = [(57.58, 5.25, 2.25), (6.18, 52.75, 1.6), (9.8, 52.75, 1.6), (6.18, 65.95, 1.6), (9.8, 65.95, 1.6), (13.42, 65.95, 1.6)]

struct PlateCard: View {
    let u: CGFloat
    let kind: String
    var glass: Glass {
        switch kind {
        case "regular": return .regular
        case "clearTint": return .clear.tint(Color(red: 0.93, green: 0.55, blue: 0.42).opacity(0.45))
        case "regularTint": return .regular.tint(Color(red: 0.93, green: 0.55, blue: 0.42).opacity(0.6))
        default: return .clear
        }
    }
    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(uiImage: UIImage(contentsOfFile: Bundle.main.path(forResource: "body", ofType: "jpg")!)!).resizable().frame(width: 63 * u, height: 88 * u)
                .clipShape(.rect(cornerRadius: 3 * u, style: .continuous))
            GlassEffectContainer(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    ForEach(plateKeys, id: \.self) { Piece(shape: MMShape($0), u: u, glass: glass) }
                    ForEach(marks.indices, id: \.self) { i in Piece(shape: MMShape(circle: marks[i].0, marks[i].1, marks[i].2), u: u, glass: glass) }
                }
            }
            .frame(width: 63 * u, height: 88 * u)
            Text("Name").font(.system(size: 3.9 * u, weight: .bold)).foregroundStyle(Color(red: 0.557, green: 0.165, blue: 0.549)).position(x: 17 * u, y: 5.2 * u)
            Text("Move name").font(.system(size: 3.2 * u, weight: .bold)).foregroundStyle(.white).position(x: 27 * u, y: 52.8 * u)
        }
        .frame(width: 63 * u, height: 88 * u)
    }
}

/// A Metal layer drawn by our own shader, with Apple's glass standing on it.
struct MetalBody: UIViewRepresentable {
    func makeCoordinator() -> Draw { Draw() }
    func makeUIView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        context.coordinator.setUp(v); return v
    }
    func updateUIView(_ v: MTKView, context: Context) {}
    final class Draw: NSObject, MTKViewDelegate {
        var q: MTLCommandQueue?, p: MTLRenderPipelineState?, t0 = CACurrentMediaTime(), n = 0
        func setUp(_ v: MTKView) {
            guard let d = v.device else { print("BENCH no metal device"); return }
            print("BENCH device \(d.name) apple7 \(d.supportsFamily(.apple7)) apple4 \(d.supportsFamily(.apple4)) apple2 \(d.supportsFamily(.apple2)) common3 \(d.supportsFamily(.common3)) float32filter \(d.supports32BitFloatFiltering) maxbuf \(d.maxBufferLength)")
            q = d.makeCommandQueue(); v.delegate = self; v.colorPixelFormat = .rgba16Float; v.preferredFramesPerSecond = 60
            if let l = v.layer as? CAMetalLayer { l.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3); l.wantsExtendedDynamicRangeContent = true }
            guard let lib = d.makeDefaultLibrary() else { print("BENCH no library"); return }
            let r = MTLRenderPipelineDescriptor(); r.vertexFunction = lib.makeFunction(name: "benchVertex"); r.fragmentFunction = lib.makeFunction(name: "benchFragment"); r.colorAttachments[0].pixelFormat = .rgba16Float
            do { p = try d.makeRenderPipelineState(descriptor: r) } catch { print("BENCH pipeline \(error)") }
            for f in [MTLPixelFormat.r8Uint, .rg16Float, .rgba16Float, .rg16Unorm, .r32Float] {
                let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: 1083, height: 1513, mipmapped: false); t.usage = [.renderTarget, .shaderRead, .shaderWrite]
                print("BENCH texture \(f.rawValue) \(d.makeTexture(descriptor: t) != nil)")
            }
        }
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        func draw(in v: MTKView) {
            guard let q, let p, let rp = v.currentRenderPassDescriptor, let dr = v.currentDrawable, let b = q.makeCommandBuffer(), let e = b.makeRenderCommandEncoder(descriptor: rp) else { return }
            var t = SIMD4<Float>(Float(CACurrentMediaTime() - t0), Float(v.drawableSize.width), Float(v.drawableSize.height), 0)
            e.setRenderPipelineState(p); e.setFragmentBytes(&t, length: 16, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); b.present(dr); b.commit()
            n += 1; if n == 120 { print("BENCH 120 frames in \(CACurrentMediaTime() - t0) s; edr \(v.window?.screen.currentEDRHeadroom ?? 0) of \(v.window?.screen.potentialEDRHeadroom ?? 0)") }
        }
    }
}

struct BenchRoot: View {
    let page = Env.s("BENCH", "plates"), kind = Env.s("GLASS", "clear")
    var body: some View {
        ZStack {
            Color(white: 0.07).ignoresSafeArea()
            switch page {
            case "zoom":
                PlateCard(u: 17.2, kind: kind).frame(width: 393, height: 800, alignment: .topLeading).clipped()
            case "metal":
                ZStack {
                    MetalBody().frame(width: 361, height: 504)
                    VStack(spacing: 30) {
                        ForEach([Glass.clear, .regular, .clear.tint(.orange.opacity(0.4))].indices, id: \.self) { i in
                            Color.clear.frame(width: 260, height: 44).glassEffect([Glass.clear, .regular, .clear.tint(.orange.opacity(0.4))][i], in: Capsule())
                        }
                        // The same glass inside a layer effect: does it survive?
                        Color.clear.frame(width: 260, height: 44).glassEffect(.clear, in: Capsule())
                            .layerEffect(ShaderLibrary.benchLayer(), maxSampleOffset: .zero)
                        // Light laid on the glass from outside.
                        Color.clear.frame(width: 260, height: 44).glassEffect(.clear, in: Capsule())
                            .overlay { Capsule().fill(.white).colorEffect(ShaderLibrary.benchRidges()).blendMode(.plusLighter) }
                    }
                }
            default:
                PlateCard(u: 361.0 / 63, kind: kind)
            }
        }
        .statusBarHidden()
    }
}
