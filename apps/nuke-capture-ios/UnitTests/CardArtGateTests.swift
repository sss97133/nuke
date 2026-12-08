import XCTest
@testable import NukeCapture

final class CardArtGateTests: XCTestCase {
    private func frame(_ box: (Double, Double, Double, Double)?, people: Bool? = false, shot: CardArtGate.Shot? = .wholeVehicle,
                       view: CardArtGate.View? = .unknown, w: Int = 1200, h: Int = 800) -> CardArtGate.Frame {
        CardArtGate.Frame(id: nil, image_url: nil, bbox: box.map { CardArtGate.Box(x1: $0.0, y1: $0.1, x2: $0.2, y2: $0.3) },
                          pixel_width: w, pixel_height: h, people_present: people, view_class: view, shot_type: shot)
    }

    func testDecodesTheStoredColumns() throws {
        let json = #"[{"id":"a","image_url":"u","bbox":{"x1":0.3,"y1":0.3,"x2":0.7,"y2":0.75,"conf":0.9,"class":"car"},"pixel_width":1200,"pixel_height":800,"people_present":false,"view_class":"front_three_quarter","shot_type":"whole_vehicle"}]"#
        let rows = try JSONDecoder().decode([CardArtGate.Frame].self, from: Data(json.utf8))
        XCTAssertEqual(rows.first?.view_class, .frontThreeQuarter)
        XCTAssertEqual(rows.first?.bbox?.x2, 0.7)
    }

    func testANearSquareVehicleFillsTheSquareWindowWithTheWholeVehicleInside() {
        guard case let .eligible(t, crop, rank) = CardArtGate.judge(frame((0.3, 0.3, 0.7, 0.75), view: .frontThreeQuarter)) else {
            return XCTFail("a whole, near-square vehicle is card art")
        }
        XCTAssertEqual(t, .fill)
        XCTAssertEqual(rank, 0)
        XCTAssertEqual(crop.width * 1200, crop.height * 800, accuracy: 1, "the crop has the window's shape")
        XCTAssertLessThanOrEqual(crop.minX, 0.3); XCTAssertGreaterThanOrEqual(crop.maxX, 0.7)
        XCTAssertLessThanOrEqual(crop.minY, 0.3); XCTAssertGreaterThanOrEqual(crop.maxY, 0.75)
    }

    func testAWideVehicleIsFittedOverItsOwnBlurNeverCut() {
        guard case let .eligible(t, crop, _) = CardArtGate.judge(frame((0.08, 0.35, 0.92, 0.7), view: .side)) else {
            return XCTFail("a whole side view is still card art")
        }
        XCTAssertEqual(t, .fit)
        XCTAssertLessThanOrEqual(crop.minX, 0.08); XCTAssertGreaterThanOrEqual(crop.maxX, 0.92)
        XCTAssertEqual(crop.height, 1, accuracy: 0.001, "the fit keeps the photo's full height, so the blur band is small")
    }

    func testChoosePrefersFillThenViewRank() {
        let side = frame((0.08, 0.35, 0.92, 0.7), view: .side)
        let rear = frame((0.3, 0.3, 0.7, 0.75), view: .rearThreeQuarter)
        let front = frame((0.3, 0.3, 0.7, 0.75), view: .frontThreeQuarter)
        XCTAssertEqual(CardArtGate.choose([side, rear, front])?.index, 2)
        XCTAssertEqual(CardArtGate.choose([side, rear])?.index, 1)
        XCTAssertEqual(CardArtGate.choose([side])?.treatment, .fit)
    }

    func testRejectsAndNeverGuesses() {
        XCTAssertEqual(CardArtGate.judge(frame((0.3, 0.3, 0.7, 0.75), people: nil)), .rejected(reason: "not measured"))
        XCTAssertEqual(CardArtGate.judge(frame((0.3, 0.3, 0.7, 0.75), people: true)), .rejected(reason: "people in frame"))
        XCTAssertEqual(CardArtGate.judge(frame(nil, shot: .noVehicle)), .rejected(reason: "no vehicle in frame"))
        XCTAssertEqual(CardArtGate.judge(frame((0, 0, 1, 1), shot: .detail)), .rejected(reason: "detail shot"))
        XCTAssertEqual(CardArtGate.judge(frame((0.0, 0.3, 0.7, 0.75), shot: .partialVehicle)), .rejected(reason: "vehicle cut by the frame edge"))
        XCTAssertEqual(CardArtGate.judge(frame((0.3, 0.3, 0.7, 0.75), w: 400, h: 300)), .rejected(reason: "too little resolution for the window"))
        XCTAssertNil(CardArtGate.choose([frame((0.3, 0.3, 0.7, 0.75), people: true)]))
    }
}
