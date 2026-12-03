import XCTest
import SwiftUI
@testable import NukeCapture

final class CardEmblemTests: XCTestCase {
    func testPathDataReadsAbsoluteRelativeAndImplicitLines() {
        let p = SVGPathData.path("M10 10 L90 10 l0 80 H10 z")
        XCTAssertEqual(p.boundingRect, CGRect(x: 10, y: 10, width: 80, height: 80))
        let q = SVGPathData.path("M0,0 20,0 20-20e0Z")   // implicit lineto, comma, signed exponent
        XCTAssertEqual(q.boundingRect, CGRect(x: 0, y: -20, width: 20, height: 20))
    }

    func testCurvesStayInsideTheirControlHull() {
        let p = SVGPathData.path("M0 0 C0 50 100 50 100 0 S200 -50 200 0 Q250 50 300 0 T400 0")
        XCTAssertEqual(p.boundingRect.minX, 0, accuracy: 0.01)
        XCTAssertEqual(p.boundingRect.maxX, 400, accuracy: 0.01)
    }

    func testEmblemSplitsGlassFromDetail() throws {
        let svg = """
        <svg viewBox="0 0 100 100"><g id="glass"><path d="M0 0 L100 0 L100 100 Z"/></g>
        <g id="detail"><path d="M10 10 L20 20" fill="none" stroke-width="2"/><path d="M5 5 L6 5 L6 6 Z"/></g></svg>
        """
        let e = try XCTUnwrap(CardEmblem.parse(key: "t", svg: Data(svg.utf8)))
        XCTAssertEqual(e.silhouette.boundingRect, CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertEqual(e.details.map(\.stroke), [2, nil])
    }

    @MainActor func testEveryEraSetHasAnEmblemInTheBundle() {
        for key in ["brass", "deco", "atomic", "wave", "stripe", "prism", "xfractor", "speckle"] {
            let e = CardEmblem.named(key)
            XCTAssertNotNil(e, key)
            XCTAssertFalse(e?.details.isEmpty ?? true, key)
            XCTAssertLessThanOrEqual(e?.silhouette.boundingRect.maxX ?? 999, 100.5, key)
        }
    }
}
