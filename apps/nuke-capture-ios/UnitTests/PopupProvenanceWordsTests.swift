import XCTest
@testable import NukeCapture

final class PopupProvenanceWordsTests: XCTestCase {
    func testNamesAndTypedEvidenceDoNotExposeStorageKeys() {
        XCTAssertEqual(EvidenceWords.provenanceSource("bat", kind: "listing"), "Bring a Trailer")
        XCTAssertEqual(EvidenceWords.provenanceSource("vin_decode"), "VIN decode")
        XCTAssertEqual(EvidenceWords.provenanceSource("Manual entry"), "Manual entry")
        XCTAssertEqual(EvidenceWords.provenanceSource("vehicle_field_sources"), "Recorded evidence")
        XCTAssertEqual(EvidenceWords.provenanceSource("future_photo_table", kind: "image"), "Photo evidence")
        XCTAssertEqual(EvidenceWords.provenanceSource("opaque", recordedEvidence: true), "Recorded source")
        XCTAssertEqual(EvidenceWords.provenanceSource(nil, kind: "listing",
                                                      url: URL(string: "https://www.example.com/a?x=token")),
                       "example.com")
    }

    func testKnownMethodsDescribeHowAClaimWasRead() {
        XCTAssertEqual(EvidenceWords.readingMethod("apple_vision_ocr"), "Read from text in a photo")
        XCTAssertEqual(EvidenceWords.readingMethod("manual_review"), "Entered or reviewed manually")
        XCTAssertNil(EvidenceWords.readingMethod("future_method_v5"))
        XCTAssertNil(EvidenceWords.readingMethod(nil))
    }

    func testAConflictingFieldDoesNotOfferOneReportedValueAsTheAnswer() {
        let conflict = SpecDrill(label: "Transmission", value: "Manual", field: "transmission",
                                 reportedConflict: true)
        XCTAssertEqual(conflict.provenanceHeadline, "Conflicting reports")
        XCTAssertFalse(conflict.canCopyValue)
        let attributed = SpecDrill(label: "Transmission", value: "Manual", field: "transmission")
        XCTAssertEqual(attributed.provenanceHeadline, "Manual")
        XCTAssertTrue(attributed.canCopyValue)
    }

    func testManufacturerLinkPreservesTheDocumentAndOpeningPage() {
        typealias Reference = FieldProvenance.ImageObservation.Reference
        let reference = Reference(url: "https://example.com/manual.pdf?v=3", pdf_page: 14)
        XCTAssertEqual(reference.pageURL?.absoluteString, "https://example.com/manual.pdf?v=3#page=14")
        let unavailable = Reference(url: "file:///private/manual.pdf", pdf_page: 14)
        XCTAssertNil(unavailable.pageURL)
    }

    func testProductionScopeAndCitationsControlTheYearTotal() throws {
        let json = #"""
        [
          {"id":"first","total_produced":21513,"source_url":"https://www.corvsport.com/1963-corvette-production/"},
          {"id":"second","total_produced":21513,"source_url":"https://www.corvsport.com/corvette-research/corvette-production-numbers/"},
          {"id":"scoped","total_produced":786,"trim_level":"Performance","source_url":"https://example.com/report"},
          {"id":"uncited","total_produced":22000},
          {"id":"unreadable","total_produced":40000,"source_url":"file:///private/report"},
          {"id":"different","total_produced":21514,"source_url":"https://example.com/alternate-report"}
        ]
        """#
        let rows = try JSONDecoder().decode([ProdEstimate].self, from: Data(json.utf8))
        XCTAssertEqual(ProdEstimate.yearTotals(Array(rows.prefix(5))), Set([21513]))
        XCTAssertEqual(rows[0].report, rows[1].report)
        XCTAssertNotEqual(rows[0].report, rows[2].report)
        XCTAssertEqual(rows[2].scope, ["Performance"])
        XCTAssertEqual(ProdEstimate.yearTotals([rows[2]]), [])
        XCTAssertEqual(ProdEstimate.yearTotals(rows), Set([21513, 21514]))
    }

    func testCommentAuthorLinkIsScopedToItsActualPublisher() throws {
        typealias Point = CohortSentiment.CommentPoints.Pt
        let valid = #"{"author":"Alice/Bob","source_url":"https://www.bringatrailer.com/listing/one"}"#
        let unknown = #"{"author":"Alice","source_url":"https://example.com/bringatrailer.com/listing/one"}"#
        let point = try JSONDecoder().decode(Point.self, from: Data(valid.utf8))
        XCTAssertEqual(point.profileURL?.absoluteString, "https://bringatrailer.com/member/Alice%2FBob")
        XCTAssertEqual(point.listingURL?.host, "www.bringatrailer.com")
        let other = try JSONDecoder().decode(Point.self, from: Data(unknown.utf8))
        XCTAssertNil(other.profileURL)
        XCTAssertEqual(other.listingURL?.host, "example.com")
    }

    func testSourceRecordsRetainTheirStatusInReadableLanguage() {
        XCTAssertEqual(EvidenceWords.marketRecord(type: "auction", status: "active"), "Auction · Active")
        XCTAssertEqual(EvidenceWords.marketRecord(type: "auction", status: "sold"), "Auction · Sold")
        XCTAssertEqual(EvidenceWords.marketRecord(type: "auction", status: "upcoming"), "Auction · Upcoming")
        XCTAssertEqual(EvidenceWords.marketRecord(type: "unknown_table", status: "pending_review_new"),
                       "Source record · Status unavailable")
    }

    func testModelLabelsRenderTheirMeaningWithExplicitUnknowns() {
        XCTAssertEqual(EvidenceWords.estimateInput("bid_curve"), "Bidding activity")
        XCTAssertEqual(EvidenceWords.estimateInput("survival"), "Estimated surviving vehicles")
        XCTAssertEqual(EvidenceWords.estimateInput("future_input_table"), "Other model input")
        XCTAssertEqual(EvidenceWords.askingPrice("plus_2"), "Below estimate")
        XCTAssertEqual(EvidenceWords.askingPrice("minus_2"), "Above estimate")
        XCTAssertEqual(EvidenceWords.askingPrice("future_price_code"), "Comparison unavailable")
        XCTAssertEqual(EvidenceWords.modeledDemand("cold"), "Very low")
        XCTAssertEqual(EvidenceWords.modeledDemand("future_heat_code"), "Demand tier unavailable")
    }
}
