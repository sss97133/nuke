// ExplorePagerCard.swift — one Explore card as a horizontal pager.
//
//   photos   → every photo of the vehicle (cover first, read on the first swipe, at most 60), the price and
//              the doors (clock, bid) stay on each photo; "n / N" shows once N is known
//   location → a still map centred on the listing's rounded coordinates (classified rows that have them)
//   analytics→ the listing's own clock (a classified's age). The cohort and
//              projection evidence is on the price rail and its long-press stack, not repeated here
//   listing  → the source's mark and "Opening <Source>…"; settling here opens the original listing and
//              the pager returns to the page before it
//
// Under the card: Comments, Follow (signed in), Share and the listing. A long press gives the
// feed's own choices (more / less / hide) and the listing's link. Every action is also a local signal
// (ExploreSignals.swift). The pager is the GarageCard recipe: a fixed-size box sizes the card and a
// page-style TabView fills it, so vertical scrolling of the feed is untouched.

import SwiftUI
import MapKit
import UIKit

/// The per-card reads. Photos only; a failed read leaves the cover alone.
@MainActor
enum ExploreCardReads {
    struct Row: Decodable {
        let photo: GarageReelPhoto
        let frame: CardArtGate.Frame?

        init(from decoder: Decoder) throws {
            photo = try GarageReelPhoto(from: decoder)
            // An unknown classification or malformed optional box must not
            // discard the gallery or turn a fallback into measured art.
            frame = try? CardArtGate.Frame(from: decoder)
        }
    }

    private static let cache = CoalescingCache<[Row]>(ttl: 300, limit: 200)

    static func photos(_ vehicleId: String) async -> [GarageReelPhoto]? {
        await rows(vehicleId)?.map(\.photo)
    }

    /// The vehicle's gallery-eligible, non-sensitive photos in the web's order (primary, position, upload),
    /// at most ExplorePhotos.cap, from the list the profile reads. nil when the read fails.
    static func rows(_ vehicleId: String) async -> [Row]? {
        let viewer = SupabaseService.currentUserId
        let fetch: () async throws -> [Row] = {
            guard SupabaseService.currentUserId == viewer else { throw CancellationError() }
            let rows: [Row] = try await VehicleGalleryImage.eligible(SupabaseService.client
                .from(VehicleImageLoader.source)
                .select(CardArtGate.Frame.columns + ",taken_at,is_sensitive,source")
                .eq("vehicle_id", value: vehicleId))
                .not("is_sensitive", operator: .is, value: "true")
                .order("is_primary", ascending: false, nullsFirst: false)
                .order("position", ascending: true, nullsFirst: false)
                .order("created_at", ascending: true)
                .limit(ExplorePhotos.cap)
                .execute().value
            guard SupabaseService.currentUserId == viewer else { throw CancellationError() }
            return rows
        }
        do {
            // Only public-view rows are cached across cards. Signed-in rows must
            // be re-read because the viewer or their image grants can change.
            let rows = try await (viewer == nil ? cache.value(vehicleId + "|visitor", fetch: fetch) : fetch())
            guard SupabaseService.currentUserId == viewer else { return nil }
            return rows
        } catch { return nil }
    }
}

/// Keep the photo, counter, source, swipe order and prefetch on one list.
/// Scope the entire result, including a promoted first photo, to this viewer.
struct BrowseCardArt {
    struct Scope: Equatable {
        let item: String
        let vehicle: UUID?
        let viewer: String?
        let cover: String?

        func matches(_ current: Scope, authenticatedViewer: String?) -> Bool {
            self == current && viewer == authenticatedViewer
        }
    }

    let scope: Scope
    let lead: String?
    let reel: [GarageReelPhoto]?
    let urls: [String]

    init(scope: Scope, lead: String?, rows: [ExploreCardReads.Row]? = nil) {
        self.scope = scope
        self.lead = lead
        let cover = scope.cover
        let photos = rows?.map(\.photo).filter { $0.is_sensitive != true }
        reel = photos
        // Once the first swipe starts, never swap the page the user left.
        // Prefer a whole-car view for the next new page, then gallery order.
        let first = CardArtGate.orderedURLs(lead: lead, cover: cover, gallery: [], limit: 2)
        let shown = Set(first.compactMap { CardArtGate.photoURL($0) })
        let candidates = (rows ?? []).compactMap { row -> CardArtGate.Frame? in
            guard row.photo.is_sensitive != true, let url = CardArtGate.photoURL(row.photo.image_url),
                  !shown.contains(url) else { return nil }
            return row.frame
        }
        let next = CardArtGate.choose(candidates).flatMap { candidates[$0.index].image_url }
        let gallery = [next].compactMap { $0 } + (photos ?? []).compactMap(\.image_url)
        urls = CardArtGate.orderedURLs(lead: lead, cover: cover, gallery: gallery, limit: ExplorePhotos.cap)
    }

    func source(at index: Int) -> String? {
        guard urls.indices.contains(index), index > 0 || CardArtGate.photoURL(urls[index]) != CardArtGate.photoURL(scope.cover)
        else { return nil }
        return ExplorePhotos.sourceLabel(url: urls[index], reel: reel ?? [])
    }
}

/// The pager owns gestures and foil. Only the image fits inside the art opening.
/// Neither an unmeasured shot nor a differently shaped CDN variant is a safe
/// target for a source-space crop. The stock shows around the actual photo.
struct BrowseCardPhoto: View {
    let url: URL?
    @Environment(\.nukePhotoMatte) private var stock
    @Environment(\.nukePhotoInset) private var inset
    @Environment(\.layoutDirection) private var direction
    @State private var loaded: (url: URL, image: UIImage)?
    @State private var failed: URL?

    init(url: URL?) {
        self.url = url
        if let url, let image = RemoteImageCache.shared.cached(url, maxPixel: CardArtGate.decodeLimit) {
            _loaded = State(initialValue: (url, image))
        }
    }

    var body: some View {
        (stock ?? Color(.tertiarySystemFill))
            .overlay {
                if let url, let loaded, loaded.url == url {
                    GeometryReader { proxy in
                        let open = CGRect(x: direction == .rightToLeft ? inset.trailing : inset.leading,
                                          y: inset.top, width: proxy.size.width - inset.leading - inset.trailing,
                                          height: proxy.size.height - inset.top - inset.bottom)
                        let image = loaded.image
                        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
                        if let rect = CardArtGate.placement(pixels: pixels, in: open) {
                            Image(uiImage: image).resizable()
                                .frame(width: rect.width, height: rect.height)
                                .position(x: rect.midX, y: rect.midY)
                                .accessibilityIdentifier("nuke-photo-loaded")
                        }
                    }
                } else if url == nil || failed == url {
                    Image(systemName: url == nil ? "car.side" : "photo.badge.exclamationmark")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Photo unavailable")
                } else {
                    Color(.tertiarySystemFill).nukeShimmer()
                }
            }
            .clipped()
            .accessibilityIdentifier("card-art-photo")
            .task(id: url) {
                guard let url else { loaded = nil; failed = nil; return }
                if loaded?.url == url { return }
                loaded = nil
                failed = nil
                let read = await RemoteImageCache.shared.image(url, maxPixel: CardArtGate.decodeLimit)
                guard !Task.isCancelled else { return }
                if let read { loaded = (url, read) } else { failed = url }
            }
    }
}

