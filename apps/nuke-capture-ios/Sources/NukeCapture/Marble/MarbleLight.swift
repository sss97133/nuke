// MarbleLight.swift: how the marble moves. Two plain models with no drawing in them, so the tests can run them.
//
//   MarbleString   the line of light, a string held at both sides. A bid plucks it: a bigger jump plucks harder,
//                  and only a bid in its auction's last two minutes makes it hot. Hot fades in seconds.
//   MarbleBody     the marble itself: it has weight, rolls on when thrown, bounces, and springs back round.
//
// The numbers are the website's (nuke_frontend/src/pages/live/marble.ts and body.ts).

import CoreGraphics
import Foundation

struct MarbleString: Equatable {
    static let restHeat = 0.22
    private static let speed = [2.3, 3.7, 5.0, 6.2, 7.4, 8.5], drag = [0.34, 0.45, 0.6, 0.8, 1.0, 1.25]
    private(set) var place = [Double](repeating: 0, count: 6)
    private var velocity = [Double](repeating: 0, count: 6)
    private(set) var heat = restHeat, hit = 0.0, phase = 0.0
    private var pace = 0.0, side = 1.0

    /// size 0 to 1: how far this jumped over the bid before it.
    mutating func pluck(_ size: Double, hot: Bool = false) {
        let force = 0.42 + 0.9 * tanh(max(size, 0.005) * 3) + (hot ? 0.3 : 0)
        side = -side
        for k in 0..<6 { velocity[k] += side * force * 1.3 * sin(Double(k + 1) * .pi * (0.2 + 0.6 * min(size, 1))) / (1 + Double(k) * 0.42) }
        hit = min(1.15, hit + 0.35 + force * 0.4)
        if hot { heat = min(1.12, heat + 0.5) }
        pace = min(1, pace + 0.16)
    }

    mutating func step(_ dt: Double) {
        guard dt > 0 else { return }
        let n = max(1, Int((dt / 0.008).rounded(.up))), h = dt / Double(n)
        for _ in 0..<n {
            phase += h
            for k in 0..<6 {
                velocity[k] += h * (-Self.speed[k] * Self.speed[k] * place[k] - 2 * Self.drag[k] * velocity[k])
                place[k] += h * velocity[k]
            }
        }
        hit *= exp(-dt * 2.4)
        heat += (Self.restHeat - heat) * (1 - exp(-dt * 0.5))
        pace *= exp(-dt * 0.12)
    }

    /// The six waves as drawn: soft-limited so a hard pluck stays inside the glass, with a slow breath when nothing happens.
    func waves(leanX: Double) -> [Double] {
        var a = place.enumerated().map { k, v in let most = 0.42 / (1 + Double(k) * 0.35); return most * tanh(v / most) }
        let breath = 0.055 + 0.06 * pace
        a[0] += breath * sin(phase * 0.7)
        a[1] += breath * sin(phase * 1.13 + 1) + leanX * 0.3
        a[2] += breath * 0.5 * sin(phase * 1.9 + 2)
        return a
    }
}

struct MarbleBody: Equatable {
    var place = CGPoint.zero, velocity = CGVector.zero, held = false
    /// How far it is pulled out of round, and along which line.
    private(set) var stretch = 0.0, along = 0.0
    private var stretchSpeed = 0.0
    /// How wide it is and is becoming, and the place that draws it: nil lets it roll.
    private(set) var span = 76.0
    var spanGoal = 76.0, home: CGPoint?
    private var spanSpeed = 0.0

    /// Fingers hold its width; it springs on from there when they let go.
    mutating func widen(to width: Double) { span = width; spanSpeed = 0 }
    mutating func arrive() { if let home { place = home }; velocity = .zero; span = spanGoal; spanSpeed = 0; stretch = 0; stretchSpeed = 0 }

    mutating func pinch(_ scale: Double, along angle: Double) {
        stretch = max(-0.45, min(0.45, log(max(0.1, scale)) * 0.6))
        along = angle
        stretchSpeed = 0
    }

    /// One step inside the room its centre may use. Returns how hard it struck an edge, 0 when it did not.
    mutating func step(_ dt: Double, room: CGRect, squeezed: Bool = false) -> Double {
        var struck = 0.0
        if !squeezed, span != spanGoal || spanSpeed != 0 {
            spanSpeed += ((spanGoal - span) * 230 - spanSpeed * 24) * dt; span = max(20, span + spanSpeed * dt)
            if abs(spanGoal - span) < 0.3, abs(spanSpeed) < 4 { span = spanGoal; spanSpeed = 0 }
        }
        if held {
            let d = exp(-dt * 9); velocity.dx *= d; velocity.dy *= d
        } else if let home {
            velocity.dx += ((home.x - place.x) * 190 - velocity.dx * 23) * dt; velocity.dy += ((home.y - place.y) * 190 - velocity.dy * 23) * dt
            place.x += velocity.dx * dt; place.y += velocity.dy * dt
            if hypot(home.x - place.x, home.y - place.y) < 0.4, hypot(velocity.dx, velocity.dy) < 8 { place = home; velocity = .zero }
        } else {
            place.x += velocity.dx * dt; place.y += velocity.dy * dt
            let slow = exp(-dt * 2.6); velocity.dx *= slow; velocity.dy *= slow
            var hitX = 0.0, hitY = 0.0
            if place.x < room.minX { hitX = velocity.dx; place.x = room.minX; velocity.dx = abs(velocity.dx) * 0.55 }
            else if place.x > room.maxX { hitX = velocity.dx; place.x = room.maxX; velocity.dx = -abs(velocity.dx) * 0.55 }
            if place.y < room.minY { hitY = velocity.dy; place.y = room.minY; velocity.dy = abs(velocity.dy) * 0.55 }
            else if place.y > room.maxY { hitY = velocity.dy; place.y = room.maxY; velocity.dy = -abs(velocity.dy) * 0.55 }
            let hard = min(1, hypot(hitX, hitY) / 1400)
            if hard > 0.04 { struck = hard; along = abs(hitX) > abs(hitY) ? 0 : .pi / 2; stretchSpeed -= hard * 7 }
            if hypot(velocity.dx, velocity.dy) < 6 { velocity = .zero }
        }
        if !squeezed {
            stretchSpeed += (-stretch * 260 - stretchSpeed * 9) * dt
            stretch = max(-0.45, min(0.45, stretch + stretchSpeed * dt))
            if abs(stretch) < 0.001, abs(stretchSpeed) < 0.01 { stretch = 0; stretchSpeed = 0 }
        }
        return struck
    }

    var resting: Bool { !held && stretch == 0 && velocity == .zero && span == spanGoal && (home == nil || home == place) }
}
