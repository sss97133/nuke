// LivingMarble.swift: draws the marble. Every marble in the app shares one light, so a bid moves them together.

import SwiftUI

/// The one string every marble draws. Not observed: the timeline asks it for the next frame.
@MainActor
final class MarbleLight {
    static let shared = MarbleLight()
    private(set) var string = MarbleString()
    /// Which way the light runs inside the glass: the phone's tilt, and what the floating marble adds while it moves.
    private(set) var lean = CGPoint.zero
    private var leanSpeed = CGVector.zero, last: Date?
    var push = CGPoint.zero

    func pluck(_ size: Double, hot: Bool = false) { string.pluck(size, hot: hot) }

    func step(to now: Date) {
        defer { last = now }
        guard let last else { return }
        let dt = min(0.05, now.timeIntervalSince(last))
        guard dt > 0 else { return }
        string.step(dt)
        let tilt = FoilLight.shared.vector, rest = FoilLight.rest
        let goal = CGPoint(x: (tilt.x - rest.x) * 0.6 + push.x, y: -(tilt.y - rest.y) * 0.45 + push.y)
        leanSpeed.dx += ((goal.x - lean.x) * 60 - leanSpeed.dx * 7) * dt
        leanSpeed.dy += ((goal.y - lean.y) * 60 - leanSpeed.dy * 7) * dt
        lean.x += leanSpeed.dx * dt
        lean.y += leanSpeed.dy * dt
    }
}

/// Whether marbles move here: not with Reduce Motion, nor in UI tests, which wait for the screen to be still.
enum MarbleMotion {
    static var isStill: Bool {
        #if DEBUG
        if FixtureBackend.isActive { return true }
        #endif
        return false
    }
}

struct LivingMarble: View {
    /// The glass is this wide; its glow may reach a little further.
    let size: CGFloat
    /// True when it stands on Apple's clear glass: draws the light alone.
    var onGlass = false
    /// Where the line runs: 0 through the middle, 1 at the top.
    var level = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @Environment(\.displayScale) private var scale

    var body: some View {
        if reduceMotion || MarbleMotion.isStill {
            // On the glass the light stands still; the picture would fill the glass and hide the page under it.
            if onGlass { drawn().frame(width: size, height: size) } else { Image("NukeMarble").resizable().interpolation(.high).scaledToFit().frame(width: size, height: size) }
        } else {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: phase != .active)) { time in
                let _ = MarbleLight.shared.step(to: time.date)
                drawn()
            }
            .frame(width: size, height: size)
            .onAppear { FoilLight.shared.attach() }
            .onDisappear { FoilLight.shared.detach() }
        }
    }

    private func drawn() -> some View {
        let light = MarbleLight.shared, wave = light.string.waves(leanX: light.lean.x), heat = light.string.heat
        return Color.black.frame(width: size * 1.25, height: size * 1.25)
            .colorEffect(ShaderLibrary.nukeMarble(
                .float2(size * 1.25, size * 1.25), .float(scale), .float3(wave[0], wave[1], wave[2]), .float3(wave[3], wave[4], wave[5]),
                .float4(light.lean.y * 0.38 * (level == 0 ? 1 : 0.4) + level, heat, light.string.hit * 0.7, 0.6 + 0.4 * min(1, max(0, heat - 0.3) * 1.6)),
                .float(light.string.phase * (1 + heat * 2)), .float(onGlass ? 1 : 0)))
    }
}
