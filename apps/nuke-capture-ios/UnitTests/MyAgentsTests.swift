// MyAgentsTests.swift — the profile's Agents section: both contract samples decode whole, an answer full of nulls
// decodes and prints no zero, and the words, day squares and photo tiles follow the rows.

import XCTest
import Supabase
@testable import NukeCapture

final class MyAgentsTests: XCTestCase {
    private func sample() throws -> MyAgents { try JobReaders.decode(MyAgents.self, from: Data(AgentFixtures.usageSample.utf8)) }
    private func outputs() throws -> AgentOutputs { try JobReaders.decode(AgentOutputs.self, from: Data(AgentFixtures.outputsSample.utf8)) }

    /// One agent around the parts a test cares about.
    private func agent(_ key: String = "claude", usage: String = "null", outputs: String = "null", connected: Bool = false,
                       connections: String = "[]", active: String = "null") throws -> MyAgent {
        try JobReaders.decode(MyAgent.self, from: Data("""
            {"agent":"\(key)","name":"Agent","connected":\(connected),"usage":\(usage),"outputs":\(outputs),"connections":\(connections),
             "last_active_at":\(active)}
            """.utf8))
    }

    // MARK: The contract's samples

    func testUsageSampleDecodesWhole() throws {
        let read = try sample()
        XCTAssertEqual(read.agents.map(\.agent), ["claude", "other", "chatgpt", "api", "cursor", "grok"], "the server's order, nobody dropped")
        XCTAssertEqual(read.days, 30)
        XCTAssertEqual(read.window?.count, 30)
        XCTAssertEqual(read.serverURL, "https://nuke.ag/mcp")

        let claude = try XCTUnwrap(read.agent("claude")), usage = try XCTUnwrap(claude.usage)
        XCTAssertEqual([usage.reads, usage.reads_asked, usage.attempts, usage.priced, usage.plan_limit_days], [5, 11, 9, 1, 2])
        XCTAssertEqual(usage.by_day?.map(\.reads), [1, 4])
        XCTAssertEqual(usage.by_payer?.map(\.paid_by), ["own_plan", nil])
        XCTAssertEqual(usage.by_action?.map { "\(AgentWords.action($0.action)): \(AgentWords.asked($0))" },
                       ["First reads: 3 · 2 failed", "Deep reads: 2 · 2 failed", "Submit observation: 2 calls · 1 failed", "Query library: 1 call"])
        XCTAssertEqual(claude.connections?.count, 2, "each sign-in of the same agent")
        XCTAssertEqual(claude.connections?.first?.returns_to, "claude.ai")
        XCTAssertNotNil(claude.connect?.oneTap)
        XCTAssertNil(try XCTUnwrap(read.agent("chatgpt")?.connect).oneTap, "its page takes no address in the link")
    }

    func testRowsAreConnectedOrWorkedAndTheRestShareOneRow() throws {
        let read = try sample()
        XCTAssertEqual(read.rows.map(\.agent), ["claude", "other", "chatgpt", "api"])
        XCTAssertEqual(read.connectable.map(\.agent), ["cursor", "grok"], "Cursor's ended sign-in did nothing, so it is offered again")
    }

    func testSampleRowsInWords() throws {
        let read = try sample()
        func lines(_ key: String) throws -> [String?] {
            let words = AgentWords.lines(try XCTUnwrap(read.agent(key)), days: 30)
            return [words.what, words.under]
        }
        XCTAssertEqual(try lines("claude"), ["5 photos read · 3 facts on 1 car", nil], "its squares are drawn")
        XCTAssertEqual(try lines("other"), ["MCP CLI Proxy · localhost", "No photo reads recorded in 30 days"], "an unknown client is told apart by where it signs in")
        XCTAssertEqual(try lines("chatgpt"), ["1 fact on 1 car", "No photo reads recorded in 30 days"])
        XCTAssertEqual(try lines("api"), ["18 of 20 photo reads finished in 30 days", nil], "photos sent through the API aren't in Nuke, so its use is what it did")
        XCTAssertTrue(AgentWords.hitLimit(try XCTUnwrap(read.agent("claude")), on: read.to))
        XCTAssertEqual(AgentsSection.coverage(read), "2 of 5 agents connected", "the person's own code is not an agent to connect")
        XCTAssertEqual(AgentsSection.footer(read),
                       "Counts are all time; squares are photo reads a day for 30 days. Orange means its plan ran out.")
    }

