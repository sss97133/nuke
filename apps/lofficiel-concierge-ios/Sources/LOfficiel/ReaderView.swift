// ReaderView.swift — the reading room.
//
// The reading UNIT is size-class driven (owner's law):
//   • compact-width portrait phone → a SINGLE full-bleed page, the natural
//     phone read. No two-up, no shrunk spread, no nudge to rotate. The "spread"
//     shows up only as citations ("pp. 40–41") and how the drawer groups.
//   • regular-width / landscape (iPad, iPhone landscape) → the BOUND SPREAD on
//     stage and the analyst dock as a fixed glass rail in the freed margin.
//
// Navigation is first-class (#7): instant swipe turns, edge taps turn, a bottom
// scrubber with a live page-thumbnail preview, a Contents sheet (the spine as
// the TOC), an all-pages grid — and nothing ever traps you (swipe-down leaves,
// pinch-out un-zooms, tap toggles the chrome). Haptics are genuine (#8): primed
// generators fired at gesture commit.

import SwiftUI

@MainActor
final class ReaderModel: ObservableObject {
    let issue: MagazineService.Issue
    /// The pager selection: a single page (compact) or a spread's LEADING page
    /// (wide). `pagerEntries` enumerates the valid values for the current mode.
    @Published var page: Int
    @Published var entities: [Int: MagazineService.PageEntities] = [:]
    @Published var stories: [MagazineService.Story] = []
    @Published var totals = MagazineService.IssueTotals()
    @Published var lifted: SubjectLiftEngine.Subject?
    @Published var liftedPage: Int?
    @Published var detent: PresentationDetent
    /// Wide canvas = spread + wings; compact = single page + drawer.
    @Published var wide = false
    @Published var zoomed = false

    init(issue: MagazineService.Issue, initialPage: Int, initialDetent: PresentationDetent = ReaderView.handleDetent) {
        self.issue = issue
        self.page = initialPage
        self.detent = initialDetent
    }

    /// The semantic zoom ladder's resting rung. SPREAD is the default view
    /// (owner: "see spread first"); pinch-IN descends to the single page, pinch-
    /// OUT ascends spread → grid. `activePage` is the page being read at `.page`.
    enum Rung { case spread, page }
    @Published var rung: Rung = .spread
    @Published var activePage: Int = 1

    /// The pager pages by SPREAD, always — resting on the spread rung.
    var pagerEntries: [Int] { MagazineService.spreads(pageCount: issue.pageCount).map { $0.first ?? 1 } }

    /// The two pages of the current spread (cover/last stand alone).
    var currentSpreadPages: [Int] {
        if page <= 1 { return [1] }
        return page + 1 <= issue.pageCount ? [page, page + 1] : [page]
    }

    /// The page images the stage renders right now: the bound pair at the spread
    /// rung, the single active page once descended.
    var stagePages: [Int] { rung == .page ? [activePage] : currentSpreadPages }

    /// The dock's citation unit RECALCS to the resting rung: the spread merges
    /// both pages; a descended page shows only that page's data (the split).
    var spreadPages: [Int] {
        rung == .page ? [activePage] : MagazineService.spreadOf(page).filter { $0 <= issue.pageCount }
    }

    var spreadEntities: MagazineService.PageEntities {
        spreadPages.reduce(into: MagazineService.PageEntities()) { acc, n in
            guard let e = entities[n] else { return }
            acc.people.append(contentsOf: e.people)
            acc.brands.append(contentsOf: e.brands)
            acc.credits.append(contentsOf: e.credits)
        }
    }

    var currentSection: MagazineService.Story? {
        stories.first { s in spreadPages.contains { s.contains($0) } }
    }
    var currentStory: MagazineService.Story? {
        stories.first { s in s.isEditorial && spreadPages.contains { s.contains($0) } }
    }
    /// The story title (or kind) for a page — the scrubber preview caption.
    func sectionTitle(for p: Int) -> String? {
        guard let s = stories.first(where: { $0.contains(p) }) else { return nil }
        return s.title?.isEmpty == false ? s.title : s.kindLabel
    }

