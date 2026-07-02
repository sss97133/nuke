// Haptics.swift — the instrument's click. One vocabulary, used everywhere:
// touch = light impact (a pin, a chip), commit = success notification
// (assemble, sign-in), reject = error notification (a blocked bind).

import UIKit

enum Haptics {
    private static let impact = UIImpactFeedbackGenerator(style: .light)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let notice = UINotificationFeedbackGenerator()

    /// A pin, a chip, a toggle — the light click of touching the island.
    static func touch() { impact.impactOccurred() }

    /// A long-press opening possibilities — firmer, deliberate.
    static func press() { rigid.impactOccurred() }

    /// Something real happened (offer assembled, signed in).
    static func commit() { notice.notificationOccurred(.success) }

    /// The system refused honestly.
    static func reject() { notice.notificationOccurred(.error) }
}
