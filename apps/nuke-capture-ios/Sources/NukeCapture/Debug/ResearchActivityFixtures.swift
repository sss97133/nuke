#if DEBUG
import Foundation

enum ResearchActivityFixtures {
    static var capturesPanels: Bool {
        FixtureBackend.isActive && ProcessInfo.processInfo.environment["NUKE_FIXTURE_RESEARCH_PANELS"] == "1"
    }

    private static let lock = NSLock()
    private static var latestPanel: [String: [String: Any]] = [:]

    /// In-process UI fixture transport. The personal reader below can display only a
    /// panel the same account has actually opened during this fixture launch.
    static func receive(_ args: [String: Any]) -> (Int, Data) {
        guard let account = FixtureBackend.userId,
              (args["p_capture_user_id"] as? String)?.lowercased() == account.lowercased(),
              let events = args["p_events"] as? [[String: Any]] else { return (403, Data()) }
        if var panel = events.last(where: { ($0["kind"] as? String) == "zone_panel_open" }) {
            panel["client"] = "ios"
            panel["surface"] = "explore_browse"
            panel["rule_frame_key"] = "*"
            panel["destination"] = "panel"
            lock.lock(); latestPanel[account] = panel; lock.unlock()
        }
        return (200, Data(#"{"ok":true,"received":\#(events.count),"accepted":\#(events.count),"skipped":0,"skipped_ids":[]}"#.utf8))
    }

    private static func capturedRead(_ name: String, account: String) -> (Int, Data) {
        lock.lock(); let panel = latestPanel[account]; lock.unlock()
        let now = Date.now
        var result: [String: Any] = ["account_id": account, "window_start": now.addingTimeInterval(-30 * 86_400).formatted(.iso8601),
                                     "window_end": now.formatted(.iso8601)]
        let details = name == "get_my_research_activity_detail"
        var rows: [[String: Any]] = []
        if let panel, let vehicle = panel["vehicle_id"], let at = panel["at"] {
            var row: [String: Any] = ["make": "Fixture", "model": "Coupe", "vehicle_count": 1,
                                      "event_count": 1, "active_days": 1, "impressions": 0, "opens": 0,
                                      "photo_views": 0, "dwell_events": 0, "dwell_ms": 0, "zone_panels": 1, "other_events": 1, "last_at": at]
            if let zone = panel["zone_key"] {
                result["panel_focus"] = [["zone_key": zone, "event_count": 1, "vehicle_count": 1, "topic_count": 1,
                                          "active_days": 1, "latest_vehicle_id": vehicle, "latest_vehicle_title": "Fixture vehicle"]]
            }
            if details {
                row["vehicle_id"] = vehicle; row["title"] = "Fixture vehicle"; row["recent_events"] = [panel]
            }
            rows = [row]
        }
        result[details ? "total_vehicles" : "total_topics"] = rows.count
        result[details ? "vehicles" : "topics"] = rows
        return (200, (try? JSONSerialization.data(withJSONObject: result)) ?? Data())
    }

    static func read(_ name: String, args: [String: Any]) -> (Int, Data) {
        guard let account = FixtureBackend.userId else {
            return (403, Data(#"{"code":"42501","message":"Sign in required"}"#.utf8))
        }
        if capturesPanels { return capturedRead(name, account: account) }
        let scenario = FixtureBackend.scenario
        let returnedAccount = scenario == "research-wrong-account" ? FixtureBackend.providerId : account
        let window = #""account_id":"\#(returnedAccount)","window_start":"2026-11-04T12:00:00Z","window_end":"2026-12-04T12:00:00Z""#
        let hasWork = scenario == "research-work"
        let metrics = #""event_count":\#(hasWork ? 5 : 4),"active_days":1,"impressions":1,"opens":1,"photo_views":1,"dwell_events":1,"dwell_ms":45000,"zone_panels":\#(hasWork ? 1 : 0),"other_events":\#(hasWork ? 1 : 0),"last_at":"\#(hasWork ? "2026-12-03T15:03:00Z" : "2026-12-03T15:02:00Z")""#
        let fields = hasWork ? #"[{"zone_key":"seller","event_count":1,"vehicle_count":1,"topic_count":1,"active_days":1,"latest_vehicle_id":"\#(FixtureBackend.navigationVehicleId)","latest_vehicle_title":"1973 Fixture Coupe"}]"# : "[]"
        if name == "get_my_research_activity" {
            if scenario == "research-empty" {
                return (200, Data(#"{\#(window),"total_topics":0,"topics":[]}"#.utf8))
            }
            return (200, Data(#"{\#(window),"panel_focus":\#(fields),"total_topics":1,"topics":[{"make":"Fixture","model":"Coupe","vehicle_count":1,\#(metrics)}]}"#.utf8))
        }
        guard args["p_make"] as? String == "Fixture", args["p_model"] as? String == "Coupe" else {
            return (200, Data(#"{\#(window),"total_vehicles":0,"vehicles":[]}"#.utf8))
        }
        let workEvidence = hasWork ? work : "null"
        let panelEvent = hasWork ? #"{"kind":"zone_panel_open","at":"2026-12-03T15:03:00Z","client":"ios","frame_key":"battle","zone_key":"seller","datum_key":"seller_type","destination":"panel"},"# : ""
        return (200, Data("""
        {\(window),"panel_focus":\(fields),"work_evidence":\(workEvidence),"total_vehicles":1,"vehicles":[{"vehicle_id":"\(FixtureBackend.navigationVehicleId)","title":"1973 Fixture Coupe",
        \(metrics),"recent_events":[\(panelEvent){"kind":"photo","at":"2026-12-03T15:02:00Z","client":"ios","surface":"explore_browse"},
        {"kind":"open_profile","at":"2026-12-03T15:01:00Z","client":"web","surface":"vehicle_profile"},
        {"kind":"dwell","at":"2026-12-03T15:00:45Z","client":"ios","surface":"explore_browse"},
        {"kind":"impression","at":"2026-12-03T15:00:00Z","client":"ios","surface":"explore_browse"}]}]}
        """.utf8))
    }
    static var work: String {
        let shared = #""vehicle_id":"\#(FixtureBackend.navigationVehicleId)","work_order_id":"00000000-0000-4000-8000-00000000e901","operation_id":"00000000-0000-4000-8000-00000000e902","line_number":3,"strength":"corroborating","viewer_is_performer":true,"public_job":true,"demonstrated_on":"2023-04-18""#
        return """
        {"total_witnesses":2,"witnesses":[
          {\(shared),"specification_id":"00000000-0000-4000-8000-00000000e903","kind":"reported_performed_spec","direction":"for","process_key":"welding.mig","material_key":"mild_steel","capabilities":["welding_mig"],"compared_performed":[]},
          {\(shared),"specification_id":"00000000-0000-4000-8000-00000000e904","kind":"requested_spec_conflict","direction":"against","process_key":"welding.tig","material_key":"stainless_steel","capabilities":["welding_tig"],"compared_performed":[{"specification_id":"00000000-0000-4000-8000-00000000e903","process_key":"welding.mig","material_key":"mild_steel","process_relation":"different","material_relation":"different"}]}]}
        """
    }

}
#endif
