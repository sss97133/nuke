import SwiftUI
import CoreMotion

// Starlight foil on a live lot's photo.
//
// The finish answers one fact: this lot is open right now. It is the Base Set starlight from the Holo working
// group's pattern library (CardFoil.metal), lit by how the phone is held. It gets stronger as the close nears and
// is gone at the hammer: an ended or unknown close shows no foil. It is light only, drawn under the price, the
// clock and every other mark, so it never moves, hides or recolours information. No rarity ladder: Skylar has not
// confirmed one (docs/PRODUCT_BRIEF.md, section 2).

/// What finish a card wears, decided from the lot's own clock.
enum CardFinish: Equatable {
    case starlight(strength: Double)

    /// Starlight for an open lot: 0.4 three days or more out, rising to 1 at the close. Nil once it has ended
    /// or when the close is unknown.
    static func live(endsAt: Date?, now: Date = ServerClock.now()) -> CardFinish? {
        guard let endsAt else { return nil }
        let left = endsAt.timeIntervalSince(now)
        guard left > 0 else { return nil }
        let window: TimeInterval = 72 * 3600
        let toward = 1 - min(left, window) / window
        return .starlight(strength: 0.4 + 0.6 * toward)
    }

    var strength: Double {
        switch self { case .starlight(let s): return s }
    }
}

/// Where the light sits over the cards, from how the phone is held. One motion manager for the whole app,
/// running only while a foiled card is on screen, never under Reduce Motion or Low Power Mode.
@MainActor @Observable
final class FoilLight {
    static let shared = FoilLight()
    /// -1...1 on each axis; the rest position puts the hotspot upper left.
    private(set) var vector = CGPoint(x: -0.35, y: -0.5)

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var reference: CMAttitude?
    @ObservationIgnored private var users = 0

    func attach() {
        users += 1
        guard users == 1, motion.isDeviceMotionAvailable,
              !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 60.0
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] m, _ in
            guard let self, let a = m?.attitude else { return }
            MainActor.assumeIsolated {
                // How the phone is held when the first foiled card appears becomes level.
                if self.reference == nil { self.reference = a.copy() as? CMAttitude }
                if let r = self.reference { a.multiply(byInverseOf: r) }
                // About 8 degrees of tilt walks the light across the card.
                let tx = max(-1.4, min(1.4, -0.35 + a.roll * 4.0))
                let ty = max(-1.4, min(1.4, -0.5 + a.pitch * 4.0))
                self.vector = CGPoint(x: self.vector.x + (tx - self.vector.x) * 0.22,
                                      y: self.vector.y + (ty - self.vector.y) * 0.22)
            }
        }
    }

    func detach() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        motion.stopDeviceMotionUpdates()
        reference = nil
    }
}

/// The foil layer itself. Put it over a photo and under anything drawn on the photo.
struct CardFoilLayer: View {
    let finish: CardFinish
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var light = FoilLight.shared
    @State private var attached = false

    var body: some View {
        let v = reduceMotion ? CGPoint(x: -0.35, y: -0.5) : light.vector
        let strength = Float(finish.strength)
        Rectangle()
            .fill(.white)
            .visualEffect { content, proxy in
                content.colorEffect(ShaderLibrary.nukeStarlight(
                    .float2(proxy.size), .float2(Float(v.x), Float(v.y)), .float(strength)))
            }
            .blendMode(.plusLighter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { if !reduceMotion && !attached { attached = true; light.attach() } }
            .onDisappear { if attached { attached = false; light.detach() } }
    }
}

extension View {
    /// Starlight over this view when the finish is set; nothing otherwise.
    @ViewBuilder func cardFoil(_ finish: CardFinish?) -> some View {
        if let finish {
            overlay { CardFoilLayer(finish: finish) }
        } else {
            self
        }
    }
}

#Preview("Starlight, near the close") {
    Color(.secondarySystemFill)
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
        .overlay { Image(systemName: "car.side.fill").resizable().scaledToFit().padding(40).foregroundStyle(.red) }
        .cardFoil(.starlight(strength: 0.9))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding()
}
