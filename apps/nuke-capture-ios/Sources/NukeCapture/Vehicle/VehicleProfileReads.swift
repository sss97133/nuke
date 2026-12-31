// VehicleProfileReads.swift: vehicle_profile_read for the garage card and the vehicle screen. The card read the whole
// document and kept its price and chips, so opening the car asked for it again and waited. Now the document is held
// for a few minutes: the screen draws it at once and still asks for a fresh one, which replaces it.

import Foundation
import Supabase

@MainActor
final class VehicleProfileReads {
    static let shared = VehicleProfileReads(viewer: { SupabaseService.currentUserId }) { id in
        try await SupabaseService.client.rpc("vehicle_profile_read", params: ["p_vehicle_id": id]).execute().value
    }

    private struct Held { let read: ProfileRead; let at: Date }
    private struct Flight { let id: UUID; let task: Task<ProfileRead?, Error> }
    private var documents: [String: Held] = [:]
    private var flights: [String: Flight] = [:]
    private let ttl: TimeInterval
    private let limit: Int
    private let now: () -> Date
    private let viewer: () -> String?
    private let fetch: (String) async throws -> ProfileRead?

    /// Ten minutes is as long as the garage card already keeps its price. Forty documents, the oldest dropped first.
    init(ttl: TimeInterval = 600, limit: Int = 40, now: @escaping () -> Date = Date.init,
         viewer: @escaping () -> String?, fetch: @escaping (String) async throws -> ProfileRead?) {
        self.ttl = ttl; self.limit = limit; self.now = now; self.viewer = viewer; self.fetch = fetch
    }

    /// The document says what this viewer may see, so it is only ever held for the viewer who asked.
    private func key(_ vehicleId: String, _ viewer: String?) -> String { "\(vehicleId.lowercased())|\(viewer ?? "visitor")" }

    /// The document already read for this car and viewer, if it is recent enough to draw while a fresh one loads.
    func held(_ vehicleId: String) -> ProfileRead? {
        guard let h = documents[key(vehicleId, viewer())], now().timeIntervalSince(h.at) < ttl else { return nil }
        return h.read
    }

    /// A fresh document, joining a request for it already on its way. A failure leaves the held one; an answer of
    /// nothing (deleted, or no longer this viewer's to see) drops it.
    func read(_ vehicleId: String) async throws -> ProfileRead? {
        let asked = viewer(), k = key(vehicleId, asked)
        let flight = flights[k] ?? Flight(id: UUID(), task: Task { [fetch] in try await fetch(vehicleId) })
        flights[k] = flight
        defer { if flights[k]?.id == flight.id { flights[k] = nil } }
        let read = try await flight.task.value
        guard viewer() == asked else { throw CancellationError() }
        documents[k] = read.map { Held(read: $0, at: now()) }
        if documents.count > limit, let oldest = documents.min(by: { $0.value.at < $1.value.at }) {
            documents[oldest.key] = nil
        }
        return read
    }
}
