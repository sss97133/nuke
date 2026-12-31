import XCTest
@testable import NukeCapture

final class BrowseCardArtTests: XCTestCase {
    private let bat = "https://bringatrailer.com/wp-content/uploads/car.jpg"
    private let cover = "https://example.invalid/cover.jpg"

    func testUnavailablePagePreservesSourceAndPosition() {
        let missing = "http://[unknown"
        XCTAssertNil(CardArtGate.photoURL(missing))
        XCTAssertEqual(CardArtGate.orderedURLs(lead: nil, cover: cover,
            gallery: [" ", missing, missing, bat], limit: 3), [cover, missing, bat])
    }

    func testWidthOnlyVariantAndSafePassthrough() {
        let wanted = URL(string: bat + "?w=1080")
        XCTAssertEqual(CardArtGate.photoURL(bat + "?w=470&h=318&crop=1"), wanted)
        XCTAssertEqual(CardArtGate.photoURL(bat), wanted)
        XCTAssertEqual(CardArtGate.photoURL(bat + "?w=470&h=318&crop=1", width: 600), URL(string: bat + "?w=600"))
        XCTAssertEqual(CardArtGate.photoURL(bat + "?w=320"), wanted)
        for url in [
            bat + "?w=470&signature=private",
            "https://notbringatrailer.com/car.jpg?w=470&h=318&crop=1",
            "https://example.invalid/storage/v1/object/sign/vehicle-photos/car.jpg?token=test",
            "https://example.invalid/car.jpg?resize=cover"
        ] {
            XCTAssertEqual(CardArtGate.photoURL(url)?.absoluteString, url)
        }
        let base = "https://example.invalid/storage/v1/"
        let path = "public/vehicle-photos/car.jpg"
        let thumb = base + "render/image/" + path + "?width=1080&quality=85&resize=contain"
        XCTAssertEqual(CardArtGate.photoURL(base + "object/" + path)?.absoluteString, thumb)
        XCTAssertEqual(CardArtGate.photoURL(base + "render/image/" + path + "?height=64&resize=cover")?.absoluteString, thumb)
        XCTAssertNil(CardArtGate.photoURL(nil))
        XCTAssertNil(CardArtGate.photoURL(""))
    }

    func testEntireDeliveredPhotoFitsTheActualOpening() throws {
        for size in [CGSize(width: 1080, height: 720), CGSize(width: 720, height: 1280),
                     CGSize(width: 1280, height: 280), CGSize(width: 160, height: 120)] {
            // Square, wide, narrow and asymmetrically inset (bevel and plate).
            for opening in [CGRect(x: 0, y: 0, width: 290, height: 290),
                            CGRect(x: 0, y: 0, width: 320, height: 128),
                            CGRect(x: 0, y: 0, width: 156, height: 220),
                            CGRect(x: 12, y: 12, width: 295, height: 176)] {
                let rect = try XCTUnwrap(CardArtGate.placement(pixels: size, in: opening))
                XCTAssertTrue(opening.insetBy(dx: -0.001, dy: -0.001).contains(rect))
                XCTAssertEqual(rect.midX, opening.midX, accuracy: 0.001)
                XCTAssertEqual(rect.midY, opening.midY, accuracy: 0.001)
                XCTAssertEqual(rect.width / rect.height, size.width / size.height, accuracy: 0.001)
                XCTAssertEqual(rect.width / size.width, min(1, opening.width / size.width, opening.height / size.height),
                               accuracy: 0.001)
            }
        }
        XCTAssertNil(CardArtGate.placement(pixels: .zero, in: CGRect(x: 0, y: 0, width: 10, height: 20)))
        XCTAssertNil(CardArtGate.placement(pixels: CGSize(width: 10, height: 20), in: .zero))
    }

