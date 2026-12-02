// ExploreVehicleTraitsTests.swift — configuration parsing and the expert-note parts verdict.
// A year/family cohort placement is still a loose match and never a "cheap" buy verdict.
// "Worth more as parts" only appears when a named note matches 2WD + flatbed on the 1967–72
// GM one-ton class, and the $500 floor is labelled as that note, not as Nuke data.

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

    func testPartsVerdictNeedsClassAndConfigurationAndIsLabelledAUserNote() {
        let truck = item(listingTitle: "1972 Chevy 3500 2wd flatbed")
        XCTAssertTrue(ExploreUserNote.partsVerdict(for: truck))
        let note = ExploreUserNote.matching(truck)
        XCTAssertEqual(note?.author, "Skylar")
        XCTAssertEqual(note?.kind, "Expert note")
        XCTAssertEqual(note?.partsFloor, 500)
        XCTAssertEqual(note?.credit, "Expert note · Skylar")
        XCTAssertEqual(ExploreCardCopy.phrase(item: truck, rail: .plain(caption: ExplorePriceRail.noOpinion)),
                       "Worth more as parts")
        XCTAssertEqual(ExploreCardCopy.inline(item: truck, rail: .plain(caption: ExplorePriceRail.noOpinion)),
                       LiveBoardView.bidNumber(3_000) + " · Worth more as parts")
        XCTAssertFalse(ExploreCardCopy.inline(item: truck, rail: .plain(caption: ExplorePriceRail.noOpinion))
                        .lowercased().contains("cheap"))
        XCTAssertLessThanOrEqual("Worth more as parts".split(separator: " ").count, 5)
    }

    func testPartsVerdictDoesNotFireWithout2WDFlatbedOrOnTheWrongClass() {
        XCTAssertFalse(ExploreUserNote.partsVerdict(for: item(listingTitle: nil)), "bare 3500, no drive or bed")
        XCTAssertFalse(ExploreUserNote.partsVerdict(for: item(listingTitle: "1972 Chevy 3500 4x4 flatbed")), "4WD")
        XCTAssertFalse(ExploreUserNote.partsVerdict(for: item(listingTitle: "1972 Chevy 3500 2wd fleetside")), "factory bed")
        XCTAssertFalse(ExploreUserNote.partsVerdict(for: item(title: "1972 Chevrolet C20", model: "C20",
                                                              listingTitle: "C20 2wd flatbed")), "not one-ton")
        XCTAssertFalse(ExploreUserNote.partsVerdict(for: item(title: "1968 Chevrolet Corvette", year: 1968,
                                                              model: "Corvette", amount: 1_000)))
        XCTAssertFalse(ExploreUserNote.partsVerdict(for: item(year: 1977, listingTitle: "1977 Chevy 3500 2wd flatbed")),
                       "outside 1967–72")
        XCTAssertFalse(ExploreUserNote.partsVerdict(for: item(make: "Ford", model: "F-350",
                                                              listingTitle: "1972 Ford F-350 2wd flatbed")))
    }

    func testKnownRecordsMatchThePreviewFixtures() {
        let c3500 = item(id: "ask:f8d29aeb", title: "1972 Chevrolet 3500", listingTitle: "1972 Chevy 3500 2wd flatbed")
        XCTAssertTrue(ExploreUserNote.partsVerdict(for: c3500))
        XCTAssertEqual(ExploreCardCopy.inline(item: c3500, rail: .plain(caption: ExplorePriceRail.noOpinion)),
                       LiveBoardView.bidNumber(3_000) + " · Worth more as parts")
        let c20 = item(title: "1972 Chevrolet C20 Pickup", model: "C20", listingTitle: nil, amount: 9_000)
        XCTAssertFalse(ExploreUserNote.partsVerdict(for: c20))
        XCTAssertEqual(ExploreVehicleTraits.of(c20).drive?.value, .two)
        let k5 = item(title: "1977 Chevrolet Blazer K5", year: 1977, model: "Blazer K5", amount: 189_000)
        XCTAssertEqual(ExploreVehicleTraits.of(k5).drive?.value, .four)
        let f250 = item(title: "1970 Ford F-250 Custom Explorer", year: 1970, make: "Ford", model: "F-250", amount: 5_800)
        XCTAssertNil(ExploreVehicleTraits.of(f250).drive)
    }

    func testLowAskAloneIsNotAPartsVerdictOrACheapBuy() {
        var ask = item(title: "1968 Chevrolet Corvette", year: 1968, model: "Corvette", amount: 1_000)
        // Default helper already uses year/make/model; keep it a Corvette with no flatbed.
        ask.listingTitle = nil
        let rail = ExplorePriceRail.cohort(ask: 1_000, position: nil)
        XCTAssertFalse(ExploreUserNote.partsVerdict(for: ask))
        XCTAssertFalse((ExploreCardCopy.phrase(item: ask, rail: rail) ?? "").lowercased().contains("cheap"))
        XCTAssertFalse((ExploreCardCopy.inline(item: ask, rail: rail)).lowercased().contains("cheap"))
    }
}
