// VehicleTitleDedupeTests.swift — NukeVehicleCard shows the year and make wordmark, so the title under it drops
// them ("repeat data is nasty", Skylar, Dec 2 2026). NukeDisplay.modelTitle is the one rule every card size uses.

import XCTest
@testable import NukeCapture

final class VehicleTitleDedupeTests: XCTestCase {
    private func model(_ title: String, _ year: Int?, _ make: String?) -> String {
        NukeDisplay.modelTitle(title, year: year, make: make)
    }

    func testDropsYearAndMakeFromTheFeedExample() {
        XCTAssertEqual(model("2027 Chevrolet Corvette ZR1X Convertible 3LZ ZTK", 2027, "CHEVROLET"),
                       "Corvette ZR1X Convertible 3LZ ZTK")
    }

    func testMakeMatchIsCaseInsensitive() {
        XCTAssertEqual(model("1972 CHEVROLET C20 Pickup", 1972, "Chevrolet"), "C20 Pickup")
        XCTAssertEqual(model("1970 ford F-250 Custom Explorer", 1970, "Ford"), "F-250 Custom Explorer")
    }

    func testMultiWordMakes() {
        XCTAssertEqual(model("2004 Mercedes-Benz SL500", 2004, "Mercedes-Benz"), "SL500")
        XCTAssertEqual(model("2004 Mercedes Benz SL500", 2004, "Mercedes-Benz"), "SL500")
        XCTAssertEqual(model("2004 MERCEDES-BENZ SL500", 2004, "Mercedes Benz"), "SL500")
        XCTAssertEqual(model("1995 Land Rover Defender 90", 1995, "Land Rover"), "Defender 90")
        XCTAssertEqual(model("1995 land rover Defender 90", 1995, "LAND ROVER"), "Defender 90")
        XCTAssertEqual(model("1965 Alfa Romeo Giulia Sprint GT", 1965, "Alfa Romeo"), "Giulia Sprint GT")
    }

    func testOnlyTheShownPartsAreDropped() {
        XCTAssertEqual(model("2027 Chevrolet Corvette", nil, "Chevrolet"), "2027 Chevrolet Corvette",
                       "a make is only dropped from the front; with no year shown the year stays and blocks it")
        XCTAssertEqual(model("Chevrolet Corvette", nil, "Chevrolet"), "Corvette")
        XCTAssertEqual(model("2027 Chevrolet Corvette", 2027, nil), "Chevrolet Corvette")
        XCTAssertEqual(model("2026 Chevrolet Corvette", 2027, "Chevrolet"), "2026 Chevrolet Corvette",
                       "a different year is not the shown one, so nothing after it is dropped either")
    }

    func testMakeMustEndOnAWordBoundary() {
        XCTAssertEqual(model("1952 Fordson Major", 1952, "Ford"), "Fordson Major")
        XCTAssertEqual(model("1999 Mercedes-Benzine Special", 1999, "Mercedes-Benz"), "Mercedes-Benzine Special")
    }

    func testMakeNotAtTheFrontStays() {
        XCTAssertEqual(model("1977 K5 Blazer by Chevrolet", 1977, "Chevrolet"), "K5 Blazer by Chevrolet")
    }

    func testFallsBackToTheFullTitleWhenNothingWouldRemain() {
        XCTAssertEqual(model("2027 Chevrolet", 2027, "Chevrolet"), "2027 Chevrolet")
        XCTAssertEqual(model("Land Rover", nil, "Land Rover"), "Land Rover")
        XCTAssertEqual(model("1972", 1972, nil), "1972")
    }

    func testSeparatorsAfterTheMakeAreTrimmed() {
        XCTAssertEqual(model("2027 Chevrolet - Corvette ZR1X", 2027, "Chevrolet"), "Corvette ZR1X")
        XCTAssertEqual(model("  2027  Chevrolet  Corvette ", 2027, "Chevrolet"), "Corvette")
    }

    func testBlankMakeIsIgnored() {
        XCTAssertEqual(model("2027 Chevrolet Corvette", 2027, "  "), "Chevrolet Corvette")
    }
}