    func testOutputsSampleFoldsTwoReadsOfOnePhotoIntoOneTile() throws {
        let read = try outputs()
        XCTAssertEqual(read.next_before, 4)
        XCTAssertEqual(read.cars?.items.map(\.facts), [3])
        XCTAssertEqual(read.photos.items.map(\.id), [24, 13, 5, 4])
        let tiles = AgentPhoto.fold(read.photos.items)
        XCTAssertEqual(tiles.map { $0.readings.map(\.id) }, [[24], [13, 4], [5]])
        XCTAssertEqual(tiles[1].readings.filter(\.hasWords).map(\.id), [4], "the deep read said nothing here; the first read did")
        let deep = try XCTUnwrap(tiles[2].readings.first)
        XCTAssertEqual(deep.values.map { "\($0.label): \($0.value)" }, ["Scene: Undercarriage", "Rust: Surface rust"])
        XCTAssertEqual(tiles[1].car, "1966 Ford F-100", "the car is named where the photo opens it")
    }

    func testALaterPageAddsToATileAlreadyShown() throws {
        let all = try outputs().photos.items
        let tiles = AgentPhoto.fold([all[3]], into: AgentPhoto.fold(Array(all.prefix(3))))
        XCTAssertEqual(tiles.map { $0.readings.map(\.id) }, [[24], [13, 4], [5]])
        XCTAssertEqual(AgentPhoto.fold(all, into: tiles).map { $0.readings.count }, [1, 2, 1], "a page read twice adds nothing")
    }

    // MARK: Nulls

    func testNullHeavyAnswerDecodesAndPrintsNoZero() throws {
        let read = try JobReaders.decode(MyAgents.self, from: Data("""
            {"from":null,"to":null,"days":null,"server_url":null,"as_of":null,"agents":[
              {"agent":"claude","name":"Claude","connected":null,"usage":null,"outputs":null,"connect":null,"connections":null,
               "last_active_at":null,"plan_usage_url":null},
              {"agent":"api","name":"Your code","connected":true,"connections":[{"id":"x","client":null,"returns_to":null,"connected_at":null,
               "last_seen_at":null,"expires_at":null}],"outputs":{"photos_read":null,"facts":null,"cars":null},
               "usage":{"reads":null,"reads_asked":null,"calls":null,"attempts":null,"priced":null,"by_day":null,"by_payer":null,
                        "input_tokens":null,"output_tokens":null,"list_cost_usd":null,"plan_limit_days":null,"plan_limit_last_at":null}},
              {"name":"no key, so it can't be shown"}]}
            """.utf8))
        XCTAssertEqual(read.agents.map(\.agent), ["claude", "api"], "one unreadable agent doesn't cost the others")
        XCTAssertEqual(read.rows.map(\.agent), ["claude", "api"], "what can't be connected is in the answer only because it was used")
        XCTAssertTrue(read.connectable.isEmpty, "nothing to open, so nothing is offered")
        XCTAssertNil(read.window)

        let code = try XCTUnwrap(read.agent("api")), usage = try XCTUnwrap(code.usage)
        XCTAssertEqual(read.rows.map { AgentWords.lines($0, days: 30).what }, ["Nothing recorded yet", "Nothing recorded yet"])
        XCTAssertTrue(read.rows.allSatisfy { AgentWords.lines($0, days: 30).under == nil }, "said once")
        XCTAssertEqual(AgentWords.client(try XCTUnwrap(code.connections?.first), of: code), "Your code")
        XCTAssertEqual(AgentWords.noReads(code, days: 30), "No photo reads recorded in 30 days")
        XCTAssertTrue(AgentWords.payers(usage).isEmpty)
        XCTAssertFalse(AgentWords.hitLimit(code, on: nil))
        XCTAssertNil(AgentWords.tokens(usage))
        XCTAssertNil(AgentWords.priced(usage))
        XCTAssertNil(AgentWords.unbilled(usage))
        XCTAssertNil(usage.by_action, "a reader older than the field still answers")
        XCTAssertEqual(AgentsSection.footer(read), "A connected agent files what it finds about your cars, on your own plan.",
                       "no count on screen, so none is explained")

        let photos = try JobReaders.decode(AgentOutputs.self, from: Data("""
            {"agent":"claude","photos":[{"id":1,"at":null,"model":null,"stage":null,"said":null,"answers":null,"vehicle":null,"vehicle_id":null,
              "image_id":"20000000-0000-4000-8000-000000001012"}],"cars":null,"next_before":null}
            """.utf8))
        XCTAssertEqual(photos.photos.items.count, 1)
        XCTAssertFalse(try XCTUnwrap(photos.photos.items.first).hasWords)
        let tile = try XCTUnwrap(AgentPhoto.fold(photos.photos.items).first)
        XCTAssertNil(tile.car)
        XCTAssertEqual(tile.name(), "Photo, not on a car yet")
        XCTAssertNil(photos.cars)
    }

