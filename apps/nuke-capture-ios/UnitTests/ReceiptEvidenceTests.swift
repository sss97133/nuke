import XCTest
@testable import NukeCapture

@MainActor
final class ReceiptEvidenceTests: XCTestCase {
    let receipt = UUID(uuidString: "00000000-0000-4000-8000-00000000a001")!
    let vehicle = UUID(uuidString: "00000000-0000-4000-8000-00000000c001")!
    let linkId = UUID(uuidString: "00000000-0000-4000-8000-00000000b001")!
    func link(date: String? = "2026-03-09", vehicle: UUID? = nil, retired: String? = nil) -> ReceiptEvidenceLink {
        .init(id: linkId, receipt_id: receipt, vehicle_id: vehicle ?? self.vehicle,
              status: "linked", retired_at: retired, page_date: date)
    }
    func day(tied: Bool = true, date: String = "2026-03-09", id: UUID? = nil) -> ReceiptEvidenceDay {
        .init(date: date, tied: tied, documents: [.init(receipt_id: id ?? receipt,
            document_id: nil, date: date, date_source: "transaction_date", date_basis: nil,
            document_kind: "parts_service", link_basis: "cited_document", currency: nil,
            lines: [.init(line_number: 1, description: "Corrected part", part_number: "P-1", quantity: .number(0),
                          unit_price: nil, amount: .number(0), hours: nil, performer: nil, line_date: nil)])])
    }
    func workRead() throws -> ReceiptWorkContextRead {
        try JSONDecoder().decode(ReceiptWorkContextRead.self, from: Data(ReceiptDepthFixtures.work.utf8))
    }
    func testHistoricalReadingKeepsItsOwnPhotoAndIsNotPresentedAsCurrent() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(ReceiptDepthFixtures.work.utf8)) as? [String: Any])
        var lines = try XCTUnwrap(object["lines"] as? [[String: Any]])
        lines[0].removeValue(forKey: "historical_judgment")
        object["lines"] = lines
        let old = try JSONDecoder().decode(ReceiptWorkContextRead.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.lines.first?.historical_judgment, "Older reader payloads remain compatible")
        let frameID = "00000000-0000-4000-8000-00000000d001"
        lines[0]["historical_judgment"] = [
            "answer": ["visible": "yes", "installed": "cannot_tell", "confidence": 0.6, "quote": "A part is visible"],
            "frame": ["image_id": frameID, "image_url": "https://example.invalid/photo.jpg", "taken_at": "2026-03-09"]
        ]
        object["lines"] = lines
        let decoded = try JSONDecoder().decode(ReceiptWorkContextRead.self, from: JSONSerialization.data(withJSONObject: object))
        let reading = try XCTUnwrap(decoded.lines.first?.historical_judgment)
        XCTAssertEqual(reading.frame?.image_id, UUID(uuidString: frameID))
        XCTAssertEqual(reading.answer?.quote, "A part is visible")
        XCTAssertTrue(ReceiptWorkWords.historical(reading).contains("photo context has since changed"))
        XCTAssertTrue(ReceiptWorkWords.historical(reading).contains("installed cannot tell"))
    }
    func testCurrentReadingDecodesItsCitedFrameIdentity() throws {
        let line = try XCTUnwrap(workRead().lines.first)
        let citedID = try XCTUnwrap(line.judgment?.answer?.image_id)
        let frame = try XCTUnwrap(line.frames.first { $0.image_id == citedID })
        XCTAssertEqual(frame.image_url, "https://fixture.nuke.invalid/current.jpg")
        let context = try XCTUnwrap(line.judgment?.answer?.frame_context)
        XCTAssertEqual(context.image_id, citedID)
        XCTAssertEqual(context.photo_taken_at, "2026-03-12T15:00:00+00:00")
        XCTAssertEqual(context.session?.id, UUID(uuidString: "00000000-0000-4000-8000-00000000e201"))
        XCTAssertEqual(context.session?.session_date, "2026-03-12")
    }
    func testWorkCitationNamesDocumentAndPreservesUnknownPage() throws {
        let decoder = JSONDecoder()
        let resolved = try decoder.decode(ReceiptWorkContextLine.Lineage.self, from: Data(
            #"{"source_document_table":"vehicle_documents","line_number":3,"link_basis":"cited_document","page":2}"#.utf8))
        XCTAssertEqual(ReceiptWorkWords.source(resolved), "Vehicle document · line 3 · cited by the receipt")
        XCTAssertEqual(ReceiptWorkWords.page(resolved), "2")
        let unknown = try decoder.decode(ReceiptWorkContextLine.Lineage.self, from: Data(
            #"{"source_document_table":"unknown_ingest_v2","page":null}"#.utf8))
        XCTAssertEqual(ReceiptWorkWords.source(unknown), "Receipt record")
        XCTAssertEqual(ReceiptWorkWords.page(unknown), "The receipt line hasn’t been matched to a page.")
    }

    func testSessionReadingKeepsReceiptItemPhotoAndSourceDateSeparate() throws {
        let read = try JSONDecoder().decode(ReceiptSessionReadings.self, from: Data(ReceiptDepthFixtures.sessionReadings.utf8))
        XCTAssertTrue(read.available)
        let line = try XCTUnwrap(read.readings.first)
        XCTAssertEqual(line.evidence_id, UUID(uuidString: "00000000-0000-4000-8000-00000000f101"))
        XCTAssertEqual(line.question_id, UUID(uuidString: "00000000-0000-4000-8000-00000000f301"))
        XCTAssertEqual(line.receipt_id, receipt)
        XCTAssertEqual(line.item_id, UUID(uuidString: "00000000-0000-4000-8000-00000000f201"))
        XCTAssertEqual(line.photo_id, UUID(uuidString: "00000000-0000-4000-8000-00000000e001"))
        XCTAssertEqual(line.source_date, "2026-03-09")
        XCTAssertEqual(line.photo_taken_at, "2026-03-12T15:00:00+00:00")
    }
    func reads(day: ReceiptEvidenceDay? = nil, work: ReceiptWorkContextRead? = nil) -> ReceiptEvidenceReaders.Reads {
        let row = link(), payload = day ?? self.day()
        return .init(links: { _ in [row] }, day: { _, _ in payload }, work: { _, _ in
            guard let work else { throw URLError(.cannotFindHost) }
            return work
        })
    }
    func refused(_ result: JobLoad<ReceiptEvidence>, file: StaticString = #filePath, line: UInt = #line) {
        guard case .refused = result else { return XCTFail("Expected refusal", file: file, line: line) }
    }
    func testSyntheticAuditAndSourceUseTheProductionDecoderContracts() throws {
        let proof = try JSONDecoder().decode(InvestmentProof.self, from: Data(ReceiptDepthFixtures.proof.utf8))
        XCTAssertEqual(proof.audit?.receipts?.first?.id, receipt)
        XCTAssertEqual(proof.proven.parts.value, 35)
        let payload = try JSONDecoder().decode(ReceiptEvidenceDay.self, from: Data(ReceiptDepthFixtures.day.utf8))
        XCTAssertTrue(payload.tied)
        XCTAssertEqual(payload.documents.first?.receipt_id, receipt)
        XCTAssertEqual(payload.documents.first?.lines.count, 2)
    }
    func testExactCurrentMembershipUsesCanonicalCorrectedLinesPreservesZeroAndUnknownCurrency() async {
        var requests: [String] = []
        let row = link(), payload = day()
        let readers = ReceiptEvidenceReaders.Reads(links: { id in
            XCTAssertEqual(id, self.receipt); requests.append("link"); return [row]
        }, day: { vehicle, date in
            XCTAssertEqual(vehicle, self.vehicle); XCTAssertEqual(date, "2026-03-09")
            requests.append("day"); return payload
        }, work: { vehicle, date in
            XCTAssertEqual(vehicle, self.vehicle); XCTAssertEqual(date, "2026-03-09")
            requests.append("work"); return try self.workRead()
        })
        let result = await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: readers, account: { "viewer" })
        guard case .loaded(let evidence) = result else { return XCTFail("Expected canonical receipt") }
        XCTAssertEqual(requests, ["link", "day", "work", "link"])
        XCTAssertEqual(evidence.document.lines.first?.description, "Corrected part")
        XCTAssertEqual(evidence.document.lines.first?.amount, .number(0))
        XCTAssertNil(evidence.document.currency)
        XCTAssertNil(evidence.document.lines.first?.performer)
    }
    func testUnknownOrMalformedDateNeverGuessesOrCallsSourceReader() async {
        for date in [nil, "", "2026-02-30", "2026-3-9", "2026-03-09T00:00:00Z"] as [String?] {
            let row = link(date: date)
            let readers = ReceiptEvidenceReaders.Reads(links: { _ in [row] }, day: { _, _ in
                XCTFail("Unknown date must stop before source read"); return self.day()
            }, work: { _, _ in XCTFail("Unknown date must stop before context read"); return try self.workRead() })
            refused(await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: readers, account: { "viewer" }))
        }
    }
    func testMissingWrongVehicleRetiredAndAmbiguousLinksNeverReadDetails() async {
        let cases: [[ReceiptEvidenceLink]] = [[], [link(vehicle: UUID())], [link(retired: "2026-03-10")], [link(), link()]]
        for rows in cases {
            let readers = ReceiptEvidenceReaders.Reads(links: { _ in rows }, day: { _, _ in
                XCTFail("Ineligible link must stop before source read"); return self.day()
            }, work: { _, _ in XCTFail("Ineligible link must stop before context read"); return try self.workRead() })
            refused(await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: readers, account: { "viewer" }))
        }
    }
    func testMaskedPayloadCannotPublishEvenWithPlantedAmounts() async {
        refused(await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle,
            reads: reads(day: day(tied: false)), account: { nil }))
    }
    func testMissingOrDuplicateExactReceiptCannotBorrowOtherDocument() async {
        for payload in [day(id: UUID()), ReceiptEvidenceDay(date: "2026-03-09", tied: true, documents: []),
                        ReceiptEvidenceDay(date: "2026-03-09", tied: true, documents: day().documents + day().documents)] {
            refused(await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: reads(day: payload), account: { "viewer" }))
        }
    }
    func testChangedDateCannotBorrowNeighboringDay() async {
        refused(await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle,
            reads: reads(day: day(date: "2026-03-10")), account: { "viewer" }))
    }
    func testWithdrawalDuringReadDiscardsPreviouslyReturnedItems() async {
        var calls = 0
        let row = link(), payload = day()
        let readers = ReceiptEvidenceReaders.Reads(links: { _ in calls += 1; return calls == 1 ? [row] : [] }, day: { _, _ in payload },
                                                   work: { _, _ in try self.workRead() })
        refused(await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: readers, account: { "viewer" }))
        XCTAssertEqual(calls, 2)
    }
    func testAccountSwitchDuringReadDiscardsPriorAccountPayload() async {
        var account: String? = "first"
        let row = link(), payload = day()
        let readers = ReceiptEvidenceReaders.Reads(links: { _ in [row] }, day: { _, _ in account = "second"; return payload },
                                                   work: { _, _ in try self.workRead() })
        refused(await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: readers, account: { account }))
    }
    func testEmptyCurrentLinesStayEmptyAndNetworkErrorStaysFailure() async {
        let empty = ReceiptEvidenceDay(date: "2026-03-09", tied: true, documents: [.init(receipt_id: receipt,
            document_id: nil, date: "2026-03-09", date_source: nil, date_basis: nil, document_kind: nil,
            link_basis: nil, currency: nil, lines: [])])
        let result = await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: reads(day: empty), account: { "viewer" })
        guard case .loaded(let evidence) = result else { return XCTFail("Empty is distinct from refused") }
        XCTAssertTrue(evidence.document.lines.isEmpty)
        let readers = ReceiptEvidenceReaders.Reads(links: { _ in throw URLError(.notConnectedToInternet) }, day: { _, _ in self.day() },
                                                   work: { _, _ in try self.workRead() })
        let failed = await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: readers, account: { "viewer" })
        guard case .refused(let refusal) = failed else { return XCTFail("Expected failure") }
        XCTAssertNotEqual(refusal.kind, .unavailable)
    }

    func testWorkContextDecodesAndAttachesOnlyToThisReceiptsLines() async throws {
        let work = try workRead()
        XCTAssertTrue(work.visible)
        XCTAssertEqual(work.lines.first?.status, "proposed")
        XCTAssertEqual(work.lines.first?.frames.count, 1)
        XCTAssertEqual(work.lines.first?.frames_hidden, 1)
        XCTAssertEqual(work.lines.first?.lineage.page_reason, "line-to-page mapping unresolved")
        XCTAssertEqual(work.lines.first?.printed_performer?.value, "FIXTURE TECH")
        XCTAssertEqual(work.lines.first?.custodian?.masked, true)
        let result = await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: reads(work: work), account: { "viewer" })
        guard case .loaded(let evidence) = result else { return XCTFail("Expected receipt with work context") }
        XCTAssertEqual(evidence.workLine(1)?.conclusion, "install_window_photographed")
        XCTAssertNil(evidence.workLine(2))
        XCTAssertEqual(evidence.withdrawnWork(2)?.reason, "line_removed")
        XCTAssertNil(evidence.withdrawnWork(1))
        let other = ReceiptEvidenceDay(date: "2026-03-09", tied: true, documents: [.init(receipt_id: receipt, document_id: nil, date: "2026-03-09",
            date_source: nil, date_basis: nil, document_kind: nil, link_basis: nil, currency: nil, lines: [])])
        let foreign = try JSONDecoder().decode(ReceiptWorkContextRead.self, from: Data(ReceiptDepthFixtures.work
            .replacingOccurrences(of: "\(receipt.uuidString.lowercased())", with: "00000000-0000-4000-8000-00000000a999").utf8))
        let borrowed = await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: reads(day: other, work: foreign), account: { "viewer" })
        guard case .loaded(let unborrowed) = borrowed else { return XCTFail("Expected receipt") }
        XCTAssertNil(unborrowed.workLine(1), "another receipt's context must not attach")
    }
    func testFailedOrInvisibleWorkContextLeavesTheReceiptAsItWas() async throws {
        let failed = await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: reads(work: nil), account: { "viewer" })
        guard case .loaded(let evidence) = failed else { return XCTFail("Context failure must not refuse the receipt") }
        XCTAssertNil(evidence.work)
        XCTAssertEqual(evidence.document.lines.first?.description, "Corrected part")
        let hidden = try JSONDecoder().decode(ReceiptWorkContextRead.self, from: Data(#"{"visible":false,"tied":false,"lines":[],"withdrawn":[]}"#.utf8))
        let invisible = await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle, reads: reads(work: hidden), account: { "viewer" })
        guard case .loaded(let plain) = invisible else { return XCTFail("Expected receipt") }
        XCTAssertNil(plain.work)
    }
    func testWorkWordsNeverClaimInstallationPaymentOrOwnership() throws {
        for code in ["install_window_photographed", "photographed_after_window", "no_zone_photo_after_purchase", "part_zone_unknown",
                     "receipt_day_photographed", "receipt_day_unphotographed", "work_day_photographed", "work_day_unphotographed",
                     "undated_line", "not_work_evidence"] {
            let words = ReceiptWorkWords.conclusion(code).lowercased()
            XCTAssertFalse(words.contains("installed") || words.contains("paid") || words.contains("owner"), words)
        }
        XCTAssertTrue(ReceiptWorkWords.notAsserted.contains("Not proof of installation, payment, ownership, or who did the work"))
        let answered = try XCTUnwrap(workRead().lines.first?.judgment)
        XCTAssertEqual(ReceiptWorkWords.judgment(answered), "Answered, a model's reading (not a sign): visible yes · installed cannot tell · confidence 0.60")
        XCTAssertEqual(ReceiptWorkWords.withdrawal("link_retired"), "the receipt is no longer linked to this vehicle")
    }
}

