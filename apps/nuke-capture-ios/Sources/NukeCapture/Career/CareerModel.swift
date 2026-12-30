// CareerModel.swift — what the Photos tab's first screen holds: the record, this phone's photo days, and what the
// person has just said about a row. The last good record shows at once and the live read replaces it.

import SwiftUI
import Observation

@MainActor @Observable
final class CareerModel {
    private(set) var record: CareerRecord?
    /// This phone's own photo days. They are drawn here and sent nowhere.
    private(set) var phone: PhotoDays?
    private(set) var years: [CareerYear] = []
    private(set) var hues: [String: Int] = [:]
    /// Parts of the last read that failed; what was known before is still shown.
    private(set) var missed: Set<CareerReader.Part> = []
    /// A first read has ended, so an empty screen means there is nothing.
    private(set) var settled = false
    /// Rows waiting for the server.
    private(set) var sending: Set<String> = []
    /// What the server answered when it wasn't a plain yes, by row.
    private(set) var said: [String: String] = [:]
    /// Days a row has just confirmed, so that and only that can be taken back.
    private(set) var undo: [String: [String]] = [:]

    @ObservationIgnored private var user: String?
    @ObservationIgnored private var readAt = Date.distantPast
    @ObservationIgnored private var refreshing = false

    func load(_ access: ProfileLibraryCount.Access, force: Bool = false) async {
        guard let user = SupabaseService.currentUserId else { settled = true; return }
        if self.user != user {
            self.user = user
            record = SavedCareer().read(user: user)
            fold()
        }
        guard force || Date().timeIntervalSince(readAt) > 300 else { return }
        async let server: Void = refresh()
        async let library: Void = readPhone(access)
        _ = await (server, library)
        if !Task.isCancelled { settled = true }
    }

    func refresh() async {
        guard let user, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let read = await CareerReader.read(user: user, onto: record)
        guard !Task.isCancelled, self.user == user, SupabaseService.currentUserId == user else { return }
        record = read.record
        missed = read.missed
        fold()
        guard missed.isEmpty else { return }
        readAt = Date()
        SavedCareer().write(read.record, user: user)
    }

    private func readPhone(_ access: ProfileLibraryCount.Access) async {
        #if DEBUG
        if CareerFixtures.enabled {
            phone = access == .none ? nil : CareerFixtures.phone
            return fold()
        }
        #endif
        // PhotoKit puts up its own prompt when it is asked without a grant.
        guard access != .none, ProfileLibraryCount.now != .none else { phone = nil; return fold() }
        // No sites: every dated photo counts here, not only the ones at places the person confirmed.
        let days = await PhotoDaysReader.load(sites: [])
        guard !Task.isCancelled else { return }
        phone = days
        fold()
    }

    private func fold() {
        years = CareerFold.years(record, device: phone, today: CareerDay.today())
        hues = CareerFold.hues(record)
    }

    // MARK: Right, not right

    struct Answers {
        var open: [CareerRecord.Session] = []
        var right: [CareerRecord.Session] = []
        var wrong: [CareerRecord.Session] = []
        var reason: WorkDaySkips.Reason?
    }

    func answers(_ sessions: [CareerRecord.Session]) -> Answers {
        let skipped = WorkDaySkips.shared.ids(for: user)
        var out = Answers()
        for s in sessions {
            if s.confirmed { out.right.append(s) } else if skipped.contains(s.id.lowercased()) { out.wrong.append(s) } else { out.open.append(s) }
        }
        if !out.wrong.isEmpty {
            let notes = WorkDaySkips.shared.notes(for: user)
            let reasons = Set(out.wrong.map { notes[$0.id.lowercased()]?.reason })
            out.reason = reasons.count == 1 ? reasons.first ?? nil : nil
        }
        return out
    }

    func confirm(_ sessions: [CareerRecord.Session], row: String) async {
        let ids = sessions.map(\.id)
        guard !ids.isEmpty, sending.insert(row).inserted else { return }
        defer { sending.remove(row) }
        said[row] = nil
        let engine = WorkDaySignEngine(read: { try await CareerReader.openDays(ids, user: $0) })
        engine.show(CareerReader.workDays(sessions))
        guard let batch = engine.batch() else { return }
        if await engine.signBatch(batch, selected: Set(ids)) {
            mark(ids, confirmed: true)
            undo[row] = ids
        } else {
            said[row] = engine.note ?? engine.loadError
            await refresh()
        }
    }

    func takeBack(row: String) async {
        guard let ids = undo[row], sending.insert(row).inserted else { return }
        defer { sending.remove(row) }
        said[row] = nil
        do {
            let count = try await CareerReader.unconfirm(ids)
            undo[row] = nil
            if count == ids.count { mark(ids, confirmed: false) } else {
                said[row] = "\(count) of \(ids.count) taken back."
                await refresh()
            }
        } catch { said[row] = "Couldn’t take that back. Try again." }
    }

    private func mark(_ ids: [String], confirmed: Bool) {
        let ids = Set(ids)
        guard var record else { return }
        for i in record.sessions.indices where ids.contains(record.sessions[i].id) { record.sessions[i].confirmed = confirmed }
        keep(record)
    }

    /// The database has nowhere to put "not right" yet. The day, the reason and the time stay on this phone.
    func wrong(_ sessions: [CareerRecord.Session], _ reason: WorkDaySkips.Reason, row: String) {
        guard let user else { return }
        said[row] = nil
        WorkDaySkips.shared.set(true, ids: sessions.map(\.id), reason: reason, for: user)
    }

    func restore(_ sessions: [CareerRecord.Session]) {
        guard let user else { return }
        WorkDaySkips.shared.set(false, ids: sessions.map(\.id), for: user)
    }

    // MARK: A place's name

    /// Nil when the name was saved; otherwise what to tell the person.
    func name(_ place: String, _ text: String) async -> String? {
        do {
            let reply = try await CareerReader.name(place, text)
            guard var record, var row = record.places[reply.place_id] else { return nil }
            row.name = CareerWords.clean(reply.name)
            row.unsure = reply.name_ambiguous ?? false
            record.places[reply.place_id] = row
            keep(record)
            return nil
        } catch { return CareerReader.namingFailure(error) }
    }

    private func keep(_ changed: CareerRecord) {
        record = changed
        fold()
        if let user, missed.isEmpty { SavedCareer().write(changed, user: user) }
    }
}
