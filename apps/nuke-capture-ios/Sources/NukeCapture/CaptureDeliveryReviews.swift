import Foundation

/// Joins authenticated receipts to the ledger. Only the server decides a frame's state.
struct CaptureDeliveryReviews {
    typealias Record = CaptureLedgerDelivery
    enum Reason: CaseIterable {
        case noLead, belowThreshold, other

        init(_ value: String?) {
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

    struct Hold: Equatable {
        let review: UUID
        let reason: Reason
    }

    /// Require the owner and the concrete status key before the tolerant receipt parser runs.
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

    private var frames: [UUID: Record] = [:]
    private(set) var incomplete = false

    @MainActor
    static func read(rows: [CaptureUploadRow], account: UUID, current: () -> Bool,
                     fetch: ([UUID]) async throws -> [Record]) async -> Self {
        var seen = Set<UUID>()
        let ids = rows.prefix(Record.limit).compactMap { UUID(uuidString: $0.id) }
            .filter { seen.insert($0).inserted }
        guard !ids.isEmpty, current(), !Task.isCancelled else { return Self() }
        var result = Self()
        do {
            let records = try await fetch(ids)
            guard current(), !Task.isCancelled else { return Self() }
            // One exact answer per requested key. Never choose between conflicting answers.
            let byID = Dictionary(grouping: records, by: \.image_id)
            for id in ids {
                guard let matches = byID[id], matches.count == 1, let frame = matches.first,
                      frame.user_id == account else { continue }
                if (frame.state == .held && frame.review_id == nil) ||
                    (frame.state == .onVehicle && frame.vehicle_id == nil) { continue }
                result.frames[id] = frame
            }
            result.incomplete = result.frames.count != ids.count || records.count != ids.count
        } catch {
            guard current(), !Task.isCancelled else { return Self() }
            result.incomplete = true
        }
        return result
    }

    private func frame(_ row: CaptureUploadRow) -> Record? {
        UUID(uuidString: row.id).flatMap { frames[$0] }
    }

    func hold(for row: CaptureUploadRow) -> Hold? {
        guard let frame = frame(row), frame.state == .held, let review = frame.review_id else { return nil }
        return Hold(review: review, reason: Reason(frame.reason))
    }

    func vehicleID(for row: CaptureUploadRow) -> UUID? {
        guard let frame = frame(row), frame.state == .onVehicle else { return nil }
        return frame.vehicle_id
    }

    /// No duplicate reason is exposed. Even a repeat with a URL may copy a private original.
    func permitsPhoto(_ row: CaptureUploadRow) -> Bool {
        guard row.hasOriginal, let frame = frame(row) else { return false }
        switch frame.state {
        case .held: return frame.review_id != nil
        case .onVehicle: return frame.vehicle_id != nil
        case .nonVehicle, .unsorted: return true
        case .keptPrivate, .pulled, .noFile, .duplicate, .junk, .unverified, .waiting, .failed: return false
        }
    }

    func photosByReview(rows: [CaptureUploadRow], available: [String: VehicleGalleryImage])
        -> [UUID: [VehicleGalleryImage]] {
        var groups: [UUID: [VehicleGalleryImage]] = [:]
        var seen = Set<UUID>()
        for row in rows {
            guard permitsPhoto(row), let hold = hold(for: row), let id = UUID(uuidString: row.id),
                  let photo = available[row.id.lowercased()], photo.id == id,
                  seen.insert(id).inserted else { continue }
            groups[hold.review, default: []].append(photo)
        }
        return groups
    }

    var count: Int { frames.values.count { $0.state == .held && $0.review_id != nil } }
    func count(_ reason: Reason) -> Int {
        frames.values.count { $0.state == .held && $0.review_id != nil && Reason($0.reason) == reason }
    }

    func includes(_ row: CaptureUploadRow, filter: CaptureReceiptFilter) -> Bool {
        switch filter {
        case .all, .metadata, .duplicate: return filter.includes(row)
        case .onVehicle: return vehicleID(for: row) != nil
        case .failed: return frame(row)?.state == .failed
        case .unfiled: return frame(row)?.state == .held || frame(row)?.state == .unsorted
        }
    }

    /// Delivery totals describe files and receipts. Only ledger frames can add a filing count.
    func summary(_ receipts: CaptureIngestSummary) -> String {
        var parts: [String] = []
        if receipts.uploaded > 0 { parts.append("\(receipts.uploaded) uploaded") }
        if receipts.metadataOnly > 0 { parts.append("\(receipts.metadataOnly) metadata only") }
        if receipts.duplicates > 0 { parts.append(receipts.duplicates == 1 ? "1 repeat" : "\(receipts.duplicates) repeats") }
        let filed = frames.values.count { $0.state == .onVehicle && $0.vehicle_id != nil }
        if filed > 0 { parts.append("\(filed) on a vehicle") }
        let failed = frames.values.count { $0.state == .failed }
        if failed > 0 { parts.append("\(failed) failed") }
        return parts.joined(separator: " · ")
    }

    struct Display {
        let title: String
        let detail: String
        let state: Record.State?
    }

    func display(_ row: CaptureUploadRow, names: [String: String]) -> Display {
        let state = frame(row)?.state
        let title: String
        switch state {
        case .onVehicle:
            if let vehicle = vehicleID(for: row) {
                title = "On \(names[vehicle.uuidString.lowercased()] ?? "a vehicle")"
            } else { title = "Vehicle unavailable" }
        case .held: title = hold(for: row)?.reason.label ?? "Held for review"
        case .keptPrivate: title = "Kept private"
        case .pulled: title = "Taken back off"
        case .waiting: title = "Waiting on a check"
        case .unverified: title = "Not yet verified"
        case .failed: title = "Processing failed"
        case .unsorted: title = "Not sorted yet"
        case .nonVehicle: title = "Not a vehicle photo"
        case .junk: title = "Placeholder"
        case .duplicate: title = "Duplicate photo"
        case .noFile: title = "No file on record"
        case nil: title = "Delivery status unavailable"
        }
        let detail: String
        switch row.terminal {
        case .metadata: detail = "Metadata only · image stayed on the phone"
        case .duplicate: detail = "Repeat delivery"
        case nil: detail = "Uploaded"
        }
        return Display(title: title, detail: "\(row.shortName) · \(detail)", state: state)
    }
}
