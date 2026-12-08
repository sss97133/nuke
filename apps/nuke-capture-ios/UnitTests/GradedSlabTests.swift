import XCTest
@testable import NukeCapture

/// The graded slab (owner, 2026-12-08: "I hate the cases. They aren't slabs."): the label prints the identity once,
/// one secondary line that repeats nothing, and a certificate the barcode carries; the card sits in a real well.
final class GradedSlabTests: XCTestCase {
    private func stat(_ label: String, _ value: String, _ field: String) -> CardFace.Stat {
        CardFace.Stat(label: label, value: value, field: field, basis: "record")
    }

    func testIdentityLineIsYearAndMakeOnceAndTheModelLineCarriesNeither() {
        XCTAssertEqual(GradedSlab.identityLine(year: "1979", make: "Porsche"), "1979 · PORSCHE")
        XCTAssertEqual(GradedSlab.identityLine(year: nil, make: "BMW"), "BMW")
        XCTAssertNil(GradedSlab.identityLine(year: nil, make: " "))
        // Every fixture's printed model line leaves the year and the make to the identity line.
        for car in TradingCardFixtures.cars {
            let p = TradingCardFixtures.print(car)
            if let y = p.year { XCTAssertFalse(p.name.contains(y), "\(p.name) repeats \(y)") }
        }
    }

    func testSecondaryLineIsAtMostTwoSpecsAndNeverRepeatsTheName() {
        let stats = [stat("Engine", "6.2-liter LT1 V8", "engine_size"), stat("Trans", "7-Speed Manual", "transmission"),
                     stat("Miles", "12,000", "mileage"), stat("Color", "Torch Red", "color")]
        let picked = GradedSlab.specs(stats, name: "Corvette Stingray Coupe Z51 3LT 7-Speed")
        XCTAssertEqual(picked.map(\.label), ["Miles", "Engine"], "the gearbox is in the name, so it is left off")
        XCTAssertEqual(picked.map(GradedSlab.specText), ["12,000 mi", "6.2-liter LT1 V8"])
        XCTAssertEqual(GradedSlab.specs(stats, name: "930 Turbo").map(\.label), ["Miles", "Trans"])
        XCTAssertTrue(GradedSlab.specs([stat("Miles", "Unknown", "mileage")], name: "X").isEmpty)
    }

    func testCertificateIsTheIdsFirstEightAndTheBarcodeCarriesIt() throws {
        let id = try XCTUnwrap(UUID(uuidString: "309dc673-3dac-476f-88a7-82c9a7e5d025"))
        XCTAssertEqual(GradedSlab.cert(id), "309DC673")
        XCTAssertNil(GradedSlab.cert(nil))
        let bars = try XCTUnwrap(GradedSlab.barcode("309DC673"))
        XCTAssertGreaterThan(bars.size.width, bars.size.height)
    }

    func testTheCardSitsInItsWellBelowTheLabelInsideTheBlock() {
        let card = GradedSlabLayout.card
        XCTAssertGreaterThan(card.width, 50)
        XCTAssertGreaterThan(card.height, card.width, "the card stays upright in the well")
        let used = 2 * GradedSlabLayout.rim + GradedSlabLayout.labelHeight + GradedSlabLayout.gap
            + 2 * GradedSlabLayout.wellPad + card.height
        XCTAssertEqual(used, 88, accuracy: 0.0001)
        XCTAssertGreaterThan(GradedSlabLayout.wellPad, 0, "a visible gap between the card and the acrylic")
    }

    func testTheGradedSlabIsTheDefaultCardAndTheOtherFramesStayPinnable() {
        guard ProcessInfo.processInfo.environment["NUKE_DEBUG_CARD_FRAME"] == nil else { return }
        XCTAssertEqual(TradingCardChoice.frame(pinned: TradingCardChoice.standard, face: nil), .graded)
        XCTAssertEqual(TradingCardChoice.frame(pinned: "arcane", face: nil), .arcane)
        XCTAssertNil(TradingCardChoice.frame(pinned: TradingCardChoice.classic, face: nil))
        XCTAssertTrue(TradingCardFrame.graded.printedZones.isSuperset(of: [.state, .source, .analysis, .name, .move, .set, .art, .imprint]))
    }

