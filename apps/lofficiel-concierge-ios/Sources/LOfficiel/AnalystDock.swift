// AnalystDock.swift — the instrument the spread speaks through.
//
// The spread is the atom; the dock detonates it into what the platform can PROVE
// — the story, the look, the people, where to buy it, who made the cover. It is
// PLASTIC (reshapes to the spread) and CURATED (the $1M-per-element rule): at
// rest it shows the header + at most three ranked elements, everything else
// behind one quiet disclosure. Every datum is a portal; drilling never leaves
// the book. Every displayed piece/brand carries a purchase path (order, shop,
// or a routed concierge inquiry — a human, never a faked price).

import SwiftUI

enum IssuePart:String, CaseIterable {
    case brands="Brands", people="People", pieces="Pieces"
}

enum DockRoute: Hashable {
    case spread
    case index(IssuePart)
    case story
    case cover
    case entity(kind: String, name: String)     // "brand" | "person"
    case piece(MagazineService.GarmentCredit)
    case inquiry(kind: String, subject: String, page:Int? = nil) // "piece" | "brand" | "ad"

    var key: String {
        switch self {
        case .index(let part): return "index:"+part.rawValue
        case .spread: return "spread"; case .story: return "story"; case .cover: return "cover"
        case .entity(let k, let n): return "entity:\(k):\(n)"
        case .piece(let c): return "piece:\(c.id)"
        case .inquiry(let k, let s, let p): return "inq:\(k):\(s):\(p ?? 0)"
        }
    }
}

/// The same reader can show the uncropped page, its facing page, or the
/// printed credit block. None of these actions loses the originating frame.
struct PrintControls: View {
    @ObservedObject var model: ReaderModel
    let photo: GuideFolio.Photograph
    let returnToPage: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection

    var body: some View {
        ViewThatFits(in:.horizontal) {
            choices.fixedSize(horizontal:true,vertical:false)
            choices.labelStyle(.iconOnly)
        }
    }

    // One control that stays in reach while the original page changes size.
    private var choices: some View {
        HStack(spacing:0) {
            choice("Photo","photo",page:photo.page)
            choice("Spread","book",page:photo.page,spread:true)
            choice("Credits","signature",page:photo.story.credits)
        }
        .padding(4)
        .glassEffect(.regular,in:.capsule)
    }

    private func choice(_ name:String,_ symbol:String,page:Int,spread:Bool = false) -> some View {
        let selected = spread ? model.rung == .spread && model.stagePages.contains(page) : model.stagePages == [page]
        return Button {
            Haptics.select()
            withAnimation(reduceMotion ? nil : .smooth(duration:0.31)) {
                model.show(photo,page:page,spread:spread)
                returnToPage()
            }
        } label: {
            Label(name,systemImage:symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Color.roomBackground:Color.roomInk)
                .padding(.horizontal,13).frame(minWidth:62,minHeight:44)
                .background {
                    if selected {
                        Capsule().fill(Color.roomInk)
                            .matchedGeometryEffect(id:"page",in:selection)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(spread ? MagazineService.spreadLabel(page,pageCount:model.issue.pageCount) : "Page \(page)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("reader." + name.lowercased())
    }
}

private struct StoryPhotographs: View {
    @ObservedObject var model: ReaderModel
    let photo: GuideFolio.Photograph
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let frames = GuideFolio.bundled?.photographs(in:photo.story), frames.count > 1 {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing:7) {
                        ForEach(frames) { frame in
                            let selected = frame.id == photo.id
                            Button {
                                Haptics.select()
                                withAnimation(reduceMotion ? nil : .smooth(duration:0.28)) {
                                    model.show(frame,page:frame.page)
                                }
                            } label: {
                                CachedAsyncImage(url:MagazineService.pageRenderURL(slug:frame.story.slug,page:frame.page,width:64)) {
                                    $0.resizable().scaledToFit()
                                } placeholder: { Color.roomHairline }
                                .frame(width:44,height:57)
                                .overlay(alignment:.bottom) {
                                    if selected {
                                        Rectangle().fill(Color.roomRed).frame(height:2).offset(y:4)
                                    }
                                }
                            }.buttonStyle(.plain)
                                .accessibilityLabel("Photograph on page \(frame.page)")
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .accessibilityIdentifier("reader.frame.\(frame.page)")
                                .id(frame.id)
                        }
                    }.padding(.bottom,5)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .onAppear { reader.scrollTo(photo.id,anchor:.center) }
                .onChange(of:photo.id) { _,id in
                    withAnimation(reduceMotion ? nil : .smooth(duration:0.25)) {
                        reader.scrollTo(id,anchor:.center)
                    }
                }
            }
        }
    }
}

struct AnalystDock: View {
    @ObservedObject var model: ReaderModel
    @Environment(\.dynamicTypeSize) private var type
    private var route:DockRoute { model.route }
    /// Opens the NATIVE boutique (orgId, name) — never Safari (L1). Bubbled to
    /// ReaderView, which presents the full-screen storefront.
    var onOpenBoutique: (String, String) -> Void = { _, _ in }

    @State private var expanded = false            // de-slop disclosure
    private var entity:MagazineService.EntitySummary? { model.summaries[route.key] }
    @State private var entityLoading = false
    @State private var cover: MagazineService.CoverInfo?
    /// THE BADGE CONTRACT's single piece of state — the one open disclosure,
    /// keyed. One at a time keeps the panel legible and makes "tap another"
    /// behave identically to "tap again" (click-anxiety-and-trust.md §IV:
    /// predictability is the whole product).
    @State private var openBadge: String?
    /// The advertiser's archive footprint, loaded for the ad panel AT REST so a
    /// badge can state its depth BEFORE the tap (ibid. "Depth Indication").
    @State private var adBrand: MagazineService.EntitySummary?
    @State private var adBrandLoading = false
    /// The cover star as an entity (keyed by the per-variant `issue.title`, which
    /// is reliable where the collapsed `cover_star` metadata is not) — carries the
    /// real feature story + boutique + faces for the cover powerhouse.
    @State private var coverStar: MagazineService.EntitySummary?

    private var issue: MagazineService.Issue { model.issue }
    private var entities: MagazineService.PageEntities { model.spreadEntities }
    private var story: MagazineService.Story? { model.currentStory }
    private var section: MagazineService.Story? { model.currentSection }
    /// A cover spread — page 1, or a spine row of kind "cover".
    private var isCover: Bool { section?.kind == "cover" || model.spreadPages.contains(1) }

    /// The advertiser on this spread (a single-section ad, or the ad half of a
    /// straddle) — the key the resting panel loads its archive depth for.
    private var currentAdBrand: String? {
        guard route == .spread, !isCover else { return nil }
        for g in spreadSectionGroups where g.section?.kind == "ad" {
            if let n = dedupBrands(scoped(g.pages).brands).first?.name, !n.isEmpty { return n }
        }
        return nil
    }

    /// One page-run of the current spread that shares a spine section — the unit
    /// the per-page-section contract renders. `id` is stable for ForEach.
    struct DockSection: Identifiable {
        let section: MagazineService.Story?
        var pages: [Int]
        var id: String { (section?.id ?? "untagged") + "-" + pages.map(String.init).joined(separator: ".") }
    }

    /// The spread's pages grouped by their spine section. One group ⇒ a normal
    /// single-section spread; two ⇒ a straddle (edito facing an ad, masthead
    /// facing an ad). Never merges across a section boundary.
    private var spreadSectionGroups: [DockSection] {
        var groups: [DockSection] = []
        for p in model.spreadPages.sorted() {
            let sec = model.stories.first { $0.contains(p) }
            if let last = groups.last, last.section?.id == sec?.id {
                groups[groups.count - 1].pages.append(p)
            } else {
                groups.append(DockSection(section: sec, pages: [p]))
            }
        }
        return groups
    }
    /// True when the spread shows two distinct sections — the header goes neutral
    /// and each section carries its own mini-header instead.
    private var isStraddle: Bool { route == .spread && !isCover && spreadSectionGroups.count > 1 }

    /// Atoms pooled across `pages` — safe ONLY within a single section (a straddle
    /// scopes each section to its own pages so nothing crosses the boundary).
    private func scoped(_ pages: [Int]) -> MagazineService.PageEntities {
        pages.reduce(into: MagazineService.PageEntities()) { acc, n in
            guard let e = model.entities[n] else { return }
            acc.people.append(contentsOf: e.people)
            acc.brands.append(contentsOf: e.brands)
            acc.credits.append(contentsOf: e.credits)
        }
    }

    private var photograph: GuideFolio.Photograph? {
        guard route == .spread, let photo = model.chosenPhoto,
              model.spreadPages.contains(where:photo.story.contains) else { return nil }
        return photo
    }

