import XCTest
@testable import NukeCapture

/// The graded slab (owner, 2026-12-08: "I hate the cases. They aren't slabs.", then v3 "fix them better"): a portrait
/// slab whose label is built round the grade (UNGRADED until Nuke has one), the lot and a certificate the barcode
/// carries; in the well a card of three zones (name once, square art, three stats).
final class GradedSlabTests: XCTestCase {
    private func stat(_ label: String, _ value: String, _ field: String) -> CardFace.Stat {
        CardFace.Stat(label: label, value: value, field: field, basis: "record")
    }

    func testTheNameLineCarriesYearMakeAndModelOnce() {
        // The printed model line leaves the year and the make to the name line's own year and make.
        for car in TradingCardFixtures.cars {
            let p = TradingCardFixtures.print(car)
            if let y = p.year { XCTAssertFalse(p.name.contains(y), "\(p.name) repeats \(y)") }
            if let m = p.make { XCTAssertFalse(p.name.lowercased().hasPrefix(m.lowercased() + " "), "\(p.name) repeats \(m)") }
        }
    }

    func testTheStatRowIsAtMostThreeSpecsAndNeverRepeatsTheName() {
        let stats = [stat("Engine", "6.2-liter LT1 V8", "engine_size"), stat("Trans", "7-Speed Manual", "transmission"),
                     stat("Miles", "12,000", "mileage"), stat("Color", "Torch Red", "color")]
        let picked = GradedSlab.specs(stats, name: "Corvette Stingray Coupe Z51 3LT 7-Speed", limit: 3)
        XCTAssertEqual(picked.map(\.label), ["Miles", "Engine", "Color"], "the gearbox is in the name, so it is left off")
        XCTAssertEqual(GradedSlab.specs(stats, name: "930 Turbo", limit: 3).map(\.label), ["Miles", "Trans", "Engine"])
        XCTAssertTrue(GradedSlab.specs([stat("Miles", "Unknown", "mileage")], name: "X", limit: 3).isEmpty)
    }

    func testTheGradePrintsOnlyARealValueAndOtherwiseTheUngradedState() {
        XCTAssertNil(GradedSlab.gradeText(nil), "no grade: the label prints UNGRADED, never a number")
        XCTAssertEqual(GradedSlab.gradeText(9), "9")
        XCTAssertEqual(GradedSlab.gradeText(8.5), "8.5")
        XCTAssertEqual(GradedSlab.gradeText(8.74), "8.5")
        XCTAssertNil(GradedSlab.gradeText(0))
        XCTAssertNil(GradedSlab.gradeText(11))
        XCTAssertNil(GradedSlab.gradeText(.nan))
        // No reader produces a grade yet, so every fixture prints the ungraded state.
        for car in TradingCardFixtures.cars { XCTAssertNil(TradingCardFixtures.print(car).grade) }
    }

    func testCertificateIsTheIdsFirstEightAndTheBarcodeCarriesIt() throws {
        let id = try XCTUnwrap(UUID(uuidString: "309dc673-3dac-476f-88a7-82c9a7e5d025"))
        XCTAssertEqual(GradedSlab.cert(id), "309DC673")
        XCTAssertNil(GradedSlab.cert(nil))
        let bars = try XCTUnwrap(GradedSlab.barcode("309DC673"))
        XCTAssertGreaterThan(bars.size.width, bars.size.height)
    }

    func testTheCardSitsInItsWellBelowTheLabelAndItsArtWindowIsSquare() {
        let card = GradedSlabLayout.card
        XCTAssertGreaterThan(card.width, 50)
        XCTAssertGreaterThan(card.height, card.width, "the card stays upright (portrait) in the well")
        let used = 2 * GradedSlabLayout.rim + GradedSlabLayout.labelHeight + GradedSlabLayout.gap
            + 2 * GradedSlabLayout.wellPad + card.height
        XCTAssertEqual(used, 88, accuracy: 0.0001)
        XCTAssertGreaterThan(GradedSlabLayout.wellPad, 0, "a visible gap between the card and the acrylic")
        XCTAssertEqual(GradedSlabLayout.artAspect, CardArtGate.windowAspect, "the window is the gate's window")
        let faceWidth = card.width - 2 * GradedSlabLayout.cardBorder
        XCTAssertEqual(GradedSlabLayout.artHeight, faceWidth, accuracy: 0.6, "the square art spans the face")
    }

    func testDefaultIsTheServerFrameAndAStoredPinIsExplicit() {
        guard ProcessInfo.processInfo.environment["NUKE_DEBUG_CARD_FRAME"] == nil else { return }
        XCTAssertEqual(TradingCardChoice.standard, TradingCardChoice.rule)
        XCTAssertEqual(TradingCardChoice.frame(pinned: TradingCardChoice.standard, face: nil), .house)
        for car in TradingCardFixtures.cars {
            XCTAssertEqual(TradingCardChoice.frame(pinned: TradingCardChoice.standard, face: car.print.face), car.frame)
        }
        XCTAssertEqual(TradingCardChoice.frame(pinned: "graded", face: nil), .graded)
        XCTAssertEqual(TradingCardChoice.frame(pinned: "tech", face: nil, showcase: true), .tech)
        XCTAssertEqual(TradingCardChoice.frame(pinned: "arcane", face: nil), .arcane)
        XCTAssertNil(TradingCardChoice.frame(pinned: TradingCardChoice.classic, face: nil))
        XCTAssertTrue(TradingCardFrame.graded.printedZones.isSuperset(of: [.state, .source, .set, .make, .name, .move, .art, .imprint]))
    }
}
