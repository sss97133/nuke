// LaborAppraisalTests.swift — the labor appraisal reads the same words on the phone as on the web.
//
// Cases and expected strings follow nuke_frontend/src/pages/vehicle-profile/LaborAppraisal.test.tsx. The JSON is in
// the shape vehicle_labor_appraisal returns (logic 20261124222000); all ids are synthetic.

import XCTest
@testable import NukeCapture

final class LaborAppraisalTests: XCTestCase {
    private let json = """
    {"vehicle_id":"00000000-0000-0000-0000-0000000000a1","as_of":"2026-11-25T02:48:23.903062+00:00",
     "logic_version":"vehicle_labor_appraisal/20261124222000.1","applicable":true,
     "totals":{"hours_min":126.00,"hours_typical":168.00,"hours_max":247.00,"priced_segments":3,
       "rule":"witnessed adds each priced segment's witnessed hours",
       "witnessed":{"hours_min":71.00,"hours_typical":81.00,"hours_max":247.00,"unknown_min_segments":2},
       "with_unwitnessed_purchases":{"hours_min":126.00,"hours_typical":168.00,"hours_max":247.00},
       "by_grade":{"shop_paper":{"hours_min":50.75,"hours_typical":50.75,"hours_max":50.75}}},
     "segments":[
      {"segment":"engine","hours_min":50.75,"hours_typical":50.75,"hours_max":50.75,"evidence_grade":"shop_paper",
       "hours_basis":"shop_paper","paper_hours":50.75,"book_hours":{"hours_min":20,"hours_typical":32,"hours_max":50},
       "range_below_paper":true,"evidence_count":20,"counts_in":"witnessed",
       "witnessed_hours_min":50.75,"witnessed_hours_typical":50.75,"witnessed_hours_max":50.75,
       "citation":"stage_transition_labor_map:powertrain none->rebuilt_original",
       "stage_steps":[{"from_stage":"none","to_stage":"rebuilt_original","zone":"*","transition_id":"t1"}]},
      {"segment":"chassis","hours_min":8,"hours_typical":14,"hours_max":24,"evidence_grade":"fitted_in_photos","hours_basis":"book",
       "evidence_count":28,"counts_in":"witnessed","witnessed_reason":"fitted, no book hours",
       "witnessed_hours_min":null,"witnessed_hours_typical":null,"witnessed_hours_max":24,
       "witness_share":{"evidence_parts":17,"fitted_with_operation":0,"fitted_without_operation":1,"not_fitted":0,"cannot_tell":3,
         "unwitnessed":13,"none_raised":13,"fitted_share":0.059,"pieces":[{"item_id":"p1","witness":"unwitnessed"}]}},
      {"segment":"body_metal","hours_min":28,"hours_typical":42,"hours_max":84,"evidence_grade":"parts_bought","hours_basis":"book",
       "counts_in":"unwitnessed_purchase","witnessed_reason":"not witnessed","witnessed_hours_max":84,
       "stage_steps":[{"from_stage":"stripped","to_stage":"fabricated","zone":"panel_*","pieces":[
         {"item_id":"b1","witness":"unwitnessed","question_state":"cannot_tell"},
         {"item_id":"b2","witness":"unwitnessed","question_state":"cannot_tell"}]}]},
      {"segment":"reassembly","hours_min":2.25,"hours_typical":2.25,"hours_max":2.25,"evidence_grade":"receipt_part_visible",
       "reassembly":{"matched":[
         {"item_id":"r1","hours":2,"operation_code":"INT-CARPET-RR","part":{"catalog_part_id":"c1","name":"Molded carpet set"}},
         {"item_id":"r2","hours":1,"operation_code":"INT-SEATS-RR"}]}},
      {"segment":"gearbox_rebuild","hours_min":null,"hours_typical":null,"hours_max":null,"status":"no evidence"}
     ]}
    """

    private func appraisal() throws -> LaborAppraisal { try JSONDecoder().decode(LaborAppraisal.self, from: Data(json.utf8)) }

