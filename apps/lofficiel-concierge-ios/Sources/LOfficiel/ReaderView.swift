// ReaderView.swift — the reading room. The spread is the atom.
//
// The reader renders the BOUND SPREAD, always (cover alone, then facing pairs).
// Opening it detonates it into everything the system knows — the AnalystDock
// reshapes to what the spread IS and recalcs on every turn. The dock lives
// where the layout affords it: a fixed side-rail in the landscape margin (the
// instrument in the wings), a glass bottom sheet on a portrait phone.
//
// Reading is primary; you PINCH a spread to zoom into a page. A firm tap at rest
// lassos the subject under the finger (Apple Vision) and reveals its data,
// orderable straight through the concierge. Swipe DOWN to leave.
//
// Reader state lives in ReaderModel (ObservableObject) so the dock reads it LIVE
// — a sheet's content closure otherwise captures a stale snapshot.

import SwiftUI

@MainActor
final class ReaderModel: ObservableObject {
    let issue: MagazineService.Issue
    /// The LEADING page of the current spread (1 for the cover, then evens).
    @Published var page: Int
    @Published var entities: [Int: MagazineService.PageEntities] = [:]
    @Published var stories: [MagazineService.Story] = []
    @Published var totals = MagazineService.IssueTotals()
    @Published var lifted: SubjectLiftEngine.Subject?
    @Published var liftedPage: Int?
    @Published var detent: PresentationDetent
    /// True while the current spread is magnified — chrome hides, the pager
    /// yields horizontal drags to the pan.
    @Published var zoomed = false

    init(issue: MagazineService.Issue, initialPage: Int, initialDetent: PresentationDetent = ReaderView.peekDetent) {
        self.issue = issue
        self.page = MagazineService.spreadOf(initialPage).first ?? 1
        self.detent = initialDetent
    }

    /// The pages the reader is showing: a facing pair, or a lone cover/last page.
    var spreadPages: [Int] {
        if page <= 1 { return [1] }
        return page + 1 <= issue.pageCount ? [page, page + 1] : [page]
    }

    /// Every entity across the current spread — the dock's citation unit.
    var spreadEntities: MagazineService.PageEntities {
        spreadPages.reduce(into: MagazineService.PageEntities()) { acc, n in
            guard let e = entities[n] else { return }
            acc.people.append(contentsOf: e.people)
            acc.brands.append(contentsOf: e.brands)
            acc.credits.append(contentsOf: e.credits)
        }
    }

    /// Any spine section the spread sits in (ad / masthead / toc included) — the
    /// dock uses this to self-describe structural pages.
    var currentSection: MagazineService.Story? {
        stories.first { s in spreadPages.contains { s.contains($0) } }
    }
    /// The editorial story the spread belongs to (ad/structural excluded).
    var currentStory: MagazineService.Story? {
        stories.first { s in s.isEditorial && spreadPages.contains { s.contains($0) } }
    }

    func load() async {
        async let e = MagazineService.entities(pubId: issue.id)
        async let s = MagazineService.stories(canon: issue.storyCanon)
        if let entities = try? await e { self.entities = entities; self.totals = MagazineService.totals(entities) }
        if let stories = try? await s { self.stories = stories }
    }

    /// Flip the book to a page — snaps to that page's spread; the dock stays.
    func flip(to target: Int) {
        let lead = MagazineService.spreadOf(min(max(target, 1), issue.pageCount)).first ?? 1
        guard lead != page else { return }
        clearLift()
        withAnimation(.easeInOut(duration: 0.28)) { page = lead }
    }

    func clearLift() { lifted = nil; liftedPage = nil }
}

struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    @StateObject private var model: ReaderModel
    @StateObject private var lift = SubjectLiftEngine()
    @AppStorage("readerRoom") private var roomRaw = ReaderRoom.system.rawValue
    @State private var dragY: CGFloat = 0
    /// The portrait bottom sheet is driven by an EXPLICIT flag (not by swapping
    /// view subtrees) so it reliably tears down when the device rotates into the
    /// landscape rail — swapping the subtree left the sheet stranded over the rail.
    @State private var portraitDock = true

    init(issue: MagazineService.Issue, initialPage: Int = 1, initialDetent: PresentationDetent = ReaderView.peekDetent) {
        _model = StateObject(wrappedValue: ReaderModel(issue: issue, initialPage: initialPage, initialDetent: initialDetent))
    }

    static let handleDetent = PresentationDetent.height(92)
    static let peekDetent = PresentationDetent.fraction(0.44)

    private var issue: MagazineService.Issue { model.issue }
    private var room: ReaderRoom { ReaderRoom(rawValue: roomRaw) ?? .system }
    /// The spreads of the issue, as leading pages — the pager's spine.
    private var leadingPages: [Int] { MagazineService.spreads(pageCount: issue.pageCount).map { $0.first ?? 1 } }
    private var isLandscape: Bool { vSize == .compact }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let railW = landscape ? min(360, geo.size.width * 0.36) : 0
            ZStack {
                Color.roomBackground.ignoresSafeArea()
                HStack(spacing: 0) {
                    stagePresentation
                    if landscape {
                        AnalystDock(model: model, rail: true)
                            .frame(width: railW)
                            .background(.ultraThinMaterial)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(Color.roomHairline).frame(width: 1).ignoresSafeArea()
                            }
                            .ignoresSafeArea(edges: .bottom)
                    }
                }
                topChrome(railInset: railW)
            }
            .onAppear { portraitDock = !landscape }
            .onChange(of: landscape) { _, now in portraitDock = !now }
            // The portrait dock — a glass bottom sheet with Apple-Maps detents.
            .sheet(isPresented: $portraitDock) {
                AnalystDock(model: model)
                    .presentationDetents([Self.handleDetent, Self.peekDetent, .large], selection: $model.detent)
                    .presentationBackgroundInteraction(.enabled(upThrough: Self.peekDetent))
                    .presentationBackground(.ultraThinMaterial)
                    .presentationCornerRadius(28)
                    .presentationDragIndicator(.visible)
                    .interactiveDismissDisabled(true)
                    .preferredColorScheme(room.scheme)
            }
        }
        .preferredColorScheme(room.scheme)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .task { await model.load() }
    }

    /// The stage with the leave-drag transform applied once.
    private var stagePresentation: some View {
        stage
            .scaleEffect(1 - min(dragY, 320) / 1600, anchor: .center)
            .offset(y: max(0, dragY))
            .opacity(Double(1 - min(dragY, 320) / 560))
            .simultaneousGesture(model.zoomed ? nil : dismissDrag)
    }

    // ─── The stage: a paged run of zoomable spreads ──────────────────────────

    private var stage: some View {
        TabView(selection: $model.page) {
            ForEach(leadingPages, id: \.self) { lead in
                ZoomableSpread(
                    issue: issue,
                    pages: pagesOf(lead),
                    lift: lift,
                    lifted: $model.lifted,
                    liftedPage: $model.liftedPage,
                    zoomed: $model.zoomed,
                    onLift: { page, subject in handleLift(page: page, subject: subject) })
                .tag(lead)
                .padding(.vertical, 8)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .onChange(of: model.page) { _, _ in Haptics.touch(); model.clearLift() }
    }

    private func pagesOf(_ lead: Int) -> [Int] {
        if lead <= 1 { return [1] }
        return lead + 1 <= issue.pageCount ? [lead, lead + 1] : [lead]
    }

    // ─── Chrome: leave · room toggle · spread label + scrubber ───────────────

    private func topChrome(railInset: CGFloat) -> some View {
        VStack {
            HStack(alignment: .top) {
                chromeButton("chevron.down") { Haptics.touch(); dismiss() }
                Spacer()
                VStack(spacing: 1) {
                    Text(issue.brandName).font(.avenir(8, .semibold)).kerning(1.4)
                        .foregroundStyle(Color.roomInkFaint)
                    Text(MagazineService.spreadLabel(model.page, pageCount: issue.pageCount))
                        .font(.didot(17)).foregroundStyle(Color.roomInk)
                }
                .padding(.vertical, 6).padding(.horizontal, 14)
                .glassEffect(.regular, in: .capsule)
                Spacer()
                chromeButton(room.symbol) { Haptics.touch(); roomRaw = room.next.rawValue }
            }
            .padding(.leading, 16).padding(.trailing, 16 + railInset).padding(.top, 8)

            Spacer()
            if isLandscape {
                scrubber.padding(.leading, 20).padding(.trailing, 20 + railInset).padding(.bottom, 12)
            }
        }
        .opacity(model.zoomed ? 0 : Double(1 - min(dragY, 200) / 260))
        .animation(.easeInOut(duration: 0.2), value: model.zoomed)
    }

    private func chromeButton(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.roomInk)
                .frame(width: 40, height: 40)
                .glassEffect(.regular, in: .circle)
        }
        .buttonStyle(.plain)
    }

    /// A slim glass scrubber over the issue's spreads (landscape edge).
    private var scrubber: some View {
        GeometryReader { geo in
            let leads = leadingPages
            let idx = Double(leads.firstIndex(of: model.page) ?? 0)
            let maxIdx = Double(max(leads.count - 1, 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.roomHairline).frame(height: 3)
                Capsule().fill(Color.roomRed).frame(width: geo.size.width * (idx / maxIdx), height: 3)
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { v in
                    let f = min(max(v.location.x / geo.size.width, 0), 1)
                    let target = leads[Int(round(f * maxIdx))]
                    if target != model.page { model.flip(to: target) }
                })
        }
        .frame(height: 22)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .glassEffect(.regular, in: .capsule)
    }

    // ─── Gestures ────────────────────────────────────────────────────────────

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { v in
                guard v.translation.height > 0,
                      abs(v.translation.height) > abs(v.translation.width) * 1.4 else { return }
                dragY = v.translation.height
            }
            .onEnded { v in
                if dragY > 130 || v.predictedEndTranslation.height > 340 {
                    Haptics.touch(); dismiss()
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { dragY = 0 }
                }
            }
    }

    private func handleLift(page n: Int, subject: SubjectLiftEngine.Subject?) {
        if let s = subject {
            Haptics.press()
            withAnimation(.easeOut(duration: 0.18)) { model.lifted = s; model.liftedPage = n }
            if model.detent == Self.handleDetent { model.detent = Self.peekDetent }
        } else if model.lifted != nil {
            withAnimation(.easeOut(duration: 0.15)) { model.clearLift() }
        }
    }
}
