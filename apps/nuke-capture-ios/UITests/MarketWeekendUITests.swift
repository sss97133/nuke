import XCTest

/// The regular Market route must show a pair before controls and open
/// the bids at the selected hour. This uses synthetic posts offline.
final class MarketWeekendUITests: XCTestCase {
    private func reading() throws -> String {
        let start = 1_798_395_300 // Sunday, December 27, 2026 at 10:15 AM Pacific.
        let prior = start - 7 * 86400
        var totals = [[String: Any]](), lots = [[String: Any]]()
        for (i,key) in ["current","prior"].enumerated() {
            let cut = i == 0 ? start : prior
            let times = i == 0 ? [cut - 120000, cut] : [cut]
            let points = (0...48).map { hour -> [Int] in
                let n = times.filter { $0 <= cut - (48 - hour) * 3600 }.count
                return [n,n]
            }
            var row: [String: Any] = [
                "key": key, "lots": 1, "bids": times.count, "perLot": times.count,
                "active": 1, "activeShare": 100, "people": 1, "unidentified": 0, "late": 0,
                "logged": 1, "missing": 0, "quiet": 0, "capture": "recorded", "hours": points
            ]
            if i == 1 { row["changes"] = ["lots": 0, "bids": 100, "perLot": 100] }
            totals.append(row)
            lots.append([
                "key": key, "event": "00000000-0000-4000-8000-00000000001\(i)",
                "vehicle": "00000000-0000-4000-8000-00000000002\(i)",
                "url": "https://bringatrailer.com/listing/fixture-\(key)/", "year": 1970,
                "ends": cut + 86400, "logged": true, "people": 1, "late": 0, "ticks": times
            ])
        }
        let periods: [[String: Any]] = [
            ["key":"prior", "first":"2026-12-21", "last":"2026-12-24", "cut":prior],
            ["key":"current", "first":"2026-12-28", "last":"2026-12-31", "cut":start]
        ]
        let read: [String: Any] = [
            "asOf": start + 300, "sunday": "2026-12-27", "source": "bat", "view": "bids",
            "board": ["13","20","27"].map { ["day":"2026-12-" + $0] },
            "totals": totals, "lots": lots, "periods": periods
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: read), as: UTF8.self)
    }

    func testMeasurementPrecedesControlsAndAnHourOpensOnlyItsPosts() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-exploreMode", "YES", "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO":"live-two-houses",
                                 "NUKE_FIXTURE_WEEKEND_BIDS":try reading()]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["market.closing"])
        let link = app.buttons["weekend.open"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        let plot = app.descendants(matching: .any)["weekend.pace"].firstMatch
        XCTAssertTrue(plot.waitForExistence(timeout: 12), app.debugDescription)
        let current = app.buttons["weekend.sample.current"].firstMatch
        XCTAssertTrue(current.label.contains("2.00 bids per vehicle"), current.label)
        XCTAssertLessThan(plot.frame.maxY, app.buttons["Sales"].firstMatch.frame.minY)
        XCTAssertTrue(plot.isHittable)
        plot.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["weekend.full"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(current.label.contains("1.00 bids per vehicle"), current.label)
        current.tap()
        let row = app.buttons["weekend.lot.fixture-current"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("1 bid in"), row.label)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].firstMatch.label, "no writes")
    }
}
