import XCTest
@testable import NukeCapture

/// What a tap does, from the row to the server and back. The server is a few closures here, and every day is invented.
@MainActor
final class CareerModelTests: XCTestCase {
    /// Keeps what it is told, as the live one does: a refused record is listed nowhere but among the refusals, and every
    /// record of one call has one time.
    @MainActor private final class Server {
        let me = "00000000-0000-4000-8000-0000000000d1"
        /// Two days of one car that share a record, and each has one of its own.
        var days = [(day: "2020-05-01", ids: ["before", "over"], also: "2020-05-02"), (day: "2020-05-02", ids: ["over", "after"], also: "2020-05-01")]
        var refused: [String: String] = [:], confirmed: [String: String] = [:]
        var sent: [(ids: [String], reason: String?)] = [], reads = 0, clock = 0
        /// Awaited before a call is answered. Throwing is no answer.
        var beforeRefusing: () async throws -> Void = {}
        var beforeConfirming: () async throws -> Void = {}
        var beforeReading: () async -> Void = {}
        var missed: Set<CareerReader.Part> = []

        private func now() -> String { clock += 1; return "2020-06-01T00:00:0\(clock).5+00:00" }
        private func wire(_ id: String) -> CareerSessionWire {
            let at = ["before": "2020-05-01T17", "over": "2020-05-02T02", "after": "2020-05-02T20"][id]! + ":00:00+00:00"
            return .init(id: id, user_id: me, start_time: at, end_time: at, vehicle_id: "car", owner_confirmed_at: confirmed[id], title: nil, image_count: 1)
        }
        private func record(_ old: CareerRecord?) -> CareerRecord {
            var record = old ?? CareerRecord()
            record.take(refused.map { .init(session_id: $0.key, user_id: me, vehicle_id: "car", session_date: "2020-05-02", reason: "work", place_id: nil, said_at: $0.value) }, user: me)
            let rows = days.map { row in (row.day, row.ids.filter { refused[$0] == nil }, row.also) }.filter { !$0.1.isEmpty }
            record.take(rows.map { .init(user_id: me, vehicle_id: "car", day: $0.0, place_id: nil, session_ids: $0.1, also_days: [$0.2], confirmed: $0.1.allSatisfy { confirmed[$0] != nil }) },
                        total: rows.count, user: me)
            record.take(["before", "over", "after"].filter { refused[$0] == nil }.map(wire), user: me)
            record.take([.init(id: "car", year: 1970, make: "Fixture", model: "One", primary_image_url: nil, deleted_at: nil, merged_into_vehicle_id: nil)])
            return record
        }
        var calls: CareerCalls {
            var calls = CareerCalls()
            calls.user = { self.me }
            calls.read = { _, old in
                self.reads += 1
                let read = (self.record(old), self.missed)
                await self.beforeReading()
                return read
            }
            calls.open = { ids, _ in
                var fresh = CareerRecord()
                fresh.take(ids.filter { self.confirmed[$0] == nil && self.refused[$0] == nil }.map(self.wire), user: self.me)
                return CareerReader.workDays(Array(fresh.sessions.values))
            }
            calls.confirm = { ids, yes in
                try await self.beforeConfirming()
                let at = self.now()
                for id in ids { self.confirmed[id] = yes ? self.confirmed[id] ?? at : nil }
                return ids.count
            }
            calls.refuse = { ids, note in
                self.sent.append((ids, note.reason?.rawValue))
                try await self.beforeRefusing()
                let at = self.now()
                return ids.map { id in
                    self.refused[id] = note.reason == nil ? nil : at
                    return .init(session_id: id, status: note.reason == nil ? "taken_back" : "refused")
                }
            }
            return calls
        }
    }

    private var store = UserDefaults(), suite = "", file = URL.temporaryDirectory

