// ExploreFilterTests.swift — how Browse filters combine: AND across groups, OR within a group.

import XCTest
@testable import NukeCapture

final class ExploreFilterTests: XCTestCase {
    private func item(_ id: String, kind: ExploreFeedItem.Kind = .classified, year: Int? = 1968,
                      make: String? = "Chevrolet", model: String? = "Corvette", amount: Double? = 25_000,
                      source: String = "Craigslist") -> ExploreFeedItem {
        ExploreFeedItem(id: id, kind: kind, title: "\(year.map(String.init) ?? "") \(make ?? "") \(model ?? "")",
                        image: "https://x/y.jpg", amount: amount,
                        amountLabel: kind == .live ? "Current bid" : "Asking",
                        endsAt: nil, source: source, location: nil, facts: nil, seen: nil,
                        vehicleId: nil, year: year, make: make, model: model, link: nil)
    }

    private var feed: [ExploreFeedItem] {
        [
            item("live-vet", kind: .live, make: "Chevrolet", model: "Corvette", amount: 40_000, source: "Bring a Trailer"),
            item("ask-vet", kind: .classified, make: "Chevrolet", model: "Corvette", amount: 25_000, source: "Craigslist"),
            item("ask-stang", kind: .classified, make: "Ford", model: "Mustang", amount: 18_000, source: "Facebook Marketplace"),
            item("live-stang", kind: .live, year: 1965, make: "Ford", model: "Mustang", amount: 55_000, source: "Bring a Trailer"),
            item("ask-camaro", kind: .classified, year: 1970, make: "Chevrolet", model: "Camaro", amount: 32_000, source: "KSL"),
            item("ask-no-year", kind: .classified, year: nil, make: "Ford", model: "F-100", amount: 8_000, source: "Craigslist"),
            item("ask-no-price", kind: .classified, make: "Chevrolet", model: "Nova", amount: nil, source: "Craigslist"),
        ]
    }

    func testOrWithinMakesAndAndAcrossPrice() {
        var t = ExploreTuning()
        t.makes = ["Chevrolet", "Ford"]
        XCTAssertEqual(Set(t.apply(feed).map(\.id)),
                       Set(feed.filter { $0.make == "Chevrolet" || $0.make == "Ford" }.map(\.id)))
        t.priceMax = 20_000
        XCTAssertEqual(Set(t.apply(feed).map(\.id)), Set(["ask-stang", "ask-no-year"]))
    }

    func testOrWithinPhases() {
        var t = ExploreTuning()
        t.phases = [.live]
        XCTAssertEqual(Set(t.apply(feed).map(\.id)), Set(["live-vet", "live-stang"]))
        t.phases = [.live, .classified]
        XCTAssertEqual(Set(t.apply(feed).map(\.id)), Set(feed.map(\.id)), "both phases means every kind")
        t.phases = [.classified]
        t.sources = ["Craigslist"]
        XCTAssertEqual(Set(t.apply(feed).map(\.id)), Set(["ask-vet", "ask-no-year", "ask-no-price"]))
    }

    func testOrWithinSourcesIsLoose() {
        var t = ExploreTuning()
        t.sources = ["Bring a Trailer", "bat"]
        XCTAssertEqual(Set(t.apply(feed).map(\.id)), Set(["live-vet", "live-stang"]))
        t.sources = ["craigslist", "KSL"]
        XCTAssertEqual(Set(t.apply(feed).map(\.id)), Set(["ask-vet", "ask-no-year", "ask-no-price", "ask-camaro"]))
    }

    func testAndAcrossGroups() {
        var t = ExploreTuning()
        t.phases = [.classified]
        t.makes = ["Chevrolet"]
        t.eraFrom = 1960
        t.eraTo = 1969
        t.sources = ["Craigslist"]
        t.priceMin = 20_000
        t.priceMax = 30_000
        XCTAssertEqual(t.apply(feed).map(\.id), ["ask-vet"])
    }

    func testMissingFieldIsExcluded() {
        var t = ExploreTuning()
        t.eraFrom = 1960
        t.eraTo = 1969
        XCTAssertFalse(t.apply(feed).map(\.id).contains("ask-no-year"))
        t = ExploreTuning()
        t.priceMin = 1
        XCTAssertFalse(t.apply(feed).map(\.id).contains("ask-no-price"))
        t = ExploreTuning()
        t.makes = ["Chevrolet"]
        let noMake = item("x", make: nil, model: "Unknown")
        XCTAssertTrue(t.apply([noMake]).isEmpty)
    }

