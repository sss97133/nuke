import XCTest
@testable import NukeCapture

final class FamilySaleDotsTests: XCTestCase {
    private let a = "20000000-0000-4000-8000-000000000001"
    private let b = "20000000-0000-4000-8000-000000000002"
    private func parse(_ rows: String, n: Int = 1, returned: Int = 1) -> FamilySalesData? {
        FamilySalesData.parse(Data(#"{"n":\#(n),"returned":\#(returned),"rows":[\#(rows)]}"#.utf8))
    }
    private func row(_ id: String, _ extra: String = "") -> String {
        #"["\#(id)","2026-12-11",32500,"Bring a Trailer",1977,"K10 Silverado 4×4 · 1977 Chevrolet K10 Silverado 4×4"\#(extra)]"#
    }
    func testLegacyAndDecodedColumnsKeepTheSameCarAndCalendarDay() throws {
        for suffix in ["", #","Silverado""#, #",null,"K10 Silverado""#] {
            let item = try XCTUnwrap(parse(row(a, suffix), n: 22))
            let sale = try XCTUnwrap(item.sales.first)
            XCTAssertTrue(item.truncated)
            XCTAssertEqual(sale.vehicle_id, a)
            XCTAssertEqual(sale.usd, 32500)
            XCTAssertEqual(sale.day, ProfileClock.date("2026-12-11T00:00:00Z"))
            XCTAssertEqual(sale.displayModel, "1977 K10 Silverado 4×4")
        }
        let current = try XCTUnwrap(parse(row(a, #","Silverado","K10 Silverado""#)))
        XCTAssertEqual(current.sales.first?.subModel, "K10 Silverado")
        XCTAssertEqual(current.sales.first?.trimBadge, "Silverado")
        XCTAssertFalse(current.truncated)
        XCTAssertNotNil(parse(#"["\#(a)","2026-12-11",13500,null,null,null,null,null]"#))
    }

    func testRejectsBrokenCountsUnknownLayoutsDatesAndPrices() {
        XCTAssertNil(parse(row(a, ",null,null,null")))
        XCTAssertNil(parse(row(a), n: 0))
        XCTAssertNil(parse(row(a), returned: 2))
        XCTAssertNil(parse(row("bad")))
        XCTAssertNil(parse(row(a).replacingOccurrences(of: "32500", with: "true")))
        XCTAssertNil(parse(row(a).replacingOccurrences(of: "2026-12-11", with: "2026-02-31")))
        XCTAssertNil(parse(row(a) + "," + row(a), n: 2, returned: 2))
    }

    @MainActor func testSelectionUsesDisplayedDistanceAndPreservesCollisions() throws {
        let two = try XCTUnwrap(parse(row(b) + "," + row(a), n: 2, returned: 2)).sales
        let hit = FamilySaleDots.nearby(two, tap: .zero) { _ in CGPoint(x: 12, y: 1) }
        XCTAssertEqual(hit.map(\.vehicle_id), [a, b])
        let near = FamilySaleDots.nearby(two, tap: .zero) { CGPoint(x: $0.vehicle_id == b ? 4 : 23, y: 2) }
        XCTAssertEqual(near.map(\.vehicle_id), [b])
        XCTAssertTrue(FamilySaleDots.nearby(two, tap: .zero) { _ in nil }.isEmpty)
    }

    @MainActor func testPriceReadoutUsesBothBoundsAndWithholdsWeakOrStaleSignals() throws {
        func quote(_ verdict: String, _ lo: Double, _ point: Double, _ hi: Double,
                   _ prior: Int = 113, stale: Bool = false) throws -> FamilyPriceReadout {
            let raw = #"{"stale":\#(stale),"fitted_at":"2026-12-12T20:09:42+00:00","change":{"verdict":"\#(verdict)","n_last12":159,"n_prior12":\#(prior),"change_12m":\#(point),"lo":\#(lo),"hi":\#(hi)}}"#
            return FamilyPriceReadout(index: try XCTUnwrap(FamilyIndex.parse(Data(raw.utf8))), family: "Test")
        }
        let valid = try quote("up", 0.0823, 0.2392, 0.4188)
        XCTAssertEqual(valid.answer, "+23.9%")
        XCTAssertEqual(valid.bounds, "95% range +8.2% to +41.9%")
        XCTAssertEqual(try quote("flat", -0.03, 0.01, 0.067).answer, "Roughly flat")
        XCTAssertFalse(try quote("too few to tell", -0.14, 0.07, 0.19).hasEstimate)
        XCTAssertFalse(try quote("up", -0.02, 0.07, 0.17).hasEstimate)
        XCTAssertFalse(try quote("down", -0.2, -0.11, -0.01, 29).hasEstimate)
        XCTAssertNil(try quote("down", -0.2, -0.11, -0.01, stale: true).bounds)
    }
}