    func load() async {
        async let e = MagazineService.entities(pubId: issue.id)
        async let s = MagazineService.stories(slug: issue.slug)
        async let shopT = MagazineService.shopLinks(slug: issue.slug)
        if var entities = try? await e {
            // Merge the piece→product shop links (web JOIN) onto the REST credits.
            if let shop = try? await shopT, !shop.isEmpty {
                for (page, rec) in entities {
                    var rec = rec
                    rec.credits = rec.credits.map { c in
                        let key = "\(page)|\(c.brand?.lowercased() ?? "")|\(c.product?.lowercased() ?? "")"
                        guard let links = shop[key] else { return c }
                        var c = c; c.shop = links; return c
                    }
                    entities[page] = rec
                }
            }
            self.entities = entities; self.totals = MagazineService.totals(entities)
        }
        if let stories = try? await s { self.stories = stories }
    }

    /// Snap `page` to the leading page of its spread (called on rotate).
    func normalizeForMode() {
        page = MagazineService.spreadOf(page).first ?? 1
        page = min(max(page, 1), issue.pageCount)
    }

    /// Jump to a page — rests on its SPREAD rung; the drawer stays.
    func flip(to target: Int) {
        let clamped = min(max(target, 1), issue.pageCount)
        let dest = MagazineService.spreadOf(clamped).first ?? 1
        clearLift()
        withAnimation(.easeInOut(duration: 0.28)) { page = dest; rung = .spread }
    }

    // ─── The ladder ────────────────────────────────────────────────────────────

    /// Pinch-IN on the spread commits to the single page under the fingers.
    func descend(to target: Int) {
        let p = min(max(target, 1), issue.pageCount)
        Haptics.detent()
        withAnimation(.easeInOut(duration: 0.22)) { activePage = p; rung = .page }
    }
    /// Pinch-OUT from a page returns to its spread.
    func ascendToSpread() {
        guard rung == .page else { return }
        Haptics.detent()
        withAnimation(.easeInOut(duration: 0.22)) { page = MagazineService.spreadOf(activePage).first ?? 1; rung = .spread }
    }

    /// Step one pager entry in `dir` (−1 prev, +1 next).
    func advance(_ dir: Int) {
        let entries = pagerEntries
        guard let i = entries.firstIndex(of: page) else { page = entries.first ?? 1; return }
        let j = min(max(i + dir, 0), entries.count - 1)
        guard j != i else { return }
        clearLift()
        withAnimation(.easeInOut(duration: 0.28)) { page = entries[j] }
    }

    func clearLift() { lifted = nil; liftedPage = nil }

    /// Restore the whole book scene (page + rung) — used by dock Back so an
    /// accidental jump/drill is one gesture from fully undone (L13).
    func restore(page: Int, rung: Rung, activePage: Int) {
        clearLift()
        withAnimation(.easeInOut(duration: 0.28)) {
            self.page = min(max(page, 1), issue.pageCount)
            self.rung = rung
            self.activePage = min(max(activePage, 1), issue.pageCount)
        }
    }
}

struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize
    @StateObject private var model: ReaderModel
    @StateObject private var lift = SubjectLiftEngine()
    @AppStorage("readerRoom") private var roomRaw = ReaderRoom.system.rawValue

    @State private var dragY: CGFloat = 0
    @State private var portraitDock = true
    @State private var chromeShown = true
    @State private var interaction = 0           // bumps to reschedule the auto-hide
    @State private var showContents = false
    @State private var showGrid = false
    @State private var boutique: BoutiqueRef?

    struct BoutiqueRef: Identifiable, Equatable { let org: String; let name: String; var id: String { org } }

    init(issue: MagazineService.Issue, initialPage: Int = 1, initialDetent: PresentationDetent = ReaderView.handleDetent) {
        _model = StateObject(wrappedValue: ReaderModel(issue: issue, initialPage: initialPage, initialDetent: initialDetent))
    }

    static let handleDetent = PresentationDetent.height(96)
    static let peekDetent = PresentationDetent.fraction(0.5)
    /// Caps below full-screen so the ⌄ exit strip always shows above the drawer.
    static let expandedDetent = PresentationDetent.fraction(0.9)

    private var issue: MagazineService.Issue { model.issue }
    private var room: ReaderRoom { ReaderRoom(rawValue: roomRaw) ?? .system }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let wide = landscape || hSize == .regular
            let railW = wide ? min(360, geo.size.width * 0.36) : 0
            ZStack {
                Color.roomBackground.ignoresSafeArea()
                HStack(spacing: 0) {
                    // THE VOID FIX. The spread is WIDTH-constrained on a portrait
                    // phone, so a full-height stage centred it and left ~222pt of
                    // dead black above the page (measured) and as much below.
                    // The stage is now a band that starts directly under the
                    // chrome and is exactly as tall as the page can actually be —
                    // nothing is scaled, nothing is cropped, the black is simply
                    // no longer reserved. What it stops reserving is handed to the
                    // dock below (see `restingDetentHeight`).
                    // Tenet 3 — the layout is a DERIVATIVE OF THE DATA (the page's
                    // own aspect × how many pages are on the rung), never a magic
                    // number. 01-foundations.md:20,226.
                    stage
                        .frame(height: wide ? nil : stageBand(width: geo.size.width - railW),
                               alignment: .top)
                        .frame(maxHeight: .infinity, alignment: wide ? .center : .top)
                        // The stage already begins below the status bar, so the
                        // inset is the chrome's ABSOLUTE bottom minus the safe area
                        // the stage was given for free — adding the full value
                        // double-counted it and left ~51pt of void behind.
                        .padding(.top, wide ? 0 : max(0, chromeBottomInset - geo.safeAreaInsets.top))
                        .scaleEffect(1 - min(dragY, 320) / 1600, anchor: .center)
                        .offset(y: max(0, dragY))
                        .opacity(Double(1 - min(dragY, 320) / 560))
                        .overlay(edgeTurnZones)
                        .simultaneousGesture(model.zoomed ? nil : dismissDrag)
                    if wide {
                        AnalystDock(model: model, rail: true, onOpenBoutique: { org, name in boutique = BoutiqueRef(org: org, name: name) })
                            .frame(width: railW)
                            .background(.ultraThinMaterial)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(Color.roomHairline).frame(width: 1).ignoresSafeArea()
                            }
                            .ignoresSafeArea(edges: .bottom)
                    }
                }
                chrome(wide: wide, railInset: railW)

                // Nav surfaces ride ABOVE everything as in-hierarchy overlays —
                // no system-sheet host to fight the drawer, and swipe-down leaves.
                if showContents {
                    ContentsSheet(model: model, onJump: { model.flip(to: $0) },
                                  onClose: { withAnimation(.easeOut(duration: 0.22)) { showContents = false } })
                        .transition(.move(edge: .bottom))
                        .zIndex(10)
                }
                if showGrid {
                    PageGridSheet(model: model, onJump: { model.flip(to: $0) },
                                  onClose: { withAnimation(.easeOut(duration: 0.22)) { showGrid = false } })
                        .transition(.move(edge: .bottom))
                        .zIndex(10)
                }
                if let b = boutique {
                    BoutiqueSheet(orgId: b.org, fallbackName: b.name,
                                  onClose: { withAnimation(.easeOut(duration: 0.22)) { boutique = nil } })
                        .transition(.move(edge: .bottom))
                        .zIndex(20)
                }
            }
            .animation(.easeOut(duration: 0.25), value: boutique)
            .onAppear {
                applyMode(wide: wide)
                // The selection must name a detent that EXISTS in the set, or the
                // sheet falls back and the derived rest height is never applied.
                syncRestingDetent(fullHeight: fullScreenHeight(geo), width: geo.size.width)
            }
            .onChange(of: wide) { _, now in applyMode(wide: now) }
            // A rung change (spread ⇄ single page) changes the page's height, so
            // the dead space it leaves changes with it — the dock follows the data.
            .onChange(of: model.rung) { _, _ in
                syncRestingDetent(fullHeight: fullScreenHeight(geo), width: geo.size.width)
            }
            // The portrait dock — a glass bottom sheet, at rest a slim grabber so
            // the page reads full-bleed; swipe up for the analyst depth. It yields
            // to a nav overlay (Contents/Grid) so the overlay owns the full screen
            // — a system sheet would otherwise float above the overlay.
            .sheet(isPresented: Binding(
                get: { portraitDock && !wide && !showContents && !showGrid && boutique == nil },
                // BUG FIX: the guard conditions above drive this binding false as a
                // SIDE EFFECT of an overlay (Contents / Grid / Boutique) taking the
                // screen — and the old `set: { portraitDock = $0 }` PERSISTED that
                // false. Using the page grid once retired the analyst dock for the
                // rest of the session (reproduced on device: open grid → jump to a
                // page → no dock, ever). Dismissal is disabled anyway
                // (`interactiveDismissDisabled`), so the only legitimate write is
                // the restore.
                set: { if $0 { portraitDock = true } })) {
                AnalystDock(model: model, onOpenBoutique: { org, name in boutique = BoutiqueRef(org: org, name: name) })
                    // The resting detent is DERIVED, not chosen: it is exactly the
                    // space the page cannot occupy. The dock therefore rests LARGER
                    // than the old 96pt handle while covering zero points of the
                    // spread — the owner's "don't shrink it" and a readable page are
                    // not in tension once the void stops eating the difference.
                    // This is Apple's detent model and the Badge Contract in the same
                    // gesture: show the depth, let the reader commit to more
                    // (click-anxiety-and-trust.md §IV).
                    .presentationDetents(
                        // FULL screen height: a detent is measured against the whole
                        // sheet container, but `geo.size.height` excludes the safe
                        // areas — passing it left a 67pt strip of black between the
                        // page and the dock (measured).
                        [.height(restingDetentHeight(screen: fullScreenHeight(geo), width: geo.size.width)),
                         Self.expandedDetent],
                        selection: $model.detent)
                    .presentationBackgroundInteraction(.enabled(upThrough: Self.expandedDetent))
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
        .task { await model.load(); Haptics.prime(); openDebugNavIfRequested() }
        .task(id: interaction) { await autoHideChrome() }
        .task { await debugAutoExitIfRequested() }
    }

    /// DEBUG-only: proves the ⌄ exit path (dismiss()) works without depending on
    /// a scripted tap landing on the small button. Never ships.
    private func debugAutoExitIfRequested() async {
        #if DEBUG
        guard let s = ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_AUTOEXIT"],
              let secs = Double(s) else { return }
        try? await Task.sleep(for: .seconds(secs))
        dismiss()
        #endif
    }

    /// DEBUG-only: open a nav surface straight away so the screenshot loop can
    /// verify it without a tap (never ships).
    private func openDebugNavIfRequested() {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_OPEN"] {
        case "contents": showContents = true
        case "grid": showGrid = true
        case "boutique": boutique = BoutiqueRef(org: "f39d6996-a6b0-4c9d-80b8-e74b641fcc1c", name: "James Perse St Barth")
        default: break
        }
        // Force a ladder rung so the (un-pinch-able) sim can screenshot each rung.
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_RUNG"] == "page" {
            model.descend(to: model.currentSpreadPages.first ?? model.page)
        }
        #endif
    }

    private func applyMode(wide: Bool) {
        model.wide = wide
        model.normalizeForMode()
        portraitDock = !wide
    }

    // ─── The stage: the current page(s), zoomable, lasso-able ────────────────

    @ViewBuilder
    private var stage: some View {
        Group {
            if model.rung == .page {
                // Page rung — free magnify/pan; pinch-OUT at min ascends to spread.
                ZoomableSpread(
                    issue: issue, pages: [model.activePage],
                    lift: lift, lifted: $model.lifted, liftedPage: $model.liftedPage,
                    zoomed: $model.zoomed,
                    onLift: { page, subject in handleLift(page: page, subject: subject) },
                    onAscend: { model.ascendToSpread() })
                .padding(.vertical, model.wide ? 8 : 0)
            } else {
                // Spread rung (resting) — pager owns swipes; pinch-IN descends to
                // the page under the fingers, pinch-OUT opens the grid.
                TabView(selection: $model.page) {
                    ForEach(model.pagerEntries, id: \.self) { sel in
                        SpreadRest(
                            issue: issue, pages: pagesFor(sel),
                            onDescend: { model.descend(to: $0) },
                            onGrid: { Haptics.detent(); withAnimation(.easeOut(duration: 0.25)) { showGrid = true } },
                            onTapChrome: { withAnimation { chromeShown.toggle() }; if chromeShown { bump() } })
                        .tag(sel)
                        .padding(.vertical, model.wide ? 8 : 0)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: model.rung)
        .onChange(of: model.page) { _, _ in Haptics.turn(); model.clearLift(); bump(); prefetchNeighbors() }
        .onAppear { prefetchNeighbors() }
    }

    /// Warm the pages around the current one so a turn lands on cached bytes: the
    /// next/prev few at full res, a wider band as thumbnails (near-free at ~11 KB).
    private func prefetchNeighbors() {
        let n = model.page, count = issue.pageCount
        var full: [URL?] = [], thumb: [URL?] = []
        for d in 1...3 { for p in [n + d, n - d] where p >= 1 && p <= count {
            full.append(MagazineService.pageRenderURL(slug: issue.slug, page: p, width: 1400)) } }
        for d in 1...8 { for p in [n + d, n - d] where p >= 1 && p <= count {
            thumb.append(MagazineService.pageRenderURL(slug: issue.slug, page: p, width: 200)) } }
        RemoteImageCache.shared.prefetch(full + thumb)
    }

    private func pagesFor(_ sel: Int) -> [Int] {
        if sel <= 1 { return [1] }
        return sel + 1 <= issue.pageCount ? [sel, sel + 1] : [sel]
    }

    /// Thin left/right tap targets that turn the page (Haptic tick). Taps only —
    /// they never swallow the pinch/pan drags that pass through.
    private var edgeTurnZones: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 64).contentShape(Rectangle())
                .onTapGesture { model.advance(-1) }
            Spacer()
            Color.clear.frame(width: 64).contentShape(Rectangle())
                .onTapGesture { model.advance(1) }
        }
        // Turns belong to spread rest AND only when the drawer isn't covering the
        // page (an expanded analyst drawer must not let an edge tap — e.g. near the
        // Back button — turn the book).
        .allowsHitTesting(!model.zoomed && model.rung == .spread && (model.wide || model.detent != Self.expandedDetent))
    }

    // ─── Chrome: top controls + the live scrubber, auto-hiding ───────────────

    private func chrome(wide: Bool, railInset: CGFloat) -> some View {
        VStack(spacing: 0) {
            // The top row is ALWAYS visible — the ⌄ is the reader's obvious exit
            // to the shelf and must never disappear (the owner had to quit the app
            // to get back). Only the scrubber auto-hides for immersion.
            HStack(alignment: .top, spacing: 10) {
                chromeButton("chevron.down") { Haptics.select(); dismiss() }
                Spacer()
                VStack(spacing: 1) {
                    Text(issueChrome).font(.avenir(8, .semibold)).kerning(1.4)
                        .foregroundStyle(Color.roomInkFaint).lineLimit(1)
                    Text(pageLabel(wide: wide)).font(.didot(17)).foregroundStyle(Color.roomInk)
                    if let s = issueSeason {
                        Text(s).font(.avenir(7, .semibold)).kerning(1.2)
                            .foregroundStyle(Color.roomInkFaint).lineLimit(1)
                    }
                }
                .padding(.vertical, 6).padding(.horizontal, 14)
                .glassEffect(.regular, in: .capsule)
                // Follows system appearance by default (no stupid toggle button);
                // long-press the title to override the room when you want to.
                .onLongPressGesture(minimumDuration: 0.4) { Haptics.detent(); roomRaw = room.next.rawValue }
                Spacer()
                chromeButton("list.bullet") { Haptics.select(); withAnimation(.easeOut(duration: 0.25)) { showContents = true } }
                chromeButton("square.grid.2x2") { Haptics.select(); withAnimation(.easeOut(duration: 0.25)) { showGrid = true } }
            }
            .padding(.leading, 16).padding(.trailing, 16 + railInset).padding(.top, 8)
            .opacity(model.zoomed ? 0 : Double(1 - min(dragY, 200) / 260))

            Spacer()
            ScrubberBar(model: model)
                .padding(.leading, 20).padding(.trailing, 20 + railInset)
                .padding(.bottom, wide ? 12 : bottomScrubberInset)
                .opacity(chromeOpacity)
        }
        .animation(.easeInOut(duration: 0.25), value: chromeShown)
        .animation(.easeInOut(duration: 0.2), value: model.zoomed)
    }

    // ─── Derived stage geometry (the void fix) ───────────────────────────────
    //
    // Measured on device before this change (iPhone 17 Pro, 874pt tall, page 6
    // of issue #11): chrome ended at 96.7pt, the spread rendered 318.7–580.7pt.
    // 222pt of black above the page, 293pt below, page = 30% of the screen.
    // Nothing lived in either band.

    /// The chrome's ABSOLUTE bottom edge (measured on device: the issue pill ends
    /// at ~118pt from the top of the screen, safe area included).
    private var chromeBottomInset: CGFloat { 118 }

    /// A detent is measured against the WHOLE sheet container, but a GeometryReader
    /// reports its size net of safe areas. Everything here works in absolute screen
    /// points so the page's bottom edge and the dock's top edge can actually meet.
    private func fullScreenHeight(_ geo: GeometryProxy) -> CGFloat {
        geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
    }

    /// Point `model.detent` at the derived resting height. Only moves the dock
    /// when it is AT REST — a reader who has pulled the dock up to `expanded`
    /// keeps it there (never yank a surface out from under an open hand).
    private func syncRestingDetent(fullHeight: CGFloat, width: CGFloat) {
        guard width > 0, fullHeight > 0 else { return }
        let rest = PresentationDetent.height(restingDetentHeight(screen: fullHeight, width: width))
        if model.detent != Self.expandedDetent { model.detent = rest }
    }

    /// The page's own aspect decides the band. A resting spread is two bound
    /// pages side by side (≈1.41:1); the page rung is one page (≈0.707:1). The
    /// stage is never taller than the space beneath the chrome.
    private func stageBand(width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        // MEASURED from the rendered spread, not assumed: pages 6–7 fit 402pt wide
        // in 262pt tall, i.e. 201 × 262 per page = 0.767. L'Officiel's trim is
        // wider than ISO — using 0.707 left a 22pt slack band the page never used.
        let pageAspect: CGFloat = 0.767                       // page trim, w ÷ h
        let n = CGFloat(model.rung == .page ? 1 : max(pagesFor(model.page).count, 1))
        return width / (pageAspect * n)
    }

    /// The dock's resting height = everything the page cannot use. Floored so the
    /// dock is always a real surface, capped so it can never crowd the page.
    private func restingDetentHeight(screen: CGFloat, width: CGFloat) -> CGFloat {
        let free = screen - chromeBottomInset - stageBand(width: width)
        return max(150, min(free, screen * 0.62))
    }

    /// In portrait the drawer's grabber owns the very bottom; lift the scrubber
    /// to sit just above it.
    private var bottomScrubberInset: CGFloat { 104 }

    private var chromeOpacity: Double {
        if model.zoomed { return 0 }
        if !chromeShown { return 0 }
        return Double(1 - min(dragY, 200) / 260)
    }

    private func pageLabel(wide: Bool) -> String {
        model.rung == .page ? "p. \(model.activePage)"
                            : MagazineService.spreadLabel(model.page, pageCount: issue.pageCount)
    }

    /// The pill eyebrow: the library name + the issue number (owner: name the
    /// issue in the chrome). e.g. "L'Officiel St Barth · N°11".
    private var issueChrome: String {
        guard let n = issue.issueNumber?.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: ""),
              !n.isEmpty else { return issue.brandName }
        return "\(issue.brandName) · N°\(n)"
    }
    /// Season + year, under the page label (from publications.metadata). e.g. "Winter 2025".
    private var issueSeason: String? {
        let parts = [issue.season?.capitalized, issue.year.map(String.init)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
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

    // ─── Auto-hide ───────────────────────────────────────────────────────────

    private func bump() { interaction &+= 1; if !chromeShown { withAnimation { chromeShown = true } } }
    private func autoHideChrome() async {
        guard chromeShown else { return }
        #if DEBUG
        // Screenshot-loop escape hatch: keep the chrome up so scripted taps can
        // reach the nav controls (never ships — DEBUG only).
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_NOAUTOHIDE"] != nil { return }
        #endif
        try? await Task.sleep(for: .seconds(4))
        if !Task.isCancelled { withAnimation { chromeShown = false } }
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
                    Haptics.select(); dismiss()
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { dragY = 0 }
                }
            }
    }

    private func handleLift(page n: Int, subject: SubjectLiftEngine.Subject?) {
        if let s = subject {
            Haptics.press()
            withAnimation(.easeOut(duration: 0.18)) { model.lifted = s; model.liftedPage = n }
            // Lifting a subject is a request for depth — take the dock all the way
            // up. (It used to step handle→peek; neither is in the detent set now
            // that the resting height is derived from the page.)
            if model.detent != Self.expandedDetent { model.detent = Self.expandedDetent }
        } else if model.lifted != nil {
            withAnimation(.easeOut(duration: 0.15)) { model.clearLift() }
        } else {
            // A tap on empty page = toggle the chrome (Apple-Books immersive read).
            withAnimation { chromeShown.toggle() }
            if chromeShown { bump() }
        }
    }
}

