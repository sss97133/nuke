import Foundation
import XCTest
@testable import NukeCapture

final class ProfileFacetEvidenceTests: XCTestCase {
    @MainActor
    func testClaimSurvivesAGroupingRuleEvenWithoutAGap() throws {
        let data = Data(#"""
        {"viewer":"anon","vehicle_id":"test","read_at":"2026-12-28T13:29:00Z","sections":[
          {"kind":"masthead","year":2003,"make":"Oldsmobile","model":"Bravada",
           "identity_source":{"year":2003,"make":"Oldsmobile","model":"Bravada","normalized_model":"Bravada"},
           "token_items":{"body_style":[
             {"key":"body_style.decode","facet":"decode","value":null,"status":"missing"},
             {"key":"body_style.recorded","facet":"current","value":"SUV","lead":true,"status":"claim"}
           ]}},
          {"kind":"strip","coverage":{"n":1,"of":2,"grain":"facts","as_of":"2026-12-28T13:29:00Z"},
           "facets":[{"dimension":"body_style","label":"SUV","member":{
             "value":"SUV","source":{"kind":"legacy","label":"vehicle record"},"trust":0.3}}]}
        ]}
        """#.utf8)
        let read = try JSONDecoder().decode(ProfileRead.self, from: data)
        XCTAssertEqual(read.resolvedFacets, ProfileVehicleFacets(body_facet: "SUV"))
        let chips = ProfileHeaderBlock.hudChips(read: read)
        XCTAssertEqual(chips.map(\.label), ["SUV"])
        XCTAssertEqual(chips.first?.status, "claim")
        XCTAssertTrue(ProfileHeaderBlock.stating(chips, gaps: [], conflicted: ["body_style"]).isEmpty)
    }

    func testUnknownsRemainUnknownAcrossFamilies() {
        for (make, model) in [("Porsche","911"), ("Chevrolet","Corvette"), ("Ford","Mustang"),
                              ("Chevrolet","C10"), ("Chevrolet","Blazer"), ("Saab","900"), ("Oldsmobile","Bravada")] {
            let group = VehicleFacetClassifier.classify(make: make, familyLabel: model, rawModel: model)
            XCTAssertNil(group.body, model)
            XCTAssertNil(group.trim, model)
        }
        let sedan = VehicleFacetClassifier.classify(make: "Saab", familyLabel: "900", rawModel: "900 Sedan")
        XCTAssertEqual(sedan.body, "Sedan")
        let coupe = VehicleFacetClassifier.classify(make: "Porsche", familyLabel: "911", rawModel: "911 Coupe")
        XCTAssertEqual(coupe.body, "Coupe")
        XCTAssertTrue(VehicleFacetClassifier.matchesSaleSubModel(saleModel: "900 Sedan", selectedModel: "Unspecified trim"))
        XCTAssertFalse(VehicleFacetClassifier.matchesSaleSubModel(saleModel: "900 Sedan", selectedModel: "Unspecified body"))
        XCTAssertTrue(VehicleFacetClassifier.matchesSaleSubModel(saleModel: "900", selectedModel: "Unspecified body"))
        XCTAssertFalse(VehicleFacetClassifier.matchesSaleSubModel(saleModel: "900", selectedModel: "Coupe / Hardtop"))
    }

    @MainActor
    func testAttributedBodyTakesPrecedenceOverWordsInModel() throws {
        let data = Data(#"""
        {"viewer":"anon","vehicle_id":"test","read_at":"2026-12-28T13:29:00Z",
         "sections":[{"kind":"masthead","make":"Ford","model":"Mustang GT Fastback",
          "identity_source":{"make":"Ford","model":"Mustang GT Fastback","body_style":"Convertible","trim":"Special"}}]}
        """#.utf8)
        let read = try JSONDecoder().decode(ProfileRead.self, from: data)
        XCTAssertEqual(read.resolvedFacets.body, "Convertible")
        XCTAssertEqual(read.resolvedFacets.trim, "Special")
        let derived = try JSONDecoder().decode(ProfileRead.self, from: Data(#"""
        {"viewer":"anon","vehicle_id":"test","read_at":"2026-12-28T13:29:00Z",
         "sections":[{"kind":"masthead","year":1969,"make":"Ford","model":"Mustang Boss 302 Fastback",
          "identity_source":{"make":"Ford","model":"Mustang Boss 302 Fastback"}}]}
        """#.utf8))
        let chips = ProfileHeaderBlock.hudChips(read: derived)
        XCTAssertEqual(chips.map(\.label), ["1st Gen ('64½–'73)", "Boss 302", "Fastback / SportsRoof"])
        XCTAssertTrue(chips.allSatisfy { $0.status == "group" })
    }
}

extension ProfileFacetEvidenceTests {
    func testEveryGroupOpensTheSameSalesAcrossModelsAndYears() throws {
        func sale(_ model: String, _ year: Int?, _ price: Double) -> FamilySalesData.Sale {
            .init(vehicle_id: UUID().uuidString, sale_date: "2026-01-03", usd: price, source: nil, year: year,
                  model: model, day: Date(timeIntervalSince1970: 0), trimBadge: nil, subModel: nil)
        }
        let first = sale("900 Cabriolet", 1993, 5_000)
        let second = sale("900 Turbo Convertible", 1993, 6_000)
        let third = sale("900 Convertible", 1994, 7_000)
        let unknown = sale("900", 1994, 800)
        let all = [first, second, third, unknown, sale("900 Cabriolet", 1993, 400), sale("900", nil, 900)]
        let scope = LedgerSaleGroups.Scope(make: "Saab", familyKey: "900", family: "900", axis: .body, era: nil)
        let groups = LedgerSaleGroups(scope: scope, sales: all)
        let label = "Convertible / Roadster"
        XCTAssertEqual(groups.nodes.map(\.count), [3, 1])
        XCTAssertEqual(groups.nodes.first?.usd, 18_000)
        XCTAssertEqual(groups.years(label: label).map(\.count), [2, 1])
        XCTAssertEqual(groups.sales(label: label, year: 1993), [first, second])
        XCTAssertEqual(groups.sales(label: "Unspecified body"), [unknown])
        XCTAssertEqual(groups.sales(label: nil, year: 1994), [third, unknown])
        XCTAssertEqual(groups.sales(label: "Removed group"), [])
        let one = LedgerSaleGroups(scope: scope, sales: [first, second])
        XCTAssertEqual(one.nodes.first?.median_price, 5500)
        XCTAssertEqual(one.nodes.count, 1, "one group must not fall through to all-time submodels")
        let era = LedgerSaleGroups.Scope(make: "Saab", familyKey: "900", family: "900", axis: .body, era: "1993-1993")
        XCTAssertEqual(LedgerSaleGroups(scope: era, sales: all).eligible, [first, second])
    }
}

extension ProfileFacetEvidenceTests {
    func testBlankCandidatesCannotHideRecordedValues() throws {
        let data = Data(#"""
        {"viewer":"anon","vehicle_id":"test","read_at":"2026-12-28T13:29:00Z","sections":[
          {"kind":"masthead","make":"Oldsmobile","model":"Bravada",
           "identity_source":{"series_facet":" ","series":"Bravada","trim_facet":"","trim":"A",
                              "body_facet":"  ","canonical_body_style":""}},
          {"kind":"strip","coverage":{"n":1,"of":2,"grain":"facts","as_of":"2026-12-28T13:29:00Z"},
           "facets":[{"dimension":"body_facet","label":" ","member":{
             "value":" ","source":{"kind":"legacy","label":"vehicle record"},"trust":0.3}},
            {"dimension":"body_style","label":"SUV","member":{
             "value":"SUV","source":{"kind":"legacy","label":"vehicle record"},"trust":0.3}}]}
        ]}
        """#.utf8)
        let read = try JSONDecoder().decode(ProfileRead.self, from: data)
        XCTAssertEqual(read.recordedFacets, ProfileVehicleFacets(series: "Bravada", trim_facet: "A", body_facet: "SUV"))
    }

    func testSelectedDecadeKeepsTheOtherDecadesReachable() {
        let years = [1987, 1988, 1989, 1991, 1992, 1993, 1993]
        let sales = years.map { year in
            FamilySalesData.Sale(vehicle_id: UUID().uuidString, sale_date: "2026-01-03", usd: 1_000,
                                  source: nil, year: year, model: "900 Convertible",
                                  day: Date(timeIntervalSince1970: 0), trimBadge: nil, subModel: nil)
        }
        let scope = LedgerSaleGroups.Scope(make: "Saab", familyKey: "900", family: "900", axis: .body, era: "1980-1989")
        let groups = LedgerSaleGroups(scope: scope, sales: sales)
        let category = "Convertible / Roadster"
        XCTAssertEqual(groups.sales(label: category).count, 3)
        let options = groups.yearsBeforeEra(label: category)
        XCTAssertEqual(options.first?.count, 2)
        XCTAssertEqual(groups.yearsBeforeEra(label: nil).map(\.year), options.map(\.year))
        let decades = FamilyEraCohort.cohorts(brand: "Saab", familyName: "900", years: options.map(\.year))
        XCTAssertEqual(decades.map(\.id), ["1980-1989", "1990-1999"])
    }
}
