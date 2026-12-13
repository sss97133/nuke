// CardCompactTests.swift — the printed card under its full size (CardCompact.swift): which zones each frame prints
// in a two-across browse cell, the order its stack takes from the frame's layer rows, and that the stack's text fits
// the card with the longest name the fixtures carry.

import XCTest
import SwiftUI
@testable import NukeCapture

@MainActor
final class CardCompactTests: XCTestCase {
    /// A two-across browse cell on a 402 pt phone (ExploreBrowseDensity.cellWidth), in points to the card millimetre.
    private let cell: CGFloat = 189.0 / 63
    private let rules = CardDensity.builtIn
    private let boxFrames: [TradingCardFrame] = [.creature, .battle, .stages, .house, .arcane]

    private func kit(_ print: TradingCardPrint, frame: TradingCardFrame, width: CGFloat) -> CardKit {
        CardKit(u: width / 63, print: print, onOpen: {}, onPrice: nil, onDrill: nil, openURL: { _ in }, frame: frame)
    }

    /// A fixture car's print under another title: the frame, face and foil stay the row's own.
    private func print(_ key: String, title: String, noReserve: Bool = true, kind: ExploreFeedItem.Kind = .live,
                       ends: TimeInterval = 12 * 86_400 + 23 * 3_600) -> TradingCardPrint {
        let car = TradingCardFixtures.car(key)
        let o = car.print.item
        var item = ExploreFeedItem(id: o.id, kind: kind, title: title, image: nil, amount: 1_250_000,
                                   amountLabel: "Current bid", endsAt: Date().addingTimeInterval(ends),
                                   source: "Bring a Trailer", location: "Rancho Santa Margarita, California",
                                   facts: noReserve ? "No reserve" : nil, seen: nil, vehicleId: o.vehicleId,
                                   year: o.year, make: o.make, model: o.model, link: nil)
        item.noReserve = noReserve
        return TradingCardPrint(item: item, face: car.print.face, foil: car.print.foil, rail: nil)
    }

    func testOnlyTheFullStepPrintsEveryZone() {
        let p = TradingCardFixtures.car("tech").print
        XCTAssertTrue(kit(p, frame: .battle, width: 380).printsEveryZone)
        XCTAssertFalse(kit(p, frame: .battle, width: 250).printsEveryZone)   // mid: ranks to 5
        XCTAssertFalse(kit(p, frame: .battle, width: 189).printsEveryZone)   // thumb: ranks to 2
    }

    func testTheMillimetreBoxFramesTakeTheCompactBody() {
        XCTAssertEqual(TradingCardFrame.allCases.filter { !$0.flowsItself }, boxFrames)
    }

    /// One assertion per frame at 189 pt: the decision zones and nothing ranked above the thumb step.
    func testEachFrameAtTwoAcrossPrintsOnlyTheThumbZones() {
        for frame in boxFrames {
            XCTAssertEqual(CardCompactZones.printed(frame, u: cell, rules: rules),
                           ["art", "state", "name", "price", "analysis", "source"], frame.rawValue)
        }
    }

    func testEachFrameAtTheMidStepAddsFigureMakeAndLocationOnly() {
        for frame in boxFrames {
            let zones = CardCompactZones.printed(frame, u: 250.0 / 63, rules: rules)
            XCTAssertEqual(zones.contains("figure"), frame.figureZone != nil, frame.rawValue)
            XCTAssertTrue(zones.contains("make") && zones.contains("location"), frame.rawValue)
            XCTAssertFalse(zones.contains("specs") || zones.contains("set"), frame.rawValue)
        }
    }

    /// Every zone key the compact body can print is one the frame declares (CardKit.zone asserts it in debug runs).
    func testTheFigureZoneIsOneTheFrameDeclares() {
        for frame in TradingCardFrame.allCases {
            guard let key = frame.figureZone else { continue }
            XCTAssertTrue(CardZoneKey(rawValue: key).map { frame.printedZones.contains($0) } == true, frame.rawValue)
        }
        for frame in boxFrames {
            for key in ["state", "move", "move2", "analysis", "source", "set", "make"] {
                XCTAssertTrue(CardZoneKey(rawValue: key).map { frame.printedZones.contains($0) } == true, "\(frame.rawValue) \(key)")
            }
        }
    }

    private func layer(_ frame: String, _ key: String, _ ord: Int, _ zone: String, _ y: Double) -> CardFrameLayer {
        CardFrameLayer(frame_key: frame, layer_key: key, ord: ord, zone_key: zone, material: "type",
                       x_mm: 0, y_mm: y, w_mm: 10, h_mm: 5, driven_by: "", reasoning: "")
    }

