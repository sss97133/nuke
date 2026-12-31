// ExploreBrowseGrid.swift — Browse pinches. Owner, 2026-12-04: "the browser i should be able to pinch and squeeze
// to have more visible on the screen".
//
// One across is the pager card exactly as it was. A squeeze steps to two across, then three, as far as the screen
// holds cards no smaller than the smallest size a card has been drawn and checked at (card_density_steps.
// proven_min_pt_per_mm, built-in copy until the table answers). A spread steps back. The card under the fingers is
// brought back to the middle of the screen after the grid reflows. What a small card prints is not decided here:
// each frame prints the zones card_density_steps allows at the size it is drawn (CardDoctrine).
//
// A grid cell is the printed card with its cover photo, and one tap opens the car. It has no pager, no action row
// and no reel read, so a screen of cells costs the two batched card reads (foil, face) and one thumbnail each.

import SwiftUI

// MARK: The ladder

enum ExploreBrowseDensity {
    /// How many cards across the owner last chose (1 = the pager card).
    static let key = "exploreBrowseColumns"
    /// The gap between cards in the grid, and the grid's side margin.
    static let gap: CGFloat = NukeSpace.sm
    /// A pinch steps once it has squeezed or spread this far: the search grid's thresholds (ExploreSearchResultGrid).
    static let squeeze: CGFloat = 0.8
    static let spread: CGFloat = 1.25
    /// The printed card's width in millimetres (TradingCard draws in these units).
    static let cardMM: CGFloat = 63

    /// A fixture UI test relaunches the same simulator, and a two across stored there (a pinch by hand, or an earlier
    /// test) would hand a one-across test the grid. A fixture run starts one across unless its own launch arguments
    /// set the count ("-exploreBrowseColumns 2"). Called from the app's init, before the feed reads the choice.
    static func startFixtureRunOneAcross(fixtureRun: Bool, defaults: UserDefaults = .standard) {
        guard fixtureRun, defaults.volatileDomain(forName: UserDefaults.argumentDomain)[key] == nil else { return }
        defaults.removeObject(forKey: key)
    }

    /// The width of one card when `columns` share a scroll `width` points wide.
    static func cellWidth(width: CGFloat, columns: Int) -> CGFloat {
        let n = CGFloat(max(columns, 1))
        return max(0, (width - (n + 1) * gap) / n)
    }

    /// The most cards across that `width` holds while each is drawn at `floor` points per card millimetre or more.
    /// Two across is always offered, so the pinch does something on every phone (a 375 pt screen draws two across
    /// 3% under the floor).
    static func maxColumns(width: CGFloat, floor: CGFloat) -> Int {
        guard width > 0, floor > 0 else { return 2 }
        return max(2, Int(((width - gap) / (floor * cardMM + gap)).rounded(.down)))
    }

    /// The stored choice, held inside what this screen offers (a rotation can take columns away).
    static func columns(stored: Int, width: CGFloat, floor: CGFloat) -> Int {
        min(max(stored, 1), maxColumns(width: width, floor: floor))
    }

    /// One pinch moves one step: a squeeze adds a column, a spread takes one away.
    static func step(from columns: Int, magnification: CGFloat, max: Int) -> Int {
        if magnification <= squeeze { return min(columns + 1, Swift.max(max, 1)) }
        if magnification >= spread { return Swift.max(columns - 1, 1) }
        return columns
    }

    /// The bar button walks the same ladder without a gesture, and wraps back to one across.
    static func next(after columns: Int, max: Int) -> Int { columns >= max ? 1 : columns + 1 }

    /// The feed cut into rows of `columns` cards. A card in `breaks` starts a row (the card that opens a cabinet:
    /// its plate runs the grid's width above that row), so the row before it, and the last row, may be short.
    static func rows(count: Int, columns: Int, breaks: Set<Int> = []) -> [Range<Int>] {
        let n = Swift.max(columns, 1)
        var out: [Range<Int>] = []
        var start = 0
        for i in 0..<Swift.max(count, 0) where i > start && (i - start == n || breaks.contains(i)) {
            out.append(start..<i)
            start = i
        }
        if start < count { out.append(start..<count) }
        return out
    }

