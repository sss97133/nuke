// SearchRowTextTests.swift — how a search hit's recorded strings print on its row.

import XCTest
@testable import NukeCapture

final class SearchRowTextTests: XCTestCase {
    func testLowercaseModelsPrintInModelCase() {
        XCTAssertEqual(SearchRowText.model("k10"), "K10")
        XCTAssertEqual(SearchRowText.model("mustang mach 1"), "Mustang Mach 1")
        XCTAssertEqual(SearchRowText.model("c10 c20 k10"), "C10 C20 K10")
    }

    func testMixedAndUpperCaseModelsAreLeftAlone() {
        XCTAssertEqual(SearchRowText.model("GT3 RS"), "GT3 RS")
        XCTAssertEqual(SearchRowText.model("Carrera 4S"), "Carrera 4S")
        XCTAssertEqual(SearchRowText.model("911"), "911")
        XCTAssertNil(SearchRowText.model("  "))
    }

    func testAModelThatRepeatsTheMakeDropsIt() {
        XCTAssertEqual(SearchRowText.model("chevrolet k10", make: "Chevrolet"), "K10")
        XCTAssertEqual(SearchRowText.model("Chevrolet", make: "Chevrolet"), "Chevrolet")
    }

    func testTrimIsKeptOnlyWhenItReadsAsOne() {
        XCTAssertEqual(SearchRowText.trim("Cheyenne", model: "K10"), "Cheyenne")
        XCTAssertEqual(SearchRowText.trim("2dr Hatchback Trans Am"), "2dr Hatchback Trans Am")
        XCTAssertNil(SearchRowText.trim("Base, RS"))
        XCTAssertNil(SearchRowText.trim("Cabriolet (2WD), 4 Cabriolet (4WD)"))
        XCTAssertNil(SearchRowText.trim("4 SPEED CONVERTIBLE-PHS DOCS-CLEAN-SEE VIDEO"))
        XCTAssertNil(SearchRowText.trim("4wd ac tilt ps pb custom k10"))
        XCTAssertNil(SearchRowText.trim("K10 Silverado", model: "k10 silverado 4x4"))
        XCTAssertNil(SearchRowText.trim(nil))
    }

    func testSourceNamesFindTheirLogos() {
        XCTAssertEqual(SearchRowText.sourceName("bat"), "Bring a Trailer")
        XCTAssertEqual(SearchRowText.sourceName("bat_core"), "Bring a Trailer")
        XCTAssertEqual(SearchRowText.sourceName("collecting_cars"), "Collecting Cars")
        XCTAssertEqual(SearchRowText.sourceName("some_new-house"), "Some New House")
        XCTAssertNil(SearchRowText.sourceName(nil))
        for code in ["bat", "cars_and_bids", "craigslist", "facebook_marketplace", "ebay_motors", "mecum",
                     "barrett-jackson", "barnfinds", "collecting_cars", "classiccars", "pcarmarket", "hemmings"] {
            XCTAssertNotNil(VehicleFirstScreen.sourceMarkURL(label: SearchRowText.sourceName(code)), code)
        }
    }

    func testAHitDecodesTrimAndLocationAndKeepsOnlyAReadableTrim() throws {
        let json = #"{"id":"2e6e9a34-92c4-4642-8519-98b68bc6165c","type":"vehicle","title":"1975 Chevrolet silverado","subtitle":null,"image_url":null,"relevance_score":0.97,"metadata":{"year":1975,"make":"Chevrolet","model":"silverado","trim":"Base, RS","location":"Colorado Springs, CO","source":"craigslist"}}"#
        let hit = try JSONDecoder().decode(UniversalSearchHit.self, from: Data(json.utf8))
        XCTAssertEqual(hit.metadata?.location, "Colorado Springs, CO")
        XCTAssertEqual(hit.metadata?.trim, "Base, RS")
        XCTAssertNil(hit.headerRow(for: "k10")?.trim)
    }
}
