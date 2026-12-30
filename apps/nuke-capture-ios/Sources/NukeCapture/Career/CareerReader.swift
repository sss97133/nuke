// CareerReader.swift — reads a person's career record, keeps the last good answer, and sends the three things they can
// say about it: these work days are right, take that back, and what a place is called. Nothing from the phone's own
// photo library is read or sent here.

import Foundation
import Supabase

enum CareerReader {
    enum Part: CaseIterable, Sendable { case places, work, cars }

    /// The reads run together. A part that fails keeps what `old` held and is named in `missed`.
    static func read(user: String, onto old: CareerRecord?) async -> (record: CareerRecord, missed: Set<Part>) {
        async let map = attempt { try await self.map() }
        async let names = attempt { try await self.workPlaces(user) }
        async let days = attempt { try await self.sessions(user) }
        var record = old ?? CareerRecord(), missed: Set<Part> = []
        let read = await (map: map, names: names, days: days)
        if read.map != nil, read.names != nil { record.places = [:] }   // both are fresh, so nothing old stays
        if let map = read.map { record.take(map) } else { missed.insert(.places) }
        if let names = read.names { record.take(names, user: user) }
        if let days = read.days { record.take(days.rows, total: days.total, user: user) } else { missed.insert(.work) }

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

    private static func workPlaces(_ user: String) async throws -> [CareerWorkWire] {
        try await SupabaseService.client.from("v_library_career_work").select("user_id,place_id,place,area")
            .eq("user_id", value: user).order("year", ascending: false).limit(1000).execute().value
    }

    /// The API returns at most 1,000 rows at a time, so the days are paged and held against the server's own count.
    private static func sessions(_ user: String) async throws -> (rows: [CareerSessionWire], total: Int) {
        func page(from start: Int) async throws -> PostgrestResponse<[CareerSessionWire]> {
            try await SupabaseService.client.from("work_sessions").select(sessionColumns, count: start == 0 ? .exact : nil)
                .eq("user_id", value: user).order("session_date", ascending: false).order("id", ascending: true)
                .range(from: start, to: start + 999).execute()
        }
        let first = try await page(from: 0)
        var rows = first.value
        let total = first.count ?? rows.count
        while rows.count < total {
            let next = try await page(from: rows.count).value
            if next.isEmpty { break }
            rows += next
        }
        return (rows, total)
    }

    private static let sessionColumns = "id,user_id,vehicle_id,session_date,place_id,image_count,owner_confirmed_at"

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
        fresh.take(rows, total: rows.count, user: user)
        let asked = Set(ids)
        return workDays(fresh.sessions.filter { asked.contains($0.id) && !$0.confirmed })
    }

    static func workDays(_ sessions: [CareerRecord.Session]) -> [WorkDaySignEngine.WorkDay] {
        sessions.sorted { ($0.day, $1.id) > ($1.day, $0.id) }.map {
            .init(id: $0.id, vehicleId: $0.car, sessionDate: CareerDay.key($0.day), durationMinutes: 0, vehicleLabel: "")
        }
    }

    /// Takes a confirmation back. Returns how many days the server changed.
    static func unconfirm(_ ids: [String]) async throws -> Int {
        struct P: Encodable { let p_session_ids: [String]; let p_confirm = false }
        return try await SupabaseService.client.rpc("confirm_work_sessions_bulk", params: P(p_session_ids: ids)).execute().value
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