// ─── The scrubber: a glass rail with a live page-thumbnail preview ───────────

private struct ScrubberBar: View {
    @ObservedObject var model: ReaderModel
    @State private var dragging = false
    @State private var previewPage = 0
    @State private var lastTick = 0

    private var issue: MagazineService.Issue { model.issue }
    private var pageCount: Int { max(issue.pageCount, 1) }

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width
            let shown = dragging ? previewPage : model.page
            let frac = pageCount > 1 ? Double(shown - 1) / Double(pageCount - 1) : 0
            ZStack(alignment: .bottom) {
                if dragging { preview(page: previewPage, x: CGFloat(frac) * W, in: W) }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.roomHairline).frame(height: 3)
                    Capsule().fill(Color.roomRed).frame(width: max(0, CGFloat(frac) * W), height: 3)
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 22)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if !dragging { dragging = true; Haptics.prime() }
                        let f = min(max(v.location.x / W, 0), 1)
                        let p = Int(round(f * Double(pageCount - 1))) + 1
                        if p != previewPage {
                            previewPage = p
                            if p != lastTick { Haptics.select(); lastTick = p }   // boundary tick
                        }
                    }
                    .onEnded { _ in
                        dragging = false
                        model.flip(to: previewPage)
                    }
            )
        }
        .frame(height: 22)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .glassEffect(.regular, in: .capsule)
    }

    /// The floating card: the page you'd land on + "p.N · Story".
    private func preview(page p: Int, x: CGFloat, in width: CGFloat) -> some View {
        VStack(spacing: 6) {
            CachedAsyncImage(url: MagazineService.pageRenderURL(slug: issue.slug, page: p, width: 240)) { img in
                img.resizable().scaledToFit()
            } placeholder: { Color.roomHairline.aspectRatio(0.707, contentMode: .fit) }
            .frame(width: 96, height: 136)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.roomHairline, lineWidth: 1))

            VStack(spacing: 1) {
                Text("p. \(p)").font(.didot(15)).monospacedDigit().foregroundStyle(Color.roomInk)
                if let title = model.sectionTitle(for: p) {
                    Text(title).font(.avenir(9)).foregroundStyle(Color.roomInkSoft).lineLimit(1)
                }
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.roomHairline, lineWidth: 1))
        .fixedSize()
        .position(x: min(max(x, 70), width - 70), y: -96)
    }
}