    override func setUp() async throws {
        suite = "CareerModelTests." + UUID().uuidString
        store = UserDefaults(suiteName: suite)!
        file = URL.temporaryDirectory.appending(path: suite + ".json")
    }
    override func tearDown() async throws {
        store.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: file)
    }

    /// As the app opens it: on what this phone kept, then on what the server says.
    private func opened(_ server: Server) async -> CareerModel {
        let model = CareerModel(calls: server.calls, defaults: store, saved: SavedCareer(file: file), pause: .milliseconds(20))
        await model.load(.none)
        return model
    }
    private func day(_ n: Int, _ model: CareerModel) -> CareerYear.WorkDay {
        model.years[0].cars[0].days.first { CareerDay.key($0.day) == "2020-05-0\(n)" && !$0.dated }!
    }
    private func until(_ what: String, _ done: () -> Bool) async {
        for _ in 0..<1000 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }

    /// Refused with the first day, the shared record keeps that answer when the second day is answered and taken back: by the
    /// tap's own time, and after a restart by the server's.
    func testUndoLeavesAnEarlierRefusalAlone() async {
        for restarts in [false, true] {
            let server = Server()
            var model = await opened(server)
            await model.say(.work, [day(1, model)], row: "one")
            XCTAssertEqual(server.sent.last?.ids, ["before", "over"])
            await model.say(.car, [day(2, model)], row: "two")
            XCTAssertEqual(server.sent.last?.ids, ["after"], "it was sent once with the first day")
            XCTAssertTrue(model.years[0].marks.isEmpty)
            if restarts { model = await opened(server) }
            await model.say(nil, [day(2, model)], row: "two")
            XCTAssertEqual(server.sent.last?.ids, ["after"], "restarts: \(restarts)")
            XCTAssertNil(server.sent.last?.reason)
            XCTAssertEqual(server.refused.keys.sorted(), ["before", "over"])
            XCTAssertEqual(model.years[0].marks.keys.map(CareerDay.key), ["2020-05-02"])
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// The answer stands on the phone the moment it is given. A server that doesn't answer holds nothing up, and it is sent
    /// again, once, when the tab opens.
    func testAnAnswerIsKeptBeforeTheServerHasIt() async {
        let server = Server(), model = await opened(server)
        var stalled = true
        server.beforeRefusing = {
            while stalled { try await Task.sleep(for: .milliseconds(5)) }
            throw URLError(.timedOut)
        }
        let tap = Task { await model.say(.work, [day(1, model)], row: "one") }
        await until("it was never sent") { server.sent.count == 1 }
        XCTAssertTrue(model.sending.isEmpty, "nothing spins")
        XCTAssertTrue(CareerModel.Answers([day(1, model)]).onPhone)
        stalled = false
        await tap.value
        XCTAssertFalse(day(1, model).stands)
        XCTAssertTrue(CareerModel.Answers([day(1, model)]).onPhone, "a failed call leaves the answer on the phone")
        XCTAssertTrue(server.refused.isEmpty)

        server.beforeRefusing = {}
        await model.load(.none)
        XCTAssertEqual(server.sent.count, 2)
        XCTAssertEqual(server.refused.keys.sorted(), ["before", "over"])
        XCTAssertFalse(CareerModel.Answers([day(1, model)]).onPhone)
    }

    /// Skipped on the Work days screen, then called right here.
    func testADaySkippedElsewhereCanBeCalledRight() async {
        let server = Server(), model = await opened(server)
        for id in ["before", "over"] { WorkDaySkips.shared.set(true, id: id, for: server.me, in: store) }
        await model.confirm([day(1, model)], row: "one")
        XCTAssertEqual(server.confirmed.keys.sorted(), ["before", "over"])
        XCTAssertTrue(day(1, model).confirmed)
        XCTAssertTrue(WorkDaySkips.shared.ids(for: server.me, in: store).isEmpty)
        XCTAssertTrue(model.sending.isEmpty)
    }

    /// Answers the server takes while the record is being read make that read older than the screen. The next one starts when
    /// the last answer is in, not after each of them.
    func testAReadStartsOverOnceAfterTheLastAnswer() async {
        let server = Server(), model = await opened(server)
        XCTAssertEqual(server.reads, 1)
        var reading = true, confirming = true
        server.beforeReading = { while reading { try? await Task.sleep(for: .milliseconds(5)) } }
        server.beforeConfirming = { while confirming { try await Task.sleep(for: .milliseconds(5)) } }
        let read = Task { await model.refresh() }
        await until("the read never began") { server.reads == 2 }
        await model.say(.work, [day(2, model)], row: "two")   // taken during the read
        let answer = Task { await model.confirm([day(1, model)], row: "one") }   // and one on its way
        await until("the answer was never given") { model.sending == ["one"] }
        reading = false
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(server.reads, 2, "it waits for the answer")
        confirming = false
        await answer.value
        await read.value
        XCTAssertEqual(server.reads, 3, "and is read once more")
        XCTAssertFalse(day(2, model).stands)
        XCTAssertTrue(model.settled)
    }

    /// After a restart the row no longer knows its tap. A day called right can still be taken back, without the day before it,
    /// or be called wrong.
    func testARightCanBeCorrectedAfterARestart() async {
        let server = Server()
        var model = await opened(server)
        await model.confirm([day(1, model)], row: "one")
        await model.confirm([day(2, model)], row: "two")
        model = await opened(server)
        XCTAssertNil(model.undo["two"])
        await model.takeBack([day(2, model)], row: "two")
        XCTAssertEqual(server.confirmed.keys.sorted(), ["before", "over"])
        XCTAssertEqual([1, 2].map { day($0, model).confirmed }, [true, false])
        await model.say(.date, [day(1, model)], row: "one")
        XCTAssertEqual(server.refused.keys.sorted(), ["before", "over"])
        await model.say(nil, [day(1, model)], row: "one")
        XCTAssertTrue(day(1, model).confirmed, "it was right before it was wrong")
    }

    /// A day whose car has no photo left shows the person's photos of those hours and says where they are. Its row has no
    /// number, because the number is not that car's.
    func testADaysPhotosAreShownWhereverTheyAreFiled() async throws {
        func photo(_ n: Int, on car: String?) throws -> VehicleGalleryImage {
            let on = car.map { #""\#($0)""# } ?? "null"
            return try JSONDecoder().decode(VehicleGalleryImage.self, from: Data(#"{"id":"00000000-0000-4000-9000-00000000000\#(n)","taken_at":"2020-05-01T12:00:00+00:00","vehicle_id":\#(on)}"#.utf8))
        }
        let library = [try photo(1, on: "a"), try photo(2, on: "a"), try photo(3, on: "b"), try photo(4, on: nil)]
        var calls = CareerCalls()
        calls.times = { cars, _, _ in library.filter { cars.contains($0.vehicle_id ?? "") }.map { .init(id: $0.id, taken_at: $0.taken_at ?? "", vehicle_id: $0.vehicle_id) } }
        calls.photos = { cars, _, _ in library.filter { photo in cars.map { $0.contains(photo.vehicle_id ?? "") } ?? true } }
        calls.cars = { $0.map { .init(id: $0, year: 1970, make: "Fixture", model: $0, primary_image_url: nil, deleted_at: nil, merged_into_vehicle_id: nil) } }
        let model = CareerModel(calls: calls, defaults: store, saved: SavedCareer(file: file))
        let noon = CareerDay.second("2020-05-01T12:00:00Z")!
        let on = ["a", "gone"].map { CareerOpenedDay.Shots(cars: [$0], from: noon - 60, to: noon + 60) }
        await model.count(on)
        XCTAssertEqual(on.map { model.photos[$0] }, [2, nil])
        let own = try await model.photos(of: on[0]), moved = try await model.photos(of: on[1])
        XCTAssertEqual(own.photos.count, 2, "the sheet shows as many as its row said")
        XCTAssertNil(own.filed)
        XCTAssertEqual(moved.photos.count, 4)
        let words = try XCTUnwrap(moved.filed)
        XCTAssertTrue(words.hasPrefix("Filed under ") && words.contains("Fixture a") && words.contains("Fixture b") && words.hasSuffix("some under no car"), words)
        XCTAssertEqual(on.map { model.photos[$0] }, [2, nil])
    }

    /// Nothing says "no photo days" before every part of a read has come back.
    func testAnEmptyScreenSaysNothingAboutWhatCouldNotBeRead() async {
        let server = Server()
        server.days = []
        server.missed = [.work]
        let model = CareerModel(calls: server.calls, defaults: store, saved: SavedCareer(file: file), pause: .milliseconds(20))
        XCTAssertEqual(model.blank(.none), .reading)
        await model.load(.none)
        XCTAssertTrue(model.years.isEmpty)
        XCTAssertEqual([model.blank(.none), model.blank(.full)], [.unread, .unread])
        server.missed = []
        await model.load(.none, force: true)
        XCTAssertEqual([model.blank(.none), model.blank(.full)], [.choose, .empty])
    }

    /// A token being renewed doesn't notice that its call was cancelled, so the wait must not depend on that.
    func testACallWithoutAnAnswerEndsInTime() async {
        let start = Date()
        do {
            _ = try await CareerReader.soon(.milliseconds(50)) { await Task.detached { try? await Task.sleep(for: .seconds(20)) }.value }
            XCTFail("it never ended")
        } catch { XCTAssertEqual((error as? URLError)?.code, .timedOut) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 15)
        let answer = try? await CareerReader.soon { 7 }
        XCTAssertEqual(answer, 7)
    }
}
