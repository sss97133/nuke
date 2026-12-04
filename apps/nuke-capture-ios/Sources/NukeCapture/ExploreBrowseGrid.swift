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
}

/// The smallest size a card may be drawn at, in points per card millimetre: the least `proven_min_pt_per_mm` among
/// card_density_steps. One cached read; the built-in copy holds until it answers or when it fails.
enum ExploreBrowseFloor {
    /// The thumb step's measured size (migration 20261204150500: the Duo cover screen, 180 pt, 2.86 pt/mm).
    nonisolated static let builtIn: CGFloat = 2.86
    private static var table: CGFloat?
    private static var loading: Task<CGFloat?, Never>?
    private struct Row: Decodable { let proven_min_pt_per_mm: Double? }

    static var current: CGFloat { table ?? builtIn }

    static func load() async -> CGFloat {
        if let table { return table }
        if let loading { return await loading.value ?? builtIn }
        let t = Task { () -> CGFloat? in
            let rows: [Row]? = try? await SupabaseService.client.from("card_density_steps")
                .select("proven_min_pt_per_mm").execute().value
            return floor(of: (rows ?? []).map(\.proven_min_pt_per_mm))
        }
        loading = t
        let read = await t.value
        loading = nil
        if let read { table = read }
        return current
    }

    /// The least proven size among the steps; nil when no step states one.
    nonisolated static func floor(of proven: [Double?]) -> CGFloat? {
        proven.compactMap { $0 }.filter { $0 > 0 }.min().map { CGFloat($0) }
    }
}

// MARK: The card under the fingers

/// Where each drawn card sits in the scroll's content, so a pinch can name the card it started on. A plain object:
/// writing a frame never redraws the feed.
final class ExploreBrowseAnchors {
    static let space = "explore-browse-content"
    var frames: [String: CGRect] = [:]

    /// The card that holds `point`, else the nearest one by its centre.
    func card(at point: CGPoint) -> String? { Self.card(at: point, in: frames) }

    static func card(at point: CGPoint, in frames: [String: CGRect]) -> String? {
        if let hit = frames.first(where: { $0.value.contains(point) }) { return hit.key }
        return frames.min { a, b in
            hypot(a.value.midX - point.x, a.value.midY - point.y) < hypot(b.value.midX - point.x, b.value.midY - point.y)
        }?.key
    }
}

extension View {
    /// Reports this card's frame in the feed's content while it is on screen.
    func exploreBrowseAnchor(_ id: String, in anchors: ExploreBrowseAnchors) -> some View {
        onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(ExploreBrowseAnchors.space)) }) { anchors.frames[id] = $0 }
            .onDisappear { anchors.frames[id] = nil }
    }

    /// The pinch on the feed's content: steps `columns` and names the card to bring back in `jump`.
    func exploreBrowsePinch(columns: Binding<Int>, shown: Int, max: Int, anchors: ExploreBrowseAnchors,
                            jump: Binding<ExploreBrowseJump?>) -> some View {
        coordinateSpace(.named(ExploreBrowseAnchors.space))
            .simultaneousGesture(MagnifyGesture().onEnded { value in
                let next = ExploreBrowseDensity.step(from: shown, magnification: value.magnification, max: max)
                guard next != shown else { return }
                let card = anchors.card(at: value.startLocation)
                withAnimation(.snappy) { columns.wrappedValue = next }
                if let card { jump.wrappedValue = ExploreBrowseJump(card: card) }
            })
    }
}

/// One request to bring a card back on screen; a new value each time, so the same card can be asked for twice.
struct ExploreBrowseJump: Equatable {
    let card: String
    let at = UUID()
}

/// Wraps the feed so a jump can scroll it. The scroll happens on the next turn of the run loop, after the grid
/// has reflowed, and without animation (the reflow is the animation).
struct ExploreBrowseScroll<Content: View>: View {
    @Binding var jump: ExploreBrowseJump?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollViewReader { proxy in
            content()
                .onChange(of: jump) { _, now in
                    guard let now else { return }
                    DispatchQueue.main.async { proxy.scrollTo(now.card, anchor: .center) }
                }
        }
    }
}

// MARK: The grid

struct ExploreBrowseGrid<Cell: View>: View {
    let columns: Int
    let items: [ExploreFeedItem]
    @ViewBuilder let cell: (Int, ExploreFeedItem) -> Cell

    var body: some View {
        let gap = ExploreBrowseDensity.gap
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap, alignment: .top), count: max(columns, 1)),
                  spacing: gap) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                cell(idx, item)
            }
        }
        .padding(.horizontal, gap)
        .accessibilityIdentifier("browse-grid")
        .accessibilityValue(Text("\(columns) across"))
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
    @AppStorage(TradingCardChoice.key) private var pinnedFrame = TradingCardChoice.rule

    private var cover: URL? { NukeImage.thumb(item.image, width: 600) }

    var body: some View {
        Group {
            if let frame = TradingCardChoice.frame(pinned: pinnedFrame, face: face) {
                TradingCard(frame: frame, print: cardPrint) {
                    NukePhoto(url: cover, maxPixel: 600)
                        .cardFoil(foil, live: item.kind == .live ? CardFoilLive.strength(endsAt: item.endsAt) : nil, sheet: 0)
                }
                .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
            } else {
                NukeVehicleCard(size: .tile, photoURL: cover, maxPixel: 600, name: item.title, detail: item.subtitle)
            }
        }
        // At this size the whole card is one door: its zones open on the full card, one spread away.
        .overlay {
            Color.clear.contentShape(Rectangle()).onTapGesture { onOpen(item) }
        }
        .task(id: item.vehicleId) { foil = await CardFoilReads.recipe(item.vehicleId) }
        .task(id: item.vehicleId) { face = await CardFaceReads.face(item.vehicleId) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.title))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen(item) }
        .accessibilityIdentifier("browse-grid-card")
    }

    private var cardPrint: TradingCardPrint {
        TradingCardPrint(item: item, face: face, foil: foil,
                         rail: item.liveStatusUnavailable ? nil : ExplorePriceRail.make(item: item, estimate: finish, fresh: finishFresh),
                         estimate: finishFresh ? finish : nil)
    }
}

/// The same ladder without a gesture, beside the filter button.
struct ExploreBrowseDensityButton: View {
    let shown: Int
    let max: Int
    @Binding var columns: Int

    var body: some View {
        Button {
            withAnimation(.snappy) { columns = ExploreBrowseDensity.next(after: shown, max: max) }
        } label: {
            Image(systemName: shown <= 1 ? "rectangle.portrait" : shown == 2 ? "square.grid.2x2" : "square.grid.3x3")
        }
        .accessibilityIdentifier("browse-density")
        .accessibilityLabel(Text("Cards across"))
        .accessibilityValue(Text("\(shown)"))
        .accessibilityHint(Text(shown >= max ? "Show one card" : "Show more cards"))
    }
}
