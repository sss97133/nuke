import SwiftUI

/// Stands in for the app's phone light (CardFoil.swift), which needs the rest of the app: it holds still where TILT puts it.
@MainActor @Observable final class FoilLight {
    static let shared = FoilLight()
    nonisolated static let rest = CGPoint(x: -0.35, y: -0.5)
    let vector: CGPoint
    private init() {
        guard let t = Env.n("TILT"), t.count == 2 else { vector = Self.rest; return }
        let k = 4 * CGFloat.pi / 180, r = GlassCardView.rest
        vector = CGPoint(x: Self.rest.x + (t[0] - CGFloat(r.x)) * k, y: Self.rest.y - (t[1] - CGFloat(r.y)) * k)
    }
    func attach() {}
    func detach() {}
    func level() {}
}
