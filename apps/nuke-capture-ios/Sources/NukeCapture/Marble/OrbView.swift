// OrbView.swift: the one orb over the app. Apple's clear glass bends what is under it, also while that scrolls; our line of light runs on top.
// Pull it out of the header, throw it, hold it over a car, pinch it open and shut. Open, its keys and tools are inside the glass and the app
// behind it stays in use.

import SwiftUI
import UIKit

/// Where a header keeps the orb. It is drawn here while it is kept, and by OrbView once it is out.
struct OrbSocket: View {
    private let orb = Orb.shared
    var body: some View {
        ZStack {
            if orb.stage == .docked { NukeMarble(size: 34) } else { Circle().strokeBorder(.tertiary, lineWidth: 1).frame(width: 30, height: 30) }
        }
        .frame(width: 44, height: 44)
        .overlay { OrbGrip(socket: true, shown: true) }
    }
}

struct OrbView: View {
    static let loose = 76.0, kept = 34.0
    /// Everything inside the open orb is laid out on this and scaled with it.
    static let canvas = 380.0
    let signIn: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    /// Where it was left, as a share of the room.
    @AppStorage("marble.x") private var keptX = 1.0
    @AppStorage("marble.y") private var keptY = 0.86
    @Bindable private var orb = Orb.shared
    private let mover = OrbMover.shared
    private let bids = MarbleBids.shared

    var body: some View {
        GeometryReader { space in
            let safe = space.frame(in: .global)
            ZStack {
                if orb.stage != .docked {
                    TimelineView(.animation(minimumInterval: 1 / 60, paused: phase != .active || mover.asleep)) { time in
                        let body = mover.step(to: time.date, still: reduceMotion)
                        let clear = min(1, max(0, (body.span / mover.full - 0.5) / 0.4))
                        // Small it gives like a drop; grown, its keys stand straight.
                        let pull = body.stretch * (1 - clear)
                        ZStack {
                            LivingMarble(size: body.span, onGlass: true, level: 0.14 * clear).opacity(1 - (orb.reads ? 0.6 : 0.2) * clear).allowsHitTesting(false)
                            OrbGrip(socket: false, shown: orb.stage == .loose).accessibilityHidden(orb.stage != .loose)
                            if clear > 0 { OrbInside(signIn: signIn)
                                .frame(width: Self.canvas, height: Self.canvas).clipShape(.circle)
                                .scaleEffect(body.span / Self.canvas).opacity(clear).allowsHitTesting(clear > 0.9)
                                .accessibilityHidden(orb.stage != .open) }
                        }
                        .frame(width: body.span, height: body.span)
                        .rotationEffect(.radians(-body.along)).scaleEffect(x: exp(pull), y: exp(-pull)).rotationEffect(.radians(body.along))
                        // The glass takes its shape itself: a transform around it is applied to the glass a second time.
                        .glassEffect(.clear.tint(.black.opacity((orb.reads ? 0.74 : 0.56) * clear)), in: OrbShape(pull: pull, along: body.along)) // glass-control: the orb
                        .overlay(alignment: .top) { if let over = orb.over { name(over).offset(y: -34) } }
                        .position(x: body.place.x - safe.minX, y: body.place.y - safe.minY)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { mover.room = safe; mover.settleIn(at: CGPoint(x: safe.minX + keptX * safe.width, y: safe.minY + keptY * safe.height)) }
            .onChange(of: safe) { _, now in mover.room = now; mover.wake() }
        }
        .ignoresSafeArea(.keyboard, edges: orb.phoneKeys ? [] : .bottom)
        .onChange(of: orb.stage) { _, _ in mover.stageChanged() }
        #if DEBUG
        .task {
            guard let face = ProcessInfo.processInfo.environment["NUKE_DEBUG_ORB"], let f = Orb.Face.allCases.first(where: { "\($0)" == face }) else { return }
            try? await Task.sleep(for: .seconds(3)); mover.open(); orb.face = f
            orb.words = ProcessInfo.processInfo.environment["NUKE_DEBUG_ORB_WORDS"] ?? ""
        }
        #endif
        .onChange(of: mover.restedAt) { _, at in
            guard let at, orb.stage == .loose else { return }
            keptX = (at.x - mover.room.minX) / max(1, mover.room.width); keptY = (at.y - mover.room.minY) / max(1, mover.room.height)
        }
        .onChange(of: orb.thread.messages.count) { _, _ in orb.hear(orb.thread.messages) }
        .sheet(item: $orb.writing) { OrbLetter(act: $0) }
        .sheet(isPresented: Binding(get: { orb.handOver != nil }, set: { if !$0 { orb.handOver = nil } })) { AgentChatView(vehicleId: orb.car?.id, prompt: "Ask about any car, or the market.", opening: orb.handOver) }
        .task(id: phase) { if phase == .active, !MarbleMotion.isStill { await bids.follow() } }
        .task(id: orb.stage == .open) { if orb.stage == .open { await orb.wake() } }
        // An answer still comes in after the orb is shut; while nothing is expected nothing is asked.
        .task(id: phase == .active && (orb.stage == .open || orb.thread.works)) {
            if phase == .active, orb.stage == .open || orb.thread.works { await orb.thread.follow() }
        }
    }

    private func name(_ car: Orb.Car) -> some View {
        Text(car.name ?? "This car").font(.footnote.weight(.semibold)).lineLimit(1).fixedSize()
            .padding(.horizontal, 12).padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule) // glass-control: the car the orb is held over
            .accessibilityIdentifier("orb.over")
    }
}

/// A circle pulled out of round along one line.
private struct OrbShape: Shape {
    let pull: Double, along: Double
    func path(in rect: CGRect) -> Path {
        let about = CGAffineTransform(translationX: -rect.midX, y: -rect.midY).concatenating(CGAffineTransform(rotationAngle: -along))
            .concatenating(CGAffineTransform(scaleX: exp(pull), y: exp(-pull))).concatenating(CGAffineTransform(rotationAngle: along))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))
        return Path(ellipseIn: rect).applying(about)
    }
}