    func testLegacyMakeWordsStillAndTogether() {
        var t = ExploreTuning()
        t.make = "chevrolet corvette"
        XCTAssertEqual(Set(t.apply(feed).map(\.id)), Set(["live-vet", "ask-vet"]))
        t.makes = ["Ford"]
        XCTAssertTrue(t.apply(feed).isEmpty, "Ford AND words chevrolet corvette match nothing")
        t.makes = ["Chevrolet"]
        XCTAssertEqual(Set(t.apply(feed).map(\.id)), Set(["live-vet", "ask-vet"]))
    }

    func testEmptyGroupsMatchAll() {
        let t = ExploreTuning()
        XCTAssertFalse(t.isActive)
        XCTAssertFalse(t.hasLocalFilters)
        XCTAssertEqual(t.apply(feed).count, feed.count)
    }

    func testOldSavedTuningLoadsWithoutNewKeys() throws {
        let json = """
        {"homeLabel":"Charlotte, NC","homeLat":35.2,"homeLng":-80.8,"radiusMiles":100,
         "eraFrom":1965,"make":"Ford","priceMax":40000}
        """
        let t = try JSONDecoder().decode(ExploreTuning.self, from: Data(json.utf8))
        XCTAssertEqual(t.homeLabel, "Charlotte, NC")
        XCTAssertEqual(t.eraFrom, 1965)
        XCTAssertEqual(t.make, "Ford")
        XCTAssertEqual(t.priceMax, 40_000)
        XCTAssertTrue(t.phases.isEmpty)
        XCTAssertTrue(t.makes.isEmpty)
        XCTAssertTrue(t.sources.isEmpty)
        XCTAssertTrue(t.isActive)
    }

    func testRoundTripKeepsNewGroups() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "explore-filter-tests-\(UUID().uuidString)"))
        var t = ExploreTuning()
        t.phases = [.live]
        t.makes = ["Porsche"]
        t.sources = ["Bring a Trailer"]
        t.eraFrom = 1970
        t.eraTo = 1979
        t.save(defaults: defaults)
        XCTAssertEqual(ExploreTuning.load(defaults: defaults), t)
    }

    func testChipsAndRemoval() {
        var t = ExploreTuning()
        t.phases = [.live, .classified]
        t.makes = ["Ford"]
        t.make = "Mustang"
        t.eraFrom = 1960
        t.eraTo = 1969
        t.priceMax = 10_000
        t.homeLabel = "Charlotte, NC"
        t.homeLat = 35.2
        t.homeLng = -80.8
        t.sources = ["Craigslist"]
        let titles = t.chips.map(\.title)
        XCTAssertTrue(titles.contains("Live"))
        XCTAssertTrue(titles.contains("For sale"))
        XCTAssertTrue(titles.contains("Ford"))
        XCTAssertTrue(titles.contains("Mustang"))
        XCTAssertTrue(titles.contains("1960–1969"))
        XCTAssertTrue(titles.contains("Up to $10k") || titles.contains("Under $10k"))
        XCTAssertTrue(titles.contains { $0.contains("Charlotte") })
        XCTAssertTrue(titles.contains("Craigslist"))

        if let chip = t.chips.first(where: { $0.group == .make }) { t.removing(chip) }
        XCTAssertTrue(t.makes.isEmpty)
        if let chip = t.chips.first(where: { $0.group == .phase && $0.title == "Live" }) { t.removing(chip) }
        XCTAssertEqual(t.phases, [.classified])
        if let chip = t.chips.first(where: { $0.group == .price }) { t.removing(chip) }
        XCTAssertFalse(t.hasPrice)
        XCTAssertTrue(t.changedFields(from: ExploreTuning()).contains("phase"))
        XCTAssertTrue(t.changedFields(from: ExploreTuning()).contains("source"))
        XCTAssertTrue(t.changedFields(from: ExploreTuning()).contains("make"))
    }

    func testCountLineIsOfLoadedSample() {
        var t = ExploreTuning()
        XCTAssertEqual(t.countLine(sample: []), "Count updates when listings load.")
        XCTAssertEqual(t.countLine(sample: feed), "\(feed.count) loaded")
        t.phases = [.live]
        XCTAssertEqual(t.countLine(sample: feed), "2 of \(feed.count) loaded match")
    }

    func testPlaceIsNotALocalFilter() {
        var t = ExploreTuning()
        t.homeLat = 35.2271
        t.homeLng = -80.8431
        XCTAssertTrue(t.isActive)
        XCTAssertFalse(t.hasLocalFilters)
        XCTAssertEqual(t.apply(feed).count, feed.count)
        XCTAssertEqual(t.place?.radius, 100)
    }

    func testOnlyLiveAndForSalePhasesExist() {
        XCTAssertEqual(ExploreTuning.Phase.allCases.map(\.rawValue), ["live", "classified"])
        XCTAssertEqual(ExploreTuning.Phase.allCases.map(\.label), ["Live", "For sale"])
    }
}
