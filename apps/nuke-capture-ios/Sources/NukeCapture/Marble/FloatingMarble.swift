// FloatingMarble.swift: the marble over the whole app. Apple's clear glass bends what is under it, also while that scrolls;
// our line of light runs on top. Drag it, throw it, squeeze it with two fingers, tip the phone. A tap opens it.

import SwiftUI
import UIKit

struct FloatingMarble: View {
    static let size: CGFloat = 76
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    /// Where it was left, as a share of the room.
    @AppStorage("marble.x") private var keptX = 1.0
    @AppStorage("marble.y") private var keptY = 0.86
    @State private var mover = MarbleMover()
    @State private var open = false

    var body: some View {
        GeometryReader { space in
            let inset = Self.size / 2 + 8
            let room = CGRect(x: inset, y: inset, width: max(1, space.size.width - inset * 2), height: max(1, space.size.height - inset * 2))
            TimelineView(.animation(minimumInterval: 1 / 60, paused: phase != .active || mover.asleep)) { time in
                let body = mover.step(to: time.date, room: room, still: reduceMotion)
                LivingMarble(size: Self.size, onGlass: true)
                    .frame(width: Self.size, height: Self.size)
                    .glassEffect(.clear, in: .circle) // glass-control: the marble
                    .overlay {
                        MarbleGrip(mover: mover, tapped: { MarbleLight.shared.pluck(0.5); open = true },
                                   left: { at in keptX = (at.x - room.minX) / room.width; keptY = (at.y - room.minY) / room.height })
                    }
                    .rotationEffect(.radians(-body.along)).scaleEffect(x: exp(body.stretch), y: exp(-body.stretch)).rotationEffect(.radians(body.along))
                    .position(body.place)
            }
            .onAppear { mover.put(CGPoint(x: room.minX + keptX * room.width, y: room.minY + keptY * room.height)) }
            .onChange(of: space.size) { _, _ in mover.put(CGPoint(x: room.minX + keptX * room.width, y: room.minY + keptY * room.height)) }
        }
        .ignoresSafeArea(.keyboard)
        .sheet(isPresented: $open) { MarbleSheet() }
        .task(id: phase) { if phase == .active, !MarbleMotion.isStill { await MarbleBids.shared.follow() } }
    }
}

/// Carries the body between frames. `asleep` is observed, so the 60 Hz timeline stops when the marble lies still.
@MainActor @Observable
final class MarbleMover {
    private(set) var asleep = false
    @ObservationIgnored private(set) var body = MarbleBody()
    @ObservationIgnored private var last: Date?
    @ObservationIgnored var squeezed = false
    @ObservationIgnored private let tap = UIImpactFeedbackGenerator(style: .soft)
    @ObservationIgnored var settled: ((CGPoint) -> Void)?

    func put(_ place: CGPoint) { body.place = place; body.velocity = .zero; wake() }
    func wake() { if asleep { last = nil; asleep = false } }
    func hold(_ place: CGPoint, velocity: CGPoint) { body.held = true; body.place = place; body.velocity = CGVector(dx: velocity.x, dy: velocity.y); wake() }
    func letGo(_ velocity: CGPoint) {
        body.held = false
        let v = hypot(velocity.x, velocity.y), k = v > 3200 ? 3200 / v : 1
        body.velocity = CGVector(dx: velocity.x * k, dy: velocity.y * k); wake()
    }
    func pinch(_ scale: Double, along: Double) { body.pinch(scale, along: along); wake() }

    func step(to now: Date, room: CGRect, still: Bool) -> MarbleBody {
        defer { last = now }
        guard let last else { return body }
        let dt = min(0.05, now.timeIntervalSince(last))
        guard dt > 0 else { return body }
        if still, !body.held { body.velocity = .zero }
        let struck = body.step(dt, room: room, squeezed: squeezed)
        if struck > 0 { MarbleLight.shared.pluck(struck); tap.impactOccurred(intensity: struck) }
        // The light lags behind the glass: it runs toward where the marble was.
        MarbleLight.shared.push = CGPoint(x: -tanh(body.velocity.dx / 900), y: tanh(body.velocity.dy / 900))
        if body.resting, !squeezed {
            let place = body.place
            Task { @MainActor in guard self.body.resting, !self.asleep else { return }; MarbleLight.shared.push = .zero; self.asleep = true; self.settled?(place) }
        }
        return body
    }
}

