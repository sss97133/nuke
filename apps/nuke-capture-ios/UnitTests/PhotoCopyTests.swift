import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import NukeCapture

/// The small JPEG stored beside an original: what is in it, where it goes, and how it is owed.
final class PhotoCopyTests: XCTestCase {
    private let sha = String(repeating: "a", count: 64)

    /// A landscape 2400x1600 original, left half red and right half blue, tagged to show a quarter turn
    /// clockwise, with a place, a camera and a time.
    private func original(_ type: UTType) throws -> URL {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2400, height: 1600, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1600))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 1200, y: 0, width: 1200, height: 1600))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 10.0, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 20.0, kCGImagePropertyGPSLongitudeRef: "W"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:15 12:00:00"],
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func testTheCopyIsUprightSmallAndCarriesNoPlaceTimeOrCamera() throws {
        let file = try original(.jpeg)
        let before = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
        let tagged = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(before, 0, nil) as? [CFString: Any])
        XCTAssertNotNil(tagged[kCGImagePropertyGPSDictionary], "the original has a place to lose")

        let jpeg = try XCTUnwrap(PhotoCopy.jpeg(from: file))
        XCTAssertEqual(Array(jpeg.prefix(3)), [0xff, 0xd8, 0xff])
        let copy = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(copy, 0, nil) as? [CFString: Any])
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
        XCTAssertNil((properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake])
        XCTAssertNil((properties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal])
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int ?? 1, 1)

        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(copy, 0, nil))
        XCTAssertEqual([image.width, image.height], [720, 1080], "turned upright, longest side 1080")
        // A quarter turn clockwise puts the original's left half on top.
        var pixels = [UInt8](repeating: 0, count: 720 * 1080 * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: 720, height: 1080, bitsPerComponent: 8, bytesPerRow: 720 * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 720, height: 1080))
        let top = (100 * 720 + 360) * 4, bottom = (980 * 720 + 360) * 4
        XCTAssertGreaterThan(pixels[top], 200); XCTAssertLessThan(pixels[top + 2], 80)
        XCTAssertGreaterThan(pixels[bottom + 2], 200); XCTAssertLessThan(pixels[bottom], 80)
    }

    func testAFileThatIsNotAPhotoMakesNoCopy() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("not a photo".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(PhotoCopy.jpeg(from: url))
    }

    /// The connector builds the same path: supabase/functions/mcp-connector/ownPhotos_test.ts.
    func testThePathFollowsFromThePersonAndTheOriginalsHash() {
        XCTAssertEqual(PhotoCopy.path(userId: "u1", sha256: sha), "users/u1/capture-relay/\(sha)/nuke-copy-1080-q70.jpg")
    }

    func testACopyIsOwedOncePerPersonAndMovesFromMakingToSending() throws {
        var queue = PhotoCopyQueue()
        XCTAssertTrue(queue.owe(userID: "u1", sha256: sha, source: "a.bin"))
        XCTAssertFalse(queue.owe(userID: "u1", sha256: sha, source: "b.bin"))
        XCTAssertTrue(queue.owe(userID: "u2", sha256: sha, source: "c.bin"))
        XCTAssertTrue(queue.ready(userID: "u1").isEmpty, "nothing to send until the JPEG exists")

        queue.made(try XCTUnwrap(queue.nextToMake(userID: "u1")), file: "a.jpg")
        XCTAssertNil(queue.nextToMake(userID: "u1"))
        XCTAssertEqual(queue.ready(userID: "u1").map(\.file), ["a.jpg"])
        queue.started(queue.ready(userID: "u1")[0], transferID: "copy:1")
        XCTAssertTrue(queue.ready(userID: "u1").isEmpty, "a copy in flight is not sent twice")
        XCTAssertEqual(try JSONDecoder().decode(PhotoCopyQueue.self, from: JSONEncoder().encode(queue)), queue)

        queue.requeueOrphans(live: ["copy:1"])
        XCTAssertNotNil(queue.transfer("copy:1"))
        queue.requeueOrphans(live: [])
        XCTAssertEqual(queue.ready(userID: "u1").count, 1)
    }

    func testALostConnectionNeverGivesUpButARefusalDoes() throws {
        var queue = PhotoCopyQueue()
        queue.owe(userID: "u1", sha256: sha, source: "a.bin")
        queue.made(queue.items[0], file: "a.jpg")
        for _ in 0..<20 { XCTAssertFalse(queue.failed(queue.items[0], counts: false)) }
        for _ in 1..<PhotoCopyQueue.maxAttempts { XCTAssertFalse(queue.failed(queue.items[0], counts: true)) }
        XCTAssertTrue(queue.failed(queue.items[0], counts: true))
        XCTAssertTrue(queue.items.isEmpty)
    }
}