/// Carries the orb between frames, in window coordinates. `asleep` is observed, so the 60 Hz timeline stops when it lies still.
@MainActor @Observable
final class OrbMover {
    static let shared = OrbMover()
    private(set) var asleep = false
    private(set) var restedAt: CGPoint?
    @ObservationIgnored private(set) var body = MarbleBody()
    @ObservationIgnored var room = CGRect.zero
    @ObservationIgnored private var last: Date?
    @ObservationIgnored private var looked = Date.distantPast
    @ObservationIgnored fileprivate var squeezed = false
    @ObservationIgnored private var looseAt: CGPoint?
    @ObservationIgnored private var parking = false
    @ObservationIgnored private let tap = UIImpactFeedbackGenerator(style: .soft)
    @ObservationIgnored fileprivate let sockets = NSHashTable<UIView>.weakObjects()

    /// How wide it is when it is open.
    var full: Double { max(200, min(room.width - 8, room.height - 8, 420)) }
    /// The header's place on the screen now, if that screen has one.
    fileprivate var socket: CGPoint? {
        sockets.allObjects.compactMap { v -> CGPoint? in
            guard let w = v.window else { return nil }
            let f = v.convert(v.bounds, to: w); return w.bounds.contains(f) && f.width > 0 ? CGPoint(x: f.midX, y: f.midY) : nil
        }.first
    }

    func settleIn(at place: CGPoint) {
        guard body.place == .zero else { return }
        body.place = place; looseAt = place
        if Orb.shared.stage == .loose { body.widen(to: OrbView.loose); body.spanGoal = OrbView.loose }
        wake()
    }
    func wake() { if asleep { last = nil; asleep = false } }

    /// Opened, shut or let out by something other than the fingers that hold it.
    func stageChanged() {
        switch Orb.shared.stage {
        case .open: body.spanGoal = full; body.home = body.home ?? CGPoint(x: room.midX, y: room.maxY - full / 2 - 4)
        case .loose: if !parking { body.spanGoal = OrbView.loose; body.home = nil }
        case .docked: parking = false; body.home = nil
        }
        wake()
    }
    /// From the header: it starts at the size and place it is drawn at there.
    fileprivate func leaveSocket() {
        guard Orb.shared.stage == .docked, let socket else { return }
        body.place = socket; body.velocity = .zero; body.home = nil; body.widen(to: OrbView.kept); body.spanGoal = OrbView.loose; last = nil; wake()
    }
    func open() { leaveSocket(); looseAt = Orb.shared.stage == .loose ? body.place : looseAt; parking = false; body.home = nil; Orb.shared.open(Orb.shared.over == nil ? .ask : .tools); stageChanged() }
    func shut() {
        if Orb.shared.closesToDock, park() { return }
        Orb.shared.float(); body.spanGoal = OrbView.loose
        body.home = looseAt ?? CGPoint(x: room.maxX - 60, y: room.maxY - 120); wake()
    }
    @discardableResult fileprivate func park() -> Bool {
        guard let socket else { return false }
        parking = true; Orb.shared.float(); body.spanGoal = OrbView.kept; body.home = socket; wake(); return true
    }

