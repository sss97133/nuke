import XCTest
@testable import NukeCapture

final class UniversalSearchVINTests: XCTestCase {
    func testExactPublicVINBecomesTheVehicleCard() throws {
        let id = UUID()
        let data = Data("""
        {"id":"\(id.uuidString)","type":"vin_match","image_url":null,
         "metadata":{"vin":" 1GCEC19M0TE192603 ","year":1996,"make":"Chevrolet","model":"Silverado 1500"}}
        """.utf8)
        let hit = try JSONDecoder().decode(UniversalSearchHit.self, from: data)
        let row = try XCTUnwrap(hit.headerRow(for: "1gcec19m0te192603"))
        XCTAssertEqual(row.id, id)
        XCTAssertEqual(row.model, "Silverado 1500")
        XCTAssertNil(row.primary_image_url)
        XCTAssertNil(hit.headerRow(for: "192603"))
        XCTAssertNil(hit.headerRow(for: "1GCEC19M0TE192604"))
    }

    func testOrdinaryVehicleNeedsNoVinAndOtherHitsStayInTheirOwnRoute() throws {
        let id = UUID().uuidString
        for (kind, expected) in [("vehicle", true), ("vin_match", false), ("organization", false)] {
            let json = """
            {"id":"\(id)","type":"\(kind)","metadata":{"make":"Chevrolet"}}
            """
            let hit = try JSONDecoder().decode(UniversalSearchHit.self, from: Data(json.utf8))
            XCTAssertEqual(hit.headerRow(for: "Chevrolet") != nil, expected)
        }
    }
    func testRankedPagesKeepVehiclesWithoutPhotosInOrderAndSkipRepeatedIDs() throws {
        let first = UUID(), second = UUID(), third = UUID()
        let response = """
        {"success":true,"results":[
          {"id":"\(first)","type":"vehicle","metadata":{"model":"Silverado 1500 Work"}},
          {"id":"\(second)","type":"vehicle","metadata":{"model":"Silverado 1500 Work"}},
          {"id":"\(third)","type":"vehicle","image_url":"https://example.test/suburban.jpg","metadata":{"model":"Suburban"}},
          {"id":"\(second)","type":"vehicle","image_url":"https://example.test/repeat.jpg"}],
         "meta":{"offset":9,"has_more":true,"next_offset":13,"vehicle_source":"ranked"}}
        """
        let page = try JSONDecoder().decode(UniversalSearchResponse.self, from: Data(response.utf8))
        let rows = page.vehicleRows(for: "1996 Chevrolet Silverado 1500 Work")
        XCTAssertEqual(rows.map(\.id), [first, second, third])
        XCTAssertNil(rows[1].primary_image_url)
        XCTAssertEqual(page.vehicleRows(for: "Silverado", excluding: [first]).map(\.id), [second, third])
        XCTAssertEqual(page.meta?.next_offset, 13)
    }

}
