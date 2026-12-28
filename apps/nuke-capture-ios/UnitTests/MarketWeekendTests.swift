import Supabase
import XCTest
@testable import NukeCapture

/// Uses the same small, synthetic episodes as MarketWeekend.test.tsx.
final class MarketWeekendTests: XCTestCase {
    typealias Story = MarketWeekend

    @MainActor
    func testOneTimeoutKeepsTheReferenceAndRecovers() async throws {
        let request = Story.Request(p_sunday: "2024-12-29", p_view: .sales, reference: .year)
        let result = try read(.sales, reference: .year)
        var attempts: [Story.Request] = []
        var notices = 0
        let actual = try await Story.fetch(request, onRetry: { notices += 1 }, read: { query in
            attempts.append(query)
            if attempts.count == 1 { throw PostgrestError(code: "57014", message: "canceling statement due to statement timeout") }
            return result
        })
        XCTAssertEqual(attempts, [request, request])
        XCTAssertEqual(notices, 1)
        XCTAssertTrue(actual.matches(request))
    }

    @MainActor
    func testSecondTimeoutStopsAndOtherFailuresNeverRetry() async {
        for (error, expected) in [(PostgrestError(code: "57014", message: "statement timeout"), 2),
                                  (PostgrestError(code: "57014", message: "canceling statement due to user request"), 1),
                                  (PostgrestError(code: "42501", message: "permission denied"), 1)] {
            var attempts = 0
            var notices = 0
            do {
                _ = try await Story.fetch(.init(), onRetry: { notices += 1 }, read: { _ in
                    attempts += 1
                    throw error
                })
                XCTFail("No successful reading was available")
            } catch let failure as PostgrestError {
                XCTAssertEqual(failure.message, error.message)
            } catch { XCTFail("Unexpected error \(error)") }
            XCTAssertEqual(attempts, expected)
            XCTAssertEqual(notices, expected - 1)
        }
    }

    @MainActor
    func testLeavingDuringTheWaitCancelsTheRetry() async {
        var attempts = 0
        let job = Task {
            try await Story.fetch(.init(), onRetry: {
                withUnsafeCurrentTask { $0?.cancel() }
            }, read: { _ in
                attempts += 1
                throw PostgrestError(code: "57014", message: "statement timeout")
            })
        }
        do {
            _ = try await job.value
            XCTFail("A cancelled read must not complete")
        } catch is CancellationError {
            XCTAssertEqual(attempts, 1)
        } catch { XCTFail("Unexpected error \(error)") }
    }

