import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import NukeCapture

@MainActor
final class StartCarTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "StartCarTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func testTheLibraryStaysClosedUntilTheServerSaysOtherwise() async {
        struct Down: Error {}
        let unreachable = PhotoSharing(defaults: defaults(), currentUser: { "a" }, fetch: { throw Down() })
        let unanswered = await unreachable.allowsLibrary()
        XCTAssertFalse(unanswered)
        XCTAssertEqual(unreachable.state, .unknown)
        let guest = PhotoSharing(defaults: defaults(), currentUser: { "a" }, fetch: { .init(way: "by_hand", sends_unpicked: false) })
        let guestAllowed = await guest.allowsLibrary()
        XCTAssertFalse(guestAllowed)
        let signedOut = PhotoSharing(defaults: defaults(), currentUser: { nil }, fetch: { .init(way: "library", sends_unpicked: true) })
        let signedOutAllowed = await signedOut.allowsLibrary()
        XCTAssertFalse(signedOutAllowed)
    }

    func testOneAccountsYesIsNotAnothers() async {
        var user = "owner"
        let sharing = PhotoSharing(defaults: defaults(), currentUser: { user },
                                   fetch: { .init(way: user == "owner" ? "library" : "by_hand", sends_unpicked: user == "owner") })
        let owner = await sharing.allowsLibrary()
        XCTAssertTrue(owner)
        user = "guest"
        XCTAssertEqual(sharing.state, .unknown, "routing sees the switch before anything asks")
        let guest = await sharing.allowsLibrary()
        XCTAssertFalse(guest)
    }

    func testTheGuestTripwireSeesALibraryPhoto() {
        let id = "9F983DBA-EC35-42B8-8773-B597CF782EDD/L0/001"
        let body = try? JSONEncoder().encode(["p_asset": id])
        XCTAssertTrue(FixtureURLProtocol.namesALibraryPhoto(nil, body), "escaped slashes")
        let query = URL(string: "http://x/rest/v1/vehicle_images?uuid=in.(\(id.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!))")
        XCTAssertTrue(FixtureURLProtocol.namesALibraryPhoto(query, nil))
        XCTAssertFalse(FixtureURLProtocol.namesALibraryPhoto(URL(string: "http://x/9F983DBA-EC35-42B8-8773-B597CF782EDD"), nil))
    }

    func testTheLastAnswerHoldsOffline() async {
        struct Down: Error {}
        let store = defaults()
        _ = await PhotoSharing(defaults: store, currentUser: { "o" }, fetch: { .init(way: "library", sends_unpicked: true) }).allowsLibrary()
        let offline = await PhotoSharing(defaults: store, currentUser: { "o" }, fetch: { throw Down() }).allowsLibrary()
        XCTAssertTrue(offline)
    }

    func testAPickedPhotoLosesItsPlaceAndKeepsItsTime() throws {
        for type in [UTType.jpeg, .heic] {
            let original = try photo(type)
            XCTAssertTrue(PickedPhoto.hasPlace(original), type.identifier)
            let ready = try PickedPhoto.ready(original)
            XCTAssertFalse(PickedPhoto.hasPlace(ready.data), type.identifier)
            // Not in the XMP copy of the metadata either.
            let source = try XCTUnwrap(CGImageSourceCreateWithData(ready.data as CFData, nil))
            if let xmp = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
                XCTAssertNil(CGImageMetadataCopyTagWithPath(xmp, nil, "exif:GPSLatitude" as CFString), type.identifier)
            }
            XCTAssertNotNil(ready.takenAt, type.identifier)
            XCTAssertEqual(ready.cameraMake, "Apple")
            XCTAssertTrue(ready.filename.hasSuffix(".jpg"))
        }
        XCTAssertThrowsError(try PickedPhoto.ready(Data("not a photo".utf8)))
    }

    func testRepliesSayWhatIsMissing() {
        XCTAssertEqual(StartCarReply(status: "started", vehicle_id: "v").mine, "v")
        XCTAssertNil(StartCarReply(status: "started", vehicle_id: "v").message)
        XCTAssertNil(StartCarReply(status: "on_record", vehicle_id: "v").mine, "a typed VIN is not ownership")
        for status in ["on_record", "vin_not_found", "needs_year", "needs_make", "needs_model", "too_many", "unreadable"] {
            XCTAssertNotNil(StartCarReply(status: status, vehicle_id: nil).message, status)
        }
    }

    private func photo(_ type: UTType) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let out = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 36.1, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 115.1, kCGImagePropertyGPSLongitudeRef: "W"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2025:06:01 10:00:00"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "iPhone"],
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return out as Data
    }
}
