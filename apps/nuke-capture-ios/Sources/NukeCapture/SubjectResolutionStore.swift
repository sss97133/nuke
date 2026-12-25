import Foundation

/// The subject queue on disk: one row per owed upload, one small head. The decoded queue stays in memory, because
/// this is its only reader and writer.
@MainActor
final class SubjectResolutionStore {
    private let rows: QueueRowStore
    private let legacy: UserDefaults
    private var saved: [String: SubjectResolutionQueue] = [:]
    /// Rows read off the main thread, waiting for the next `load`.
    private var ahead: [String: [SubjectResolutionQueue.Upload]] = [:]

    init(rows: QueueRowStore, legacy: UserDefaults) { self.rows = rows; self.legacy = legacy }

    /// Read and decode the rows off the main thread, so the `load` after it is quick. Only an aid: a `load` or `save`
    /// that comes first reads for itself, and this read is dropped, because rows change only after a load.
    func readAhead(_ scope: String) async {
        guard saved[scope] == nil, ahead[scope] == nil else { return }
        let rows = self.rows
        let read = await Task.detached(priority: .userInitiated) { () -> [SubjectResolutionQueue.Upload]? in
            // No head: possibly still the old single blob, which `load` moves.
            guard let head = try? rows.head(scope: scope), !head.isEmpty else { return nil }
            return try? rows.rows(scope: scope)
        }.value
        if saved[scope] == nil { ahead[scope] = read }
    }

    func load(_ scope: String) throws -> SubjectResolutionQueue {
        if let queue = saved[scope] { return queue }
        let queue: SubjectResolutionQueue
        if let head = try rows.head(scope: scope) {
            queue = SubjectResolutionQueue(head: try JSONDecoder().decode(SubjectResolutionQueue.self, from: head),
                                           uploads: try ahead[scope] ?? rows.rows(scope: scope))
        } else if let data = legacy.data(forKey: scope) {
            // Builds through 224 kept the whole queue under this defaults key. It goes only after the rows read back.
            queue = try JSONDecoder().decode(SubjectResolutionQueue.self, from: data)
            try write(queue, over: nil, scope)
            let landed: [SubjectResolutionQueue.Upload] = try rows.rows(scope: scope)
            guard Set(landed.map(\.sourceHash)) == Set(queue.uploads.map(\.sourceHash)) else {
                throw CocoaError(.fileWriteUnknown)
            }
        } else {
            // The head is written once it says something; the rows stand without it.
            queue = SubjectResolutionQueue(head: SubjectResolutionQueue(), uploads: try rows.rows(scope: scope))
        }
        // Also covers a kill between the move and this line.
        legacy.removeObject(forKey: scope)
        saved[scope] = queue
        ahead[scope] = nil
        return queue
    }

    /// Durable when it returns. The background uploader may acknowledge another frame during an awaited network
    /// read, so entries this older snapshot has not seen are kept.
    func save(_ queue: SubjectResolutionQueue, _ scope: String) throws {
        let previous = try load(scope)
        var merged = queue
        merged.preserveAcknowledgements(from: previous)
        try write(merged, over: previous, scope)
        saved[scope] = merged
    }

    private func write(_ queue: SubjectResolutionQueue, over previous: SubjectResolutionQueue?, _ scope: String) throws {
        let head = queue.head
        try rows.save(scope: scope, rows: queue.uploads, previous: previous?.uploads ?? [],
                      head: previous?.head == head ? nil : JSONEncoder().encode(head), key: \.sourceHash)
    }
}