    func testRangeWordsMatchTheWeb() {
        XCTAssertEqual(LaborWords.range(8, 12, 16), "8 h to 16 h, typical 12 h")
        XCTAssertEqual(LaborWords.range(2.75, 2.75, 2.75), "2.75 h")
        XCTAssertNil(LaborWords.range(1, nil, 2))
    }

    func testSegmentLinesPrintWordsNotIdentifiers() throws {
        let a = try appraisal()
        let all = a.segments.flatMap { LaborWords.lines($0) }.joined(separator: "\n")
        XCTAssertFalse(all.contains("stage_transition_labor_map"), "a rule identifier reached the screen")
        XCTAssertFalse(all.contains("INT-CARPET-RR"), "an operation code reached the screen")
        XCTAssertFalse(all.contains("not named"))
        XCTAssertFalse(all.contains("panel"), "a zone pattern reached the screen")
        let engine = LaborWords.lines(a.segments[0])
        XCTAssertEqual(engine[0], "Evidence: shop paper · hours from shop paper · 50.75 h on shop paper · book range 20 h to 50 h, typical 32 h · 20 evidence rows")
        XCTAssertTrue(engine.contains("The book range is below the hours on shop paper; the paper hours are used."))
        XCTAssertTrue(engine.contains("Stages: none to rebuilt original"))
    }

    func testWitnessCountsAreTheReadersAndNeverCallABoughtPieceNotFitted() throws {
        let a = try appraisal()
        XCTAssertEqual(LaborWords.witness(a.segments[1]),
                       "1 fitted without a book operation · 13 bought, not seen fitted (13 with no fitted question raised) · 3 cannot tell")
        XCTAssertEqual(LaborWords.witness(a.segments[2]), "2 bought; fitted question cannot tell")
        XCTAssertEqual(LaborWords.witnessedHours(a.segments[1]), "Witnessed: fitted, no book hours; minimum unknown, at most 24 h")
        XCTAssertNil(LaborWords.witnessedHours(a.segments[0]), "witnessed hours equal to the segment's are not repeated")
        XCTAssertTrue(LaborWords.lines(a.segments[2])[0].contains("counted with work not witnessed"))
    }

    func testPartsAreNamedByCatalogPartAndTheRestCounted() throws {
        let a = try appraisal()
        XCTAssertEqual(LaborWords.parts("Fitted parts with a book operation", a.segments[3].reassembly!.matched!),
                       "Fitted parts with a book operation: 2. Molded carpet set, 2 h; 1 more")
    }

    func testWitnessedTotalIsAFloorOnlyWhenTheReaderSaysSo() throws {
        let w = try appraisal().totals!.witnessed!
        XCTAssertEqual(LaborWords.witnessedTotal(w), "71 h to 247 h, typical 81 h")
        var floor = w; floor.max_witnessed = false
        XCTAssertEqual(LaborWords.witnessedTotal(floor), "at least 71 h, typical 81 h")
        XCTAssertNil(LaborWords.witnessedTotal(.init(hours_min: nil, hours_typical: nil, hours_max: 40)))
        // 20261125033000: a witnessed max that leaves segments unknown is not a bound either.
        let known = LaborAppraisal.WitnessedTotal(hours_min: 71, hours_typical: 81, hours_max: 92, unknown_min_segments: 4, unknown_max_segments: 4)
        XCTAssertEqual(LaborWords.witnessedTotal(known), "at least 71 h, typical 81 h")
        XCTAssertEqual(LaborWords.witnessedUnknown(known), "4 segments with no witnessed minimum, 4 with no witnessed maximum")
        XCTAssertEqual(LaborWords.witnessedUnknown(.init(unknown_min_segments: 0)), "")
    }

