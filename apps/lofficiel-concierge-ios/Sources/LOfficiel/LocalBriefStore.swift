// LocalBriefStore.swift — the on-device notebook (GRDB), concierge edition.
//
// FORKED from the capture app's LocalStore pattern (same discipline: writers
// own disjoint tables, fill never wipe, never crash the app over the store).
// Three organs:
//   rule         — cached anticipation graph (dependency_rules), so the T0
//                  closure runs with the network OFF and NO auth
//   brief        — every brief the client composes, locally, before any account
//   ground_cache — the last grounded snapshot per brief, so the darkroom
//                  re-renders offline exactly what was last developed
//
// GRDB is thread-safe; this type is NOT main-actor-confined.

import Foundation
import GRDB

final class LocalBriefStore {
    static let shared = LocalBriefStore()
    private let dbQueue: DatabaseQueue

    private init() {
        let fm = FileManager.default
        let dir = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                               appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
        let path = dir.appendingPathComponent("lofficiel-local.sqlite").path
        let queue: DatabaseQueue
        do {
            queue = try DatabaseQueue(path: path)
        } catch {
            NSLog("LocalBriefStore: file DB open failed (%@) — using in-memory", String(describing: error))
            queue = try! DatabaseQueue()
        }
        dbQueue = queue
        do { try Self.migrator.migrate(queue) }
        catch { NSLog("LocalBriefStore: migrate failed: %@", String(describing: error)) }
    }

