#if DEBUG
import CryptoKit
import UIKit

enum WorkingConceptFixtures {
    static let revision = "00000000-0000-4000-8000-00000000e157"
    static let zipVehicle = "00000000-0000-4000-8000-000000001984"

    static func admits(_ vehicle: String?, _ revisionID: String?) -> Bool {
        guard revisionID?.lowercased() == revision else { return false }
        switch FixtureBackend.scenario {
        case "working-concept-published": return vehicle?.lowercased() == FixtureBackend.navigationVehicleId
        case "zip-search-controls": return vehicle?.lowercased() == zipVehicle
        case "zip-area-empty": return vehicle?.lowercased() == "00000000-0000-4000-8000-000000000103"
        default: return false
        }
    }

    private static let png = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 64)).pngData { context in
        UIColor.darkGray.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 96, height: 64))
    }
    private static let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 220, height: 300)).pdfData { context in
        context.beginPage()
        ("Fixture printed cover" as NSString).draw(at: CGPoint(x: 16, y: 16), withAttributes: nil)
        context.beginPage(withBounds: CGRect(x: 0, y: 0, width: 440, height: 300), pageInfo: [:])
        ("Fixture engineering spread" as NSString).draw(at: CGPoint(x: 16, y: 16), withAttributes: nil)
    }

    static func manifest(_ params: [String: Any]) -> Data {
        guard admits(params["p_vehicle_id"] as? String, params["p_revision_id"] as? String) else { return Data("[]".utf8) }
        let rows: [[String: Any]] = ["exterior", "diagram", "booklet"].map { role in
            let (bytes, mime) = media(role)
            return ["role": role, "sha256": SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
                    "byte_count": bytes.count, "content_type": mime]
        }
        return (try? JSONSerialization.data(withJSONObject: rows)) ?? Data("[]".utf8)
    }

    static func asset(_ url: URL?) -> (Data, String)? {
        guard let url, url.host == "nuke.ag", url.path == "/api/working-concept-media",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              admits(items.first(where: { $0.name == "vehicle_id" })?.value, items.first(where: { $0.name == "revision_id" })?.value),
              let role = items.first(where: { $0.name == "role" })?.value,
              ["exterior", "diagram", "booklet"].contains(role) else { return nil }
        return media(role)
    }

    private static func media(_ role: String) -> (Data, String) {
        role == "booklet" ? (pdf, "application/pdf") : (png, "image/png")
    }
}
#endif
