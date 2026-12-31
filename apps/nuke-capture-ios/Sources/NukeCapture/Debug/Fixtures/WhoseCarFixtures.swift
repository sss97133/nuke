// WhoseCarFixtures.swift: "Whose car was it?" without a server. The shapes are the contract's own: what my_signature_queue
// and answer_whose_car returned for its made-up person (test_whose_car_question.sql, throwaway Postgres, 2026-12-31).
// Unit tests decode them. A UI run (scenario "whose-car") is answered from the three cars below, one after the other.

#if DEBUG
import Foundation

enum WhoseCarFixtures {
    static let scenario = "whose-car"

    private static func question(_ n: Int, _ car: String, _ from: String, _ until: String, _ sessions: Int, missing: String = "owner",
                                 onFile: String = "[]") -> String {
        // A run on a desk can show a real public photo; without one the card draws its empty state.
        let photo = ProcessInfo.processInfo.environment["NUKE_FIXTURE_CAR_PHOTO"].map { "\"\($0)\"" } ?? "null"
        return """
        {"from": "\(from)", "kind": "whose_car", "sign": {"rpc": "answer_whose_car",
          "binds": ["your own word on whose car it was on the days you worked on it"],
          "args_hint": {"p_from": "\(from)", "p_until": "\(until)", "p_vehicle_id": "\(id(n))"},
          "does_not_bind": ["title", "the car's ownership record", "payment"]}, "photo": \(photo), "until": "\(until)",
         "ref_id": "\(id(n))", "missing": "\(missing)", "on_file": \(onFile), "sessions": \(sessions), "vehicle_label": {"text": "\(car)"}}
        """
    }

    static func id(_ n: Int) -> String { "00000000-0000-4000-8000-0000000000a\(n)" }

    static let cars = [
        question(1, "1969 Ford Bronco", "2024-03-01", "2025-04-26", 54, onFile: #"[{"as": "owner", "name": "Fixture Motors"}]"#),
        question(2, "1985 Toyota Pickup", "2023-01-06", "2023-01-30", 5, missing: "arrival"),
        question(3, "1932 Ford Roadster", "2025-05-05", "2025-05-05", 1),
    ]
    private static let sessions = [54, 5, 1]

    static func queue(_ questions: [String]? = nil, cars open: Int = 3) -> String {
        """
        {"as_of": "2026-12-31T08:21:00+00:00", "viewer": {"context": "self"}, "items": [],
         "coverage": {"returned": 0, "total": 0, "limit": 250, "kinds": ["work_session"]},
         "questions": {"cars": \(open), "sessions": 60, "items": [\((questions ?? cars).joined(separator: ","))]}}
        """
    }

    /// The next car after an answer; the same one again when an answer is taken back.
    static func reply(car n: Int, whose: String) -> String {
        let back = whose == "take_back", at = n - 1
        let next = back ? cars[at] : (n < cars.count ? cars[n] : "null")
        return """
        {"next": \(next), "settled": \(back || whose == "unknown" ? 0 : sessions[at]), "sessions": \(sessions[at]),
         "cars_left": \(cars.count - n + (back ? 1 : 0)), "vehicle_id": "\(id(n))", "sessions_left": 0}
        """
    }

    static func answer(_ args: [String: Any]) -> String? {
        guard let car = args["p_vehicle_id"] as? String, let whose = args["p_whose"] as? String,
              let n = (1...cars.count).first(where: { id($0) == car }) else { return nil }
        return reply(car: n, whose: whose)
    }
}
#endif