    func testStepsAndPartsUseTheReadersNames() {
        let names = LaborNames(transitions: ["t1": .init(label: "Full body block sand")], operations: ["INT-SEATS-RR": .init(name: "Seats R&R (pair)")])
        XCTAssertEqual(LaborWords.step(LaborStageStep(from_stage: "primed", to_stage: "blocked", transition_id: "t1"), names), "Full body block sand")
        XCTAssertEqual(LaborWords.step(LaborStageStep(from_stage: "primed", to_stage: "blocked", transition_id: "t2"), names), "primed to blocked")
        XCTAssertEqual(LaborWords.parts("Fitted parts with a book operation",
                                        [LaborPart(item_id: "r2", hours: 1, operation_code: "INT-SEATS-RR")], names),
                       "Fitted parts with a book operation: 1. Seats R&R (pair), 1 h")
    }

    func testCoverageCountsPricedSegmentsAndDatesInTheViewersZone() throws {
        let a = try appraisal()
        let zone = ProfileClock.timeZone
        defer { ProfileClock.timeZone = zone }
        // 02:48 UTC on Nov 25 is Nov 24 in Las Vegas: the viewer's day, not the server's.
        ProfileClock.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertEqual(LaborWords.coverage(a), "4 of 5 segments with hours · Nov 24, 2026")
        ProfileClock.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(LaborWords.coverage(a), "4 of 5 segments with hours · Nov 25, 2026")
    }

    func testOnlyExactShopPaperHoursAreAttributed() throws {
        var segment = try appraisal().segments[0]
        guard case .attributed = LaborWords.hoursStatus(segment) else { return XCTFail("exact shop-paper hours should be attributed") }
        segment.hours_max = 51
        guard case .projected = LaborWords.hoursStatus(segment) else { return XCTFail("a mixed range is projected") }
        segment.hours_max = segment.paper_hours
        segment.hours_basis = "book_at_or_above_paper"
        guard case .projected = LaborWords.hoursStatus(segment) else { return XCTFail("a book range is projected") }
        segment.hours_basis = "shop_paper"
        segment.paper_hours = nil
        guard case .projected = LaborWords.hoursStatus(segment) else { return XCTFail("missing paper hours are not attributed") }
    }

    func testStoredFoldStatusKeepsStaleAndFailedResultsQualified() throws {
        let zone = ProfileClock.timeZone
        defer { ProfileClock.timeZone = zone }
        ProfileClock.timeZone = TimeZone(identifier: "UTC")!
        var a = try appraisal()
        XCTAssertNil(LaborWords.foldStatus(a), "older readers need no invented status")
        a.state = .init(fresh: true, computed: true, computed_at: a.as_of)
        XCTAssertNil(LaborWords.foldStatus(a))
        a.state?.fresh = false
        XCTAssertEqual(LaborWords.foldStatus(a), "Last calculated Nov 25, 2026. An update is needed.")
        a.state?.error = "internal error"
        XCTAssertEqual(LaborWords.foldStatus(a), "Last calculated Nov 25, 2026. The update failed.")
    }

    func testNotYetComputedFoldDecodesWithoutPretendingThereAreNoWorkRecords() throws {
        let pending = Data("""
        {"status":"not_yet_computed","segments":[],"state":{"fresh":false,"computed":false,"error":null}}
        """.utf8)
        var a = try JSONDecoder().decode(LaborAppraisal.self, from: pending)
        XCTAssertEqual(LaborWords.foldStatus(a), "Labor appraisal has not been calculated yet.")
        a.state?.error = "internal error"
        XCTAssertEqual(LaborWords.foldStatus(a), "Labor appraisal could not be calculated.")
    }

