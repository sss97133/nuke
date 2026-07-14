// AnalystDock.swift — the instrument the spread speaks through.
//
// The spread is the atom; opening the dock detonates it into everything the
// system knows — its story, the faces in frame, the pieces, the brands, and
// where to buy them in the territory. The dock is PLASTIC: it reshapes to what
// the spread IS (editorial → looks + faces; ad → brand portal; masthead → the
// team) and RECALCS on every page turn because it reads ReaderModel live.
//
// Every datum is a portal, and drilling NEVER leaves the book: a page chip
// flips the reader in place, a brand/person drills IN THE DOCK (footprint +
// where to shop it), a piece opens its detail + the concierge order path. This
// is a verbatim behavioral mirror of the web reader's data dock (Flipbook.tsx).
//
// The same view fills two vessels: a bottom sheet on a portrait phone and a
// fixed side-rail in the landscape margin — the instrument in the wings.

import SwiftUI

// ─── Where the dock is pointed right now ─────────────────────────────────────

enum DockRoute: Hashable {
    case spread
    case story
    case entity(kind: String, name: String)   // "brand" | "person"
    case piece(MagazineService.GarmentCredit)

    var key: String {
        switch self {
        case .spread: return "spread"
        case .story: return "story"
        case .entity(let k, let n): return "entity:\(k):\(n)"
        case .piece(let c): return "piece:\(c.id)"
        }
    }
}

struct AnalystDock: View {
    @ObservedObject var model: ReaderModel
    /// Rail mode drops the grabber affordance and lets the header sit flush.
    var rail: Bool = false

    @State private var route: DockRoute = .spread
    @State private var entity: MagazineService.EntitySummary?
    @State private var entityLoading = false

