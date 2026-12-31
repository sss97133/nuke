#if DEBUG
import Foundation

/// vehicle_place_states as it answers for a car whose two rocker panels were replaced and whose floor was not. Ids and days are invented; the
/// pictures are drawn by CarChatFixtures.
enum PlaceFixtures {
    static var isOn: Bool { ProcessInfo.processInfo.environment["NUKE_FIXTURE_PLACES"] == "1" }
    static func image(_ n: Int) -> String { "00000000-0000-4000-8000-00000000b" + String(format: "%03d", n) }
    private static func photo(_ n: Int) -> String { #""image_id":"\#(image(n))","image_url":"https://fixture.nuke.invalid/chat-photo-\#(n).png""# }
    private static func shot(_ n: Int, _ day: String, _ state: String, bought: String? = nil) -> String {
        let part = bought.map { #","part":{"item_id":"00000000-0000-4000-8000-00000000c101","description":"Rocker Panel, Outer","bought_on":"\#($0)"}"# } ?? ""
        return "{\(photo(n))," + #""day":"\#(day)","state_key":"k","state":"\#(state)"\#(part)}"#
    }
    /// Days as (day, photographs to open), oldest first.
    private static func state(_ label: String, fitted: Bool, _ days: [(String, [Int])]) -> String {
        let rows = days.map { day, photos in #"{"day":"\#(day)","photos":\#(photos.count),"observation_ids":[],"sample":[\#(photos.map { "{\(photo($0))}" }.joined(separator: ","))]}"# }
        return #"{"state_key":"k","state":"\#(label)","fitted":\#(fitted),"first_day":"\#(days[0].0)","last_day":"\#(days[days.count - 1].0)","#
            + #""photos":\#(days.reduce(0) { $0 + $1.1.count }),"days":[\#(rows.joined(separator: ","))]}"#
    }
    private static func place(_ key: String, _ name: String, _ side: String, replaced: String?, pair: String, _ states: [String]) -> String {
        #"{"place_key":"\#(key)","place":"\#(name)","side":"\#(side)","system_key":"body","replaced_on":\#(replaced.map { "\"\($0)\"" } ?? "null"),"pair":\#(pair),"states":[\#(states.joined(separator: ","))]}"#
    }
    private static let rust = "Rust-Through/Perforation", newPanel = "Body Panel Replaced"

    static let body = #"{"version":1,"vehicle_id":"00000000-0000-4000-8000-00000000c001","limitation":"Read from photographs.","places":["# + [
        place("exterior.rocker", "Rocker Panel", "driver", replaced: "2021-07-23",
              pair: #"{"before":\#(shot(1, "2021-07-18", rust)),"after":\#(shot(2, "2021-07-23", newPanel, bought: "2021-04-29"))}"#,
              [state(rust, fitted: false, [("2021-04-12", [3]), ("2021-07-18", [1])]), state("Metal Pitting", fitted: false, [("2021-07-18", [1])]), state(newPanel, fitted: true, [("2021-07-23", [2])])]),
        // rust photographed again three years after the new panel
        place("exterior.rocker", "Rocker Panel", "passenger", replaced: "2021-08-23",
              pair: #"{"before":\#(shot(5, "2021-08-20", rust)),"after":\#(shot(6, "2021-08-24", newPanel, bought: "2021-04-29"))}"#,
              [state(rust, fitted: false, [("2021-08-20", [5]), ("2024-05-03", [7])]), state(newPanel, fitted: true, [("2021-08-23", [6]), ("2021-08-24", [6])])]),
        place("interior.floor", "Floor", "driver", replaced: nil, pair: "null",
              [state("Surface Rust", fitted: false, [("2021-07-18", [8])]), state(rust, fitted: false, [("2021-06-12", [9]), ("2021-07-18", [8, 3])])])
    ].joined(separator: ",") + "]}"
}
#endif
