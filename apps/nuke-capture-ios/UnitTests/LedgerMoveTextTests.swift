import XCTest
@testable import NukeCapture

/// A tile prints the plain change of the counts beside it, the same number as the web map (#4436); the figure
/// against the market belongs to the details sheet. Counts are the 2026-12-03 reader values.
final class LedgerMoveTextTests: XCTestCase {
    func testTilePrintsThePlainChange() {
        // Chevrolet 6,663 → 6,607 sold with the market up 6.1%: plain −0.8%, against the market −6.6%.
        let raw = 6607.0 / 6663.0 - 1, rel = (1 + raw) / 1.061 - 1
        let m = LedgerMapScale.Move.move(rel: rel, raw: raw, sold: 6607, prior: 6663)
        XCTAssertEqual(LedgerMapScale.moveText(m), "▼1%")
        XCTAssertEqual(LedgerMapScale.moveTextShort(m), "▼1%")
        // Ferrari 678 → 1,065: ▲57%, not the ▲48% it read against the market.
        let f = 1065.0 / 678.0 - 1
        XCTAssertEqual(LedgerMapScale.moveText(.move(rel: (1 + f) / 1.061 - 1, raw: f, sold: 1065, prior: 678)), "▲57%")
    }
}