extension ReceiptEvidenceTests {
    func testDocumentMenuRequiresOneCurrentDatedMembershipForEachReceipt() throws {
        let date = "2026-03-09", result = day()
        let rows = try XCTUnwrap(GarageDocument.menu(result, on: date))
        XCTAssertEqual(rows.map(\.id), [receipt])
        XCTAssertEqual(rows.map(\.lines), [1])
        XCTAssertNil(GarageDocument.menu(day(tied: false), on: date))
        XCTAssertNil(GarageDocument.menu(result, on: "2026-03-10"))
        XCTAssertNil(GarageDocument.menu(day(date: "2026-02-31"), on: "2026-02-31"))
        XCTAssertNil(GarageDocument.menu(.init(date: date, tied: true, documents: result.documents + result.documents), on: date))
        XCTAssertNil(GarageDocument.menu(.init(date: date, tied: true, documents: day(date: "2026-03-10").documents), on: date))
        XCTAssertEqual(GarageDocument.menu(.init(date: date, tied: true, documents: []), on: date), [])
    }

    func testOpeningDayRejectsAReceiptWhoseLinkMovedToAnotherDate() async {
        var source = reads()
        source.day = { _, _ in XCTFail("Do not follow a superseded day silently"); return self.day() }
        refused(await ReceiptEvidenceReaders.load(receipt: receipt, vehicle: vehicle,
                                                  expectedDay: "2026-03-08", reads: source))
    }
}
