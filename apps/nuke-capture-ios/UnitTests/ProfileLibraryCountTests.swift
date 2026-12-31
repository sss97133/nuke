import Photos
import XCTest
@testable import NukeCapture

/// Profile's "in this phone's library" count: only while iOS lets the app read the library, and only from a read taken
/// under that same access. The catalog outlives grants and accounts on the phone, so a stored count alone proves nothing.
final class ProfileLibraryCountTests: XCTestCase {
    private func catalog(_ scope: String, _ n: Int) -> LocalAlbumCatalog {
        let photos = (0..<n).map { i in
            LocalAlbumPhoto(localIdentifier: "p\(i)", sourceVersion: nil, captureAt: nil, latitude: nil, longitude: nil)
        }
        return LocalAlbumCatalog(accessScope: scope, observedAt: Date(timeIntervalSince1970: 0), albums: [], photos: photos)
    }

    func testNoCountWhileAccessIsUndecidedRefusedOrRestricted() {
        for status in [PHAuthorizationStatus.notDetermined, .denied, .restricted] {
            XCTAssertEqual(ProfileLibraryCount.access(status), .none)
            XCTAssertNil(ProfileLibraryCount.visible(catalog("full", 845), access: ProfileLibraryCount.access(status)), "\(status)")
        }
    }

    func testACountOnlyFromAReadUnderTheSameAccess() {
        XCTAssertEqual(ProfileLibraryCount.visible(catalog("full", 845), access: .full), 845)
        XCTAssertEqual(ProfileLibraryCount.visible(catalog("limited", 3), access: .limited), 3)
        XCTAssertNil(ProfileLibraryCount.visible(catalog("full", 845), access: .limited), "a full read under a limited grant")
        XCTAssertNil(ProfileLibraryCount.visible(catalog("limited", 3), access: .full), "a stale limited read")
        XCTAssertNil(ProfileLibraryCount.visible(catalog("unavailable", 0), access: .full))
        XCTAssertNil(ProfileLibraryCount.visible(nil, access: .full))
    }
}
