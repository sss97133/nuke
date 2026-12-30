// CareerReader.swift — reads a person's career record, keeps the last good answer, and sends what they say about it:
// these work days are right, or wrong and why, either of those taken back, and what a place is called. Nothing from the
// phone's own photo library is read or sent here.

import Foundation
import Supabase

enum CareerReader {
    enum Part: CaseIterable, Sendable { case places, work, cars }

    /// The reads run together. A part that fails keeps what `old` held and is named in `missed`.
    static func read(user: String, onto old: CareerRecord?) async -> (record: CareerRecord, missed: Set<Part>) {
        async let map = attempt { try await self.map() }
        async let names = attempt { try await self.places(user) }
        async let days = attempt { try await self.work() }
        async let records = attempt { try await self.sessions(user) }
        async let refused = attempt { try await self.refusals(user) }
        var record = old ?? CareerRecord(), missed: Set<Part> = []
        let read = await (map: map, names: names, days: days, records: records, refused: refused)
        if read.map != nil, read.names != nil { record.places = [:] }   // both are fresh, so nothing old stays
        if let map = read.map { record.take(map) } else { missed.insert(.places) }
        if let names = read.names { record.take(names.rows, user: user) }
        if let refused = read.refused { record.take(refused, user: user) } else { missed.insert(.work) }
        if let days = read.days { record.take(days.rows, total: days.total, user: user) } else { missed.insert(.work) }
        if let records = read.records { record.take(records.rows, user: user) } else { missed.insert(.work) }

        let before = record.cars
        record.cars = [:]
        var asked: Set<String> = []
        // A merged car names another record, which can itself have been merged.
        while true {
            let ids = record.missingCars.filter { !asked.contains($0) }
            if ids.isEmpty { break }
            asked.formUnion(ids)
            guard let rows = await attempt({ try await self.cars(ids) }) else {
                record.cars = before
                missed.insert(.cars)
                break
            }
            record.take(rows)
        }
        return (record, missed)
    }

    private static func attempt<T: Sendable>(_ read: @Sendable () async throws -> T) async -> T? {
        do { return try await read() } catch {
            if !(error is CancellationError) { NSLog("NukeCapture career read failed: %@", String(describing: error)) }
            return nil
        }
    }

    private static func map() async throws -> CareerMapWire {
        try await SupabaseService.client.rpc("library_career_map").execute().value
    }

    private static func places(_ user: String) async throws -> (rows: [CareerPlaceWire], total: Int) {
        try await pages("place_id") {
            SupabaseService.client.from("v_library_places_named").select("user_id,place_id,name,area,name_ambiguous", count: $0).eq("user_id", value: user)
        }
    }

    /// The days worked, as the server counts them. It answers only for the person signed in.
    private static func work() async throws -> (rows: [CareerWorkWire], total: Int) {
        try await pages(newest: "day", "vehicle_id") { try SupabaseService.client.rpc("work_days", count: $0) }
    }

    private static func sessions(_ user: String) async throws -> (rows: [CareerSessionWire], total: Int) {
        try await pages(newest: "session_date", "id") {
            SupabaseService.client.from("work_sessions").select(sessionColumns, count: $0).eq("user_id", value: user)
        }
    }

    /// Nil when the server has no such table yet.
    private static func refusals(_ user: String) async throws -> [CareerRefusalWire]? {
        do {
            return try await pages(newest: "session_date", "session_id") {
                SupabaseService.client.from("work_day_refusals")
                    .select("session_id,user_id,vehicle_id,place_id,session_date,reason", count: $0)
                    .eq("user_id", value: user).is("superseded_at", value: nil)
            }.rows
        } catch let error as PostgrestError where error.code == "PGRST205" { return nil }
    }

    /// The API returns at most 1,000 rows at a time, so they are paged in a fixed order and held against its own count.
    private static func pages<Row: Decodable & Sendable>(
        newest date: String? = nil, _ id: String, _ query: (CountOption?) throws -> PostgrestFilterBuilder
    ) async throws -> (rows: [Row], total: Int) {
        var rows: [Row] = [], total = 0
        repeat {
            var asked: PostgrestTransformBuilder = try query(rows.isEmpty ? .exact : nil)
            if let date { asked = asked.order(date, ascending: false) }
            let page: PostgrestResponse<[Row]> = try await asked.order(id, ascending: true)
                .range(from: rows.count, to: rows.count + 999).execute()
            if rows.isEmpty { total = page.count ?? page.value.count }
            if page.value.isEmpty { break }
            rows += page.value
        } while rows.count < total
        return (rows, total)
    }

    private static let sessionColumns = "id,user_id,vehicle_id,start_time,end_time,image_count,owner_confirmed_at,title"

