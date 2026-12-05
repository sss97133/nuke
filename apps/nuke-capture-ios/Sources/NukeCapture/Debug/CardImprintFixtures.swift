#if DEBUG
import UIKit
import CryptoKit

/// Dated real card inputs from the workbench, with an explicitly simulated physical issue.
enum CardImprintFixtures {
    static let artworkURL = URL(string: "https://example.invalid/issued-face.png")!
    // A fixed specimen for visual and integrity tests. Its contents never read
    // the live vehicle, bid, clock or image feed.
    static let artBytes: Data = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let bounds = CGRect(x: 0, y: 0, width: 252, height: 352)
        return UIGraphicsImageRenderer(size: bounds.size, format: format).pngData { context in
            UIColor(white: 0.10, alpha: 1).setFill()
            context.fill(bounds)
            UIColor(white: 0.92, alpha: 1).setFill()
            context.fill(bounds.insetBy(dx: 9, dy: 9))
            let title: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 27), .foregroundColor: UIColor.black]
            let info: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: 13, weight: .medium), .foregroundColor: UIColor.black]
            ("NUKE" as NSString).draw(at: CGPoint(x: 22, y: 23), withAttributes: title)
            ("Print specimen" as NSString).draw(at: CGPoint(x: 22, y: 162), withAttributes: title)
            ("Fixture printing · December 2026" as NSString).draw(at: CGPoint(x: 22, y: 306), withAttributes: info)
        }
    }()
    static let artFile: URL = {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fixture-issued-face.png")
        try? artBytes.write(to: file, options: .atomic)
        return file
    }()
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
            let mismatch = ProcessInfo.processInfo.environment["NUKE_FIXTURE_CHANGED_PRINT"] == "1"
            row["artwork_url"] = artworkURL.absoluteString
            row["artwork_sha256"] = mismatch ? String(repeating: "0", count: 64) :
                SHA256.hash(data: artBytes).map { String(format: "%02x", $0) }.joined()
            row.merge(["copy_id": issuedCopy.uuidString, "edition_name": "Fixture printing", "edition_code": "E1",
                       "set_code": "F", "first_edition": true, "run_code": "A", "serial_no": 7, "run_size": 25,
                       "issued_on": "2026-12-04", "issue_source_url": "https://example.invalid/issue/7"]) { _, value in value }
        }
        return (200, (try? JSONSerialization.data(withJSONObject: [row])) ?? Data("[]".utf8))
    }

    static let zone = #"[{"frame_key":"*","zone_key":"imprint","ord":25,"school_element":"Publisher imprint","conversion":"Publisher credit for this frame.","reader":"card_print_credit","reasoning":"The issuer receipt identifies one physical copy."}]"#
}
#endif
