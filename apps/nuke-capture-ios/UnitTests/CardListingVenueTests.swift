import SwiftUI
import XCTest
@testable import NukeCapture

@MainActor final class CardListingVenueTests: XCTestCase {
    func testFrozenListingsKeepTheirOriginalVenueAndLinkAtBothPrintSizes() throws {
        let records: [(CardListingVenueFixture, String, String)] = [
            (.bat, "Bring a Trailer", "https://bringatrailer.com/listing/2014-aston-martin-vanquish-coupe-11"),
            (.carsAndBids, "Cars & Bids", "https://carsandbids.com/auctions/KPAo0MXL/2020-chevrolet-camaro-zl1-coupe-hertz-hendrick-motorsports-edition"),
            (.gr, "GR Auto Gallery", "https://www.grautogallery.com/vehicles/b6786-k/1958-chevrolet-bel-air")
        ]
        for (sample, venue, listing) in records {
            let data = Data(sample.row.utf8)
            let item = try sample == .gr
                ? ExploreFeedItem.from(JSONDecoder().decode(AskRow.self, from: data))
                : ExploreFeedItem.from(JSONDecoder().decode(LiveAuction.self, from: data))
            XCTAssertEqual(item.source, venue)
            XCTAssertEqual(item.link?.absoluteString, listing)
            let face = try JSONDecoder().decode(CardFace.self, from: Data(sample.face.utf8))
            XCTAssertEqual(face.vehicleId, item.vehicleId)
            let printed = TradingCardPrint(item: item, face: face, foil: nil, rail: nil)
            // The densest of the six frame templates uses a 2.4 mm venue line.
            for width: CGFloat in [180, 350] {
                let kit = CardKit(u: width / 63, print: printed, onOpen: {}, onPrice: nil, onDrill: nil, openURL: { _ in })
                let renderer = ImageRenderer(content: kit.sourceMark(height: 2.4, on: .dark).padding(2).background(Color.black))
                renderer.scale = 3
                let image = try XCTUnwrap(renderer.uiImage)
                XCTAssertGreaterThan(image.size.width, 2.4 * width / 63)
                let attachment = XCTAttachment(image: image)
                attachment.name = "\(sample.rawValue)-printed-source-at-\(Int(width))pt"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }
}
