// ExploreCardSizeTests.swift — Browse's card starts at life size (63 × 88 mm) and shrinks only to stay whole.

import XCTest
import UIKit
@testable import NukeCapture

final class ExploreCardSizeTests: XCTestCase {
    private let phone = ExploreCardSize.pointsPerMM(idiom: .phone, nativeScale: 3)

    func testDensityByClass() {
        XCTAssertEqual(phone, 460 / 3 / 25.4, accuracy: 0.0001)                       // 6.04 pt/mm
        XCTAssertEqual(ExploreCardSize.pointsPerMM(idiom: .phone, nativeScale: 2), 326 / 2 / 25.4, accuracy: 0.0001)
        XCTAssertEqual(ExploreCardSize.pointsPerMM(idiom: .pad, nativeScale: 2), 264 / 2 / 25.4, accuracy: 0.0001)
    }

    func testLifeSizeWhenTheBoxHoldsIt() {
        // iPhone Duo open, upright: 669 pt wide, about 790 pt between the bars.
        let w = ExploreCardSize.width(box: CGSize(width: 637, height: 790), pointsPerMM: phone)
        XCTAssertEqual(w, 63 * phone, accuracy: 0.01)
        XCTAssertEqual(w, 380.3, accuracy: 0.1)
        XCTAssertEqual(w * 88 / 63, 531.3, accuracy: 0.1)
    }

    func testNarrowScreenFitsTheWidth() {
        // iPhone 17 Pro upright: 402 pt less two 16 pt margins.
        XCTAssertEqual(ExploreCardSize.width(box: CGSize(width: 370, height: 700), pointsPerMM: phone), 370)
    }

    func testShortScreenFitsTheHeightWhole() {
        // A phone on its side: the card shrinks so all 88 mm of it shows.
        let w = ExploreCardSize.width(box: CGSize(width: 700, height: 300), pointsPerMM: phone)
        XCTAssertEqual(w, 300 * 63 / 88, accuracy: 0.01)
        XCTAssertLessThanOrEqual(w * 88 / 63, 300.0001)
    }

    func testDuoOnItsSideStaysLifeSizeWhenTallEnough() {
        XCTAssertEqual(ExploreCardSize.width(box: CGSize(width: 830, height: 560), pointsPerMM: phone), 63 * phone, accuracy: 0.01)
        XCTAssertEqual(ExploreCardSize.width(box: CGSize(width: 830, height: 520), pointsPerMM: phone), 520 * 63 / 88, accuracy: 0.01)
    }

    func testUnmeasuredBoxStartsAtLifeSize() {
        XCTAssertEqual(ExploreCardSize.width(box: .zero, pointsPerMM: phone), 63 * phone, accuracy: 0.01)
    }
}