    fileprivate func hold(_ place: CGPoint, velocity: CGPoint) {
        parking = false; body.home = nil; body.held = true; body.place = place; body.velocity = CGVector(dx: velocity.x, dy: velocity.y); wake()
    }
    fileprivate func letGo(_ velocity: CGPoint) {
        body.held = false
        let v = hypot(velocity.x, velocity.y), k = v > 3200 ? 3200 / v : 1
        body.velocity = CGVector(dx: velocity.x * k, dy: velocity.y * k); wake()
        let ahead = CGPoint(x: body.place.x + body.velocity.dx * 0.18, y: body.place.y + body.velocity.dy * 0.18)
        if let socket, min(hypot(ahead.x - socket.x, ahead.y - socket.y), hypot(body.place.x - socket.x, body.place.y - socket.y)) < 64 { Orb.shared.over = nil; park(); return }
        if Orb.shared.stage == .open { body.home = ahead; return }
        // Pulled out by hand it lives outside until it is put back.
        Orb.shared.float()
        if Orb.shared.over != nil { looseAt = body.place; tap.impactOccurred(); open() }
    }
    fileprivate func pinch(from base: Double, _ scale: Double, along: Double) {
        body.widen(to: min(full * 1.05, max(44, base * scale))); body.pinch(pow(scale, 0.25), along: along); wake()
    }
    fileprivate func pinched(from base: Double) {
        squeezed = false; MarbleLight.shared.pluck(0.5)
        if Orb.shared.stage == .open { if body.span < full * 0.78 { shut() } else { body.spanGoal = full } } else if body.span > max(base, OrbView.loose) * 1.45 { open() } else { body.spanGoal = OrbView.loose }
        wake()
    }

    func step(to now: Date, still: Bool) -> MarbleBody {
        defer { last = now }
        guard let last else { return body }
        let dt = min(0.05, now.timeIntervalSince(last))
        guard dt > 0, room.width > 0 else { return body }
        let orb = Orb.shared
        if orb.stage == .open {
            // Open, it stays whole on the screen, also when the keyboard comes up under it.
            body.spanGoal = full; let r = full / 2
            if let h = body.home { body.home = CGPoint(x: clamp(h.x, room.minX + r, room.maxX - r), y: clamp(h.y, room.minY + r, room.maxY - r)) }
        } else if body.held, !squeezed, now.timeIntervalSince(looked) > 0.12 {
            looked = now; hover(now)
        }
        if still, !body.held, !squeezed { body.velocity = .zero; body.arrive() }
        let inset = min(body.span, room.width, room.height) / 2
        if squeezed { body.place = CGPoint(x: clamp(body.place.x, room.minX + inset, room.maxX - inset), y: clamp(body.place.y, room.minY + inset, room.maxY - inset)) }
        let struck = body.step(dt, room: room.insetBy(dx: inset, dy: inset), squeezed: squeezed)
        if struck > 0 { MarbleLight.shared.pluck(struck); tap.impactOccurred(intensity: struck) }
        // The light lags behind the glass: it runs toward where the marble was.
        MarbleLight.shared.push = CGPoint(x: -tanh(body.velocity.dx / 900), y: tanh(body.velocity.dy / 900))
        if body.resting, !squeezed {
            let place = body.place
            Task { @MainActor in
                guard self.body.resting, !self.asleep else { return }
                MarbleLight.shared.push = .zero
                if self.parking { self.parking = false; self.body.home = nil; self.tap.impactOccurred(intensity: 0.6); orb.dock(); return }
                if orb.stage == .loose { self.body.home = nil; self.looseAt = place }
                self.asleep = true; self.restedAt = place
            }
        }
        return body
    }
    private func clamp(_ v: Double, _ low: Double, _ high: Double) -> Double { high < low ? (low + high) / 2 : min(high, max(low, v)) }

