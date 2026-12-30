// AccountPathFixtures.swift: the ways into an account without a server. The samples are the contracts' own: what
// my_account_paths and find_auction_name returned for their fixture people (test_account_paths.sql and
// test_account_auction_names.sql, throwaway Postgres, 2026-12-30). Unit tests decode them. UI runs (NUKE_FIXTURE_PATHS)
// move from the first to what the third holds as the app answers.

#if DEBUG
import Foundation

enum AccountPathFixtures {
    /// Nothing answered yet.
    static let new = #"""
{"as_of": "2026-12-30T20:11:48.063619+00:00", "next": "car", "paths": [
  {"path": "car", "name": "Cars", "asks": "Which car is yours?", "gives": "Its own page: record, photos and what cars like it sell for", "open": true, "state": "off", "since": null, "last_at": null, "count": null, "counts": "cars", "needs": null, "has": []},
  {"path": "auction_name", "name": "Auction name", "asks": "Which auction name is yours?", "gives": "The lots you listed and won, your bids and your comments at Bring a Trailer, cars_and_bids and pcarmarket", "open": true, "state": "off", "since": null, "last_at": null, "count": null, "counts": "lots", "needs": null, "has": []},
  {"path": "photos", "name": "Photos", "asks": "Which photos show your cars?", "gives": "Each photo on its car, on the day it was taken", "open": true, "state": "off", "since": null, "last_at": null, "count": null, "counts": "photos", "needs": "car", "has": []},
  {"path": "assistant", "name": "Assistant", "asks": "Do you use Claude or ChatGPT?", "gives": "It reads your cars and files what you tell it", "open": true, "state": "off", "since": null, "last_at": null, "count": null, "counts": null, "needs": null, "has": []}]}
"""#

    /// A name that was not accepted: the question is back, and the name is still listed.
    static let refused = #"""
{"as_of": "2026-12-30T20:11:48.44905+00:00", "next": "auction_name", "paths": [
  {"path": "car", "name": "Cars", "asks": "Which car is yours?", "gives": "Its own page: record, photos and what cars like it sell for", "open": true, "state": "on", "since": "2026-12-30T20:11:48.140763+00:00", "last_at": "2026-12-30T20:11:48.140763+00:00", "count": 1, "counts": "cars", "needs": null, "has": [{"id": "2c9b4d80-0a70-4a82-b533-68cc2edf7792", "name": "1972 BMW 2002", "since": "2026-12-30T20:11:48.140763+00:00", "state": "on", "detail": "Private page"}]},
  {"path": "auction_name", "name": "Auction name", "asks": "Which auction name is yours?", "gives": "The lots you listed and won, your bids and your comments at Bring a Trailer, cars_and_bids and pcarmarket", "open": true, "state": "off", "since": null, "last_at": null, "count": null, "counts": "lots", "needs": null, "has": [{"id": "20000000-0000-4000-8000-000000000601", "name": "RoadsterRon", "since": "2026-12-30T20:11:48.225772+00:00", "state": "refused", "detail": "Bring a Trailer"}]},
  {"path": "photos", "name": "Photos", "asks": "Which photos show your cars?", "gives": "Each photo on its car, on the day it was taken", "open": true, "state": "on", "since": "2026-12-01T10:00:00+00:00", "last_at": "2026-12-01T21:30:00+00:00", "count": 2, "counts": "photos", "needs": "car", "has": []},
  {"path": "assistant", "name": "Assistant", "asks": "Do you use Claude or ChatGPT?", "gives": "It reads your cars and files what you tell it", "open": true, "state": "passed", "since": null, "last_at": null, "count": null, "counts": null, "needs": null, "has": []},
  {"path": "shop", "name": "Shop", "asks": "Which shop do you work for?", "gives": "Its jobs, and your part in them", "open": false, "state": "waiting", "since": "2026-01-01T00:00:00+00:00", "last_at": null, "count": null, "counts": null, "needs": null, "has": [{"id": "20000000-0000-4000-8000-000000000801", "name": "Corner Garage", "since": "2026-01-01T00:00:00+00:00", "state": "waiting", "detail": "owner"}, {"id": "20000000-0000-4000-8000-000000000802", "name": "Old Shop", "since": "2020-01-01T00:00:00+00:00", "state": "left", "detail": "employee"}]}]}
"""#

    /// A car, a name that waits, two photos, an assistant, a shop that has not answered and one it left.
    static let full = #"""
{"as_of": "2026-12-30T20:11:48.332111+00:00", "next": null, "paths": [
  {"path": "car", "name": "Cars", "asks": "Which car is yours?", "gives": "Its own page: record, photos and what cars like it sell for", "open": true, "state": "on", "since": "2026-12-30T20:11:48.140763+00:00", "last_at": "2026-12-30T20:11:48.140763+00:00", "count": 1, "counts": "cars", "needs": null, "has": [{"id": "2c9b4d80-0a70-4a82-b533-68cc2edf7792", "name": "1972 BMW 2002", "since": "2026-12-30T20:11:48.140763+00:00", "state": "on", "detail": "Private page"}]},
  {"path": "auction_name", "name": "Auction name", "asks": "Which auction name is yours?", "gives": "The lots you listed and won, your bids and your comments at Bring a Trailer, cars_and_bids and pcarmarket", "open": true, "state": "waiting", "since": "2026-12-30T20:11:48.225772+00:00", "last_at": null, "count": 3, "counts": "lots", "needs": null, "has": [{"id": "20000000-0000-4000-8000-000000000601", "name": "RoadsterRon", "since": "2026-12-30T20:11:48.225772+00:00", "state": "waiting", "detail": "Bring a Trailer"}]},
  {"path": "photos", "name": "Photos", "asks": "Which photos show your cars?", "gives": "Each photo on its car, on the day it was taken", "open": true, "state": "on", "since": "2026-12-01T10:00:00+00:00", "last_at": "2026-12-01T21:30:00+00:00", "count": 2, "counts": "photos", "needs": "car", "has": []},
  {"path": "assistant", "name": "Assistant", "asks": "Do you use Claude or ChatGPT?", "gives": "It reads your cars and files what you tell it", "open": true, "state": "on", "since": "2026-12-01T00:00:00+00:00", "last_at": "2026-12-29T08:00:00+00:00", "count": null, "counts": null, "needs": null, "has": [{"id": "db5c4f7dcb2f009f122188d724fa2b6a9a5044e28e7197bbfa28862974bf96a0", "name": "Claude", "since": "2026-12-01T00:00:00+00:00", "state": "on", "detail": null}]},
  {"path": "shop", "name": "Shop", "asks": "Which shop do you work for?", "gives": "Its jobs, and your part in them", "open": false, "state": "waiting", "since": "2026-01-01T00:00:00+00:00", "last_at": null, "count": null, "counts": null, "needs": null, "has": [{"id": "20000000-0000-4000-8000-000000000801", "name": "Corner Garage", "since": "2026-01-01T00:00:00+00:00", "state": "waiting", "detail": "owner"}, {"id": "20000000-0000-4000-8000-000000000802", "name": "Old Shop", "since": "2020-01-01T00:00:00+00:00", "state": "left", "detail": "employee"}]}]}
"""#

    /// The same account after its assistant's access ran out.
    static let ended = #"""
{"as_of": "2026-12-30T20:11:48.388214+00:00", "next": "assistant", "paths": [
  {"path": "car", "name": "Cars", "asks": "Which car is yours?", "gives": "Its own page: record, photos and what cars like it sell for", "open": true, "state": "on", "since": "2026-12-30T20:11:48.140763+00:00", "last_at": "2026-12-30T20:11:48.140763+00:00", "count": 1, "counts": "cars", "needs": null, "has": [{"id": "2c9b4d80-0a70-4a82-b533-68cc2edf7792", "name": "1972 BMW 2002", "since": "2026-12-30T20:11:48.140763+00:00", "state": "on", "detail": "Private page"}]},
  {"path": "auction_name", "name": "Auction name", "asks": "Which auction name is yours?", "gives": "The lots you listed and won, your bids and your comments at Bring a Trailer, cars_and_bids and pcarmarket", "open": true, "state": "waiting", "since": "2026-12-30T20:11:48.225772+00:00", "last_at": null, "count": 3, "counts": "lots", "needs": null, "has": [{"id": "20000000-0000-4000-8000-000000000601", "name": "RoadsterRon", "since": "2026-12-30T20:11:48.225772+00:00", "state": "waiting", "detail": "Bring a Trailer"}]},
  {"path": "photos", "name": "Photos", "asks": "Which photos show your cars?", "gives": "Each photo on its car, on the day it was taken", "open": true, "state": "on", "since": "2026-12-01T10:00:00+00:00", "last_at": "2026-12-01T21:30:00+00:00", "count": 2, "counts": "photos", "needs": "car", "has": []},
  {"path": "assistant", "name": "Assistant", "asks": "Your assistant's access ran out. Connect it again?", "gives": "It reads your cars and files what you tell it", "open": true, "state": "stopped", "since": null, "last_at": null, "count": null, "counts": null, "needs": null, "has": [{"id": "db5c4f7dcb2f009f122188d724fa2b6a9a5044e28e7197bbfa28862974bf96a0", "name": "Claude", "since": "2026-12-01T00:00:00+00:00", "state": "ended", "detail": null}]},
  {"path": "shop", "name": "Shop", "asks": "Which shop do you work for?", "gives": "Its jobs, and your part in them", "open": false, "state": "waiting", "since": "2026-01-01T00:00:00+00:00", "last_at": null, "count": null, "counts": null, "needs": null, "has": [{"id": "20000000-0000-4000-8000-000000000801", "name": "Corner Garage", "since": "2026-01-01T00:00:00+00:00", "state": "waiting", "detail": "owner"}, {"id": "20000000-0000-4000-8000-000000000802", "name": "Old Shop", "since": "2020-01-01T00:00:00+00:00", "state": "left", "detail": "employee"}]}]}
"""#

    static let names = #"""
{"as_of": "2026-12-30T20:11:49.337817+00:00", "name": "roadsterron", "names": [
  {"id": "20000000-0000-4000-8000-000000000601", "house": "bat", "house_name": "Bring a Trailer", "handle": "RoadsterRon", "exact": true, "listed": 2, "sold": 1, "won": 1, "posts": 4, "more": false, "yours": null, "taken": false},
  {"id": "20000000-0000-4000-8000-000000000603", "house": "cars_and_bids", "house_name": "cars_and_bids", "handle": "RoadsterRon", "exact": true, "listed": 0, "sold": 0, "won": 0, "posts": 0, "more": false, "yours": null, "taken": false},
  {"id": "20000000-0000-4000-8000-000000000604", "house": "bat", "house_name": "Bring a Trailer", "handle": "roadsterron_66", "exact": false, "listed": 0, "sold": 0, "won": 0, "posts": 5000, "more": true, "yours": null, "taken": false}]}
"""#

    // MARK: UI runs

    /// "new" an account with nothing · "ended" one whose assistant's access ran out · "down" the reader fails.
    /// Not set: a server without the reader.
    private static let mode = ProcessInfo.processInfo.environment["NUKE_FIXTURE_PATHS"]
    private static let lock = NSLock()
    private static var ways = list(mode == "ended" ? ended : new)

    static func reply(_ name: String, _ args: [String: Any]) -> (Int, Data)? {
        guard mode != nil else { return nil }
        switch name {
        case "my_account_paths" where mode == "down": return (500, Data(#"{"message":"fixture: the reader is down"}"#.utf8))
        case "my_account_paths": break
        case "pass_account_path":
            lock.withLock { change(args["p_path"] as? String) { $0["state"] = "passed" } }
        case "request_external_identity_claim":
            landed("auction_name")
            return (200, Data(#""20000000-0000-4000-8000-000000000701""#.utf8))
        case "withdraw_external_identity_claim":
            lock.withLock { replace("auction_name", from: new) }
            return (200, Data("true".utf8))
        case "find_auction_name":
            let asked = (args["p_text"] as? String ?? "").lowercased()
            let found = asked.count > 2 && "roadsterron".hasPrefix(asked)
            return (200, Data((found ? names : #"{"name": null, "names": []}"#).utf8))
        default: return nil
        }
        return (200, lock.withLock { document() })
    }

    /// Something came in by this way: it stands as in `full`.
    static func landed(_ path: String) { lock.withLock { replace(path, from: full) } }

    private static func list(_ sample: String) -> [[String: Any]] {
        ((try? JSONSerialization.jsonObject(with: Data(sample.utf8))) as? [String: Any])?["paths"] as? [[String: Any]] ?? []
    }
    private static func change(_ path: String?, _ edit: (inout [String: Any]) -> Void) {
        if let i = ways.firstIndex(where: { $0["path"] as? String == path }) { edit(&ways[i]) }
    }
    private static func replace(_ path: String, from sample: String) {
        if let way = list(sample).first(where: { $0["path"] as? String == path }) { change(path) { $0 = way } }
    }
    /// The server's rule for what to ask next: what stopped, then the first open way with nothing whose need is met.
    private static func document() -> Data {
        let on = Set(ways.filter { $0["state"] as? String == "on" }.compactMap { $0["path"] as? String })
        let ask = ways.filter { $0["open"] as? Bool == true && (($0["needs"] as? String).map(on.contains) ?? true) }
        let next = ask.first { $0["state"] as? String == "stopped" } ?? ask.first { $0["state"] as? String == "off" }
        return (try? JSONSerialization.data(withJSONObject: ["next": next?["path"] ?? NSNull(), "paths": ways])) ?? Data()
    }
}
#endif
