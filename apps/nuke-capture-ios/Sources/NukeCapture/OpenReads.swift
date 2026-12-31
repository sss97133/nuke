// OpenReads.swift: tells the app opening apart from the app coming back.
//
// On a cold open iOS reports the scene active after the first screen has started its reads. Re-reading then sends
// every one of them twice. A return from the background always reads again.

import SwiftUI
import UIKit

struct OpenReads {
    /// Only for a screen that started while the app was already active, where the activation may have been delivered
    /// before the screen could see it.
    static let window: TimeInterval = 5

    private enum Owed {
        /// The screen has not started its reads yet. They are still to come, so an activation now adds nothing.
        case start
        case nothing
        /// The app was opening: its activation is still to come, however late. The app's own activation starts the
        /// sync first, and that can hold the main thread for seconds before the screen hears of it.
        case activation
        case activationSoon(Date)
    }
    private var owed = Owed.start

    /// The screen has just started its own reads. A launch in the background owes nothing: the person arrives later,
    /// and that activation reads again.
    @MainActor
    mutating func started(now: Date = Date(), app: UIApplication.State = UIApplication.shared.applicationState) {
        switch app {
        case .background: owed = .nothing
        case .active: owed = .activationSoon(now)
        default: owed = .activation
        }
    }

    /// Whether this scene change should read again. Only the activation that belongs to the open is skipped.
    mutating func shouldRead(on phase: ScenePhase, now: Date = Date()) -> Bool {
        switch phase {
        case .active:
            switch owed {
            case .start: return false
            case .nothing: return true
            case .activation:
                owed = .nothing
                return false
            case .activationSoon(let start):
                owed = .nothing
                return now.timeIntervalSince(start) >= Self.window
            }
        case .background:
            if case .start = owed { return false }
            owed = .nothing
            return false
        default:
            return false
        }
    }
}
