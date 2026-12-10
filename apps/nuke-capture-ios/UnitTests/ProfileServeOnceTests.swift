// ProfileServeOnceTests.swift — the profile says each fact once: one photo line (with its drill) and one
// line of garage relationship counts. Counts are the owner's own reads on 2026-11-09 (get_user_sync_status,
// get_user_producer_signals, get_user_garage), with fixture vehicles.

import XCTest
@testable import NukeCapture

final class ProfileServeOnceTests: XCTestCase {
    func testPhotoRecordWithoutEvidenceIsADoorNotAZero() {
        XCTAssertEqual(ProfilePhotoRecordView.recordLines(nil), ["Albums and source photos"])
    }


}
