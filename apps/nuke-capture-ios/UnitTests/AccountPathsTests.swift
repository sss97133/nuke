import XCTest
@testable import NukeCapture

/// The ways into an account, on what the contracts printed (AccountPathFixtures).
final class AccountPathsTests: XCTestCase {
    private func paths(_ json: String) throws -> AccountPaths { try JobReaders.decode(AccountPaths.self, from: Data(json.utf8)) }
    private func says(_ paths: AccountPaths) -> [String] { paths.ways.map { "\($0.title): \($0.status)" } }

    func testANewAccountIsAskedForItsCar() throws {
        let read = try paths(AccountPathFixtures.new)
        XCTAssertEqual(read.asked?.kind, .car)
        XCTAssertEqual(read.asked?.asks, "Which car is yours?")
        XCTAssertEqual(says(read), ["Cars: None yet", "Auction name: None yet", "Photos: None yet", "Assistant: None yet"])
        XCTAssertTrue(read.cars.isEmpty)
    }

    func testAFullAccountIsAskedNothing() throws {
        let read = try paths(AccountPathFixtures.full)
        XCTAssertNil(read.asked)
        XCTAssertEqual(says(read), ["Cars: 1 car", "Auction name: Waiting", "Photos: 2 photos", "Assistant: Claude", "Shop: Waiting"])
        XCTAssertEqual(read.cars.map(\.name), ["1972 BMW 2002"])
        XCTAssertEqual(read.cars.first?.detail, "Private page")
        XCTAssertEqual(read.way("auction_name")?.amount, "3 lots")
        XCTAssertEqual(read.way("shop")?.held.map(\.word), ["Waiting", "Left"])
        XCTAssertEqual(read.way("shop")?.takesAnswers, false)
        XCTAssertEqual(read.way("car")?.takesAnswers, true)
    }

    func testAnAccessThatRanOutIsAskedAbout() throws {
        let read = try paths(AccountPathFixtures.ended)
        let way = try XCTUnwrap(read.asked)
        XCTAssertEqual(way.kind, .assistant)
        XCTAssertEqual(way.asks, "Your assistant's access ran out. Connect it again?")
        XCTAssertEqual(way.status, "Ran out")
        XCTAssertEqual(way.held.map(\.word), ["Ran out"])
    }

    func testARefusedNameIsAQuestionAgain() throws {
        let read = try paths(AccountPathFixtures.refused)
        XCTAssertEqual(read.asked?.kind, .auctionName)
        XCTAssertEqual(read.asked?.status, "None yet")
        XCTAssertEqual(read.asked?.held.map(\.word), ["Not accepted"])
    }

    /// The server can open a way this version has no control for, and leave out anything but the path and the state.
    func testAWayThisVersionDoesNotKnowIsListedAndNotAsked() throws {
        let read = try paths(#"{"next":"mail","paths":[{"path":"mail","state":"off","name":"Mail","open":true},{"path":"car","state":"later"},{"state":"on"}]}"#)
        XCTAssertNil(read.asked)
        XCTAssertEqual(says(read), ["Mail: None yet", "car: None yet"])
        XCTAssertEqual(read.way("mail")?.takesAnswers, false)
    }

    func testANameSaysWhatStandsUnderIt() throws {
        let found = try JobReaders.decode(AuctionNames.self, from: Data(AccountPathFixtures.names.utf8)).found
        XCTAssertEqual(found.map(\.record), ["Bring a Trailer · 2 listed · 1 won · 4 bids and comments", "Cars & Bids",
                                            "Bring a Trailer · \(5000.formatted())+ bids and comments"])
        XCTAssertEqual(found.map(\.word), [nil, nil, nil])
        func word(_ more: String) throws -> String? {
            try JobReaders.decode(AuctionName.self, from: Data(#"{"id":"a","house":"h","handle":"n",\#(more)}"#.utf8)).word
        }
        XCTAssertEqual(try word(#""yours":"claimed","taken":false"#), "Waiting")
        XCTAssertEqual(try word(#""yours":"proven","taken":false"#), "Yours")
        XCTAssertEqual(try word(#""yours":"refused","taken":false"#), "Not accepted")
        XCTAssertEqual(try word(#""yours":null,"taken":true"#), "Taken")
    }

    func testOnlyTheAssistantThatRanOutIsOffered() throws {
        let agents = try JobReaders.decode(MyAgents.self, from: Data(#"""
            {"agents":[{"agent":"claude","name":"Claude","connected":false,"connect":{"url":"https://example.com/a"}},
                       {"agent":"chatgpt","name":"ChatGPT","connected":false,"connect":{"url":"https://example.com/b"}},
                       {"agent":"grok","name":"Grok","connected":true,"connect":{"url":"https://example.com/c"}}]}
            """#.utf8))
        XCTAssertEqual(try paths(AccountPathFixtures.ended).asked?.offered(agents).map(\.agent), ["claude"])
        XCTAssertEqual(try paths(AccountPathFixtures.new).way("assistant")?.offered(agents).map(\.agent), ["claude", "chatgpt"])
        XCTAssertEqual(try paths(AccountPathFixtures.new).way("assistant")?.offered(nil).count, 0)
    }

    /// "Skip" is answered while an older read is still on its way: the older list must not bring the question back.
    @MainActor func testAnOlderReadDoesNotUndoASkip() async throws {
        let setup = AccountSetup(currentUser: { "a" })
        let old = try paths(AccountPathFixtures.new), now = try paths(AccountPathFixtures.full)
        let (gate, open) = AsyncStream<Void>.makeStream()
        let slow = Task { await setup.take { for await _ in gate { break }; return .loaded(old) } }
        while !setup.isWaiting { await Task.yield() }
        await setup.take { .loaded(now) }
        open.yield()
        await slow.value
        XCTAssertNil(setup.paths(for: "a")?.next)
    }

    /// One copy for two screens: it never outlives the account it was read for, and a failed read keeps what is there.
    @MainActor func testTheListBelongsToOneAccount() async throws {
        var me: String? = "A"
        let setup = AccountSetup(currentUser: { me })
        let read = try paths(AccountPathFixtures.new)
        await setup.take { .loaded(read) }
        XCTAssertEqual(setup.paths(for: "a")?.next, "car")
        XCTAssertNil(setup.paths(for: "b"))

        let down = JobRefusal(reader: "my_account_paths", kind: .failed, title: "Couldn't load", detail: "Try again.")
        await setup.take { .refused(down) }
        XCTAssertEqual(setup.refusal, down)
        XCTAssertNotNil(setup.paths(for: "a"), "a failed read keeps the list")

        // The answer to a question asked by the account that has since signed out.
        await setup.take { me = "B"; return .loaded(read) }
        XCTAssertNil(setup.paths(for: "b"))
        await setup.take { .refused(down) }
        XCTAssertNil(setup.paths(for: "a"), "another account's list is gone with it")

        await setup.take { .loaded(read) }
        XCTAssertNotNil(setup.paths(for: "b"))
        await setup.take { .refused(JobRefusal(reader: "my_account_paths", kind: .readerPending, title: "", detail: "")) }
        XCTAssertNil(setup.paths(for: "b"), "a server without the reader draws nothing")
        XCTAssertNil(setup.refusal)
    }
}