    private var issue: MagazineService.Issue { model.issue }
    private var entities: MagazineService.PageEntities { model.spreadEntities }
    private var story: MagazineService.Story? { model.currentStory }
    private var section: MagazineService.Story? { model.currentSection }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, rail ? 18 : 12)
                .padding(.bottom, 12)
            Divider().overlay(Color.roomHairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    routeBody
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            footer
        }
        // Turning the page while drilled snaps back to the fresh spread.
        .onChange(of: model.page) { _, _ in if route != .spread { route = .spread } }
        .task(id: route.key) { await loadEntityIfNeeded() }
    }

    // ─── Header — the story spine speaks, with back/close controls ───────────

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Eyebrow(headerEyebrow)
                Text(headerTitle)
                    .font(.didot(26)).foregroundStyle(Color.roomInk)
                    .fixedSize(horizontal: false, vertical: true)
                if route == .spread, let byline = storyByline {
                    Text(byline).font(.avenir(11)).foregroundStyle(Color.roomInkSoft).padding(.top, 1)
                }
            }
            Spacer(minLength: 4)
            if route != .spread {
                Button {
                    Haptics.select(); route = .spread
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text("Spread").font(.avenir(11, .medium))
                    }
                    .foregroundStyle(Color.roomInk)
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .glassEffect(.regular, in: .capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var headerEyebrow: String {
        switch route {
        case .spread: return section?.kindLabel ?? "On this spread"
        case .story: return "The story · pp. \(story?.pageStart ?? 0)–\(story?.pageEnd ?? 0)"
        case .entity(let kind, _): return kind
        case .piece: return "The piece"
        }
    }
    private var headerTitle: String {
        switch route {
        case .spread:
            if let t = story?.title, !t.isEmpty { return t }
            return section?.kindLabel ?? issue.brandName
        case .story: return story?.title ?? "Untitled"
        case .entity(_, let name): return name
        case .piece(let c): return c.product ?? c.category ?? "Look"
        }
    }
    private var storyByline: String? {
        guard let credits = story?.credits, !credits.isEmpty else { return nil }
        return credits.prefix(3).map { "\($0.label) \($0.name)" }.joined(separator: " · ")
    }

    // ─── The body reshapes to the route ──────────────────────────────────────

    @ViewBuilder
    private var routeBody: some View {
        switch route {
        case .spread: spreadBody
        case .story:  storyBody
        case .entity: entityBody
        case .piece(let c): PieceDetail(issue: issue, page: model.page, credit: c) { openEntity("brand", c.brand) }
        }
    }

    // ─── Spread: plastic to what the spread is ───────────────────────────────

    @ViewBuilder
    private var spreadBody: some View {
        if let s = story {                                    // editorial matter
            if s.pages.count > 1 { spineChips(for: s) }
            if !faces.isEmpty { section("In the picture") { facePills } }
            if !entities.credits.isEmpty { section("The pieces") { pieceRows } }
            if !brands.isEmpty { section("Brands") { brandPills } }
            Button { Haptics.select(); route = .story } label: {
                Label("The story — credits & spreads", systemImage: "text.alignleft")
                    .font(.avenir(12, .medium)).foregroundStyle(Color.roomRed)
            }
            .buttonStyle(.plain).padding(.top, 2)
        } else if section?.kind == "ad" {                     // an ad is a brand portal
            if brands.isEmpty {
                emptyLine("Advertisement — brand not identified yet.")
            } else {
                section("Whose page is this") {
                    brandPills
                    Text("Tap the brand — footprint, every page, where to shop it.")
                        .font(.avenir(10)).foregroundStyle(Color.roomInkFaint).padding(.top, 4)
                }
                if !entities.credits.isEmpty { section("The pieces") { pieceRows } }
            }
        } else if let kind = section?.kind, kind == "masthead" || kind == "toc" {
            structuralNote(kind)
        } else {                                              // plain spread
            if entities.credits.isEmpty && brands.isEmpty && faces.isEmpty {
                emptyLine(section == nil
                    ? "The analyst hasn’t read this spread yet."
                    : "Nothing tagged on these pages yet.")
            }
            if !entities.credits.isEmpty { section("The pieces") { pieceRows } }
            if !faces.isEmpty { section("In the picture") { facePills } }
            if !brands.isEmpty { section("Brands") { brandPills } }
        }
    }

    // ─── Story: credits + every spread ───────────────────────────────────────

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

    // ─── Entity drill: footprint + where to shop it, in place ────────────────

    @ViewBuilder
    private var entityBody: some View {
        // The person leads with their FACE — verified crops from the pages.
        if let e = entity, !e.faces.isEmpty { faceStrip(e.faces) }

        // Footprint line
        Group {
            if entityLoading && entity == nil {
                HStack(spacing: 8) { ProgressView().tint(Color.roomInkSoft)
                    Text("Reading the archive…").font(.avenir(12)).foregroundStyle(Color.roomInkSoft) }
            } else if let e = entity, e.total > 0 {
                Text(footprintLine(e)).font(.avenir(12)).foregroundStyle(Color.roomInkSoft)
            } else {
                Text("No footprint recorded yet.").font(.avenir(12)).foregroundStyle(Color.roomInkFaint)
            }
        }

        // In this issue — this entity's spreads as thumbnails, tap to flip
        let mine = entityPagesInIssue
        if !mine.isEmpty {
            section("In this issue") {
                spreadThumbs(for: mine)
                Text("Tap a spread — the book turns to it.")
                    .font(.avenir(10)).foregroundStyle(Color.roomInkFaint).padding(.top, 2)
            }
        }

        if let e = entity, !e.stockists.isEmpty {
            section("Shop it in St Barth") {
                VStack(spacing: 8) {
                    ForEach(e.stockists) { s in stockistCard(s) }
                }
            }
        }

        if let e = entity, !e.alongside.isEmpty {
            section("Appears alongside") {
                flow(e.alongside) { name in
                    Button { Haptics.select(); openEntity("brand", name) } label: { pill(name) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    /// The face(s): the lead crop large next to nothing (the name is in the
    /// header), then a small strip if the archive holds several. Tapping a crop
    /// turns the book to the page it was cut from.
    private func faceStrip(_ faces: [MagazineService.EntitySummary.Face]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(faces.prefix(12))) { f in
                    Button { Haptics.select(); model.flip(to: f.page) } label: {
                        CachedAsyncImage(url: NukeImage.thumb(f.url, width: 200)) { img in
                            img.resizable().scaledToFill()
                        } placeholder: { Color.roomHairline }
                        .frame(width: 76, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.roomHairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func stockistCard(_ s: MagazineService.EntitySummary.Stockist) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(s.boutique).font(.didot(18)).foregroundStyle(Color.roomInk)
            Text((s.levelLabel + (s.inventory > 0 ? " · \(s.inventory) pieces" : " · catalog arriving")).uppercased())
                .font(.avenir(9, .medium)).kerning(1).foregroundStyle(Color.roomInkFaint)
            if s.shoppable, let org = s.orgId, let url = URL(string: "\(MagazineService.webBase)/read/shop/\(org)") {
                Link(destination: url) {
                    Text("Browse the boutique").font(.avenir(10, .semibold)).kerning(0.8)
                        .foregroundStyle(Color.roomBackground)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color.roomInk, in: .capsule)
                }
                .padding(.top, 2)
            } else {
                Text("Order or reserve through the L’Officiel concierge.")
                    .font(.avenir(11)).foregroundStyle(Color.roomInkSoft).padding(.top, 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.roomHairline, lineWidth: 1))
    }

    // ─── Reusable rows / pills ───────────────────────────────────────────────

    private var pieceRows: some View {
        VStack(spacing: 0) {
            ForEach(entities.credits) { c in
                Button { Haptics.select(); route = .piece(c) } label: {
                    HStack(spacing: 8) {
                        Rectangle().fill(Color.roomRed.opacity(0.6)).frame(width: 2, height: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.product ?? c.category ?? "Look")
                                .font(.avenir(14, .medium)).foregroundStyle(Color.roomInk)
                            if let brand = c.brand {
                                Text(brand.uppercased()).font(.avenir(9, .semibold)).kerning(1)
                                    .foregroundStyle(Color.roomInkFaint)
                            }
                        }
                        Spacer(minLength: 6)
                        Text("the piece").font(.avenir(9, .medium)).foregroundStyle(Color.roomRed)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.roomInkFaint)
                    }
                    .contentShape(Rectangle()).padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var facePills: some View {
        flow(faces.map(\.self)) { p in
            Button { Haptics.select(); openEntity("person", p.name) } label: {
                HStack(spacing: 5) {
                    if p.bbox != nil { Image(systemName: "smallcircle.filled.circle").font(.system(size: 9)).foregroundStyle(Color.roomRed) }
                    Text(p.name).font(.avenir(12)).foregroundStyle(Color.roomInk)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glassEffect(.regular, in: .capsule)
            }
            .buttonStyle(.plain)
        }
    }

    private var brandPills: some View {
        flow(brands.map(\.self)) { b in
            Button { Haptics.select(); openEntity("brand", b.name) } label: {
                Text(b.name).font(.avenir(12)).foregroundStyle(Color.roomInk)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .glassEffect(.regular, in: .capsule)
            }
            .buttonStyle(.plain)
        }
    }

    // ─── Spread thumbnails: a visual index of spreads, tap flips the book ────

    private func spineChips(for s: MagazineService.Story) -> some View {
        spreadThumbs(for: s.pages)
    }

    /// A horizontal strip of small page images (one per spread), each captioned
    /// "pp. X–Y" beneath — a visual index, not a text list. Tap turns the book.
    private func spreadThumbs(for pages: [Int]) -> some View {
        let groups = spreadGroups(pages)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(groups) { g in
                    let onSpread = g.pages.contains { model.spreadPages.contains($0) }
                    Button { Haptics.select(); model.flip(to: g.anchor) } label: {
                        VStack(spacing: 4) {
                            CachedAsyncImage(url: MagazineService.pageRenderURL(slug: issue.slug, page: g.anchor, width: 160)) { img in
                                img.resizable().scaledToFill()
                            } placeholder: { Color.roomHairline }
                            .frame(width: 52, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5)
                                .stroke(onSpread ? Color.roomRed : Color.roomHairline, lineWidth: onSpread ? 2 : 1))
                            Text(g.label).font(.avenir(9, .medium)).monospacedDigit()
                                .foregroundStyle(onSpread ? Color.roomRed : Color.roomInkFaint)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    // ─── Footer: the issue at a glance ───────────────────────────────────────

    @ViewBuilder
    private var footer: some View {
        let t = model.totals
        if t.brands + t.people + t.credits > 0 {
            Divider().overlay(Color.roomHairline)
            Text("Across the issue · \(t.brands) brands · \(t.people) people · \(t.credits) credits".uppercased())
                .font(.avenir(9, .medium)).kerning(0.8).foregroundStyle(Color.roomInkFaint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 11)
        }
    }

    // ─── Small building blocks ───────────────────────────────────────────────

    @ViewBuilder
    private func section<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionLabel(label)
            content()
        }
    }

    private func pill(_ text: String) -> some View {
        Text(text).font(.avenir(12)).foregroundStyle(Color.roomInk)
            .padding(.horizontal, 11).padding(.vertical, 6)
            .overlay(Capsule().stroke(Color.roomHairline, lineWidth: 1))
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text).font(.avenir(13)).foregroundStyle(Color.roomInkSoft)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func structuralNote(_ kind: String) -> some View {
        if kind == "masthead" {
            emptyLine("The people who made this issue — every credit drills where you stand.")
        } else {
            emptyLine("The issue’s own map — every story is drillable from here.")
        }
    }

    // ─── Derived data ────────────────────────────────────────────────────────

    private var faces: [MagazineService.PersonTag] {
        var seen = Set<String>()
        return entities.people.filter { $0.isFace && seen.insert($0.name.lowercased()).inserted }
    }
    private var brands: [MagazineService.BrandTag] {
        var seen = Set<String>()
        return entities.brands.filter { seen.insert($0.name.lowercased()).inserted }
    }

    /// Pages across the WHOLE issue where the drilled entity appears — grouped
    /// into spreads for the "In this issue" chip row.
    private var entityPagesInIssue: [Int] {
        guard case .entity(let kind, let name) = route else { return [] }
        let key = name.lowercased()
        var pages: [Int] = []
        for (n, e) in model.entities {
            let hit = kind == "brand"
                ? e.brands.contains { $0.name.lowercased() == key }
                : e.people.contains { $0.name.lowercased() == key }
            if hit { pages.append(n) }
        }
        return pages.sorted()
    }

    /// Roles the model over-emits or that aren't a professional identity.
    private static let junkRoles: Set<String> = ["str", "unknown", "person", "cover", "n/a", "model", "mannequin"]
    /// Byline authority — the one role worth surfacing when several are claimed.
    private static let roleRank = ["photographer", "stylist", "creative director", "art director",
                                   "designer", "writer", "author", "editor", "illustrator"]

    /// One meaningful role, junk filtered — roles arrive display-formatted.
    private func primaryRole(_ roles: [String]) -> String? {
        let clean = roles.filter { !Self.junkRoles.contains($0.lowercased()) }
        return clean.min { a, b in
            let ra = Self.roleRank.firstIndex(of: a.lowercased()) ?? Int.max
            let rb = Self.roleRank.firstIndex(of: b.lowercased()) ?? Int.max
            return ra != rb ? ra < rb : a < b
        }
    }

    private func footprintLine(_ e: MagazineService.EntitySummary) -> String {
        var parts = [pluralize(e.total, "appearance"), pluralize(e.issues, "issue")]
        if let c = e.category { parts.append(c) }
        if let r = primaryRole(e.roles) { parts.append(r) }
        return parts.joined(separator: " · ")
    }

    private func pluralize(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

    // ─── Actions ─────────────────────────────────────────────────────────────

    private func openEntity(_ kind: String, _ name: String?) {
        guard let name, !name.isEmpty else { return }
        entity = nil
        route = .entity(kind: kind, name: name)
    }

    private func loadEntityIfNeeded() async {
        guard case .entity(let kind, let name) = route else { return }
        if entity?.name.lowercased() == name.lowercased() { return }
        entityLoading = true; defer { entityLoading = false }
        entity = try? await MagazineService.entitySummary(type: kind, name: name)
    }

    // ─── Spread grouping (mirror of web groupIntoSpreads) ────────────────────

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

// ─── A wrapping flow row — chips that breathe on the 8pt grid ────────────────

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
    /// A wrapping row of chips built from a collection.
    fileprivate func flow<Data: RandomAccessCollection, Content: View>(
        _ data: Data, @ViewBuilder _ content: @escaping (Data.Element) -> Content
    ) -> some View where Data.Element: Hashable {
        FlowLayout(spacing: 8) {
            ForEach(Array(data), id: \.self) { content($0) }
        }
    }
    fileprivate func flow<Data: RandomAccessCollection, ID: Hashable, Content: View>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder _ content: @escaping (Data.Element) -> Content
    ) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(Array(data), id: id) { content($0) }
        }
    }
}

// ─── One look, blown up: name / brand / price(honest) + the order path ───────

private struct PieceDetail: View {
    let issue: MagazineService.Issue
    let page: Int
    let credit: MagazineService.GarmentCredit
    var onBrand: () -> Void

    @State private var ordering = false
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                if let brand = credit.brand {
                    Button { Haptics.select(); onBrand() } label: {
                        Text(brand.uppercased()).font(.avenir(11, .semibold)).kerning(1.4)
                            .foregroundStyle(Color.roomRed)
                    }
                    .buttonStyle(.plain)
                }
                Text(credit.product ?? credit.category ?? "Look")
                    .font(.didot(26)).foregroundStyle(Color.roomInk)
                if let cat = credit.category {
                    Text(cat.capitalized).font(.avenir(12)).foregroundStyle(Color.roomInkSoft)
                }
            }

            // Commerce facts land here when they exist; until then, honest absence.
            VStack(spacing: 0) {
                RootedValueView(label: "price", value: "on request", status: .facade)
                RootedValueView(label: "size", value: "on request", status: .facade)
                RootedValueView(label: "availability", value: "sourcing…", status: .pending)
            }

            Button { placeOrder() } label: {
                Group {
                    if ordering { ProgressView().tint(Color.roomBackground) }
                    else { Text(result ?? "Order — brought by your concierge") }
                }
                .font(.avenir(15, .semibold)).foregroundStyle(Color.roomBackground)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.roomRed, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(ordering || result != nil)

            HStack(spacing: 8) {
                secondary("Save", "bookmark") {
                    Haptics.select(); ClientComprehension.note("saved", credit.product ?? "look", detail: credit.brand ?? "")
                }
                secondary("Closet", "square.grid.2x2") {
                    Haptics.commit(); ClientComprehension.note("closet", credit.product ?? "look", detail: issue.title)
                }
            }
        }
    }

    private func secondary(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 15))
                Text(title).font(.avenir(9, .medium))
            }
            .foregroundStyle(Color.roomInk)
            .frame(maxWidth: .infinity, minHeight: 48)
            .glassEffect(.regular, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func placeOrder() {
        ordering = true
        let look = [credit.brand, credit.product].compactMap { $0 }.joined(separator: " ")
        let brief = ConciergeService.Brief(
            needs: ["shopping"], guests: nil, arrival: nil, departure: nil, budget_weekly: nil,
            notes: "MAGAZINE ORDER — \(issue.title) p.\(page): \(look)")
        Task {
            do {
                let res = try await ConciergeService.assemble(brief)
                LocalBriefStore.shared.rememberRequest(quoteId: res.quote.id, label: "\(look) · \(issue.brandName)")
                ClientComprehension.note("ordered", look, detail: issue.title)
                result = "With the house — \(res.quote.id.prefix(8))"
                Haptics.commit()
            } catch {
                Haptics.reject(); result = "Try again"
            }
            ordering = false
        }
    }
}
