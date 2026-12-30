import XCTest
@testable import NukeCapture

/// The source filter lists what the feed holds, not a typed list.
final class ExploreSourceChoicesTests: XCTestCase {
    private func car(_ id: Int, _ source: String) -> ExploreFeedItem {
        ExploreFeedItem(id: "\(id)", kind: .live, title: "Test", image: nil, amount: nil, amountLabel: "Current bid",
                        endsAt: nil, source: source, location: nil, facts: nil, seen: nil,
                        vehicleId: nil, year: nil, make: nil, model: nil, link: nil)
    }

    func testEverySourceInTheFeedIsOfferedMostCarsFirst() {
        let feed = [car(1, "PCarMarket"), car(2, "eBay Motors"), car(3, "Purple Wave"), car(4, "eBay Motors")]
        XCTAssertEqual(ExploreTuning.sourceChoices(in: feed, picked: []), ["eBay Motors", "PCarMarket", "Purple Wave"])
    }

    func testOneSourceSpelledTwoWaysIsOneButton() {
        let feed = [car(1, "Barrett-Jackson"), car(2, "Barrett Jackson"), car(3, "")]
        XCTAssertEqual(ExploreTuning.sourceChoices(in: feed, picked: []), ["Barrett-Jackson"])
    }

    func testAPickedSourceStaysSoItCanBeTurnedOff() {
        XCTAssertEqual(ExploreTuning.sourceChoices(in: [car(1, "KSL")], picked: ["Mecum", "ksl"]), ["KSL", "Mecum"])
    }

    func testTheBoardsCountsAddSourcesNoLoadedCarHas() {
        XCTAssertEqual(ExploreTuning.sourceChoices(in: [car(1, "Purple Wave"), car(2, "Purple Wave")],
                                                   forSale: ["ebay": 39172, "gr-auto-gallery": 26, "ksl": 0], picked: []),
                       ["eBay Motors", "GR Auto Gallery", "Purple Wave"])
    }

    func testAPickedSourceIsAskedForByPlatform() {
        var tune = ExploreTuning()
        XCTAssertNil(tune.askPlatforms)
        tune.sources = ["GR Auto Gallery", "Purple Wave"]
        XCTAssertEqual(tune.askPlatforms, ["GR Auto Gallery", "gr-auto-gallery", "Purple Wave"])
        tune.ebayPrivate = true
        XCTAssertNil(tune.askPlatforms)
    }
}
