// FixtureBackend.swift — a deterministic in-process backend for UI tests. DEBUG-only; never compiled into Release.
//
// Launched with `-NukeFixtureBackend 1` (plus `-NukeFixturePersona visitor|client|provider` and the environment
// NUKE_FIXTURE_SCENARIO), SupabaseService builds its client against https://fixture.nuke.invalid with a URLSession
// whose only protocol is FixtureURLProtocol and an in-memory auth store, so no request can reach production.
// Readers answer from the reader-shaped fixtures the unit tests use; writers answer with receipt-shaped JSON and are
// recorded (RPC name + arguments) for the UI tests, which read them from the `fixture.writes` accessibility element.

#if DEBUG
import Foundation
import Supabase
import SwiftUI

enum FixtureBackend {
    enum Persona: String { case visitor, client, provider }

    static let isActive = UserDefaults.standard.string(forKey: "NukeFixtureBackend") == "1"
    static let persona = Persona(rawValue: UserDefaults.standard.string(forKey: "NukeFixturePersona") ?? "") ?? .visitor
    static let scenario = ProcessInfo.processInfo.environment["NUKE_FIXTURE_SCENARIO"] ?? ""
    static let baseURL = URL(string: "https://fixture.nuke.invalid")!

    static let clientId = "00000000-0000-4000-8000-0000000000d1"
    static let providerId = "00000000-0000-4000-8000-0000000000d2"
    static let navigationVehicleId = "00000000-0000-4000-8000-00000000c001"
    static let laborPhotoId = "00000000-0000-4000-8000-00000000e101"
    private static let laborJudgmentLock = NSLock()
    private static var laborJudgmentSuperseded = false
    static func supersedeLaborJudgment() {
        laborJudgmentLock.lock(); defer { laborJudgmentLock.unlock() }
        laborJudgmentSuperseded = true
    }
    private static var currentLaborJudgmentId: String {
        laborJudgmentLock.lock(); defer { laborJudgmentLock.unlock() }
        return laborJudgmentSuperseded ? "00000000-0000-4000-8000-00000000e103" : "00000000-0000-4000-8000-00000000e102"
    }
    static let analysisMode = ProcessInfo.processInfo.environment["NUKE_FIXTURE_ANALYSIS_MODE"] ?? ""
    private static let analysisReadLock = NSLock()
    private static var analysisReadAttempts = 0
    static let dayMode = ProcessInfo.processInfo.environment["NUKE_FIXTURE_DAY_MODE"] ?? ""
    static let journeyDay: String = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        // Match the calendar's local day; UTC tomorrow can still be an inactive
        // future square on a simulator west of UTC.
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar.current; f.timeZone = TimeZone.current
        return f.string(from: Date())
    }()
    private static let dayReadLock = NSLock()
    private static var dayReadAttempts = 0
    private static func dayPhotos() -> (Int, Data) {
        dayReadLock.lock()
        dayReadAttempts += 1
        let attempt = dayReadAttempts
        dayReadLock.unlock()
        // Exercise the screen's explicit Retry, independently of the SDK's
        // automatic 503 retry layers. This first read is a terminal response.
        if dayMode == "failure", attempt == 1 {
            return (400, Data(#"{"code":"fixture_read_error","message":"fixture day photo read failed","details":null,"hint":null}"#.utf8))
        }
        if dayMode == "empty" || dayMode == "events" { return ok("[]") }
        if dayMode == "changed", attempt > 1 { return ok("[]") }
        return ok("""
        [{"id":"00000000-0000-4000-8000-00000000e001","image_url":null,
          "taken_at":"\(journeyDay)T12:00:00Z","labels":[],"ai_processing_status":"pending"}]
        """)
    }
    private static let workPageLock = NSLock()
    private static var workPageAttempts = 0
    private static let browseReadLock = NSLock()
    private static var browseLiveAttempts = 0
    private static var episodeSheetRead: ContinuousClock.Instant?
    private static var browseAskAttempts = 0
    private static var browseCasesAttempts = 0
    private static var browsePageFailureAttempts = 0
    private static var discussionPageAttempts = 0
    private static var browseAnalogAttempts = 0
    private static var browseEpisodeAttempts = 0

    /// A terminal first-read failure followed by a normal response lets the UI test
    /// distinguish a partial feed from an empty one and exercise its retry action.
    private static func browseRead(_ name: String) -> (Int, Data) {
        browseReadLock.lock()
        if name == "market_pulse_live" { browseLiveAttempts += 1 } else { browseAskAttempts += 1 }
        let attempt = name == "market_pulse_live" ? browseLiveAttempts : browseAskAttempts
        browseReadLock.unlock()
        let failLive = ["browse-partial-live", "browse-both-fail"].contains(scenario) || scenario.hasPrefix("browse-partial-empty")
        let failAsk = ["browse-partial-ask", "browse-both-fail"].contains(scenario)
        if (attempt == 1 || scenario == "browse-partial-empty-persistent")
            && ((name == "market_pulse_live" && failLive) || (name == "classified_ask_board" && failAsk)) {
            if scenario == "browse-partial-ask" { return (-1, Data()) }
            return (400, Data(#"{"code":"fixture_read_error","message":"fixture browse read failed","details":null,"hint":null}"#.utf8))
        }
        if name == "market_pulse_live" {
            return ok("""
            {"auctions":[["\(navigationVehicleId)",1973,"Fixture","Coupe",5000,"2099-11-27T12:00:00Z",
              "2026-11-27T10:00:00Z",null,"https://fixture.nuke.invalid/cover.jpg",false,
              "https://bringatrailer.com/listing/fixture/","Fixture auction",null,null,null,null,null]]}
            """)
        }
        if scenario.hasPrefix("browse-partial-empty") { return ok(#"{"population":{},"asks":[]}"#) }
        return ok("""
        {"population":{},"asks":[{"event_id":"fixture-ask","source":"classified",
         "title":"Fixture classified","ask":10000,"image":"https://fixture.nuke.invalid/cover.jpg"}]}
        """)
    }

    static func browsePagingRead(_ name: String, _ args: [String: Any]) -> (Int, Data) {
        if name == "market_pulse_live" {
            if scenario.hasPrefix("browse-paging-live-failed") {
                return (400, Data(#"{"code":"fixture_read_error","message":"fixture auction read failed","details":null,"hint":null}"#.utf8))
            }
            guard scenario == "browse-paging-auction-failure" else { return ok(#"{"auctions":[]}"#) }
            let rows: String = (0..<41).map { index -> String in
                let id = String(format: "00000000-0000-4000-8000-%012d", index + 1)
                let image = index == 0 || index == 40 ? #""https://fixture.nuke.invalid/cover.jpg""# : "null"
                let end = index == 40 ? "2099-11-28T12:00:00Z" : "2099-11-27T12:00:00Z"
                return #"["\#(id)",1973,"Fixture","Coupe",5000,"\#(end)",null,null,\#(image),false,null,"Fixture auction \#(index)",null,null,null,null,null]"#
            }.joined(separator: ",")
            return ok("{\"auctions\":[\(rows)]}")
        }
        let offset = args["p_offset"] as? Int ?? 0
        if scenario.hasSuffix("-ceiling") && offset > 5000 {
            return (400, Data(#"{"message":"fixture offset exceeded reader limit"}"#.utf8))
        }
        if scenario == "browse-paging-auction-failure" && offset == 40 { return (-1, Data()) }
        if ["browse-paging-fail-more", "browse-paging-live-failed-more"].contains(scenario) && offset == 40 {
            browseReadLock.lock(); browsePageFailureAttempts += 1; let attempt = browsePageFailureAttempts; browseReadLock.unlock()
            if attempt == 1 {
                return (400, Data(#"{"code":"fixture_read_error","message":"fixture page read failed","details":null,"hint":null}"#.utf8))
            }
        }
        let finalOffset = (scenario.hasPrefix("browse-paging-deep") || scenario == "browse-paging-live-failed-deep") ? 240 : 80
        let count = scenario.hasSuffix("-ceiling")
            ? (scenario == "browse-paging-partial-ceiling" && offset == 5000 ? 10 : 40)
            : (offset < finalOffset ? 40 : (offset == finalOffset ? 1 : 0))
        let rows: String = (0..<count).map { index -> String in
            let number = offset + index
            let noFirstCard = ["browse-paging-empty", "browse-paging-deep", "browse-paging-fail-more", "browse-paging-auction-failure", "browse-paging-live-failed-deep", "browse-paging-live-failed-more"].contains(scenario)
            let visible = scenario.hasSuffix("-ceiling")
                ? (number == 0 && scenario != "browse-paging-live-failed-ceiling")
                : (number == finalOffset || (number == 0 && !noFirstCard))
            let image = visible ? #""https://fixture.nuke.invalid/cover.jpg""# : "null"
            return #"{"event_id":"fixture-page-\#(number)","source":"classified","title":"Fixture page \#(number)","ask":10000,"image":\#(image)}"#
        }.joined(separator: ",")
        return ok("{\"population\":{},\"asks\":[\(rows)]}")
    }

    private static func closingBrowseRead(_ name: String) -> (Int, Data) {
        guard name == "market_pulse_live" else { return ok(#"{"population":{},"asks":[]}"#) }
        let boardGap = scenario == "browse-episode-gap"
        let attempt = browseReadLock.withLock {
            // The gap is meant to interrupt a visible price sheet. Keep the auction
            // current through any number of refreshes while the visitor is browsing.
            if boardGap {
                guard let opened = episodeSheetRead, opened.duration(to: .now) >= .seconds(5) else { return 1 }
            }
            browseLiveAttempts += 1
            return browseLiveAttempts
        }
        let iso = ISO8601DateFormatter()
        if ["browse-clock-freshness", "browse-clock-boundary"].contains(scenario) {
            let end = iso.string(from: Date().addingTimeInterval(scenario == "browse-clock-boundary" ? 3612 : 2700))
            let updated = iso.string(from: Date().addingTimeInterval(-40))
            return ok("""
            {"auctions":[["00000000-0000-4000-8000-000000000002",1973,"Fixture","Coupe",5000,"\(end)","\(updated)",null,"https://fixture.nuke.invalid/cover.jpg",false,null,"Fixture freshness",null,null,null,null,null]]}
            """)
        }
        let closing = iso.string(from: Date().addingTimeInterval(attempt == 1 ? 10 : 120))
        let clockOnly = ["browse-clock-extended", "browse-clock-missing-then-extended", "browse-episode-gap", "browse-episode-retry-switch", "browse-episode-bid-change"].contains(scenario)
        let extended = iso.string(from: Date().addingTimeInterval(attempt == 1 && !boardGap ? (clockOnly ? 10 : 20) : 120))
        let open = iso.string(from: Date().addingTimeInterval(3600))
        func row(_ suffix: String, _ title: String, _ end: String) -> String {
            let link: String
            if ["browse-episode-gap", "browse-episode-bid-change"].contains(scenario) { link = #""https://bringatrailer.com/listing/fixture""# }
            else if scenario == "browse-episode-retry-switch" {
                link = attempt == 1 ? #""https://bringatrailer.com/listing/old-episode""# : #""https://bringatrailer.com/listing/new-episode""#
            } else { link = "null" }
            let bid = scenario == "browse-episode-bid-change" && attempt > 1 ? 5500 : 5000
            return #"["00000000-0000-4000-8000-0000000000\#(suffix)",1973,"Fixture","Coupe",\#(bid),"\#(end)",null,null,"https://fixture.nuke.invalid/cover.jpg",false,\#(link),"\#(title)",null,null,null,null,null]"#
        }
        if ["browse-clock-missing-then-extended", "browse-episode-gap"].contains(scenario), attempt == 2 {
            return ok(#"{"auctions":[]}"#)
        }
        if clockOnly {
            return ok("{\"auctions\":[\(row("02", "Fixture extended", extended))]}")
        }
        let rows = (attempt == 2 ? [] : [row("01", "Fixture closing", closing)])
            + [row("02", "Fixture extended", extended), row("03", "Fixture still open", open)]
        return ok("{\"auctions\":[\(rows.joined(separator: ","))]}")
    }
    private static let garageSourceLock = NSLock()
    private static var garageSourceAttempts = 0
    private static let fixtureFollowLock = NSLock()
    private static var fixtureFollowingByUser: [String: Bool] = [:]

    private static let favoritesLock = NSLock()
    private static let comparableVehicleId = "00000000-0000-4000-8000-00000000c002"
    private static let mapVehicleId = "00000000-0000-4000-8000-00000000e275"
    private static var favoritesByAccount: [String: Set<String>] = [:]
    private static var loseFirstReceipt = true

    private static func savedVehicleHeader(_ id: String) -> String {
        if id == mapVehicleId {
            return #"{"id":"\#(id)","year":1975,"make":"Chevrolet","model":"K10","city":"Alamosa","state":"CO","is_public":true}"#
        }
        let trim = id == comparableVehicleId ? #""Touring""# : "null"
        return #"{"id":"\#(id)","year":1973,"make":"Fixture","model":"Coupe","trim":\#(trim),"city":"Las Vegas","state":"NV","is_public":true}"#
    }

    private static func savedVehicles(_ request: URLRequest, url: URL) -> (Int, Data) {
        guard let account = userId else { return (403, Data()) }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func matches(_ name: String, _ value: String) -> Bool {
            query.contains { $0.name == name && $0.value == value }
        }
        favoritesLock.lock()
        defer { favoritesLock.unlock() }
        if request.httpMethod == "POST" {
            guard let data = FixtureURLProtocol.body(of: request),
                  let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  Set(row.keys) == Set(["user_id", "vehicle_id", "is_favorite"]),
                  row["user_id"] as? String == account,
                  let id = (row["vehicle_id"] as? String)?.lowercased(),
                  [navigationVehicleId, comparableVehicleId, mapVehicleId].contains(id),
                  let value = row["is_favorite"] as? Bool,
                  matches("on_conflict", "user_id,vehicle_id") else { return (400, Data()) }
            log.record(rpc: "favorite", args: row)
            if value { favoritesByAccount[account, default: []].insert(id) }
            else { favoritesByAccount[account]?.remove(id) }
            // The insert took effect but could not be confirmed. Replaying it must preserve one save.
            if value, loseFirstReceipt, id != mapVehicleId {
                loseFirstReceipt = false
                return ok("{}")
            }
            return (201, data)
        }
        if request.httpMethod == "GET", matches("select", "vehicle_id"), matches("user_id", "eq.\(account)"),
           matches("is_favorite", "eq.true"), let filter = query.first(where: { $0.name == "vehicle_id" })?.value?.lowercased(),
           filter.hasPrefix("in.("), filter.hasSuffix(")") {
            let requested = Set(filter.dropFirst(4).dropLast().split(separator: ",").map(String.init))
            let rows = (favoritesByAccount[account] ?? []).intersection(requested).sorted().map { ["vehicle_id": $0] }
            return (200, (try? JSONSerialization.data(withJSONObject: rows)) ?? Data())
        }
        guard request.httpMethod == "GET",
              matches("user_id", "eq.\(account)"), matches("is_favorite", "eq.true"),
              matches("vehicles.is_public", "eq.true"), matches("vehicles.deleted_at", "is.NULL"),
              matches("vehicles.merged_into_vehicle_id", "is.NULL"),
              query.contains(where: { $0.name == "select" && $0.value?.contains("vehicles!inner(") == true })
        else { return (400, Data()) }
        var ids = (favoritesByAccount[account] ?? []).sorted()
        if ProcessInfo.processInfo.environment["NUKE_FIXTURE_SAVED_PAGING"] == "1" {
            // The just-saved car sorts first, followed by 32 retained ties. Page two must continue past c11f.
            ids += (1...32).map { String(format: "00000000-0000-4000-8000-%012x", 0xc100 + $0) }
            if query.contains(where: { $0.name == "or" }) {
                let time = "2026-12-02T00:00:00.123456Z"
                let last = "00000000-0000-4000-8000-00000000c11f"
                guard matches("or", "(updated_at.lt.\(time),and(updated_at.eq.\(time),vehicle_id.gt.\(last)),updated_at.is.null)")
                else { return (400, Data()) }
                ids = ids.filter { $0 > last }
            }
        }
        let rows = ids.prefix(33).map { id in
            #"{"updated_at":"2026-12-02T00:00:00.123456+00:00","vehicles":\#(savedVehicleHeader(id))}"#
        }
        return ok("[" + rows.joined(separator: ",") + "]")
    }

    private static func fixtureFollow(toggle: Bool) -> Bool {
        fixtureFollowLock.lock(); defer { fixtureFollowLock.unlock() }
        let user = userId ?? "visitor"
        var following = fixtureFollowingByUser[user]
            ?? (user == clientId && ProcessInfo.processInfo.environment["NUKE_FIXTURE_FOLLOW_INITIAL"] == "following")
        if toggle { following.toggle() }
        fixtureFollowingByUser[user] = following
        return following
    }

    private static func garageCorrections(_ args: [String: Any]) -> (Int, Data) {
        // The detail read names its account explicitly. The list read still sees the original row so the
        // test can exercise withdrawal and a failed recheck after the user selects that exact statement.
        guard args["p_user_id"] != nil else { return ok(GarageCardFixtures.corrections) }
        garageSourceLock.lock()
        garageSourceAttempts += 1
        let attempt = garageSourceAttempts
        garageSourceLock.unlock()
        switch ProcessInfo.processInfo.environment["NUKE_FIXTURE_GARAGE_SOURCE"] {
        case "withdrawn": return ok("[]")
        case "withdrawn_on_return" where attempt > 1: return ok("[]")
        case "failure" where attempt == 1:
            return (400, Data(#"{"code":"fixture_read_error","message":"fixture statement read failed","details":null,"hint":null}"#.utf8))
        default: return ok(GarageCardFixtures.corrections)
        }
    }
    static let reelProgress = FixtureReelProgress()
    private static let fixtureAccountLock = NSLock()
    private static var fixtureAccountSwitched = false
    static func switchFixtureAccount() {
        fixtureAccountLock.lock(); defer { fixtureAccountLock.unlock() }
        fixtureAccountSwitched = true
    }

    static var userId: String? {
        fixtureAccountLock.lock(); let switched = fixtureAccountSwitched; fixtureAccountLock.unlock()
        if switched { return "00000000-0000-4000-8000-0000000000d3" }
        switch persona {
        case .visitor: return nil
        case .client: return clientId
        case .provider: return providerId
        }
    }

    /// Values planted in reader output that must never reach a visitor's screen.
    static let plantedEmail = "planted.person@example.com"
    static let plantedPhone = "702-555-0199"
    static let plantedAmount = 4321.09

    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [FixtureURLProtocol.self]
        return URLSession(configuration: cfg)
    }()

    static var clientOptions: SupabaseClientOptions {
        SupabaseClientOptions(auth: .init(storage: FixtureAuthStorage(), autoRefreshToken: false, emitLocalSessionAsInitialSession: true),
                              global: .init(session: session))
    }

    // MARK: Writer log

    static let log = FixtureWriteLog()
    static let clockUnavailable = FixtureClockUnavailable()

    /// Readers the app may call: these, plus any *_read, get_* or my_* RPC. Any other RPC is a writer and recorded.
    static let readers: Set<String> = [
        "accounting_vehicle_financials", "accounting_record_evidence",
        "work_order_job_path_read", "work_order_resources_read", "work_order_quotes_read", "work_order_offers_read",
        "work_order_inspection_read", "work_order_invoices_read", "job_evidence_candidates_read",
        "work_order_facility_reservations_read", "work_order_operations_read", "vehicle_work_orders_read",
        "listing_work_plan_read", "open_requirements_read", "provider_profile_read", "provider_job_record_read",
        "compute_vehicle_investment_proof", "vehicle_testimony_summary", "resolve_vehicle_identity_marks",
        // Cited identity artwork is an invoker-rights reader, not testimony intake.
        "vehicle_identity_artwork", "vehicle_identity_artwork_batch", "work_order_activity_read_batch",
        "my_contact_requests", "contact_thread_read", "my_signature_queue", "my_work_orders", "my_identity_read",
        "work_order_statement_read", "facility_read", "my_vouches_read", "user_org_relations",
        // Versioned STABLE profile readers (20261116050000_profile_read_functions_v1.sql).
        // Their _v1 suffix does not match the generic _read classifier.
        "profile_vehicle_relationships_read_v1", "profile_labor_read_v1", "profile_money_read_v1",
        // A vehicle's log book (20261120100000_vehicle_bound_statements.sql): a STABLE reader.
        "vehicle_statements", "vehicle_owner_words", "vehicle_working_concepts", "vehicle_working_concept_media",
        // What the photographs show of a place on the car (20261231234500_vehicle_place_states.sql): a STABLE reader.
        "vehicle_place_states",
        // The labor appraisal by segment (VehicleLaborAppraisalSection): a STABLE reader.
        "vehicle_labor_appraisal", "vehicle_card_foil",
        // The sources behind a labor segment (LaborSegmentSourcesBlock): a STABLE reader.
        "vehicle_labor_segment_sources",
        // The card face (20261202214000_card_frames.sql) and the glass card (vehicle_card_layers): STABLE readers.
        "vehicle_card_face", "vehicle_card_layers", "card_print_credit",
        // The card's engagement row (20261204141500) and cohort, cabinet and dress (20261204143000): STABLE readers.
        "card_lot_engagement", "card_cohort",
        // The feed's cabinets and the card's county (20261204203500): STABLE readers.
        "card_cabinets", "card_county",
        // The data pane's Postgres groups (Duo step 3): STABLE SECURITY DEFINER readers.
        "vehicle_graph_edges", "cohort_sellers", "vehicle_cohort_field_coverage",
    ]

    /// Explore's anonymous market reads. Explore is the default tab, so they run in every launch that
    /// reaches the tab bar; they must never show up as writes.
    static func isMarketRead(_ name: String) -> Bool {
        name.hasPrefix("market_") || name.hasPrefix("treemap_") || name.hasPrefix("map_zip_")
            || ["live_bid_tape", "live_board_share", "map_listing_cohort", "map_sale_timing", "classified_ask_board", "classified_ask_finds", "live_finish_estimates", "live_finish_episode_estimates", "price_histogram", "vehicles_by_filters",
                "bat_listing_cohort", "bat_market_baseline", "bat_seller_profile", "vehicle_card_foil"].contains(name)
    }

    static func isReader(_ name: String) -> Bool {
        readers.contains(name) || name.hasSuffix("_read") || name.hasPrefix("get_") || name.hasPrefix("my_")
    }

    private static let zipPageLock = NSLock()
    private static var zipPageAttempts: [String: Int] = [:]

    private static func zipAreaPage(_ request: URLRequest) -> (Int, Data) {
        guard let data = FixtureURLProtocol.body(of: request),
              let params = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              params["mode"] as? String == "zip_vehicles", params["zip"] as? String == "89005",
              params["query"] == nil, (params["counties"] as? [String])?.contains("32003") == true else {
            return (400, Data())
        }
        let cursor = params["after"] as? String
        let start = params["start"] as? String
        let key = cursor ?? "first"
        zipPageLock.lock()
        zipPageAttempts[key, default: 0] += 1
        let attempt = zipPageAttempts[key]
        zipPageLock.unlock()
        if scenario == "zip-area-calendar" {
            let expected = MapObservationWindow.lastDays(9)
            let day = Date.ISO8601FormatStyle().year().month().day()
            let yesterdayEnd = expected.end?.addingTimeInterval(-86_400).formatted(day)
            guard let start, start == expected.start?.formatted(day), params["end"] as? String == yesterdayEnd else {
                return ok(#"{"vehicles":[],"after":null}"#)
            }
        }
        if scenario == "zip-area-retry", attempt == 1 { return (503, Data()) }
        if scenario == "zip-area-empty", start != nil { return ok(#"{"vehicles":[],"after":null}"#) }
        if let start {
            let row = #"{"id":"00000000-0000-4000-8000-000000000101","year":1966,"make":"Chevrolet","model":"C10","source":"postal","auction_close":"\#(start)","source_url":"https://bringatrailer.com/listing/fixture-c10"}"#
            if params["make"] as? String == "Ford" { return ok(#"{"vehicles":[],"after":null}"#) }
            if cursor == nil { return ok(#"{"vehicles":[\#(row)],"after":"fixture-next"}"#) }
            guard cursor == "fixture-next" else { return (400, Data()) }
            return ok(#"{"vehicles":[{"id":"00000000-0000-4000-8000-000000000102","year":2025,"make":"Ford","model":"Bronco","source":"area","auction_close":"\#(start)","source_url":null}],"after":null}"#)
        }
        if scenario == "zip-area-empty" {
            return ok(#"{"vehicles":[{"id":"00000000-0000-4000-8000-000000000103","year":1984,"make":"Chevrolet","model":"K10","source":"photo","working_concepts":[{"id":"00000000-0000-4000-8000-00000000e157","title":"Fixture grille study"}]}],"after":null}"#)
        }
        return ok(#"{"vehicles":[{"id":"00000000-0000-4000-8000-000000000103","year":1984,"make":"Chevrolet","model":"K10","source":"photo"}],"after":null}"#)
    }

    static func respond(_ request: URLRequest) -> (Int, Data) {
        guard let url = request.url, url.host == baseURL.host else { return (404, Data()) }
        let path = url.path
        if path == "/rest/v1/rpc/market_pulse_live_houses" { return LiveBoardScaleFixtures.respondHouses(scenario) }
        if scenario == "listing-venue",
           let key = ProcessInfo.processInfo.environment["NUKE_FIXTURE_LISTING_VENUE"],
           let sample = CardListingVenueFixture(rawValue: key), let response = sample.response(path: path) {
            return response
        }
        if scenario == "research-photo", path == "/rest/v1/vehicle_images_public" {
            return ResearchPhotoFixtures.imageRow(url)
        }
        if let rows = AgentFixtures.rows(url) { return rows }
        if let rows = CarChatFixtures.photoRows(url) { return rows }
        if scenario.hasPrefix("zip-area-"), path == "/functions/v1/map-vehicles" { return zipAreaPage(request) }
        if scenario == "zip-search-controls", path == "/functions/v1/map-vehicles" {
            guard let data = FixtureURLProtocol.body(of: request),
                  let params = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  params["mode"] as? String == "zip_vehicles", params["zip"] as? String == "89005" else {
                return ok(#"{"vehicles":[],"after":null}"#)
            }
            return ok(#"{"vehicles":[{"id":"00000000-0000-4000-8000-000000001984","year":1984,"make":"Chevrolet","model":"K10","trim":"Scottsdale","city":"Boulder City","state":"NV","source":"photo","working_concepts":[{"id":"00000000-0000-4000-8000-00000000e157","title":"Fixture grille study"}]}],"after":null}"#)
        }
        if scenario == "social-browse", ProcessInfo.processInfo.environment["NUKE_FIXTURE_REEL_ACCOUNT"] == "1",
           ["/rest/v1/vehicle_images", "/rest/v1/vehicle_images_public"].contains(path) {
            let switched = userId == "00000000-0000-4000-8000-0000000000d3"
            let prefix = switched ? "account-b" : "account-a"
            if !switched && ProcessInfo.processInfo.environment["NUKE_FIXTURE_REEL_DELAY"] == "1" {
                reelProgress.record("a-started")
                Thread.sleep(forTimeInterval: 5)
                reelProgress.record("a-finished")
            }
            let source = switched ? "bat_import" : "ebay_motors"
            let rows = (0..<8).map { index in
                #"{"image_url":"http://[\#(prefix)-\#(index)","taken_at":null,"is_sensitive":false,"source":"\#(source)"}"#
            }.joined(separator: ",")
            return ok("[\(rows)]")
        }
        if ProcessInfo.processInfo.environment["NUKE_FIXTURE_MAP_SUGGESTIONS"] == "1", path == "/rest/v1/us_zctas" {
            let filters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return ok(filters.contains(URLQueryItem(name: "zcta", value: "eq.81101")) ? #"[{"county_fips":"08003"}]"# : "[]")
        }
        if scenario == "map-bookmarks", path == "/rest/v1/feed_signals" {
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_MAP_LOCAL_HISTORY_ONLY"] == "1" {
                return (503, Data(#"{"message":"Verified Browse history is offline"}"#.utf8))
            }
            let filters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard request.httpMethod == "GET", let account = userId,
                  filters.contains(URLQueryItem(name: "user_id", value: "eq." + account)),
                  filters.contains(URLQueryItem(name: "capture_account_checked", value: "eq.true")),
                  filters.contains(URLQueryItem(name: "surface", value: "eq.explore_browse")),
                  filters.filter({ $0.name == "at" }).count == 2 else { return (400, Data()) }
            return ok(#"[{"id":"00000000-0000-4000-8000-00000000a024","vehicle_id":"\#(mapVehicleId)"}]"#)
        }
        if ["saved-vehicles", "map-bookmarks"].contains(scenario), path == "/rest/v1/user_vehicle_preferences" {
            return savedVehicles(request, url: url)
        }
        if scenario == "saved-vehicles", path == "/rest/v1/vehicles" {
            let filter = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value?.lowercased()
            guard let id = [navigationVehicleId, comparableVehicleId].first(where: { filter == "eq.\($0)" }) else { return ok("[]") }
            return ok("[\(savedVehicleHeader(id))]")
        }
        if scenario == "social-browse", path == "/rest/v1/auction_comments" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let classified = ProcessInfo.processInfo.environment["NUKE_FIXTURE_CLASSIFIED_SOCIAL"] == "1"
            let expectedSource = classified ? "example.craigslist.org/cto/d/fixture/1234567890.html" : "bringatrailer.com/listing/fixture"
            let mode = ProcessInfo.processInfo.environment["NUKE_FIXTURE_DISCUSSION_SOURCE"]
            let separate = mode == "separate-auction" && items.contains(URLQueryItem(name: "vehicle_id", value: "eq.\(comparableVehicleId)"))
            let vehicle = separate ? comparableVehicleId : navigationVehicleId
            let canonical = separate ? "canonical:auction_events_canonical(id,vehicle_id,source_url)" : "canonical:auction_events_canonical(id)"
            guard items.contains(where: { $0.name == "vehicle_id" && $0.value == "eq.\(vehicle)" }),
                  items.contains(where: { $0.name == "source_url" && ($0.value?.contains(expectedSource) ?? false) }),
                  items.contains(where: { $0.name == "vehicles.is_public" && $0.value == "eq.true" }),
                  items.contains(where: { $0.name == "vehicles.deleted_at" && $0.value?.lowercased() == "is.null" }),
                  items.contains(where: { $0.name == "vehicles.merged_into_vehicle_id" && $0.value?.lowercased() == "is.null" }),
                  items.contains(where: { $0.name == "vehicles.or" && ($0.value?.contains("listing_kind.neq.non_vehicle_item") ?? false) }),
                  items.contains(where: { $0.name == "or" && ($0.value?.contains("auction_event_id.is.null,canonical.not.is.null") ?? false) }),
                  items.contains(where: { $0.name == "select" && ($0.value?.contains(canonical) ?? false) }) else {
                return (400, Data(#"{"message":"fixture source scope or public gate missing"}"#.utf8))
            }
            if separate {
                let event = "00000000-0000-4000-8000-00000000a071"
                let listing = "https://bringatrailer.com/listing/fixture/"
                guard items.contains(URLQueryItem(name: "auction_event_id", value: "eq.\(event)")) else { return (400, Data()) }
                return ok("""
                [{"id":"00000000-0000-4000-8000-00000000b071","vehicle_id":"\(vehicle)","source_url":"\(listing)",
                  "posted_at":"2026-11-27T10:00:00Z","comment_text":"Are the original wheels included?","comment_type":"question",
                  "auction_event_id":"\(event)","canonical":{"id":"\(event)","vehicle_id":"\(vehicle)","source_url":"\(listing)"},
                  "vehicles":{"id":"\(vehicle)","status":"active","deleted_at":null}},
                 {"id":"00000000-0000-4000-8000-00000000b072","vehicle_id":"\(vehicle)","source_url":"\(listing)",
                  "posted_at":"2026-11-27T09:00:00Z","comment_text":"Different auction must stay out.","comment_type":"question",
                  "auction_event_id":"00000000-0000-4000-8000-00000000a072",
                  "canonical":{"id":"00000000-0000-4000-8000-00000000a072","vehicle_id":"\(vehicle)","source_url":"\(listing)"},
                  "vehicles":{"id":"\(vehicle)","status":"active","deleted_at":null}}]
                """)
            }
            if mode == "separate-auction" || mode == "relisted" || mode == "auction-failed" { return ok("[]") }
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_DISCUSSION_SOURCE"] == "failure" {
                return (400, Data(#"{"message":"fixture source read failed"}"#.utf8))
            }
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_BID_TIMELINE"] != nil {
                return ok("""
                [{"id":"00000000-0000-4000-8000-00000000b101","vehicle_id":"\(navigationVehicleId)",
                  "source_url":"https://bringatrailer.com/listing/fixture/","posted_at":"2026-11-27T10:00:00Z",
                  "author_username":"fixture_seller","comment_text":"A retained source entry.","comment_type":"comment","bid_amount":null,
                  "auction_event_id":"00000000-0000-4000-8000-00000000a201",
                  "canonical":{"id":"00000000-0000-4000-8000-00000000a201"},
                  "vehicles":{"id":"\(navigationVehicleId)","status":"active","deleted_at":null}}]
                """)
            }
            let pageMode = ProcessInfo.processInfo.environment["NUKE_FIXTURE_DISCUSSION_SOURCE"] ?? ""
            if pageMode.hasPrefix("pages") {
                guard items.contains(where: { $0.name == "order" && $0.value == "posted_at.desc.nullslast,id.asc.nullslast" }) else {
                    return (400, Data(#"{"message":"fixture pagination order missing"}"#.utf8))
                }
                let cursor = items.first { $0.name == "or" && ($0.value?.contains("posted_at.lt.") ?? false) }?.value
                let page: ClosedRange<Int>
                if let cursor {
                    guard cursor.contains("posted_at.eq.2026-11-27T10:00:00Z"),
                          cursor.contains("id.gt.00000000-0000-4000-8000-00000000001e"),
                          cursor.contains("posted_at.is.null") else {
                        return (400, Data(#"{"message":"invalid fixture continuation"}"#.utf8))
                    }
                    browseReadLock.lock(); discussionPageAttempts += 1; let attempt = discussionPageAttempts; browseReadLock.unlock()
                    if pageMode == "pages-fail-once" && attempt == 1 {
                        return (400, Data(#"{"message":"fixture older page failed"}"#.utf8))
                    }
                    page = 31...33
                } else {
                    page = 1...31
                }
                let rows = page.map { n -> String in
                    let id = String(format: "00000000-0000-4000-8000-%012x", n)
                    let source = n == 33 ? "https://bringatrailer.com/listing/other/" : "https://bringatrailer.com/listing/fixture/"
                    return """
                    {"id":"\(id)","vehicle_id":"\(navigationVehicleId)","source_url":"\(source)",
                    "posted_at":"2026-11-27T10:00:00+00:00","author_username":"fixture_source",
                    "comment_text":"Retained entry \(n)","comment_type":"comment","bid_amount":null,
                    "auction_event_id":null,"canonical":null,
                    "vehicles":{"id":"\(navigationVehicleId)","status":"active","deleted_at":null}}
                    """
                }
                return ok("[\(rows.joined(separator: ","))]")
            }
            if classified {
                return ok("""
                [{"id":"00000000-0000-4000-8000-00000000b111","vehicle_id":"\(navigationVehicleId)",
                  "source_url":"https://example.craigslist.org/cto/d/fixture/1234567890.html","posted_at":"2026-11-27T10:00:00Z",
                  "author_username":"fixture_source","comment_text":"Retained classified source entry.","comment_type":"comment",
                  "bid_amount":null,"auction_event_id":null,"canonical":null,
                  "vehicles":{"id":"\(navigationVehicleId)","status":"active","deleted_at":null}}]
                """)
            }
            // The mismatched row must never be shown, even if a reader misbehaves.
            return ok("""
            [{"id":"00000000-0000-4000-8000-00000000b101","vehicle_id":"\(navigationVehicleId)",
              "source_url":"https://bringatrailer.com/listing/fixture/","posted_at":"2026-11-27T10:00:00Z",
              "author_username":"fixture_seller","comment_text":"The original wheels are included.","comment_type":"seller_response","bid_amount":null,"auction_event_id":null,"canonical":null,
              "vehicles":{"id":"\(navigationVehicleId)","status":"active","deleted_at":null}},
             {"id":"00000000-0000-4000-8000-00000000b102","vehicle_id":"\(navigationVehicleId)",
              "source_url":"https://bringatrailer.com/listing/another-car/","posted_at":"2026-11-27T09:00:00Z",
              "author_username":"wrong_listing","comment_text":"Must never be shown.","comment_type":"question","bid_amount":null,"auction_event_id":null,"canonical":null,
              "vehicles":{"id":"\(navigationVehicleId)","status":"active","deleted_at":null}},
             {"id":"00000000-0000-4000-8000-00000000b103","vehicle_id":"\(navigationVehicleId)",
              "source_url":"https://bringatrailer.com/listing/fixture/","posted_at":"2026-11-27T08:00:00Z",
              "author_username":"duplicate_event","comment_text":"Duplicate event must never be shown.","comment_type":"question","bid_amount":null,
              "auction_event_id":"00000000-0000-4000-8000-00000000a001","canonical":null,
              "vehicles":{"id":"\(navigationVehicleId)","status":"active","deleted_at":null}}]
            """)
        }
        if scenario == "navigation-garage", !dayMode.isEmpty,
           path == "/rest/v1/vehicle_images" || path == "/rest/v1/vehicle_images_public" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if items.contains(where: { $0.name == "taken_at" && $0.value == "gte.\(journeyDay)" }),
               items.contains(where: { $0.name == "taken_at" && ($0.value?.hasPrefix("lt.") ?? false) }) {
                return dayPhotos()
            }
        }
        if scenario == "garage-cards", path == "/rest/v1/vehicle_images" || path == "/rest/v1/vehicle_images_public" {
            // Only the owned car has a reel; the query names its vehicle.
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let owned = items.contains { $0.name == "vehicle_id" && $0.value == "eq.\(GarageCardFixtures.owned)" }
            if let mode = ProcessInfo.processInfo.environment["NUKE_FIXTURE_GARAGE_ACTIVITY"] {
                let feed = items.contains { $0.name == "vehicle_id" && $0.value?.hasPrefix("in.") == true }
                let opened = owned && items.contains { $0.name == "id" && $0.value?.hasPrefix("in.") == true }
                if feed || opened { return ok(GarageCardFixtures.activityPhotos(mode, opened: opened)) }
            }
            if let lower = items.first(where: { $0.name == "taken_at" && $0.value?.hasPrefix("gte.") == true })?.value {
                // A calendar query returns gallery rows for just that day. A reel is
                // a different projection and has no individual photo identifiers.
                let key = String(lower.dropFirst(4))
                guard owned, key == GarageCardFixtures.day(2),
                      items.contains(where: { $0.name == "taken_at" && $0.value == "lt.\(GarageCardFixtures.day(1))" })
                else { return ok("[]") }
                return ok("""
                [{"id":"00000000-0000-4000-8000-00000000eb01","image_url":"\(GarageCardFixtures.cover)",
                  "taken_at":"\(key)T10:00:00Z","labels":[],"ai_processing_status":"pending"}]
                """)
            }
            return ok(owned ? GarageCardFixtures.reel() : "[]")
        }
        if scenario == "navigation-garage", ProcessInfo.processInfo.environment["NUKE_FIXTURE_LABOR_STATE"] == "photos",
           path == "/rest/v1/vehicle_images" || path == "/rest/v1/vehicle_images_public" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if items.contains(where: { $0.name == "id" && $0.value == "eq.\(laborPhotoId)" }) {
                guard items.contains(where: { $0.name == "vehicle_id" && $0.value == "eq.\(navigationVehicleId)" }),
                      items.contains(where: { $0.name == "vehicle_image_gallery_eligible" && $0.value == "eq.true" }) else {
                    return (400, Data(#"{"message":"source photo needs vehicle and gallery gates"}"#.utf8))
                }
                if ProcessInfo.processInfo.environment["NUKE_FIXTURE_LABOR_PHOTO"] == "withdrawn" { return ok("[]") }
                return ok("""
                [{"id":"\(laborPhotoId)","image_url":"https://fixture.nuke.invalid/photo.png",
                  "thumbnail_url":null,"is_primary":false,"taken_at":"2026-11-25T12:00:00Z",
                  "labels":[],"ai_processing_status":"completed","image_category":"interior",
                  "created_at":null,"vision_gate_agent_reasoning":null}]
                """)
            }
        }
        if scenario == "navigation-actors", path == "/rest/v1/profiles" {
            let filters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard filters.contains(URLQueryItem(name: "id", value: "eq.\(clientId)")) else { return ok("[]") }
            return ok(#"[{"id":"\#(clientId)","full_name":"Fixture Person","username":"fixtureperson"}]"#)
        }
        if scenario == "navigation-actors", path == "/functions/v1/universal-search" {
            return ok("""
            {"success":true,"results":[{"id":"\(clientId)","type":"user","title":"Fixture Person"}],
             "meta":{"total_count":0,"returned_count":0,"offset":0,"has_more":false,"vehicle_source":"search_vehicles_fts"}}
            """)
        }
        if scenario == "source-inspection", path == "/functions/v1/check-image-vehicle-match" {
            return ok("""
            {"photos":[{"id":"00000000-0000-4000-8000-00000000e001","grain":"source_photo","identity":null,"grouping_asserted":false,
              "source_state":"ready","source_reason":null,"image_url":"https://fixture.nuke.invalid/photo.png","source_sha256":"\(String(repeating: "a", count: 64))",
              "created_at":"2026-10-31T12:00:00Z","taken_at":"2026-10-31T11:00:00Z","attached_vehicle_id_context":null,
              "subject_analysis_state":"current_readings","membership_state":"unfiled",
              "reading_context_coverage":{"grain":"terminal_reading_heads","assessed":1,"qualified":1,"withdrawn":0,"unqualified_or_conflicting":0,"complete":true},
              "readings":[{"id":"00000000-0000-4000-8000-00000000e002","input_key":"fixture","provider":"fixture","model":"source-test",
                "read_at":"2026-10-31T12:00:00Z","observed_at":"2026-10-31T11:00:00Z",
                "input":{"source_sha256":"\(String(repeating: "a", count: 64))","input_sha256":"\(String(repeating: "a", count: 64))","representation":"source"},
                "frame":{"medium":"photograph","primary_subject":"vehicle","view":"detail","bbox":null},
                "unresolved_reasons":["Vehicle identity remains unresolved."]}]}],
             "coverage":{"grain":"owner_source_page","assessed":1,"returned":1,"displayable":1,"without_displayable_pixels":0,"ambiguous_source_rows":0,
               "as_of":"2026-10-31T12:00:00Z","truncated":false,"account_total":null,"accessible_device_library_total":null,"inference_started":false},"next_cursor":null}
            """)
        }
        if path.hasPrefix("/rest/v1/rpc/") {
            let name = String(path.dropFirst("/rest/v1/rpc/".count))
            let args = (FixtureURLProtocol.body(of: request)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            // NUKE_FIXTURE_GUEST=1: a new person whose library stays on their phone. Everyone else sends theirs.
            switch name {
            case "card_lot_engagement_read" where scenario == "social-browse":
                let mode = ProcessInfo.processInfo.environment["NUKE_FIXTURE_DISCUSSION_SOURCE"]
                guard let ids = args["p_vehicle_ids"] as? [String],
                      ids.contains(where: { $0.lowercased() == navigationVehicleId }) else { return ok("[]") }
                if mode == "auction-failed" { return (400, Data()) }
                guard mode == "separate-auction" || mode == "relisted" else {
                    return ok(#"[{"vehicle_id":"\#(navigationVehicleId)"}]"#)
                }
                let end = mode == "relisted" ? "2099-12-01T12:00:00Z" : "2099-11-27T12:00:00Z"
                return ok("""
                [{"vehicle_id":"\(navigationVehicleId)","comments":1,"questions":1,
                  "discussion_auction":{"id":"00000000-0000-4000-8000-00000000a071","vehicle_id":"\(comparableVehicleId)",
                  "source_url":"https://bringatrailer.com/listing/fixture","source":"bat","outcome":"live","auction_end_date":"\(end)"}}]
                """)
            case "my_photo_sharing":
                let guest = ProcessInfo.processInfo.environment["NUKE_FIXTURE_GUEST"] == "1"
                return ok(#"{"way":"\#(guest ? "by_hand" : "library")","reads_library":\#(!guest),"sends_unpicked":\#(!guest)}"#)
            case "start_my_vehicle":
                let typed = args["p_text"] as? String ?? ""
                if typed.contains("19") { AccountPathFixtures.landed("car") }
                return ok(typed.contains("19") ? #"{"status":"started","vehicle_id":"00000000-0000-4000-8000-00000000c0de"}"#
                                               : #"{"status":"needs_year"}"#)
            case "file_my_photos":  // a picked photo files onto the car it was picked for (as StartCarTests' fake does)
                log.record(rpc: name, args: args)
                AccountPathFixtures.landed("photos")
                let ids = args["p_image_ids"] as? [String] ?? []
                let photos = ids.map { ["image_id": $0, "status": "filed"] }
                return (200, (try? JSONSerialization.data(withJSONObject: ["photos": photos])) ?? Data())
            default: break
            }
            if let response = CardProductionFixtures.reply(name, args) { return response }
            if let response = AgentFixtures.reply(name, args) { return response }
            if let response = AccountPathFixtures.reply(name, args) { return response }
            if ["chat_say", "chat_keep_working"].contains(name) { log.record(rpc: name, args: args) }
            if let response = CarChatFixtures.reply(name, args) { return response }
            if scenario == "map-timing-record", name == "map_sale_timing" {
                let selected = args["p_bucket"] as? Int == 2
                let records = selected ? #"[{"id":"00000000-0000-4000-8000-00000000e275","title":"Fixture truck","source":"fixture","listing_url":"","group_day":"2026-11-24","outcome":"sold"}]"# : "[]"
                return ok("""
                    {"status":"ready","sources":["fixture"],"total":1,"buckets":[{"bucket":2,"listings":1,"known":1,"priced":0,"timed":0,"sold_share":100}],"records":\(records)}
                    """)
            }
            if scenario == "map-county-unrecorded", name == "map_listing_cohort" {
                let state = args["p_state"] as? String, county = args["p_county"] as? String
                let coarse = args["p_coarse_only"] as? Bool == true
                let areas = state == nil ? #"[{"key":"CO","label":"Colorado","count":1}]"#
                    : county == nil ? #"[{"key":"08041","label":"El Paso","count":1}]"# : "[]"
                let level = coarse ? "null" : state == nil ? #""state""# : county == nil ? #""county""# : #""zip""#
                let cards = (args["p_limit"] as? Int ?? 0) > 0
                    ? #"[{"id":"00000000-0000-4000-8000-00000000e275","year":1975,"make":"Chevrolet","model":"K10","state":"CO","source":"fixture"}]"# : "[]"
                return ok("""
                    {"coverage_ready":true,"total":1,"coarse_count":\(county != nil && !coarse ? 1 : 0),"area_level":\(level),"areas":\(areas),"vehicles":\(cards),"next_offset":null}
                    """)
            }
            if name == "map_listing_cohort" {
                if ProcessInfo.processInfo.environment["NUKE_FIXTURE_MAP_SUGGESTIONS"] == "1", args["p_limit"] as? Int == 6 {
                    guard args["p_body"] as? String == "truck", args["p_make"] as? String == "GM",
                          args["p_year_min"] as? Int == 1975, args["p_year_max"] as? Int == 1976,
                          args["p_posted_from"] is String, args["p_posted_before"] is String else { return (400, Data()) }
                }
                let state = args["p_state"] as? String
                let opened = (args["p_vehicle_ids"] as? [String])?.map { $0.lowercased() }
                let emptyLocalArea = ProcessInfo.processInfo.environment["NUKE_FIXTURE_MAP_SUGGESTIONS"] == "1"
                    && (args["p_county"] is String || args["p_zip"] is String)
                let count = !emptyLocalArea && (state == nil || state == "CO") && (opened?.contains(mapVehicleId) ?? true) ? 1 : 0
                let areas = state == nil ? #"[{"key":"CO","label":"Colorado","count":1}]"# : "[]"
                let page = (args["p_limit"] as? Int ?? 0) > 0 && count > 0
                let rows = page ? #"[{"id":"00000000-0000-4000-8000-00000000e275","year":1975,"make":"Chevrolet","model":"K10","state":"CO","city":"Alamosa","place_precision":"city","listing_url":"https://example.com/truck"}]"# : "[]"
                return ok("""
                    {"coverage_ready":true,"total":\(count),"coarse_count":\(state == nil ? 0 : count),"area_level":"\(state == nil ? "state" : "county")","areas":\(areas),"vehicles":\(rows),"next_offset":null}
                    """)
            }
            if scenario == "garage-cards", name == "get_my_garage_owner_corrections", args["p_user_id"] != nil {
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                guard items.contains(where: { $0.name == "id" && $0.value == "eq.00000000-0000-4000-8000-00000000d301" }) else {
                    return (400, Data(#"{"code":"fixture_read_error","message":"statement id filter missing","details":null,"hint":null}"#.utf8))
                }
            }
            if scenario == LiveBoardScaleFixtures.twoHouses, name == "market_weekend_read",
               args["p_view"] as? String == "bids", args["p_source"] as? String == "bat",
               let bids = ProcessInfo.processInfo.environment["NUKE_FIXTURE_WEEKEND_BIDS"] {
                return ok(bids)
            }
            if scenario == "browse-finds" {
                let env = ProcessInfo.processInfo.environment
                switch name {
                case "market_pulse_live": return ok(#"{"auctions":[]}"#)
                case "card_cabinets":
                    if env["FINDS_RETRY"] == "1" {
                        browseReadLock.lock()
                        browseCasesAttempts += 1
                        let first = browseCasesAttempts == 1
                        browseReadLock.unlock()
                        if first { return (503, Data()) }
                    }
                    return ok(env["FINDS_CABINETS"] ?? "[]")
                case "classified_ask_board":
                    let noCase = env["FINDS_RETRY"] == "1" && args["p_cabinet"] == nil
                    guard args["p_low_ask"] == nil, args["p_ebay_private"] == nil,
                          noCase || args["p_cabinet"] as? Int == 5 else { return (400, Data()) }
                    return ok(env["FINDS_ORDINARY"] ?? "{}")
                case "classified_ask_finds":
                    guard args["p_cabinet"] == nil, let low = args["p_low_ask"] as? Bool,
                          let sellers = args["p_ebay_private"] as? Bool, low != sellers else { return (400, Data()) }
                    if low, args["p_limit"] as? Int != 160 || args["p_hours"] as? Int != 72 { return (400, Data()) }
                    if sellers, let first = env["FINDS_FIRST"] {
                        guard args["p_offset"] as? Int == 0 else { return (400, Data()) }
                        if args["p_before_id"] == nil { return ok(first) }
                        guard args["p_before_id"] as? String == "00000000-0000-4000-9000-000000000199",
                              args["p_before_listed_at"] is String else { return (400, Data()) }
                        browseReadLock.lock()
                        browseAskAttempts += 1
                        let refreshed = browseAskAttempts > 1
                        browseReadLock.unlock()
                        if refreshed, let rows = env["FINDS_REFRESHED"] { return ok(rows) }
                    }
                    return ok(env[sellers ? "FINDS_PRIVATE" : "FINDS_LEADS"] ?? "{}")
                default: break
                }
            }
            if let slice = MarketSliceFixtures.respond(name, args) { return slice }
            // The same fixture covers market_day_read and the market reads without a _read suffix.
            if scenario == LiveBoardScaleFixtures.twoHouses, isMarketRead(name),
               let board = LiveBoardScaleFixtures.respondTwoHouses(name, args: args) { return board }
            if !isReader(name) {
                // Public market reads (Explore's feed, map and terminal) are not writes: answer as
                // before but keep them out of the write log the UI tests assert on.
                if !isMarketRead(name) { log.record(rpc: name, args: args) }
                return writer(name, args)
            }
            return reader(name, args)
        }
        if path.hasPrefix("/rest/v1/") {
            let name = String(path.dropFirst("/rest/v1/".count))
            let method = (request.httpMethod ?? "GET").uppercased()
            if method != "GET" && method != "HEAD" {
                // Row writes (inserts and updates under owner policies) are writers too.
                let body = FixtureURLProtocol.body(of: request).flatMap { try? JSONSerialization.jsonObject(with: $0) }
                let row = (body as? [String: Any]) ?? (body as? [[String: Any]])?.first ?? [:]
                log.record(rpc: "\(method == "PATCH" ? "update" : "insert") \(name)", args: row)
                if name.hasPrefix("vehicle_images"), method == "POST", !row.isEmpty {  // a picked photo's row, read back
                    let defaults: [String: Any] = ["is_superseded": false, "superseded_at": NSNull(), "superseded_by": NSNull(),
                                                   "is_sensitive": false, "vehicle_id": NSNull()]
                    let stored = row.merging(defaults) { sent, _ in sent }  // as the table's column defaults fill it
                    return (201, (try? JSONSerialization.data(withJSONObject: [stored])) ?? Data("[]".utf8))
                }
                return (201, Data("[]".utf8))
            }
            if name == "receipt_vehicle_links", scenario == "garage-cards" {
                return ok(GarageCardFixtures.currentLink(url))
            }
            return table(name)
        }
        if path.hasPrefix("/storage/v1/object/"), (request.httpMethod ?? "GET").uppercased() == "POST" {  // a picked photo's pixels
            log.record(rpc: "upload", args: ["path": path])
            return ok(#"{"Key":"\#(path.dropFirst("/storage/v1/object/".count))","Id":"00000000-0000-4000-8000-00000000f11e"}"#)
        }
        return (404, Data(#"{"message":"not served by the fixture backend"}"#.utf8))
    }

    private static func ok(_ json: String) -> (Int, Data) { (200, Data(json.utf8)) }
    private static let pending = (404, Data(#"{"code":"PGRST202","message":"Could not find the function in the schema cache"}"#.utf8))

    // MARK: Readers

    private static func reader(_ name: String, _ args: [String: Any]) -> (Int, Data) {
        let signedIn = persona != .visitor
        switch name {
        case "vehicle_graph_edges": return ok(DataGroupFixtures.edges(args["p_vehicle_id"] as? String))
        case "cohort_sellers": return ok(DataGroupFixtures.sellers)
        case "vehicle_cohort_field_coverage": return ok(DataGroupFixtures.coverage)
        case "vehicle_identity_artwork": return ok(#"{"marks":[]}"#)
        case "vehicle_identity_artwork_batch": return ok("[]")
        case "vehicle_working_concept_media": return (200, WorkingConceptFixtures.manifest(args))
        case "vehicle_working_concepts":
            let conceptVehicle = (args["p_vehicle_id"] as? String)?.lowercased()
            let profileConcept = ["working-concept-published", "working-concept-withdrawn", "working-concept-text"].contains(scenario)
                && conceptVehicle == navigationVehicleId
            let searchConcept = scenario == "zip-search-controls" && conceptVehicle == "00000000-0000-4000-8000-000000001984"
            let browseConcept = scenario == "zip-area-empty" && conceptVehicle == "00000000-0000-4000-8000-000000000103"
            if profileConcept || searchConcept || browseConcept {
                let summary = args["p_summary_only"] as? Bool == true
                if summary {
                    return ok(#"{"can_publish":false,"proposals":[{"id":"00000000-0000-4000-8000-00000000e157","title":"Fixture grille study"}]}"#)
                }
                if scenario != "working-concept-withdrawn" {
                    return ok(##"{"can_publish":false,"proposals":[{"id":"00000000-0000-4000-8000-00000000e157","title":"Fixture grille study","brief":"# Fixture grille study\n\n## Front panel\n\nCompare the two grille profiles.\n\nRetain the original mounting points.","published_at":"2026-12-03T12:00:00.000000+00:00","public_author_name":null}]}"##)
                }
            }
            return ok(#"{"can_publish":false,"own_head":null,"proposals":[]}"#)
        case "get_my_research_activity", "get_my_research_activity_detail":
            if scenario == "research-photo" { return ResearchPhotoFixtures.read(name, args: args) }
            return ResearchActivityFixtures.read(name, args: args)
        case "get_make_market_stats":
            // The card make panel's reader: listings, share sold (a fraction) and the most-listed models.
            return ok(#"{"make":"fixture","total_listings":42,"sell_through_pct":0.5,"median_price":20000,"avg_price":21000,"top_models":[{"model":"Coupe","count":30,"avg_price":22000},{"model":"Roadster","count":12,"avg_price":19000}]}"#)
        case "get_make_model_terminal" where scenario == "saved-vehicles":
            return ok(#"{"resolved":true,"comps":{"populated":true,"n":1,"rows":[{"vehicle_id":"\#(comparableVehicleId)","year":1973,"make":"Fixture","model":"Coupe","trim":"Touring","sale_price":15000}]}}"#)
        case "auction_calendar_read" where scenario == "saved-vehicles":
            return ok("""
            {"as_of":"2026-12-02T12:00:00Z","horizon_days":200,
             "population":{"lots":1,"sales":1,"houses":1,"seen_before":0,"no_reserve":1,"first_seen_7d":0,"lots_built_at":"2026-12-02T12:00:00Z"},
             "sales":[{"house":"gooding","sale_key":"fixture","sale_name":"Fixture sale","starts_on":"2027-01-02","ends_on":"2027-01-02",
                       "lots":1,"seen_before":0,"no_reserve":1,"first_seen_7d":0,"run_days":[]}],
             "roster":{"house":"gooding","sale_key":"fixture","lots":1,"offset":0,"rows":[{"event_id":"lot-1","vehicle_id":"\(navigationVehicleId)",
                       "run_on":"2027-01-02","year":1973,"make":"Fixture","model":"Coupe"}]}}
            """)
        case "lot_order_book_read" where scenario == "social-browse" && ProcessInfo.processInfo.environment["NUKE_FIXTURE_BID_TIMELINE"] != nil:
            guard (args["p_auction_event_id"] as? String)?.lowercased() == "00000000-0000-4000-8000-00000000a201" else {
                return (400, Data(#"{"message":"wrong fixture episode"}"#.utf8))
            }
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_BID_TIMELINE"] == "many" {
                let rows = (1...18).map { n -> String in
                    let id = String(format: "00000000-0000-4000-8000-%012x", 0xb300 + n)
                    let native = 1000 + n
                    return """
                    {"seq":\(n),"bid_comment_id":"\(id)","native_comment_id":"\(native)",
                     "source_url":"https://bringatrailer.com/listing/fixture/#comment-\(native)",
                     "posted_at":"2026-11-27T10:00:00Z","db_recorded_at":"2026-11-27T10:00:01Z","amount":"\(n * 100)"}
                    """
                }.joined(separator: ",")
                return ok("""
                {"state":"partial","reason":"retained_keyed_known_inputs_only","contract_version":1,
                 "method_id":"captured_bid_path","method_version":1,"vehicle_id":"\(navigationVehicleId)",
                 "auction_event_id":"00000000-0000-4000-8000-00000000a201",
                 "source_url":"https://bringatrailer.com/listing/fixture/","measured_at":"2026-11-28T12:00:00Z",
                 "snapshot_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","knowledge_mode":"current_recorded_state",
                 "complete_external_capture":false,"historical_forecast_receipt":false,"final_sale_price_used_as_input":false,
                 "event_cutoff":"2026-11-28T12:00:00Z","recorded_cutoff":"2026-11-28T12:00:00Z",
                 "close_at_as_currently_recorded":"2026-12-01T12:00:00Z","window_from":"2026-11-17T12:00:00Z",
                 "window_basis":"recorded_close_minus_14_days_not_observed_opening",
                 "amount_context":{"basis":"current_lot_fields_not_historical_qualification","currency_state":"unknown","currency_code":null,"currency_source":null},
                 "summary":{"bid_count":18},"coverage":{"eligible_bid_states":18},"states":[\(rows)]}
                """)
            }
            let vehicle = ProcessInfo.processInfo.environment["NUKE_FIXTURE_BID_TIMELINE"] == "wrong-vehicle"
                ? "00000000-0000-4000-8000-000000009999" : navigationVehicleId
            let currency = ProcessInfo.processInfo.environment["NUKE_FIXTURE_BID_TIMELINE"] == "currency"
                ? #"{"basis":"current_lot_fields_not_historical_qualification","currency_state":"recorded_claim","currency_code":"USD","currency_source":"fixture"}"#
                : #"{"basis":"current_lot_fields_not_historical_qualification","currency_state":"unknown","currency_code":null,"currency_source":null}"#
            return ok("""
            {"state":"partial","reason":"retained_keyed_known_inputs_only","contract_version":1,
             "method_id":"captured_bid_path","method_version":1,"vehicle_id":"\(vehicle)",
             "auction_event_id":"00000000-0000-4000-8000-00000000a201",
             "source_url":"https://bringatrailer.com/listing/fixture/","measured_at":"2026-11-28T12:00:00Z",
             "snapshot_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","knowledge_mode":"current_recorded_state",
             "complete_external_capture":false,"historical_forecast_receipt":false,"final_sale_price_used_as_input":false,
             "event_cutoff":"2026-11-28T12:00:00Z","recorded_cutoff":"2026-11-28T12:00:00Z",
             "close_at_as_currently_recorded":"2026-12-01T12:00:00Z","window_from":"2026-11-17T12:00:00Z",
             "window_basis":"recorded_close_minus_14_days_not_observed_opening",
             "amount_context":\(currency),
             "summary":{"bid_count":3},"coverage":{"eligible_bid_states":3},
             "states":[
               {"seq":1,"bid_comment_id":"00000000-0000-4000-8000-00000000b301","native_comment_id":"123",
                "source_url":"https://bringatrailer.com/listing/fixture/#comment-123","posted_at":"2026-11-27T10:00:00Z","db_recorded_at":"2026-11-27T10:00:01Z","amount":"2500"},
               {"seq":2,"bid_comment_id":"00000000-0000-4000-8000-00000000b302","native_comment_id":null,
                "source_url":"https://bringatrailer.com/listing/fixture/","posted_at":"2026-11-27T11:00:00Z","db_recorded_at":"2026-11-27T11:00:01Z","amount":"3000"},
               {"seq":3,"bid_comment_id":"00000000-0000-4000-8000-00000000b303","native_comment_id":"456",
                "source_url":"https://bringatrailer.com/listing/fixture/#comment-456","posted_at":"2026-11-27T12:00:00Z","db_recorded_at":"2026-11-27T12:00:01Z","amount":"3500"}]
            }
            """)
        case "get_vehicle_engagement" where scenario == "social-browse":
            guard (args["p_vehicle_id"] as? String)?.lowercased() == navigationVehicleId else {
                return (400, Data(#"{"message":"wrong fixture vehicle"}"#.utf8))
            }
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_DISCUSSION_NATIVE"] == "failure" {
                return (400, Data(#"{"message":"fixture native read failed"}"#.utf8))
            }
            let comments = ProcessInfo.processInfo.environment["NUKE_FIXTURE_DISCUSSION_NATIVE"] == "empty" ? "[]" : """
            [{"id":"00000000-0000-4000-8000-00000000b201","text":"A real Nuke fixture comment.",
              "at":"2026-11-27T11:00:00Z","author":"fixture_member","is_me":false}]
            """
            let count = comments == "[]" ? 0 : 1
            return ok("""
            {"following_count":0,"is_following":false,"comment_count":\(count),"contribution_count":0,"recent_comments":\(comments)}
            """)
        case "get_image_deep_analysis" where scenario == "navigation-garage" && !analysisMode.isEmpty:
            guard args["p_image_id"] as? String == "00000000-0000-4000-8000-00000000e001" else {
                return (400, Data(#"{"message":"wrong fixture image requested"}"#.utf8))
            }
            analysisReadLock.lock()
            analysisReadAttempts += 1
            let attempt = analysisReadAttempts
            analysisReadLock.unlock()
            if analysisMode == "failure", attempt == 1 {
                return (400, Data(#"{"code":"fixture_read_error","message":"fixture analysis read failed","details":null,"hint":null}"#.utf8))
            }
            if analysisMode == "empty" { return ok("[]") }
            return ok(#"[{"narrative":"Fixture analysis for exact photo"}]"#)
        case "get_vehicle_contribution_days" where scenario == "navigation-garage" && !dayMode.isEmpty:
            // A separate work day keeps the timeline available for the event-only day.
            return ok("""
            [{"day":"\(journeyDay)","kind":"\(dayMode == "events" ? "event" : "photo")","n":2},
             {"day":"2026-11-14","kind":"work","n":1}]
            """)
        case "accounting_vehicle_financials" where scenario == "financial-qualification" || scenario == "financial-evidence-withheld":
            return ok("[\(AllocationEvidenceFixtures.row)]")
        case "accounting_record_evidence" where scenario == "financial-qualification" || scenario == "financial-evidence-withheld":
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_ALLOCATION_SOURCE_WITHHELD"] == "1" { return ok("null") }
            let requestedDocument = (args["p_document_id"] as? String).flatMap(UUID.init(uuidString:))
            return ok(AllocationEvidenceFixtures.source(bank: requestedDocument == UUID(uuidString: AllocationEvidenceFixtures.bank)))
        case "get_vehicle_investment_timeline" where scenario.hasPrefix("financial-"):
            return ok(InvestmentEvidenceFixtures.timeline)
        case "get_vehicle_valuation" where scenario == "financial-qualification":
            return ok(InvestmentEvidenceFixtures.valuation)
        case "compute_vehicle_investment_proof" where scenario == "financial-qualification":
            return ok(InvestmentEvidenceFixtures.proof)
        case "compute_vehicle_investment_proof" where scenario == "financial-evidence-withheld":
            return ok(InvestmentEvidenceFixtures.withheld)
        case "compute_vehicle_investment_proof" where scenario.hasPrefix("receipt-"):
            return ok(ReceiptDepthFixtures.proof)
        case "get_vehicle_day_documents" where scenario.hasPrefix("receipt-") || scenario == "financial-qualification":
            return ok(scenario == "receipt-withdrawn" ? ReceiptDepthFixtures.withdrawn : ReceiptDepthFixtures.day)
        case "get_vehicle_receipt_work_context" where scenario.hasPrefix("receipt-"):
            return ok(ReceiptDepthFixtures.work)
        case "get_vehicle_receipt_readings_for_session" where scenario.hasPrefix("receipt-"):
            if scenario == "receipt-session-denied" { return ok(#"{"available":false,"readings":[]}"#) }
            if scenario == "receipt-session-error" { return (503, Data(#"{"message":"fixture session read failed"}"#.utf8)) }
            guard (args["p_vehicle_id"] as? String).flatMap(UUID.init(uuidString:)) == UUID(uuidString: navigationVehicleId),
                  (args["p_session_id"] as? String).flatMap(UUID.init(uuidString:)) == UUID(uuidString: "00000000-0000-4000-8000-00000000e201") else {
                return ok(#"{"available":false,"readings":[]}"#)
            }
            return ok(ReceiptDepthFixtures.sessionReadings)
        case "get_orphan_sessions" where scenario == "source-inspection":
            guard args["p_user_id"] as? String == clientId, userId == clientId else {
                return (400, Data(#"{"message":"second account unavailable"}"#.utf8))
            }
            return ok("""
            [{"session_day":"2026-10-31","gps_cell":"fixture","photo_count":1,"image_ids":["00000000-0000-4000-8000-00000000e001"],"sample_url":null,"suggested_vehicle_id":null,"suggested_vehicle_label":null}]
            """)
        case "get_user_garage" where scenario == "garage-cards": return ok(GarageCardFixtures.garage())
        case "get_my_garage_owner_corrections" where scenario == "garage-cards": return garageCorrections(args)
        case "my_unorganized_photo_count" where scenario == "garage-cards": return ok("37")
        case "get_vehicle_day_documents" where scenario == "garage-cards":
            return ok(GarageCardFixtures.linkedDocuments(args))
        case "get_vehicle_contribution_days_batch":
            // The garage cards' day reader: rows for the cards scenario, a successful empty answer elsewhere.
            return ok(scenario == "garage-cards" ? GarageCardFixtures.timelines() : "[]")
        case "vehicle_sale_read" where scenario == "garage-cards" && ProcessInfo.processInfo.environment["NUKE_FIXTURE_RETRY_SALE"] == "1":
            return GarageCardFixtures.saleReadAfterRetry()
        case "vehicle_profile_read" where scenario == "garage-cards":
            return ok(GarageCardFixtures.profileRead(args["p_vehicle_id"] as? String ?? ""))
        case "vehicle_statements" where scenario == "garage-cards": return ok(GarageCardFixtures.statements)
        case "vehicle_statements": return ok("null")
        case "orb_car_read": return ok(#"{"name":"1989 Porsche 911","says":[{"key":"bid","says":"Bid is at $41,000. Estimated to end between $52,000 and $61,000."},{"key":"not_said","says":"The ad doesn't mention rust."}],"url":"https://example.com/lot","ask_seller":"Hi, is the 1989 Porsche 911 still available?"}"#)
        case "vehicle_owner_words": return ok("[]")
        case "vehicle_place_states" where PlaceFixtures.isOn: return ok(PlaceFixtures.body)
        case "card_print_credit": return CardImprintFixtures.receipt(args)
        case "vehicle_card_foil": return ok("[]")
        case "vehicle_card_face" where ProcessInfo.processInfo.environment["NUKE_FIXTURE_CARD_CLAIMS"] == "1":
            return ok(CardClaimsFixtures.faces(args["p_vehicle_ids"] as? [String] ?? []))
        case "vehicle_card_face": return ok("[]")
        // No car here has a glass card, so each shows its printed one at once.
        case "vehicle_card_layers": return ok("[]")
        case "vehicle_labor_appraisal" where scenario == "navigation-garage" && ProcessInfo.processInfo.environment["NUKE_FIXTURE_LABOR_STATE"] == "pending":
            return ok(#"{"status":"not_yet_computed","segments":[],"state":{"fresh":false,"computed":false,"error":null}}"#)
        case "vehicle_labor_appraisal" where scenario == "navigation-garage" && ProcessInfo.processInfo.environment["NUKE_FIXTURE_LABOR_STATE"] == "stale":
            return ok(#"{"applicable":true,"as_of":"2026-11-25T12:00:00Z","segments":[{"segment":"engine","hours_min":8,"hours_typical":12,"hours_max":16}],"state":{"fresh":false,"computed":true,"computed_at":"2026-11-25T12:00:00Z","error":null}}"#)
        case "vehicle_labor_appraisal" where scenario == "navigation-garage" && ProcessInfo.processInfo.environment["NUKE_FIXTURE_LABOR_STATE"] == "photos":
            return ok("""
            {"vehicle_id":"\(navigationVehicleId)","applicable":true,"as_of":"2026-11-25T12:00:00Z",
             "state":{"fresh":true,"computed":true},"totals":{"priced_segments":1},
             "segments":[{"segment":"reassembly","hours_min":2,"hours_typical":2,"hours_max":2,
               "reassembly":{"matched":[{"judgment_id":"\(currentLaborJudgmentId)","image_id":"\(laborPhotoId)","part":{"name":"Fixture carpet"},"hours":2}],
                             "unmatched":[{"part":{"name":"No photo returned"}}]}}]}
            """)
        case "vehicle_labor_appraisal": return ok("null")
        case "vehicle_labor_segment_sources": return ok("null")
        case "vehicle_profile_read" where ["navigation-garage", "source-inspection", "receipt-depth", "receipt-withdrawn", "receipt-session-denied", "receipt-session-error", "financial-qualification", "financial-evidence-withheld"].contains(scenario):
            var masthead = scenario == "financial-qualification" ? InvestmentEvidenceFixtures.mastheadSection : ""
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_TOKEN_CONFLICT"] == "1" {
                masthead = """
                {"kind":"masthead","identity_source":{},"token_items":{"trim":[{
                  "key":"trim.current.badge","facet":"current","status":"conflict",
                  "sides":[{"value":"Sport","sources":[{"kind":"image","label":"Quarter panel photo","witness":{
                    "kind":"image","id":"fixture-photo","thumb":"https://fixture.nuke.invalid/photo.png"}}]},
                    {"value":"Base","sources":[{"kind":"listing","label":"Dealer listing"}]}]}]}},
                """
            }
            return ok("""
            {"vehicle_id":"\(navigationVehicleId)","viewer":"\((scenario.hasPrefix("receipt-") || scenario.hasPrefix("financial-")) ? "owner" : "anon")","read_at":"2026-10-31T12:00:00Z",
             "sections":[\(masthead){"kind":"strip","coverage":{"n":1,"of":1,"grain":"source claims","as_of":"2026-10-31T12:00:00Z"},
               "facets":[{"dimension":"engine","label":"350 V8 Crate","member":{"value":"350 V8 Crate",
                 "source":{"kind":"listing","label":"Dealer seller listing","method":"dealer_microdata_v2","url":"https://example.com/vehicle"},
                 "trust":0.6,"qualification":{"role":"seller_claim","factory_configuration_status":"unknown","current_configuration_status":"unknown"}}}]}]}
            """)
        case "get_user_garage" where ["navigation-garage", "source-inspection", "receipt-depth", "receipt-withdrawn", "receipt-session-denied", "receipt-session-error", "financial-qualification", "financial-evidence-withheld"].contains(scenario):
            return ok("""
            [{"vehicle_id":"\(navigationVehicleId)","year":1973,"make":"Fixture","model":"Coupe",
              "trim_name":null,"image_url":null,"current_value":null,"image_count":0,"relationship":"profile_record"}]
            """)
        case "get_my_garage_owner_corrections" where ["navigation-garage", "source-inspection", "receipt-depth", "receipt-withdrawn", "receipt-session-denied", "receipt-session-error", "financial-qualification", "financial-evidence-withheld"].contains(scenario): return ok("[]")
        case "my_unorganized_photo_count" where ["navigation-garage", "source-inspection", "receipt-depth", "receipt-withdrawn", "receipt-session-denied", "receipt-session-error", "financial-qualification", "financial-evidence-withheld"].contains(scenario): return ok("0")
        case "listing_work_plan_read": return ok(PlanFixtures.plan)
        case "my_suggested_provider_links": return ok(ParityFixtures.suggestions)
        case "work_order_publication_read":
            return scenario == "publish" ? ok(ParityFixtures.publication(visibility: "not_published")) : pending
        case "organization_supply_read": return ok(ParityFixtures.supply)
        case "facility_read": return scenario == "org" ? ok(FacilityFixtures.read(party: false)) : pending
        case "get_org_page":
            return ok(#"{"org":{"id":"\#(ParityFixtures.orgId)","name":"Fixture Garage","type":"garage","city":"Fixture City","state":"NV"},"as_of":"2026-10-19T20:00:00Z","half_life_hours":6,"dormant_below":0.05,"basis":[],"you":null,"vehicles":[],"vehicles_considered":0,"vehicles_total":0}"#)
        case "vehicle_work_orders_read" where scenario == "navigation-garage" && ProcessInfo.processInfo.environment["NUKE_FIXTURE_WORK_SHORTCUT"] == "1":
            return ok(#"{"vehicle_id":"\#(navigationVehicleId)","vehicle_label":{"text":"1973 Fixture Coupe"},"rows":[],"as_of":"2026-11-25T12:00:00Z"}"#)
        case "vehicle_work_orders_read":
            let access = scenario == "post-job" ? #""vehicle_access":{"role":"owner","can_post_work_request":true},"# : ""
            return ok(JobFixtures.vehicleWorkOrders.replacingOccurrences(of: #""viewer":{"#, with: #""viewer":{\#(access)"#))
        case "vehicle_work_now_read": return ok(VehicleWorkNowFixtures.owner)
        case "work_order_job_path_read" where scenario == "work-pagination":
            guard args["p_work_order_id"] as? String == JobFixtures.workOrderId else {
                return (400, Data(#"{"message":"wrong active job"}"#.utf8))
            }
            return ok(JobFixtures.jobPathWithLabels)
        case "work_order_job_path_read": return ok(jobPath(args["p_work_order_id"] as? String ?? ""))
        case "work_order_resources_read": return ok(JobFixtures.resources)
        case "work_order_quotes_read":
            switch scenario {
            case "post-job", "inbox-terms", "inbox-revised": return ok(JobFixtures.quotesForCustomer)
            case "privacy-job": return ok(JobFixtures.quotesAcceptedForVisitor)
            default: return ok(JobFixtures.quotesNone)
            }
        case "work_order_offers_read":
            switch scenario {
            case "offer": return ok(providerOffers)
            case "cosign", "inbox-terms", "inbox-revised": return ok(CosignFixtures.offers(customer: true))
            default: return ok(#"{"requirements":[],"accepted_providers":[],"viewer":{"context":"visitor","slots":[],"actions":[]}}"#)
            }
        case "work_order_invoices_read":
            if scenario == "provider-start" { return ok(CloseoutFixtures.invoices(party: true, asPayer: false)) }
            if scenario == "privacy-job" { return ok(CloseoutFixtures.invoices(party: false)) }
            return pending
        case "job_evidence_candidates_read": return signedIn ? ok(CloseoutFixtures.evidence) : pending
        case "work_order_facility_reservations_read":
            return ok(#"{"reservations":[],"viewer":{"party":false,"actions":[]},"payment_authorized":false}"#)
        case "work_order_operations_read": return ok(IssueQuoteFixtures.operationsRead)
        case "open_requirements_read":
            return ["offer", "publish"].contains(scenario) ? ok(ParityFixtures.openWithPlanB(signedIn: signedIn)) : ok(OfferFixtures.open(signedIn: signedIn))
        case "provider_profile_read":
            if scenario == "setup" { return ok(ParityFixtures.selfProfile) }
            var p = ProviderFixtures.profile(context: signedIn ? "visitor" : "visitor")
            if scenario == "contact-send" {
                p = p.replacingOccurrences(of: #""contact":{"action":"contact_via_nuke","available":false,"basis":"contact between users is brokered by Nuke"}"#,
                                           with: #""contact":\#(ContactFixtures.availableBlock)"#)
            }
            if scenario == "privacy-profile" {
                p = p.replacingOccurrences(of: #""profession":"restoration""#,
                                           with: #""profession":"restoration","email":"\#(plantedEmail)","phone":"\#(plantedPhone)""#)
                p = p.replacingOccurrences(of: #""city":"Fixture City","state":"NV","#,
                                           with: #""city":"Fixture City","state":"NV","address":"1 Planted Street","full_name":"Planted Person","#)
            }
            return ok(p)
        case "provider_job_record_read": return ok(ProviderFixtures.jobRecord)
        case "my_contact_requests" where scenario == "inbox-terms" || scenario == "inbox-revised":
            return ok(ContactFixtures.inboxWithRequest(status: ReviewFixtures.requestStatus))
        case "my_contact_requests" where scenario == "guest-request": return ok(ContactFixtures.guestInbox)
        case "contact_thread_read" where scenario == "guest-request": return ok(ContactFixtures.guestThread)
        case "my_contact_requests": return ok(ContactFixtures.inbox)
        case "contact_thread_read" where args["p_request_id"] as? String == ReviewFixtures.requestID:
            return ok(ReviewFixtures.thread)
        case "contact_thread_read": return ok(ContactFixtures.thread)
        case "my_signature_queue" where scenario == "day-review":
            return ok(#"""
            {"viewer":{"context":"self","slots":[],"money_visible":false,"contact_visible":false,"decided_from":"auth.uid()","identity_bridge":"none"},
             "as_of":"2026-10-28T07:00:00Z",
             "items":[
              {"kind":"work_session","ref_id":"00000000-0000-4000-8000-00000000d001",
               "vehicle":{"vehicle_id":"00000000-0000-4000-8000-00000000d201","year":1977,"make":"Chevrolet","model":"Blazer"},
               "clock":{"session_date":"2026-10-27"},"capture_span_minutes":75,
               "sign":{"rpc":"confirm_work_session","binds":"self-confirmation of a photo-derived work day","does_not_bind":["payment"]}},
              {"kind":"work_session","ref_id":"00000000-0000-4000-8000-00000000d002",
               "vehicle":{"vehicle_id":"00000000-0000-4000-8000-00000000d201","year":1977,"make":"Chevrolet","model":"Blazer"},
               "clock":{"session_date":"2026-10-26"},"capture_span_minutes":95,
               "sign":{"rpc":"confirm_work_session","binds":"self-confirmation of a photo-derived work day","does_not_bind":["payment"]}}
             ],
             "coverage":{"returned":2,"total":2,"limit":250,"kinds":["work_session"]}}
            """#)
        case "my_signature_queue" where scenario == WhoseCarFixtures.scenario: return ok(WhoseCarFixtures.queue())
        case "my_signature_queue" where scenario == "inbox-terms" || scenario == "inbox-revised":
            return ok(ReviewFixtures.queue(previousVersion: scenario == "inbox-revised"))
        case "my_signature_queue" where scenario == "signature-missing-job":
            return ok(#"{"items":[{"kind":"quote_to_accept","ref_id":"00000000-0000-4000-8000-0000000000f2","work_order_id":null,"display_title":"Fixture quote without job"}],"coverage":{"returned":1,"total":1}}"#)
        case "my_signature_queue" where scenario == "work-pagination":
            return ok(#"{"items":[],"coverage":{"returned":0,"total":0}}"#)
        case "my_work_orders" where scenario == "work-pagination":
            let cursor = "00000000-0000-4000-8000-00000000d025"
            if let after = args["p_after"] as? String {
                guard after == cursor else { return (400, Data(#"{"message":"wrong page cursor"}"#.utf8)) }
                workPageLock.lock()
                workPageAttempts += 1
                let attempt = workPageAttempts
                workPageLock.unlock()
                if attempt == 1 {
                    return (400, Data(#"{"code":"fixture_read_error","message":"fixture next page failed","details":null,"hint":null}"#.utf8))
                }
                return ok("""
                {"rows":[{"work_order_id":"\(JobFixtures.workOrderId)","title":"Front brake service\(attempt > 2 ? " · refreshed" : "")",
                 "stage_states":{"execution":"recorded","completion":"absent"}}],"next_after":null,
                 "coverage":{"returned":1,"total_for_viewer":26}}
                """)
            }
            let rows = (1...25).map { index in
                ["work_order_id": String(format: "00000000-0000-4000-8000-00000000d%03d", index),
                 "title": "Finished fixture job \(index)", "stage_states": ["completion": "recorded", "accounting": "recorded"]] as [String: Any]
            }
            let page: [String: Any] = ["rows": rows, "next_after": cursor, "coverage": ["returned": 25, "total_for_viewer": 26]]
            return (200, try! JSONSerialization.data(withJSONObject: page))
        case "my_signature_queue": return ok(JobFixtures.signatureQueue)
        case "my_work_orders": return ok(JobFixtures.myWorkOrders)
        case "my_identity_read": return ok(JobFixtures.identity)
        case "work_order_statement_read":
            return ok(JobFixtures.statementVisitor
                .replacingOccurrences(of: #""payments":null,"balance":null"#, with: #""payments":\#(plantedAmount),"balance":\#(plantedAmount)"#)
                .replacingOccurrences(of: #""payments_total":null,"balance_due":null"#, with: #""payments_total":\#(plantedAmount),"balance_due":\#(plantedAmount)"#))
        case "get_vehicle_engagement" where scenario == "social-follow":
            guard (args["p_vehicle_id"] as? String)?.lowercased() == navigationVehicleId else {
                return (400, Data(#"{"message":"wrong fixture vehicle"}"#.utf8))
            }
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_FOLLOW_READ"] == "failure" {
                return (400, Data(#"{"message":"fixture follow read failed"}"#.utf8))
            }
            let follows = fixtureFollow(toggle: false)
            return ok("""
            {"following_count":\(follows ? 1 : 0),"is_following":\(follows),"comment_count":0,"contribution_count":0,"recent_comments":[]}
            """)
        default: return pending
        }
    }

    /// The provider's view of the open job: offer on the tool requirement, nothing to accept.
    private static var providerOffers: String {
        OfferFixtures.offersView(provider: true).replacingOccurrences(
            of: #"[{"action":"withdraw_offer","rpc":"withdraw_offer","args":{"p_offer_id":"\#(OfferFixtures.offerId)"}}]"#,
            with: #"[{"action":"offer","rpc":"offer_on_requirement","args":{"p_requirement_id":"\#(OfferFixtures.reqTool)"},"as":{"offer_kind":"individual","offer_rung":"self_claim"}}]"#)
    }

    private static func jobPath(_ id: String) -> String {
        switch scenario {
        case "provider-start":
            // The accepted technician before starting, with a readable scope hash so Mark the work done is offered.
            return PostJobFixtures.beforeStart.replacingOccurrences(
                of: #""completion":\{[^{}]*\}"#, with: #""completion":\#(CloseoutFixtures.completionStage(attested: false, accepted: false))"#,
                options: .regularExpression)
        case "privacy-job":
            return JobFixtures.jobPathWithLabels
                .replacingOccurrences(of: #""context":"client","slots":["customer"]"#, with: #""context":"visitor","slots":[]"#)
                .replacingOccurrences(of: #""intake":{"state":"recorded","#,
                                      with: #""intake":{"state":"recorded","customer_email":"\#(plantedEmail)","customer_phone":"\#(plantedPhone)","customer_full_name":"Planted Person","#)
                .replacingOccurrences(of: #""accounting":{"state":"absent","#,
                                      with: #""accounting":{"state":"partial","payment_amount":\#(plantedAmount),"balance_due":\#(plantedAmount),"#)
        default:
            return JobFixtures.jobPathWithLabels.replacingOccurrences(of: JobFixtures.workOrderId, with: id.isEmpty ? JobFixtures.workOrderId : id)
        }
    }

    // MARK: Writers (receipt-shaped answers)

    private static func writer(_ name: String, _ args: [String: Any]) -> (Int, Data) {
        if scenario == LiveBoardScaleFixtures.scenario, let board = LiveBoardScaleFixtures.respond(name) { return (200, board) }
        switch name {
        case "disconnect_assistant": return AgentFixtures.disconnect(args)
        case "set_photo_reading": return AgentFixtures.setPhotoReading(args)
        case "answer_whose_car" where scenario == WhoseCarFixtures.scenario: return ok(WhoseCarFixtures.answer(args) ?? "null")
        case "record_my_research_signals" where ResearchActivityFixtures.capturesPanels:
            return ResearchActivityFixtures.receive(args)
        case let marketName where ["market_pulse_live", "classified_ask_board"].contains(marketName)
            && ["browse-paging", "browse-paging-empty", "browse-paging-deep", "browse-paging-deep-visible", "browse-paging-fail-more", "browse-paging-auction-failure", "browse-paging-live-failed-deep", "browse-paging-live-failed-more", "browse-paging-ceiling", "browse-paging-partial-ceiling", "browse-paging-live-failed-ceiling"].contains(scenario):
            return browsePagingRead(name, args)
        case let marketName where ["market_pulse_live", "classified_ask_board"].contains(marketName)
            && ["browse-closing-refresh", "browse-clock-extended", "browse-clock-missing-then-extended", "browse-clock-freshness", "browse-clock-boundary", "browse-episode-gap", "browse-episode-retry-switch", "browse-episode-bid-change"].contains(scenario):
            return closingBrowseRead(name)
        case let marketName where ["market_pulse_live", "classified_ask_board"].contains(marketName)
            && (scenario.hasPrefix("browse-partial") || scenario == "browse-both-fail"):
            return browseRead(name)
        case "market_pulse_live" where scenario == "social-browse" && ProcessInfo.processInfo.environment["NUKE_FIXTURE_CLASSIFIED_SOCIAL"] == "1":
            return ok(#"{"auctions":[]}"#)
        case "classified_ask_board" where scenario == "social-browse" && ProcessInfo.processInfo.environment["NUKE_FIXTURE_CLASSIFIED_SOCIAL"] == "1":
            return ok("""
            {"population":{},"asks":[{"event_id":"fixture-classified-social","vehicle_id":"\(navigationVehicleId)",
              "source":"craigslist","url":"https://example.craigslist.org/cto/d/fixture/1234567890.html", "title":"Fixture classified",
              "ask":10000,"image":"https://fixture.nuke.invalid/cover.jpg"}]}
            """)
        case "market_pulse_live" where scenario == "social-browse":
            // The rail regression needs enough Browse content to scroll on either OS; other social fixtures stay unchanged.
            let scrollContext = ProcessInfo.processInfo.environment["NUKE_FIXTURE_RAIL_SCROLL_CONTEXT"] == "1" ? """
            ,["\(comparableVehicleId)",1974,"Fixture","Sedan",5000,"2099-11-27T12:00:00Z",
              "2026-11-27T10:00:00Z",null,"https://fixture.nuke.invalid/cover.jpg",false,
              "https://bringatrailer.com/listing/fixture-context/","Fixture Sedan",null,null,null,null,null]
            """ : ""
            // The reserved fixture URL renders the static fallback. This fixture
            // must not leave an infinite loading animation or make an external image request.
            return ok("""
            {"auctions":[["\(navigationVehicleId)",1973,"Fixture","Coupe",5000,"2099-11-27T12:00:00Z",
              "2026-11-27T10:00:00Z",null,"https://fixture.nuke.invalid/cover.jpg",false,
              "https://bringatrailer.com/listing/fixture/","Fixture Coupe",null,null,null,null,null]\(scrollContext)]}
            """)
        case "live_finish_estimates" where scenario == "social-browse" && args["p_vehicle_ids"] != nil:
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_EPISODE"] == "empty-legacy-leak" {
                return ok("""
                {"analogs":{"\(navigationVehicleId)":[{"title":"Wrong auction comparable","final":99000}]}}
                """)
            }
            browseReadLock.lock(); browseAnalogAttempts += 1; let attempt = browseAnalogAttempts; browseReadLock.unlock()
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_ANALOGS"] == "failure" && attempt == 1 {
                return (-1, Data())
            }
            return ok(#"{"analogs":{}}"#)
        case "live_finish_episode_estimates" where scenario == "social-browse":
            let request = (args["p_lots"] as? [[String: Any]])?.first
            guard (request?["vehicle_id"] as? String)?.lowercased() == navigationVehicleId,
                  request?["listing_url"] as? String == "https://bringatrailer.com/listing/fixture" else {
                return (400, Data(#"{"message":"wrong episode reference"}"#.utf8))
            }
            let mode = ProcessInfo.processInfo.environment["NUKE_FIXTURE_EPISODE"] ?? "empty"
            browseReadLock.lock(); browseEpisodeAttempts += 1; let attempt = browseEpisodeAttempts; browseReadLock.unlock()
            if (mode == "failure" || (mode == "empty" && ProcessInfo.processInfo.environment["NUKE_FIXTURE_ANALOGS"] == "failure")) && attempt == 1 {
                return (-1, Data())
            }
            guard mode == "present" || mode == "failure" || mode == "mismatch" || mode == "bid-mismatch" || mode == "stale-receipt" else { return ok(#"{"fresh":true,"rows":[]}"#) }
            let sourceBid = mode == "bid-mismatch" ? 5500 : 5000
            let sourceTime = Date().addingTimeInterval(mode == "stale-receipt" ? -3 * 3600 : 0)
            let listing = mode == "mismatch" ? "https://bringatrailer.com/listing/another" : "https://bringatrailer.com/listing/fixture"
            return ok("""
            {"fresh":true,"rows":[{"vehicle_id":"\(navigationVehicleId)","listing_url":"\(listing)",
            "auction_event_id":"00000000-0000-4000-8000-00000000c201","estimate":7200,"low":6000,"high":9000,
            "grade":"A","coverage":0.8,"sentence":"Fixture measured range","estimated_at":"\(ISO8601DateFormatter().string(from: sourceTime))",
            "bid_at_estimate":\(sourceBid),"comps_through":"2026-11-20","model":32,
            "analogs":[{"title":"Fixture comparable","url":"https://bringatrailer.com/listing/comparable","final":7000,"outcome":"reserve not met"}]}]}
            """)
        case "live_finish_episode_estimates" where scenario == "browse-episode-gap":
            let request = (args["p_lots"] as? [[String: Any]])?.first
            guard (request?["vehicle_id"] as? String)?.lowercased() == "00000000-0000-4000-8000-000000000002",
                  request?["listing_url"] as? String == "https://bringatrailer.com/listing/fixture" else {
                return (400, Data(#"{"message":"wrong episode reference"}"#.utf8))
            }
            browseReadLock.withLock {
                if episodeSheetRead == nil {
                    episodeSheetRead = .now
                    browseLiveAttempts = 1
                }
            }
            return ok("""
            {"fresh":true,"rows":[{"vehicle_id":"00000000-0000-4000-8000-000000000002",
            "listing_url":"https://bringatrailer.com/listing/fixture","auction_event_id":"00000000-0000-4000-8000-00000000c201",
            "estimate":7200,"low":6000,"high":9000,"estimated_at":"\(ISO8601DateFormatter().string(from: Date()))","bid_at_estimate":5000,"model":32,"analogs":[]}]}
            """)
        case "live_finish_episode_estimates" where scenario == "browse-episode-bid-change":
            let request = (args["p_lots"] as? [[String: Any]])?.first
            guard (request?["vehicle_id"] as? String)?.lowercased() == "00000000-0000-4000-8000-000000000002",
                  request?["listing_url"] as? String == "https://bringatrailer.com/listing/fixture" else {
                return (400, Data(#"{"message":"wrong episode reference"}"#.utf8))
            }
            browseReadLock.lock(); browseEpisodeAttempts += 1; let attempt = browseEpisodeAttempts; browseReadLock.unlock()
            let estimate = attempt == 1 ? 7200 : 8100
            let bid = attempt == 1 ? 5000 : 5500
            return ok("""
            {"fresh":true,"rows":[{"vehicle_id":"00000000-0000-4000-8000-000000000002",
            "listing_url":"https://bringatrailer.com/listing/fixture","auction_event_id":"00000000-0000-4000-8000-00000000c201",
            "estimate":\(estimate),"low":6000,"high":9000,"estimated_at":"\(ISO8601DateFormatter().string(from: Date()))",
            "bid_at_estimate":\(bid),"model":32,"analogs":[]}]}
            """)
        case "live_finish_episode_estimates" where scenario == "browse-episode-retry-switch":
            let request = (args["p_lots"] as? [[String: Any]])?.first
            guard (request?["vehicle_id"] as? String)?.lowercased() == "00000000-0000-4000-8000-000000000002",
                  let listing = request?["listing_url"] as? String,
                  ["https://bringatrailer.com/listing/old-episode", "https://bringatrailer.com/listing/new-episode"].contains(listing) else {
                return (400, Data(#"{"message":"wrong episode reference"}"#.utf8))
            }
            let old = listing.hasSuffix("old-episode")
            if old {
                browseReadLock.lock(); browseEpisodeAttempts += 1; let attempt = browseEpisodeAttempts; browseReadLock.unlock()
                if attempt == 1 { return (-1, Data()) }
            }
            let estimate = old ? 7200 : 8100
            let title = old ? "Old listing comparable" : "New listing comparable"
            let response = ok("""
            {"fresh":true,"rows":[{"vehicle_id":"00000000-0000-4000-8000-000000000002",
            "listing_url":"\(listing)","auction_event_id":"00000000-0000-4000-8000-00000000c201",
            "estimate":\(estimate),"low":6000,"high":9000,"estimated_at":"\(ISO8601DateFormatter().string(from: Date()))","bid_at_estimate":5000,"model":32,
            "analogs":[{"title":"\(title)","final":7000}]}]}
            """)
            // -2 delivers asynchronously, allowing a board refresh while the old retry is in flight.
            return old ? (-2, response.1) : response
        case "record_interaction" where scenario == "social-browse" && args["p_kind"] as? String == "comment":
            switch ProcessInfo.processInfo.environment["NUKE_FIXTURE_DISCUSSION_POST"] {
            case "refused": return ok(#"{"ok":false,"error":"not_authorized"}"#)
            case "uncertain": return ok(#"{"ok":true,"kind":"comment"}"#)
            default: return ok(#"{"ok":true,"kind":"comment","comment_id":"00000000-0000-4000-8000-00000000b202"}"#)
            }
        case "confirm_work_sessions_bulk" where scenario == "day-review":
            return ok(String((args["p_session_ids"] as? [String])?.count ?? 0))
        case "confirm_work_session" where scenario == "day-review":
            return ok(#"{"ok":false,"error":"not_authorized"}"#)
        case "confirm_work_session" where scenario == "financial-qualification":
            let id = (args["p_session_id"] as? String ?? "").lowercased()
            if id.hasSuffix("f004") { return ok(#"{"ok":false,"error":"not_authorized"}"#) }
            if id.hasSuffix("f005") { return ok("{}") }
            if id.hasSuffix("f006") { return ok(#"{"ok":"#) }
            if id.hasSuffix("f007") { return (-1, Data()) } // finite transport failure below
            return ok(#"{"ok":true,"session_id":"\#(id)","confirmed":true}"#)
        case "post_work_request": return ok(PostJobFixtures.posted)
        case "accept_work_order_quote": return ok(JobFixtures.acceptReceipt)
        case "offer_on_requirement": return ok(OfferFixtures.offerReceipt)
        case "accept_offer": return ok(#"{"accepted":true,"payment_authorized":false}"#)
        case "start_work":
            return ok(#"{"start_id":"s1","work_order_id":"\#(args["p_work_order_id"] as? String ?? "")","started_at":"2026-10-21T16:00:00Z","duplicate":false,"payment_authorized":false}"#)
        case "attest_work_completion":
            return ok(#"{"completion_id":"\#(CloseoutFixtures.completionId)","completion_hash":"\#(CloseoutFixtures.completionHash)","duplicate":false,"payment_authorized":false}"#)
        case "request_contact": return ok(ContactFixtures.sendReceipt)
        case "respond_contact_request" where scenario == "inbox-terms" || scenario == "inbox-revised":
            if args["p_id"] as? String == ReviewFixtures.requestID, let accept = args["p_accept"] as? Bool {
                ReviewFixtures.respond(accept: accept)
            }
            return ok(#"{"request_id":"\#(ReviewFixtures.requestID)","status":"\#(ReviewFixtures.requestStatus)"}"#)
        case "respond_contact_request": return ok(#"{"request_id":"\#(args["p_id"] as? String ?? "")","status":"accepted"}"#)
        case "post_contact_message" where scenario == "guest-request":
            ContactFixtures.replyToGuest(args["p_body"] as? String ?? "")
            return ok(#"{"message_id":"r0","created_at":"2026-12-30T15:00:00Z"}"#)
        case "post_contact_message": return ok(#"{"message_id":"m3","created_at":"2026-10-19T09:10:00Z"}"#)
        case "publish_work_order":
            return ok(#"{"work_order_id":"\#(args["p_work_order_id"] as? String ?? "")","visibility":"\#(args["p_visibility"] as? String ?? "")","providers_notified":false,"payment_authorized":false}"#)
        case "claim_organization": return ok(ParityFixtures.claimed)
        case "create_supplier_invite": return ok(ParityFixtures.invite)
        case "market_pulse_live" where ["social-follow", "saved-vehicles"].contains(scenario):
            // Use the static fallback instead of an endlessly loading fixture image.
            return ok("""
            {"auctions":[["\(navigationVehicleId)",1973,"Fixture","Coupe",5000,"2099-11-27T12:00:00Z",
              "2026-11-27T10:00:00Z",null,"https://fixture.nuke.invalid/cover.jpg",false,
              "https://bringatrailer.com/listing/fixture/","Fixture Coupe",null,null,null,null,null]]}
            """)
        case "record_interaction" where scenario == "social-follow" && args["p_kind"] as? String == "follow":
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_FOLLOW_WRITE"] == "refused" {
                return ok(#"{"ok":false,"error":"not_authorized"}"#)
            }
            let follows = fixtureFollow(toggle: true)
            if ProcessInfo.processInfo.environment["NUKE_FIXTURE_FOLLOW_WRITE"] == "uncertain" {
                return ok(#"{"ok":true,"kind":"follow"}"#)
            }
            return ok("""
            {"ok":true,"kind":"follow","following":\(follows)}
            """)
        default: return ok("{}")
        }
    }

    // MARK: Tables (PostgREST selects)

    private static func table(_ name: String) -> (Int, Data) {
        if let result = CardProductionFixtures.reply(name, [:]) { return result }
        switch name {
        case "card_frame_zones" where CardImprintFixtures.enabled: return ok(CardImprintFixtures.zone)
        case "card_frame_zones" where ProcessInfo.processInfo.environment["NUKE_FIXTURE_CARD_CLAIMS"] == "1":
            return ok(CardClaimsFixtures.zones)
        // No rows: the card prints its built-in copy of the five state marks (CardStateMarks.builtIn).
        case "card_state_marks": return ok("[]")
        case "vehicle_sale_history" where scenario == "financial-qualification",
             "vehicle_timeline_events" where scenario == "financial-qualification":
            return ok(InvestmentEvidenceFixtures.saleEvents)
        case "receipt_vehicle_links" where scenario.hasPrefix("receipt-") || scenario == "financial-qualification":
            return ok(ReceiptDepthFixtures.links)
        case "vehicles" where scenario == "day-review":
            return ok(#"""
            [
              {"id":"00000000-0000-4000-8000-00000000d201","year":1977,"make":"Chevrolet","model":"Blazer"},
              {"id":"00000000-0000-4000-8000-00000000d202","year":1967,"make":"Pontiac","model":"Firebird"}
            ]
            """#)
        case "work_sessions" where scenario == "day-review":
            return ok(#"""
            [
              {"id":"00000000-0000-4000-8000-00000000d001","vehicle_id":"00000000-0000-4000-8000-00000000d201","session_date":"2026-10-27","duration_minutes":75},
              {"id":"00000000-0000-4000-8000-00000000d002","vehicle_id":"00000000-0000-4000-8000-00000000d201","session_date":"2026-10-26","duration_minutes":95},
              {"id":"00000000-0000-4000-8000-00000000d003","vehicle_id":"00000000-0000-4000-8000-00000000d201","session_date":"2026-10-25","duration_minutes":115},
              {"id":"00000000-0000-4000-8000-00000000d004","vehicle_id":"00000000-0000-4000-8000-00000000d202","session_date":"2026-10-24","duration_minutes":135}
            ]
            """#)
        case "vehicle_images" where scenario == "day-review": return ok("[]")
        case "vehicles" where scenario == "garage-cards": return ok(GarageCardFixtures.metadata)
        case "vehicle_images" where scenario == "garage-cards": return ok("[]")
        case "vehicles" where ["working-concept-published", "working-concept-withdrawn", "working-concept-text", "navigation-garage", "source-inspection", "receipt-depth", "receipt-withdrawn", "receipt-session-denied", "receipt-session-error", "financial-qualification", "financial-evidence-withheld"].contains(scenario):
            return ok("""
            [{"id":"\(navigationVehicleId)","year":1973,"make":"Fixture","model":"Coupe","vin":"TEST1234567",
              "trim":null,"primary_image_url":null,"image_count":0}]
            """)
        case "vehicle_images" where scenario == "source-inspection":
            return ok(#"[{"id":"00000000-0000-4000-8000-00000000e001","image_url":"https://fixture.nuke.invalid/photo.png","auto_suggested_vehicle_id":null,"auto_suggestion_reasons":null}]"#)
        case "vehicle_images" where scenario == "navigation-garage": return ok("[]")
        case "vehicle_images_public" where ["navigation-garage", "source-inspection", "receipt-depth", "receipt-withdrawn", "receipt-session-denied", "receipt-session-error", "financial-qualification", "financial-evidence-withheld"].contains(scenario): return ok("[]")
        case "vehicle_images": return ok(persona == .client ? PostJobFixtures.photos : "[]")
        case "profiles": return ok(ParityFixtures.ownRow)
        case "tool_requirement_key_map": return ok(ParityFixtures.toolKeys)
        default: return ok("[]")
        }
    }
}

/// Every request on the fixture session lands here; nothing is forwarded.
final class FixtureURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    static func body(of request: URLRequest) -> Data? {
        if let b = request.httpBody { return b }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    override func startLoading() {
        var request = self.request
        if ProcessInfo.processInfo.environment["NUKE_FIXTURE_GUEST"] == "1", let body = Self.body(of: request) {
            request.httpBody = body  // a stream reads once
        }
        if ProcessInfo.processInfo.environment["NUKE_FIXTURE_GUEST"] == "1", LibraryPhotoGuard.namesAPhoto(request.url, request.httpBody) {
            // This session has no LibraryPhotoGuard on purpose: the test must see a path that forgot to ask.
            FixtureBackend.log.record(rpc: "LIBRARY PHOTO NAMED", args: ["path": request.url?.path ?? ""])
        }
        PhotoDaysWire.observe(request, body: request.httpBody)  // Photo days sends nothing (a guest's body is read above)
        if FixtureBackend.scenario == "source-inspection",
           ProcessInfo.processInfo.environment["NUKE_FIXTURE_SESSION_PORTRAIT"] == "1",
           request.url == FixtureBackend.baseURL.appendingPathComponent("photo.png") {
            deliver(status: 200, data: CardImprintFixtures.artBytes, contentType: "image/png")
            return
        }
        if ["research-photo", "garage-cards"].contains(FixtureBackend.scenario),
           request.url == ResearchPhotoFixtures.assetURL {
            deliver(status: 200, data: ResearchPhotoFixtures.png, contentType: "image/png")
            return
        }
        if let png = AgentFixtures.png(request.url) {
            deliver(status: 200, data: png, contentType: "image/png")
            return
        }
        if let (bytes, mime) = WorkingConceptFixtures.asset(request.url) {
            deliver(status: 200, data: bytes, contentType: mime)
            return
        }
        if let png = CarChatFixtures.picture(request.url) {
            deliver(status: 200, data: png, contentType: "image/png")
            return
        }
        if let pdf = CarChatFixtures.file(request.url) {
            deliver(status: 200, data: pdf, contentType: "application/pdf")
            return
        }
        let (status, data) = FixtureBackend.respond(request)
        if request.url?.lastPathComponent == "market_pulse_live_houses",
           ProcessInfo.processInfo.environment["NUKE_FIXTURE_HOUSES"] == "slow" {
            // Off the loading thread: a sleep here would hold the first board back too.
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) { [self] in deliver(status: status, data: data) }
            return
        }
        if status == -1 {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        if status == -2 {
            DispatchQueue.global().asyncAfter(deadline: .now() + 27) { [self] in deliver(status: 200, data: data) }
            return
        }
        deliver(status: status, data: data)
    }

    private func deliver(status: Int, data: Data, contentType: String = "application/json") {
        let response = HTTPURLResponse(url: request.url ?? FixtureBackend.baseURL, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// No Keychain in fixture runs: the session lives and dies with the process.
final class FixtureAuthStorage: AuthLocalStorage, @unchecked Sendable {
    private var store: [String: Data] = [:]
    private let lock = NSLock()
    func store(key: String, value: Data) throws { lock.lock(); store[key] = value; lock.unlock() }
    func retrieve(key: String) throws -> Data? { lock.lock(); defer { lock.unlock() }; return store[key] }
    func remove(key: String) throws { lock.lock(); store[key] = nil; lock.unlock() }
}

/// Writer calls in order, as JSON lines, observable by the overlay the UI tests read.
final class FixtureWriteLog: ObservableObject, @unchecked Sendable {
    @MainActor @Published private(set) var text = ""
    private let lock = NSLock()
    private var lines: [String] = []

    func record(rpc: String, args: [String: Any]) {
        let entry: [String: Any] = ["rpc": rpc, "args": args]
        guard let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        lock.lock(); lines.append(line); let joined = lines.joined(separator: "\n"); lock.unlock()
        Task { @MainActor in self.text = joined }
    }
}

final class FixtureReelProgress: ObservableObject, @unchecked Sendable {
    @MainActor @Published private(set) var text = "none"
    func record(_ value: String) { Task { @MainActor in text = value } }
}

/// Latches once the auction clock sheet has shown "Status unavailable", so a UI test can still tell that the
/// sheet showed it after the sheet has moved on to the recovered clock.
final class FixtureClockUnavailable: ObservableObject, @unchecked Sendable {
    @MainActor @Published private(set) var served = false
    func record() { Task { @MainActor in served = true } }
}

/// A one-point element carrying the writer log; invisible, but in the accessibility tree.
struct FixtureWriteLogOverlay: View {
    @ObservedObject var log = FixtureBackend.log
    @ObservedObject var reel = FixtureBackend.reelProgress

    var body: some View {
        Text(" ")
            .font(.system(size: 1))
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityLabel(log.text.isEmpty ? "no writes" : log.text)
            .accessibilityIdentifier("fixture.writes")
            .overlay {
                if ProcessInfo.processInfo.environment["NUKE_FIXTURE_REEL_DELAY"] == "1" {
                    Text(" ").font(.system(size: 1)).frame(width: 1, height: 1)
                        .accessibilityLabel(reel.text).accessibilityIdentifier("fixture.reel-progress")
                }
            }
            .allowsHitTesting(false)
            .overlay {
                if FixtureBackend.scenario == "browse-clock-missing-then-extended" {
                    FixtureClockUnavailableMarker(board: FixtureBackend.clockUnavailable)
                }
            }
    }
}

private struct FixtureClockUnavailableMarker: View {
    @ObservedObject var board: FixtureClockUnavailable
    var body: some View {
        Color.clear.frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityLabel(board.served ? "clock unavailable shown" : "clock unavailable not shown")
            .accessibilityIdentifier("fixture.clock-unavailable")
    }
}
#endif

/// The listing's claims on a printed card (NUKE_FIXTURE_CARD_CLAIMS=1): every feed car's face carries a seller, a title
/// past the four specs a battle frame prints, and a cylinder count, cited to one eBay listing; and the seller's rule row.
enum CardClaimsFixtures {
    static func faces(_ ids: [String]) -> String {
        "[" + ids.map { id in
            """
            {"vehicle_id":"\(id)","frame_key":"battle","frame_name":"Battle","frame_rule":"fixture",
             "headline_value":"1969","headline_label":"YR","headline_basis":"vehicles.year","horsepower":null,"torque":null,
             "stats":[{"label":"Engine","value":"5.7L","field":"engine_size","basis":"record"},
                      {"label":"Trans","value":"Manual","field":"transmission","basis":"record"},
                      {"label":"Drive","value":"RWD","field":"drivetrain","basis":"record"},
                      {"label":"Miles","value":"90,330","field":"mileage","basis":"record"},
                      {"label":"Title","value":"clean","field":"title_status","basis":"listing"}],
             "trim":null,"body":null,"photos":0,"seen":1,"vin_present":false,"vin_confidence":null,"card_no":null,
             "card_total":null,"cylinders":8,"condition":null,"engine_text":null,"title_status":"clean","fuel":null,
             "interior":null,"claim_observation_id":"00000000-0000-4000-8000-00000000c1a1",
             "claim_url":"https://www.ebay.com/itm/100000000001","claim_at":"2026-12-03T10:00:00+00:00",
             "claim_trust":0.5,"seller_type":"dealer"}
            """
        }.joined(separator: ",") + "]"
    }

    static let zones = """
    [{"frame_key":"*","zone_key":"seller","ord":15,"school_element":"Trainer / owner line",
      "conversion":"Who the listing says sells the car, in the seller's words.",
      "reader":"vehicle_card_face.seller_type","reasoning":"The listing's own statement of who is selling."}]
    """
}

#if DEBUG
/// The data pane's groups for the fixture car: live-shaped answers of vehicle_graph_edges, cohort_sellers and
/// vehicle_cohort_field_coverage (sampled from a 1972 Porsche 914, renamed to the fixture's cohort).
enum DataGroupFixtures {
    static func edges(_ vehicleId: String?) -> String {
        guard vehicleId?.lowercased() == FixtureBackend.navigationVehicleId else {
            return #"{"sources":[],"events":[],"organizations":[],"owners":{"n":0,"current_n":0,"verified_n":0},"contributors":{"n":0,"comments":0,"top":[]}}"#
        }
        return #"""
        {"sources":[{"source_id":"00000000-0000-4000-8000-0000000005a1","slug":"bat","name":"Bring a Trailer","kind":"specification","n":8,"latest":"2026-09-29T17:00:00+00:00"},
        {"source_id":"00000000-0000-4000-8000-0000000005a1","slug":"bat","name":"Bring a Trailer","kind":"listing","n":1,"latest":"2026-09-29T17:00:00+00:00"},
        {"source_id":"00000000-0000-4000-8000-0000000005a2","slug":"classic-driver","name":"Classic Driver","kind":"listing","n":3,"latest":"2026-06-02T12:00:00+00:00"},
        {"source_id":"00000000-0000-4000-8000-0000000005a3","slug":"owner","name":"Owner testimony","kind":"testimony","n":2,"latest":"2026-10-31T12:00:00+00:00"}],
        "events":[{"event_type":"auction_listed","n":2,"first_at":"2026-06-02","last_at":"2026-09-22"},{"event_type":"auction_reserve_not_met","n":1,"first_at":"2026-09-29","last_at":"2026-09-29"},{"event_type":"mileage_reading","n":1,"first_at":"2026-09-22","last_at":"2026-09-22"}],
        "organizations":[{"id":"00000000-0000-4000-8000-0000000006a1","name":"Bring a Trailer","logo_url":null,"slug":"bat","relationship_type":"consigner","status":"active","sale_date":null,"sale_price":null}],
        "owners":{"n":2,"current_n":1,"verified_n":1},
        "contributors":{"n":50,"comments":116,"top":[{"username":"fixture_dudley","n":10,"latest":"2026-09-29T16:40:00+00:00"},{"username":"fixture_chef","n":7,"latest":"2026-09-29T16:10:00+00:00"},{"username":"fixture_rally","n":4,"latest":"2026-09-28T12:00:00+00:00"}]}}
        """#
    }

    static let sellers = #"""
    [{"organization_id":"00000000-0000-4000-8000-0000000006a1","name":"Bring a Trailer","logo_url":null,"relationship_type":"consigner","vehicles":26,"sold":15,"median_price":18000},
    {"organization_id":"00000000-0000-4000-8000-0000000006a1","name":"Bring a Trailer","logo_url":null,"relationship_type":"sold_by","vehicles":5,"sold":5,"median_price":20750},
    {"organization_id":"00000000-0000-4000-8000-0000000006a2","name":"Fixture Collection","logo_url":null,"relationship_type":"sold_by","vehicles":5,"sold":3,"median_price":86500},
    {"organization_id":"00000000-0000-4000-8000-0000000006a3","name":"Fixture Auctions","logo_url":null,"relationship_type":"consigner","vehicles":4,"sold":3,"median_price":17600},
    {"organization_id":"00000000-0000-4000-8000-0000000006a4","name":"Fixture Marketplace","logo_url":null,"relationship_type":"consigner","vehicles":3,"sold":0,"median_price":null},
    {"organization_id":"00000000-0000-4000-8000-0000000006a5","name":"Fixture Garage","logo_url":null,"relationship_type":"sold_by","vehicles":2,"sold":1,"median_price":50000}]
    """#

    static let coverage = #"{"population":103,"vin_recorded":44,"vin_from_photo":0,"year_sourced":0,"title_recorded":7,"year_conf_median":50,"source_mix":[{"source":"bat","n":51},{"source":"classic-driver","n":14},{"source":"barnfinds","n":9},{"source":"mecum","n":6},{"source":"facebook-marketplace","n":5},{"source":"craigslist","n":3}]}"#
}
#endif
