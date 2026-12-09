// VehicleSearchTokenTests.swift — search-bar chips print in year/make/model order before the typed text,
// suggestions follow the ranked results, and a hit's listing fields decode from the door's shape.

import XCTest
@testable import NukeCapture

final class VehicleSearchTokenTests: XCTestCase {
    func testQueryPutsChipsInYearMakeModelOrderBeforeText() {
        let q = VehicleSearchToken.query(tokens: [.model("K10"), .year(1975), .make("Chevrolet")], text: "  silverado ")
        XCTAssertEqual(q, "1975 Chevrolet K10 silverado")
        XCTAssertEqual(VehicleSearchToken.query(tokens: [], text: " k10 "), "k10")
    }

    func testSuggestionsOfferLeadingYearThenResultMakesAndModels() {
        let rows = [
            VehicleHeaderRow(id: UUID(), year: 1975, make: "Chevrolet", model: "K10", trim: nil, primary_image_url: nil, city: nil, state: nil),
            VehicleHeaderRow(id: UUID(), year: 1976, make: "GMC", model: "K15", trim: nil, primary_image_url: nil, city: nil, state: nil),
        ]
        let s = VehicleSearchToken.suggestions(text: "1975 k10", tokens: [], rows: rows)
        XCTAssertEqual(s.first, .year(1975))
        XCTAssertTrue(s.contains(.make("Chevrolet")))
        XCTAssertTrue(s.contains(.model("K10")))
        XCTAssertLessThanOrEqual(s.count, 4)
        // A chip already in the bar is not offered again.
        XCTAssertFalse(VehicleSearchToken.suggestions(text: "1975", tokens: [.year(1975)], rows: rows).contains(.year(1975)))
    }

    func testHitDecodesListingFields() throws {
        let json = """
        {"success":true,"results":[{"id":"2e6e9a34-92c4-4642-8519-98b68bc6165c","type":"vehicle","title":"1975 Chevrolet silverado",
          "relevance_score":0.97,"metadata":{"year":1975,"make":"Chevrolet","model":"silverado","asking_price":21000,
          "mileage":163000,"source":"craigslist","sale_status":"available"}}]}
        """
        let res = try JSONDecoder().decode(UniversalSearchResponse.self, from: Data(json.utf8))
        let meta = try XCTUnwrap(res.results.first?.metadata)
        XCTAssertEqual(meta.asking_price, 21000)
        XCTAssertEqual(meta.source, "craigslist")
        XCTAssertEqual(meta.sale_status, "available")
        XCTAssertEqual(res.vehicleRows(for: "k10").count, 1)
    }

    func testScopeRequestValues() {
        XCTAssertNil(VehicleSearchScope.all.requestValue)
        XCTAssertEqual(VehicleSearchScope.forSale.requestValue, "for_sale")
        XCTAssertEqual(VehicleSearchScope.auctions.requestValue, "auction")
    }
}
