// OpenReads.swift: tells the app opening apart from the app coming back.
//
// On a cold open iOS reports the scene active a moment after the first screen has started its reads. Re-reading then
// sends every one of them twice. A return from the background always reads again.

import Foundation
import SwiftUI

struct OpenReads {
    /// Longest gap between a screen starting its reads and the activation that belongs to the same open. A background
    /// launch starts its reads long before the person arrives, so that activation reads again.
    static let window: TimeInterval = 5
    private var startedAt: Date?

    /// The screen has just started its own reads.
    mutating func started(now: Date = Date()) { startedAt = now }

    /// Whether this scene change should read again. Only the first activation inside the window is skipped.
    mutating func shouldRead(on phase: ScenePhase, now: Date = Date()) -> Bool {
        switch phase {
        case .active:
            defer { startedAt = nil }
            guard let startedAt else { return true }
            return now.timeIntervalSince(startedAt) >= Self.window
        case .background:
            startedAt = nil
            return false
        default:
            return false
        }
    }
}
