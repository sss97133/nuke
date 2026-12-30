// CareerModel.swift — what the Photos tab's first screen holds: the record, this phone's photo days, and what the
// person has just said about a row. The last good record shows at once and the live read replaces it.

import SwiftUI
import Observation

/// What the tab asks of the server. A test answers in its place.
struct CareerCalls {
    var user: @MainActor () -> String? = { SupabaseService.currentUserId }
    var read: (String, CareerRecord?) async -> (record: CareerRecord, missed: Set<CareerReader.Part>) = { await CareerReader.read(user: $0, onto: $1) }
    var open: ([String], String) async throws -> [WorkDaySignEngine.WorkDay] = { try await CareerReader.openDays($0, user: $1) }
    var confirm: ([String], Bool) async throws -> Int = { try await CareerReader.confirm($0, $1) }
    var refuse: ([String], WorkDaySkips.Note) async throws -> [CareerReader.Answered.Day] = { try await CareerReader.refuse($0, $1) }
    var times: ([String], Int, Int) async throws -> [CareerShotWire] = { try await VehicleImageLoader.ownTimes(on: $0, from: $1, to: $2) }
    var photos: ([String]?, Int, Int) async throws -> [VehicleGalleryImage] = { try await VehicleImageLoader.own(on: $0, from: $1, to: $2) }
    var cars: ([String]) async throws -> [CareerCarWire] = { try await CareerReader.cars($0) }
}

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
    /// Rows whose "right" waits for the server: nothing else keeps it.
    private(set) var sending: Set<String> = []
    /// What the server answered when it wasn't a plain yes, by row.
    private(set) var said: [String: String] = [:]
    /// Days a row has just confirmed, so that and only that can be taken back.
    private(set) var undo: [String: [String]] = [:]
    /// How many photos a day's sheet shows, where that is known.
    private(set) var photos: [CareerOpenedDay.Shots: Int] = [:]

    @ObservationIgnored private let calls: CareerCalls
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let saved: SavedCareer
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private var user: String?
    @ObservationIgnored private var readAt = Date.distantPast
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var lastSend: Task<Bool, Never>?
    /// Answers and names the server has taken since the tab opened, and how many are on their way.
    @ObservationIgnored private var edits = 0
    @ObservationIgnored private var answering = 0
    /// The grant and the time zone this phone's days were last read under, and when.
    @ObservationIgnored private var phoneRead: (access: ProfileLibraryCount.Access, zone: String?, at: Date)?

    init(calls: CareerCalls = .init(), defaults: UserDefaults = .standard, saved: SavedCareer = .init(), pause: Duration = .seconds(1)) {
        (self.calls, self.defaults, self.saved, self.pause) = (calls, defaults, saved, pause)
    }

    /// Reads what is older than five minutes, or not read yet. A changed photo grant reads the phone again.
    func load(_ access: ProfileLibraryCount.Access, force: Bool = false) async {
        let user = calls.user()
        if self.user != user {
            self.user = user
            record = user.flatMap { saved.read(user: $0) }
            (missed, said, undo, photos, readAt) = ([], [:], [:], [:], .distantPast)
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
        while let user, calls.user() == user {
            let before = edits
            let read = await calls.read(user, record)
            // Another account, or an answer given meanwhile: this read is older than what is on screen. It starts over after
            // the last answer, or each one would throw the next read away too.
            guard self.user == user, edits == before else {
                repeat { try? await Task.sleep(for: pause) } while answering > 0
                continue
            }
            record = read.record
            missed = read.missed
            fold()
            if missed.isEmpty {
                readAt = Date()
                saved.write(read.record, user: user)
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
        shown?.take(WorkDaySkips.shared.notes(for: user, in: defaults))
        var today = CareerDay.today()
        #if DEBUG
        if CareerFixtures.invented { today = CareerFixtures.today }
        #endif
        years = CareerFold.years(shown, device: phone, today: today)
        hues = CareerFold.hues(shown)
    }

    /// What stands where there are no years. A read that failed never says there is nothing.
    enum Blank { case reading, unread, choose, empty }
    func blank(_ access: ProfileLibraryCount.Access) -> Blank {
        !settled ? .reading : !missed.isEmpty ? .unread : access == .none ? .choose : .empty
    }

    // MARK: A day's photos

    /// Counts what the sheets of a list of days would show, in one read, by the rule those read by.
    func count(_ days: [CareerOpenedDay.Shots]) async {
        guard let from = days.map(\.from).min(), let to = days.map(\.to).max(),
              let shots = try? await calls.times(Set(days.flatMap(\.cars)).sorted(), from, to) else { return }
        let found = CareerFold.photos(days, among: shots, most: VehicleImageLoader.most)
        for day in days { photos[day] = found[day] }
    }

    /// The person's photos of a day on its car. When none is left there, their photos of those hours wherever they are
    /// filed, and where that is.
    func photos(of day: CareerOpenedDay.Shots) async throws -> (photos: [VehicleGalleryImage], filed: String?) {
        let own = CareerFold.once(try await calls.photos(day.cars, day.from, day.to), \.id, \.duplicate_of)
        photos[day] = own.isEmpty ? nil : own.count
        if !own.isEmpty { return (own, nil) }
        let all = CareerFold.once(try await calls.photos(nil, day.from, day.to), \.id, \.duplicate_of)
        guard !all.isEmpty else { return ([], nil) }
        let on = Set(all.compactMap(\.vehicle_id))
        var cars = CareerRecord()
        cars.take(try await calls.cars(on.sorted()))
        return (all, CareerWords.filed(under: on.map { cars.owner($0, named: on) }, loose: all.contains { $0.vehicle_id == nil }))
    }

    // MARK: Right, not right

    /// What has been said about the days in a row.
    struct Answers {
        private(set) var open: [CareerYear.WorkDay] = []
        private(set) var right: [CareerYear.WorkDay] = []
        private(set) var wrong: [CareerYear.WorkDay] = []

        init(_ days: [CareerYear.WorkDay]) {
            for day in days {
                if !day.stands { wrong.append(day) } else if day.confirmed { right.append(day) } else { open.append(day) }
            }
        }

        /// The open days "right" is offered for. One tap over many days leaves out the ones whose own reading doubts them.
        func offered(together: Bool) -> [CareerYear.WorkDay] { together ? open.filter { !$0.doubted } : open }

        /// The row still asks. A tap that left a doubted day open has been answered all the same.
        func asks(together: Bool, tapped: Bool) -> Bool { !open.isEmpty && !(offered(together: together).isEmpty && tapped) }

        /// Its answer can be taken back here. A row for many days offers that for a "right" only after its own tap; each of
        /// its days always does.
        func undoes(together: Bool, tapped: Bool) -> Bool { right.isEmpty || !together || tapped }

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
        let sessions = CareerFold.records(days).filter { $0.refusal == nil && !$0.confirmed }
        guard let user, !sessions.isEmpty, sending.insert(row).inserted else { return }
        said[row] = nil
        let done = await answer { await sign(sessions, user, row) }
        // The row has its answer, or says why not. What else changed is read without it waiting.
        sending.remove(row)
        if !done { await refresh() }
    }

    /// False when the record has to be read again.
    private func sign(_ sessions: [CareerRecord.Session], _ user: String, _ row: String) async -> Bool {
        let ids = sessions.map(\.id), keys = Set(ids.map { $0.lowercased() })
        let waits = { [defaults] in !keys.isDisjoint(with: WorkDaySkips.shared.notes(for: user, in: defaults).keys) }
        // A day taken back a moment ago is confirmed only once the server has given it back.
        if record?.canRefuse == true, waits() {
            _ = await send()
            if waits() { said[row] = "Couldn’t reach the server. Try again."; return true }
        }
        // The engine passes over what was skipped on the Work days screen. "Right" is the later word.
        WorkDaySkips.shared.unskip(ids, for: user, in: defaults)
        let engine = WorkDaySignEngine(defaults: defaults, account: { [calls] in calls.user() }, read: { [calls] in try await calls.open(ids, $0) },
                                       confirmBatch: { [calls] in try await calls.confirm($0, true) })
        engine.show(CareerReader.workDays(sessions))
        guard let batch = engine.batch(), await engine.signBatch(batch, selected: Set(ids)) else {
            said[row] = engine.note ?? engine.loadError ?? "Couldn’t confirm that. Try again."
            return false
        }
        change { $0.confirm(ids, true) }
        undo[row] = ids
        return true
    }

    /// Takes a "right" back: what this row's own tap confirmed, or after a restart the last answer about its days.
    func takeBack(_ days: [CareerYear.WorkDay], row: String) async {
        let ids = undo[row] ?? CareerFold.last(days, \.confirmedAt)
        guard !ids.isEmpty, sending.insert(row).inserted else { return }
        said[row] = nil
        let count = await answer { try? await calls.confirm(ids, false) }
        sending.remove(row)
        guard let count else { return said[row] = "Couldn’t take that back. Try again." }
        undo[row] = nil
        if count == ids.count { return change { $0.confirm(ids, false) } }
        said[row] = "\(count) of \(ids.count) taken back."
        await refresh()
    }

    /// Runs an answer, so that a read knows one is on its way.
    private func answer<T>(_ call: () async -> T) async -> T {
        answering += 1
        defer { answering -= 1 }
        return await call()
    }

    /// Writes what the server has just taken into the record on screen.
    private func change(_ edit: (inout CareerRecord) -> Void) {
        guard var record else { return }
        edit(&record)
        keep(record)
    }

    /// Says days are wrong: every record that still stands under each square, in one call. With no reason it takes the last
    /// such answer about them back, and none before it. This phone keeps the answer at once, so nothing on screen waits for
    /// the server, and sends it when that can take it.
    func say(_ reason: WorkDaySkips.Reason?, _ days: [CareerYear.WorkDay], row: String) async {
        let ids = reason == nil ? CareerFold.last(days) { $0.refusal?.order } : CareerFold.standing(days)
        guard let user, !ids.isEmpty else { return }
        for key in [row] + ids { said[key] = nil }
        WorkDaySkips.shared.say(reason, ids, for: user, in: defaults)
        fold()
        if record?.canRefuse == true, await send(row) { await refresh() }
    }

    /// Sends what this phone still holds, after any send already under way, so an answer never overtakes the one before
    /// it. True when the record has to be read again to see what stands.
    private func send(_ row: String? = nil) async -> Bool {
        let before = lastSend
        let task = Task { _ = await before?.value; return await sendUnsent(row) }
        lastSend = task
        return await answer { await task.value }
    }

    /// One call for each answer given. It stops at the first without a reply: the rest waits until the tab opens again.
    private func sendUnsent(_ row: String?) async -> Bool {
        var stale = false
        for (note, ids) in WorkDaySkips.shared.unsent(for: user, in: defaults) {
            guard let user, let days = try? await calls.refuse(ids, note), self.user == user else { break }
            let ended = Dictionary(grouping: days.filter { CareerReader.ends($0.status, refusing: note.reason != nil) }, by: \.status)
                .mapValues { $0.map { $0.session_id.lowercased() } }
            // A newer answer given meanwhile stays, and is sent next.
            let now = WorkDaySkips.shared.notes(for: user, in: defaults)
            WorkDaySkips.shared.settle(ended.values.flatMap(\.self).filter { now[$0] == note }, for: user, in: defaults)
            let stands = ["refused", "already_refused", "changed", "taken_back", "not_refused"].flatMap { ended[$0] ?? [] }
            change { for id in stands { $0.refused[id] = note.reason.map { .init(reason: $0, at: CareerDay.stamp(note.at)) } } }
            // Of a day that was read as refused only a date is known.
            if note.reason == nil, record?.work.contains(where: { $0.dated && !Set(stands).isDisjoint(with: $0.sessions) }) == true { stale = true }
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
        await answer {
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
    }

    private func keep(_ changed: CareerRecord) {
        edits += 1
        record = changed
        fold()
        if let user, missed.isEmpty { saved.write(changed, user: user) }
    }
}