    func testAnEmptyWindowIsSaidWithItsOwnDays() throws {
        XCTAssertEqual(AgentWords.noReads(try agent(), days: 30), "No photo reads recorded in 30 days")
        XCTAssertEqual(AgentWords.noReads(try agent(outputs: #"{"photos_read":12,"facts":0,"cars":0}"#), days: 7), "No photo reads recorded in 7 days")

        func what(_ active: String) throws -> String {
            AgentWords.lines(try agent(outputs: #"{"photos_read":0,"facts":0,"cars":0,"newest_at":null}"#, connected: true, active: active), days: 30).what
        }
        XCTAssertEqual(try what("null"), "Nothing recorded yet")
        XCTAssertEqual(try what(#""2027-01-14T00:00:00Z""#), "No photo reads recorded in 30 days", "its sign-in was used, so not \"nothing yet\"")
        let calls = AgentWords.lines(try agent(usage: #"{"reads":0,"reads_asked":0,"calls":12}"#), days: 30)
        XCTAssertEqual([calls.what, calls.under], ["12 calls in 30 days", nil], "the same count is not repeated where squares would be")
        XCTAssertEqual(AgentWords.noReads(try agent(usage: #"{"reads":0,"reads_asked":0,"calls":1204}"#), days: 30), "1,204 calls in 30 days")
        XCTAssertNil(AgentWords.noReads(try agent(usage: #"{"reads":0,"reads_asked":6}"#), days: 30), "asked and stopped: the squares show it")
    }

    // MARK: Words

    func testPayersInPlainWords() throws {
        XCTAssertEqual(["own_plan", "nuke_plan", "on_demand", "api", "nuke"].map(AgentWords.payer),
                       ["On your plan", "In your Nuke plan", "On demand", "API", "Paid by Nuke"])
        XCTAssertEqual(AgentWords.payer("team_plan"), "Team plan", "a payer newer than this build is still named")
    }

    func testUseWithNoKnownPayerNamesNone() throws {
        func rows(_ payers: String) throws -> [String] {
            AgentWords.payers(try XCTUnwrap(agent(usage: #"{"reads":9,"by_payer":\#(payers)}"#).usage)).map { "\($0.label): \($0.value)" }
        }
        XCTAssertEqual(AgentWords.payers(try XCTUnwrap(sample().agent("claude")?.usage)).map { "\($0.label): \($0.value)" },
                       ["On your plan: 4 reads · 3 calls", "The rest: 1 read"])
        XCTAssertEqual(try rows(#"[{"paid_by":null,"reads":9,"calls":2},{"paid_by":"api","reads":1,"calls":0}]"#),
                       ["API: 1 read", "The rest: 9 reads · 2 calls"], "last, however much of it there is")
        XCTAssertEqual(try rows(#"[{"paid_by":null,"reads":0,"calls":5}]"#), ["Calls: 5"])
        XCTAssertEqual(try rows(#"[{"paid_by":null,"reads":9,"calls":0}]"#), [], "the line under the squares already counts them")
    }

    func testPriceSaysWhatItCoversAndWhatWasBilled() throws {
        let usage = try XCTUnwrap(sample().agent("claude")?.usage)
        XCTAssertEqual(AgentWords.price(usage.list_cost_usd), "$0.11", "cents survive")
        XCTAssertEqual(AgentWords.tokens(usage), "2,108 in · 114 out")
        XCTAssertEqual(AgentWords.priced(usage), "1 of 9 attempts priced")
        XCTAssertEqual(AgentWords.unbilled(usage), "Nothing was billed for reads on your plan.")
        XCTAssertEqual(AgentWords.paid(try XCTUnwrap(usage.by_payer?.first), among: 2), "4 reads · 3 calls", "no price beside a plan that wasn't billed")
        XCTAssertEqual(AgentWords.price(0.004), "under $0.01")
        XCTAssertNil(AgentWords.price(0))
        XCTAssertEqual([0.125, 0.375, 2.125, 1204.5].map(AgentWords.price), ["$0.13", "$0.38", "$2.13", "$1,204.50"], "half a cent rounds up, as on the web")

        func paidBy(_ payer: String) throws -> MyAgent.Usage {
            try XCTUnwrap(agent(usage: #"{"attempts":3,"priced":3,"list_cost_usd":1.5,"by_payer":[{"paid_by":"\#(payer)","reads":3,"list_cost_usd":1.5}]}"#).usage)
        }
        XCTAssertEqual(AgentWords.unbilled(try paidBy("own_plan")), "Nothing was billed.")
        XCTAssertNil(AgentWords.unbilled(try paidBy("api")), "an API call is billed, so nothing is claimed")
        let api = try XCTUnwrap(try paidBy("api").by_payer?.first)
        XCTAssertEqual(AgentWords.paid(api, among: 2), "3 reads · $1.50 list")
        XCTAssertEqual(AgentWords.paid(api, among: 1), "3 reads", "one payer's price is the total, said once")
    }

    func testAnActionThatFinishedNothingPrintsNoZero() throws {
        func words(_ json: String) throws -> String {
            let a = try JobReaders.decode(MyAgent.Usage.Action.self, from: Data(json.utf8))
            return "\(AgentWords.action(a.action)): \(AgentWords.asked(a))"
        }
        XCTAssertEqual(try words(#"{"action":"deep_reading","reads":0,"calls":0,"failed":0}"#), "Deep reads: None finished", "every one met the plan's limit")
        XCTAssertEqual(try words(#"{"action":"classifier","reads":0,"failed":1204}"#), "First reads: 1,204 failed")
        XCTAssertEqual(try words(#"{"action":"receipt_ocr","reads":2}"#), "Receipt reads: 2")
        XCTAssertEqual(try words(#"{"action":null,"calls":1}"#), "Action not recorded: 1 call")
        XCTAssertEqual(try words(#"{"action":"vision batch","reads":18,"failed":2}"#), "Vision batch: 18 · 2 failed", "an action it doesn't know keeps its own name")
        XCTAssertEqual(try words(#"{"action":"vehicles create","calls":4}"#), "Vehicles create: 4 calls")
        XCTAssertEqual(try words(#"{"action":"submit_attribute_values","calls":1}"#), "Submit attribute values: 1 call")
    }

    /// The live readers' own refusals (2026-12-15): signed out 42501, a bad token PGRST301, an expired one PGRST303.
    func testARefusalMeansTheSessionEndedAndAMissingReaderIsPending() {
        func kind(_ code: String, _ message: String) -> JobRefusal.Kind {
            MyAgentReaders.refused(JobReaders.refusal("my_agent_usage", PostgrestError(code: code, message: message), signedIn: true)).kind
        }
        XCTAssertEqual(kind("42501", "permission denied for function my_agent_usage"), .signInRefused, "never \"not available to your account\"")
        XCTAssertEqual(kind("42501", "Sign in to see your agents"), .signInRefused)
        XCTAssertEqual(kind("PGRST301", "No suitable key"), .signInRefused)
        XCTAssertEqual(kind("PGRST303", "JWT expired"), .signInRefused)
        XCTAssertEqual(kind("PGRST202", "Could not find the function"), .readerPending)
        XCTAssertEqual(kind("57014", "canceling statement due to statement timeout"), .failed)
    }

    func testTheLastLimitReadsAsWords() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), iso = ISO8601DateFormatter()
        XCTAssertEqual(AgentWords.last(iso.string(from: now.addingTimeInterval(-300)), now: now), "last 5m ago")
        XCTAssertEqual(AgentWords.last(iso.string(from: now), now: now), "just now")
        XCTAssertNil(AgentWords.last(nil, now: now))
    }

    func testPlanLimitTodayIsOnlyToday() throws {
        let read = try sample(), claude = try XCTUnwrap(read.agent("claude"))
        XCTAssertTrue(AgentWords.hitLimit(claude, on: "2026-12-15"))
        XCTAssertTrue(AgentWords.hitLimit(claude, on: "2026-12-12"))
        XCTAssertFalse(AgentWords.hitLimit(claude, on: "2026-12-14"))
        XCTAssertFalse(AgentWords.hitLimit(try XCTUnwrap(read.agent("chatgpt")), on: read.to))
    }

    func testATappedDayReadsItsOwnNumbers() throws {
        let read = try sample(), usage = try XCTUnwrap(read.agent("claude")?.usage), window = try XCTUnwrap(read.window)
        XCTAssertEqual(AgentWords.day(window.end, of: usage), "Dec 15: 4 of 9 photo reads finished, plan limit hit")
        XCTAssertEqual(AgentWords.day(window.end - 1, of: usage), "Dec 14: no photo reads")
        let stopped = try XCTUnwrap(agent(usage: #"{"by_day":[{"day":"2026-12-13","reads":0,"reads_asked":0,"calls":1,"plan_limit":true}]}"#).usage)
        XCTAssertEqual(AgentWords.day(window.end - 2, of: stopped), "Dec 13: no photo reads, plan limit hit")
        XCTAssertEqual(AgentWords.reads(1284, of: 1284), "1,284 photo reads")
        XCTAssertEqual(AgentWords.reads(1, of: nil), "1 photo read")
    }

    func testTheFooterExplainsOnlyWhatARowDraws() throws {
        func footer(_ usage: String) throws -> String {
            AgentsSection.footer(try JobReaders.decode(MyAgents.self, from: Data("""
                {"from":"2026-11-16","to":"2026-12-15","days":30,"agents":[{"agent":"claude","name":"Claude","connected":true,"usage":\(usage)},
                  {"agent":"grok","name":"Grok","usage":{"reads":1,"reads_asked":1}}]}
                """.utf8)))
        }
        XCTAssertEqual(try footer(#"{"reads":0,"reads_asked":0,"calls":3,"plan_limit_days":2}"#), "Squares are photo reads a day for 30 days.",
                       "the agent that hit its limit draws no square, so no orange is on screen")
        XCTAssertEqual(try footer(#"{"reads":1,"reads_asked":4,"plan_limit_days":2}"#),
                       "Squares are photo reads a day for 30 days. Orange means its plan ran out.")
    }

    // MARK: Squares

    func testThirtyDaysAreOneRowAndNinetyAreWeekColumns() throws {
        let month = try XCTUnwrap(AgentWindow(from: "2026-11-16", to: "2026-12-15"))
        XCTAssertEqual([month.rows, month.first, month.square("2026-11-16"), month.square("2026-12-15")], [1, 0, 0, 29])
        XCTAssertNil(month.square("2026-11-15"))
        let quarter = try XCTUnwrap(AgentWindow(from: "2026-09-17", to: "2026-12-15"))
        XCTAssertEqual([quarter.count, quarter.rows, quarter.first], [90, 7, 3], "2026-09-17 is a Thursday, so Monday to Wednesday stay blank")
        XCTAssertEqual(quarter.square("2026-09-21"), 7, "the next Monday opens the second column")
        XCTAssertNil(AgentWindow(from: "2026-12-15", to: "2026-11-16"))
    }

    func testATapFindsTheDayUnderIt() throws {
        let width: CGFloat = 29.84 * 10   // ten points a cell
        let month = try XCTUnwrap(AgentWindow(from: "2026-11-16", to: "2026-12-15"))
        XCTAssertEqual(month.day(at: CGPoint(x: 4, y: -5), width: width), month.start, "a strip is tapped anywhere near it")
        XCTAssertEqual(month.day(at: CGPoint(x: 295, y: 12), width: width), month.end)
        let quarter = try XCTUnwrap(AgentWindow(from: "2026-09-17", to: "2026-12-15"))
        XCTAssertNil(quarter.day(at: CGPoint(x: 4, y: 4), width: width), "the blank Monday before the window")
        XCTAssertEqual(quarter.day(at: CGPoint(x: 4, y: 34), width: width), quarter.start)
        XCTAssertEqual(quarter.day(at: CGPoint(x: 14, y: 4), width: width), quarter.start + 4)
        XCTAssertNil(quarter.day(at: CGPoint(x: 200, y: 4), width: width), "past the last week")
    }

    func testOneScaleForEveryAgent() throws {
        let read = try JobReaders.decode(MyAgents.self, from: Data("""
            {"from":"2026-12-09","to":"2026-12-15","days":7,"agents":[
              {"agent":"claude","name":"Claude","usage":{"by_day":[{"day":"2026-12-14","reads":100},{"day":"2026-12-15","reads":80}]}},
              {"agent":"grok","name":"Grok","usage":{"by_day":[{"day":"2026-12-14","reads":1},{"day":"2026-12-15","reads":2}]}}]}
            """.utf8))
        XCTAssertEqual(read.steps, [2, 80, 100])
        XCTAssertEqual([1, 2, 80, 100].map { DayHeat.heat($0, steps: read.steps) }, [3, 3, 4, 5], "a quiet agent stays pale beside a busy one")
    }

    // MARK: The photo-reading switch

    private func reading(_ on: Bool, source: String = #"{"agent":"claude","paid_by":"own_plan"}"#, reads: Int = 0, metered: Int = 0, tokens: Int = 0,
                         limit: Bool = false, changed: String = "null", waiting: Int = 0) throws -> PhotoReading {
        try JobReaders.decode(PhotoReading.self, from: Data("""
            {"available":true,"on":\(on),"changed_at":\(changed),"source":\(source),"waiting":\(waiting),
             "today":{"reads":\(reads),"metered":\(metered),"tokens":\(tokens),"plan_limit":\(limit)}}
            """.utf8))
    }

    func testTheSwitchSaysWhosePlanAndWhatItUsed() throws {
        func words(_ r: PhotoReading) -> String { AgentWords.reading(r, agent: "Claude") }
        XCTAssertEqual(words(try reading(true, reads: 43, metered: 43, tokens: 1_240_000)), "Uses your Claude plan · 43 reads, 1.24M tokens today")
        XCTAssertEqual(words(try reading(true, reads: 2, metered: 1, tokens: 1050)), "Uses your Claude plan · 2 reads, at least 1.05K tokens today")
        XCTAssertEqual(words(try reading(true, reads: 2)), "Uses your Claude plan · 2 reads today", "no token count is not zero tokens")
        XCTAssertEqual(words(try reading(true)), "Uses your Claude plan · nothing read today")
        XCTAssertEqual(words(try reading(true, source: "null")), "No photos read yet", "nobody's plan is named before it is used")
        XCTAssertEqual(words(try reading(true, source: #"{"agent":"claude","paid_by":"nuke"}"#, reads: 1)), "Paid by Nuke · 1 read today")
        XCTAssertEqual(words(try reading(true, reads: 1, limit: true)), "Your Claude plan hit its limit today · 1 read today")
        XCTAssertEqual(words(try reading(false, changed: #""2026-12-16T20:00:00.123456+00:00""#, waiting: 28)), "Off since Dec 16 · 28 photos waiting")
        XCTAssertEqual(words(try reading(false)), "Off")
    }
}
