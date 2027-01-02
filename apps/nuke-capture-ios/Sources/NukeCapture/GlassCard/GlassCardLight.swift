// GlassCardLight.swift — the phone's own tilt, handed to the glass cards.

import SwiftUI

extension View {
    /// Leans every glass card below as the phone leans, one degree for one degree: the lamps stay where they are and the card
    /// moves under them, as a real one does in the hand. It stops where FoilLight stops its light: 25 degrees with the right side
    /// away, 15 with the left, 27 with the top nearer, 13 with it away. However the phone is held when a page opens is level there;
    /// a card that comes into a list (`page` false) goes by the level the list has. It rests under Reduce Motion.
    func glassCardsFollowPhone(page: Bool = true) -> some View { modifier(GlassCardFollowsPhone(page: page)) }
}

private struct GlassCardFollowsPhone: ViewModifier {
    let page: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var light = FoilLight.shared
    @State private var attached = false

    func body(content: Content) -> some View {
        content
            .environment(\.glassCardTilt, reduceMotion ? GlassCardView.rest : GlassCardTilt.lean(for: light.vector))
            .onAppear { if !reduceMotion, !attached { attached = true; light.attach(); if page { light.level() } } }
            .onDisappear { if attached { attached = false; light.detach() } }
    }
}

enum GlassCardTilt {
    /// The card's lean for where the shared light sits. FoilLight moves its light four units for a radian of tilt, so this gives
    /// the phone's angle back: rolled right, the right side goes away; pitched up, the top comes nearer.
    static func lean(for light: CGPoint) -> SIMD2<Float> {
        let degrees = 180 / Double.pi / 4
        return GlassCardView.rest + SIMD2(Float((light.x - FoilLight.rest.x) * degrees), Float((FoilLight.rest.y - light.y) * degrees))
    }
}
