// GlassCardPress.swift — makes cars' cards off the main thread, one after the other, and keeps the last few.

import CoreGraphics
import Foundation

actor GlassCardPress {
    static let shared = GlassCardPress()

    /// The photos made ready. One takes about 13 MB; the oldest go first past 80 MB, and the system clears them when memory runs short.
    private let grounds: NSCache<NSString, GlassCardGround> = {
        let kept = NSCache<NSString, GlassCardGround>()
        kept.totalCostLimit = 80 << 20
        return kept
    }()
    private lazy var rain = GlassCardFace.rain()

    /// The card of one car: its rows on its photo. nil when the rows do not make a card. `address` tells one photo from another.
    func face(_ card: GlassCardRows, photo: CGImage, address: String, cut: GlassCardCut? = nil) -> GlassCardFace? {
        // A card that was scrolled past does not hold up the one on screen.
        guard !Task.isCancelled, card.v == GlassCardRows.known, card.size.count == 2, let place = card.place else { return nil }
        let size = CGSize(width: card.size[0], height: card.size[1]), shades = card.shades ?? [], key = "\(address) \(place) \(shades.hashValue)"
        var ground = grounds.object(forKey: key as NSString)
        if ground == nil {
            ground = GlassCardGround(photo: photo, key: key, place: place, shades: shades, size: size, cut: cut)
            if let ground { grounds.setObject(ground, forKey: key as NSString, cost: ground.weight) }
        }
        return ground.flatMap { GlassCardMaker.face(card, ground: $0, rain: rain) }
    }
}