    private func read(_ lens: Story.Lens = .bids, source: Story.House = .bat, reference: Story.Side = .prior,
                      edit: (inout [String: Any]) -> Void = { _ in }) throws -> Story {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "weekend-contract", withExtension: "json"))
        let views = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: [String: Any]])
        var object = try XCTUnwrap(views[lens.rawValue])
        if lens == .sales {
            for part in ["periods", "lots", "totals"] {
                let rows = try XCTUnwrap(object[part] as? [[String: Any]])
                object[part] = rows.filter { ["current", reference.rawValue].contains($0["key"] as? String ?? "") }
            }
        }
        edit(&object)
        let request = Story.Request(p_sunday: "2024-12-29", p_view: lens, p_source: source, reference: reference)
        return try Story.decode(JSONSerialization.data(withJSONObject: object), for: request)
    }

    func testBidClocksAndMembershipByMake() throws {
        let story = try read()
        XCTAssertNil(story.comparisonGap(make: "Ferrari", against: .prior))
        let reading = story.shareReading(make: "Ferrari", against: .prior)
        XCTAssertTrue(reading.contains("2 bids on 2 vehicles"))
        XCTAssertTrue(reading.contains("2 bids on 3 vehicles"))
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
        XCTAssertNil(Story.Measure.lots.subset(of: current))
        XCTAssertTrue(current.filters(hasWindow: false).isEmpty)
        let quiet = try XCTUnwrap(story.lots.first(where: Story.Filter.quiet.includes))
        XCTAssertEqual(quiet.slug, "contract-test-2")
        XCTAssertEqual(quiet.reading, "No bids recorded in 48h")
        XCTAssertEqual(try XCTUnwrap(quiet.after) - (try XCTUnwrap(story.periods.last?.cut)), 47 * 60)
        XCTAssertEqual(story.lots.first(where: Story.Filter.missing.includes)?.reading, "Bid log unavailable")
        XCTAssertEqual(story.lots.filter(Story.Filter.quiet.includes).count, 1)
        XCTAssertEqual(story.lots.first?.source?.host, "bringatrailer.com")
    }

    func testScrubbingIncludesOnlyPostsThroughThatHourAndSharesIt() throws {
        let story = try read { object in
            var groups = object["totals"] as! [[String: Any]]
            let points = (0...48).map { h -> [Double] in
                let bids = h == 48 ? 2.0 : h == 0 ? 0.0 : 1.0
                return [bids, bids / 2]
            }
            groups[0]["hours"] = points
            groups[0]["capture"] = "recorded"
            object["totals"] = groups
        }
        let current = try XCTUnwrap(story.total(.current, make: nil))
        XCTAssertEqual(current.hours?[24].bids, 1)
        XCTAssertEqual(current.hours?[24].perLot, 0.5)
        let cut = try XCTUnwrap(story.periods.first { $0.key == .current }?.cut)
        let lot = try XCTUnwrap(story.lots.first { $0.key == .current })
        XCTAssertTrue(lot.timedBids(through: 0, cut: cut).isEmpty)
        XCTAssertEqual(lot.timedBids(through: 24, cut: cut), [cut-172799])
        XCTAssertEqual(lot.timedBids(through: 48, cut: cut), [cut-172799,cut])
        let url = try XCTUnwrap(Story.link(.init(p_sunday: story.sunday), make: nil, side: .current, event: lot.id, hour: 24))
        XCTAssertTrue(url.absoluteString.contains("hour=24"))
        XCTAssertFalse(try XCTUnwrap(Story.link(.init(p_view: .sales), make: nil, side: .current, event: nil, hour: 24)).absoluteString.contains("hour="))
    }

    func testInconsistentPaceAndBackfilledComparisonsAreHeldOut() throws {
        let wrongHour = (0...48).map { h -> [Double] in
            let n = h == 48 ? 2.0 : h < 2 ? 0.0 : 1.0
            return [n, n / 2]
        }
        for points in [Array(repeating: [0.0,0.0], count: 48),Array(repeating: [0.0,0.0], count: 49),wrongHour] {
            XCTAssertThrowsError(try read { object in
                var groups = object["totals"] as! [[String: Any]]
                groups[0]["hours"] = points
                groups[0]["capture"] = "recorded"
                object["totals"] = groups
            })
        }
        let story = try read { object in
            var groups = object["totals"] as! [[String: Any]]
            var lots = object["lots"] as! [[String: Any]]
            for i in groups.indices where groups[i]["key"] as? String == "current" {
                groups[i]["late"] = 2
            }
            lots[0]["late"] = 2
            object["totals"] = groups
            object["lots"] = lots
        }
        XCTAssertEqual(story.capture(.current, make: nil), .afterCutoff)
        XCTAssertTrue(story.shareReading(make: "Ferrari", against: .prior).contains("after the cutoff"))
        XCTAssertEqual(story.total(.current, make: nil)?.bids, 2)
    }

    func testRequestsAndCachesOnlyTheSelectedPair() throws {
        var request = Story.Request(p_sunday: "2024-12-29", p_view: .sales)
        func params() throws -> [String: String] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: String])
        }
        XCTAssertEqual(try params(), ["p_sunday": "2024-12-29", "p_source": "bat", "p_view": "sales_prior"])
        let week = try read(.sales)
        XCTAssertTrue(week.matches(request))
        request.reference = .year
        XCTAssertEqual(try params()["p_view"], "sales_year")
        XCTAssertFalse(week.matches(request))
        XCTAssertTrue(try read(.sales, reference: .year).matches(request))
        let url = try XCTUnwrap(Story.link(request, make: nil, side: .year, event: nil))
        XCTAssertTrue(url.absoluteString.contains("compare=year"))
        XCTAssertThrowsError(try read(.sales) { object in
            var periods = object["periods"] as! [[String: Any]]
            periods[0]["key"] = "year"
            object["periods"] = periods
        })
        request.p_view = .bids
        XCTAssertEqual(request.reference, .prior)
        XCTAssertEqual(try params()["p_view"], "bids")
        XCTAssertTrue(try read().matches(request))
    }

    func testUnresolvedSalesHaveNoPriceOrShare() throws {
        let story = try read(.sales, reference: .year)
        let current = try XCTUnwrap(story.total(.current, make: "Ferrari"))
        XCTAssertEqual(current.sellThrough, 50)
        XCTAssertEqual(story.saleBasis(make: "Ferrari"), "Excludes 1 unknown result from Dec 22–28.")
        XCTAssertEqual(current.filters(hasWindow: true), [.known, .sold, .priced, .unsold, .unknown])
        let basis = try XCTUnwrap(current.outcomeSubset)
        XCTAssertEqual(basis, .known)
        XCTAssertEqual(story.lots.filter { $0.key == .current && basis.includes($0) }.count, current.known)
        XCTAssertNil(story.total(.year, make: nil)?.outcomeSubset)
        XCTAssertEqual(Story.Measure.volume.subset(of: current), .priced)
        XCTAssertEqual(story.lots.filter(Story.Filter.priced.includes).count, 1)
        XCTAssertEqual(story.lots.filter(Story.Filter.unknown.includes).count, 1)
        XCTAssertEqual(story.lots.filter(Story.Filter.unsold.includes).count, 1)
        XCTAssertNil(story.total(.year, make: nil)?.volume)
        XCTAssertEqual(story.periods.first?.label(.sales), "Dec 22–28, 2023")
        XCTAssertNil(story.comparisonGap(make: nil, against: .year))
        let summary = story.shareReading(make: nil, against: .year)
        XCTAssertTrue(summary.contains("1 of 2 known results"))
        XCTAssertTrue(summary.contains("1 of 1 known result)"))
        XCTAssertTrue(Story.Measure.sold.explain(current).contains("1 sale out of 2 known results"))
        XCTAssertTrue(Story.Measure.volume.explain(current).contains("1 of 1 sale."))
        XCTAssertTrue(summary.contains("50.0% sold"))
    }

    func testRecordedCloseDayPreservesPrecisionAndWeek() throws {
        let story = try read(.sales, reference: .year)
        XCTAssertEqual(story.lots.first { $0.key == .year }?.closingLabel, "Recorded close · Dec 24, 2023")
        XCTAssertTrue(try XCTUnwrap(story.lots.first { $0.key == .current }).closingLabel.contains("Pacific"))
        for (day, ends) in [("2023-12-23", 1703376000), ("2023-12-24", 1703376001), ("2023-12-29", 1703808000)] {
            XCTAssertThrowsError(try read(.sales, reference: .year) { object in
                var lots = object["lots"] as! [[String: Any]]
                let index = lots.firstIndex { $0["key"] as? String == "year" }!
                lots[index]["closeDay"] = day
                lots[index]["ends"] = ends
                object["lots"] = lots
            })
        }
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

    func testAfterCutoffDuration() {
        XCTAssertEqual(Story.bidDelay(3), "less than a minute")
        XCTAssertEqual(Story.bidDelay(101), "1 minute")
        XCTAssertEqual(Story.bidDelay(2820), "47 minutes")
        XCTAssertEqual(Story.bidDelay(3600), "1 hour")
        XCTAssertEqual(Story.bidDelay(85982), "23h 53m")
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
        let url = try XCTUnwrap(Story.link(request, make: "Ferrari", side: .current,
                                           event: lot.id, filter: .quiet))
        XCTAssertEqual(url.host, "nuke.ag")
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let values = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(values, ["tab": "market", "view": "weekend", "week": "2024-12-29", "measure": "bids",
                                "brand": "Ferrari", "lot": lot.id.uuidString.lowercased(), "show": "quiet"])
    }
}
