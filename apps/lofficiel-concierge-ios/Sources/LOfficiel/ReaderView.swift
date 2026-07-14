// ReaderView.swift — the native reading room.
//
// Reading is primary; data and commerce reveal on intent. Two haptic
// affordances, non-conflicting:
//   • swipe DOWN → leave (interactive, rubber-banding, Instagram-story feel)
//   • swipe UP  → the data drawer (Apple-Maps multi-detent: handle → peek →
//                 expanded), and a firm TAP on a subject lassos it with Apple
//                 Vision (the iOS-Photos subject-lift) and reveals its data,
//                 orderable straight through the concierge.
//
// Spread is the natural mode: landscape reads as a two-page spread, portrait as
// a single page. Editorial light base, Didot + Avenir on Liquid Glass.
//
// Reader state lives in ReaderModel (an ObservableObject) so the presented data
// drawer reads it LIVE — a sheet's content closure otherwise captures a stale
// snapshot and never refreshes when the page's entities finish loading.

import SwiftUI

@MainActor
final class ReaderModel: ObservableObject {
    let issue: MagazineService.Issue
    @Published var page: Int
    @Published var entities: [Int: MagazineService.PageEntities] = [:]
    @Published var stories: [MagazineService.Story] = []
    @Published var lifted: SubjectLiftEngine.Subject?
    @Published var selectedCredit: MagazineService.GarmentCredit?
    @Published var detent: PresentationDetent
    /// The reader turns two-page spreads in landscape; the drawer treats that
    /// spread as one citation unit (both pages' entities merge). ReaderView sets
    /// this from the geometry.
    @Published var landscape: Bool = false

    init(issue: MagazineService.Issue, initialPage: Int, initialDetent: PresentationDetent = ReaderView.handleDetent) {
        self.issue = issue
        self.page = initialPage
        self.detent = initialDetent
    }

    var current: MagazineService.PageEntities { entities[page] ?? .init() }

    /// The pages the reader is actually showing right now: a spread in landscape,
    /// a single page in portrait. `page` is the leading page of the spread.
    var spreadPages: [Int] {
        guard landscape, page + 1 <= issue.pageCount, page >= 1 else { return [page] }
        return [page, page + 1]
    }

    /// Every entity across the current spread — the drawer's citation unit.
    var spreadEntities: MagazineService.PageEntities {
        spreadPages.reduce(into: MagazineService.PageEntities()) { acc, n in
            guard let e = entities[n] else { return }
            acc.people.append(contentsOf: e.people)
            acc.brands.append(contentsOf: e.brands)
            acc.credits.append(contentsOf: e.credits)
        }
    }

    /// The story this spread belongs to. Editorial matter wins over ad/structural
    /// scaffolding when a boundary page overlaps both.
    var currentStory: MagazineService.Story? {
        let hits = stories.filter { s in spreadPages.contains { s.contains($0) } }
        return hits.first(where: \.isEditorial) ?? hits.first
    }

    func load() async {
        async let e = MagazineService.entities(pubId: issue.id)
        async let s = MagazineService.stories(canon: issue.storyCanon)
        if let entities = try? await e { self.entities = entities }
        if let stories = try? await s { self.stories = stories }
    }

    /// Flip the book to a page from a spine chip — the reader turns in place,
    /// the drawer never dismisses.
    func flip(to target: Int) {
        let clamped = min(max(target, 1), issue.pageCount)
        // In landscape the pager tags spreads by their leading (even) page.
        let dest = landscape && clamped % 2 == 1 && clamped > 1 ? clamped - 1 : clamped
        guard dest != page else { return }
        clearLift()
        withAnimation(.easeInOut(duration: 0.28)) { page = dest }
    }

    func clearLift() {
        if lifted != nil { lifted = nil }
        selectedCredit = nil
    }
}

struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: ReaderModel
    @StateObject private var lift = SubjectLiftEngine()
    @State private var dragY: CGFloat = 0

    init(issue: MagazineService.Issue, initialPage: Int = 1, initialDetent: PresentationDetent = ReaderView.handleDetent) {
        _model = StateObject(wrappedValue: ReaderModel(issue: issue, initialPage: initialPage, initialDetent: initialDetent))
    }

    static let handleDetent = PresentationDetent.height(88)
    static let peekDetent = PresentationDetent.fraction(0.42)

    private let pageAspect: CGFloat = 0.707
    private var issue: MagazineService.Issue { model.issue }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                Color.lofficielPaper.ignoresSafeArea()

                reader(in: geo.size, landscape: landscape)
                    .scaleEffect(1 - min(dragY, 320) / 1600, anchor: .center)
                    .offset(y: max(0, dragY))
                    .opacity(Double(1 - min(dragY, 320) / 560))
                    .simultaneousGesture(dismissDrag)

                topChrome
            }
            .onAppear { model.landscape = landscape }
            .onChange(of: landscape) { _, now in model.landscape = now }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .task { await model.load() }
        .sheet(isPresented: .constant(true)) {
            PageDrawer(model: model, onExpand: { model.detent = .large })
                .presentationDetents([Self.handleDetent, Self.peekDetent, .large], selection: $model.detent)
                .presentationBackgroundInteraction(.enabled(upThrough: Self.peekDetent))
                .presentationBackground(.ultraThinMaterial)
                .presentationCornerRadius(26)
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled(true)
        }
    }

    // ─── The pages ───────────────────────────────────────────────────────────

    @ViewBuilder
    private func reader(in size: CGSize, landscape: Bool) -> some View {
        if landscape {
            TabView(selection: $model.page) {
                ForEach(spreads, id: \.self) { pair in
                    HStack(spacing: 0) {
                        ForEach(pair, id: \.self) { n in pageImage(n, width: 1200) }
                    }
                    .tag(pair.first ?? 1)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .onChange(of: model.page) { _, _ in Haptics.touch(); model.clearLift() }
        } else {
            TabView(selection: $model.page) {
                ForEach(1...max(issue.pageCount, 1), id: \.self) { n in
                    interactivePage(n).tag(n)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .onChange(of: model.page) { _, _ in Haptics.touch(); model.clearLift() }
        }
    }

    /// A portrait page you can lasso: the image + Vision subject overlay + the
    /// firm-tap that lifts the subject under the finger.
    @ViewBuilder
    private func interactivePage(_ n: Int) -> some View {
        GeometryReader { geo in
            let rect = fittedRect(in: geo.size)
            ZStack {
                pageImage(n, width: 1400)
                if n == model.page {
                    SubjectLiftOverlay(analysis: lift.analysis(for: n), lifted: model.lifted, pageRect: rect)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { v in
                    guard rect.contains(v.location) else { return }
                    let p = CGPoint(x: (v.location.x - rect.minX) / rect.width,
                                    y: (v.location.y - rect.minY) / rect.height)
                    handleLassoTap(page: n, at: p)
                }
            )
            .task(id: n) { await primeLift(page: n) }
        }
    }

    @ViewBuilder
    private func pageImage(_ n: Int, width: Int) -> some View {
        CachedAsyncImage(url: MagazineService.pageRenderURL(slug: issue.slug, page: n, width: width)) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            ProgressView().tint(Color.lofficielInk)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // ─── Chrome: a grabber that also leaves, the page number in Didot ────────

    private var topChrome: some View {
        VStack {
            HStack(alignment: .top) {
                Button { Haptics.touch(); dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.lofficielInk)
                        .frame(width: 38, height: 38)
                        .glassEffect(.regular, in: .circle)
                }
                Spacer()
                VStack(spacing: 0) {
                    Text("\(model.page)").font(.didot(20)).foregroundStyle(Color.lofficielInk)
                    Text("of \(issue.pageCount)").font(.avenir(9, .medium)).foregroundStyle(.secondary)
                }
                .frame(minWidth: 54)
                .padding(.vertical, 6)
                .padding(.horizontal, 12)
                .glassEffect(.regular, in: .capsule)
                Spacer()
                Color.clear.frame(width: 38, height: 38)   // balance the leading button
            }
            .padding(.horizontal)
            .padding(.top, 6)
            .opacity(Double(1 - min(dragY, 200) / 260))
            Spacer()
        }
    }

    // ─── Gestures / lift plumbing ────────────────────────────────────────────

    /// Down = leave. Vertical-biased so horizontal page turns pass to the pager
    /// and up-swipes belong to the data drawer.
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                guard v.translation.height > 0,
                      abs(v.translation.height) > abs(v.translation.width) else { return }
                dragY = v.translation.height
            }
            .onEnded { v in
                if dragY > 130 || v.predictedEndTranslation.height > 320 {
                    Haptics.touch(); dismiss()
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { dragY = 0 }
                }
            }
    }

    private func handleLassoTap(page n: Int, at p: CGPoint) {
        if let s = lift.subject(for: n, at: p) {
            Haptics.press()                     // the crisp lock
            withAnimation(.easeOut(duration: 0.18)) { model.lifted = s }
            model.selectedCredit = model.current.credits.first
            model.detent = Self.peekDetent
        } else if model.lifted != nil {
            withAnimation(.easeOut(duration: 0.15)) { model.clearLift() }
        }
    }

    private func primeLift(page n: Int) async {
        guard let url = MagazineService.pageRenderURL(slug: issue.slug, page: n, width: 1400),
              let img = await RemoteImageCache.shared.image(url) else { return }
        lift.analyze(page: n, image: img)
    }

    // ─── Layout helpers ──────────────────────────────────────────────────────

    /// Two-page spreads: the cover stands alone, then even/odd pairs.
    private var spreads: [[Int]] {
        var out: [[Int]] = [[1]]
        var n = 2
        while n <= issue.pageCount {
            if n + 1 <= issue.pageCount { out.append([n, n + 1]); n += 2 }
            else { out.append([n]); n += 1 }
        }
        return out
    }

    private func fittedRect(in size: CGSize) -> CGRect {
        let target = size.width / size.height
        var w = size.width, h = size.height
        if pageAspect > target { h = w / pageAspect } else { w = h * pageAspect }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }
}