    /// Held still over a car, it picks that car; carried on, it lets go of it.
    @ObservationIgnored private var candidate: (car: Orb.Car, since: Date)?
    private func hover(_ now: Date) {
        let car = hypot(body.velocity.dx, body.velocity.dy) < 120 ? OrbCars.at(body.place) : nil
        guard let car else { candidate = nil; if Orb.shared.over != nil { Orb.shared.over = nil }; return }
        if candidate?.car != car { candidate = (car, now); if Orb.shared.over != nil { Orb.shared.over = nil }; return }
        if let candidate, now.timeIntervalSince(candidate.since) > 0.4, Orb.shared.over != car { Orb.shared.over = car; tap.impactOccurred(); MarbleLight.shared.pluck(0.3) }
    }
}

/// The hand on the orb. UIKit's recognizers, because they give the throw its speed, and because two fingers do not fit on it: the pinch is read from
/// the window and counts when it is around the orb.
private struct OrbGrip: UIViewRepresentable {
    let socket: Bool
    /// Open, its parts are the buttons and not the orb.
    let shown: Bool
    func makeCoordinator() -> Hand { Hand(socket: socket) }
    func makeUIView(context: Context) -> Grip {
        let view = Grip(), hand = context.coordinator
        view.hand = hand
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Nuke orb"
        view.accessibilityHint = socket ? "Opens it, or brings it back here" : "Opens its keys and tools"
        view.accessibilityTraits = .button
        let pan = UIPanGestureRecognizer(target: hand, action: #selector(Hand.pan)), tap = UITapGestureRecognizer(target: hand, action: #selector(Hand.tap))
        pan.delegate = hand; pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan); view.addGestureRecognizer(tap)
        if socket { OrbMover.shared.sockets.add(view) }
        return view
    }
    func updateUIView(_ view: Grip, context: Context) {
        view.isAccessibilityElement = shown; view.accessibilityIdentifier = socket ? "nuke.orb.kept" : "nuke.marble"
    }
    static func dismantleUIView(_ view: Grip, coordinator: Hand) { view.release() }

    final class Grip: UIView {
        weak var hand: Hand?
        private var pinch: UIPinchGestureRecognizer?
        override func didMoveToWindow() {
            super.didMoveToWindow(); release()
            guard let window, let hand else { return }
            let g = UIPinchGestureRecognizer(target: hand, action: #selector(Hand.pinch)); g.delegate = hand
            window.addGestureRecognizer(g); pinch = g
        }
        func release() { if let pinch { pinch.view?.removeGestureRecognizer(pinch) }; pinch = nil }
    }

    @MainActor final class Hand: NSObject, UIGestureRecognizerDelegate {
        let socket: Bool
        private let mover = OrbMover.shared, orb = Orb.shared
        private var from = CGPoint.zero, base = 0.0
        init(socket: Bool) { self.socket = socket }

        @objc func tap() {
            // The empty place calls the orb home.
            if socket, orb.stage != .docked { mover.park(); return }
            if orb.stage != .open { MarbleLight.shared.pluck(0.5); mover.open() }
        }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let window = g.view?.window else { return }
            switch g.state {
            case .began: mover.leaveSocket(); orb.pullOut(); from = mover.body.place; fallthrough
            case .changed: let t = g.translation(in: window); mover.hold(CGPoint(x: from.x + t.x, y: from.y + t.y), velocity: g.velocity(in: window))
            default: mover.letGo(g.state == .ended ? g.velocity(in: window) : .zero)
            }
        }
        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            switch g.state {
            case .began: mover.leaveSocket(); orb.pullOut(); base = mover.body.span; mover.squeezed = true; fallthrough
            case .changed:
                guard g.numberOfTouches > 1, let window = g.view else { return }
                let a = g.location(ofTouch: 0, in: window), b = g.location(ofTouch: 1, in: window)
                mover.pinch(from: base, g.scale, along: atan2(b.y - a.y, b.x - a.x))
            default: mover.pinched(from: base)
            }
        }
        /// The header's hand works while the orb is kept there, the orb's own hand once it is out.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            if g is UITapGestureRecognizer { return true }
            guard socket == (orb.stage == .docked) else { return false }
            guard g is UIPinchGestureRecognizer else { return true }
            let at = g.location(in: g.view), centre = socket ? mover.socket : mover.body.place
            guard let centre else { return false }
            return hypot(at.x - centre.x, at.y - centre.y) < (socket ? 70 : mover.body.span / 2 + 50)
        }
        /// Around the orb its pinch goes before the page's own.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { g is UIPinchGestureRecognizer && other is UIPinchGestureRecognizer }
    }
}
