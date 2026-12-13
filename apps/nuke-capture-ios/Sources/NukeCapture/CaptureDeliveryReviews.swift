import Foundation
import Supabase

/// Owner-only, on-demand explanation for a delivery. A review is not a filing.
struct CaptureDeliveryReviews {
    enum Reason: CaseIterable {
        case noLead, belowThreshold, other

        init(_ value: String) {
            switch value {
            case "no_clear_lead": self = .noLead
            case "score_below_threshold", "score_below_2.5": self = .belowThreshold
            default: self = .other
            }
        }

        var label: String {
            switch self {
            case .noLead: return "No clear vehicle match"
            case .belowThreshold: return "Not enough evidence to file automatically"
            case .other: return "Held for review"
            }
        }
    }

    struct Record: Decodable {
        let id: UUID
        let user_id: UUID
        let status: String
        let reason: String
        let image_ids: [UUID]
    }

    struct Hold: Equatable {
        let review: UUID
        let reason: Reason
    }

    /// Only the concrete status key can join a review, never a fallback
    /// receipt ID, a linked appearance, an asset name or a proposed vehicle.
    static func deliveries(_ data: Data, account: String) -> [CaptureUploadRow]? {
        guard let owner = UUID(uuidString: account),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var seen = Set<UUID>()
        return rows.compactMap { row in
            guard let user = row["user_id"] as? String, UUID(uuidString: user) == owner,
                  let key = row["image_id"] as? String, let id = UUID(uuidString: key),
                  seen.insert(id).inserted else { return nil }
            return CaptureUploadRow(json: row)
        }
    }

    private var holds: [UUID: Hold] = [:]
    private(set) var incomplete = false
    var count: Int { holds.count }
    func count(_ reason: Reason) -> Int { holds.values.count { $0.reason == reason } }

    func hold(for row: CaptureUploadRow) -> Hold? {
        guard let id = row.reviewImageID else { return nil }
        return holds[id]
    }

    /// The gallery is a subset of the *current* authorized receipt photos. Never
    /// fetch the rest of an array, follow a duplicate or borrow a related set.
    func photosByReview(rows: [CaptureUploadRow], available: [String: VehicleGalleryImage])
        -> [UUID: [VehicleGalleryImage]] {
        var groups: [UUID: [VehicleGalleryImage]] = [:]
        var seen = Set<UUID>()
        for row in rows {
            guard let id = row.reviewImageID, let hold = holds[id],
                  let photo = available[row.id.lowercased()], photo.id == id,
                  seen.insert(id).inserted else { continue }
            groups[hold.review, default: []].append(photo)
        }
        return groups
    }

    static let batchSize = 50
    static let reviewLimit = 200

    @MainActor
    static func read(rows: [CaptureUploadRow], account: UUID,
                     current: () -> Bool, fetch: (UUID, [UUID]) async throws -> [Record]) async -> Self {
        var result = Self()
        var seen = Set<UUID>()
        let ids = rows.prefix(CaptureIngestStore.seedLimit).compactMap(\.reviewImageID)
            .filter { seen.insert($0).inserted }
        for start in stride(from: 0, to: ids.count, by: batchSize) {
            guard current(), !Task.isCancelled else { return Self() }
            let batch = Array(ids.dropFirst(start).prefix(batchSize))
            let requested = Set(batch)
            do {
                let records = try await fetch(account, batch)
                guard current(), !Task.isCancelled else { return Self() }
                // capture_ledger_frames uses the newest open review per image.
                // Keep server order (including subsecond precision) and break ties by ID.
                for record in records.prefix(reviewLimit) where record.user_id == account && record.status == "open" {
                    let hold = Hold(review: record.id, reason: Reason(record.reason))
                    for id in record.image_ids where requested.contains(id) && result.holds[id] == nil {
                        result.holds[id] = hold
                    }
                }
                if records.count >= reviewLimit { result.incomplete = true }
            } catch {
                guard current(), !Task.isCancelled else { return Self() }
                // A failed read is not proof that the remaining photos lack reviews.
                result.incomplete = true
                break
            }
        }
        return result
    }

    static func fetch(account: UUID, ids: [UUID]) async throws -> [Record] {
        try await SupabaseService.client.from("capture_set_review")
            .select("id,user_id,status,reason,image_ids")
            .eq("user_id", value: account).eq("status", value: "open")
            .overlaps("image_ids", value: ids)
            .order("created_at", ascending: false).order("id", ascending: false)
            .limit(reviewLimit).execute().value
    }
}

extension CaptureUploadRow {
    var reviewImageID: UUID? {
        guard isUnfiled, attachedFlag == false, step != .failed else { return nil }
        return UUID(uuidString: id)
    }

    var filedVehicleID: UUID? {
        guard attachedFlag == true, CaptureReceiptFilter.onVehicle.includes(self), let vehicleId else { return nil }
        return UUID(uuidString: vehicleId)
    }
}
