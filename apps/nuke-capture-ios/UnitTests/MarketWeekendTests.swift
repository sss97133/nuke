import XCTest
@testable import NukeCapture

/// Uses the same small, synthetic episodes as MarketWeekend.test.tsx.
final class MarketWeekendTests: XCTestCase {
    typealias Story = MarketWeekend

    private func read(_ lens: Story.Lens = .bids, source: Story.House = .bat,
                      edit: (inout [String: Any]) -> Void = { _ in }) throws -> Story {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "weekend-contract", withExtension: "json"))
        let views = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: [String: Any]])
        var object = try XCTUnwrap(views[lens.rawValue])
        edit(&object)
        let request = Story.Request(p_sunday: "2024-12-29", p_view: lens, p_source: source)
        return try Story.decode(JSONSerialization.data(withJSONObject: object), for: request)
    }

    func testBidClocksAndMembershipByMake() throws {
        let story = try read()
        XCTAssertEqual(story.headline(make: "Ferrari", against: .prior), "3 Ferraris, then 2. 2 bids both weekends.")
        XCTAssertNil(story.board[1].lots)
        XCTAssertEqual(Story.boardChange(story.board), "-50%")
        XCTAssertNil(Story.movement(nil))
        XCTAssertEqual(Story.movement(-0.002), "0%")
        XCTAssertEqual(Story.movement(story.total(.prior, make: nil)?.changes?.activeShare, points: true), "-16.7 pts")
        XCTAssertEqual(story.total(.prior, make: "Ferrari")?.people, 1)
        let current = try XCTUnwrap(story.total(.current, make: nil))
        XCTAssertEqual(current.late, 1)
        XCTAssertEqual(current.activeShare, 50)
        XCTAssertEqual(current.filters(hasWindow: true), [.active, .quiet])
        XCTAssertEqual(Story.Measure.bids.subset(of: current), .active)
        XCTAssertNil(Story.Measure.average.subset(of: current))
        XCTAssertTrue(current.filters(hasWindow: false).isEmpty)
        let quiet = try XCTUnwrap(story.lots.first(where: Story.Filter.quiet.includes))
        XCTAssertEqual(quiet.slug, "contract-test-2")
        XCTAssertEqual(quiet.reading, "No bids recorded in 48h")
        XCTAssertEqual(try XCTUnwrap(quiet.after) - (try XCTUnwrap(story.periods.last?.cut)), 47 * 60)
        XCTAssertEqual(story.lots.first(where: Story.Filter.missing.includes)?.reading, "Bid log unavailable")
        XCTAssertEqual(story.lots.filter(Story.Filter.quiet.includes).count, 1)
        XCTAssertEqual(story.lots.first?.source?.host, "bringatrailer.com")
    }

    func testUnresolvedSalesHaveNoPriceOrShare() throws {
        let story = try read(.sales)
        let current = try XCTUnwrap(story.total(.current, make: "Ferrari"))
        XCTAssertEqual(current.sellThrough, 50)
        XCTAssertEqual(current.filters(hasWindow: true), [.sold, .priced, .unsold, .unknown])
        XCTAssertEqual(Story.Measure.volume.subset(of: current), .priced)
        XCTAssertEqual(story.lots.filter(Story.Filter.priced.includes).count, 1)
        XCTAssertEqual(story.lots.filter(Story.Filter.unknown.includes).count, 1)
        XCTAssertEqual(story.lots.filter(Story.Filter.unsold.includes).count, 1)
        XCTAssertNil(story.total(.year, make: nil)?.volume)
        XCTAssertEqual(story.periods.first?.label(.sales), "Dec 22–28, 2023")
        XCTAssertEqual(story.headline(make: nil, against: .year), "A smaller share sold.")
        let summary = try XCTUnwrap(story.summary(make: nil, against: .year))
        XCTAssertTrue(summary.contains("1 of 2 vehicles"))
        XCTAssertTrue(summary.contains("1 sale with confirmed USD amounts."))
    }

    func testRefusesStaleScopeBadClocksAndFalseTotals() {
        XCTAssertThrowsError(try read(source: .carsAndBids))
        XCTAssertThrowsError(try read { $0["sunday"] = "2024-12-22" })
        XCTAssertThrowsError(try read { $0["lots"] = [] })
        for (field, value) in [("url", "https://example.org/listing/1"), ("image", "https://carsandbids.com/other.jpg")] {
            XCTAssertThrowsError(try read { object in
                var lots = object["lots"] as! [[String: Any]]
                lots[0][field] = value
                object["lots"] = lots
            })
        }
        XCTAssertThrowsError(try read { object in
            var rows = object["totals"] as! [[String: Any]]
            rows[2]["active"] = 2 // All makes is correct but the Ferrari drill disagrees.
            object["totals"] = rows
        })
        XCTAssertThrowsError(try read { object in
            var lots = object["lots"] as! [[String: Any]]
            let cutoff = (lots[0]["ticks"] as! [Int])[1]
            lots[0]["ticks"] = [cutoff - 172800, cutoff]
            object["lots"] = lots
        })
        XCTAssertThrowsError(try read(.sales) { object in
            var lots = object["lots"] as! [[String: Any]]
            lots[1]["usd"] = 5000
            object["lots"] = lots
        })
    }

    func testPacificCutoffAndShareURL() throws {
        let parse = ISO8601DateFormatter()
        func latest(_ iso: String) throws -> String { Story.latestSunday(try XCTUnwrap(parse.date(from: iso))) }
        XCTAssertEqual(try latest("2024-03-10T17:14:59Z"), "2024-03-03")
        XCTAssertEqual(try latest("2024-03-10T17:15:00Z"), "2024-03-10")
        XCTAssertEqual(try latest("2024-11-03T18:14:59Z"), "2024-10-27")
        XCTAssertEqual(try latest("2024-11-03T18:15:00Z"), "2024-11-03")
        let lot = try XCTUnwrap(try read().lots.first(where: Story.Filter.quiet.includes))
        let request = Story.Request(p_sunday: "2024-12-29")
        let url = try XCTUnwrap(Story.link(request, make: "Ferrari", against: .prior, side: .current,
                                           event: lot.id, filter: .quiet))
        XCTAssertEqual(url.host, "nuke.ag")
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let values = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(values, ["tab": "market", "view": "weekend", "week": "2024-12-29", "measure": "bids",
                                "brand": "Ferrari", "lot": lot.id.uuidString.lowercased(), "show": "quiet"])
    }
}
