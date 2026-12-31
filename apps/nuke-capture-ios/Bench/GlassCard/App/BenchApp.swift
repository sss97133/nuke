import SwiftUI

/// Pages of the glass card for scripted pictures: BENCH names the page, the other values set it up (pages.txt).
@main struct BenchApp: App {
    init() {
        setvbuf(stdout, nil, _IONBF, 0)
        // If a page dies, its text says where: no crash report leaves the simulator.
        for died in [SIGSEGV, SIGBUS, SIGABRT, SIGTRAP, SIGILL] {
            signal(died) { s in
                print("BENCH died of signal \(s)")
                Thread.callStackSymbols.prefix(24).forEach { print("BENCH   \($0)") }
                _exit(s)
            }
        }
    }
    var body: some Scene { WindowGroup { BenchRoot().preferredColorScheme(Env.s("SCHEME", "dark") == "light" ? .light : .dark) } }
}

enum Env {
    static func s(_ k: String, _ d: String) -> String { ProcessInfo.processInfo.environment[k] ?? d }
    static func n(_ k: String) -> [CGFloat]? { ProcessInfo.processInfo.environment[k].map { $0.split(separator: ",").compactMap { Double($0).map { CGFloat($0) } } } }
}

struct BenchRoot: View {
    @State private var face: GlassCardFace?
    @State private var opened: [Int] = []
    @State private var sheet = true
    private let page = Env.s("BENCH", "card"), system = Env.s("SYS", "1") == "1"
    private var tilt: SIMD2<Float> { Env.n("TILT").map { SIMD2(Float($0[0]), Float($0[1])) } ?? GlassCardView.rest }
    /// PIECES=6-13,32 shows those pieces, the first being 0: a few pages then hold them all, each once and whole.
    private func chosen(_ all: [GlassCardFace.Piece]) -> [GlassCardFace.Piece] {
        let named = Env.s("PIECES", "").split(separator: ",").flatMap { part -> [Int] in
            let ends = part.split(separator: "-").compactMap { Int($0) }
            guard let from = ends.first, let to = ends.last, from <= to else { return [] }
            return Array(from ... to)
        }
        return named.isEmpty ? all : named.filter(all.indices.contains).map { all[$0] }
    }
    private var window: CGRect? { Env.n("WIN").map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) } }

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            if let face {
                switch page {
                case "spin":
                    TimelineView(.animation) { t in
                        let s = t.date.timeIntervalSinceReferenceDate * 1.1
                        GlassCardView(face: face, window: window, systemGlass: system)
                            .environment(\.glassCardTilt, SIMD2(Float(-1.6 + 11 * sin(s)), Float(3 + 9 * cos(s * 0.77))))
                    }
                    .padding(.horizontal, 16)
                case "pieces":
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                            ForEach(chosen(face.pieces)) { p in
                                VStack(spacing: 6) {
                                    GlassCardView(face: face, pieces: [p.id], window: face.window(of: p), systemGlass: system)
                                    Text("\(p.zone)  \(p.name)").font(.caption)
                                }
                            }
                        }
                        .padding(16)
                    }
                case "screen":
                    NavigationStack { GlassCardScreen() }
                case "back":    // opens the card and goes back, over and over: the page must be whole when it returns
                    NavigationStack(path: $opened) {
                        GlassCardScreen().navigationDestination(for: Int.self) { _ in GlassCardCloseUp(face: face, piece: nil) }
                    }
                    .task {
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .seconds(1.6))
                            opened = opened.isEmpty ? [1] : []
                        }
                    }
                case "sheet":    // the pages in a sheet, as the app stacks them under Account (Touch/)
                    Color.clear.sheet(isPresented: $sheet) { NavigationStack { GlassCardScreen() } }
                case "closeup":
                    NavigationStack { GlassCardCloseUp(face: face, piece: face.pieces.first { $0.id == Env.s("PIECE", "") }) }
                default:
                    GlassCardView(face: face, window: window, systemGlass: system).padding(.horizontal, 16)
                }
            }
        }
        .environment(\.glassCardTilt, tilt)
        .dynamicTypeSize(Env.s("TYPE", "") == "largest" ? .accessibility5 : .large)
        .task {
            let t = CACurrentMediaTime()
            face = Env.s("ROWS", "").isEmpty ? await GlassCardFace.named(Env.s("FACE", "dark-metal")) : await Car.face()
            print("BENCH face \(face?.regions.count ?? -1) parts, \(face?.letters.count ?? -1) letterings in \(CACurrentMediaTime() - t) s; engine \(GlassCardEngine.shared != nil)")
            guard page == "card", let face else { return }
            let whole = CGRect(origin: .zero, size: face.size)
            await Task.detached {
                for i in 0 ..< 3 {
                    let a = CACurrentMediaTime(), made = GlassCardScene(face: face, window: whole, scale: 17.19), b = CACurrentMediaTime()
                    let after = GlassCardEngine.shared?.queue.makeCommandBuffer(); after?.commit(); await after?.completed()
                    print("BENCH worked out \(i): \((made?.weight ?? 0) >> 20) MB, \(Int((b - a) * 1000)) ms on the processor, \(Int((CACurrentMediaTime() - a) * 1000)) ms in all")
                }
            }.value
        }
    }
}