    /// The scroll identity of the row that starts with this card.
    static func rowID(_ first: String) -> String { "browse-row:" + first }

    /// What the scroll is asked for to bring `card` back: the card itself one across, its row in the grid.
    static func scrollTarget(card: String, ids: [String], columns: Int, breaks: Set<Int> = []) -> String {
        guard columns > 1, let at = ids.firstIndex(of: card),
              let row = rows(count: ids.count, columns: columns, breaks: breaks).first(where: { $0.contains(at) })
        else { return card }
        return rowID(ids[row.lowerBound])
    }
}

/// The smallest size a card may be drawn at, in points per card millimetre: the least `proven_min_pt_per_mm` among
/// card_density_steps, in the read the cards share; the built-in copy holds until it answers or when it fails.
@MainActor
enum ExploreBrowseFloor {
    /// The thumb step's measured size (migration 20261204150500: the Duo cover screen, 180 pt, 2.86 pt/mm).
    nonisolated static let builtIn: CGFloat = 2.86

    static var current: CGFloat { floor(of: (CardDensityStepRow.read.table ?? []).map(\.proven_min_pt_per_mm)) ?? builtIn }

    static func load() async -> CGFloat {
        _ = await CardDensityStepRow.read.rows()
        return current
    }

    /// The least proven size among the steps; nil when no step states one.
    nonisolated static func floor(of proven: [Double?]) -> CGFloat? {
        proven.compactMap { $0 }.filter { $0 > 0 }.min().map { CGFloat($0) }
    }
}

// MARK: Keeping the feed's place

/// Where each drawn card sits on the screen, so a change of columns can name the card to keep: the one a pinch
/// started on, else the one in the middle. A plain object: writing a frame never redraws the feed.
///
/// Frames are screen frames and are rewritten as the feed scrolls. A frame in the content's own space is not: a
/// row the lazy stack kept and scrolled back to never reported again, so two cards on screen were missing from
/// the map (measured 2026-12-04).
final class ExploreBrowseAnchors {
    /// A card's last screen frame, with the columns it was drawn at (the pager card and the grid cell share an id).
    var frames: [String: (columns: Int, rect: CGRect)] = [:]
    /// The feed content's origin on the screen: a pinch reports its place in the content.
    var origin: CGPoint = .zero
    /// The scroll's frame on the screen.
    var viewport: CGRect = .zero

    /// Reuse pinch geometry after layout settles. Lazy preloading and a sliver at the edge do not
    /// count as seeing a car, nor does a card still holding its frame from an earlier density.
    func visibleCards(columns: Int) -> Set<String> {
        guard !viewport.isEmpty else { return [] }
        return Set(frames.compactMap { id, frame in
            guard frame.columns == columns, !frame.rect.isEmpty else { return nil }
            let onScreen = frame.rect.intersection(viewport)
            guard !onScreen.isEmpty, onScreen.width * onScreen.height >= frame.rect.width * frame.rect.height / 2
            else { return nil }
            return id
        })
    }

    /// The frames drawn at `columns` that are on screen now (a card scrolled away keeps its last frame).
    private func shown(columns: Int) -> [String: CGRect] {
        frames.filter { $0.value.columns == columns && (viewport.isEmpty || $0.value.rect.intersects(viewport)) }
            .mapValues(\.rect)
    }

    /// The card to keep when `shown` columns change: the one under `pinch` (a point in the content), else the
    /// one in the middle of the screen.
    func card(pinch: CGPoint?, columns shown: Int) -> String? {
        let at = pinch.map { CGPoint(x: origin.x + $0.x, y: origin.y + $0.y) }
            ?? CGPoint(x: viewport.midX, y: viewport.midY)
        return Self.card(at: at, in: self.shown(columns: shown))
    }

