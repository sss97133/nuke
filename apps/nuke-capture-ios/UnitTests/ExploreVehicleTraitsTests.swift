// ExploreVehicleTraitsTests.swift — configuration parsing and the card's one short phrase.
// A year/family cohort placement is still a loose match and never a "cheap" buy verdict, and no
// person's opinion is written into the app.

import XCTest
@testable import NukeCapture

final class ExploreVehicleTraitsTests: XCTestCase {
    private func item(id: String = "ask:x", title: String = "1972 Chevrolet 3500",
                      year: Int? = 1972, make: String? = "Chevrolet", model: String? = "3500",
                      facts: String? = nil, listingTitle: String? = nil, condition: String? = nil,
                      amount: Double? = 3_000) -> ExploreFeedItem {
        var out = ExploreFeedItem(id: id, kind: .classified, title: title, image: nil, amount: amount,
                                  amountLabel: "Asking", endsAt: nil, source: "Craigslist",
                                  location: "Cotati, CA", facts: facts, seen: nil, vehicleId: nil,
                                  year: year, make: make, model: model, link: nil)
        out.listingTitle = listingTitle
        out.condition = condition
        return out
    }

    func testSeriesEncodesGMDriveAndDoesNotGuessABare3500OrF250() {
        XCTAssertEqual(ExploreVehicleTraits.of(item(title: "1972 Chevrolet C20 Pickup", model: "C20")).drive?.value, .two)
        XCTAssertEqual(ExploreVehicleTraits.of(item(title: "1972 Chevrolet C20 Pickup", model: "C20")).drive?.origin, "Model series")
        XCTAssertEqual(ExploreVehicleTraits.of(item(title: "1977 Chevrolet Blazer K5", year: 1977, model: "Blazer K5")).drive?.value, .four)
        XCTAssertNil(ExploreVehicleTraits.of(item(title: "1972 Chevrolet 3500", model: "3500")).drive)
        XCTAssertNil(ExploreVehicleTraits.of(item(title: "1970 Ford F-250", year: 1970, make: "Ford", model: "F-250")).drive)
    }

    func testExplicitListingTextBeatsSeriesAndConflictsCancel() {
        let two = item(title: "1972 Chevrolet 3500", listingTitle: "1972 Chevy 3500 2wd flatbed")
        XCTAssertEqual(ExploreVehicleTraits.of(two).drive?.value, .two)
        XCTAssertEqual(ExploreVehicleTraits.of(two).drive?.origin, "Listing text")
        XCTAssertEqual(ExploreVehicleTraits.of(two).bed?.value, .flatbed)
        let four = item(listingTitle: "K20 4x4 fleetside")
        XCTAssertEqual(ExploreVehicleTraits.of(four).drive?.value, .four)
        XCTAssertEqual(ExploreVehicleTraits.of(four).bed?.value, .factory)
        XCTAssertNil(ExploreVehicleTraits.of(item(listingTitle: "2wd 4x4 flatbed")).drive, "conflicting drive tokens")
    }

    func testConditionIsOnlyTheBoardField() {
        let with = item(listingTitle: "beat flatbed", condition: "fair")
        XCTAssertEqual(ExploreVehicleTraits.of(with).condition?.value, "fair")
        XCTAssertEqual(ExploreVehicleTraits.of(with).condition?.origin, "Listing condition")
        XCTAssertNil(ExploreVehicleTraits.of(item(listingTitle: "beat and ugly 2wd")).condition)
    }

    func testNoCardCarriesAnOpinionWrittenIntoTheApp() {
        let truck = item(listingTitle: "1972 Chevy 3500 2wd flatbed")
        XCTAssertNil(ExploreUserNote.matching(truck))
        let rail = ExplorePriceRail.plain(caption: ExplorePriceRail.noOpinion)
        XCTAssertEqual(ExploreCardCopy.phrase(item: truck, rail: rail), ExplorePriceRail.noOpinion)
        XCTAssertEqual(ExploreCardCopy.inline(item: truck, rail: rail),
                       LiveBoardView.bidNumber(3_000) + " · " + ExplorePriceRail.noOpinion)
    }

    func testKnownRecordsMatchThePreviewFixtures() {
        let c20 = item(title: "1972 Chevrolet C20 Pickup", model: "C20", listingTitle: nil, amount: 9_000)
        XCTAssertEqual(ExploreVehicleTraits.of(c20).drive?.value, .two)
        let k5 = item(title: "1977 Chevrolet Blazer K5", year: 1977, model: "Blazer K5", amount: 189_000)
        XCTAssertEqual(ExploreVehicleTraits.of(k5).drive?.value, .four)
        let f250 = item(title: "1970 Ford F-250 Custom Explorer", year: 1970, make: "Ford", model: "F-250", amount: 5_800)
        XCTAssertNil(ExploreVehicleTraits.of(f250).drive)
    }

    func testALowAskAloneIsNeverACheapBuy() {
        var ask = item(title: "1968 Chevrolet Corvette", year: 1968, model: "Corvette", amount: 1_000)
        // Default helper already uses year/make/model; keep it a Corvette with no flatbed.
        ask.listingTitle = nil
        let rail = ExplorePriceRail.cohort(ask: 1_000, position: nil)
        XCTAssertFalse((ExploreCardCopy.phrase(item: ask, rail: rail) ?? "").lowercased().contains("cheap"))
        XCTAssertFalse((ExploreCardCopy.inline(item: ask, rail: rail)).lowercased().contains("cheap"))
    }
}