/// What a card has seen while it is in view; read when it leaves.
final class ExploreCardTracker {
    var inViewport = false
    var uploadOwner: UUID?
    var visibleSince: Date?
    var maxPageIndex = 0
    var maxPageKind: ExplorePageKind = .photos
    var maxPhoto = 0
}

/// record_interaction('follow') answers {"ok": true, "following": bool}, or {"ok": false, "error": …} signed out.
private struct ExploreFollowReply: Decodable {
    let ok: Bool?
    let kind: String?
    let following: Bool?
}

/// Resolve each rail swipe from the page where it began, even if pager selection changes before the gesture ends.
/// An account change invalidates that origin.
struct ExploreRailSwipeOrigin<Page: Equatable> {
    let page: Page
    let epoch: Int
    let viewer: String?

    func target(in pages: [Page], translation: CGSize, epoch: Int, viewer: String?, authenticatedViewer: String?) -> Page? {
        guard self.epoch == epoch, self.viewer == viewer, viewer == authenticatedViewer,
              abs(translation.width) > abs(translation.height), abs(translation.width) >= 40,
              let start = pages.firstIndex(of: page) else { return nil }
        let next = start + (translation.width < 0 ? 1 : -1)
        return pages.indices.contains(next) ? pages[next] : nil
    }
}

/// A horizontal pan owns the rail's button touch; vertical motion fails before recognition so Browse can scroll.
private struct ExploreRailPan<Page: Equatable>: UIGestureRecognizerRepresentable {
    let origin: ExploreRailSwipeOrigin<Page>
    let onEnded: (ExploreRailSwipeOrigin<Page>, CGSize) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var currentOrigin: ExploreRailSwipeOrigin<Page>
        var capturedOrigin: ExploreRailSwipeOrigin<Page>?
        var touchStart: CGPoint?

        init(origin: ExploreRailSwipeOrigin<Page>) { currentOrigin = origin }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer.numberOfTouches == 0 {
                capturedOrigin = currentOrigin
                touchStart = touch.location(in: nil)
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: nil)
            let horizontal = abs(velocity.x) > abs(velocity.y)
            if !horizontal { clear() }
            return horizontal
        }

        func clear() { capturedOrigin = nil; touchStart = nil }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(origin: origin) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.currentOrigin = origin
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .ended:
            guard let captured = context.coordinator.capturedOrigin, let start = context.coordinator.touchStart else { return }
            context.coordinator.clear()
            // Native pan translation excludes recognition hysteresis. Use the full touch displacement
            // in window coordinates to retain the rail's physical 40-point paging threshold.
            let end = pan.location(in: nil)
            onEnded(captured, CGSize(width: end.x - start.x, height: end.y - start.y))
        case .cancelled, .failed:
            context.coordinator.clear()
        default:
            break
        }
    }

}

struct ExplorePagerCard: View {
    let item: ExploreFeedItem
    /// The card's index in the feed, for the signal log.
    let position: Int
    var hasBidReading = false
    /// This lot's projected-hammer reading from the feed's single board read, and whether that board is fresh.
    var finish: FinishEstimate? = nil
    var finishFresh = false
    let onDrill: (ExploreCardDrill) -> Void
    let onOpenProfile: (ExploreFeedItem) -> Void
    let onOpenDiscussion: (ExploreFeedItem) -> Void
    let onChoice: (ExploreSignalEvent.Choice, ExploreFeedItem) -> Void
    /// Opens the price evidence for this card.
    let onWhy: (ExploreFeedItem) -> Void
    /// Opens the cohort page from the card's back (the price stack beside the card on a wide screen).
    var onCohort: (CohortTarget) -> Void = { _ in }

    /// Seeds the foil and the face from the rows the feed's prefetch already read (as CachedAsyncImage seeds its
    /// bitmap), so a card that scrolls in draws its final frame first instead of a bare one it then replaces.
    init(item: ExploreFeedItem, position: Int, hasBidReading: Bool = false, finish: FinishEstimate? = nil,
         finishFresh: Bool = false, onDrill: @escaping (ExploreCardDrill) -> Void,
         onOpenProfile: @escaping (ExploreFeedItem) -> Void, onOpenDiscussion: @escaping (ExploreFeedItem) -> Void,
         onChoice: @escaping (ExploreSignalEvent.Choice, ExploreFeedItem) -> Void,
         onWhy: @escaping (ExploreFeedItem) -> Void, onCohort: @escaping (CohortTarget) -> Void = { _ in }) {
        self.item = item; self.position = position; self.hasBidReading = hasBidReading
        self.finish = finish; self.finishFresh = finishFresh
        self.onDrill = onDrill; self.onOpenProfile = onOpenProfile; self.onOpenDiscussion = onOpenDiscussion
        self.onChoice = onChoice; self.onWhy = onWhy; self.onCohort = onCohort
        _foil = State(initialValue: CardFoilReads.cached(item.vehicleId))
        _face = State(initialValue: CardFaceReads.cached(item.vehicleId))
        _glass = State(initialValue: VehicleCardReads.cached(item.vehicleId))
        _glassLate = State(initialValue: VehicleCardReads.cached(item.vehicleId) == nil)
    }

    private enum PageID: Hashable {
        case photo(Int), location, analytics, listing

        var kind: ExplorePageKind {
            switch self {
            case .photo: return .photos
            case .location: return .location
            case .analytics: return .analytics
            case .listing: return .listing
            }
        }
    }

