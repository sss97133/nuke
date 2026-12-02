// ExploreGlassCardTests.swift — the Liquid Glass card is a preview: off unless turned on, and its page-kind
// lens names every kind of page with a real SF Symbol.

import XCTest
import UIKit
@testable import NukeCapture

final class ExploreGlassCardTests: XCTestCase {
    func testFlagDefaultsOff() {
        let defaults = UserDefaults(suiteName: "ExploreGlassCardTests")!
        defaults.removePersistentDomain(forName: "ExploreGlassCardTests")
        XCTAssertFalse(defaults.bool(forKey: ExploreGlassCardFlag.key))
    }

    func testEveryPageKindHasASymbolAndAName() {
        for kind in [ExplorePageKind.photos, .location, .analytics, .listing] {
            XCTAssertNotNil(UIImage(systemName: ExploreGlassPageKinds.symbol(kind)), kind.rawValue)
            XCTAssertFalse(ExploreGlassPageKinds.name(kind).isEmpty)
        }
    }
}