    /// The jump that keeps the feed's place when `shown` columns become `next` (`ids` is the feed in order).
    /// With no card frame known, the feed returns to its top rather than to an empty stretch. The bar button
    /// (no pinch) keeps the top while the feed's first card is on the screen, so stepping 1, 2, 1 there ends
    /// where it began (it ended two cards down: measured 2026-12-04).
    func jump(from shown: Int, to next: Int, pinch: CGPoint? = nil, ids: [String],
              breaks: Set<Int> = []) -> ExploreBrowseJump? {
        let top = pinch == nil ? ids.first.flatMap { self.shown(columns: shown)[$0] == nil ? nil : $0 } : nil
        let kept = top ?? card(pinch: pinch, columns: shown) ?? ids.first
        // The cards of the layout being left are torn down where they stand, on the screen: their frames would
        // answer the next pinch (measured 2026-12-04: a squeeze on one card kept another, long scrolled away).
        frames.removeAll()
        guard let card = kept else { return nil }
        return ExploreBrowseJump(card: card, columns: next,
                                 target: ExploreBrowseDensity.scrollTarget(card: card, ids: ids, columns: next, breaks: breaks))
    }

    /// Whether `card`, drawn at `columns`, has landed in the middle half of the screen.
    func landed(_ card: String, columns: Int) -> Bool {
        guard let frame = frames[card], frame.columns == columns else { return false }
        return Self.landed(frame.rect, in: viewport)
    }

    static func landed(_ card: CGRect, in viewport: CGRect) -> Bool {
        !viewport.isEmpty && abs(card.midY - viewport.midY) <= viewport.height / 4
    }

    /// The card that holds `point`, else the nearest one by its centre; of two equally near (a point in the gap
    /// between two cards of a row), the leading one.
    static func card(at point: CGPoint, in frames: [String: CGRect]) -> String? {
        if let hit = frames.first(where: { $0.value.contains(point) }) { return hit.key }
        func far(_ r: CGRect) -> CGFloat { hypot(r.midX - point.x, r.midY - point.y).rounded() }
        return frames.min { a, b in
            (far(a.value), a.value.minX, a.value.minY, a.key) < (far(b.value), b.value.minX, b.value.minY, b.key)
        }?.key
    }
}

extension View {
    /// Reports this card's screen frame, drawn at `columns`, and withdraws it when the card goes (a feed that
    /// reloads tears its cards down on the screen). Only its own: the cell that replaces a pager card under the
    /// same id may report before the pager card has gone.
    func exploreBrowseAnchor(_ id: String, columns: Int, in anchors: ExploreBrowseAnchors) -> some View {
        onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { anchors.frames[id] = (columns, $0) }
            .onDisappear { if anchors.frames[id]?.columns == columns { anchors.frames[id] = nil } }
    }

    /// The pinch on the feed's content: steps `columns` and asks in `jump` for the card it started on.
    ///
    /// The stack is a new one at each column count (`id`). Changed in place, a lazy stack placed a far card from
    /// the heights of the layout before it: card 11 asked for, the feed stopped 615 pt past it; as a new stack, a
    /// card six swipes down landed in the middle and stayed there (both measured 2026-12-04).
    ///
    /// The pinch outranks the cards' own buttons: run beside them, a squeeze that began with one finger on the
    /// card's listing button also opened the listing (measured 2026-12-04, the feed left for Safari). It needs two
    /// fingers, so one-finger taps, the photo swipe and the scroll are untouched.
    func exploreBrowsePinch(columns: Binding<Int>, shown: Int, max: Int, ids: [String], breaks: Set<Int> = [],
                            anchors: ExploreBrowseAnchors, jump: Binding<ExploreBrowseJump?>) -> some View {
        id(shown)
            .onGeometryChange(for: CGPoint.self, of: { $0.frame(in: .global).origin }) { anchors.origin = $0 }
            .highPriorityGesture(MagnifyGesture().onEnded { value in
                let next = ExploreBrowseDensity.step(from: shown, magnification: value.magnification, max: max)
                guard next != shown else { return }
                let keep = anchors.jump(from: shown, to: next, pinch: value.startLocation, ids: ids, breaks: breaks)
                columns.wrappedValue = next
                jump.wrappedValue = keep
            })
    }
}