    private static func cars(_ ids: [String]) async throws -> [CareerCarWire] {
        var rows: [CareerCarWire] = []
        for start in stride(from: 0, to: ids.count, by: 100) {
            rows += try await SupabaseService.client.from("vehicles")
                .select("id,year,make,model,primary_image_url,deleted_at,merged_into_vehicle_id")
                .in("id", values: Array(ids[start..<min(start + 100, ids.count)])).execute().value
        }
        return rows
    }

    // MARK: What a person can say

    /// The same days as the record holds them this moment, still open and still theirs, for the engine's own recheck.
    static func openDays(_ ids: [String], user: String) async throws -> [WorkDaySignEngine.WorkDay] {
        var rows: [CareerSessionWire] = []
        for start in stride(from: 0, to: ids.count, by: 100) {
            rows += try await SupabaseService.client.from("work_sessions").select(sessionColumns)
                .eq("user_id", value: user).is("owner_confirmed_at", value: nil)
                .in("id", values: Array(ids[start..<min(start + 100, ids.count)])).execute().value
        }
        var fresh = CareerRecord()
        fresh.take(rows, user: user)
        let asked = Set(ids)
        return workDays(fresh.sessions.values.filter { asked.contains($0.id) && !$0.confirmed })
    }

    /// Each record by its own UTC date, as the engine's other callers read them.
    static func workDays(_ sessions: [CareerRecord.Session]) -> [WorkDaySignEngine.WorkDay] {
        sessions.sorted { ($0.start, $1.id) > ($1.start, $0.id) }.map {
            .init(id: $0.id, vehicleId: $0.car, sessionDate: CareerDay.key(CareerDay.at($0.start)), durationMinutes: 0, vehicleLabel: "")
        }
    }

    /// Takes a confirmation back. Returns how many days the server changed.
    static func unconfirm(_ ids: [String]) async throws -> Int {
        struct P: Encodable { let p_session_ids: [String]; let p_confirm = false }
        return try await SupabaseService.client.rpc("confirm_work_sessions_bulk", params: P(p_session_ids: ids)).execute().value
    }

    struct Answered: Decodable, Sendable {
        struct Day: Decodable, Sendable { let session_id, status: String }
        let sessions: [Day]
    }

    /// Says days are wrong and why, or takes that back. The reply has a status for each day.
    static func refuse(_ ids: [String], _ note: WorkDaySkips.Note) async throws -> [Answered.Day] {
        let answered: Answered = try await SupabaseService.client.rpc("refuse_work_sessions", params: refusal(ids, note)).execute().value
        return answered.sessions
    }

    /// Null is sent as null: without the key the API looks for another function and finds none. An answer sent as it is
    /// given takes the server's time, as a "right" does. One that waited on the phone brings the time of the tap.
    static func refusal(_ ids: [String], _ note: WorkDaySkips.Note, now: Date = Date()) -> [String: AnyJSON] {
        ["p_session_ids": .array(ids.map(AnyJSON.string)), "p_reason": note.reason.map { .string($0.rawValue) } ?? .null,
         "p_said_at": now.timeIntervalSince(note.at) < 10 ? .null : .string(note.at.ISO8601Format(.init(includingFractionalSeconds: true)))]
    }

    /// Whether a status ends an answer. Anything else, and no reply at all, leaves it on the phone to be sent again.
    static func ends(_ status: String, refusing: Bool) -> Bool {
        switch status {
        case "older", "not_yours": true
        case "refused", "already_refused", "changed", "finalized": refusing
        case "taken_back", "not_refused", "replaced": !refusing
        default: false
        }
    }

    struct Named: Decodable, Sendable { let place_id: String; let name: String?; let name_ambiguous: Bool? }

    /// An empty name takes the person's own name back.
    static func name(_ place: String, _ name: String) async throws -> Named {
        struct P: Encodable { let p_place_id: String; let p_name: String }
        return try await SupabaseService.client
            .rpc("record_library_place_name", params: P(p_place_id: place, p_name: name)).execute().value
    }

    static func namingFailure(_ error: Error) -> String {
        switch (error as? PostgrestError)?.code {
        case "22001": "Use 80 characters or fewer."
        case "P0002": "This place has changed. Pull down to refresh."
        case "28000": "Sign in again to name places."
        default: "Couldn’t save the name. Try again."
        }
    }
}

/// The last good record for one account, so the tab opens on it while the live read runs. Replaced whole, never merged,
/// never returned to another account. In Caches: iOS may drop it, and the next good read writes it again.
struct SavedCareer {
    var file = URL.cachesDirectory.appending(path: "career-record.json")
    private struct Saved: Codable { let user: String; let record: CareerRecord }

    func write(_ record: CareerRecord, user: String) {
        do {
            try JSONEncoder().encode(Saved(user: user.lowercased(), record: record))
                .write(to: file, options: [.atomic, .completeFileProtection])
        } catch { NSLog("NukeCapture saved career write failed: %@", String(describing: error)) }
    }

    func read(user: String) -> CareerRecord? {
        guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.user == user.lowercased() else { return nil }
        return saved.record
    }
}