    private static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1_brief_organ") { db in
            try db.create(table: "rule") { t in
                t.column("triggerNeed", .text).notNull()
                t.column("impliesNeed", .text).notNull()
                t.column("relation", .text).notNull()
                t.column("priority", .integer).notNull()
                t.primaryKey(["triggerNeed", "impliesNeed"])
            }
            try db.create(table: "brief") { t in
                t.column("id", .text).primaryKey()
                t.column("json", .text).notNull()
                t.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "ground_cache") { t in
                t.column("briefKey", .text).primaryKey()
                t.column("json", .text).notNull()
                t.column("fetchedAt", .datetime).notNull()
            }
        }
        m.registerMigration("v3_comprehension") { db in
            // On-device client comprehension: factual signals only, sandbox-
            // resident, never synced. (kind, subject, detail, at).
            try db.create(table: "signal") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("kind", .text).notNull()
                t.column("subject", .text).notNull()
                t.column("detail", .text)
                t.column("at", .datetime).notNull()
            }
        }
        m.registerMigration("v2_request_ledger") { db in
            // The device's pointer into the house's ledger: quote ids this
            // client created. The STATE always comes fresh from the organ.
            try db.create(table: "request") { t in
                t.column("quoteId", .text).primaryKey()
                t.column("label", .text).notNull()
                t.column("createdAt", .datetime).notNull()
            }
        }
        return m
    }

    // ── the comprehension signals ────────────────────────────────────────────

    struct Signal { let kind: String; let subject: String; let detail: String? }

    func noteSignal(kind: String, subject: String, detail: String?) {
        do {
            try dbQueue.write { db in
                try db.execute(sql: "INSERT INTO signal (kind, subject, detail, at) VALUES (?, ?, ?, ?)",
                               arguments: [kind, subject, detail, Date()])
            }
        } catch { NSLog("LocalBriefStore: noteSignal failed: %@", String(describing: error)) }
    }

    func recentSignals(limit: Int) -> [Signal] {
        (try? dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT kind, subject, detail FROM signal ORDER BY at DESC LIMIT ?", arguments: [limit])
                .map { Signal(kind: $0["kind"], subject: $0["subject"], detail: $0["detail"]) }
        }) ?? []
    }

    // ── the request ledger ───────────────────────────────────────────────────

    func rememberRequest(quoteId: String, label: String) {
        do {
            try dbQueue.write { db in
                try db.execute(sql: "INSERT OR REPLACE INTO request (quoteId, label, createdAt) VALUES (?, ?, ?)",
                               arguments: [quoteId, label, Date()])
            }
        } catch { NSLog("LocalBriefStore: rememberRequest failed: %@", String(describing: error)) }
    }

    func requestIds() -> [(id: String, label: String)] {
        (try? dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT quoteId, label FROM request ORDER BY createdAt DESC LIMIT 50")
                .map { (id: $0["quoteId"] as String, label: $0["label"] as String) }
        }) ?? []
    }

    // ── rules: the T0 anticipation cache ─────────────────────────────────────

    /// Replace the cached graph with the latest server pull. The graph is a
    /// cloud projection refreshing itself (same source), so replace-in-full is
    /// correct here — unlike facts, which supersede.
    func saveRules(_ rules: [ConciergeService.Rule]) {
        do {
            try dbQueue.write { db in
                try db.execute(sql: "DELETE FROM rule")
                for r in rules {
                    try db.execute(
                        sql: "INSERT INTO rule (triggerNeed, impliesNeed, relation, priority) VALUES (?,?,?,?)",
                        arguments: [r.trigger_need, r.implies_need, r.relation, r.priority])
                }
            }
        } catch { NSLog("LocalBriefStore.saveRules failed: %@", String(describing: error)) }
    }

    func loadRules() -> [ConciergeService.Rule] {
        var out: [ConciergeService.Rule] = []
        do {
            try dbQueue.read { db in
                let rows = try Row.fetchAll(db, sql: "SELECT triggerNeed, impliesNeed, relation, priority FROM rule ORDER BY priority")
                out = rows.map {
                    ConciergeService.Rule(trigger_need: $0["triggerNeed"], implies_need: $0["impliesNeed"],
                                          relation: $0["relation"], priority: $0["priority"])
                }
            }
        } catch { NSLog("LocalBriefStore.loadRules failed: %@", String(describing: error)) }
        return out
    }

    // ── briefs ───────────────────────────────────────────────────────────────

    /// Persist a composed brief locally (pre-auth; promoteLocalBrief() lifts it
    /// into a live quote on sign-in — P7).
    func saveBrief(_ brief: ConciergeService.Brief, id: String = UUID().uuidString, now: Date = Date()) {
        guard let data = try? JSONEncoder().encode(brief),
              let json = String(data: data, encoding: .utf8) else { return }
        do {
            try dbQueue.write { db in
                try db.execute(sql: """
                    INSERT INTO brief (id, json, createdAt) VALUES (?,?,?)
                    ON CONFLICT(id) DO UPDATE SET json = excluded.json
                    """, arguments: [id, json, now])
            }
        } catch { NSLog("LocalBriefStore.saveBrief failed: %@", String(describing: error)) }
    }

    // ── ground cache: the darkroom's offline negative ────────────────────────

    /// Deterministic key for a brief (order-stable).
    static func briefKey(_ brief: ConciergeService.Brief) -> String {
        "\(brief.needs.sorted().joined(separator: "+"))|\(brief.guests ?? 0)|\(brief.arrival ?? "")|\(brief.departure ?? "")"
    }

    func cacheGround(_ response: ConciergeService.GroundResponse, for brief: ConciergeService.Brief, now: Date = Date()) {
        guard let data = try? JSONEncoder().encode(response),
              let json = String(data: data, encoding: .utf8) else { return }
        do {
            try dbQueue.write { db in
                try db.execute(sql: """
                    INSERT INTO ground_cache (briefKey, json, fetchedAt) VALUES (?,?,?)
                    ON CONFLICT(briefKey) DO UPDATE SET json = excluded.json, fetchedAt = excluded.fetchedAt
                    """, arguments: [Self.briefKey(brief), json, now])
            }
        } catch { NSLog("LocalBriefStore.cacheGround failed: %@", String(describing: error)) }
    }

    /// The last developed snapshot for this brief, with its fetch time so the
    /// darkroom can render an honest "as of" line — a cached price is SHOWN,
    /// never presented as live.
    func loadGround(for brief: ConciergeService.Brief) -> (response: ConciergeService.GroundResponse, fetchedAt: Date)? {
        do {
            return try dbQueue.read { db -> (ConciergeService.GroundResponse, Date)? in
                guard let row = try Row.fetchOne(db, sql: "SELECT json, fetchedAt FROM ground_cache WHERE briefKey = ?",
                                                 arguments: [Self.briefKey(brief)]),
                      let json = row["json"] as String?,
                      let fetchedAt = row["fetchedAt"] as Date?,
                      let resp = try? JSONDecoder().decode(ConciergeService.GroundResponse.self, from: Data(json.utf8))
                else { return nil }
                return (resp, fetchedAt)
            }
        } catch {
            NSLog("LocalBriefStore.loadGround failed: %@", String(describing: error))
            return nil
        }
    }
}
