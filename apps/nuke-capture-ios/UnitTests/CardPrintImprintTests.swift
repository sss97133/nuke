import XCTest
@testable import NukeCapture

final class CardPrintImprintTests: XCTestCase {
    func testRegistryBoxesSitInTheSlabWithTheLabelAboveTheCardAtFeedAndCompactWidths() {
        let face = CardFrameLayer(frame_key: "*", layer_key: "board", ord: 0, zone_key: nil, material: "board",
                                  x_mm: 0, y_mm: 0, w_mm: 63, h_mm: 88, driven_by: "fixed", reasoning: "")
        let imprint = CardFrameLayer(frame_key: "*", layer_key: "publisher_imprint", ord: 98, zone_key: "imprint", material: "mark",
                                     x_mm: 0, y_mm: 84.8, w_mm: 63, h_mm: 3.2, driven_by: "card_print_credit", reasoning: "")
        for width: CGFloat in [185, 378, 480] {
            let size = CGSize(width: width, height: width * 88 / 63)
            let layout = CardImprintLayout(size: size)
            let board = layout.box(for: face), strip = layout.box(for: imprint)
            XCTAssertEqual(board.width / board.height, 63.0 / 88.0, accuracy: 0.00001)
            XCTAssertEqual(board.midX, size.width / 2, accuracy: 0.001)
            // The label is the top of the slab, one rim in; the card is below it; the glass holds both.
            XCTAssertEqual(strip.minY, layout.rim, accuracy: 0.001)
            XCTAssertEqual(strip.width, size.width - 2 * layout.rim, accuracy: 0.001)
            XCTAssertEqual(board.minY - strip.maxY, layout.gap, accuracy: 0.001)
            XCTAssertLessThanOrEqual(board.maxY, size.height - layout.rim + 0.001)
            XCTAssertGreaterThanOrEqual(board.minX, layout.rim - 0.001)
        }
    }

    func testEditionRequiresTheExactPublicCopyAndPrintedDesign() throws {
        let copy = UUID(), vehicle = UUID()
        let request = CardImprintRequest(frame: .stages, vehicle: vehicle, copy: copy)
        var values: [String: Any] = [
            "design_key": CardImprintRequest.design, "frame_key": "stages", "issuer_mark": "NUKE", "rights_holder": "NUKE LTD",
            "publication_year": 2026, "design_source_url": "https://example.invalid/design", "rights_url": "https://example.invalid/rights",
            "copy_id": copy.uuidString, "edition_name": "Fixture printing", "edition_code": "1", "first_edition": true,
            "run_code": "A", "serial_no": 7, "run_size": 25, "issued_on": "2026-12-04", "issue_source_url": "https://example.invalid/7"
        ]
        func credit() throws -> CardPrintCredit {
            try JSONDecoder().decode(CardPrintCredit.self, from: JSONSerialization.data(withJSONObject: values))
        }
        XCTAssertEqual(try credit().issue(for: request)?.stamp, "First edition · #7/25")
        XCTAssertEqual(try credit().notice, CardPrintCredit.installedNotice)
        XCTAssertNil(try credit().issue(for: .init(frame: .stages, vehicle: vehicle, copy: nil)))
        XCTAssertNil(try credit().issue(for: .init(frame: .stages, vehicle: vehicle, copy: UUID())))
        XCTAssertNil(try credit().issue(for: .init(frame: .battle, vehicle: vehicle, copy: copy)))
        values["design_key"] = "future-revision"
        XCTAssertNil(try credit().issue(for: request))
        values["design_key"] = CardImprintRequest.design
        values["run_size"] = 6
        XCTAssertNil(try credit().issue(for: request))
        values.removeValue(forKey: "run_size")
        values["first_edition"] = false
        XCTAssertEqual(try credit().issue(for: request)?.stamp, "Fixture printing · #7")
        values.removeValue(forKey: "issue_source_url")
        XCTAssertNil(try credit().issue(for: request))
    }
}