    func testTheStackTakesItsOrderFromTheFramesLayerRows() {
        // Battle's rows (card_frame_layers, 2026-12-04): the art at 11 mm, the name banner at 55.5, the skill panel under it.
        let battle = [layer("battle", "art", 5, "art", 11), layer("battle", "art_foil", 6, "art", 11),
                      layer("battle", "name_banner", 11, "name", 55.5), layer("battle", "skill_panel", 12, "move", 64.6),
                      layer("battle", "set_line", 15, "set", 82.8)]
        XCTAssertEqual(CardCompactOrder.blocks(.battle, layers: battle), [.art, .name, .price, .foot])
        // Stages: the art and the price ladder start level at 11 mm; the art prints first (ord 6 before 8).
        let stages = [layer("stages", "name_bar", 4, "name", 3.6), layer("stages", "art", 6, "art", 11),
                      layer("stages", "ladder", 8, "move", 11)]
        XCTAssertEqual(CardCompactOrder.blocks(.stages, layers: stages), [.name, .art, .price, .foot])
        // A row moved in the table moves the block: the name under the art.
        let moved = [layer("creature", "name", 4, "name", 44), layer("creature", "art", 8, "art", 6),
                     layer("creature", "move", 12, "move", 50)]
        XCTAssertEqual(CardCompactOrder.blocks(.creature, layers: moved), [.art, .name, .price, .foot])
    }

    func testAFrameWithARowMissingKeepsTheBuiltInOrder() {
        XCTAssertEqual(CardCompactOrder.blocks(.battle, layers: []), [.art, .name, .price, .foot])
        XCTAssertEqual(CardCompactOrder.blocks(.arcane, layers: [layer("arcane", "art", 6, "art", 10.9)]),
                       [.name, .art, .price, .foot])
        // Another frame's rows say nothing about this one.
        XCTAssertEqual(CardCompactOrder.blocks(.creature, layers: [layer("battle", "art", 5, "art", 11)]),
                       [.name, .art, .price, .foot])
    }

    private func fitted(_ view: AnyView) -> CGFloat {
        let host = UIHostingController(rootView: view)
        return host.sizeThatFits(in: CGSize(width: 1_000, height: 10_000)).height
    }

    /// One measurement per frame at 189 pt: with the art at its floor, the name, the price and the foot are no taller
    /// than the card, for the longest fixture name and for a name three times as long.
    func testEachFramesStackFitsATwoAcrossCell() {
        let titles = ["1967 Chevrolet Corvette Convertible L68 427/400",
                      "1987 Toyota Land Cruiser FJ60 4-Speed Turbodiesel Conversion Expedition Camper With Factory Winch"]
        for frame in boxFrames {
            for title in titles {
                let body = CardCompactBody(k: kit(print("tech", title: title), frame: frame, width: 189), frame: frame,
                                           art: AnyView(Color.clear))
                let fit = body.fit
                let height = fitted(fit.stack)
                XCTAssertGreaterThan(height, 0, frame.rawValue)
                XCTAssertLessThanOrEqual(height, fit.room, "\(frame.rawValue): \(title)")
            }
        }
    }

    /// The longest price label: a lot in its last hour prints its bid's age ("Bid on record · 3m ago"), which goes
    /// over the amount in a two-across cell. The stack still fits with the longest fixture name.
    func testEachFramesStackFitsWithTheLastHourLabel() {
        for frame in boxFrames {
            let base = print("tech", title: "1967 Chevrolet Corvette Convertible L68 427/400", ends: 25 * 60)
            var item = base.item
            item.recordUpdatedAt = Date().addingTimeInterval(-3 * 60)
            XCTAssertTrue(ExploreCardOverlay.priceLabel(item: item, now: Date()).hasPrefix("Bid on record · "))
            let p = TradingCardPrint(item: item, face: base.face, foil: base.foil, rail: nil)
            let fit = CardCompactBody(k: kit(p, frame: frame, width: 189), frame: frame, art: AnyView(Color.clear)).fit
            XCTAssertLessThanOrEqual(fitted(fit.stack), fit.room, frame.rawValue)
        }
    }

    /// The same at the mid step (250 pt), where the horsepower, the make's mark and the location print too.
    func testEachFramesStackFitsAtTheMidStep() {
        for frame in boxFrames {
            let p = print("creature", title: "1987 Toyota Land Cruiser FJ60 4-Speed")
            let fit = CardCompactBody(k: kit(p, frame: frame, width: 250), frame: frame, art: AnyView(Color.clear)).fit
            XCTAssertLessThanOrEqual(fitted(fit.stack), fit.room, frame.rawValue)
        }
    }

    /// The graded slab in a two-across cell: its label prints the state, the venue's mark, the price and the grade
    /// box, and leaves the certificate and the specs to the full card (GradedFrame's compact label).
    func testTheGradedSlabInATwoAcrossCellPrintsTheThumbZonesOnly() {
        let small = kit(TradingCardFixtures.car("tech").print, frame: .graded, width: 189)
        XCTAssertFalse(small.printsEveryZone)
        for zone in ["state", "source", "price", "name", "art", "analysis"] { XCTAssertTrue(small.prints(zone), zone) }
        for zone in ["imprint", "specs", "set"] { XCTAssertFalse(small.prints(zone), zone) }
        let full = kit(TradingCardFixtures.car("tech").print, frame: .graded, width: 380)
        XCTAssertTrue(full.printsEveryZone)
        XCTAssertTrue(full.prints("imprint"))
    }
}
