// Portrait is one continuous reading column. Landscape keeps the print in
// sight beside the same notes. The issue opens on a spread, except when the
// reader arrived via a particular photograph in the Guide.
import SwiftUI

@MainActor
final class ReaderModel: ObservableObject {
    @Published private(set) var issue: MagazineService.Issue
    let shelf:[MagazineService.Issue]
    // Only the page layer observes Vision completions. A new mask should
    // not invalidate the scroll position, index or chrome of the whole issue.
    let lift = SubjectLiftEngine()
    @Published private(set) var chosenPhoto: GuideFolio.Photograph?
    @Published private(set) var pageAspect: CGFloat
    /// The pager selection: a single page (compact) or a spread's LEADING page
    /// (wide). `pagerEntries` enumerates the valid values for the current mode.
    @Published var page: Int
    // Retain the issue contents for the lifetime of this reading session.
    // Back restores the same article height before restoring the scroll offset.
    private struct Contents {
        let pages:[Int:MagazineService.PageEntities]
        let index:MagazineService.IssueIndex
        let stories:[MagazineService.Story]
    }
    @Published private var contents:[String:Contents]=[:]
    var entities:[Int:MagazineService.PageEntities] { contents[issue.slug]?.pages ?? [:] }
    var stories:[MagazineService.Story] { contents[issue.slug]?.stories ?? [] }
    var index:MagazineService.IssueIndex { contents[issue.slug]?.index ?? .init() }
    @Published var summaries:[String:MagazineService.EntitySummary]=[:]
    @Published var lifted: SubjectLiftEngine.Subject?
    @Published var liftedPage: Int?
    @Published private(set) var notesUnavailable = Set<String>()
    private var finishedLoading = Set<String>()
    var notesLoaded:Bool { contents[issue.slug] != nil }
    @Published var wide = false
    @Published var zoomed = false

    // A turn within a shoot is continuous. Following an index entry, a
    // credit or a reference is a visit with its own exact return position.
    @Published private(set) var route:DockRoute = .spread
    private struct Bookmark {
        let issue:MagazineService.Issue
        let aspect:CGFloat
        let route:DockRoute
        let photo:GuideFolio.Photograph?
        let page,active:Int
        let rung:Rung
        let offset:CGFloat
        let wide:Bool
    }
    private var trail:[Bookmark]=[]
    var readingOffset:CGFloat = 0
    var restoring:CGFloat?
    var isJump = false
    var canGoBack:Bool { !trail.isEmpty }
    struct Location:Equatable {
        let slug:String
        let pages:[Int]
        let route:DockRoute
        let depth:Int
    }
    var location:Location { Location(slug:issue.slug,pages:stagePages,route:route,depth:trail.count) }

    private func remember() {
        trail.append(Bookmark(issue:issue,aspect:pageAspect,route:route,photo:chosenPhoto,page:page,active:activePage,
                              rung:rung,offset:max(0,readingOffset),wide:wide))
        if trail.count > 24 { trail.removeFirst() }
    }

    func visit(_ next:DockRoute) {
        guard next != route else { return }
        if case .index = route, case .index = next {
            route = next
            return
        }
        remember()
        zoomed = false
        route = next
    }

    func book(slug:String, page:Int) -> MagazineService.Issue? {
        let match = slug == issue.slug ? issue : shelf.first(where:{ $0.slug == slug })
        guard let match, page > 0, page <= match.pageCount else { return nil }
        return match
    }

    // Story identifiers can have several cover variants. Prefer a cited copy
    // carrying those pages. Never interpret another issue's numbers in this one.
    func volume(for feature:MagazineService.EntitySummary.Feature,
                references:[MagazineService.EntitySummary.IssueRef]) -> MagazineService.Issue? {
        let candidates = ([issue] + shelf).filter {
            $0.storyCanon == feature.issue && feature.pageStart > 0 &&
            feature.pageStart <= feature.pageEnd && feature.pageEnd <= $0.pageCount
        }
        let cited = references.filter { $0.pages.contains(feature.pageStart) }.map(\.slug)
        return candidates.first(where:{ cited.contains($0.slug) }) ?? candidates.first
    }