    func testArtGateKeepsTheWholeVehicleInsideA3x2CropAndRanksFrontThreeQuarterFirst() throws {
        // The 1979 930 Turbo, gallery position 1 (1200 x 799): vehicle box from the mockup's segmentation.
        let porsche = CardArtGate.Photo(pixelSize: CGSize(width: 1200, height: 799),
                                        vehicleBox: CGRect(x: 0.081, y: 0.283, width: 0.857, height: 0.489),
                                        angle: .frontThreeQuarter, isDetailOrInteriorOrDocument: false, hasPeople: false)
        let profile = CardArtGate.Photo(pixelSize: CGSize(width: 1200, height: 799),
                                        vehicleBox: CGRect(x: 0.096, y: 0.279, width: 0.812, height: 0.421),
                                        angle: .profile, isDetailOrInteriorOrDocument: false, hasPeople: false)
        guard case let .eligible(crop, rank) = CardArtGate.judge(porsche, windowAspect: 1.5, minWindowPixels: 600) else {
            return XCTFail("the front 3/4 passes")
        }
        XCTAssertEqual(rank, 0)
        XCTAssertEqual(crop.width * 1200 / (crop.height * 799), 1.5, accuracy: 0.01, "the crop has the window's 3:2 shape")
        let box = try XCTUnwrap(porsche.vehicleBox)
        XCTAssertTrue(crop.insetBy(dx: -0.001, dy: -0.001).contains(box), "the whole vehicle is inside the crop")
        XCTAssertEqual(CardArtGate.choose([profile, porsche], windowAspect: 1.5, minWindowPixels: 600)?.index, 1)
    }

    func testArtGateRejectsAndNeverGuesses() {
        let noBox = CardArtGate.Photo(pixelSize: CGSize(width: 1200, height: 799), vehicleBox: nil, angle: .frontThreeQuarter,
                                      isDetailOrInteriorOrDocument: false, hasPeople: false)
        XCTAssertEqual(CardArtGate.judge(noBox, windowAspect: 1.5, minWindowPixels: 600), .rejected(reason: "no vehicle box stored"))
        let cut = CardArtGate.Photo(pixelSize: CGSize(width: 1200, height: 799),
                                    vehicleBox: CGRect(x: 0.0, y: 0.2, width: 0.9, height: 0.6),
                                    angle: .profile, isDetailOrInteriorOrDocument: false, hasPeople: false)
        XCTAssertEqual(CardArtGate.judge(cut, windowAspect: 1.5, minWindowPixels: 600), .rejected(reason: "vehicle touches the frame edge"))
        let people = CardArtGate.Photo(pixelSize: CGSize(width: 1200, height: 799),
                                       vehicleBox: CGRect(x: 0.2, y: 0.3, width: 0.5, height: 0.3),
                                       angle: .frontThreeQuarter, isDetailOrInteriorOrDocument: false, hasPeople: true)
        XCTAssertEqual(CardArtGate.judge(people, windowAspect: 1.5, minWindowPixels: 600), .rejected(reason: "people in frame"))
        let unknownPeople = CardArtGate.Photo(pixelSize: CGSize(width: 1200, height: 799),
                                              vehicleBox: CGRect(x: 0.2, y: 0.3, width: 0.5, height: 0.3),
                                              angle: .frontThreeQuarter, isDetailOrInteriorOrDocument: false, hasPeople: nil)
        XCTAssertEqual(CardArtGate.judge(unknownPeople, windowAspect: 1.5, minWindowPixels: 600), .rejected(reason: "people not analysed"))
        // A close-up whose vehicle spans a very wide, tall box cannot fit a 3:2 crop inside the photo.
        let huge = CardArtGate.Photo(pixelSize: CGSize(width: 1200, height: 799),
                                     vehicleBox: CGRect(x: 0.02, y: 0.02, width: 0.96, height: 0.96),
                                     angle: .other, isDetailOrInteriorOrDocument: false, hasPeople: false)
        XCTAssertEqual(CardArtGate.judge(huge, windowAspect: 1.5, minWindowPixels: 600),
                       .rejected(reason: "no crop of the window's shape holds the vehicle"))
        XCTAssertNil(CardArtGate.choose([noBox, cut, people], windowAspect: 1.5, minWindowPixels: 600), "no photo passes: the fallback")
    }
}
