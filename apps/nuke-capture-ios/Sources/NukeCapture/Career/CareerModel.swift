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
    @ObservationIgnored private var lastSend: Task<Bool, Never>?
    /// Answers and names the server has taken since the tab opened.
    @ObservationIgnored private var edits = 0
    /// The grant and the time zone this phone's days were last read under, and when.
    @ObservationIgnored private var phoneRead: (access: ProfileLibraryCount.Access, zone: String?, at: Date)?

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
            group.addTask { if await self.send() || server { await self.refresh() } }
            if library { group.addTask { await self.readPhone(access) } }
        }
        // The first map says which clock photos without a location go by.
        if let phoneRead, phoneRead.zone != record?.usual?.zone { await readPhone(access) }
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
        let zone = record?.usual?.zone
        let days = await PhotoDaysReader.load(sites: [], screenshots: false, unplaced: zone.flatMap(PhotoFact.zone))
        guard !Task.isCancelled else { return }
        (phone, phoneRead) = (days, (access, zone, Date()))
        fold()
    }

    private func fold() {
        var shown = record
        shown?.take(WorkDaySkips.shared.notes(for: user))
        var today = CareerDay.today()
        #if DEBUG
        if CareerFixtures.invented { today = CareerFixtures.today }
        #endif
        years = CareerFold.years(shown, device: phone, today: today)
        hues = CareerFold.hues(shown)
    }

    // MARK: Right, not right

    /// What has been said about the days in a row.
    struct Answers {
        private(set) var open: [CareerYear.WorkDay] = []
        private(set) var right: [CareerYear.WorkDay] = []
        private(set) var wrong: [CareerYear.WorkDay] = []

        init(_ days: [CareerYear.WorkDay]) {
            for day in days {
                if !day.stands { wrong.append(day) } else if day.standing.allSatisfy(\.confirmed) { right.append(day) } else { open.append(day) }
            }
        }

        /// The open days "right" is offered for. One tap over many days leaves out the ones whose own reading doubts them.
        func offered(together: Bool) -> [CareerYear.WorkDay] { together ? open.filter { !$0.doubted } : open }

        /// The line under a row, only for what its marks can't say.
        func line(together: Bool) -> String? {
            if !open.isEmpty {
                let left = CareerFold.count(open)
                return left < CareerFold.count(open + right) || offered(together: together).isEmpty ? "\(left) left to check" : nil
            }
            if wrong.isEmpty { return nil }
            if !right.isEmpty { return "\(CareerWords.days(CareerFold.count(wrong))) not right" }
            let said = Set(CareerFold.records(wrong).compactMap { $0.refusal?.reason })
            let reasons = WorkDaySkips.Reason.allCases.filter(said.contains).map(\.words)
            return ((reasons.isEmpty ? ["Not right"] : reasons) + (onPhone ? ["stays on this phone"] : [])).joined(separator: " · ")
        }

        /// The server hasn't taken all of it.
        var onPhone: Bool { CareerFold.records(wrong).contains { $0.refusal?.unsent == true } }
    }

    func confirm(_ days: [CareerYear.WorkDay], row: String) async {
        let sessions = CareerFold.records(days).filter { $0.refusal == nil && !$0.confirmed }, ids = sessions.map(\.id)
        guard !ids.isEmpty, sending.insert(row).inserted else { return }
        defer { sending.remove(row) }
        said[row] = nil
        // A day taken back a moment ago is confirmed only once the server has given it back.
        if record?.canRefuse == true {
            _ = await send()
            let waiting = WorkDaySkips.shared.notes(for: user)
            guard !ids.contains(where: { waiting[$0.lowercased()] != nil }) else { return said[row] = "Couldn’t reach the server. Try again." }
        }
        let engine = WorkDaySignEngine(read: { try await CareerReader.openDays(ids, user: $0) })
        engine.show(CareerReader.workDays(sessions))
        guard let batch = engine.batch() else { return }
        if await engine.signBatch(batch, selected: Set(ids)) {
            change(ids) { $0.confirmed = true }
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
            if count == ids.count { change(ids) { $0.confirmed = false } } else {
                said[row] = "\(count) of \(ids.count) taken back."
                await refresh()
            }
        } catch { said[row] = "Couldn’t take that back. Try again." }
    }

    /// Writes what the server has just taken into the record on screen.
    private func change(_ ids: [String], _ edit: (inout CareerRecord.Session) -> Void) {
        let ids = Set(ids.map { $0.lowercased() })
        guard var record else { return }
        for i in record.sessions.indices where ids.contains(record.sessions[i].id.lowercased()) { edit(&record.sessions[i]) }
        keep(record)
    }

    /// Says days are wrong, or with no reason takes that back: every record under each square, in one call. It stands on
    /// this phone at once and goes to the server when that can take it.
    func say(_ reason: WorkDaySkips.Reason?, _ days: [CareerYear.WorkDay], row: String) async {
        guard let user else { return }
        let ids = CareerFold.records(days).map(\.id)
        for key in [row] + ids { said[key] = nil }
        WorkDaySkips.shared.say(reason, ids, for: user)
        fold()
        guard record?.canRefuse == true, sending.insert(row).inserted else { return }
        defer { sending.remove(row) }
        if await send(row) { await refresh() }
    }

    /// Sends what this phone still holds, after any send already under way, so an answer never overtakes the one before
    /// it. True when the record has to be read again to see what stands.
    private func send(_ row: String? = nil) async -> Bool {
        let before = lastSend
        let task = Task { _ = await before?.value; return await sendUnsent(row) }
        lastSend = task
        return await task.value
    }

    /// One call for each answer given. It stops at the first without a reply: the rest waits until the tab opens again.
    private func sendUnsent(_ row: String?) async -> Bool {
        var stale = false
        for (note, ids) in WorkDaySkips.shared.unsent(for: user) {
            guard let user, let days = try? await CareerReader.refuse(ids, note), self.user == user else { break }
            let ended = Dictionary(grouping: days.filter { CareerReader.ends($0.status, refusing: note.reason != nil) }, by: \.status)
                .mapValues { $0.map { $0.session_id.lowercased() } }
            // A newer answer given meanwhile stays, and is sent next.
            let now = WorkDaySkips.shared.notes(for: user)
            WorkDaySkips.shared.settle(ended.values.flatMap(\.self).filter { now[$0] == note }, for: user)
            change(["refused", "already_refused", "changed", "taken_back", "not_refused"].flatMap { ended[$0] ?? [] }) {
                $0.refusal = note.reason.map { .init(reason: $0) }
                // A day that was read as refused came without its photos and words.
                if $0.refusal == nil, $0.photos == 0 { stale = true }
            }
            for id in ended["finalized"] ?? [] {
                said[id] = "This job is closed. The day stays."
                if let row { said[row] = said[id] }
            }
            if ["older", "not_yours", "replaced"].contains(where: { ended[$0] != nil }) { stale = true }
        }
        return stale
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
