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
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// Answers and names the server has taken since the tab opened.
    @ObservationIgnored private var edits = 0
    /// The grant this phone's days were last read under, and when.
    @ObservationIgnored private var phoneRead: (access: ProfileLibraryCount.Access, at: Date)?

    /// Reads what is older than five minutes, or not read yet. A changed photo grant reads the phone again.
    func load(_ access: ProfileLibraryCount.Access, force: Bool = false) async {
        let user = SupabaseService.currentUserId
        if self.user != user {
            self.user = user
            record = user.flatMap { SavedCareer().read(user: $0) }
            (missed, said, undo, readAt) = ([], [:], [:], .distantPast)
            fold()
        }
        let old = { (at: Date) in Date().timeIntervalSince(at) > 300 }
        let server = force || old(readAt), library = force || phoneRead.map { $0.access != access || old($0.at) } ?? true
        await withTaskGroup(of: Void.self) { group in
            if server { group.addTask { await self.refresh() } }
            if library { group.addTask { await self.readPhone(access) } }
        }
        if !Task.isCancelled { settled = true }
    }

    /// One read at a time: a caller that meets one waits for it. It belongs to nobody's view, so a system prompt or
    /// another tab doesn't end it half way.
    func refresh() async {
        if let reading { return await reading.value }
        let task = Task { await read() }
        reading = task
        await task.value
    }

    private func read() async {
        defer { reading = nil }
        while let user, SupabaseService.currentUserId == user {
            let before = edits
            let read = await CareerReader.read(user: user, onto: record)
            // Another account, or an answer given meanwhile: this read is older than what is on screen.
            guard self.user == user, edits == before else { continue }
            record = read.record
            missed = read.missed
            fold()
            if missed.isEmpty {
                readAt = Date()
                SavedCareer().write(read.record, user: user)
            }
            return
        }
    }

    private func readPhone(_ access: ProfileLibraryCount.Access) async {
        #if DEBUG
        if CareerFixtures.enabled {
            phone = access == .none ? nil : CareerFixtures.phone
            return fold()
        }
        #endif
        // PhotoKit puts up its own prompt when it is asked without a grant.
        guard access != .none, ProfileLibraryCount.now != .none else { (phone, phoneRead) = (nil, nil); return fold() }
        // No sites: every dated photo counts here, not only the ones at places the person confirmed. No screenshots:
        // the server doesn't count a day by them either.
        let days = await PhotoDaysReader.load(sites: [], screenshots: false)
        guard !Task.isCancelled else { return }
        (phone, phoneRead) = (days, (access, Date()))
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
        edits += 1
        record = changed
        fold()
        if let user, missed.isEmpty { SavedCareer().write(changed, user: user) }
    }
}
