#if DEBUG
import Foundation

enum ResearchActivityFixtures {
    static func read(_ name: String, args: [String: Any]) -> (Int, Data) {
        guard let account = FixtureBackend.userId else {
            return (403, Data(#"{"code":"42501","message":"Sign in required"}"#.utf8))
        }
        let scenario = FixtureBackend.scenario
        let returnedAccount = scenario == "research-wrong-account" ? FixtureBackend.providerId : account
        let window = #""account_id":"\#(returnedAccount)","window_start":"2026-11-04T12:00:00Z","window_end":"2026-12-04T12:00:00Z""#
        let activity = #""event_count":4,"active_days":1,"impressions":1,"opens":1,"photo_views":1,"dwell_events":1,"dwell_ms":45000,"other_events":0,"last_at":"2026-12-03T15:02:00Z""#
        if name == "get_my_research_activity" {
            if scenario == "research-empty" {
                return (200, Data(#"{\#(window),"total_topics":0,"topics":[]}"#.utf8))
            }
            return (200, Data(#"{\#(window),"total_topics":1,"topics":[{"make":"Fixture","model":"Coupe","vehicle_count":1,\#(activity)}]}"#.utf8))
        }
        guard args["p_make"] as? String == "Fixture", args["p_model"] as? String == "Coupe" else {
            return (200, Data(#"{\#(window),"total_vehicles":0,"vehicles":[]}"#.utf8))
        }
        return (200, Data("""
        {\(window),"total_vehicles":1,"vehicles":[{"vehicle_id":"\(FixtureBackend.navigationVehicleId)","title":"1973 Fixture Coupe",
        \(activity),"recent_events":[{"kind":"photo","at":"2026-12-03T15:02:00Z","client":"ios","surface":"explore_browse"},
        {"kind":"open_profile","at":"2026-12-03T15:01:00Z","client":"web","surface":"vehicle_profile"},
        {"kind":"dwell","at":"2026-12-03T15:00:45Z","client":"ios","surface":"explore_browse"},
        {"kind":"impression","at":"2026-12-03T15:00:00Z","client":"ios","surface":"explore_browse"}]}]}
        """.utf8))
    }
}
#endif