/// The hand on the marble. UIKit's recognizers, because they give the throw its speed and the squeeze its direction.
private struct MarbleGrip: UIViewRepresentable {
    let mover: MarbleMover
    let tapped: () -> Void
    let left: (CGPoint) -> Void

    func makeCoordinator() -> Hand { Hand() }
    func makeUIView(context: Context) -> UIView {
        let view = UIView(), hand = context.coordinator
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Nuke marble"
        view.accessibilityHint = "Opens the newest bid and the agent"
        view.accessibilityTraits = .button
        view.accessibilityIdentifier = "nuke.marble"
        let pan = UIPanGestureRecognizer(target: hand, action: #selector(Hand.pan)), pinch = UIPinchGestureRecognizer(target: hand, action: #selector(Hand.pinch))
        pan.delegate = hand; pinch.delegate = hand
        for g in [pan, pinch, UITapGestureRecognizer(target: hand, action: #selector(Hand.tap))] { view.addGestureRecognizer(g) }
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { context.coordinator.mover = mover; context.coordinator.tapped = tapped; mover.settled = left }

    @MainActor final class Hand: NSObject, UIGestureRecognizerDelegate {
        var mover: MarbleMover?, tapped: () -> Void = {}
        private var from = CGPoint.zero

        @objc func tap() { tapped() }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let mover, let window = g.view?.window else { return }
            switch g.state {
            case .began: from = mover.body.place; fallthrough
            case .changed: let t = g.translation(in: window); mover.hold(CGPoint(x: from.x + t.x, y: from.y + t.y), velocity: g.velocity(in: window))
            default: mover.letGo(g.state == .ended ? g.velocity(in: window) : .zero)
            }
        }
        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            guard let mover else { return }
            switch g.state {
            case .began, .changed:
                mover.squeezed = true
                guard g.numberOfTouches > 1, let window = g.view?.window else { return }
                let a = g.location(ofTouch: 0, in: window), b = g.location(ofTouch: 1, in: window)
                mover.pinch(g.scale, along: atan2(b.y - a.y, b.x - a.x))
            default: mover.squeezed = false; mover.wake(); MarbleLight.shared.pluck(0.5)
            }
        }
        /// Dragging and squeezing go together. A tap goes with neither, or every throw would open it.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            g.view === other.view && !(g is UITapGestureRecognizer) && !(other is UITapGestureRecognizer)
        }
    }
}

/// The marble opened: the bid that just moved it, and the agent.
private struct MarbleSheet: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    private let bids = MarbleBids.shared
    @State private var car: (id: String, name: String)?
    @State private var showing: Car?
    @State private var computer: ChatComputer?
    @State private var looked = false
    private struct Car: Identifiable { let id: String }
    private struct Row: Decodable { let id: String, year: Int?, make: String?, model: String? }

    var body: some View {
        Group {
            if session.isSignedIn {
                if let computer {
                    NavigationStack {
                        ChatThreadView(vehicleId: "", chat: nil, computer: computer, wire: .marble)
                            .safeAreaInset(edge: .top, spacing: 0) { line.padding(.horizontal) }
                            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
                    }
                } else if looked {
                    AgentChatView(prompt: "Ask about any car, or the market.").safeAreaInset(edge: .top, spacing: 0) { line.padding(.horizontal) }
                } else { ProgressView() }
            } else {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 16) {
                        line
                        Text("Sign in from your profile and you can ask it anything.").foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .sheet(item: $showing) { VehicleDetailView(vehicleId: $0.id) }
        .task { if session.isSignedIn { computer = await ChatWire.marbleAgent(); looked = true } }
        .task(id: bids.newest?.vehicleId) { await name() }
    }

    @ViewBuilder private var line: some View {
        if let bid = bids.newest, let car, car.id == bid.vehicleId {
            Button { showing = Car(id: bid.vehicleId) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(car.name).font(.headline).multilineTextAlignment(.leading)
                    Text("\(bid.amount, format: .currency(code: bid.currency).precision(.fractionLength(0))) bid, \(bid.at, format: .relative(presentation: .named))\(bid.hot ? ", in its last two minutes" : "")")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("marble.bid")
        }
    }

    private func name() async {
        guard let id = bids.newest?.vehicleId,
              let rows: [Row] = try? await SupabaseService.client.from("vehicles").select("id,year,make,model").eq("id", value: id).limit(1).execute().value,
              let r = rows.first else { return }
        let words = [r.year.map(String.init), r.make, r.model].compactMap { $0 }.joined(separator: " ")
        if !words.isEmpty { car = (id, words) }
    }
}