    var body: some View {
        VStack(alignment:.leading, spacing:20) {
            VStack(alignment:.leading, spacing:photograph == nil ? 14:8) {
                switch route {
                case .index, .piece: EmptyView()
                case .entity(let kind,let name):
                    HStack(alignment:.center,spacing:15) {
                        if kind == "brand" { BrandMark(brand:name,size:52) }
                        VStack(alignment:.leading,spacing:4) {
                            Text(name).font(Edition.title).foregroundStyle(Color.roomInk)
                                .fixedSize(horizontal:false,vertical:true)
                            if let e = entity, kind != "brand", e.total > 0 {
                                Text(footprintLine(e))
                                    .font(.footnote).foregroundStyle(Color.roomInkSoft)
                            }
                        }
                    }
                default: header
                }
                if let photograph {
                    StoryPhotographs(model:model,photo:photograph)
                }
                routeBody
            }
            .padding(.horizontal,20)
            footer
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(.top,12)
        .padding(.bottom,16)
        // The advertiser's depth is loaded AT REST so the badges can state their
        // counts before the tap (click-anxiety-and-trust.md §IV Depth Indication).
        .task(id: currentAdBrand) {
            guard let name = currentAdBrand else { adBrand = nil; return }
            if let a = adBrand, a.name.lowercased() == name.lowercased() { return }
            adBrand = nil
            adBrandLoading = true; defer { adBrandLoading = false }
            adBrand = try? await MagazineService.entitySummary(type: "brand", name: name)
        }
        .onChange(of: model.page) { _, _ in
            expanded = false
            openBadge = nil                 // a page turn closes the disclosure
            model.turnPage()
        }
        .task(id: route.key) { await loadRouteData() }
        .task {
            #if DEBUG
            if let name = ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_ENTITY"] {
                openEntity("person", name)
            }
            if let name = ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_BRAND"] {
                openEntity("brand", name)
            }
            #endif
        }
        .task(id: MagazineService.pageURL(slug:issue.slug,page:model.page)) {
            cover = nil
            coverStar = nil
            guard isCover else { return }
            async let c = MagazineService.cover(slug: issue.slug)
            async let s = MagazineService.entitySummary(type: "person", name: issue.title)
            let pair = await (try? c,try? s)
            if !Task.isCancelled { (cover,coverStar) = pair }
        }
    }