    @State private var selected: PageID = .photo(0)
    @State private var lastBeforeListing: PageID = .photo(0)
    @State private var acquiredArt: BrowseCardArt?
    @State private var reelAsked = false
    @State private var reelFailed = false
    @State private var reelEpoch = 0
    @State private var mapWarm = false
    @State private var tracker = ExploreCardTracker()
    @State private var following: Bool?
    @State private var followViewer: String?
    @State private var followBusy = false
    @State private var followNeedsCheck = false
    @State private var followMessage: String?
    @State private var followEpoch = 0
    @State private var tick = 0
    @State private var followTick = 0
    /// The car's foil (vehicle_card_foil: set by era, ink by make, cut by model, parallel by cited scarcity), nil
    /// until read or when the car has no model year.
    @State private var foil: CardFoilRecipe?
    /// The printed face (vehicle_card_face: the frame the rule picked, the headline number, the stats).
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
    @State private var showFrames = false
    /// The card the database built for this car (vehicle_card_layers), and what the phone made of it and the car's photo.
    @State private var glass: GlassCardRows?
    @State private var glassFace: GlassCardFace?
    /// The printed card is up until a glass one is made: no rows are here for this car, its card cannot be made, or three seconds
    /// have gone by. Most cars have none: the database gives one only to a car that earns it.
    @State private var glassLate = false
    /// The glass did not come up on this phone.
    @State private var glassFailed = false
    /// What the listing said when that card was read; something else means another card.
    @State private var glassSaid: [String]?
    /// By rule a card is glass. A frame picked by hand and the slab a car earned are printed.
    private var isGlass: Bool {
        guard item.vehicleId != nil, showcase == nil, !glassFailed, TradingCardChoice.byRule(pinnedFrame) else { return false }
        return glassFace != nil || !glassLate
    }
    /// What a card prints of the listing and the feed hears of first.
    private var said: [String] { [item.amount?.description ?? "", item.endsAt?.description ?? "", item.liveStatusUnavailable.description] }
    @Environment(\.openURL) private var openURL
    @AppStorage(ExploreSignalLog.uploadFlagKey) private var signalUpload = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.exploreCardBox) private var cardBox
    @Environment(\.displayScale) private var displayScale
    @EnvironmentObject private var session: SessionStore
    /// The Liquid Glass card (ExploreGlassCard.swift). Off by default; iOS 26 only.
    @AppStorage(ExploreGlassCardFlag.key) private var glassFlag = false

    private var glassOn: Bool {
        if #available(iOS 26, *) { return glassFlag }
        return false
    }

    // MARK: Pages

    private var artScope: BrowseCardArt.Scope {
        .init(item: item.id, vehicle: item.vehicleId, viewer: viewer, cover: item.image)
    }
    private var currentArt: BrowseCardArt? {
        guard acquiredArt?.scope.matches(artScope, authenticatedViewer: SupabaseService.currentUserId) == true else { return nil }
        return acquiredArt
    }
    private var reel: [GarageReelPhoto]? { currentArt?.reel }
    private var photoURLs: [String] { currentArt?.urls ?? ExplorePhotos.urls(cover: item.image, reel: []) }

    /// Reserve the next photo's stable page identity while its reel is read.
    /// Replacing a selected loading-page ID can make TabView jump back to the cover.
    private var awaitingReel: Bool { reel == nil && !reelFailed && item.vehicleId != nil }

    private var pageIDs: [PageID] {
        let count = photoURLs.count
        var out: [PageID] = (0..<max(count, awaitingReel ? 2 : 1)).map { PageID.photo($0) }
        for kind in pagerKinds {
            switch kind {
            case .photos: break
            case .location: out.append(.location)
            case .analytics: out.append(.analytics)
            case .listing: out.append(.listing)
            }
        }
        return out
    }

    /// The framed trading card carries its page bar and actions inside its art window; only the plain card
    /// keeps them underneath.
    private var isFramed: Bool { displayFrame != nil }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            cardFace
            .orbCar(item.vehicleId?.uuidString, [item.year.map(String.init), item.make, item.model])
            .contextMenu { menu } preview: { [session] in
                // What the long press lifts: the same card at tile size.
                NukeVehicleCard(size: .tile, photoURL: NukeImage.thumb(item.image, width: 800), maxPixel: 1000,
                                name: item.title, year: item.year, make: item.make, model: item.model,
                                detail: item.subtitle, vehicleId: item.vehicleId?.uuidString)
                    // The separate preview host can lose the artwork reader's session.
                    .environmentObject(session)
                    .padding(NukeSpace.md)
                    .frame(width: 320)
                    .onAppear { record(.press) }
            }
            if !isFramed { actions }
            if let followMessage {
                Text(followMessage).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, NukeSpace.lg)
        .onScrollVisibilityChange(threshold: 0.5) { visible in
            tracker.inViewport = visible
            updateExposure()
        }
        .onDisappear { tracker.inViewport = false; ended() }
        .onChange(of: signalUpload) { _, _ in ended(); updateExposure() }
        .onChange(of: selected) { _, now in selectionChanged(now) }
        .onChange(of: viewer) { _, _ in
            ended()
            updateExposure()
            followEpoch += 1; following = nil; followViewer = nil
            followNeedsCheck = false; followMessage = nil
        }
        .onChange(of: artScope) { _, _ in
            reelEpoch += 1; acquiredArt = nil; reelAsked = false; reelFailed = false
            selected = .photo(0)
        }
        .onChange(of: scenePhase) { _, phase in
            updateExposure()
            guard phase != .active else { return }
            followEpoch += 1; following = nil; followViewer = nil
            if followBusy {
                followNeedsCheck = true
                followMessage = "Couldn't confirm the follow change. Tap Check follow to see its current status."
            } else {
                followNeedsCheck = false; followMessage = nil
            }
        }
        .onChange(of: pageIDs) { _, ids in
            // The waiting page goes away once the reel is read; never leave the pager on a page that is gone.
            if !ids.contains(selected) { selected = .photo(0) }
        }
        .sensoryFeedback(.selection, trigger: tick)
        .sensoryFeedback(.success, trigger: followTick)
        // The foil and the face are read once per car (batched across the feed), for every card shape.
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
        .task(id: displayFrame == .graded ? item.vehicleId : nil) { await loadMeasuredArt() }
        .sheet(isPresented: $showFrames) {
            NavigationStack {
                TradingCardGallery(print: cardPrint, photoURL: CardArtGate.photoURL(item.image))
                    .hostsVehicleFieldPages()
            }
            .presentationDetents([.large])
        }
    }

    private var cardPrint: TradingCardPrint {
        TradingCardPrint(item: item, face: face, foil: foil,
                         rail: item.liveStatusUnavailable ? nil : ExplorePriceRail.make(item: item, estimate: finish, fresh: finishFresh),
                         estimate: finishFresh ? finish : nil, showcase: showcase)
    }

    /// Life size (63 × 88 mm on the glass), smaller only where the screen can't hold it whole.
    /// When the action row has to go beneath the card, the card leaves the row's height on the screen too.
    private var cardWidth: CGFloat {
        let ppm = ExploreCardSize.pointsPerMM(idiom: UIDevice.current.userInterfaceIdiom, nativeScale: displayScale)
        let box = cardBox ?? .zero
        let full = ExploreCardSize.width(box: box, pointsPerMM: ppm)
        guard isFramed, box.height > 0, box.width - full < ExploreCardSize.perimeterColumn else { return full }
        return ExploreCardSize.width(box: CGSize(width: box.width, height: box.height - ExploreCardSize.actionRow),
                                     pointsPerMM: ppm)
    }
    /// The screen's width beyond the card.
    private var sideRoom: CGFloat { (cardBox?.width ?? 0) - cardWidth }
    private var actionsBeside: Bool {
        guard isFramed, let box = cardBox else { return false }
        let ppm = ExploreCardSize.pointsPerMM(idiom: UIDevice.current.userInterfaceIdiom, nativeScale: displayScale)
        return box.width - ExploreCardSize.width(box: box, pointsPerMM: ppm) >= ExploreCardSize.perimeterColumn
    }
    /// Room for the card's back beside the action capsule, and a price to analyse.
    private var backBeside: Bool {
        actionsBeside && whyAction != nil
            && sideRoom - ExploreCardSize.perimeterColumn >= ExploreCardSize.perimeterTiles
    }
    /// The page kinds the art window pages through.
    private var pagerKinds: [ExplorePageKind] { ExplorePagePlan.kinds(for: item) }

    /// The actions in one glass capsule beside the card, the shape of Explore's section rail.
    private var actionCapsule: some View {
        actionButtons(compact: true, vertical: true, offPhoto: true)
            .padding(3)
            .glassEffect(.regular, in: .capsule) // glass-control: card action bar
            .accessibilityIdentifier("explore-card-perimeter")
    }

    /// The card's back: the price stack (ExploreWhyContent, the same reads and rows as the price sheet) at the card's
    /// size, beside it: where the bid sits against similar cars, the projected finish, the cohort and the comparable lots.
    private var cardBack: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(item.liveStatusUnavailable ? "Price details" : ExploreWhy(item: item, estimate: finish, fresh: finishFresh).rail.detailsTitle)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, NukeSpace.lg).padding(.top, NukeSpace.md)
            ExploreWhyContent(why: ExploreWhy(item: item, estimate: finish, fresh: finishFresh), onCohort: onCohort)
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: NukeRadius.card))
        .overlay { RoundedRectangle(cornerRadius: NukeRadius.card).strokeBorder(Color(.separator), lineWidth: 0.5) }
        .accessibilityIdentifier("explore-card-back")
    }

    private func printedCard(_ frame: TradingCardFrame, width: CGFloat) -> some View {
        TradingCard(frame: frame, print: cardPrint, onOpen: openProfile, onPrice: whyAction ?? bidAction,
                    onDrill: onDrill, onWhy: whyAction, onPanelOpen: { tap in
                        guard scenePhase == .active,
                              let event = ExploreSignalEvent.panel(tap, frame: frame, faceID: face?.vehicleId,
                                                                  item: item, position: position) else { return }
                        let owner = ExploreSignalLog.captureOwner(viewer: viewer)
                        Task {
                            await ExploreSignalLog.shared.append(event, uploadOwner: owner)
                            if owner != nil { await ExploreSignalLog.shared.flushIfEnabled() }
                        }
                    }) { framedPager }
            .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            .frame(width: width)
    }

    /// The glass card with the car's other photos, its place and its listing behind it, one swipe each; else the printed card.
    private func wholeCard(_ frame: TradingCardFrame, width: CGFloat) -> some View {
        ZStack {    // one view for both, so the reads below go on when one card takes the other's place
            if isGlass {
                framedPager.frame(width: width, height: width * ExploreCardSize.mm.height / ExploreCardSize.mm.width)
            } else {
                printedCard(frame, width: width)
            }
        }
        .task(id: [item.vehicleId?.uuidString ?? "", pinnedFrame] + said) { await readGlass() }
        .task(id: item.vehicleId) {
            // A slow photo does not leave the card without a word; the glass takes its place when it is made.
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { glassLate = true }
        }
        .onDisappear {
            // Off screen the photo is let go; the press keeps the last few.
            guard glassFace != nil else { return }
            glassFace = nil
            glassLate = false
        }
    }

    private func readGlass() async {
        guard item.vehicleId != nil, TradingCardChoice.byRule(pinnedFrame) else { return }
        // The card read last is there at once; what has changed since is asked for after it.
        if glassFace == nil, let last = VehicleCardReads.cached(item.vehicleId) { await make(last) }
        let price = glass?.facts.first { $0.datum == "price" }?.number
        let moved = (glassSaid != nil && glassSaid != said) || (glass != nil && item.amount != nil && price != item.amount)
        await askForGlass(maxAge: moved ? 0 : VehicleCardReads.fresh)
        // When its clock runs out a lot's card says something else.
        guard let left = item.endsAt?.timeIntervalSince(ServerClock.now()), left > 0, left < 3600 else { return }
        try? await Task.sleep(for: .seconds(left + 5))
        await askForGlass(maxAge: 0)
    }

    private func askForGlass(maxAge: TimeInterval) async {
        guard !Task.isCancelled else { return }
        let listing = said
        let read = await VehicleCardReads.card(item.vehicleId, maxAge: maxAge)
        guard !Task.isCancelled else { return }
        if let read {
            glassSaid = listing
            await make(read)
        } else if glassFace == nil {
            glassLate = true
        }
    }

    /// Makes the card of these rows. The one on screen stays until it is made, and when it cannot be.
    private func make(_ rows: GlassCardRows) async {
        guard glassFace == nil || rows.id != glass?.id else { return }
        if glassFace == nil { glass = rows }    // the board takes the make's ink
        let made = await VehicleCardReads.face(rows)
        guard !Task.isCancelled else { return }
        if let made {
            glass = rows
            glassFace = made
        } else if glassFace == nil {
            glassLate = true
        }
    }

    private var glassPage: some View {
        VehicleGlassCard(card: glass, face: glassFace, cover: item.image, onPlace: openPlace, onOpen: openProfile) { glassFailed = true }
    }

    /// The places of the glass card that have a page of their own; any other opens the rows behind it.
    private func openPlace(_ layer: GlassCardRows.Layer) -> Bool {
        switch layer.zone {
        case "name"?, "make"?, "art"?: openProfile()
        case "price"?:
            guard let door = whyAction ?? bidAction else { return false }
            door()
        case "state"? where item.endsAt != nil: onDrill(ExploreCardDrill(kind: .clock, item: item))
        case "source"?: onDrill(ExploreCardDrill(kind: .source, item: item))
        case "location"?: onDrill(ExploreCardDrill(kind: .county, item: item))
        default: return false
        }
        return true
    }

    /// The trading card by rule or in the frame pinned, or the 4:3 card when "classic" is pinned.
    @ViewBuilder private var cardFace: some View {
        if let frame = displayFrame {
            let width = cardWidth
            // The perimeter (owner, 2026-12-04: the four buttons over the art "suck"; the card starts at 1:1 and the
            // screen around it holds tools). Beside the card: the actions as one glass capsule, the side rail's shape,
            // then the card's back (its price analysis) at the card's size. Too narrow for that, the actions are a row
            // beneath the card.
            if actionsBeside {
                HStack(alignment: .top, spacing: NukeSpace.md) {
                    wholeCard(frame, width: width)
                    let height = width * ExploreCardSize.mm.height / ExploreCardSize.mm.width
                    // Centred on the card's height, the capsule reads as the card's own edge tools.
                    actionCapsule.frame(height: height)
                    if backBeside {
                        cardBack.frame(maxWidth: width).frame(height: height)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: NukeSpace.sm) {
                    wholeCard(frame, width: width)
                    actionButtons(compact: false)
                        .frame(width: width)
                        .accessibilityIdentifier("explore-card-perimeter")
                }
                // Top-leading: what the screen has beyond the card is one clear perimeter.
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            NukeVehicleCard(size: .feed, name: item.title, year: item.year, make: item.make, model: item.model,
                            detail: item.location, vehicleId: item.vehicleId?.uuidString, showsClaims: true,
                            media: AnyView(VStack(spacing: NukeSpace.sm) { pager; indicator }),
                            onOpen: openProfile) {
                feedFacts
            }
        }
    }

    /// A live lot without the price stack opens its bid reading, as the classic card's price chip does.
    private var bidAction: (() -> Void)? {
        guard hasBidReading, item.kind == .live else { return nil }
        return { onDrill(ExploreCardDrill(kind: .bid, item: item)) }
    }

    /// The pages inside the frame's art window: the photos (each with its foil), the map, the clock and the listing.
    /// The price, clock and source are printed on the frame, so only the counter and a photo's source sit here. A glass card
    /// is the first page itself, and nothing lies over it.
    private var framedPager: some View {
        let bare = isGlass && selected == .photo(0)
        return TabView(selection: $selected) {
            ForEach(pageIDs, id: \.self) { id in
                Group {
                    if !isGlass { page(id) } else if id == .photo(0) { glassPage } else {
                        page(id).clipShape(.rect(cornerRadius: cardWidth * 3.2 / 63, style: .continuous))
                    }
                }
                .tag(id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(isGlass ? Color.clear : Color(.secondarySystemFill))
        .accessibilityIdentifier("explore-card-pager")
        .overlay(alignment: .topLeading) {
            if !bare, case .photo(let i) = selected, let source = currentArt?.source(at: i) {
                Text(source)
                    .font(.caption2)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(6).padding(.top, 8)
                    .accessibilityIdentifier("explore-photo-source")
            }
        }
        .overlay(alignment: .bottomLeading) {
            if !bare, case .photo(let i) = selected,
               let text = ExplorePhotos.counter(index: i, total: photoURLs.count, reelKnown: reel != nil) {
                Text(text)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        // The page marks ride the art window's trailing edge, vertically centred, the one stretch every frame leaves
        // clear (full-bleed frames print over the art's top and bottom). The actions left the art on 2026-12-04 for the
        // perimeter beside or beneath the card (cardFace). A short art window lays the marks along its bottom edge.
        .overlay {
            if !bare {
                ViewThatFits(in: .vertical) {
                    pageBar(onPhoto: true, vertical: true)
                    .gesture(railSwipe)
                    // Clear of a full-bleed frame's border, which is printed over the art's outer edge.
                    .padding(.trailing, 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    VStack(alignment: .trailing, spacing: 2) {
                        Spacer(minLength: 0)
                        pageBar(onPhoto: true).frame(width: 80)
                    }
                    .gesture(railSwipe)
                    .padding(.trailing, 6).padding(.bottom, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
        }
    }

    private var railSwipe: some UIGestureRecognizerRepresentable {
        ExploreRailPan(origin: .init(page: selected, epoch: reelEpoch, viewer: viewer)) { origin, delta in
            guard let target = origin.target(in: pageIDs, translation: delta, epoch: reelEpoch,
                                             viewer: viewer, authenticatedViewer: SupabaseService.currentUserId) else { return }
            // The reel can expand as this selection loads. An animated programmatic transition
            // can complete against the old page list and advance again after the reel arrives.
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { selected = target }
        }
    }

    private var pager: some View {
        Color(.secondarySystemFill)
            .frame(maxWidth: .infinity)
            .aspectRatio(NukeSize.heroPhotoAspect, contentMode: .fit)
            .overlay {
                TabView(selection: $selected) {
                    ForEach(pageIDs, id: \.self) { id in
                        page(id).tag(id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            // The foil is printed on each photo page (photoPage), so it moves with its photo; the price and the
            // clock below sit on the frame, above it.
            // The price, clock and doors sit still on the card while only the photos page underneath. They show
            // on the photo pages; the map and clock pages are their own content.
            .overlay(alignment: .bottom) {
                if selected.kind == .photos && !glassOn {
                    LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if selected.kind == .photos && !glassOn {
                    ExploreCardOverlay(item: item, hasBidReading: hasBidReading, onDrill: onDrill,
                                       rail: item.liveStatusUnavailable ? nil : ExplorePriceRail.make(item: item, estimate: finish, fresh: finishFresh),
                                       onWhy: whyAction)
                        .padding(NukeSpace.lg)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: selected.kind)
            // How many were built, cited: the fact the scarcity foil answers. Opens the production source.
            .overlay(alignment: .topLeading) {
                if !glassOn, selected == .photo(0), let foil, let built = foil.builtText {
                    Button {
                        if let s = foil.productionUrl, let url = URL(string: s) { openURL(url) }
                    } label: {
                        Text("\(foil.tierLabel) · \(built)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.black.opacity(0.55), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(NukeSpace.sm)
                    .accessibilityIdentifier("explore-card-scarcity")
                }
            }
            .overlay {
                if #available(iOS 26, *), glassOn {
                    glassOverlay
                }
            }
            .overlay(alignment: .topLeading) {
                if !glassOn, case .photo(let i) = selected, let source = currentArt?.source(at: i) {
                    Text(source)
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 220, alignment: .leading)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(.black.opacity(0.65), in: Capsule())
                        .padding(NukeSpace.sm)
                        .accessibilityIdentifier("explore-photo-source")
                }
            }
            .overlay(alignment: .topTrailing) {
                if !glassOn, case .photo(let i) = selected,
                   let text = ExplorePhotos.counter(index: i, total: photoURLs.count, reelKnown: reel != nil) {
                    Text(text)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(NukeSpace.sm)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: NukeRadius.hero, style: .continuous))
            .shadow(color: .black.opacity(glassOn ? 0 : 0.12), radius: 10, y: 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("explore-card-pager")
    }

    /// The glass layer: fixed over the pager, so only the photos page underneath (the #3740 rule). It stays
    /// mounted across pages and morphs its glass away on the map, clock and listing pages.
    @available(iOS 26, *)
    private var glassOverlay: some View {
        var counter: String?
        var source: String?
        if case .photo(let i) = selected {
            counter = ExplorePhotos.counter(index: i, total: photoURLs.count, reelKnown: reel != nil)
            source = currentArt?.source(at: i)
        }
        return ExploreGlassOverlay(item: item, hasBidReading: hasBidReading, onDrill: onDrill,
                                   rail: item.liveStatusUnavailable ? nil : ExplorePriceRail.make(item: item, estimate: finish, fresh: finishFresh),
                                   onWhy: whyAction, counter: counter, photoSource: source,
                                   visible: selected.kind == .photos)
    }

    @ViewBuilder private func page(_ id: PageID) -> some View {
        switch id {
        case .photo(let i):
            if i > 0 && awaitingReel && i >= photoURLs.count {
                Color(.tertiarySystemFill)
                    .overlay { ProgressView() }
                    .accessibilityLabel(Text("More photos"))
            } else {
                photoPage(i)
            }
        case .location: locationPage
        case .analytics: analyticsPage
        case .listing: listingPage
        }
    }

    // MARK: Photo page

    private func photoPage(_ i: Int) -> some View {
        let urls = photoURLs
        let url = i < urls.count ? urls[i] : item.image
        return BrowseCardPhoto(url: CardArtGate.photoURL(url))
            .cardFoil(isGlass ? nil : foil, live: item.kind == .live ? CardFoilLive.strength(endsAt: item.endsAt) : nil, sheet: i)
            .contentShape(Rectangle())
            .onTapGesture { openProfile() }
            .accessibilityLabel(Text(reel == nil ? "Photo" : "Photo \(i + 1) of \(urls.count)"))
    }

    // MARK: Location page

    /// The map is built only when its page is the selected one or next to it, and then kept.
    private var mapNear: Bool {
        let ids = pageIDs
        guard let at = ids.firstIndex(of: .location), let now = ids.firstIndex(of: selected) else { return false }
        return abs(at - now) <= 1
    }

    @ViewBuilder private var locationPage: some View {
        if let lat = item.lat, let lng = item.lng, ExplorePagePlan.hasCoordinates(item) {
            let center = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            ZStack(alignment: .bottomLeading) {
                if mapNear || mapWarm {
                    // Still on purpose: the pager's swipe must keep working over the map.
                    Map(initialPosition: .region(MKCoordinateRegion(center: center,
                                                                    span: MKCoordinateSpan(latitudeDelta: 0.6, longitudeDelta: 0.6))),
                        interactionModes: []) {
                        Marker(item.location ?? "Listing area", coordinate: center)
                    }
                    .mapStyle(.standard)
                    .allowsHitTesting(false)
                } else {
                    Color(.tertiarySystemFill)
                }
                Text("Approximate point, rounded to about a kilometre.")
                    .font(.caption2)
                    .padding(.horizontal, NukeSpace.sm).padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(NukeSpace.md)
                    .allowsHitTesting(false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Map of the listing's area, \(item.location ?? "location recorded")"))
        }
    }

    // MARK: Analytics page

    /// The listing's own clock only (a classified's age; a lot's listed date and length). The cohort evidence
    /// is on the price rail and its stack, so it is not repeated here.
    private var analyticsPage: some View {
        let reading = ExploreAnalytics.reading(for: item, now: Date())
        var rows: [(symbol: String, text: String)] = []
        if let t = reading.age { rows.append(("clock", t)) }
        return VStack(alignment: .leading, spacing: NukeSpace.md) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Label(row.text, systemImage: row.symbol).font(.nukeHeadline).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(NukeSpace.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.secondarySystemGroupedBackground))
        .accessibilityElement(children: .combine)
    }

    // MARK: Listing page

    private var listingPage: some View {
        Button { openListing() } label: {
            VStack(spacing: NukeSpace.md) {
                if let url = item.sourceLogoURL { NukeSourceLogo(url: url, name: item.source) } else { NukePill(text: item.source) }
                Text("Opening \(item.source)…").font(.nukeDetail).foregroundStyle(.secondary)
                Image(systemName: "arrow.up.right.square").font(.title3).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.secondarySystemGroupedBackground))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Opens \(item.source) in the browser."))
    }

    // MARK: Indicator and title

    /// A thin segment per kind of page; the one you are on is filled.
    @ViewBuilder private var indicator: some View {
        if #available(iOS 26, *), glassOn {
            ExploreGlassPageKinds(kinds: pagerKinds, selected: selected.kind) { kind in
                jump(to: kind)
            }
        } else {
            classicIndicator
        }
    }

    /// The first page of a kind (photos return to the cover). Settling on the listing opens it, as a swipe does.
    private func jump(to kind: ExplorePageKind) {
        let target: PageID?
        switch kind {
        case .photos: target = .photo(0)
        case .location: target = .location
        case .analytics: target = .analytics
        case .listing: target = .listing
        }
        guard let target, pageIDs.contains(target) else { return }
        withAnimation(ExploreGlassMotion.curve) { selected = target }
    }

    private var classicIndicator: some View { pageBar(onPhoto: false) }

    /// One segment per page kind. On a photo it is white over the image (the framed card's art window); vertical,
    /// it is a column of short marks heading the card's action rail.
    private func pageBar(onPhoto: Bool, vertical: Bool = false) -> some View {
        let kinds = pagerKinds
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: onPhoto ? 3 : 4))
        return layout {
            ForEach(kinds, id: \.rawValue) { kind in
                Capsule()
                    .fill(kind == selected.kind
                          ? (onPhoto ? Color.white : Color.primary)
                          : (onPhoto ? Color.white.opacity(0.35) : Color(.tertiarySystemFill)))
                    .frame(width: vertical ? 3 : nil, height: vertical ? 12 : (onPhoto ? 3 : 4))
                    .frame(maxWidth: vertical ? nil : .infinity)
            }
        }
        .padding(.horizontal, onPhoto ? 0 : NukeSpace.xs)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.15), value: selected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Page: \(selected.kind.rawValue)"))
    }

    /// The feed card's footer: what the listing says (facts, when it was seen), the configuration chips and the
    /// source door. The name, year and make wordmark, and location are the card's own (NukeVehicleCard, feed).
    @ViewBuilder private var feedFacts: some View {
        if let facts = footerLine {
            Text(facts).font(.nukeDetail).foregroundStyle(.secondary).lineLimit(2)
        }
        let traits = ExploreVehicleTraits.of(item)
        if !traits.chips.isEmpty {
            HStack(spacing: 6) {
                ForEach(traits.chips, id: \.self) { chip in
                    Text(chip)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.fill.tertiary, in: .capsule)
                }
            }
            .padding(.top, 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(traits.chips.joined(separator: ", ")))
        }
        // The source's mark already sits on the photo, beside the price; a second one under the name is repeat data.
        if !sourceOnPhoto {
            ExploreSourceDoor(item: item, onDrill: onDrill).padding(.top, 2)
        }
    }

    /// The footer's line: the listing's real age leads when the board carried its posted time,
    /// then what the listing says and when Nuke saw it. With no posted time the line is exactly
    /// what it was before the age existed — no placeholder, no shift.
    private var footerLine: String? {
        guard let age = ExploreAnalytics.faceAge(for: item, now: Date()) else {
            return NukeDisplay.joined([item.facts, item.seen])
        }
        return NukeDisplay.joined([age, item.facts, item.seen])
    }

    /// True when the price rail on the photo carries the source's mark (ExplorePriceRailView).
    private var sourceOnPhoto: Bool {
        guard item.sourceLogoURL != nil, item.amount != nil, !item.liveStatusUnavailable else { return false }
        let rail = ExplorePriceRail.make(item: item, estimate: finish, fresh: finishFresh)
        return rail.hasBand || rail.rough != nil
    }

    // MARK: Actions under the card

    private var viewer: String? { session.viewerId }
    @EnvironmentObject private var saveSelection: VehicleSaveSelection
    private var canFollow: Bool { item.vehicleId != nil && viewer != nil && viewer == SupabaseService.currentUserId }
    private var shownFollowing: Bool { followViewer == viewer && following == true }

    @ViewBuilder private var actions: some View {
        if #available(iOS 26, *), glassOn {
            ExploreGlassToolbar { actionButtons }
        } else {
            actionButtons
        }
    }

    private var actionButtons: some View { actionButtons(compact: false) }

    /// Compact: icon-only glass buttons sized for the card's art window; the titles stay as accessibility labels.
    private func actionButtons(compact: Bool, vertical: Bool = false, offPhoto: Bool = false) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: compact ? -4 : NukeSpace.xs))
                              : AnyLayout(HStackLayout(spacing: compact ? -4 : 0))
        return layout {
            if let vehicle = item.vehicleId {
                actionButton("Save", "bookmark", compact: compact, offPhoto: offPhoto) { saveSelection.select(vehicle, title: item.title, viewer: viewer) }
                    .accessibilityLabel("Save to collection")
                actionButton("Comments", "bubble.left", compact: compact, offPhoto: offPhoto) {
                    record(.commentOpen)
                    onOpenDiscussion(item)
                }
            }
            if canFollow {
                actionButton(followNeedsCheck ? "Check follow" : (shownFollowing ? "Following" : "Follow"),
                             shownFollowing ? "checkmark.circle.fill" : "plus.circle", compact: compact, offPhoto: offPhoto) {
                    Task { await follow() }
                }
                .disabled(followBusy)
            }
            if let link = item.link {
                ShareLink(item: link) { ExploreActionLabel(symbol: "square.and.arrow.up", title: "Share", compact: compact, offPhoto: offPhoto) }
                    .simultaneousGesture(TapGesture().onEnded {
                        tick += 1
                        record(.share)
                    })
                actionButton("Listing", "arrow.up.right.square", compact: compact, offPhoto: offPhoto) { openListing() }
            }
        }
        .buttonStyle(.plain)
    }

    private func actionButton(_ title: String, _ symbol: String, compact: Bool = false, offPhoto: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button {
            tick += 1
            action()
        } label: {
            ExploreActionLabel(symbol: symbol, title: title, compact: compact, offPhoto: offPhoto)
        }
    }

    // MARK: Press menu

    @ViewBuilder private var menu: some View {
        let hasTaste = ExplorePreferences.key(item) != nil
        if let vehicle = item.vehicleId {
            Button("Save to collection", systemImage: "bookmark") { saveSelection.select(vehicle, title: item.title, viewer: viewer) }
        }
        if item.amount != nil && !item.liveStatusUnavailable {
            Button { showWhy() } label: {
                Label(ExplorePriceRail.make(item: item, estimate: finish, fresh: finishFresh).detailsTitle,
                      systemImage: "chart.bar.doc.horizontal")
            }
        }
        Button { choose(.more) } label: { Label("Show more like this", systemImage: "hand.thumbsup") }
            .disabled(!hasTaste)
        Button { choose(.less) } label: { Label("Show less like this", systemImage: "hand.thumbsdown") }
            .disabled(!hasTaste)
        Button(role: .destructive) { choose(.hide) } label: { Label("Hide this listing", systemImage: "eye.slash") }
        if let link = item.link {
            Button { openListing() } label: { Label("Open listing", systemImage: "arrow.up.right.square") }
            Button { UIPasteboard.general.string = link.absoluteString } label: { Label("Copy link", systemImage: "doc.on.doc") }
            ShareLink(item: link) { Label("Share", systemImage: "square.and.arrow.up") }
        }
        Divider()
        Button { showFrames = true } label: { Label("Every card frame", systemImage: "rectangle.portrait.on.rectangle.portrait") }
        Picker(selection: $pinnedFrame) {
            Text("By rule").tag(TradingCardChoice.rule)
            ForEach(TradingCardFrame.allCases) { f in Text(f.name).tag(f.rawValue) }
            Text("Classic 4:3").tag(TradingCardChoice.classic)
        } label: {
            Label("Card frame", systemImage: "rectangle.portrait")
        }
        .pickerStyle(.menu)
    }

    private func choose(_ choice: ExploreSignalEvent.Choice) {
        record(.choice) { $0.choice = choice }
        onChoice(choice, item)
    }

    // MARK: Actions

    /// A long press on the price opens the stack, when the card has a price.
    private var whyAction: (() -> Void)? {
        guard item.amount != nil, !item.liveStatusUnavailable else { return nil }
        return { showWhy() }
    }

    private func showWhy() {
        record(.press)
        onWhy(item)
    }

    private func openProfile() {
        record(.openProfile)
        onOpenProfile(item)
    }

    private func openListing() {
        #if DEBUG
        if FixtureBackend.isActive && ProcessInfo.processInfo.environment["NUKE_FIXTURE_REEL_ACCOUNT"] == "1" { return }
        #endif
        guard let link = item.link else { return }
        Haptics.drill(depth: 1)
        record(.openListing)
        openURL(link)
    }

    /// The server writer toggles. Read before every change and only toggle if
    /// the fresh state differs from the action the person actually selected.
    /// An uncertain write requires a read-only check before another toggle.
    private func follow() async {
        guard let vid = item.vehicleId?.uuidString.lowercased(), let user = viewer,
              scenePhase == .active, !followBusy else { return }
        followBusy = true
        defer { followBusy = false }
        let epoch = followEpoch
        let checkOnly = followNeedsCheck
        let desired = !shownFollowing
        var writing = false
        func current() -> Bool {
            !Task.isCancelled && viewer == user && SupabaseService.currentUserId == user
                && scenePhase == .active && followEpoch == epoch
        }
        do {
            let engagement: VehicleEngagement = try await SupabaseService.client
                .rpc("get_vehicle_engagement", params: ["p_vehicle_id": vid])
                .execute().value
            guard current() else { return }
            following = engagement.is_following; followViewer = user
            followNeedsCheck = false; followMessage = nil
            if checkOnly || engagement.is_following == desired { return }
            writing = true
            let reply: ExploreFollowReply = try await SupabaseService.client
                .rpc("record_interaction", params: ["p_kind": "follow", "p_target_type": "vehicle", "p_target_id": vid])
                .execute().value
            guard current() else { return }
            if reply.ok == false {
                followMessage = "Nuke didn't change follow. Try again."
                return
            }
            guard reply.ok == true, reply.kind == "follow", let actual = reply.following else {
                following = nil; followNeedsCheck = true
                followMessage = "Couldn't confirm the follow change. Tap Check follow to see its current status."
                return
            }
            following = actual
            if actual != desired {
                followNeedsCheck = true
                followMessage = "Follow status changed. Tap Check follow to see its current status."
                return
            }
            followTick += 1
            if actual { record(.follow) }
        } catch {
            guard current() else { return }
            following = nil; followNeedsCheck = true
            followMessage = writing
                ? "Couldn't confirm the follow change. Tap Check follow to see its current status."
                : "Couldn't check follow status. Tap Check follow to try again."
        }
    }

    // MARK: Selection, photos, signals

    private func selectionChanged(_ now: PageID) {
        if now != .listing { lastBeforeListing = now }
        if now == .location { mapWarm = true }
        if now != .photo(0) { loadReel() }
        if let idx = pageIDs.firstIndex(of: now), idx > tracker.maxPageIndex {
            tracker.maxPageIndex = idx
            tracker.maxPageKind = now.kind
        }
        if case .photo(let i) = now, i < photoURLs.count {
            if i > tracker.maxPhoto { tracker.maxPhoto = i }
            prefetchPhotos(after: i)
        }
        if now == .listing {
            // The pager has settled on the last page: go to the listing, then come back to the page before it.
            openListing()
            let back = lastBeforeListing
            Task {
                try? await Task.sleep(nanoseconds: 450_000_000)
                if selected == .listing {
                    withAnimation { selected = pageIDs.contains(back) ? back : .photo(0) }
                }
            }
        }
    }

    /// Anchor page one to the current offer. The vehicle gallery may
    /// include another sale or owner. Look for measured art when the
    /// listing has no cover, then keep the alternate's attribution.
    private func loadMeasuredArt() async {
        let scope = artScope
        let epoch = reelEpoch
        func stillOnCover() -> Bool {
            !Task.isCancelled && !reelAsked && selected == .photo(0) && epoch == reelEpoch
                && scope.matches(artScope, authenticatedViewer: SupabaseService.currentUserId)
        }
        guard displayFrame == .graded, CardArtGate.photoURL(scope.cover) == nil,
              currentArt == nil, stillOnCover(), let vid = scope.vehicle?.uuidString.lowercased(),
              let frames = await CardArtReads.frames(vid), stillOnCover() else { return }
        let candidates = frames.filter { CardArtGate.photoURL($0.image_url) != nil }
        guard let pick = CardArtGate.choose(candidates) else { return }
        let lead = candidates[pick.index]
        // Keep the cover on screen while the one chosen request resolves.
        // The photo view consumes this same decoded cache entry.
        guard let url = CardArtGate.photoURL(lead.image_url), url != CardArtGate.photoURL(scope.cover),
              let image = await RemoteImageCache.shared.image(url, maxPixel: CardArtGate.decodeLimit),
              stillOnCover() else { return }
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard CardArtGate.matchesMeasurement(lead, pixels: pixels) else { return }
        acquiredArt = BrowseCardArt(scope: scope, lead: lead.image_url)
    }

    private func loadReel() {
        let reader = viewer
        guard reader == SupabaseService.currentUserId, !reelAsked,
              let vid = item.vehicleId?.uuidString.lowercased() else { return }
        let epoch = reelEpoch
        let scope = artScope
        reelAsked = true
        Task {
            let rows = await ExploreCardReads.rows(vid)
            guard epoch == reelEpoch, scope.matches(artScope, authenticatedViewer: SupabaseService.currentUserId) else { return }
            guard let rows else {
                reelFailed = true
                if case .photo(let i) = selected, i >= photoURLs.count { selected = .photo(0) }
                return
            }
            acquiredArt = BrowseCardArt(scope: scope, lead: currentArt?.lead, rows: rows)
            if case .photo(let i) = selected {
                if i >= photoURLs.count {
                    selected = .photo(0)
                } else {
                    // The reserved page has become a real photo without changing
                    // its ID, so account for the loaded photo here as well.
                    selectionChanged(selected)
                }
            }
            prefetchPhotos(after: 0)
        }
    }

    /// The next two photos are fetched and decoded ahead, at the size the page draws them.
    private func prefetchPhotos(after i: Int) {
        let urls = photoURLs
        guard i + 1 < urls.count else { return }
        for j in (i + 1)...min(i + 2, urls.count - 1) {
            if let u = CardArtGate.photoURL(urls[j]) {
                Task(priority: .utility) { _ = await RemoteImageCache.shared.image(u, maxPixel: CardArtGate.decodeLimit) }
            }
        }
    }

    private func record(_ kind: ExploreSignalEvent.Kind, mutate: ((inout ExploreSignalEvent) -> Void)? = nil) {
        var event = ExploreSignalEvent.make(kind, item: item, position: position)
        event.pageKind = selected.kind.rawValue
        event.pageIndex = pageIDs.firstIndex(of: selected)
        if case .photo(let i) = selected { event.photoIndex = i }
        mutate?(&event)
        let final = event
        let owner = ExploreSignalLog.captureOwner(viewer: viewer)
        let completesExposure = kind == .dwell || kind == .page || kind == .photo
        let uploadOwner = completesExposure && owner != tracker.uploadOwner ? nil : owner
        Task { await ExploreSignalLog.shared.append(final, uploadOwner: uploadOwner) }
    }

    private func updateExposure() {
        if tracker.inViewport && scenePhase == .active { began() } else { ended() }
    }

    /// The card is more than half in view: one impression, and the pager's reach starts from where it is.
    private func began() {
        guard tracker.visibleSince == nil else { return }
        tracker.uploadOwner = ExploreSignalLog.captureOwner(viewer: viewer)
        tracker.visibleSince = Date()
        tracker.maxPageIndex = pageIDs.firstIndex(of: selected) ?? 0
        tracker.maxPageKind = selected.kind
        if case .photo(let i) = selected { tracker.maxPhoto = i } else { tracker.maxPhoto = 0 }
        record(.impression)
    }

    /// It left the screen: how long it was in view, the furthest page and the furthest photo reached.
    private func ended() {
        guard let since = tracker.visibleSince else { return }
        tracker.visibleSince = nil
        // The writer clamps at an hour; clamp here too so the stored line is what the server keeps.
        let ms = min(max(Int(Date().timeIntervalSince(since) * 1000), 0), 3_600_000)
        let pageIndex = tracker.maxPageIndex, pageKind = tracker.maxPageKind, photo = tracker.maxPhoto
        record(.dwell) { $0.dwellMs = ms }
        record(.page) { $0.pageIndex = pageIndex; $0.pageKind = pageKind.rawValue }
        if photo > 0 { record(.photo) { $0.photoIndex = photo } }
        Task { await ExploreSignalLog.shared.flushIfEnabled() }
    }
}

/// An icon over a short word, at least 44 points tall; the row under the card shares four of them.
private struct ExploreActionLabel: View {
    let symbol: String
    let title: String
    var compact = false
    /// Inside the perimeter's glass capsule: a plain glyph in the label colour, the capsule is the glass.
    var offPhoto = false

    var body: some View {
        if compact && offPhoto {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityLabel(title)
        } else if compact {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .glassEffect(.regular.interactive(), in: .circle) // glass-control: card action button
                .frame(minWidth: NukeSize.minTap, minHeight: NukeSize.minTap)
                .contentShape(Rectangle())
                .accessibilityLabel(title)
        } else {
            full
        }
    }

    private var full: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 18, weight: .regular))
            Text(title).font(.caption2)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap)
        .contentShape(Rectangle())
    }
}
