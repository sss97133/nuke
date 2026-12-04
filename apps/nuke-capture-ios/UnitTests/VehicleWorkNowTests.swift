// VehicleWorkNowTests.swift — the Work card's "now": vehicle_work_now_read decodes as the reader writes it (owner and
// anon shapes), the lot clock and day words, and open jobs ordered before finished ones.

import XCTest
@testable import NukeCapture

final class VehicleWorkNowTests: XCTestCase {
    static let anonJSON = #"""
    {"vehicle_id":"v","as_of":"2026-12-04T20:30:00+00:00","viewer_is_insider":false,"state":"live_listing",
     "listings":[{"event_id":"e","platform":"bat","url":null,"status":"active","high_bid":null,"bid_count":null,"comment_count":null,
       "watcher_count":null,"view_count":null,"starts_at":null,"ends_at":null,"as_of":null}],
     "questions":null,"work_days":null,"work_day_total":null,"work_orders":{"open":0,"total":0,"newest_update_at":null},
     "clocks":{"newest_capture_at":null,"newest_work_day_derived_at":null},"basis":{}}
    """#

    func testOwnerPayloadDecodes() throws {
        let now = try JSONDecoder().decode(VehicleWorkNow.self, from: Data(VehicleWorkNowFixtures.owner.utf8))
        XCTAssertEqual(now.state, "live_listing")
        XCTAssertEqual(now.liveListing?.platform, "bat")
        XCTAssertEqual(now.questions?.total, 10)
        XCTAssertEqual(now.questions?.open.first?.confidenceLabel, "Needs you")
        XCTAssertEqual(now.questions?.answered, 9)
        XCTAssertEqual(now.questions?.open.first?.author, "pontvtt")
        XCTAssertEqual(now.questions?.open.first?.posted_at, "2026-12-01T17:12:35+00:00")
        XCTAssertEqual(now.workDays?.first?.covers.count, 4)
        XCTAssertEqual(now.workDayTotal, 31)
        XCTAssertNotNil(ProfileClock.date(now.clocks?.newestCaptureAt))
        XCTAssertNotNil(ProfileClock.date(now.liveListing?.endsAt))
    }

    func testAnonPayloadDecodesWithoutOwnerParts() throws {
        let now = try JSONDecoder().decode(VehicleWorkNow.self, from: Data(Self.anonJSON.utf8))
        XCTAssertNil(now.questions)
        XCTAssertNil(now.workDays)
        XCTAssertEqual(now.liveListing?.status, "active")
    }

    func testLotClockWords() {
        let now = ProfileClock.date("2026-12-04T20:00:00+00:00")!
        XCTAssertEqual(VehicleWorkNowBlock.remaining(until: ProfileClock.date("2026-12-07T19:44:00+00:00")!, now: now), "2d 23h left")
        XCTAssertEqual(VehicleWorkNowBlock.remaining(until: ProfileClock.date("2026-12-04T21:30:00+00:00")!, now: now), "1h 30m left")
        XCTAssertEqual(VehicleWorkNowBlock.remaining(until: ProfileClock.date("2026-12-04T19:00:00+00:00")!, now: now), "ended")
        XCTAssertEqual(VehicleWorkNowBlock.ago(ProfileClock.date("2026-12-04T18:00:00+00:00")!, now: now), "2h ago")
    }

    func testDayWords() {
        let now = ProfileClock.date("2026-12-04T20:00:00+00:00")!
        let utc = TimeZone(identifier: "UTC")!
        func day(_ ymd: String, start: String? = nil) -> VehicleWorkNow.WorkDay {
            VehicleWorkNow.WorkDay(sessionId: "s", date: ymd, startTime: start, imageCount: 42, durationMinutes: 191,
                                   title: nil, confirmedAt: nil, covers: [])
        }
        XCTAssertEqual(VehicleWorkNowBlock.dayLabel(day("2026-12-04"), now: now, timeZone: utc), "Today")
        XCTAssertEqual(VehicleWorkNowBlock.dayLabel(day("2026-12-03"), now: now, timeZone: utc), "Yesterday")
        XCTAssertEqual(VehicleWorkNowBlock.dayLabel(day("2026-11-30"), now: now, timeZone: utc), "Nov 30")
        XCTAssertEqual(VehicleWorkNowBlock.dayLabel(day("2025-06-20"), now: now, timeZone: utc), "Jun 20, 2025")
        // A Las Vegas afternoon: 01:30 UTC on Dec 4 is 5:30 PM Dec 3 on the phone.
        let vegas = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertEqual(VehicleWorkNowBlock.dayLabel(day("2026-12-04", start: "2026-12-04T01:30:00+00:00"), now: now, timeZone: vegas),
                       "Yesterday")
        XCTAssertEqual(VehicleWorkNowBlock.frames(day("2026-12-04")), "42 frames")
        XCTAssertEqual(VehicleWorkNowBlock.span(day("2026-12-04")), "3h 11m")
    }

    func testOpenJobsBeforeFinishedOnes() throws {
        let page = try JobReaders.decode(MyWorkOrders.self, from: Data(JobFixtures.vehicleWorkOrders.utf8))
        XCTAssertEqual(page.rows.first?.headline, "Exhaust fabrication")
        let ordered = VehicleWorkCard.ordered(page.rows)
        XCTAssertEqual(ordered.map(\.headline), ["Work order on 1983 GMC K2500 Sierra Classic", "Exhaust fabrication"])
    }
}