    // ─── Header — story/section aware, NEVER the publication title as a story ──

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let photo = photograph {
                ViewThatFits(in:.horizontal) {
                    HStack(alignment:.firstTextBaseline,spacing:12) {
                        Text(photo.story.title).font(Edition.title)
                        Spacer(minLength:0)
                        Text("Photo by " + photo.story.photographer)
                            .font(.caption).foregroundStyle(Color.roomInkSoft)
                    }.fixedSize(horizontal:true,vertical:false)
                    VStack(alignment:.leading,spacing:4) {
                        Text(photo.story.title).font(Edition.title)
                        Text("Photography by " + photo.story.photographer)
                            .font(.footnote).foregroundStyle(Color.roomInkSoft)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    // Empty ⇒ no eyebrow at all. The ad panel suppresses it so the
                    // red kicker doesn't headline a disclosure (tenet 7).
                    if !headerEyebrow.isEmpty { Eyebrow(headerEyebrow) }
                    if let title = headerTitle {
                        Text(title)
                            .font(.didot(26)).tracking(-0.3).foregroundStyle(Color.roomInk)
                            .fixedSize(horizontal: false, vertical: true)   // ascenders/descenders never clip
                            .lineSpacing(2)
                    }
                    if route == .spread, let byline = storyByline {
                        Text(byline).font(.subheadline).foregroundStyle(Color.roomInkSoft)
                    }
                }
            }
            Spacer(minLength: 4)
        }
    }

    private var headerEyebrow: String {
        switch route {
        case .index: return indexName
        case .spread:
            if isCover { return "The cover" }
            if isStraddle { return "On this spread" }
            if story != nil { return "Story" }
            // An ad spread shows NO red kicker — the brand's mark is the header
            // and "Advertisement" is a gray footnote at the foot of the panel.
            if section?.kind == "ad" { return "" }
            return section?.kindLabel ?? "On this spread"
        case .story:  return "The story · pp. \(story?.pageStart ?? 0)–\(story?.pageEnd ?? 0)"
        case .cover:  return "The cover"
        case .entity(let kind, _): return kind == "person" ? "Person" : "Brand"
        case .piece:  return "The piece"
        case .inquiry: return "Talk to the concierge"
        }
    }

    /// nil ⇒ the header shows NO big title (never the publication name as a story).
    private var headerTitle: String? {
        if let photograph { return photograph.story.title }
        switch route {
        case .index: return nil
        case .spread:
            if isCover { return issue.title }            // per-variant star (reliable)
            if isStraddle { return nil }                 // each section carries its own header
            if let t = story?.title, !t.isEmpty { return t }
            return nil                                   // L6: no fake title
        case .story:  return (story?.title?.isEmpty == false) ? story?.title : nil
        case .cover:  return issue.title
        case .entity(_, let name): return name
        case .piece(let c): return c.creditName
        case .inquiry(_, let subject, _): return subject
        }
    }
    private var storyByline: String? {
        guard route == .spread, !isCover, !isStraddle, let credits = story?.credits, !credits.isEmpty else { return nil }
        return credits.prefix(3).map { "\($0.label) \($0.name)" }.joined(separator: " · ")
    }

    // ─── Body reshapes to the route ───────────────────────────────────────────

    @ViewBuilder
    private var routeBody: some View {
        switch route {
        case .spread: spreadBody
        case .index(let part): indexBody(part)
        case .story:  storyBody
        case .cover:  coverBody
        case .entity: entityBody
        case .piece(let selected):
            let c = selected.refreshingShop(in:model.entities[selected.printedPage])
            let photo = c.targetPage.flatMap { model.book(slug:issue.slug,page:$0) == nil ? nil : $0 } ?? c.printedPage
            PieceDetail(issue:issue,page:c.printedPage,credit:c,photograph:photo,
                        pageText:model.entities[c.printedPage]?.printText,
                        onMatch: { model.jump(to:$0.page,single:true,in:$0.issue) },
                        onRead: { model.jump(to:c.printedPage,single:true) },
                        onPhoto: { model.jump(to:photo,single:true) },
                        onBrand: { openEntity("brand",c.brand) },
                        onEnquire: { go(.inquiry(kind:"piece",subject:pieceSubject(c),page:c.printedPage)) },
                        onShop: { onOpenBoutique($0.orgId,c.brand ?? "The boutique") })
        case .inquiry(let kind,let subject,let page): InquiryForm(subjectKind:kind,subject:subject,slug:issue.slug,page:page ?? model.spreadPages.first ?? model.page)
        }
    }

    // ─── Spread: curated (≤3 at rest) with one disclosure ─────────────────────

    @ViewBuilder
    private var spreadBody: some View {
        if isCover { coverBody }
        else if spreadSectionGroups.count > 1 {
            // The spread straddles two spine sections (e.g. an editorial page
            // facing an ad). Render each as its OWN labelled panel, scoped to its
            // page — an ad's brand never contaminates its editorial neighbour.
            // This is the per-page-section contract.
            VStack(alignment: .leading, spacing: 20) {
                ForEach(spreadSectionGroups) { g in
                    VStack(alignment: .leading, spacing: 10) {
                        miniSectionHeader(g)
                        sectionContent(g.section, pages: g.pages)
                    }
                }
            }
        } else {
            singleSectionBody(spreadSectionGroups.first?.section)
        }
    }

    /// One section fills the whole spread — the curated resting view (≤3 + one
    /// disclosure) for editorial, or the kind-specific panel.
    @ViewBuilder
    private func singleSectionBody(_ sec: MagazineService.Story?) -> some View {
        switch sec?.kind {
        case "ad": adBody(entities)
        case "toc": contentsBody
        case "masthead": mastheadBody(model.spreadPages)
        default:
            if entities.credits.isEmpty && faces.isEmpty && brands.isEmpty {
                if model.rung == .spread {
                    emptyLine("Pinch to read a single page. Swipe or tap the edge to turn.")
                }
            } else if expanded {
                fullLook
            } else {
                // At rest: the three best, ranked pieces-with-images > faces > brands.
                VStack(alignment: .leading, spacing: 12) { ForEach(topThree, id: \.id) { $0.view } }
                disclosure
            }
        }
    }

    /// A straddling spread's per-page section, rendered from ONLY that section's
    /// atoms — same organs as the single-section view, never pooled across the
    /// section boundary.
    @ViewBuilder
    private func sectionContent(_ sec: MagazineService.Story?, pages: [Int]) -> some View {
        let e = scoped(pages)
        switch sec?.kind {
        case "ad": adBody(e)
        case "masthead": mastheadBody(pages)
        case "toc": contentsBody
        default:
            if e.credits.isEmpty && dedupFaces(e.people).isEmpty && dedupBrands(e.brands).isEmpty {
                emptyLine("Nothing tagged on \(pages.count == 1 ? "this page" : "these pages") yet.")
            } else {
                pieceList(e.credits); facesList(e.people); brandsList(e.brands)
            }
        }
    }

    /// The per-section label inside a straddling spread — kind + page, and (for
    /// editorial) the section's own title + byline. Keeps the ad's identity on
    /// the ad's panel, the editor's letter labelled as itself.
    private func miniSectionHeader(_ g: DockSection) -> some View {
        let s = g.section
        let pageStr = g.pages.count == 1 ? "p. \(g.pages[0])" : "pp. \(g.pages.first!)–\(g.pages.last!)"
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text("\((s?.kindLabel ?? "On this page").uppercased()) · \(pageStr)")
                    .font(.avenir(9, .semibold)).kerning(1.1).foregroundStyle(Color.roomRed)
                Rectangle().fill(Color.roomHairline).frame(height: 1)
            }
            if let t = s?.title, !t.isEmpty {
                Text(t).font(.didot(20)).foregroundStyle(Color.roomInk).fixedSize(horizontal: false, vertical: true)
            }
            if let by = s?.credits.first {
                Text("\(by.label) \(by.name)").font(.avenir(10)).foregroundStyle(Color.roomInkSoft)
            }
        }
    }

    /// The best three elements — one piece, one face, one brand where available,
    /// filled by priority (pieces > faces > brands) otherwise.
    private var topThree: [RankedElement] {
        var out: [RankedElement] = []
        if let c = entities.credits.first { out.append(pieceElement(c)) }
        if let f = faces.first { out.append(faceElement(f)) }
        if let b = brands.first { out.append(brandElement(b)) }
        // Backfill to 3 from the priority stream if a category was empty.
        if out.count < 3 {
            for c in entities.credits.dropFirst() where out.count < 3 { out.append(pieceElement(c)) }
            for f in faces.dropFirst() where out.count < 3 { out.append(faceElement(f)) }
            for b in brands.dropFirst() where out.count < 3 { out.append(brandElement(b)) }
        }
        return Array(out.prefix(3))
    }

    private var disclosure: some View {
        Button { Haptics.select(); withAnimation(.easeInOut(duration: 0.2)) { expanded = true } } label: {
            HStack(spacing: 6) {
                Text("Everything on this spread").font(.avenir(12, .medium))
                Text("\(entities.credits.count + faces.count + brands.count)")
                    .font(.avenir(10, .semibold)).foregroundStyle(Color.roomInkFaint)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(Color.roomRed)
        }
        .buttonStyle(.plain).padding(.top, 2)
    }

    /// The full look (fashion) or full spread contents when disclosed. Data is
    /// ATTRIBUTED TO ITS PAGE: when the spread is a bound pair, each page's
    /// pieces/faces/brands sit under its own Didot page header (a straggler-free
    /// v1; two-column asymmetry is a later pass). A lone page shows one group.
    @ViewBuilder
    private var fullLook: some View {
        if let s = story, s.pages.count > 1 { section("Spreads") { spreadThumbs(for: s.pages) } }
        let pages = model.spreadPages.filter { !pageEntities($0).isEmpty }
        if pages.count > 1 {
            ForEach(pages, id: \.self) { p in pageColumn(p) }
        } else {
            // single populated page — no header noise
            let e = pages.first.map(pageEntities) ?? entities
            pieceList(e.credits); facesList(e.people); brandsList(e.brands)
        }
        if story != nil {
            Button { Haptics.select(); go(.story) } label: {
                Label("Story credits & spreads", systemImage: "text.alignleft")
                    .font(.avenir(12, .medium)).foregroundStyle(Color.roomRed)
            }
            .buttonStyle(.plain)
        }
    }

    /// One page's contribution to the look, under its Didot page numeral.
    @ViewBuilder
    private func pageColumn(_ page: Int) -> some View {
        let e = pageEntities(page)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("Page \(page)").font(.didot(17)).foregroundStyle(Color.roomInk)
                Rectangle().fill(Color.roomHairline).frame(height: 1)
            }
            pieceList(e.credits); facesList(e.people); brandsList(e.brands)
        }
    }
    @ViewBuilder private func pieceList(_ credits: [MagazineService.GarmentCredit]) -> some View {
        if !credits.isEmpty { section("The pieces") { VStack(spacing: 0) { ForEach(credits) { pieceRow($0) } } } }
    }
    @ViewBuilder private func facesList(_ people: [MagazineService.PersonTag]) -> some View {
        let f = dedupFaces(people)
        if !f.isEmpty { section("In the picture") { flow(f.map(\.self)) { facePill($0) } } }
    }
    @ViewBuilder private func brandsList(_ tags: [MagazineService.BrandTag]) -> some View {
        let b = dedupBrands(tags)
        if !b.isEmpty { section("Brands") { flow(b.map(\.self)) { brandPill($0) } } }
    }

    private func pageEntities(_ page: Int) -> MagazineService.PageEntities {
        model.entities[page] ?? MagazineService.PageEntities()
    }
    private func dedupFaces(_ people: [MagazineService.PersonTag]) -> [MagazineService.PersonTag] {
        var seen = Set<String>()
        return people.filter { $0.isFace && seen.insert($0.name.lowercased()).inserted }
    }
    private func dedupBrands(_ tags: [MagazineService.BrandTag]) -> [MagazineService.BrandTag] {
        var seen = Set<String>()
        return tags.filter { seen.insert($0.name.lowercased()).inserted }
    }

    // ─── Ad: a brand portal + a route to a human ──────────────────────────────

    // The ad panel is the ADVERTISER'S PORTAL, not a taxonomy of itself.
    // Cut on doctrine:
    //   "WHOSE PAGE IS THIS"  — tenet 2 / the interface narrating its own engine.
    //                           The brand's mark at full size says it already.
    //   "Tap the brand — …"   — a tooltip explaining a failed affordance. The
    //                           label + count IS the preview now
    //                           (click-anxiety-and-trust.md §IV Depth Indication).
    //   red "ADVERTISEMENT"   — demoted to the gray disclosure at the foot;
    //                           tenet 7, color is data, not a headline.
    @ViewBuilder
    private func adBody(_ e: MagazineService.PageEntities) -> some View {
        let b = dedupBrands(e.brands)
        if b.isEmpty {
            emptyLine("Advertisement — brand not identified yet.")
        } else {
            brandPortal(b[0].name)
            if b.count > 1 {
                section("Also on this page") { flow(b.dropFirst().map(\.self)) { brandPill($0) } }
            }
            if !e.credits.isEmpty { section("The pieces") { pieceRows(e.credits) } }
        }
        // Demoted: a route to a human, not the loudest element on the panel.
        concierge("Ask the concierge", kind: "ad",
                  subject: b.first?.name ?? issue.title, prominence: .secondary)
        adDisclosure
    }

    /// The advertiser AT FULL STRENGTH: its own mark beside its name set in the
    /// magazine's display face. The old gray chip in the UI font was a datum you
    /// could not read as an identity (tenet 1 — a datum you can't drill is a
    /// failure; tenet 4 — beauty is functionality, in the house's own idiom).
    /// `BrandMark` already exists (Inquiry.swift:84) and resolves the brand's
    /// real favicon, falling back to a Didot initial — reused, not re-minted
    /// ([[feedback_develop_from_what_exists]]).
    @ViewBuilder
    private func brandPortal(_ name: String) -> some View {
        let s = (adBrand?.name.lowercased() == name.lowercased()) ? adBrand : nil
        let here = brandPagesInIssue(name)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                BrandMark(brand: name, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.didot(30)).foregroundStyle(Color.roomInk)
                        .fixedSize(horizontal: false, vertical: true)
                    // Depth BEFORE the tap. Absent layers degrade honestly —
                    // never a placeholder number (tenet 8, cardinal).
                    if let s, s.total > 0 {
                        Text("\(s.total) pages · \(s.issues) \(s.issues == 1 ? "issue" : "issues")")
                            .font(.avenir(11)).monospacedDigit().foregroundStyle(Color.roomInkSoft)
                    } else if adBrandLoading {
                        Text("Reading the archive…").font(.avenir(11)).foregroundStyle(Color.roomInkFaint)
                    } else {
                        Text("No archive footprint recorded yet.")
                            .font(.avenir(11)).foregroundStyle(Color.roomInkFaint)
                    }
                }
            }
            // Every badge below states its depth and expands IN PLACE. A badge
            // with nothing behind it is not rendered — an empty portal is worse
            // than no portal (tenet 2: every element earns its slot).
            if !here.isEmpty {
                depthBadge("ad:here", "In this issue",
                           depth: "\(here.count) \(here.count == 1 ? "page" : "pages")") {
                    flow(here) { p in
                        Button { Haptics.select(); jump(to: p) } label: { pill("p. \(p)") }
                            .buttonStyle(.plain)
                    }
                }
            }
            if let s, s.total > 0 {
                depthBadge("ad:archive", "Across the archive",
                           depth: "\(s.total) pages · \(s.issues) \(s.issues == 1 ? "issue" : "issues")") {
                    VStack(alignment: .leading, spacing: 7) {
                        if let ads = s.ads, ads > 0 { detailLine("Advertising", "\(ads) pages") }
                        if let ed = s.editorial, ed > 0 { detailLine("Editorial", "\(ed) pages") }
                        if let c = s.category, !c.isEmpty { detailLine("Category", c.capitalized) }
                        Button { Haptics.select(); openEntity("brand", name) } label: {
                            HStack(spacing: 5) {
                                Text("Open the full dossier").font(.avenir(12, .medium))
                                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                            }
                            .foregroundStyle(Color.roomRed)
                            .frame(minHeight: 44, alignment: .leading)      // HIG 44pt floor
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let s, !s.alongside.isEmpty {
                depthBadge("ad:alongside", "Advertises alongside",
                           depth: "\(s.alongside.count) \(s.alongside.count == 1 ? "house" : "houses")") {
                    flow(s.alongside) { n in
                        Button { Haptics.select(); openEntity("brand", n) } label: { pill(n) }
                            .buttonStyle(.plain)
                    }
                }
            }
            if let s, !s.stockists.isEmpty {
                depthBadge("ad:shop", "Where to shop it",
                           depth: "\(s.stockists.count) \(s.stockists.count == 1 ? "boutique" : "boutiques")") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(s.stockists, id: \.boutique) { st in
                            Button {
                                Haptics.select()
                                if let id = st.orgId { onOpenBoutique(id, st.boutique) }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(st.boutique).font(.avenir(12, .medium)).foregroundStyle(Color.roomInk)
                                    if let lvl = st.level, !lvl.isEmpty {
                                        Text(lvl.uppercased()).font(.avenir(8, .semibold)).kerning(0.8)
                                            .foregroundStyle(Color.roomInkFaint)
                                    }
                                    Spacer(minLength: 6)
                                    // An un-counted inventory says so — it never
                                    // renders a 0 as if it were a stock level.
                                    Text(st.inventory > 0 ? "\(st.inventory) in stock" : "stock not counted")
                                        .font(.avenir(10)).monospacedDigit()
                                        .foregroundStyle(Color.roomInkFaint)
                                }
                                .frame(minHeight: 44)                        // HIG 44pt floor
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(st.orgId == nil)
                        }
                    }
                }
            }
        }
    }

    /// The native-ad disclosure. It is a real obligation, so it stays — but it is
    /// a footnote, not the headline (tenet 7: the accent is reserved for data).
    private var adDisclosure: some View {
        Text("Advertisement")
            .font(.avenir(9, .medium)).kerning(0.9)
            .foregroundStyle(Color.roomInkFaint)
            .padding(.top, 2)
    }

    /// Pages in THIS issue carrying the brand — read from the same in-memory map
    /// the panel is built from, so the badge's count and its contents agree.
    private func brandPagesInIssue(_ name: String) -> [Int] {
        let key = name.lowercased()
        return model.entities.compactMap { (n, e) in
            e.brands.contains { $0.name.lowercased() == key } ? n : nil
        }.sorted()
    }

    /// The masthead spread = the people who made the issue, as an org chart:
    /// contributors grouped by role, each drillable to their dossier. This is the
    /// densest page in the book — it must render its people, never a placeholder
    /// sentence. (Names are vision-OCR and can be slightly off — spelling is a
    /// data-pass item; where a mag_people row exists the drill resolves it.)
    @ViewBuilder
    private func mastheadBody(_ pages: [Int]) -> some View {
        let people = pages.flatMap { model.entities[$0]?.people ?? [] }
        var seen = Set<String>()
        let unique = people.filter { !$0.name.isEmpty && seen.insert($0.name.lowercased()).inserted }
        if unique.isEmpty {
            structuralNote("masthead")
        } else {
            let byRole = Dictionary(grouping: unique) { $0.role?.isEmpty == false ? $0.role!.lowercased() : "contributor" }
            let roles = byRole.keys.sorted {
                let ra = Self.roleRank.firstIndex(of: $0) ?? 99, rb = Self.roleRank.firstIndex(of: $1) ?? 99
                return ra != rb ? ra < rb : $0 < $1
            }
            Text("The people who made this issue — tap any name for their dossier.")
                .font(.avenir(11)).foregroundStyle(Color.roomInkFaint)
            ForEach(roles, id: \.self) { role in
                section(roleGroupLabel(role, count: byRole[role]!.count)) {
                    flow(byRole[role]!.map(\.name)) { name in
                        Button { Haptics.select(); openEntity("person", name) } label: { pill(name) }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func roleGroupLabel(_ role: String, count: Int) -> String {
        let r = role.replacingOccurrences(of: "_", with: " ").capitalized
        guard count > 1 else { return r }
        if r.hasSuffix("y") { return String(r.dropLast()) + "ies" }
        if r.hasSuffix("s") { return r }
        return r + "s"
    }

    // ─── Cover: the powerhouse (who · who shot it · where · inside · shop) ─────

    @ViewBuilder
    private var coverBody: some View {
        // Faces + feature + shop come from the name-keyed entity (reliable);
        // production comes from the cover API (email-layer ground truth).
        let faces = readableFaces(coverStar?.faces ?? cover?.faces ?? [])
        let feature = coverStar.flatMap(featureForReader)
        let stockists = (coverStar?.stockists.isEmpty == false ? coverStar?.stockists : cover?.stockists) ?? []

        if !faces.isEmpty { FaceStrip(faces:faces,onTap:openFace) }
        if let (story,book) = feature { featureHero(story,in:book) }
        if let p = cover?.production { productionBlock(p) }
        if !stockists.isEmpty { section("Shop it in St Barth") { stockistCards(stockists) } }

        // The star's dossier, INLINE (item d): their pages, roles, and the
        // brands they're photographed in — no "Everything about X" drill hop.
        // Stockists already rendered above, so don't repeat them here.
        if let star = coverStar { personDossier(star, includeStockists: false) }

        if faces.isEmpty && feature == nil && cover?.production == nil && stockists.isEmpty {
            spreadFallbackContents
        }
    }

    /// When the cover API holds nothing, still show what the spread analysis knows.
    @ViewBuilder
    private var spreadFallbackContents: some View {
        if !faces.isEmpty { section("In the picture") { facePills } }
        else if !brands.isEmpty { section("Brands") { brandPills } }
        else { emptyLine("The cover.") }
    }

    private func productionBlock(_ p: MagazineService.CoverInfo.Production) -> some View {
        section("The production") {
            VStack(alignment: .leading, spacing: 2) {
                if let loc = p.location { detailLine("Location", loc); Spacer().frame(height: 4) }
                if !p.dates.isEmpty { detailLine("Shot", p.dates.map { String($0.prefix(10)) }.joined(separator: " – ")); Spacer().frame(height: 4) }
                // Each contributor pops their own panel — one tap, selection tick.
                ForEach(p.team) { m in
                    Button { Haptics.select(); openEntity("person", m.name) } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(m.name).font(.avenir(13)).foregroundStyle(Color.roomInk)
                            Spacer(minLength: 8)
                            if let r = m.role {
                                Text(r.uppercased()).font(.avenir(9, .medium)).kerning(0.8).foregroundStyle(Color.roomInkFaint)
                            }
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(Color.roomInkFaint)
                        }
                        .contentShape(Rectangle()).padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // ─── Story ────────────────────────────────────────────────────────────────

    @ViewBuilder
    private var storyBody: some View {
        if let s = story {
            if !s.credits.isEmpty {
                section("Credits") {
                    ForEach(s.credits) { c in
                        Button { Haptics.select(); openEntity("person", c.name) } label: {
                            HStack(alignment: .firstTextBaseline) {
                                Text(c.name).font(.avenir(14)).foregroundStyle(Color.roomInk)
                                Spacer(minLength: 8)
                                Text(c.label.uppercased()).font(.avenir(9, .medium)).kerning(0.8)
                                    .foregroundStyle(Color.roomInkFaint)
                            }
                            .contentShape(Rectangle()).padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            section("The spreads") { spreadThumbs(for: s.pages) }
        }
    }

    // ─── Entity drill (person powerhouse / brand) ─────────────────────────────

    @ViewBuilder
    private var entityBody: some View {
        let isPerson = { if case .entity("person", _) = route { return true }; return false }()

        if entityLoading && entity == nil {
            ProgressView().tint(Color.roomInkSoft)
        }
        if let e = entity {
            let faces = readableFaces(e.faces)
            if !faces.isEmpty { FaceStrip(faces:faces,onTap:openFace) }
            if let (story,book) = featureForReader(e) { featureHero(story,in:book) }
        }

        if isPerson {
            personAnalytics
        } else {
            if case .entity(_,let name) = route {
                BrandArchive(name:name,model:model).id(name)
            }
            let mine = entityImagePagesInIssue
            if !mine.isEmpty {
                section("In this issue") {
                    spreadThumbs(for: mine)
                }
            }
            if let e = entity {
                let sources = e.published.filter { model.book(slug:$0.slug,page:$0.page) != nil }
                if !sources.isEmpty {
                    section("From the archive") {
                        ForEach(sources.prefix(4)) { source in
                            if let book = model.book(slug:source.slug,page:source.page) {
                                archiveReference(book,page:source.page)
                            }
                        }
                    }
                }
                if !e.stockists.isEmpty { section("Shop it in St Barth") { stockistCards(e.stockists) } }
            }
            if let e = entity, !e.alongside.isEmpty {
                section("Appears alongside") {
                    flow(e.alongside) { name in
                        Button { Haptics.select(); openEntity("brand", name) } label: { pill(name) }.buttonStyle(.plain)
                    }
                }
            }
            if case .entity(_, let name) = route {
                concierge("Talk to the concierge about \(name)", kind: "brand", subject: name)
            }
        }
    }

    // An extracted passage can cross columns, credits and page furniture.
    // Cite the actual page, with the original typography and photograph intact.
    private func archiveReference(_ book:MagazineService.Issue,page:Int) -> some View {
        Button {
            Haptics.select()
            model.jump(to:page,single:true,in:book)
        } label: {
            HStack(spacing:14) {
                pageThumb(book,page:page,width:56)
                VStack(alignment:.leading,spacing:4) {
                    Text(book.printed?.subject ?? book.title).font(.body.weight(.medium))
                    Text(reference(book) + " · p. \(page)").font(.footnote).foregroundStyle(Color.roomInkSoft)
                }.multilineTextAlignment(.leading)
                Spacer(minLength:0)
                Image(systemName:"arrow.up.right").font(.footnote)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("reader.citation.\(book.slug).\(page)")
    }

    private func reference(_ book:MagazineService.Issue) -> String {
        let n = book.issueNumber?.replacingOccurrences(of:"#",with:"")
        let name = book.publisher == "lofficiel_stbarth" ? "St Barth" : book.brandName
        return [name,n.map { "N°" + $0 },book.year.map(String.init)].compactMap{$0}.joined(separator:" · ")
    }

    private func readableFaces(_ all:[MagazineService.EntitySummary.Face]) -> [MagazineService.EntitySummary.Face] {
        all.filter { model.book(slug:$0.slug,page:$0.page) != nil }
    }

    private func openFace(_ face:MagazineService.EntitySummary.Face) {
        guard let book = model.book(slug:face.slug,page:face.page) else { return }
        model.jump(to:face.page,single:true,in:book)
    }

    /// A PERSON panel shows analytics ABOUT the person — not the issue's random
    /// pages (owner: "distracting… makes me think they're linked to those").
    /// Their verified appearances, their roles, the brands they're photographed
    /// in, and (if they are a brand) their boutique.
    @ViewBuilder
    private var personAnalytics: some View {
        if let e = entity { personDossier(e, includeStockists: true) }
    }

    /// The person's data dossier, factored so the cover panel can render it
    /// INLINE (item d — the cover IS the star's dossier, no "Everything about"
    /// drill hop). `includeStockists: false` when the caller already showed the
    /// shop section (the cover shows it above, before the dossier).
    @ViewBuilder
    private func personDossier(_ e: MagazineService.EntitySummary, includeStockists: Bool) -> some View {
        // Their pages — from the VERIFIED crops (where they truly appear), as spreads.
        let pages = Array(Set(e.faces.filter { $0.slug == issue.slug }.map(\.page))).sorted()
        if !pages.isEmpty {
            section("Their pages in this issue") {
                spreadThumbs(for: pages)
            }
        }
        // THE LIFETIME — the person's whole arc across the corpus, one row per
        // issue, rendered in conjunction with the book in hand (owner: "a
        // rhizomatic layer of the data is to look at the lifetime in
        // conjunction with the content in hand"). The footprint RPC has always
        // computed this; it just never reached a screen. Rows of the OPEN
        // issue carry live page chips — the book turns; other issues are the
        // arc's context.
        if !e.byIssue.isEmpty {
            section("The lifetime") {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(e.byIssue) { i in lifetimeRow(i) }
                }
            }
        }
        // The roles they've been credited in (filtered to real ones).
        let roles = cleanRoles(e.roles)
        if roles.count > 1 {
            section("Credited as") { flow(roles) { pill($0) } }
        }
        // Brands they're photographed IN — from the crops' wearing tags.
        let worn = Array(Set(e.faces.flatMap(\.wearing))).sorted()
        if !worn.isEmpty {
            section("Photographed in") {
                flow(worn) { name in
                    Button { Haptics.select(); openEntity("brand", name) } label: { pill(name) }.buttonStyle(.plain)
                }
            }
        }
        // A person who IS a brand (James Perse) keeps the shop path.
        if includeStockists && !e.stockists.isEmpty { section("Shop it in St Barth") { stockistCards(e.stockists) } }
    }

    /// One issue of the lifetime: cover, title, year, page count. The open
    /// issue's row is live — its page chips turn the book; other issues render
    /// the arc without pretending to navigate (no cross-issue jump in the dock).
    @ViewBuilder
    private func lifetimeRow(_ i: MagazineService.EntitySummary.IssueRef) -> some View {
        let isOpen = i.slug == issue.slug
        HStack(alignment: .top, spacing: 10) {
            CachedAsyncImage(url: i.cover.flatMap {
                URL(string: "\(Config.supabaseURL)/storage/v1/render/image/public/magazines/\($0)?width=120&resize=contain")
            }) { img in
                img.resizable().scaledToFit()
            } placeholder: { Color.roomHairline }
            .frame(width: 34, height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3)
                .stroke(isOpen ? Color.roomRed : Color.roomHairline, lineWidth: isOpen ? 1.5 : 1))
            VStack(alignment: .leading, spacing: 3) {
                Text(i.title?.isEmpty == false ? i.title! : i.slug)
                    .font(.avenir(11, .semibold)).foregroundStyle(Color.roomInk)
                    .lineLimit(1)
                Text([i.year, "\(i.count) page\(i.count == 1 ? "" : "s")", isOpen ? "in hand" : nil]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.avenir(10)).foregroundStyle(isOpen ? Color.roomRed : Color.roomInkFaint)
                if isOpen && !i.pages.isEmpty {
                    flow(i.pages.map { "p. \($0)" }) { label in
                        Button {
                            Haptics.select()
                            if let n = Int(label.dropFirst(3)) { jump(to: n) }
                        } label: { pill(label) }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    // ─── Shared building blocks ───────────────────────────────────────────────

    private func pageThumb(_ book:MagazineService.Issue,page:Int,width:CGFloat) -> some View {
        CachedAsyncImage(url:MagazineService.pageRenderURL(slug:book.slug,page:page,width:Int(width*3))) { image in
            image.resizable().scaledToFit()
        } placeholder: { Color.roomHairline }
        .frame(width:width,height:width * 1.32)
        .accessibilityHidden(true)
    }

    private func featureForReader(_ entity:MagazineService.EntitySummary)
        -> (MagazineService.EntitySummary.Feature,MagazineService.Issue)? {
        let matches = entity.featuredIn.compactMap { story in
            model.volume(for:story,references:entity.byIssue).map { (story,$0) }
        }
        return matches.first(where:{ $0.1.slug == issue.slug }) ?? matches.first
    }

    private func featureHero(_ f:MagazineService.EntitySummary.Feature,in book:MagazineService.Issue) -> some View {
        Button {
            Haptics.select()
            model.jump(to:f.pageStart,in:book)
        } label: {
            HStack(spacing:15) {
                pageThumb(book,page:f.pageStart,width:92)
                VStack(alignment:.leading,spacing:5) {
                    Eyebrow(reference(book))
                    Text(f.title).font(.didot(23)).foregroundStyle(Color.roomInk)
                        .fixedSize(horizontal:false,vertical:true)
                    Text(f.pageStart == f.pageEnd ? "p. \(f.pageStart)" : "pp. \(f.pageStart)–\(f.pageEnd)")
                        .font(.footnote).foregroundStyle(Color.roomInkSoft)
                }.multilineTextAlignment(.leading)
                Spacer(minLength:0)
                Image(systemName:"arrow.up.right").font(.footnote)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("reader.feature.\(book.slug).\(f.pageStart)")
    }

    private func stockistCards(_ list: [MagazineService.EntitySummary.Stockist]) -> some View {
        VStack(spacing: 8) { ForEach(list) { s in stockistCard(s) } }
    }
    private func stockistCard(_ s: MagazineService.EntitySummary.Stockist) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(s.boutique).font(.didot(18)).foregroundStyle(Color.roomInk)
            Text((s.levelLabel + (s.inventory > 0 ? " · \(s.inventory) pieces" : " · catalog arriving")).uppercased())
                .font(.avenir(9, .medium)).kerning(1).foregroundStyle(Color.roomInkFaint)
            if s.shoppable, let org = s.orgId {
                Button { Haptics.select(); onOpenBoutique(org, s.boutique) } label: {
                    Text("Browse the boutique").font(.avenir(10, .semibold)).kerning(0.8)
                        .foregroundStyle(Color.roomBackground)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color.roomInk, in: .capsule)
                }
                .buttonStyle(.plain).padding(.top, 2)
            } else {
                Text("Order or reserve through the L’Officiel concierge.")
                    .font(.avenir(11)).foregroundStyle(Color.roomInkSoft).padding(.top, 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.roomHairline, lineWidth: 1))
    }

    /// Real roles only, de-duped and display-ordered (drops the vision junk).
    private func cleanRoles(_ roles: [String]) -> [String] {
        var seen = Set<String>()
        return roles.filter { !Self.junkRoles.contains($0.lowercased()) && seen.insert($0.lowercased()).inserted }
            .sorted { (Self.roleRank.firstIndex(of: $0.lowercased()) ?? 99) < (Self.roleRank.firstIndex(of: $1.lowercased()) ?? 99) }
    }

    private func pieceRows(_ credits: [MagazineService.GarmentCredit]) -> some View {
        VStack(spacing: 0) { ForEach(credits) { c in pieceRow(c) } }
    }
    private func pieceRow(_ c: MagazineService.GarmentCredit) -> some View {
        Button { Haptics.select(); go(.piece(c)) } label: {
            HStack(spacing: 8) {
                VStack(alignment:.leading,spacing:3) {
                    Text(c.creditName).font(.body).foregroundStyle(Color.roomInk)
                    if let line = c.detail { Text(line).font(.subheadline).foregroundStyle(Color.roomInkSoft) }
                }
                Spacer(minLength:6)
                Text("p. \(c.printedPage)").font(.footnote).foregroundStyle(Color.roomInkSoft)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.roomInkFaint)
            }
            .contentShape(Rectangle()).padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    private var facePills: some View { flow(faces.map(\.self)) { facePill($0) } }
    private var brandPills: some View { flow(brands.map(\.self)) { brandPill($0) } }

    private func facePill(_ p: MagazineService.PersonTag) -> some View {
        Button { Haptics.select(); openEntity("person", p.name) } label: {
            HStack(spacing: 5) {
                if p.bbox != nil { Image(systemName: "smallcircle.filled.circle").font(.system(size: 9)).foregroundStyle(Color.roomRed) }
                Text(p.name).font(.avenir(12)).foregroundStyle(Color.roomInk)
            }
            .padding(.horizontal, 12).padding(.vertical, 7).glassEffect(.regular, in: .capsule)
        }
        .buttonStyle(.plain)
    }
    private func brandPill(_ b: MagazineService.BrandTag) -> some View {
        Button { Haptics.select(); openEntity("brand", b.name) } label: {
            Text(b.name).font(.avenir(12)).foregroundStyle(Color.roomInk)
                .padding(.horizontal, 12).padding(.vertical, 7).glassEffect(.regular, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    // Ranked-element wrappers for the top-three resting view.
    private struct RankedElement: Identifiable { let id: String; let view: AnyView }
    private func pieceElement(_ c: MagazineService.GarmentCredit) -> RankedElement {
        RankedElement(id: "p\(c.id)", view: AnyView(pieceRow(c)))
    }
    private func faceElement(_ p: MagazineService.PersonTag) -> RankedElement {
        RankedElement(id: "f\(p.id)", view: AnyView(
            Button { Haptics.select(); openEntity("person", p.name) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "person.crop.circle").font(.system(size: 13)).foregroundStyle(Color.roomRed)
                    Text(p.name).font(.avenir(14, .medium)).foregroundStyle(Color.roomInk)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.roomInkFaint)
                }
                .contentShape(Rectangle()).padding(.vertical, 5)
            }.buttonStyle(.plain)))
    }
    private func brandElement(_ b: MagazineService.BrandTag) -> RankedElement {
        RankedElement(id: "b\(b.id)", view: AnyView(
            Button { Haptics.select(); openEntity("brand", b.name) } label: {
                HStack(spacing: 6) {
                    Text(b.name.uppercased()).font(.avenir(11, .semibold)).kerning(1).foregroundStyle(Color.roomInk)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.roomInkFaint)
                }
                .contentShape(Rectangle()).padding(.vertical, 5)
            }.buttonStyle(.plain)))
    }

    // ─── Spread thumbnails ────────────────────────────────────────────────────

    private func spreadThumbs(for pages: [Int]) -> some View {
        let groups = spreadGroups(pages)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(groups) { g in
                    let onSpread = g.pages.contains { model.spreadPages.contains($0) }
                    Button { Haptics.select(); jump(to: g.anchor) } label: {
                        VStack(spacing: 4) {
                            pageThumb(issue,page:g.anchor,width:80)
                            // Avenir, not Didot: the HTF face ships OLDSTYLE
                            // figures whose descender digits read as superscript
                            // soup at 12pt ("PP.36–37" — owner: "hard to read").
                            Text(g.label).font(.caption).monospacedDigit()
                                .foregroundStyle(onSpread ? Color.roomRed : Color.roomInkFaint)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    // ─── Concierge affordance + footer ────────────────────────────────────────

    /// `.secondary` demotes the concierge to a quiet row: on the ad panel the
    /// brand's own depth is the subject, and a bordered full-width button was
    /// out-shouting it (tenet 2 — every element earns its slot, and only one
    /// element can be the loudest).
    enum Prominence { case primary, secondary }

    private func concierge(_ label: String, kind: String, subject: String,
                           prominence: Prominence = .primary) -> some View {
        Button { Haptics.select(); go(.inquiry(kind: kind, subject: subject)) } label: {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 12))
                Text(label).font(.avenir(12, .medium))
                if prominence == .secondary { Spacer(minLength: 0) }
            }
            .foregroundStyle(prominence == .primary ? Color.roomInk : Color.roomInkSoft)
            // Demoted in weight, NEVER in hit area — still a 44pt+ target.
            .frame(maxWidth: .infinity, minHeight: prominence == .primary ? 46 : 44,
                   alignment: prominence == .primary ? .center : .leading)
            .overlay {
                if prominence == .primary {
                    RoundedRectangle(cornerRadius: 12).stroke(Color.roomHairline, lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.top, 2)
    }

    // ─── THE BADGE CONTRACT ───────────────────────────────────────────────────
    //
    // "I will show you more. I will not take you away."
    //   — click-anxiety-and-trust.md §IV. The four properties that earn trust:
    //     PREDICTABLE      every badge in this dock behaves identically;
    //     REVERSIBLE       tap again collapses (the drawer's swipe-down still
    //                      works — the gesture that closes is never the gesture
    //                      that explores);
    //     ADDITIVE         the panel opens BENEATH the badge; the parent stays
    //                      on screen ("expansion augments context", ibid.);
    //     DEPTH INDICATION the count rides on the badge BEFORE the tap — the
    //                      "1991 · 847" preview that "forms the mental model
    //                      before the action" (ibid. "Depth Indication").
    // Tenet 1 (EVERYTHING IS A BUTTON): "never ship a static number." Each of
    //   these counts was previously dead text.
    // Tenet 7 (STRUCTURE BEFORE COLOR): no accent fill, no tint — structure and
    //   the 44pt rhythm carry it. "The absence of color IS the design"
    //   (01-foundations.md:171); the red on this panel stays data-only.
    // The glass is `.interactive()` because the measured audit showed plain
    //   Buttons under a non-interactive glassEffect register ZERO press feedback
    //   (mean |Δ| 0.30–1.15 vs 12.83 for interactive glass).
    /// Thin delegate to the shared `DepthBadge` (Theme.swift). The implementation
    /// moved so the island's drawer keeps the identical contract rather than
    /// growing a near-copy — predictability is the whole product
    /// (click-anxiety-and-trust.md §IV).
    @ViewBuilder
    private func depthBadge<C: View>(_ key: String, _ label: String, depth: String?,
                                     @ViewBuilder _ content: @escaping () -> C) -> some View {
        DepthBadge(key: key, label: label, depth: depth, openKey: $openBadge, content: content)
    }

    // The issue index is reached from the printed page. The selected list
    // uses the reader's one vertical scroll area and the same Back control.
    private func items(_ part:IssuePart) -> [MagazineService.IssueIndex.Entry] {
        switch part {
        case .brands: return model.index.brands
        case .people: return model.index.people
        case .pieces: return model.index.pieces
        }
    }

    private var indexName:String {
        let n=issue.issueNumber?.replacingOccurrences(of:"#",with:"")
        return n.map { "Issue " + $0 + " · Index" } ?? "Issue index"
    }

    @ViewBuilder private var footer:some View {
        if route == .spread && IssuePart.allCases.contains(where:{ !items($0).isEmpty }) {
            VStack(alignment:.leading,spacing:8) {
                Divider()
                Eyebrow(indexName,color:Color.roomInkSoft).padding(.top,10)
                indexChoices(nil)
            }
            .padding(.horizontal,Edition.margin)
        }
    }

    private func indexChoices(_ chosen:IssuePart?) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) : AnyLayout(HStackLayout(spacing:8))
        return layout {
            ForEach(IssuePart.allCases,id:\.self) { part in
                let count = items(part).count
                let selected = chosen == part
                if count > 0 {
                    Button {
                        Haptics.select()
                        model.visit(.index(part))
                    } label: {
                        ViewThatFits(in:.horizontal) {
                            HStack(alignment:.firstTextBaseline,spacing:6) {
                                Text("\(count)").monospacedDigit()
                                Text(part.rawValue)
                            }.fixedSize(horizontal:true,vertical:false)
                            VStack(spacing:3) {
                                Text("\(count)").monospacedDigit()
                                Text(part.rawValue)
                            }
                        }
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth:.infinity,minHeight:44)
                        .contentShape(Rectangle())
                        .foregroundStyle(selected ? Color.roomRed : Color.roomInk)
                        .overlay(alignment:.bottom) {
                            Rectangle().fill(selected ? Color.roomRed : Color.roomHairline).frame(height:1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(count) \(part.rawValue) in this issue")
                    .accessibilityIdentifier("reader.index."+part.rawValue.lowercased())
                    .accessibilityAddTraits(selected ? .isSelected:[])
                }
            }
        }
    }

    private func indexBody(_ part:IssuePart) -> some View {
        VStack(alignment:.leading,spacing:0) {
            indexChoices(part)
            ForEach(items(part)) { item in
                HStack(spacing:12) {
                    if part != .pieces {
                        Button {
                            Haptics.select()
                            openEntity(part == .brands ? "brand" : "person",item.name)
                        } label: {
                            Text(item.name).font(.body)
                                .frame(maxWidth:.infinity,minHeight:48,alignment:.leading)
                                .multilineTextAlignment(.leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("reader.entry."+item.id)
                    }
                    Button {
                        Haptics.select()
                        model.jump(to:item.page,single:true)
                    } label: {
                        HStack(spacing:12) {
                            if part == .pieces {
                                pageThumb(issue,page:item.page,width:48)
                                VStack(alignment:.leading,spacing:3) {
                                    Text(item.name).font(.body)
                                    if let line = item.description {
                                        Text(line).font(.subheadline).foregroundStyle(Color.roomInkSoft)
                                    }
                                }.multilineTextAlignment(.leading)
                                Spacer(minLength:0)
                            }
                            HStack(spacing:7) {
                                Text("p. \(item.page)").font(.subheadline).monospacedDigit()
                                Image(systemName:"arrow.up.right").font(.caption)
                            }.foregroundStyle(Color.roomRed).fixedSize()
                        }
                        .frame(minWidth:48,minHeight:48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.name + ", page \(item.page)")
                    .accessibilityIdentifier("reader.print.\(part.rawValue.lowercased())."+item.id)
                }
                .padding(.vertical,4)
                Divider()
            }
        }
    }

    // ─── Small primitives ─────────────────────────────────────────────────────

    @ViewBuilder
    private func section<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) { SectionLabel(label); content() }
    }
    private func detailLine(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k.uppercased()).font(.avenir(9, .medium)).kerning(0.8).foregroundStyle(Color.roomInkFaint)
            Spacer(minLength: 8)
            Text(v).font(.avenir(12)).foregroundStyle(Color.roomInk).multilineTextAlignment(.trailing)
        }
    }
    private func pill(_ text: String) -> some View {
        Text(text).font(.avenir(12)).foregroundStyle(Color.roomInk)
            .padding(.horizontal, 11).padding(.vertical, 6)
            .overlay(Capsule().stroke(Color.roomHairline, lineWidth: 1))
    }
    private func emptyLine(_ text: String) -> some View {
        Text(text).font(.avenir(13)).foregroundStyle(Color.roomInkSoft).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder
    private func structuralNote(_ kind: String) -> some View {
        emptyLine(kind == "masthead"
            ? "The people who made this issue — every credit drills where you stand."
            : "The issue’s own map — every story is drillable from here.")
    }

    /// The Contents (Sommaire) spread: render the issue's own map — every spine
    /// story as a drillable row (title + spread label + first credit), in page
    /// order. Tap turns the book to the story AND records the scene, so Back
    /// restores the contents (L13). This IS the printed TOC, made live — the old
    /// placeholder sentence promised "drillable" and delivered nothing.
    @ViewBuilder
    private var contentsBody: some View {
        // A reader's "Contents" is the STORIES — story + edito, page-ordered.
        // The scaffolding (cover, the Sommaire itself, masthead, ads) is spine
        // plumbing, not a destination a reader browses to (owner).
        let entries = model.stories
            .filter { ["story", "edito"].contains($0.kind) }
            .sorted { $0.pageStart < $1.pageStart }
        if entries.isEmpty {
            structuralNote("toc")   // spine not verified yet — keep the honest note
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text("The issue’s own map — tap any story to turn there.")
                    .font(.avenir(11)).foregroundStyle(Color.roomInkFaint)
                    .padding(.bottom, 6)
                ForEach(entries) { s in tocRow(s) }
            }
        }
    }

    private func tocRow(_ s: MagazineService.Story) -> some View {
        Button { Haptics.select(); jump(to: s.pageStart) } label: {
            HStack(spacing: 12) {
                // A story that says "pp. 56–57" shows the SPREAD — both pages,
                // side by side, the way the book actually opens (owner: "why
                // not show spreads makes no sense"). Single-page rows keep one.
                HStack(spacing: 1) {
                    CachedAsyncImage(url: MagazineService.pageRenderURL(slug: issue.slug, page: s.pageStart, width: 160)) { img in
                        img.resizable().scaledToFill()
                    } placeholder: { Color.roomHairline }
                    .frame(width: 44, height: 58)
                    .clipped()
                    if s.pageEnd > s.pageStart {
                        CachedAsyncImage(url: MagazineService.pageRenderURL(slug: issue.slug, page: s.pageStart + 1, width: 160)) { img in
                            img.resizable().scaledToFill()
                        } placeholder: { Color.roomHairline }
                        .frame(width: 44, height: 58)
                        .clipped()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.roomHairline, lineWidth: 1))

                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title?.isEmpty == false ? s.title! : s.kindLabel)
                        .font(.didot(17)).foregroundStyle(Color.roomInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(MagazineService.spreadLabel(s.pageStart, pageCount: issue.pageCount))
                        .font(.avenir(10, .medium)).foregroundStyle(Color.roomInkFaint)
                    if let by = s.credits.first {
                        Text("\(by.label) \(by.name)").font(.avenir(10)).foregroundStyle(Color.roomInkSoft).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.roomInkFaint)
            }
            .contentShape(Rectangle()).padding(.vertical, 8)
        }
        .buttonStyle(.plain)
    }

    // ─── Derived data ─────────────────────────────────────────────────────────

    private var faces: [MagazineService.PersonTag] {
        var seen = Set<String>()
        return entities.people.filter { $0.isFace && seen.insert($0.name.lowercased()).inserted }
    }
    private var brands: [MagazineService.BrandTag] {
        var seen = Set<String>()
        return entities.brands.filter { seen.insert($0.name.lowercased()).inserted }
    }
    /// Pages across the issue where the entity appears IN IMAGE (not credit-line
    /// mentions — that's what wrongly put ad pages in a subject's strip).
    private var entityImagePagesInIssue: [Int] {
        guard case .entity(let kind, let name) = route else { return [] }
        let key = name.lowercased()
        return model.entities.compactMap { (n, e) in
            let hit = kind == "brand"
                ? e.brands.contains { $0.name.lowercased() == key }
                : e.people.contains { $0.isFace && $0.name.lowercased() == key }
            return hit ? n : nil
        }.sorted()
    }

    private static let junkRoles: Set<String> = [
        "str", "unknown", "person", "cover", "cover star", "n/a", "model", "mannequin",
        "brand representative", "fashion brand", "subject",
    ]
    private static let roleRank = ["photographer", "stylist", "creative director", "art director",
                                   "designer", "writer", "author", "editor", "illustrator"]
    private func primaryRole(_ e: MagazineService.EntitySummary) -> String? {
        // A person who IS a brand (has a boutique) is defined by the brand, not a
        // scraped credit role — never crown a cover star "Photographer".
        if !e.stockists.isEmpty { return nil }
        let clean = e.roles.filter { !Self.junkRoles.contains($0.lowercased()) }
        return clean.min { a, b in
            let ra = Self.roleRank.firstIndex(of: a.lowercased()) ?? Int.max
            let rb = Self.roleRank.firstIndex(of: b.lowercased()) ?? Int.max
            return ra != rb ? ra < rb : a < b
        }
    }
    private func footprintLine(_ e: MagazineService.EntitySummary) -> String {
        var parts = [pluralize(e.total, "appearance"), pluralize(e.issues, "issue")]
        if let c = e.category { parts.append(c) }
        if let r = primaryRole(e) { parts.append(r) }
        return parts.joined(separator: " · ")
    }
    private func pluralize(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
    private func pieceSubject(_ c: MagazineService.GarmentCredit) -> String {
        [c.creditName,c.detail,"p. \(c.printedPage)"].compactMap { $0 }.joined(separator:" · ")
    }

    // ─── Actions / data ───────────────────────────────────────────────────────

    private func go(_ dest: DockRoute) { model.visit(dest) }
    private func jump(to page: Int) { model.jump(to:page) }
    private func openEntity(_ kind: String, _ name: String?) {
        guard let name, !name.isEmpty else { return }
        go(.entity(kind: kind, name: name))
    }
    private func loadRouteData() async {
        guard case .entity(let kind, let name) = route else { return }
        let key = route.key
        guard model.summaries[key] == nil else { return }
        entityLoading = true
        defer { entityLoading = false }
        let summary = try? await MagazineService.entitySummary(type:kind,name:name)
        if !Task.isCancelled { model.summaries[key] = summary }
    }

    private struct SpreadGroup: Identifiable { let anchor: Int; let label: String; var pages: [Int]; var id: Int { anchor } }
    private func spreadGroups(_ pages: [Int]) -> [SpreadGroup] {
        var m: [Int: SpreadGroup] = [:]
        for n in pages.sorted() {
            let anchor = MagazineService.spreadOf(n)[0]
            if m[anchor] == nil {
                m[anchor] = SpreadGroup(anchor: anchor, label: MagazineService.spreadLabel(n, pageCount: issue.pageCount), pages: [])
            }
            m[anchor]?.pages.append(n)
        }
        return m.values.sorted { $0.anchor < $1.anchor }
    }
}

// ─── Wrapping flow row ───────────────────────────────────────────────────────

private struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxW && x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
        return CGSize(width: maxW == .infinity ? x : maxW, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxW = bounds.width
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxW && x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}
extension AnalystDock {
    fileprivate func flow<Data: RandomAccessCollection, Content: View>(
        _ data: Data, @ViewBuilder _ content: @escaping (Data.Element) -> Content
    ) -> some View where Data.Element: Hashable {
        FlowLayout(spacing: 8) { ForEach(Array(data), id: \.self) { content($0) } }
    }
}

// ─── One look, blown up: honest price + a purchase path (order / shop / ask) ──

private struct PieceDetail: View {
    let issue: MagazineService.Issue
    let page: Int
    let credit: MagazineService.GarmentCredit
    let photograph: Int
    let pageText: String?
    var onMatch: (MagazineService.Appearance) -> Void
    var onRead: () -> Void
    var onPhoto: () -> Void
    var onBrand: () -> Void
    var onEnquire: () -> Void
    var onShop: (MagazineService.ShopLink) -> Void = { _ in }

    @ObservedObject private var closet = Closet.shared
    @State private var confirming = false
    @State private var ordering = false
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let url = credit.packshot.flatMap(URL.init(string:)) {
                CachedAsyncImage(url:url) { image in
                    image.resizable().scaledToFit().frame(maxHeight:260)
                } placeholder: { EmptyView() }
            }
            if let brand = credit.brand {
                Button { Haptics.select(); onBrand() } label: {
                    HStack(spacing:12) {
                        BrandMark(brand:brand,size:38)
                        Text(brand).font(Edition.title)
                        Spacer(minLength:0)
                        Image(systemName:"chevron.right").font(.footnote)
                    }.frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("piece.brand")
            }
            if credit.brand == nil { Text(credit.creditName).font(Edition.title) }
            if let detail = credit.choiceDetail { Text(detail).font(.body) }
            if let quote = credit.citation {
                Text(quote).font(.subheadline).foregroundStyle(Color.roomInkSoft)
                    .accessibilityIdentifier("piece.credit")
            } else if credit.imageOnly {
                Text("Image annotation · p. \(page)").font(.footnote).foregroundStyle(Color.roomInkSoft)
                // Include the complete short caption as page context. A
                // shared page never promotes a tag to a verified credit.
                if let text = pageText?.trimmingCharacters(in:.whitespacesAndNewlines),
                   !text.isEmpty, text.count <= 480 {
                    VStack(alignment:.leading,spacing:6) {
                        Eyebrow("Page text · p. \(page)")
                        Text(text).font(.subheadline).textSelection(.enabled)
                            .accessibilityIdentifier("piece.pageText")
                    }
                }
            }
            if let reference = credit.reference {
                RunwayComparison(reference:reference,issue:issue,page:photograph,onRead:onPhoto)
            } else {
                Text("No runway match on file.").font(.footnote).foregroundStyle(Color.roomInkSoft)
            }
            if credit.reference == nil {
                Button(action:onPhoto) {
                    CachedAsyncImage(url:MagazineService.pageURL(slug:issue.slug,page:photograph)) { image in
                        image.resizable().scaledToFit()
                    } placeholder: { Color.roomHairline.frame(height:270) }
                }.buttonStyle(.plain).accessibilityLabel("View photograph · p. \(photograph)")
            }
            Button { Haptics.select(); onRead() } label: {
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        Text(credit.imageOnly ? "View photograph · p. \(page)" : "View printed credit · p. \(page)").font(.subheadline)
                        Spacer()
                        Image(systemName:"arrow.up.right")
                    }.frame(minHeight:44)
                }.foregroundStyle(Color.roomInk).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("reader.piece.page")
            if MagazineService.canCompare(credit) {
                OtherCredits(credit:credit,issue:issue,open:onMatch).id(credit.id)
            }
            // The exact piece — real products in a house-run boutique (the closed
            // loop). Leads over the "on request" facade because it's concrete.
            if !credit.shop.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel("The exact piece — shop it")
                    ForEach(credit.shop) { link in
                        Button { Haptics.select(); onShop(link) } label: { shopRow(link) }.buttonStyle(.plain)
                    }
                }
            }
            Divider()
            let existing = closet.items.first {
                $0.slug == issue.slug && $0.page == photograph && $0.brand == credit.brand &&
                    $0.product == (credit.product ?? credit.category ?? "Look")
            }
            GlassEffectContainer(spacing:12) {
                HStack(spacing:12) {
                    Button {
                        Haptics.select()
                        if let existing { closet.remove(existing) }
                        else { closet.save(credit,issue:issue,page:photograph) }
                    } label: {
                        Label(existing == nil ? "Save" : "Saved",systemImage:existing == nil ? "bookmark" : "bookmark.fill")
                            .frame(maxWidth:.infinity,minHeight:44)
                    }
                    .accessibilityLabel(existing == nil ? "Save to Closet" : "Remove from Closet")
                    Button { Haptics.select(); onEnquire() } label: {
                        Label("Ask",systemImage:"bubble.left")
                            .frame(maxWidth:.infinity,minHeight:44)
                    }
                    .accessibilityLabel("Ask about this piece")
                }
                .buttonStyle(.glass)
            }
            Button { confirming = true } label: {
                HStack {
                    if ordering { ProgressView() }
                    Text(result ?? "Request sourcing").font(.subheadline)
                    Spacer()
                    if result == nil { Image(systemName:"chevron.right").font(.caption) }
                }.frame(minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(ordering || (result != nil && result != "Try again"))
            .confirmationDialog("Send this piece and its print reference to L’Officiel?",isPresented:$confirming,titleVisibility:.visible) {
                Button("Send sourcing request") { placeOrder() }
                Button("Cancel",role:.cancel) {}
            } message: {
                Text("The concierge will need to check size, price and availability.")
            }
        }
    }

    /// One real product row: packshot + name + "€price · in the boutique". Tap
    /// opens the native in-app boutique (never leaves the book — L1), no ↗.
    private func shopRow(_ link: MagazineService.ShopLink) -> some View {
        HStack(spacing: 12) {
            CachedAsyncImage(url: link.image.flatMap { URL(string: $0) }) { img in
                img.resizable().scaledToFill()
            } placeholder: { Color.roomHairline }
            .frame(width:52,height:66).clipped()
            VStack(alignment: .leading, spacing: 3) {
                Text(link.productName).font(.avenir(14, .medium)).foregroundStyle(Color.roomInk)
                    .fixedSize(horizontal: false, vertical: true).lineLimit(2)
                Text(priceLine(link)).font(.avenir(12)).foregroundStyle(Color.roomRed)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.roomInkFaint)
        }
        .contentShape(Rectangle()).padding(.vertical, 6)
    }
    private func priceLine(_ link: MagazineService.ShopLink) -> String {
        let sym = link.currency == "EUR" ? "€" : (link.currency == "USD" ? "$" : "\(link.currency) ")
        let price = link.price.map { "\(sym)\(Int($0.rounded()))" } ?? "price on request"
        return "\(price) · in the boutique"
    }
    private func placeOrder() {
        ordering = true
        let look = [credit.brand, credit.product].compactMap { $0 }.joined(separator: " ")
        let brief = ConciergeService.Brief(needs: ["shopping"], guests: nil, arrival: nil, departure: nil,
                                           budget_weekly: nil, notes: "MAGAZINE ORDER — \(issue.title) p.\(page): \(look)")
        Task {
            do {
                let res = try await ConciergeService.assemble(brief)
                LocalBriefStore.shared.rememberRequest(quoteId: res.quote.id, label: "\(look) · \(issue.brandName)")
                result = "With the house — \(res.quote.id.prefix(8))"; Haptics.commit()
            } catch { Haptics.reject(); result = "Try again" }
            ordering = false
        }
    }
}

