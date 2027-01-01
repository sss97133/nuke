import XCTest
@testable import NukeCapture

final class CarChatTests: XCTestCase {
    private func message(_ seq: Int, _ who: String, _ kind: String, _ body: String = "", detail: String = "null", at: String = "2026-12-30T20:00:00Z", taken: Bool = true) throws -> ChatMessage {
        let words = String(data: try JSONEncoder().encode(body.isEmpty ? "\(kind) \(seq)" : body), encoding: .utf8)!
        return try JSONDecoder().decode(ChatMessage.self, from: Data(#"{"id":"m\#(seq)","seq":\#(seq),"who":"\#(who)","kind":"\#(kind)","body":\#(words),"detail":\#(detail),"said_at":"\#(at)","taken":\#(taken)}"#.utf8))
    }
    private func read(_ state: String, id: String = "c1", doing: String? = nil, textHere: Bool = true, answers: Bool? = true, messages: [ChatMessage] = []) throws -> ChatRead {
        let computer = answers.map { #"{"name":"Workshop Mac","seen_at":"2026-12-30T20:00:00Z","answers":\#($0),"plan_used":0.4}"# } ?? "null"
        let head = #"{"id":"\#(id)","title":"t","door":"nuke-app","state":"\#(state)","doing":\#(doing.map { "\"\($0)\"" } ?? "null"),"goes_on":false,"turns":1,"last_at":null,"text_here":\#(textHere),"continues":null,"computer":\#(computer),"messages":[]}"#
        let r = try JSONDecoder().decode(ChatRead.self, from: Data(head.utf8))
        return ChatRead(id: r.id, title: r.title, door: r.door, state: r.state, doing: r.doing, goes_on: r.goes_on, turns: r.turns, last_at: r.last_at, text_here: r.text_here, continues: nil, computer: r.computer, messages: messages)
    }
    private func shape(_ lines: [ChatLine]) -> [String] {
        lines.compactMap { line in
            switch line {
            case .day: return nil
            case .person(let m): return "person \(m.seq)"
            case .answer(let m): return "answer \(m.seq)"
            case .work(let w): return "work \(w.map(\.seq))"
            case .question(let m, let open): return "question \(m.seq) \(open ? "open" : "closed")"
            case .file(let m): return "file \(m.seq)"
            case .ask(let m): return "ask \(m.seq)"
            }
        }
    }

    // MARK: Order

    func testNotesAndStepsFoldAndTheLastWordsStandOpen() throws {
        let m = try [message(1, "person", "text"), message(2, "agent", "step"), message(3, "agent", "text"), message(4, "agent", "step"), message(5, "agent", "text"),
                     message(6, "person", "text"), message(7, "agent", "text"), message(8, "agent", "step")]
        XCTAssertEqual(shape(ChatLine.lines(m)), ["person 1", "work [2, 3, 4]", "answer 5", "person 6", "answer 7", "work [8]"])
    }

    /// While it works alone nobody speaks between its rounds: each round's marked answer stays open.
    func testTheAnswersOfRoundsOnItsOwnStayOpen() throws {
        let m = try [message(1, "person", "text"), message(2, "agent", "text"), message(3, "agent", "text", detail: #"{"final":true}"#), message(4, "agent", "step"),
                     message(5, "agent", "text"), message(6, "agent", "text", detail: #"{"final":true}"#), message(7, "agent", "text")]
        XCTAssertEqual(shape(ChatLine.lines(m)), ["person 1", "work [2]", "answer 3", "work [4, 5]", "answer 6", "answer 7"])
    }

    func testFilesAndQuestionsAreNeverFolded() throws {
        let m = try [message(1, "agent", "step"), message(2, "agent", "file"), message(3, "agent", "step"), message(4, "agent", "question"), message(5, "agent", "step")]
        XCTAssertEqual(shape(ChatLine.lines(m)), ["work [1]", "file 2", "work [3]", "question 4 open", "work [5]"])
    }

    func testAQuestionStaysOpenUntilItIsAnswered() throws {
        let q = try [message(1, "agent", "question"), message(2, "agent", "question")]
        XCTAssertEqual(shape(ChatLine.lines(q)), ["question 1 open", "question 2 open"])
        let one = try q + [message(3, "person", "text", detail: #"{"answers":"m2"}"#)]
        XCTAssertEqual(shape(ChatLine.lines(one)), ["question 1 open", "question 2 closed", "person 3"], "answering one leaves the other")
        let words = try q + [message(3, "person", "text")]
        XCTAssertEqual(shape(ChatLine.lines(words)), ["question 1 closed", "question 2 closed", "person 3"], "their own words answer too")
    }

    func testANewDayGetsItsLine() throws {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = .gmt
        let m = try [message(1, "agent", "step", at: "2026-12-29T23:59:00Z"), message(2, "agent", "step", at: "2026-12-30T00:01:00Z"), message(3, "agent", "step", at: "2026-12-30T09:00:00Z")]
        let lines = ChatLine.lines(m, calendar: utc)
        XCTAssertEqual(lines.filter { if case .day = $0 { return true } else { return false } }.count, 2)
        XCTAssertEqual(shape(lines), ["work [1]", "work [2, 3]"], "work of two days is two lines")
        XCTAssertEqual(Set(lines.map(\.id)).count, lines.count)
    }

    func testTheCountNamesNotesAndSteps() throws {
        XCTAssertEqual(ChatLine.count(try [message(1, "agent", "step")]), "1 step")
        XCTAssertEqual(ChatLine.count(try [message(1, "agent", "text"), message(2, "agent", "step"), message(3, "agent", "step")]), "1 note, 2 steps")
    }

    // MARK: What is going on

    func testTheFootSaysWhoWaitsForWhom() throws {
        XCTAssertEqual(ChatFoot.of(try read("working", doing: "Reading the wires"), unread: false, messages: 3), .working("Reading the wires"))
        XCTAssertEqual(ChatFoot.of(try read("new"), unread: true, messages: 1), .working("Starting"))
        let away = ChatFoot.away(name: "Workshop Mac", since: "2026-12-30T20:00:00Z")
        XCTAssertEqual(ChatFoot.of(try read("working", doing: "Reading", answers: false), unread: false, messages: 3), away, "a computer that is asleep is not working")
        XCTAssertEqual(ChatFoot.of(try read("resting", answers: false), unread: false, messages: 3), .rest, "nothing waits, so nothing is said")
        XCTAssertEqual(ChatFoot.of(try read("resting", doing: "Paused: 80% of your Claude plan is used"), unread: false, messages: 3), .paused("Paused: 80% of your Claude plan is used"))
        XCTAssertEqual(ChatFoot.of(try read("elsewhere", textHere: false), unread: false, messages: 0), .bringing(name: "Workshop Mac"))
        XCTAssertEqual(ChatFoot.of(try read("elsewhere", textHere: false, answers: false), unread: false, messages: 0), away)
        XCTAssertEqual(ChatFoot.of(try read("elsewhere"), unread: false, messages: 0), .gone)
        XCTAssertEqual(ChatFoot.of(try read("elsewhere"), unread: false, messages: 9), .rest)
    }

    // MARK: Following and sending

    /// What the wire was asked, and what it answers next.
    private actor Wire {
        var said: [(chat: String?, turn: String, words: String, answers: String?)] = []; var asked: [(chat: String, after: Int?)] = []
        var pages: [ChatRead]; var chats: [Result<String, Error>]
        init(pages: [ChatRead], chats: [Result<String, Error>] = []) { self.pages = pages; self.chats = chats }
        func read(_ chat: String, _ after: Int?) throws -> ChatRead {
            asked.append((chat, after)); guard let next = pages.first else { throw URLError(.timedOut) }
            if pages.count > 1 { pages.removeFirst() }
            return next
        }
        func say(_ chat: String?, _ turn: String, _ words: String, _ answers: String?) throws -> String { said.append((chat, turn, words, answers)); return try chats.removeFirst().get() }
        nonisolated var wire: ChatWire {
            ChatWire(list: { _, _ in throw URLError(.badURL) }, read: { chat, after, _ in try await self.read(chat, after) },
                     say: { _, chat, turn, words, answers in try await self.say(chat, turn, words, answers) }, keepWorking: { _, _ in }, file: { _ in Data() })
        }
    }

    @MainActor func testItAsksOnlyForWhatIsNewAndForWhatWasNotTakenYet() async throws {
        let first = try [message(1, "agent", "text"), message(2, "person", "text", taken: false), message(3, "agent", "text")]
        let wire = Wire(pages: [try read("working", messages: first), try read("working", messages: [message(2, "person", "text"), message(3, "agent", "text"), message(4, "agent", "step")]), try read("resting")])
        let model = ChatThreadModel(vehicleId: "v", chatId: "C1", wire: wire.wire)
        await model.read(); await model.read(); await model.read()
        let asked = await wire.asked.map(\.after)
        XCTAssertEqual(asked, [nil, 1, 4]); XCTAssertEqual(model.messages.map(\.seq), [1, 2, 3, 4]); XCTAssertTrue(model.messages[1].taken); XCTAssertEqual(model.chatId, "c1")
    }

    @MainActor func testTwoMessagesOfANewChatLandInOneChat() async throws {
        let wire = Wire(pages: [try read("new", id: "new1")], chats: [.success("NEW1"), .success("new1")])
        let model = ChatThreadModel(vehicleId: "v", chatId: nil, wire: wire.wire)
        async let a: Void = model.send("first"); async let b: Void = model.send(" second \n"); _ = await (a, b)
        let said = await wire.said
        XCTAssertEqual(said.map(\.chat), [nil, "new1"]); XCTAssertEqual(Set(said.map(\.words)), ["first", "second"]); XCTAssertEqual(model.chatId, "new1")
    }

    /// The same id goes out again, so the server takes the words once however often it is tried.
    @MainActor func testTryingAgainCannotSayItTwice() async throws {
        let wire = Wire(pages: [try read("new")], chats: [.failure(URLError(.notConnectedToInternet)), .success("c1")])
        let model = ChatThreadModel(vehicleId: "v", chatId: "c1", wire: wire.wire)
        await model.send("hello"); XCTAssertEqual(model.outgoing.first?.failed, "No connection")
        await model.sendAgain(model.outgoing[0].id)
        let said = await wire.said
        XCTAssertEqual(said.count, 2); XCTAssertEqual(said[0].turn, said[1].turn); XCTAssertNil(model.outgoing.first?.failed)
        XCTAssertEqual(said[0].turn, said[0].turn.lowercased())
    }

    /// Words sent stay on screen until the chat itself has them.
    @MainActor func testWordsStayUntilTheChatHasThem() async throws {
        let wire = Wire(pages: [try read("new")], chats: [.success("c1")])
        let model = ChatThreadModel(vehicleId: "v", chatId: "c1", wire: wire.wire)
        await model.send("hello"); XCTAssertEqual(model.outgoing.map(\.sent), [true])
        await model.send("   \n "); XCTAssertEqual(model.outgoing.count, 1, "nothing is not a message")
    }

    /// Writing into a chat from another door goes on in a new one, and the old text does not stay under it.
    @MainActor func testAChatFromElsewhereGoesOnInANewOne() async throws {
        let wire = Wire(pages: [try read("elsewhere", id: "old", messages: [message(1, "agent", "text")]), try read("new", id: "new2")], chats: [.success("new2")])
        let model = ChatThreadModel(vehicleId: "v", chatId: "old", wire: wire.wire)
        await model.read(); XCTAssertEqual(model.messages.count, 1)
        await model.send("go on"); XCTAssertEqual(model.chatId, "new2"); XCTAssertEqual(model.messages, []); XCTAssertEqual(model.lines, [])
    }

    // MARK: Photos of a question

    private func question(_ detail: String) throws -> ChatMessage { try message(1, "agent", "question", "Are these the truck's?", detail: detail) }

    func testAQuestionNamesItsPhotosAndItsCar() throws {
        let q = try question(#"{"choices":[],"why":"the same firewall","photos":[{"id":"A","taken_at":null},{"id":"B"}],"car":"C"}"#)
        XCTAssertEqual(q.detail?.photos?.map(\.id), ["A", "B"]); XCTAssertEqual(q.detail?.car, "C")
        let odd = try question(#"{"choices":["Yes"],"photos":["A"],"car":7}"#)
        XCTAssertNil(odd.detail?.photos); XCTAssertNil(odd.detail?.car); XCTAssertEqual(odd.detail?.choices, ["Yes"], "the question is worth showing without them")
    }

    func testWhatATapUnderPhotosSays() {
        XCTAssertEqual(ChatWords.placed(5, on: 5, of: 5), "All 5 are this car's, and on it now.")
        XCTAssertEqual(ChatWords.placed(4, on: 4, of: 5), "4 of the 5 are this car's, and on it now.")
        XCTAssertEqual(ChatWords.placed(1, on: 1, of: 5), "1 of the 5 is this car's, and on it now.")
        XCTAssertEqual(ChatWords.placed(1, on: 1, of: 1), "That is this car's, and on it now.")
        XCTAssertEqual(ChatWords.placed(4, on: 3, of: 5), "4 of the 5 are this car's. 3 are on it now, 1 could not be put there.")
        XCTAssertEqual(ChatWords.placed(2, on: 1, of: 2), "All 2 are this car's. 1 is on it now, 1 could not be put there.")
        XCTAssertEqual(ChatWords.placed(4, on: 0, of: 4), "All 4 are this car's, but could not be put on it.")
        XCTAssertEqual(ChatWords.placed(0, on: 0, of: 4), "None of the 4 are this car's."); XCTAssertEqual(ChatWords.placed(0, on: 0, of: 1), "That is not this car's.")
    }

    func testTheDaysPhotosWereTakenOn() {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = .gmt; utc.locale = Locale(identifier: "en_US")
        XCTAssertEqual(ChatWords.taken(["2026-10-15T23:59:00+00:00", nil, "2026-10-15T00:01:00+00:00"], calendar: utc), "Taken Oct 15, 2026")
        XCTAssertEqual(ChatWords.taken(["2026-11-02T09:00:00+00:00", "2026-10-14T09:00:00+00:00"], calendar: utc), "Taken Oct 14 to Nov 2, 2026")
        XCTAssertEqual(ChatWords.taken(["2025-12-31T09:00:00+00:00", "2026-01-01T09:00:00+00:00"], calendar: utc), "Taken Dec 31, 2025 to Jan 1, 2026")
        XCTAssertNil(ChatWords.taken([nil, "soon"], calendar: utc)); XCTAssertNil(ChatWords.taken([], calendar: utc))
    }

    /// The order of things a tap does, as the wire and the page see it.
    private actor Taps {
        var log: [String] = []; var refuses = false; var gives: Set<String> = []
        func note(_ line: String) { log.append(line) }
        func set(refuses: Bool = false, gives: Set<String> = []) { self.refuses = refuses; self.gives = gives; log = [] }
        func file(_ ids: [String], _ car: String) throws -> Set<String> { log.append("file \(ids.joined(separator: ",")) on \(car)"); if refuses { throw URLError(.notConnectedToInternet) }; return gives }
    }
    @MainActor private func tapping(_ taps: Taps) throws -> ChatThreadModel {
        let page = try read("waiting")
        return ChatThreadModel(vehicleId: "car", chatId: "c1", wire: ChatWire(list: { _, _ in throw URLError(.badURL) }, read: { _, _, _ in page },
            say: { _, chat, _, words, answers in await taps.note("say \(words) to \(answers ?? "-")"); return chat ?? "c1" }, keepWorking: { _, _ in }, file: { _ in Data() },
            photos: { ids in await taps.note("photos \(ids.joined(separator: ","))"); return [] }, filePhotos: { ids, car in try await taps.file(ids, car) }))
    }

    /// They are on the car before anything is said about them, and the car's page hears of it.
    @MainActor func testPickedPhotosGoOnTheCarBeforeTheAnswer() async throws {
        let taps = Taps(); let model = try tapping(taps); let q = try question("null"); await taps.set(gives: ["a", "b", "z"])
        let heard = expectation(forNotification: .photosPutOnCar, object: "car")
        try await model.answer(q, picked: ["a", "b"], of: 3); await fulfillment(of: [heard], timeout: 1)
        let log = await taps.log
        XCTAssertEqual(log, ["file a,b on car", "say 2 of the 3 are this car's, and on it now. to m1"], "a photo nobody picked is not counted")
    }

    /// Nothing is said that is not so: when they could not be put there, the question stays open.
    @MainActor func testWhatFailsToGoOnTheCarIsNotAnswered() async throws {
        let taps = Taps(); let model = try tapping(taps); let q = try question("null"); await taps.set(refuses: true)
        do { try await model.answer(q, picked: ["a"], of: 1); XCTFail("it has to say so") } catch {}
        var log = await taps.log; XCTAssertEqual(log, ["file a on car"]); XCTAssertEqual(model.outgoing, [])
        await taps.set(); let quiet = expectation(forNotification: .photosPutOnCar, object: "car"); quiet.isInverted = true
        try await model.answer(q, picked: [], of: 2); log = await taps.log
        XCTAssertEqual(log, ["say None of the 2 are this car's. to m1"], "with none picked nothing is put anywhere")
        try await model.answer(q, picked: ["a"], of: 1); log = await taps.log; XCTAssertEqual(log.last, "say That is this car's, but could not be put on it. to m1")
        await fulfillment(of: [quiet], timeout: 0.2)
    }

    @MainActor func testPhotosAreReadOnce() async throws {
        let taps = Taps(); let id = UUID(); let key = id.uuidString.lowercased()
        let row = VehicleGalleryImage(id: id, image_url: "https://x/a.jpg", thumbnail_url: nil, is_primary: nil, taken_at: nil, labels: nil, ai_processing_status: nil, image_category: nil, created_at: nil, vision_gate_agent_reasoning: nil)
        let page = try read("waiting")
        let model = ChatThreadModel(vehicleId: "car", chatId: "c1", wire: ChatWire(list: { _, _ in throw URLError(.badURL) }, read: { _, _, _ in page }, say: { _, _, _, _, _ in "c1" }, keepWorking: { _, _ in },
            file: { _ in Data() }, photos: { ids in await taps.note(ids.joined(separator: ",")); return ids.contains(key) ? [row] : [] }))
        await model.show([key, "gone"]); await model.show([key, "gone"]); await model.show([key]); await model.show([])
        let log = await taps.log; XCTAssertEqual(log, ["\(key),gone", "gone"]); XCTAssertEqual(Array(model.photos.keys), [key])
    }

    func testANewChatIsSentAsNull() throws {
        let sent = String(data: try JSONEncoder().encode(ChatWire.Say(p_vehicle_id: "v", p_chat: nil, p_turn: "t", p_words: "w", p_answers: nil)), encoding: .utf8)!
        XCTAssertTrue(sent.contains(#""p_chat":null"#), sent); XCTAssertTrue(sent.contains(#""p_answers":null"#), sent)
    }

    // MARK: Text

    func testMarkdownBlocks() {
        let blocks = ChatBlock.parse("## Head\nOne line\nand its second\n\n- a\n  more of a\n  - b\n2. c\n\n| x | y |\n|---|:-:|\n| 1 | `a|b` |\n| 2 |\n\n> said\n---\n```sql\nselect 1;\n\nselect 2;\n```\nend")
        XCTAssertEqual(blocks, [.heading("Head"), .paragraph("One line\nand its second"), .item(marker: "•", depth: 0, text: "a\nmore of a"), .item(marker: "•", depth: 1, text: "b"), .item(marker: "2.", depth: 0, text: "c"),
                                .table([["x", "y"], ["1", "`a|b`"], ["2", ""]]), .quote("said"), .rule, .code("select 1;\n\nselect 2;"), .paragraph("end")])
    }

    func testTextThatOnlyLooksLikeMarkdownStaysText() {
        XCTAssertEqual(ChatBlock.parse("| not a table"), [.paragraph("| not a table")])
        XCTAssertEqual(ChatBlock.parse("#5 is the pump"), [.paragraph("#5 is the pump")])
        XCTAssertEqual(ChatBlock.parse("-12 V"), [.paragraph("-12 V")])
        XCTAssertEqual(ChatBlock.parse("```\nnever closed"), [.code("never closed")])
        XCTAssertEqual(ChatBlock.parse(""), [])
    }

    func testOnlyWebLinksOpen() {
        let links = { (s: String) in ChatBlock.inline(s).runs.compactMap { $0.link?.absoluteString } }
        XCTAssertEqual(links("[sheet](https://example.com/a.pdf)"), ["https://example.com/a.pdf"]); XCTAssertEqual(links("[notes](/tmp/notes.md)"), [])
        XCTAssertEqual(String(ChatBlock.inline("**bold** and `code`").characters), "bold and code")
        XCTAssertEqual(CarChatRow.line("**Done.**\n\nTwo are left."), "Done. Two are left.")
    }

    // MARK: Words

    func testTitlesAndTimes() {
        XCTAssertEqual(ChatWords.title("  lets go\n through it ", door: "codex"), "lets go through it"); XCTAssertEqual(ChatWords.title(nil, door: "codex"), "Codex"); XCTAssertEqual(ChatWords.title(" ", door: "claude-code"), "Claude Code")
        var utc = Calendar(identifier: .gregorian); utc.timeZone = .gmt; let now = ProfileClock.date("2026-12-30T20:00:00Z")!
        XCTAssertNil(ChatWords.when(nil, now: now, calendar: utc)); XCTAssertEqual(ChatWords.when("2026-11-05T12:00:00Z", now: now, calendar: utc), ProfileClock.date("2026-11-05T12:00:00Z")!.formatted(.dateTime.month(.abbreviated).day()))
        XCTAssertTrue(ChatWords.when("2025-11-05T12:00:00Z", now: now, calendar: utc)!.contains("2025"))
    }

    func testTheReaderDecodesWithoutTheNewestWords() throws {
        let page = #"{"computer":null,"touched":36,"chats":[{"id":"a","agent":"claude","agent_name":"Claude","door":"codex","title":null,"state":"elsewhere","doing":null,"goes_on":false,"said":2,"turns":9,"basis":"wrote","other_cars":0,"started_at":null,"last_at":null}]}"#
        let held = try JSONDecoder().decode(CarChats.self, from: Data(page.utf8))
        XCTAssertNil(held.chats[0].last); XCTAssertTrue(held.shows); XCTAssertFalse(CarChats(computer: nil, touched: 3, chats: []).shows)
    }
}
