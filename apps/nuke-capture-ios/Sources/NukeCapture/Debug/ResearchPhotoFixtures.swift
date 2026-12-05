#if DEBUG
import Foundation

/// The account history and pixels are synthetic. The keyed vehicle and image also exist in the public gallery.
enum ResearchPhotoFixtures {
    static let vehicle = "38a5c41b-e7c5-4b41-a189-faa99017e29a"
    static let image = "07501462-e72f-4473-b2e4-4d6694308dbd"
    // The optional manual simulator exercise uses this precise image's registered public source.
    static let publicImageURL = "https://bringatrailer.com/wp-content/uploads/2019/12/1978_ford_bronco_15797254255ef66e7dff9f98764d1978_ford_bronco_1579725424dff9f98764da67f12c3b-c80c-46cc-af3b-131b4715a4c4-PcKx98.jpg"
    static var usesPublicImage: Bool { mode == "public-image" }
    static let assetURL = URL(string: "https://fixture.nuke.invalid/research-image.png")!
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
    private static let lock = NSLock()
    private static var didResolveImage = false
    private static var mode: String? { ProcessInfo.processInfo.environment["NUKE_FIXTURE_RESEARCH_PHOTO_STATE"] }

    static func imageRow(_ url: URL) -> (Int, Data) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.contains(URLQueryItem(name: "vehicle_id", value: "eq." + vehicle)),
              items.contains(URLQueryItem(name: "id", value: "eq." + image)),
              items.contains(URLQueryItem(name: "vehicle_image_gallery_eligible", value: "eq.true")),
              FixtureBackend.userId == FixtureBackend.clientId else { return (200, Data("[]".utf8)) }
        lock.withLock { didResolveImage = true }
        if mode == "gallery-withdrawn" { return (200, Data("[]".utf8)) }
        let sourceURL = usesPublicImage ? publicImageURL : assetURL.absoluteString
        return (200, Data(#"[{"id":"\#(image)","image_url":"\#(sourceURL)"}]"#.utf8))
    }

    static func read(_ name: String, args: [String: Any]) -> (Int, Data) {
        guard let viewer = FixtureBackend.userId else { return (403, Data()) }
        let window = #""account_id":"\#(viewer)","window_start":"2026-11-05T12:00:00Z","window_end":"2026-12-05T12:00:00Z""#
        let hasImage = viewer == FixtureBackend.clientId && !(lock.withLock { didResolveImage } && mode == "receipt-withdrawn")
        let metrics = #""event_count":\#(hasImage ? 3 : 1),"active_days":1,"impressions":0,"opens":0,"photo_views":\#(hasImage ? 3 : 1),"photo_opens":\#(hasImage ? 2 : 0),"distinct_photos":\#(hasImage ? 1 : 0),"dwell_events":0,"dwell_ms":0,"other_events":0,"last_at":"2026-12-03T15:00:00Z""#
        if name == "get_my_research_activity" {
            let rows = viewer == FixtureBackend.clientId ? #"[{"make":"Ford","model":"Bronco","vehicle_count":1,\#(metrics)}]"# : "[]"
            return (200, Data(#"{\#(window),"total_topics":\#(rows == "[]" ? 0 : 1),"topics":\#(rows)}"#.utf8))
        }
        guard args["p_make"] as? String == "Ford", args["p_model"] as? String == "Bronco", viewer == FixtureBackend.clientId else {
            return (200, Data(#"{\#(window),"total_vehicles":0,"vehicles":[]}"#.utf8))
        }
        let photos = hasImage ? #"[{"image_id":"\#(image)","opens":2,"last_at":"2026-12-03T15:00:00Z"}]"# : "[]"
        let latest = hasImage ? #"{"kind":"photo_open","at":"2026-12-03T15:00:00Z","client":"web","image_id":"\#(image)"},"# : ""
        return (200, Data(#"{\#(window),"total_vehicles":1,"vehicles":[{"title":"1978 Ford Bronco","vehicle_id":"\#(vehicle)",\#(metrics),"photos":\#(photos),"recent_events":[\#(latest){"kind":"photo","at":"2026-12-03T14:00:00Z","client":"ios"}]}]}"#.utf8))
    }
}
#endif