    func testPhotoLinksUseOnlyExplicitReassemblyImageReferences() throws {
        let data = Data("""
        {"segment":"reassembly","evidence_ids":["00000000-0000-4000-8000-000000000002"],
         "witness_share":{"pieces":[{"image_id":"00000000-0000-4000-8000-000000000003"}]},
         "reassembly":{"matched":[
           {"judgment_id":"00000000-0000-4000-8000-000000000004","image_id":"00000000-0000-4000-8000-000000000001","part":{"name":"Carpet"}},
           {"judgment_id":"00000000-0000-4000-8000-000000000005","image_id":"not-a-uuid","part":{"name":"Bad reference"}},
           {"image_id":"00000000-0000-4000-8000-000000000006","part":{"name":"Unverifiable association"}}],
           "unmatched":[{"part":{"name":"No photo returned"}}]}}
        """.utf8)
        let segment = try JSONDecoder().decode(LaborSegment.self, from: data)
        let links = LaborPhotoReference.from(segment, names: nil)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.imageId.uuidString.lowercased(), "00000000-0000-4000-8000-000000000001")
        XCTAssertEqual(links.first?.judgmentId.uuidString.lowercased(), "00000000-0000-4000-8000-000000000004")
        XCTAssertEqual(links.first?.part, "Carpet")
    }

    func testPhotoLinksRefuseAnotherVehicleOrAccount() throws {
        let data = Data("""
        {"vehicle_id":"00000000-0000-4000-8000-000000000001",
         "segments":[{"segment":"reassembly","reassembly":{"matched":[
           {"judgment_id":"00000000-0000-4000-8000-000000000004","image_id":"00000000-0000-4000-8000-000000000002"}]}}]}
        """.utf8)
        let appraisal = try JSONDecoder().decode(LaborAppraisal.self, from: data)
        XCTAssertEqual(LaborPhotoReference.from(appraisal, vehicleId: "00000000-0000-4000-8000-000000000001", segment: "reassembly")?.count, 1)
        XCTAssertNil(LaborPhotoReference.from(appraisal, vehicleId: "00000000-0000-4000-8000-000000000003", segment: "reassembly"))
        XCTAssertNil(LaborPhotoReference.from(appraisal, vehicleId: "not-a-vehicle", segment: "reassembly"))
        XCTAssertNil(LaborPhotoReference.from(appraisal, vehicleId: "00000000-0000-4000-8000-000000000001", segment: "engine"))
        XCTAssertTrue(LaborPhotoAccess.allows(openedAs: nil, current: nil, signedIn: false))
        XCTAssertTrue(LaborPhotoAccess.allows(openedAs: "a", current: "a", signedIn: true))
        XCTAssertFalse(LaborPhotoAccess.allows(openedAs: "a", current: "b", signedIn: true))
        XCTAssertFalse(LaborPhotoAccess.allows(openedAs: "a", current: nil, signedIn: false))
        XCTAssertFalse(LaborPhotoAccess.allows(openedAs: "a", current: "a", signedIn: false))
        XCTAssertFalse(LaborPhotoAccess.allows(openedAs: nil, current: "a", signedIn: true))
    }

    // labor_sources_v1: a receipt line the reader says this account may open becomes a link; the rest is counted.
    private let carId = "00000000-0000-4000-8000-0000000000a1"
    private func sources(_ body: String) throws -> LaborSegmentSources {
        try JSONDecoder().decode(LaborSegmentSources.self, from: Data(body.utf8))
    }

    func testReceiptsOpenOnlyWhereTheReaderSaysTheyDo() throws {
        let read = try sources("""
        {"vehicle_id":"\(carId)","segment":"gearbox","tied":true,"openable_count":3,"unopenable_count":2,
         "sources":[
          {"kind":"receipt_line","openable":true,"id":"00000000-0000-4000-8000-000000000011","receipt_id":"00000000-0000-4000-8000-000000000021","line_number":2,"page_date":"2025-01-29"},
          {"kind":"receipt_line","openable":true,"id":"00000000-0000-4000-8000-000000000012","receipt_id":"00000000-0000-4000-8000-000000000021","line_number":1,"page_date":"2025-01-29"},
          {"kind":"receipt_line","openable":true,"id":"00000000-0000-4000-8000-000000000013","receipt_id":"00000000-0000-4000-8000-000000000022","line_number":1,"page_date":"2025-02-05"},
          {"kind":"photo","openable":false},
          {"kind":"receipt_line","openable":false}]}
        """)
        let receipts = LaborSourceWords.receipts(read, vehicleId: carId, segment: "gearbox")
        XCTAssertEqual(receipts.count, 2, "one link per receipt, in the reader's order")
        XCTAssertEqual(receipts[0].receiptId.uuidString.lowercased(), "00000000-0000-4000-8000-000000000021")
        XCTAssertEqual(receipts[0].label, "Receipt 2025-01-29 · line 1, 2")
        XCTAssertEqual(receipts[1].label, "Receipt 2025-02-05 · line 1")
        XCTAssertEqual(LaborSourceWords.unavailable(read, vehicleId: carId, segment: "gearbox"),
                       "2 of 5 sources for this segment cannot be opened here yet.")
    }

    func testNothingOpensOnAnotherCarSegmentOrAnEmptyAnswer() throws {
        let body = """
        {"vehicle_id":"\(carId)","segment":"gearbox","tied":true,"unopenable_count":0,
         "sources":[{"kind":"receipt_line","openable":true,"receipt_id":"00000000-0000-4000-8000-000000000021","line_number":1,"page_date":"2025-01-29"}]}
        """
        let read = try sources(body)
        XCTAssertEqual(LaborSourceWords.receipts(read, vehicleId: carId, segment: "gearbox").count, 1)
        XCTAssertTrue(LaborSourceWords.receipts(read, vehicleId: "00000000-0000-4000-8000-0000000000a2", segment: "gearbox").isEmpty)
        XCTAssertTrue(LaborSourceWords.receipts(read, vehicleId: carId, segment: "engine").isEmpty)
        XCTAssertTrue(LaborSourceWords.receipts(read, vehicleId: "not-a-vehicle", segment: "gearbox").isEmpty)
        XCTAssertNil(LaborSourceWords.unavailable(read, vehicleId: carId, segment: "gearbox"), "everything opens: no sentence")
        // A foreign, empty or missing answer keeps the old sentence and opens nothing.
        for foreign in [try sources("{}"), try sources(#"{"vehicle_id":"00000000-0000-4000-8000-0000000000a2","segment":"gearbox","sources":[]}"#)] {
            XCTAssertEqual(LaborSourceWords.unavailable(foreign, vehicleId: carId, segment: "gearbox"), LaborSourceWords.generic)
            XCTAssertTrue(LaborSourceWords.receipts(foreign, vehicleId: carId, segment: "gearbox").isEmpty)
        }
        XCTAssertEqual(LaborSourceWords.unavailable(nil, vehicleId: carId, segment: "gearbox"), LaborSourceWords.generic)
        // A source with a receipt id but openable false (or not a uuid) is never a link.
        let closed = try sources("""
        {"vehicle_id":"\(carId)","segment":"gearbox","sources":[
          {"kind":"receipt_line","openable":false,"receipt_id":"00000000-0000-4000-8000-000000000021"},
          {"kind":"receipt_line","openable":true,"receipt_id":"not-a-uuid"}]}
        """)
        XCTAssertTrue(LaborSourceWords.receipts(closed, vehicleId: carId, segment: "gearbox").isEmpty)
    }

    func testAnUntiedViewerIsToldWhyReceiptsStayClosed() throws {
        let read = try sources("""
        {"vehicle_id":"\(carId)","segment":"gearbox","tied":false,"openable_count":0,"unopenable_count":2,
         "sources":[{"kind":"receipt_line","openable":false},{"kind":"receipt_line","openable":false}]}
        """)
        XCTAssertTrue(LaborSourceWords.receipts(read, vehicleId: carId, segment: "gearbox").isEmpty)
        XCTAssertEqual(LaborSourceWords.unavailable(read, vehicleId: carId, segment: "gearbox"),
                       "2 of 2 sources for this segment cannot be opened here. Receipts open only for accounts tied to this vehicle.")
    }

    func testBasisInTheReadersWordsElseTheKey() {
        let names = LaborNames(bases: ["uncited_seed": .init(label: "book estimate, no cited source")])
        XCTAssertEqual(LaborWords.basisWords("uncited_seed", names), "book estimate, no cited source")
        XCTAssertEqual(LaborWords.basisWords("shop_paper", names), "shop paper")
    }
}