    func jump(to n:Int, single:Bool = false, in book:MagazineService.Issue? = nil) {
        let destination = book ?? issue
        guard n > 0, n <= destination.pageCount else { return }
        remember()
        if issue.slug != destination.slug {
            issue = destination
            chosenPhoto = nil
            pageAspect = destination.publisher == "lofficiel_stbarth" ? 0.77:0.707
        }
        isJump = page != (MagazineService.spreadOf(n).first ?? 1)
        route = .spread
        if let shot = chosenPhoto {
            chosenPhoto = GuideFolio.bundled?.photographs(in:shot.story).first { $0.page == n }
        }
        flip(to:n)
        if single { activePage = n; rung = .page }
    }

    func turnPage() {
        if isJump { isJump=false; return }
        if route != .spread { route = .spread }
    }

    func back() {
        guard let saved=trail.popLast() else { return }
        isJump = saved.page != page
        restoring = wide == saved.wide ? saved.offset : 0
        issue = saved.issue
        pageAspect = saved.aspect
        chosenPhoto = saved.photo
        route = saved.route
        restore(page:saved.page,rung:saved.rung,activePage:saved.active)
    }

    init(issue: MagazineService.Issue, initialPage: Int,
         origin: GuideFolio.Photograph? = nil, shelf:[MagazineService.Issue] = [], exactPage:Bool = false) {
        self.issue = issue
        self.shelf = shelf
        self.chosenPhoto = origin
        if let origin, let page = UIImage(named:GuideFolio.resource(slug:issue.slug,page:origin.page)) {
            pageAspect = page.size.width / max(1,page.size.height)
        } else { pageAspect = issue.publisher == "lofficiel_stbarth" ? 0.77:0.707 }
        self.page = MagazineService.spreadOf(initialPage).first ?? 1
        // A photograph opens on its exact page, including a right-hand page.
        // Entering from the library still starts with the bound spread.
        if origin != nil || exactPage { activePage = initialPage; rung = .page }
    }

    // Never squeeze a scan to the proportions of a different issue.
    func measureTrim() async {
        guard let n = stagePages.first,
              let image = await RemoteImageCache.shared.image(MagazineService.pageURL(slug:issue.slug,page:n)),
              !Task.isCancelled, stagePages.first == n, image.size.height > 0, image.size.width > 0 else { return }
        let ratio = image.size.width / image.size.height
        if abs(pageAspect-ratio) > 0.0001 { pageAspect = ratio }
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
        let issue = self.issue
        guard !finishedLoading.contains(issue.slug) else { return }
        async let e = MagazineService.entities(pubId: issue.id)
        async let s = MagazineService.stories(slug: issue.slug)
        async let shopT = MagazineService.shopLinks(slug: issue.slug)
        notesUnavailable.remove(issue.slug)
        let loaded = try? await e
        guard !Task.isCancelled else { return }
        var entities = loaded ?? [:]
        if entities.isEmpty { notesUnavailable.insert(issue.slug) }
        if !entities.isEmpty {
            // A press should not have to wait for the shop and story calls.
            contents[issue.slug] = Contents(pages:entities,index:.init(entities),stories:[])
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
        }
        let stories = (try? await s) ?? []
        guard !Task.isCancelled, !entities.isEmpty || !stories.isEmpty else { return }
        if !entities.isEmpty { finishedLoading.insert(issue.slug) }
        contents[issue.slug] = Contents(pages:entities,index:.init(entities),stories:stories)
    }

    /// Snap `page` to the leading page of its spread (called on rotate).
    func normalizeForMode() {
        page = MagazineService.spreadOf(page).first ?? 1
        page = min(max(page, 1), issue.pageCount)
    }

    func show(_ photo: GuideFolio.Photograph, page target:Int, spread:Bool = false) {
        guard photo.story.slug == issue.slug, photo.story.contains(target), target <= issue.pageCount else { return }
        clearLift()
        zoomed = false
        chosenPhoto = photo
        page = MagazineService.spreadOf(target).first ?? 1
        activePage = target
        rung = spread ? .spread : .page
    }

    /// Jump to a page — rests on its SPREAD rung; the drawer stays.
    func flip(to target: Int) {
        let clamped = min(max(target, 1), issue.pageCount)
        let dest = MagazineService.spreadOf(clamped).first ?? 1
        clearLift()
        zoomed = false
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
        zoomed = false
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
        zoomed = false
        // Change print, controls and notes in a single layout pass. If the
        // controls grow while restoring, the scroll view clamps to the
        // previous, taller window and loses the bottom of the photograph.
        self.page = min(max(page, 1), issue.pageCount)
        self.rung = rung
        self.activePage = min(max(activePage, 1), issue.pageCount)
    }
}

struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize
    @StateObject private var model: ReaderModel
    @AppStorage("readerRoom") private var roomRaw = ReaderRoom.system.rawValue

    @GestureState(resetTransaction:Transaction(animation:.spring(response:0.32,dampingFraction:0.86)))
    private var dragY:CGFloat = 0
    @State private var showContents = false
    @State private var showGrid = false
    @State private var boutique: BoutiqueRef?
    @State private var inspection: PrintInspection?

    struct BoutiqueRef: Identifiable, Equatable { let org: String; let name: String; var id: String { org } }

    init(issue: MagazineService.Issue, initialPage: Int = 1,
         origin: GuideFolio.Photograph? = nil, shelf:[MagazineService.Issue] = [], exactPage:Bool = false) {
        _model = StateObject(wrappedValue: ReaderModel(issue: issue, initialPage: initialPage, origin:origin,shelf:shelf,exactPage:exactPage))
    }

    private var issue: MagazineService.Issue { model.issue }
    private var room: ReaderRoom { ReaderRoom(rawValue: roomRaw) ?? .system }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var route: DockRoute { model.route }
    @State private var startedAtTop = false
    @State private var pendingReturn:ReaderModel.Location?
    @State private var position = ScrollPosition(edge:.top)

    private enum Stop { case notes }
    private var transition: Animation? { reduceMotion ? nil : .smooth(duration:0.29) }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height || hSize == .regular
            let leaves = CGFloat(max(1,model.stagePages.count))
            let height = geo.size.width / (model.pageAspect * leaves)
            ZStack {
                Color.roomBackground.ignoresSafeArea()
                HStack(spacing:0) {
                    if wide {
                        VStack(spacing:0) {
                            controls
                            stage
                                .simultaneousGesture(model.zoomed ? nil : dismissDrag)
                            if readingPhoto == nil { scrubber }
                        }
                        Divider()
                    }
                    VStack(spacing:0) {
                        if !wide { controls }
                        readingColumn(wide:wide,printHeight:height)
                        if let photo = readingPhoto {
                            PrintControls(model:model,photo:photo,returnToPage:returnToPage)
                                .padding(.horizontal,10).padding(.top,6).padding(.bottom,3)
                        }
                    }
                    .frame(width:wide ? min(376,geo.size.width * 0.39):nil)
                }
                .offset(y:wide && !reduceMotion ? dragY:0)

                if showContents {
                    ContentsSheet(model: model, onJump: { model.jump(to:$0) },
                                  onClose: { withAnimation(transition) { showContents = false } })
                        .transition(.move(edge:.bottom)).zIndex(1)
                }
                if showGrid {
                    PageGridSheet(model: model, onJump: { model.jump(to:$0) },
                                  onClose: { withAnimation(transition) { showGrid = false } })
                        .transition(.move(edge:.bottom)).zIndex(1)
                }
                if let b = boutique {
                    BoutiqueSheet(orgId: b.org, fallbackName: b.name,
                                  onClose: { withAnimation(transition) { boutique = nil } })
                        .transition(.move(edge:.bottom)).zIndex(2)
                }
            }
            .animation(transition,value:boutique)
            .onAppear { applyMode(wide:wide) }
            .onChange(of:wide) { _, now in applyMode(wide:now) }
        }
        // A linked page has a return path inside this issue. The zoom
        // presentation must not also consume that pull and close the book.
        .interactiveDismissDisabled(model.canGoBack || model.zoomed || showContents || showGrid || boutique != nil)
        .sheet(item:$inspection,onDismiss:{ model.clearLift() }) { target in
            LookInspector(model:model,target:target)
                .presentationDetents([.height(310),.large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(room.scheme)
        }
        .preferredColorScheme(room.scheme)
        .task(id:issue.slug) { await model.load() }
        .task { Haptics.prime(); openDebugNavIfRequested() }
        .task(id:MagazineService.pageURL(slug:issue.slug,page:model.stagePages.first ?? 1)) { await model.measureTrim() }
        .task { await debugAutoExitIfRequested() }
    }

    /// The print and its provenance share one vertical scroll. On a wide screen
    /// the print moves to the left of the same column, retaining the open story.
    private var readingPhoto:GuideFolio.Photograph? {
        guard let photo = model.chosenPhoto, route == .spread,
              model.spreadPages.contains(where:photo.story.contains) else { return nil }
        return photo
    }

    private func readingColumn(wide:Bool,printHeight:CGFloat) -> some View {
        ScrollView {
            VStack(spacing:0) {
                if !wide && route == .spread {
                    stage.frame(height:printHeight)
                    // A shoot already has its own strip of photographs.
                    // In the full issue the rule indexes the complete book.
                    if readingPhoto == nil { scrubber.zIndex(1) }
                }
                AnalystDock(model:model,onOpenBoutique: { org, name in
                    boutique = BoutiqueRef(org:org,name:name)
                }).id(Stop.notes)
            }.scrollTargetLayout()
        }
        .accessibilityIdentifier("reader.scroll")
        .scrollPosition($position)
        .onScrollGeometryChange(for:CGFloat.self) { g in
            g.contentOffset.y + g.contentInsets.top
        } action: { _,offset in model.readingOffset = offset }
        .contentMargins(.bottom,10,for:.scrollContent)
        .scrollDisabled(model.zoomed && !wide)
        // A fast pull can go straight from a page transition into a drag.
        // Return only after this scroll settles. Swapping the print while
        // bouncing can reset the restored photograph and its reading offset.
        .onScrollPhaseChange { before,phase,context in
            guard !wide else { return }
            let g = context.geometry
            let y = g.contentOffset.y + g.contentInsets.top
            switch phase {
            case .tracking:
                pendingReturn = nil
                startedAtTop = y <= 1
            case .interacting where before != .interacting:
                pendingReturn = nil
                startedAtTop = (before != .tracking || startedAtTop) && y <= 1 && model.readingOffset <= 1
            case .decelerating, .idle:
                if before == .interacting && startedAtTop && y < -86 && !model.zoomed {
                    pendingReturn = model.location
                }
                startedAtTop = false
                if phase == .idle {
                    let back = pendingReturn == model.location && !model.zoomed
                    pendingReturn = nil
                    if back { retreat() }
                }
            default: break
            }
        }
        .onChange(of:model.location) { _,_ in
            let destination = model.restoring
            model.restoring = nil
            if let destination {
                var layout = Transaction(animation:nil)
                layout.disablesAnimations = true
                withTransaction(layout) { position.scrollTo(y:destination) }
            } else {
                withAnimation(transition) { returnToPage() }
            }
        }
    }

    private func retreat() {
        Haptics.select()
        if model.canGoBack { model.back() }
        else { closeReader() }
    }

    private func returnToPage() { position.scrollTo(edge:.top) }
    private func showNotes() { position.scrollTo(id:Stop.notes,anchor:.top) }
    private func closeReader() { dismiss() }

    private func debugAutoExitIfRequested() async {
        #if DEBUG
        guard let s = ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_AUTOEXIT"],
              let secs = Double(s) else { return }
        try? await Task.sleep(for: .seconds(secs))
        closeReader()
        #endif
    }

    /// DEBUG-only: open a nav surface straight away so the screenshot loop can
    /// verify it without a tap (never ships).
    private func openDebugNavIfRequested() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_DETENT"] == "expanded" { showNotes() }
        switch ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_OPEN"] {
        case "contents": showContents = true
        case "grid": showGrid = true
        case "boutique":
            // LOFFICIEL_DEBUG_SHOP=<org id> opens another shelf, such as one without photos.
            let shop = ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SHOP"]
            boutique = BoutiqueRef(org: shop ?? "f39d6996-a6b0-4c9d-80b8-e74b641fcc1c", name: shop == nil ? "James Perse St Barth" : "The shop")
        default: break
        }
        // Force a ladder rung so the (un-pinch-able) sim can screenshot each rung.
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_RUNG"] == "page" {
            model.descend(to: model.currentSpreadPages.first ?? model.page)
        }
        #endif
    }

    private func applyMode(wide: Bool) {
        pendingReturn = nil
        startedAtTop = false
        model.wide = wide
        model.normalizeForMode()
    }

    // ─── The stage: the current page(s), zoomable, lasso-able ────────────────

    private func singlePage(_ number:Int) -> some View {
        ZoomableSpread(
            issue:issue,pages:[number],pageAspect:model.pageAspect,selected:model.activePage == number,
            lift:model.lift,lifted:$model.lifted,liftedPage:$model.liftedPage,
            zoomed:$model.zoomed,
            onLift:{ page, point, held in handleLift(page:page,point:point,held:held) },
            onAscend:{ model.ascendToSpread() })
    }

    @ViewBuilder
    private var stage: some View {
        Group {
            if model.rung == .page {
                if let photo = model.chosenPhoto, photo.page == model.activePage,
                   let photos = GuideFolio.bundled?.photographs(in:photo.story), photos.count > 1 {
                    // The photograph and its index are the same selection.
                    // A horizontal turn stays in the shoot. Spread mode turns
                    // the physical issue. Vertical reading belongs to the page.
                    ScrollView(.horizontal) {
                        LazyHStack(spacing:0) {
                            ForEach(photos) { image in
                                singlePage(image.page)
                                    .containerRelativeFrame(.horizontal)
                                    .id(image.page)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollDisabled(model.zoomed)
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.viewAligned(limitBehavior:.alwaysByOne))
                    .scrollPosition(id:Binding<Int?>(
                        get:{ model.activePage },
                        set:{ n in
                            guard !model.zoomed, let n, n != model.activePage,
                                  let image = photos.first(where:{ $0.page == n }) else { return }
                            model.show(image,page:n)
                        }),anchor:.center)
                } else {
                    singlePage(model.activePage)
                }
            } else {
                // Spread rung (resting) — pager owns swipes; pinch-IN descends to
                // the page under the fingers, pinch-OUT opens the grid.
                TabView(selection: $model.page) {
                    ForEach(model.pagerEntries, id: \.self) { sel in
                        SpreadRest(
                            issue: issue, pages: pagesFor(sel),
                            onTurn: { model.advance($0) },
                            onDescend: { model.descend(to: $0) },
                            onGrid: { Haptics.detent(); withAnimation(.easeOut(duration: 0.25)) { showGrid = true } },
                            onInspect: { n,point in
                                model.descend(to:n)
                                handleLift(page:n,point:point,held:true)
                            })
                        .tag(sel)

                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: model.rung)
        .id(issue.slug)
        .onChange(of: model.page) { _, _ in Haptics.turn(); model.clearLift(); prefetchNeighbors() }
        .onAppear { prefetchNeighbors() }
    }

    /// Warm one spread each way. Thumbnails use the same bytes as the page.
    private func prefetchNeighbors() {
        let n = model.page, count = issue.pageCount
        let nearby = [n + 1, n + 2, n - 1, n - 2].filter { $0 >= 1 && $0 <= count }
        RemoteImageCache.shared.prefetch(nearby.map { MagazineService.pageURL(slug: issue.slug, page: $0) })
    }

    private func pagesFor(_ sel: Int) -> [Int] {
        if sel <= 1 { return [1] }
        return sel + 1 <= issue.pageCount ? [sel, sel + 1] : [sel]
    }

    // The title describes the print. Only navigation floats in glass.
    private var controls: some View {
        GlassEffectContainer(spacing:8) {
            HStack(spacing:12) {
                if model.canGoBack {
                    chromeButton("chevron.left",retreat)
                        .accessibilityLabel("Back").accessibilityIdentifier("reader.back")
                        .glassEffect(.regular.interactive(),in:.circle)
                } else {
                    chromeButton("chevron.down") { Haptics.select(); closeReader() }
                        .accessibilityLabel("Close issue").accessibilityIdentifier("reader.close")
                        .glassEffect(.regular.interactive(),in:.circle)
                }
                VStack(alignment:.leading,spacing:1) {
                    Text(issueChrome)
                        .accessibilityIdentifier("reader.issue")
                        .font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(Color.roomInkSoft)
                    HStack(alignment:.firstTextBaseline,spacing:7) {
                        Text(pageLabel).font(.didot(21)).foregroundStyle(Color.roomInk)
                            .accessibilityIdentifier("reader.page")
                        if route == .spread, let season = issueSeason {
                            ViewThatFits(in:.horizontal) {
                                Text(season).font(.caption2).foregroundStyle(Color.roomInkFaint)
                                    .fixedSize(horizontal:true,vertical:false)
                                Color.clear.frame(width:0,height:0)
                            }
                        }
                    }.lineLimit(1).minimumScaleFactor(0.75)
                }
                .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration:0.4) { Haptics.detent(); roomRaw = room.next.rawValue }
                .onTapGesture { withAnimation(transition) { returnToPage() } }
                .accessibilityAction(named:"Return to page") { returnToPage() }
                HStack(spacing:0) {
                    if model.canGoBack {
                        chromeButton("xmark",closeReader)
                            .accessibilityLabel("Close issue").accessibilityIdentifier("reader.close")
                    } else {
                        chromeButton("list.bullet") { Haptics.select(); withAnimation(transition) { showContents = true } }
                            .accessibilityLabel("Contents").accessibilityIdentifier("reader.contents")
                    }
                    chromeButton("square.grid.2x2") { Haptics.select(); withAnimation(transition) { showGrid = true } }
                        .accessibilityLabel("All pages").accessibilityIdentifier("reader.grid")
                }
                .glassEffect(.regular.interactive(),in:.capsule)
            }
            .padding(.horizontal,16).padding(.vertical,7)
        }
    }

    private var scrubber: some View {
        ScrubberBar(model:model)
            .opacity(model.zoomed ? 0:1)
            .allowsHitTesting(!model.zoomed)
    }

    private var pageLabel: String {
        switch route {
        case .index(let part): return "Index · " + part.rawValue
        case .entity(let kind,_): return kind == "brand" ? "Brand" : "People"
        case .inquiry: return "Ask the house"
        case .piece: return "Fashion credit"
        case .story: return "Story"
        case .cover: return "Cover"
        case .spread: return model.rung == .page ? "p. \(model.activePage)"
                            : MagazineService.spreadLabel(model.page, pageCount:issue.pageCount)
        }
    }

    /// The issue name: the library name + the issue number (owner: name the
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
                .frame(width:44,height:44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // ─── Gestures ────────────────────────────────────────────────────────────

    // The translation belongs only to this gesture. End, cancellation,
    // a change of orientation or a different spread all release it.
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance:14,coordinateSpace:.global)
            .updating($dragY) { v,offset,_ in
                offset = verticalPull(v.translation) ? v.translation.height : 0
            }
            .onEnded { v in
                guard !model.zoomed, verticalPull(v.translation) else { return }
                if v.translation.height > 130 || v.predictedEndTranslation.height > 340 {
                    retreat()
                }
            }
    }

    private func verticalPull(_ distance:CGSize) -> Bool {
        distance.height > abs(distance.width) * 1.4
    }

    private func handleLift(page n:Int, point:CGPoint?, held:Bool) {
        guard inspection == nil, model.stagePages.contains(n) else { return }
        let url = MagazineService.pageURL(slug:issue.slug,page:n)
        let subject = point.flatMap { model.lift.subject(for:url,at:$0) }
        let look = MagazineService.look(at:point,page:n,pages:model.entities,vision:subject?.frame)
        if held || subject != nil || look.subject != nil || !look.pieces.isEmpty || !look.other.isEmpty {
            Haptics.press()
            withAnimation(transition) {
                model.lifted = subject ?? look.subject.map { .init(id:-1,frame:$0) }
                model.liftedPage = n
            }
            inspection = PrintInspection(page:n,point:point)
        } else if !model.zoomed {
            withAnimation(transition) { model.ascendToSpread() }
        }
    }

}

// The progress rule doubles as the scrubber. It belongs to the page.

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
            let shown = dragging ? previewPage : (model.stagePages.first ?? model.page)
            let frac = pageCount > 1 ? Double(shown - 1) / Double(pageCount - 1) : 0
            ZStack(alignment: .bottom) {
                if dragging { preview(page: previewPage, x: CGFloat(frac) * W, in: W) }
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.roomHairline).frame(height:1)
                    Rectangle().fill(Color.roomRed).frame(width:max(0,CGFloat(frac) * W),height:2)
                }
                .frame(maxHeight: .infinity, alignment: .center)
                .accessibilityHidden(true)
            }
            .frame(height:30)
            .contentShape(Rectangle())
            // A vertical pull across the rule keeps scrolling the page.
            // Only a deliberate horizontal scrub can turn to another spread.
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { v in
                        if !dragging {
                            guard abs(v.translation.width) > 2 * abs(v.translation.height) else { return }
                            dragging = true
                            Haptics.prime()
                        }
                        let f = min(max(v.location.x / W, 0), 1)
                        let p = Int(round(f * Double(pageCount - 1))) + 1
                        if p != previewPage {
                            previewPage = p
                            if p != lastTick { Haptics.select(); lastTick = p }   // boundary tick
                        }
                    }
                    .onEnded { _ in
                        guard dragging else { return }
                        dragging = false
                        model.flip(to: previewPage)
                    }
            )
        }
        .frame(height:30)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Go to page")
        .accessibilityValue(String(model.stagePages.first ?? model.page))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 2:-2
            model.flip(to:model.page + step)
        }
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
