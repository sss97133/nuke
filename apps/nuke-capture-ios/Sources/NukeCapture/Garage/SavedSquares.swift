// SavedSquares.swift — the garage's day squares as the last good read returned them, so the cards open with their
// year drawn while the live read runs. A copy for one account: replaced whole by each good read, never merged, and
// never returned to another account. In Caches, so iOS may drop it; the next good read writes it again.

import Foundation

struct SavedSquares {
    var file = URL.cachesDirectory.appending(path: "garage-day-squares.json")

    /// Rows are written in the reader's own shape, so they come back through `GarageTimelineReader.decode`.
    func write(_ map: [String: GarageTimeline], userId: String) {
        let rows: [[String: Any]] = map.values.map { t in
            ["vehicle_id": t.vehicle_id, "first_day": t.first_day, "last_day": t.last_day,
             "active_days": t.active_days, "photos": t.photos, "work_days": t.work_days,
             "events": t.events, "documents": t.documents,
             "days": t.days.map { [$0.day, $0.photos, $0.work, $0.events, $0.documents] as [Any] }]
        }
        do {
            let body: [String: Any] = ["user": userId.lowercased(), "rows": rows]
            try JSONSerialization.data(withJSONObject: body).write(to: file, options: .atomic)
        } catch { NSLog("NukeCapture saved squares write failed: %@", String(describing: error)) }
    }

    /// Nil when nothing is saved, the file is unreadable, or it belongs to another account.
    func read(userId: String) -> [String: GarageTimeline]? {
        guard let data = try? Data(contentsOf: file),
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              body["user"] as? String == userId.lowercased(),
              let rows = body["rows"], JSONSerialization.isValidJSONObject(rows),
              let raw = try? JSONSerialization.data(withJSONObject: rows),
              let map = try? GarageTimelineReader.decode(raw), !map.isEmpty else { return nil }
        return map
    }
}
