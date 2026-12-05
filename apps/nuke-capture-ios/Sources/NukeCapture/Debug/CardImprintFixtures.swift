#if DEBUG
import Foundation

/// Dated real card inputs from the workbench, with an explicitly simulated physical issue.
enum CardImprintFixtures {
    static let enabled = ProcessInfo.processInfo.environment["NUKE_FIXTURE_IMPRINT"] == "1"
    static let issuedCopy = UUID(uuidString: "00000000-0000-4000-8000-00000000f021")!
    static let sample = TradingCardFixtures.car("stages")

    static var requestedCopy: UUID? {
        guard enabled, let value = ProcessInfo.processInfo.environment["NUKE_FIXTURE_PRINT_COPY"] else { return nil }
        return UUID(uuidString: value)
    }

    static func receipt(_ args: [String: Any]) -> (Int, Data) {
        guard args["p_design_key"] as? String == CardImprintRequest.design,
              let key = args["p_frame_key"] as? String, TradingCardFrame(rawValue: key) != nil else { return (200, Data("[]".utf8)) }
        var row: [String: Any] = ["design_key": CardImprintRequest.design, "frame_key": key, "issuer_mark": "NUKE",
                                  "publication_year": 2026, "rights_holder": "NUKE LTD",
                                  "design_source_url": "https://example.invalid/design", "rights_url": "https://example.invalid/terms"]
        if key == "stages", args["p_vehicle_id"] as? String == sample.print.item.vehicleId?.uuidString.lowercased(),
           args["p_copy_id"] as? String == issuedCopy.uuidString.lowercased() {
            row.merge(["copy_id": issuedCopy.uuidString, "edition_name": "Fixture printing", "edition_code": "E1",
                       "set_code": "F", "first_edition": true, "run_code": "A", "serial_no": 7, "run_size": 25,
                       "issued_on": "2026-12-04", "issue_source_url": "https://example.invalid/issue/7"]) { _, value in value }
        }
        return (200, (try? JSONSerialization.data(withJSONObject: [row])) ?? Data("[]".utf8))
    }

    static let zone = #"[{"frame_key":"*","zone_key":"imprint","ord":25,"school_element":"Publisher imprint","conversion":"Publisher credit for this frame.","reader":"card_print_credit","reasoning":"The issuer receipt identifies one physical copy."}]"#
}
#endif
