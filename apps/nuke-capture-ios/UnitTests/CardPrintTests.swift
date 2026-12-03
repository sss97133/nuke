import XCTest
@testable import NukeCapture

/// The card's print layers: the layer rows (card_frame_layers) decode, a frame gets its own rows plus the ones every
/// frame prints, bottom to top, and the metal follows the foil's rarity.
final class CardPrintTests: XCTestCase {
    private func rows() throws -> [CardFrameLayer] {
        let json = """
        [{"frame_key":"*","layer_key":"varnish","ord":99,"zone_key":null,"material":"varnish","x_mm":0,"y_mm":0,"w_mm":63,"h_mm":88,"driven_by":"fixed","reasoning":"r"},
         {"frame_key":"house","layer_key":"art","ord":7,"zone_key":"art","material":"window","x_mm":3.6,"y_mm":10.6,"w_mm":55.8,"h_mm":47.4,"driven_by":"vehicle_card_images","reasoning":"r"},
         {"frame_key":"*","layer_key":"board","ord":0,"zone_key":null,"material":"board","x_mm":0,"y_mm":0,"w_mm":63,"h_mm":88,"driven_by":"fixed","reasoning":"r"},
         {"frame_key":"tech","layer_key":"art","ord":2,"zone_key":"art","material":"window","x_mm":0,"y_mm":0,"w_mm":63,"h_mm":60,"driven_by":"vehicle_card_images","reasoning":"r"}]
        """
        return try JSONDecoder().decode([CardFrameLayer].self, from: Data(json.utf8))
    }

    func testLayersDecodeWithNullZone() throws {
        let r = try rows()
        XCTAssertEqual(r.count, 4)
        XCTAssertNil(r[0].zone_key)
        XCTAssertEqual(r[1].w_mm, 55.8, accuracy: 0.001)
    }

    func testFrameGetsItsOwnAndSharedLayersBottomToTop() throws {
        let house = CardFrameLayers.layers(.house, in: try rows())
        XCTAssertEqual(house.map(\.layer_key), ["board", "art", "varnish"])
        XCTAssertFalse(house.contains { $0.frame_key == "tech" })
    }

    func testMetalFollowsRarity() {
        XCTAssertEqual(CardMetal.forTier(nil).mid, CardMetal.silver.mid)
    }
}
