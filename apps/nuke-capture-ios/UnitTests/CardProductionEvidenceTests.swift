import XCTest
import SwiftUI
@testable import NukeCapture

final class CardProductionEvidenceTests: XCTestCase {
    func testAProductionMarkRequiresTheVehicleAndProductionSource() throws {
        let sample = TradingCardFixtures.car("stages").print
        let other = TradingCardFixtures.car("creature").print
        let print = TradingCardPrint(item: other.item, face: other.face, foil: sample.foil, rail: nil)
        XCTAssertNil(print.productionTier)
        XCTAssertNil(print.builtLine)
        XCTAssertEqual(print.productionSummary, "Production sources")
        XCTAssertNotNil(sample.productionTier)
        XCTAssertNil(CardProductionEvidence.sourceURL("made-up source"))
        XCTAssertNil(CardProductionEvidence.sourceURL("file:///private/report"))
        XCTAssertNotNil(CardProductionEvidence.sourceURL("https://example.com/report"))
    }

    func testUnreviewedSourceWithNoScopeTextRemainsAReference() throws {
        let row = try JSONDecoder().decode(CardProductionEvidence.self, from: Data("""
        {"vehicle_id":"6d143908-4cbf-49f5-bb3b-b93602099892","production_row_id":"9a01bd81-de78-4caa-88be-36da2519b7b7",
         "reported_count":107,"scope_status":"unreviewed","period_kind":"unknown","geography":"not_assessed",
         "uncertainty":"unreviewed","scope_label":null,"source_url":"https://example.com/reference","tier":null}
        """.utf8))
        XCTAssertNil(row.scopeText)
        XCTAssertNil(row.selectedTier)
        XCTAssertTrue(row.scopeDetails.isEmpty)
        XCTAssertNotNil(row.source)
    }

    @MainActor func testAllSixMarksRemainDistinctAtThreeCardSizes() throws {
        for h: CGFloat in [8, 12, 18] {
            var shapes = Set<Data>()
            for tier in CardProductionTier.allCases {
                let renderer = ImageRenderer(content: CardProductionMark(tier: tier, height: h)
                    .frame(width: h * 4, height: h * 1.4))
                renderer.scale = 3
                let image = try XCTUnwrap(renderer.uiImage)
                shapes.insert(try XCTUnwrap(image.pngData()))
            }
            XCTAssertEqual(shapes.count, 6, "The six production marks at \(h) pt")
        }
        let gallery = VStack(alignment: .leading, spacing: 12) {
            ForEach(CardProductionTier.allCases, id: \.self) { tier in
                HStack(spacing: 14) {
                    Text(tier.title).fixedSize().frame(width: 104, alignment: .leading)
                    ForEach([8, 12, 18], id: \.self) { h in
                        CardProductionMark(tier: tier, height: CGFloat(h)).frame(width: 62)
                    }
                }
            }
        }.padding(20).background(Color.white).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: gallery)
        renderer.scale = 3
        let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        attachment.name = "Vehicle production marks at 8, 12 and 18 points"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
