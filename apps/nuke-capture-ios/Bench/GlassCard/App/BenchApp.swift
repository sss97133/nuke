import SwiftUI

/// Pages of the glass card for scripted pictures: BENCH names the page, the other values set it up (pages.txt).
@main struct BenchApp: App {
    init() { setvbuf(stdout, nil, _IONBF, 0) }
    var body: some Scene { WindowGroup { BenchRoot().preferredColorScheme(Env.s("SCHEME", "dark") == "light" ? .light : .dark) } }
}

enum Env {
    static func s(_ k: String, _ d: String) -> String { ProcessInfo.processInfo.environment[k] ?? d }
    static func n(_ k: String) -> [CGFloat]? { ProcessInfo.processInfo.environment[k].map { $0.split(separator: ",").compactMap { Double($0).map { CGFloat($0) } } } }
}

struct BenchRoot: View {
    @State private var face: GlassCardFace?
    private let page = Env.s("BENCH", "card"), system = Env.s("SYS", "1") == "1"
    private var tilt: SIMD2<Float> { Env.n("TILT").map { SIMD2(Float($0[0]), Float($0[1])) } ?? GlassCardView.rest }
    private var window: CGRect? { Env.n("WIN").map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) } }

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            if let face {
                switch page {
                case "spin":
                    TimelineView(.animation) { t in
                        let s = t.date.timeIntervalSinceReferenceDate * 1.1
                        GlassCardView(face: face, window: window, tilt: SIMD2(Float(-1.6 + 11 * sin(s)), Float(3 + 9 * cos(s * 0.77))), systemGlass: system)
                    }
                    .padding(.horizontal, 16)
                case "pieces":
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                            ForEach(face.pieces) { p in
                                VStack(spacing: 6) {
                                    GlassCardView(face: face, pieces: [p.id], window: p.frame.insetBy(dx: -0.8, dy: -0.8), tilt: tilt, systemGlass: system)
                                    Text("\(p.zone)  \(p.name)").font(.caption)
                                }
                            }
                        }
                        .padding(16)
                    }
                    .defaultScrollAnchor(Env.s("AT", "top") == "bottom" ? .bottom : .top)
                default:
                    GlassCardView(face: face, window: window, tilt: tilt, systemGlass: system).padding(.horizontal, 16)
                }
            }
        }
        .task {
            let t = CACurrentMediaTime()
            face = await GlassCardFace.named(Env.s("FACE", "dark-metal"))
            print("BENCH face \(face?.regions.count ?? -1) parts, \(face?.letters.count ?? -1) letterings in \(CACurrentMediaTime() - t) s; engine \(GlassCardEngine.shared != nil)")
        }
    }
}
