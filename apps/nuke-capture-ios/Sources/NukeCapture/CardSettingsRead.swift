// CardSettingsRead.swift — one card settings table, asked for once per start.
//
// The cards draw from the built-in copy of these rows, so no screen waits for the read. Several parts of a card use
// the same table (card_zone_doctrine gives the zone ranks and the art's fit; card_density_steps the size steps and
// the smallest proven size), and every card asks when it appears: they all share this one read and its answer.

import Foundation

/// The rows once a read has answered with some. Callers that arrive while it runs wait for the same one. A read that
/// failed or came back empty is not asked for again for ten minutes: a slow database is not sent one request per card.
@MainActor
final class CardSettingsRead<Row: Decodable & Sendable> {
    static var hold: TimeInterval { 600 }

    private(set) var table: [Row]?
    private var loading: Task<Void, Never>?
    private var missedAt: Date?
    private let fetch: @MainActor () async throws -> [Row]
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init, fetch: @escaping @MainActor () async throws -> [Row]) {
        self.now = now
        self.fetch = fetch
    }

    /// The table's rows; nil when it has not answered with any.
    func rows() async -> [Row]? {
        if let table { return table }
        if let missedAt, now().timeIntervalSince(missedAt) < Self.hold { return nil }
        if loading == nil {
            // Its own task: a card that scrolls away does not cancel the read the others wait for. It keeps the rows
            // itself, before any of them resumes.
            loading = Task {
                let rows = (try? await fetch()) ?? []
                if rows.isEmpty { missedAt = now() } else { table = rows; missedAt = nil }
                loading = nil
            }
        }
        await loading?.value
        return table
    }
}