    func testRankingUsesDeliveredResolutionAndRejectsBrokenGeometry() {
        func frame(_ x: Double, _ end: Double, _ view: CardArtGate.View) -> CardArtGate.Frame {
            .init(id: nil, image_url: nil, bbox: .init(x1: x, y1: 0.35, x2: end, y2: 0.65),
                  pixel_width: 4000, pixel_height: 3000, people_present: false, view_class: view, shot_type: .wholeVehicle)
        }
        // A tiny subject on a large original should not beat a detailed, whole side view.
        let small = frame(0.39, 0.61, .frontThreeQuarter)
        let whole = frame(0.08, 0.92, .side)
        XCTAssertEqual(CardArtGate.choose([small, whole])?.index, 1)
        XCTAssertNil(CardArtGate.choose([frame(0.8, 0.2, .front), frame(.nan, 0.9, .rear)]))
        XCTAssertNil(CardArtGate.choose([whole], windowAspect: 0))
        XCTAssertTrue(CardArtGate.matchesMeasurement(whole, pixels: CGSize(width: 1080, height: 809)))
        XCTAssertFalse(CardArtGate.matchesMeasurement(whole, pixels: CGSize(width: 1080, height: 1080)))
        XCTAssertFalse(CardArtGate.matchesMeasurement(whole, pixels: CGSize(width: 320, height: 240)))
        XCTAssertFalse(CardArtGate.matchesMeasurement(whole, pixels: CGSize(width: 810, height: 1080)))
    }

    func testPromotedPhotoIsOneRealPageAndKeepsItsOwnSource() throws {
        let rows = try JSONDecoder().decode([ExploreCardReads.Row].self, from: Data("""
        [
          {"image_url":"\(bat)?w=470&h=318&crop=1","source":"bat_import"},
          {"image_url":"\(cover)","source":"ebay_motors"},
          {"image_url":"https://example.invalid/secret","is_sensitive":true},
          {"image_url":"https://example.invalid/unknown","shot_type":"future"},
          {"image_url":"https://example.invalid/whole","people_present":false,"shot_type":"whole_vehicle",
           "pixel_width":1600,"pixel_height":900,"bbox":{"x1":0.1,"y1":0.25,"x2":0.9,"y2":0.75}}
        ]
        """.utf8))
        let scope = BrowseCardArt.Scope(item: "one", vehicle: nil, viewer: nil, cover: cover)
        let lead = bat + "?w=470&h=318&crop=1"
        let before = BrowseCardArt(scope: scope, lead: lead)
        let ready = BrowseCardArt(scope: scope, lead: lead, rows: rows)
        XCTAssertEqual(before.urls, [lead, cover])
        XCTAssertEqual(ready.urls, [lead, cover, "https://example.invalid/whole", "https://example.invalid/unknown"])
        XCTAssertEqual(ready.source(at: 0), "Photo via Bring a Trailer · listing unconfirmed")
        XCTAssertEqual(ready.source(at: 1), "Photo via eBay Motors · listing unconfirmed")
        XCTAssertNil(ready.source(at: 4))
        let ordinary = BrowseCardArt(scope: scope, lead: nil, rows: rows)
        XCTAssertEqual(ordinary.urls.first, cover)
        XCTAssertEqual(ordinary.urls[1], "https://example.invalid/whole")
        XCTAssertNil(ordinary.source(at: 0))
        XCTAssertEqual(CardArtGate.orderedURLs(lead: lead, cover: bat, gallery: [bat, cover, "more"], limit: 2), [lead, cover])
    }

    func testReusedCardRequiresSameVehicleCoverAndAuthenticatedViewer() {
        let scope = BrowseCardArt.Scope(item: "one", vehicle: nil, viewer: "a", cover: cover)
        XCTAssertTrue(scope.matches(scope, authenticatedViewer: "a"))
        XCTAssertFalse(scope.matches(scope, authenticatedViewer: nil))
        XCTAssertFalse(scope.matches(scope, authenticatedViewer: "b"))
        XCTAssertFalse(scope.matches(.init(item: "two", vehicle: nil, viewer: "a", cover: cover), authenticatedViewer: "a"))
        XCTAssertFalse(scope.matches(.init(item: "one", vehicle: UUID(), viewer: "a", cover: cover), authenticatedViewer: "a"))
        XCTAssertFalse(scope.matches(.init(item: "one", vehicle: nil, viewer: "a", cover: bat), authenticatedViewer: "a"))
    }
}
