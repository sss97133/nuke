import XCTest
@testable import NukeCapture

/// The Browse card's load path: photos are asked for at card size, and a decode is shared by everyone who asks.
final class BrowseCardLoadTests: XCTestCase {
    func testCarsAndBidsThumbnailUsesTheListingPhotoWidth() {
        let full = "https://media.carsandbids.com/cdn-cgi/image/width=2080,quality=70/a/photos/test.jpg"
        XCTAssertEqual(NukeImage.thumb(full, width: 240)?.absoluteString, full.replacingOccurrences(of: "2080", with: "300"))
        XCTAssertEqual(NukeImage.thumb(full, width: 600)?.absoluteString, full.replacingOccurrences(of: "2080", with: "600"))
        XCTAssertEqual(NukeImage.thumb(full, width: 1200)?.absoluteString, full)
        for url in [full + "?signed=keep", full + "#crop", full.replacingOccurrences(of: "2080", with: "542"),
                    full.replacingOccurrences(of: ".com/", with: ".com.example.test/")] {
            XCTAssertEqual(NukeImage.thumb(url, width: 240)?.absoluteString, url)
        }
    }

    func testBastaPhotosAreAskedForAtCardWidth() {
        XCTAssertEqual(NukeImage.thumb("https://assets.basta.app/accounts/a/images/b", width: 1080)?.absoluteString,
                       "https://assets.basta.app/accounts/a/images/b?width=1080")
        // A host that only looks like Basta, and a URL that already carries a query, pass through untouched.
        XCTAssertEqual(NukeImage.thumb("https://assets.basta.app.example.test/images/b", width: 1080)?.absoluteString,
                       "https://assets.basta.app.example.test/images/b")
        XCTAssertEqual(NukeImage.thumb("https://assets.basta.app/images/b?width=300", width: 1080)?.absoluteString,
                       "https://assets.basta.app/images/b?width=300")
    }

    func testConcurrentAsksForOnePhotoShareOneDecode() async throws {
        let png = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        // A file of its own, so nothing is cached before the first ask.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(RemoteImageCache.shared.cached(url, maxPixel: 64))
        async let a = RemoteImageCache.shared.image(url, maxPixel: 64)
        async let b = RemoteImageCache.shared.image(url, maxPixel: 64)
        let (first, second) = await (a, b)
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second, "both asks got the same decoded bitmap")
        XCTAssertTrue(RemoteImageCache.shared.cached(url, maxPixel: 64) === first)
    }

    @MainActor
    func testACarWithNoCachedReadDrawsFromItsOwnRead() {
        XCTAssertNil(CardFaceReads.cached(UUID()))
        XCTAssertNil(CardFoilReads.cached(UUID()))
        XCTAssertNil(CardFaceReads.cached(nil))
    }
}
