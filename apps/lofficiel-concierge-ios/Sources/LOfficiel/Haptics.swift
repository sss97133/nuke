// Haptics.swift — the instrument's click. Genuine, not decorative.
//
// The "not genuine" feel comes from unprepared generators firing late/weak and
// from firing on animation completion instead of at the moment the finger
// commits. So: every generator is PREPARED ahead of the moment (prepare() warms
// the Taptic Engine), and callers fire AT GESTURE COMMIT. One tap per user
// action, never on passive events.
//
// Vocabulary (used sparingly, data-driven):
//   turn   — a page turn (light impact tick)
//   select — a chip / boundary crossing (selection tick)
//   detent — a drawer snap (soft impact)
//   press  — subject-lift capture (medium impact)
//   commit — something real happened: order placed, signed in (success)
//   reject — the system refused honestly (error)
//
// The Simulator plays NO haptics; these are verified by code review, not feel.

import UIKit

enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let selector = UISelectionFeedbackGenerator()
    private static let notice = UINotificationFeedbackGenerator()

    /// Warm the Taptic Engine just before an interaction so the fire is crisp,
    /// not late. Call on gesture BEGIN (drag first tick, view appear).
    static func prime() {
        light.prepare(); soft.prepare(); medium.prepare(); selector.prepare()
    }

    /// A page turn — the light tick as the leaf flips. Fire at the turn commit.
    static func turn() { light.impactOccurred(intensity: 0.7); light.prepare() }

    /// A chip tap or a scrubber page-boundary crossing — the selection tick.
    static func select() { selector.selectionChanged(); selector.prepare() }

    /// A drawer detent snapping home — a soft, rounded impact.
    static func detent() { soft.impactOccurred(); soft.prepare() }

    /// The subject-lift lock — a deliberate medium impact at capture.
    static func press() { medium.impactOccurred(); medium.prepare() }

    /// Something real happened (order assembled, signed in).
    static func commit() { notice.notificationOccurred(.success); notice.prepare() }

    /// The system refused honestly.
    static func reject() { notice.notificationOccurred(.error); notice.prepare() }

    /// Back-compat alias — old call sites used `touch()` for the light click.
    static func touch() { select() }
}
