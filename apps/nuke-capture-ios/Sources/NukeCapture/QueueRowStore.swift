// QueueRowStore.swift — the two long backlogs (visual-subject uploads, identity follow-ups), one SQLite row per entry.
//
// Measured 2026-12-24 on a phone with about 5,000 entries in each: both were one JSON blob (9.3 MB in UserDefaults,
// 9.2 MB in queue.json), re-encoded whole on the main thread for every photo. Here a save writes only the rows that
// changed, in one transaction, and returns after it is durable: callers still use it as a checkpoint before a request.
//
// Nothing here falls back to memory. A store that cannot open throws, and the caller keeps what it had.

import Foundation
import GRDB

/// Safe from any thread: `opened` is behind `lock`, and GRDB runs one access at a time.
final class QueueRowStore: @unchecked Sendable {
    private let open: () throws -> DatabaseQueue
    private var opened: DatabaseQueue?
    private let lock = NSLock()

    init(_ open: @escaping () throws -> DatabaseQueue) { self.open = open }

    static func onDisk(_ name: String) -> QueueRowStore {
        QueueRowStore {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            return try DatabaseQueue(path: dir.appendingPathComponent(name).path)
        }
    }

    /// Retried on the next call after a failure (a wake before the phone's first unlock cannot read files).
    private func database() throws -> DatabaseQueue {
        lock.lock()
        defer { lock.unlock() }
        if let opened { return opened }
        let db = try open()
        var m = DatabaseMigrator()
        m.registerMigration("v1_queue_row") { db in
            try db.create(table: "queue_row") { t in
                t.autoIncrementedPrimaryKey("id") // arrival order
                t.column("scope", .text).notNull()
                t.column("key", .text).notNull()
                t.column("payload", .blob).notNull()
                t.uniqueKey(["scope", "key"])
            }
            try db.create(table: "queue_head") { t in
                t.primaryKey("scope", .text)
                t.column("payload", .blob).notNull()
            }
        }
        try m.migrate(db)
        opened = db
        return db
    }

    func rows<Row: Decodable>(_ type: Row.Type = Row.self, scope: String) throws -> [Row] {
        let blobs = try database().read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM queue_row WHERE scope = ? ORDER BY id", arguments: [scope])
        }
        let decoder = JSONDecoder()
        return try blobs.map { try decoder.decode(Row.self, from: $0) }
    }

    func head(scope: String) throws -> Data? {
        try database().read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM queue_head WHERE scope = ?", arguments: [scope])
        }
    }

    /// `previous` is what this scope holds on disk. The head and every changed row land together or not at all.
    func save<Row: Encodable & Equatable>(scope: String, rows: [Row], previous: [Row], head: Data? = nil,
                                          key: (Row) -> String) throws {
        let change = Self.change(from: previous, to: rows, key: key)
        guard head != nil || !change.removed.isEmpty || !change.written.isEmpty else { return }
        let encoder = JSONEncoder()
        let written = try change.written.map { (key($0), try encoder.encode($0)) }
        try database().write { db in
            for key in change.removed {
                try db.execute(sql: "DELETE FROM queue_row WHERE scope = ? AND key = ?", arguments: [scope, key])
            }
            for (key, payload) in written {
                try db.execute(sql: """
                    INSERT INTO queue_row (scope, key, payload) VALUES (?, ?, ?)
                    ON CONFLICT (scope, key) DO UPDATE SET payload = excluded.payload
                    """, arguments: [scope, key, payload])
            }
            if let head {
                try db.execute(sql: """
                    INSERT INTO queue_head (scope, payload) VALUES (?, ?)
                    ON CONFLICT (scope) DO UPDATE SET payload = excluded.payload
                    """, arguments: [scope, head])
            }
        }
    }

    /// One walk down both lists. Entries are appended, edited in place or removed, so equal neighbours are skipped
    /// without building a key.
    static func change<Row: Equatable>(from old: [Row], to new: [Row], key: (Row) -> String) -> (removed: [String], written: [Row]) {
        var removed = Set<String>(), written: [Row] = [], i = 0, j = 0
        while i < old.count, j < new.count {
            if old[i] == new[j] { i += 1; j += 1; continue }
            let oldKey = key(old[i])
            if oldKey == key(new[j]) { written.append(new[j]); j += 1 } else { removed.insert(oldKey) }
            i += 1
        }
        while i < old.count { removed.insert(key(old[i])); i += 1 }
        written.append(contentsOf: new[j...])
        removed.subtract(written.map(key))
        return (Array(removed), written)
    }
}
