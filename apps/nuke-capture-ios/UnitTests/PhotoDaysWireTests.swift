import XCTest
@testable import NukeCapture

#if DEBUG
/// The no-send check's number match: a coordinate counts only as a whole number, the way JSONEncoder writes it.
final class PhotoDaysWireTests: XCTestCase {
    func testAWholeDegreeIsFoundAsJSONWritesIt() {
        XCTAssertTrue(PhotoDaysWire.hasNumber("40", in: #"{"p_lat":40,"p_lon":-100}"#))
        XCTAssertTrue(PhotoDaysWire.hasNumber("-100", in: #"{"p_lat":40,"p_lon":-100}"#))
        XCTAssertTrue(PhotoDaysWire.hasNumber("36.11", in: "lat=36.11&lon=-115.22"))
    }

    func testAPartOfALongerNumberIsNotFound() {
        XCTAssertFalse(PhotoDaysWire.hasNumber("40", in: #"{"limit":140}"#))
        XCTAssertFalse(PhotoDaysWire.hasNumber("40", in: #"{"lat":-40}"#))
        XCTAssertFalse(PhotoDaysWire.hasNumber("40", in: #"{"lat":40.5}"#))
        XCTAssertFalse(PhotoDaysWire.hasNumber("36.1", in: #"{"lat":36.15}"#))
        XCTAssertFalse(PhotoDaysWire.hasNumber("40", in: "2026-12-17T09:40:00Z"), "a minute is not a place")
    }

    /// Window 1 lets through only the app's own foreground reads, and only around the app coming back.
    func testOnlyTheForegroundPassIsExcusedAndOnlyAroundComingBack() {
        let badge = "/rest/v1/rpc/get_unread_notification_count"
        XCTAssertTrue(PhotoDaysWire.isForegroundPass(path: badge, away: true, sinceBack: nil))
        XCTAssertTrue(PhotoDaysWire.isForegroundPass(path: badge, away: false, sinceBack: 0.4))
        XCTAssertFalse(PhotoDaysWire.isForegroundPass(path: badge, away: false, sinceBack: 30), "long after coming back")
        XCTAssertFalse(PhotoDaysWire.isForegroundPass(path: badge, away: false, sinceBack: nil), "never went away")
        XCTAssertFalse(PhotoDaysWire.isForegroundPass(path: "/rest/v1/rpc/file_my_photos", away: true, sinceBack: 0),
                       "any other request still trips")
        XCTAssertFalse(PhotoDaysWire.isForegroundPass(path: "/rest/v1/vehicle_images", away: false, sinceBack: 1))
        for path in ["/rest/v1/rpc/my_signature_queue_all", "/rest/v1/rpc/get_unread_notification", "/rest/v1/capture_upload_status/x",
                     "/storage/v1/rest/v1/rpc/get_my_reaction_state", "rest/v1/rpc/my_signature_queue"] {
            XCTAssertFalse(PhotoDaysWire.isForegroundPass(path: path, away: true, sinceBack: 0), "not the whole path: \(path)")
        }
    }

    /// Each foreground path at most once per return to the app: MainTabView's .active pass sends each once.
    func testTheForegroundPassIsBoundedByReturns() {
        let unread = "/rest/v1/rpc/get_unread_notification_count", queue = "/rest/v1/rpc/my_signature_queue"
        XCTAssertNil(PhotoDaysWire.overBound(byPath: [:], returns: 0))
        XCTAssertNil(PhotoDaysWire.overBound(byPath: [unread: 1, queue: 1], returns: 1))
        XCTAssertNil(PhotoDaysWire.overBound(byPath: [unread: 2, queue: 2], returns: 2))
        XCTAssertEqual(PhotoDaysWire.overBound(byPath: [unread: 1], returns: 0)?.path, unread, "a pass with no return")
        // 2026-12-18, iOS 26.5: a grant re-read under Photo days rebuilt the tabs and the Work tab's load sent these twice.
        let over = PhotoDaysWire.overBound(byPath: [unread: 2, queue: 2], returns: 1)
        XCTAssertEqual(over?.count, 2); XCTAssertEqual(over?.limit, 1)
    }
}
#endif
