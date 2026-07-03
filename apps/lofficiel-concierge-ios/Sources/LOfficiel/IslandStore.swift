// IslandStore.swift — the directory the client carries.
//
// St Barth has bad internet (operator, 2026-07-03: "the map and stuff should
// be local download like a real directory the user carries"). So the whole
// island is downloaded once and lives on-device: map pins, org dossiers,
// every live product. The map and dossiers read HERE first; the network is
// only for freshness and — the one hard line — BINDING. A price shows offline
// from the last snapshot; it never binds without a live re-ground. Offline is
// a display state, never a commitment state (the invariant, one storey down).

import Foundation
import GRDB

final class IslandStore {
    static let shared = IslandStore()
    private let dbQueue: DatabaseQueue

    private init() {
        let dir = try! FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let url = dir.appendingPathComponent("island.sqlite")
        let queue: DatabaseQueue
        do { queue = try DatabaseQueue(path: url.path) }
        catch { queue = try! DatabaseQueue() }
        dbQueue = queue
        try? Self.migrator.migrate(queue)
    }

    private static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1_island") { db in
            try db.create(table: "dir_org") { t in
                t.column("org_id", .text).primaryKey()
                t.column("json", .text).notNull()
            }
            try db.create(table: "dir_product") { t in
                t.column("id", .text).primaryKey()
                t.column("org_id", .text).notNull().indexed()
                t.column("json", .text).notNull()
            }
            try db.create(table: "dir_meta") { t in
                t.column("k", .text).primaryKey()
                t.column("v", .text).notNull()
            }
        }
        return m
    }

    // ── the download: replace the whole snapshot atomically ──────────────────

    struct Snapshot: Codable {
        let version: String
        let orgs: [ConciergeService.DirectoryOrg]
        let products: [ConciergeService.Product]
        var pulse: [ConciergeService.Pulse] = []
    }

    func save(_ snap: Snapshot) throws {
        let enc = JSONEncoder()
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM dir_org")
            try db.execute(sql: "DELETE FROM dir_product")
            for o in snap.orgs {
                try db.execute(sql: "INSERT OR REPLACE INTO dir_org (org_id, json) VALUES (?, ?)",
                               arguments: [o.org_id, String(data: try enc.encode(o), encoding: .utf8)])
            }
            for p in snap.products {
                try db.execute(sql: "INSERT OR REPLACE INTO dir_product (id, org_id, json) VALUES (?, ?, ?)",
                               arguments: [p.id, p.org_id_value, String(data: try enc.encode(p), encoding: .utf8)])
            }
            try db.execute(sql: "INSERT OR REPLACE INTO dir_meta (k, v) VALUES ('version', ?)", arguments: [snap.version])
            try db.execute(sql: "INSERT OR REPLACE INTO dir_meta (k, v) VALUES ('downloaded_at', ?)",
                           arguments: [ISO8601DateFormatter().string(from: Date())])
        }
    }

    var isDownloaded: Bool {
        (try? dbQueue.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM dir_org") ?? 0 }) ?? 0 > 0
    }

    var downloadedAt: Date? {
        guard let s = try? dbQueue.read({ db in
            try String.fetchOne(db, sql: "SELECT v FROM dir_meta WHERE k='downloaded_at'")
        }) ?? nil else { return nil }
        return ISO8601DateFormatter().date(from: s)
    }

    var orgCount: Int {
        (try? dbQueue.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM dir_org") ?? 0 }) ?? 0
    }

    // ── local reads: what the map and dossiers ask for ──────────────────────

    func pins() -> [ConciergeService.MapPin] {
        let rows = (try? dbQueue.read { db in
            try String.fetchAll(db, sql: "SELECT json FROM dir_org")
        }) ?? []
        let dec = JSONDecoder()
        return rows.compactMap { try? dec.decode(ConciergeService.DirectoryOrg.self, from: Data($0.utf8)) }
            .map(\.asPin)
    }

    /// A dossier built entirely from the carried directory — works with no signal.
    func dossier(orgId: String) -> ConciergeService.Dossier? {
        guard let orgJSON = (try? dbQueue.read({ db in
            try String.fetchOne(db, sql: "SELECT json FROM dir_org WHERE org_id=?", arguments: [orgId])
        }) ?? nil) else { return nil }
        let dec = JSONDecoder()
        guard let dir = try? dec.decode(ConciergeService.DirectoryOrg.self, from: Data(orgJSON.utf8)) else { return nil }
        let prodRows = (try? dbQueue.read { db in
            try String.fetchAll(db, sql: "SELECT json FROM dir_product WHERE org_id=?", arguments: [orgId])
        }) ?? []
        let products = prodRows.compactMap { try? dec.decode(ConciergeService.Product.self, from: Data($0.utf8)) }
        return ConciergeService.Dossier(
            org: dir.asDossierOrg,
            features: [],
            products: products,
            photos: dir.photos ?? [],
            story: []
        )
    }
}