/// One request to bring a card back on screen; a new value each time, so the same card can be asked for twice.
struct ExploreBrowseJump: Equatable {
    let card: String
    /// The columns the feed is drawn at after the change.
    let columns: Int
    /// A card's id one across, a row's id in the grid (ExploreBrowseDensity.scrollTarget).
    let target: String
    let at = UUID()

    /// How long the feed is given to draw before the landing is checked.
    static let settle: Duration = .milliseconds(80)
}

/// Wraps the feed so a jump can scroll it once the feed has reflowed. The landing is checked once, a moment
/// later, and the scroll sent again if the card is not in the middle of the screen; it is never sent after that,
/// so it cannot pull against a finger (a loop that kept correcting for half a second did: measured 2026-12-04).
/// The jump is then cleared, so it is sent for one change of columns and never for a return to the feed.
struct ExploreBrowseScroll<Content: View>: View {
    @Binding var jump: ExploreBrowseJump?
    let anchors: ExploreBrowseAnchors
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollViewReader { proxy in
            content()
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { anchors.viewport = $0 }
                .task(id: jump) {
                    guard let sent = jump else { return }
                    proxy.scrollTo(sent.target, anchor: .center)
                    try? await Task.sleep(for: ExploreBrowseJump.settle)
                    guard !Task.isCancelled else { return }
                    if !anchors.landed(sent.card, columns: sent.columns) { proxy.scrollTo(sent.target, anchor: .center) }
                    // Spent. This task runs again each time the feed comes back on screen; a jump still held
                    // threw the feed back to its card on the way back from a vehicle (measured 2026-12-04).
                    jump = nil
                }
        }
    }
}

// MARK: The grid

/// The grid as rows of the feed's own lazy stack, not a grid nested in it: each row is a child the scroll can be
/// sent to by id (a card inside a nested lazy grid cannot be: measured 2026-12-04, the feed went blank after a squeeze
/// far down the list).
struct ExploreBrowseRows<Cell: View, Plate: View>: View {
    let columns: Int
    let items: [ExploreFeedItem]
    /// The cards that start a row (ExploreBrowseDensity.rows).
    var breaks: Set<Int> = []
    @ViewBuilder let cell: (Int, ExploreFeedItem) -> Cell
    /// What runs the grid's width above the row that starts with this card (a cabinet's plate), if anything.
    @ViewBuilder let plate: (Int) -> Plate

    private struct Row: Identifiable {
        let id: String
        let cards: Range<Int>
    }

    private var rows: [Row] {
        ExploreBrowseDensity.rows(count: items.count, columns: columns, breaks: breaks).map {
            Row(id: ExploreBrowseDensity.rowID(items[$0.lowerBound].id), cards: $0)
        }
    }

    var body: some View {
        let gap = ExploreBrowseDensity.gap
        ForEach(rows) { row in
            VStack(spacing: gap) {
                plate(row.cards.lowerBound)
                HStack(alignment: .top, spacing: gap) {
                    ForEach(Array(row.cards), id: \.self) { idx in
                        cell(idx, items[idx]).frame(maxWidth: .infinity)
                    }
                    // A short row keeps its cards at the grid's width.
                    ForEach(0..<(columns - row.cards.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity).frame(height: 0)
                    }
                }
            }
            .padding(.horizontal, gap)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("browse-grid-row")
        }
    }
}

/// One card in the grid: the printed card at the cell's width (TradingCard keeps 63:88), cover photo only.
struct ExploreBrowseCell: View {
    let item: ExploreFeedItem
    var finish: FinishEstimate? = nil
    var finishFresh = false
    let onOpen: (ExploreFeedItem) -> Void

