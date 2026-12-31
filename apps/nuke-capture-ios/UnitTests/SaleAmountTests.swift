import XCTest
@testable import NukeCapture

/// The sale history prints an amount in the money the house took it in.
final class SaleAmountTests: XCTestCase {
    func testDollarsStandOnlyWhereDollarsAreOnRecord() {
        XCTAssertEqual(SaleAmount.text(usd: 17_500, native: nil, currency: "USD", unrecorded: nil), "$17,500")
        XCTAssertEqual(SaleAmount.text(usd: 17_500, native: nil, currency: nil, unrecorded: nil), "$17,500")
        XCTAssertEqual(SaleAmount.text(usd: 84_240, native: 72_000, currency: "EUR", unrecorded: nil), "EUR 72,000 · $84,240")
        XCTAssertEqual(SaleAmount.text(usd: nil, native: 72_000, currency: "EUR", unrecorded: nil), "EUR 72,000")
        XCTAssertEqual(SaleAmount.text(usd: nil, native: nil, currency: nil, unrecorded: 17_500), "17,500 (currency unrecorded)")
        XCTAssertEqual(SaleAmount.text(usd: nil, native: nil, currency: nil, unrecorded: nil), "Sold")
    }
}
