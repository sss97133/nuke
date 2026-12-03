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
}
