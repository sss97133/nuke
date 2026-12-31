// VehicleGlassCard.swift — a car's own glass card in the Cars tab.
//
// Postgres builds the card: vehicle_card_layers joins the car's rows to the rule rows and returns every layer with its place, finish
// and words. The phone makes the photo ready, draws the layers in glass (GlassCard/) and opens the rows behind the part that is
// tapped. A car whose card cannot be read or drawn keeps the printed card (TradingCard.swift).

import SwiftUI

/// One row of vehicle_card_layers. A card this version cannot read is nil, so one of them does not take the others with it.
struct VehicleCardRow: Decodable, Sendable {
    let vehicleId: UUID
    let card: GlassCardRows?

    enum CodingKeys: String, CodingKey { case vehicleId = "vehicle_id", card }

    init(from decoder: Decoder) throws {
        let row = try decoder.container(keyedBy: CodingKeys.self)
        vehicleId = try row.decode(UUID.self, forKey: .vehicleId)
        do { card = try row.decode(GlassCardRows.self, forKey: .card) } catch {
            NSLog("NukeCapture glass card unreadable: %@", String(describing: error))
            card = nil
        }
    }
}

@MainActor
enum VehicleCardReads {
    /// A bid changes a card, so a card that comes back on screen is read again after a minute and a half; the last one stands until then.
    static let fresh: TimeInterval = 90
    private static let reader = VehicleBatchRead<VehicleCardRow>(rpc: "vehicle_card_layers", batchSize: 12, cacheLifetime: 900, cacheCapacity: 300) { $0.vehicleId }

    static func card(_ vehicle: UUID?, maxAge: TimeInterval = fresh) async -> GlassCardRows? { await reader.row(vehicle?.uuidString, maxAge: maxAge)?.card }
    static func cached(_ vehicle: UUID?) -> GlassCardRows? { reader.cached(vehicle?.uuidString)?.card }
    /// The car was asked for and came back without a card: its printed card is there from the first frame.
    static func hasNone(_ vehicle: UUID?) -> Bool {
        reader.cameBackEmpty(vehicle?.uuidString) || reader.cached(vehicle?.uuidString).map { $0.card == nil } ?? false
    }
    static func prefetch(_ vehicles: [UUID]) { reader.prefetch(vehicles.map(\.uuidString)) }

    /// The photo a card is printed from, at the size it is printed.
    private static func photo(_ card: GlassCardRows) async -> (image: CGImage, address: String)? {
        guard let url = CardArtGate.photoURL(card.photoURL, width: 1440), let image = await RemoteImageCache.shared.image(url, maxPixel: 1440)?.cgImage else { return nil }
        return (image, url.absoluteString)
    }

    /// A car's card, made: its photo read and cut out, its rows drawn on it. nil: there is no photo, or the rows make no card.
    static func face(_ card: GlassCardRows) async -> GlassCardFace? {
        guard let photo = await photo(card) else { return nil }
        return await GlassCardPress.shared.face(card, photo: photo.image, address: photo.address)
    }

    /// Makes a car's photo ready before its card scrolls in.
    static func prepare(_ vehicle: UUID) async {
        guard !Task.isCancelled, let rows = await card(vehicle, maxAge: 900) else { return }
        _ = await face(rows)
    }
}

/// The card on screen: a card of the make's ink with the photo on it until the glass is made, then the glass.
struct VehicleGlassCard: View {
    /// nil while the rows are being read.
    let card: GlassCardRows?
    /// nil while the card is being made.
    let face: GlassCardFace?
    /// The listing's own cover, on screen from the start.
    let cover: String?
    /// The tapped layer, for a place that has a page of its own. Returns false to open the card's panel.
    let onPlace: (GlassCardRows.Layer) -> Bool
    let onOpen: () -> Void
    /// The glass cannot be worked out on this phone.
    let onFailed: () -> Void

    @State private var shown = false
    @State private var open: GlassCardPlace?
    @Environment(\.accessibilityReduceMotion) private var still

    private static let size = CGSize(width: 63, height: 88)

    var body: some View {
        GeometryReader { g in
            let u = g.size.width / Self.size.width
            ZStack {
                // The board stays under the glass until that stands on it.
                waiting(u)
                    .opacity(shown ? 0 : 1)
                    .animation(shown ? ExploreGlassMotion.curve.delay(0.3) : nil, value: shown)
                if let face {
                    GlassCardView(face: face, onReady: { shown = true }, onFailed: onFailed)
                        .opacity(shown ? 1 : 0)
                        .animation(still ? nil : ExploreGlassMotion.curve, value: shown)
                }
            }
            .contentShape(.rect(cornerRadius: 3.2 * u))
            .onTapGesture { at in
                guard shown, let card, let layer = card.layer(at: CGPoint(x: at.x / u, y: at.y / u)) else { return onOpen() }
                tap(layer)
            }
        }
        .aspectRatio(Self.size, contentMode: .fit)
        .glassCardsFollowPhone(page: false)
        .onDisappear { shown = false }    // off screen the glass is let go; the board holds its place until it is back
        .sheet(item: $open) { place in
            if let card { GlassCardPanel(card: card, place: place) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.map { $0.spoken(now: ServerClock.now()) } ?? "Car card")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen() }
        .accessibilityActions {
            ForEach(places) { place in Button(place.name) { tap(place.layer) } }
        }
        .accessibilityIdentifier("glass-card")
    }

    private func tap(_ layer: GlassCardRows.Layer) {
        if onPlace(layer) { return }
        Haptics.drill(depth: 1)
        open = GlassCardPlace(layer: layer)
    }

    /// One action for each place of the card that opens something other than the car.
    private var places: [GlassCardPlace] {
        var seen = Set<String>()
        return (card?.layers ?? []).filter { $0.datum != nil }.map(GlassCardPlace.init).filter { !["art", "name", "make"].contains($0.layer.zone ?? "") && seen.insert($0.id).inserted }
    }

    /// The board in the make's ink, darker towards the edges as the card is, with the photo where the car will stand.
    private func waiting(_ u: CGFloat) -> some View {
        let ink = card.map { GlassCardFace.color($0.ink) } ?? Color(.systemGray3)
        return RoundedRectangle(cornerRadius: 3.2 * u, style: .continuous)
            .fill(ink.mix(with: .black, by: 0.55))
            .overlay(alignment: .top) {
                BrowseCardPhoto(url: CardArtGate.photoURL(cover))
                    .environment(\.nukePhotoMatte, Color.clear)
                    .frame(width: 56.2 * u, height: 38.6 * u)
                    .padding(.top, 9.4 * u)
                    .allowsHitTesting(false)
            }
            .clipShape(.rect(cornerRadius: 3.2 * u, style: .continuous))
    }
}