    @State private var foil: CardFoilRecipe?
    @State private var face: CardFace?
    @State private var caseCohort: CardCohort?
    @State private var caseRoom: CardLotEngagement?
    private var showcase: CardShowcase? {
        guard pinnedFrame == TradingCardChoice.rule, caseCohort != nil else { return nil }
        return CardShowcase.select(item: item, face: face, foil: foil, cohort: caseCohort,
                                   room: caseRoom, now: ServerClock.now())
    }
    private var displayFrame: TradingCardFrame? {
        TradingCardChoice.frame(pinned: pinnedFrame, face: face, showcase: showcase != nil)
    }
    /// "rule" (the frame card_frames picks), a frame's key pinned for every car, or "classic" (the 4:3 card).
    @AppStorage(TradingCardChoice.key) private var pinnedFrame = TradingCardChoice.standard

    // Only the listing cover in a grid cell. Never substitute another
    // listing's gallery image on a cell with no room for its source.
    private var cover: URL? { CardArtGate.photoURL(item.image, width: 600) }

    var body: some View {
        Group {
            if let frame = displayFrame {
                TradingCard(frame: frame, print: cardPrint) {
                    NukePhoto(url: cover, maxPixel: 600)
                        .cardFoil(foil, live: item.kind == .live ? CardFoilLive.strength(endsAt: item.endsAt) : nil, sheet: 0)
                }
            } else {
                NukeVehicleCard(size: .tile, photoURL: cover, maxPixel: 600, name: item.title, detail: item.subtitle)
            }
        }
        // At this size the whole card is one door: its zones open on the full card, one spread away.
        .overlay {
            Color.clear.contentShape(Rectangle()).onTapGesture { onOpen(item) }
        }
        .task(id: item.vehicleId) {
            // One pass for both reads, and no write when the seeded row is already the answer: a prefetched card
            // draws once, a card that was not prefetched redraws once (not once per read).
            async let f = CardFoilReads.recipe(item.vehicleId)
            async let c = CardFaceReads.face(item.vehicleId)
            let (recipe, printed) = await (f, c)
            guard !Task.isCancelled else { return }
            if foil != recipe { foil = recipe }
            if face != printed { face = printed }
        }
        // The same coalesced readers the printed face already uses. No per-card RPC.
        .task(id: item.kind == .live && face?.frameKey == "tech" ? item.vehicleId : nil) {
            guard item.kind == .live, face?.frameKey == "tech", let id = item.vehicleId else {
                caseCohort = nil
                caseRoom = nil
                return
            }
            async let group = CardCohortReads.row(id)
            async let room = CardEngagementReads.row(id)
            let inputs = await (group, room)
            guard !Task.isCancelled else { return }
            caseCohort = inputs.0
            caseRoom = inputs.1
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.title))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen(item) }
        .accessibilityIdentifier("browse-grid-card")
    }

    private var cardPrint: TradingCardPrint {
        TradingCardPrint(item: item, face: face, foil: foil,
                         rail: item.liveStatusUnavailable ? nil : ExplorePriceRail.make(item: item, estimate: finish, fresh: finishFresh),
                         estimate: finishFresh ? finish : nil, showcase: showcase)
    }
}

/// The same ladder without a gesture, beside the filter button. It keeps the card in the middle of the screen.
struct ExploreBrowseDensityButton: View {
    let shown: Int
    let max: Int
    @Binding var columns: Int
    let ids: [String]
    var breaks: Set<Int> = []
    let anchors: ExploreBrowseAnchors
    @Binding var jump: ExploreBrowseJump?

    var body: some View {
        Button {
            let next = ExploreBrowseDensity.next(after: shown, max: max)
            let keep = anchors.jump(from: shown, to: next, ids: ids, breaks: breaks)
            columns = next
            jump = keep
        } label: {
            Image(systemName: shown <= 1 ? "rectangle.portrait" : shown == 2 ? "square.grid.2x2" : "square.grid.3x3")
        }
        .accessibilityIdentifier("browse-density")
        .accessibilityLabel(Text("Cards across"))
        .accessibilityValue(Text("\(shown)"))
        .accessibilityHint(Text(shown >= max ? "Show one card" : "Show more cards"))
    }
}
