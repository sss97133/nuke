import XCTest
import UIKit
@testable import NukeCapture

@MainActor
final class PaperworkQueueTests: XCTestCase {
    private let a = UUID(), b = UUID()
    private var signedIn: UUID?
    private var paused = true
    private var sent: [PaperworkPage] = []
    private var root: URL!
    private var reads = 0

    override func setUp() async throws {
        signedIn = a
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        root = dir
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
    }

    private func queue(send: ((PaperworkPage, Data) async throws -> PaperworkReceipt)? = nil) -> PaperworkQueue {
        PaperworkQueue(directory: root, currentAccount: { self.signedIn }, shouldHold: { self.paused },
                       send: { page, bytes in
            self.sent.append(page)
            if let send { return try await send(page, bytes) }
            return self.receipt(page)
        }, recognize: { _ in
            self.reads += 1
            return "Box 3"
        })
    }

    private func receipt(_ p: PaperworkPage, account: UUID? = nil, pageID: UUID? = nil) -> PaperworkReceipt {
        let n = String(format: "%03d", p.pageIndex + 1)
        return PaperworkReceipt(id: UUID(), uploaded_by: account ?? p.accountID,
            client_page_id: pageID ?? UUID(uuidString: p.id)!, document_id: UUID(uuidString: p.documentId)!,
            page_index: p.pageIndex, page_count: p.pageCount, scanned_at: p.scannedAt,
            storage_path: "documents/2026/12/13/paperwork_\(p.documentId)_p\(n)_\(p.id).jpg")
    }

    private func file(_ p: PaperworkPage, _ ext: String) -> URL {
        root.appendingPathComponent(p.accountID!.uuidString.lowercased()).appendingPathComponent("\(p.id).\(ext)")
    }

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private func stage(_ q: PaperworkQueue, label: Bool = false) async throws -> PaperworkPage {
        await q.enqueue(document: [image()], explicitLabel: label, account: a)
        return try XCTUnwrap(q.pages.first)
    }

    func testUnreadableJPEGAfterOCRSurvivesRelaunchAndRetriesTheOriginalPage() async throws {
        let q = queue { _, _ in throw URLError(.notConnectedToInternet) }
        let p = try await stage(q)
        paused = false
        await q.kick()?.value
        XCTAssertTrue(try XCTUnwrap(q.pages.first).ocrDone)
        sent.removeAll()
        let jpg = file(p, "jpg"), sidecar = file(p, "json")
        let bytes = try Data(contentsOf: jpg)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: jpg.path)
        XCTAssertThrowsError(try Data(contentsOf: jpg))
        let restored = queue()
        await restored.kick()?.value
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(restored.pages.first?.id, p.id)
        XCTAssertEqual(restored.uploadedCount, 0)
        XCTAssertNotNil(restored.lastError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: jpg.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sidecar.path))

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: jpg.path)
        let retry = queue()
        retry.retryFailed()
        await retry.kick()?.value
        XCTAssertEqual(sent.map(\.id), [p.id])
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(retry.pendingCount, 0)
        XCTAssertEqual(try Data(contentsOf: jpg), bytes)
        let again = queue()
        await again.kick()?.value
        XCTAssertEqual(again.uploadedCount, 1)
        XCTAssertEqual(sent.count, 1)
    }

    func testMissingOrReplacedJPEGCannotAdvanceLabelOrUpload() async throws {
        let q = queue()
        let p = try await stage(q, label: true)
        let jpg = file(p, "jpg")
        let original = try Data(contentsOf: jpg)
        try FileManager.default.removeItem(at: jpg)
        paused = false
        await q.kick()?.value
        XCTAssertFalse(try XCTUnwrap(q.pages.first).ocrDone)
        try Data([1, 2, 3]).write(to: jpg)
        await q.kick()?.value
        XCTAssertNil(q.tracker.current)
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(sent.isEmpty)
        try original.write(to: jpg)
        await q.kick()?.value
        XCTAssertEqual(q.tracker.current?.labelPageId, p.id)
        XCTAssertEqual(q.uploadedCount, 1)
    }

    func testUnreadableSecondPageStopsBatchUntilExplicitRetryAfterLimit() async throws {
        let q = queue()
        await q.enqueue(document: [image(), image()], explicitLabel: true, account: a)
        let original = q.pages
        let jpg = file(try XCTUnwrap(original.last), "jpg")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: jpg.path)
        paused = false
        for _ in 0..<9 { await q.kick()?.value }
        XCTAssertEqual(q.pages.map(\.attempts), [0, 8])
        XCTAssertNil(q.tracker.current)
        XCTAssertTrue(sent.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: jpg.path)
        let reopened = queue()
        await reopened.kick()?.value
        XCTAssertTrue(sent.isEmpty)
        reopened.retryFailed()
        await reopened.kick()?.value
        XCTAssertEqual(sent.map(\.id), original.map(\.id))
        XCTAssertEqual(sent.map(\.pageIndex), [0, 1])
        XCTAssertEqual(reopened.tracker.current?.labelPageId, original.first?.id)
        XCTAssertEqual(reopened.uploadedCount, 2)
    }

    func testFailedBatchSaveAfterSidecarsReplaysLabelBeforeFollowingDocumentOnRelaunch() async throws {
        let q = queue()
        let label = try await stage(q, label: true)
        await q.enqueue(document: [image(), image()], explicitLabel: false, account: a)
        let ids = q.pages.map(\.id)
        let sidecar = file(label, "json")
        let tracker = sidecar.deletingLastPathComponent().appendingPathComponent("tracker")
        // Only the tracker write fails. The real page sidecar can still be replaced atomically.
        try FileManager.default.createDirectory(at: tracker, withIntermediateDirectories: false)
        paused = false
        await q.kick()?.value
        let saved = try JSONDecoder().decode(PaperworkPage.self, from: Data(contentsOf: sidecar))
        XCTAssertTrue(saved.ocrDone)
        XCTAssertTrue(saved.isLabelCard)
        XCTAssertNil(q.tracker.current)
        XCTAssertNotNil(q.lastError)
        XCTAssertTrue(sent.isEmpty)
        try FileManager.default.removeItem(at: tracker)

        let reopened = queue()
        await reopened.kick()?.value
        XCTAssertEqual(sent.map(\.id), ids)
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(reopened.tracker.current?.labelPageId, label.id)
        XCTAssertEqual(reopened.tracker.documentsInBatch, 1)
        XCTAssertEqual(sent.dropFirst().compactMap { $0.batch?.labelPageId }, [label.id, label.id])
        XCTAssertEqual(queue().tracker, reopened.tracker)
    }

    private func interruptReplacementTracker() async throws -> (previous: PaperworkPage, pending: [PaperworkPage]) {
        let q = queue()
        let previous = try await stage(q, label: true)
        paused = false
        await q.kick()?.value
        paused = true
        await q.enqueue(document: [image(), image()], explicitLabel: true, account: a)
        await q.enqueue(document: [image(), image()], explicitLabel: false, account: a)
        let tracker = file(previous, "json").deletingLastPathComponent().appendingPathComponent("tracker")
        let committed = try Data(contentsOf: tracker)
        // Fail just the final atomic write, then restore the last durable tracker for relaunch.
        try FileManager.default.removeItem(at: tracker)
        try FileManager.default.createDirectory(at: tracker, withIntermediateDirectories: false)
        paused = false
        await q.kick()?.value
        XCTAssertNotNil(q.lastError)
        XCTAssertEqual(q.tracker.classifiedThrough, previous.sequence)
        XCTAssertEqual(sent.map(\.id), [previous.id])
        try FileManager.default.removeItem(at: tracker)
        try committed.write(to: tracker, options: .atomic)
        let disk = queue()
        XCTAssertEqual(disk.tracker.current?.labelPageId, previous.id)
        XCTAssertEqual(disk.pages.map(\.ocrDone), [true, true, false, false])
        XCTAssertEqual(disk.pages.map(\.isLabelCard), [true, true, false, false])
        return (previous, disk.pages)
    }

    func testCompletedSidecarsWithPreviousTrackerReplayBeforeSendingBatchEvidence() async throws {
        let (_, pending) = try await interruptReplacementTracker()
        let label = try XCTUnwrap(pending.first)
        var payloads: [PaperworkPagePayload] = []
        let reopened = queue { page, bytes in
            payloads.append(.make(page: page, imageData: bytes))
            return self.receipt(page)
        }
        await reopened.kick()?.value
        XCTAssertEqual(payloads.map(\.client_page_id), pending.map(\.id))
        XCTAssertTrue(payloads.prefix(2).allSatisfy { $0.is_label_card && $0.batch == nil })
        XCTAssertEqual(payloads.suffix(2).compactMap { $0.batch?.label_page_id }, [label.id, label.id])
        XCTAssertEqual(payloads.suffix(2).compactMap { $0.batch?.label_document_id }, [label.documentId, label.documentId])
        let again = queue()
        await again.kick()?.value
        XCTAssertEqual(again.tracker.current?.labelPageId, label.id)
        XCTAssertEqual(again.tracker.classifiedThrough, pending.last?.sequence)
        XCTAssertEqual(again.tracker.documentsInBatch, 1)
        XCTAssertEqual(again.uploadedCount, 5)
        XCTAssertEqual(sent.count, 5)
        XCTAssertEqual(reads, 5)
    }

    func testCachedLabelCannotAdvanceTrackerWithReplacedPageDuringRecovery() async throws {
        let (previous, pending) = try await interruptReplacementTracker()
        let label = try XCTUnwrap(pending.first)
        let jpg = file(try XCTUnwrap(pending.dropFirst().first), "jpg")
        let original = try Data(contentsOf: jpg)
        try Data([1, 2, 3]).write(to: jpg, options: .atomic)
        let reopened = queue()
        await reopened.kick()?.value
        XCTAssertNotNil(reopened.lastError)
        XCTAssertEqual(sent.map(\.id), [previous.id])
        let retry = queue()
        XCTAssertEqual(retry.tracker.classifiedThrough, previous.sequence)
        XCTAssertEqual(retry.tracker.current?.labelPageId, previous.id)
        XCTAssertEqual(retry.pages.map(\.id), pending.map(\.id))
        XCTAssertEqual(retry.pages.map(\.ocrDone), [true, true, false, false])
        XCTAssertEqual(reads, 3)

        try original.write(to: jpg, options: .atomic)
        retry.retryFailed()
        await retry.kick()?.value
        XCTAssertEqual(sent.map(\.id), [previous.id] + pending.map(\.id))
        XCTAssertEqual(sent.suffix(2).compactMap { $0.batch?.labelPageId }, [label.id, label.id])
        XCTAssertEqual(retry.tracker.documentsInBatch, 1)
        XCTAssertEqual(retry.pendingCount, 0)
        XCTAssertEqual(reads, 5)
    }

    func testInterruptedSidecarsKeepPreviousBatchUntilReplacementLabelCommits() async throws {
        let q = queue()
        let previous = try await stage(q, label: true)
        paused = false
        await q.kick()?.value
        paused = true
        await q.enqueue(document: [image(), image()], explicitLabel: true, account: a)
        let replacement = try XCTUnwrap(q.pages.first)
        let second = file(try XCTUnwrap(q.pages.last), "json")
        let original = try Data(contentsOf: second)
        await q.enqueue(document: [image(), image()], explicitLabel: false, account: a)
        try FileManager.default.removeItem(at: second)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: false)
        paused = false
        await q.kick()?.value
        XCTAssertNotNil(q.lastError)
        XCTAssertEqual(q.pages.map(\.ocrDone), [true, false, false, false])
        XCTAssertEqual(q.tracker.current?.labelPageId, previous.id)
        XCTAssertEqual(sent.map(\.id), [previous.id])

        // Restore the old contents that an interrupted atomic write leaves behind.
        try FileManager.default.removeItem(at: second)
        try original.write(to: second)
        let reopened = queue()
        await reopened.kick()?.value
        XCTAssertEqual(reopened.tracker.current?.labelPageId, replacement.id)
        XCTAssertEqual(reopened.tracker.documentsInBatch, 1)
        XCTAssertEqual(sent.suffix(2).compactMap { $0.batch?.labelPageId }, [replacement.id, replacement.id])
        XCTAssertEqual(reopened.uploadedCount, 5)
        XCTAssertEqual(reads, 6)
    }

    func testInitialJPEGFailureCannotClassifyOrDeliverAPartialScanAfterRelaunch() async throws {
        let q = queue()
        let unencodable = UIImage()
        XCTAssertNil(unencodable.jpegData(compressionQuality: 0.8))
        await q.enqueue(document: [image(), unencodable, image()], explicitLabel: true, account: a)
        XCTAssertEqual(q.pages.map(\.pageIndex), [0, 2])
        XCTAssertNotNil(q.lastError)
        let ids = q.pages.map(\.id)
        paused = false
        await q.kick()?.value
        let reopened = queue()
        reopened.retryFailed()
        await reopened.kick()?.value
        XCTAssertEqual(reopened.pages.map(\.id), ids)
        XCTAssertTrue(reopened.pages.allSatisfy { !$0.ocrDone && $0.pageCount == 3 })
        XCTAssertNotNil(reopened.lastError)
        XCTAssertNil(reopened.tracker.current)
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(reopened.uploadedCount, 0)
        XCTAssertFalse(reopened.canScan)
        let incomplete = try XCTUnwrap(reopened.incompleteScanID)
        reopened.setAsideIncompleteScan(incomplete)
        await reopened.kick()?.value
        let rescan = queue()
        XCTAssertTrue(rescan.canScan)
        XCTAssertEqual(rescan.setAsidePageCount, 2)
        await rescan.enqueue(document: [image(), image(), image()], explicitLabel: true, account: a)
        await rescan.kick()?.value
        XCTAssertEqual(sent.map(\.pageIndex), [0, 1, 2])
        XCTAssertFalse(sent.contains { $0.documentId == incomplete })
        let restored = queue()
        await restored.kick()?.value
        XCTAssertEqual(restored.pages.map(\.id), ids)
        XCTAssertEqual(restored.uploadedCount, 3)
        XCTAssertEqual(restored.setAsidePageCount, 2)
        XCTAssertEqual(sent.count, 3)
    }

    func testMissingFirstSidecarHoldsLaterScanAndCannotPassOnFailedSetAside() async throws {
        let q = queue()
        await q.enqueue(document: [image(), image()], explicitLabel: true, account: a)
        let first = try XCTUnwrap(q.pages.first)
        await q.enqueue(document: [image(), image()], explicitLabel: false, account: a)
        // Recreate the disk state after the first page's JPEG write succeeds but its JSON write fails.
        try FileManager.default.removeItem(at: file(first, "json"))
        let restored = queue()
        paused = false
        await restored.kick()?.value
        XCTAssertEqual(restored.incompleteScanID, first.documentId)
        XCTAssertEqual(restored.pendingCount, 3)
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(sent.isEmpty)

        let tracker = file(first, "json").deletingLastPathComponent().appendingPathComponent("tracker")
        try FileManager.default.createDirectory(at: tracker, withIntermediateDirectories: false)
        restored.setAsideIncompleteScan(first.documentId)
        XCTAssertEqual(restored.setAsidePageCount, 0)
        XCTAssertFalse(restored.canScan)
        try FileManager.default.removeItem(at: tracker)
        let retry = queue()
        retry.setAsideIncompleteScan(first.documentId)
        await retry.kick()?.value
        XCTAssertEqual(sent.map(\.pageIndex), [0, 1])
        XCTAssertTrue(sent.allSatisfy { $0.documentId != first.documentId && $0.batch == nil })
        XCTAssertEqual(retry.setAsidePageCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file(first, "jpg").path))
    }

    func testFailedDocumentCommitRetriesOnceWithPreviousBatchAndPartlyDeliveredPages() async throws {
        let q = queue { page, _ in
            if page.pageIndex == 1 { throw URLError(.notConnectedToInternet) }
            return self.receipt(page)
        }
        let label = try await stage(q, label: true)
        paused = false
        await q.kick()?.value
        let tracker = file(label, "json").deletingLastPathComponent().appendingPathComponent("tracker")
        let previous = try Data(contentsOf: tracker)
        try FileManager.default.removeItem(at: tracker)
        try FileManager.default.createDirectory(at: tracker, withIntermediateDirectories: false)
        await q.enqueue(document: [image(), image()], explicitLabel: false, account: a)
        await q.kick()?.value
        XCTAssertEqual(q.tracker.documentsInBatch, 0)
        XCTAssertTrue(q.pages.allSatisfy(\.ocrDone))
        XCTAssertEqual(sent.map(\.id), [label.id])
        try FileManager.default.removeItem(at: tracker)
        try previous.write(to: tracker)
        await q.kick()?.value
        XCTAssertEqual(q.tracker.documentsInBatch, 1)
        XCTAssertEqual(q.pendingCount, 1)

        let reopened = queue()
        await reopened.kick()?.value
        XCTAssertEqual(sent.map(\.pageIndex), [0, 0, 1, 1])
        XCTAssertEqual(sent.dropFirst().compactMap { $0.batch?.labelPageId }, Array(repeating: label.id, count: 3))
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(reopened.uploadedCount, 3)
        XCTAssertEqual(reopened.tracker.documentsInBatch, 1)
        XCTAssertNil(reopened.incompleteScanID)
    }

    func testReceiptCheckpointFailureRecoversWithOneReadAfterUnlock() async throws {
        let q = queue { page, _ in
            let folder = self.file(page, "json").deletingLastPathComponent()
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            return self.receipt(page)
        }
        let p = try await stage(q)
        let jsonFile = file(p, "json")
        let folder = jsonFile.deletingLastPathComponent()
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        paused = false
        await q.kick()?.value
        XCTAssertEqual(q.pendingCount, 1)
        XCTAssertEqual(q.uploadedCount, 0)
        XCTAssertNotNil(q.lastError)
        XCTAssertNil(try JSONDecoder().decode(PaperworkPage.self, from: Data(contentsOf: jsonFile)).receiptID)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: jsonFile.path)
        let restored = httpQueue()
        XCTAssertFalse(restored.canScan)
        XCTAssertNotNil(restored.lastError)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: jsonFile.path)
        ScannerHTTP.install([.init(200, try json(for: p))])
        let kicks = (0..<4).map { _ in restored.kick() }
        for task in kicks { await task?.value }
        XCTAssertTrue(restored.canScan)
        XCTAssertEqual(ScannerHTTP.methods, ["GET"])
        XCTAssertEqual(restored.uploadedCount, 1)
        XCTAssertEqual(queue().uploadedCount, 1)
    }

    func testRefusedPageAndPrivateBatchNeverFollowTheNextLogin() async throws {
        let q = queue { _, _ in throw NSError(domain: "private-server-text", code: 403) }
        let p = try await stage(q, label: true)
        paused = false
        await q.kick()?.value
        XCTAssertEqual(q.tracker.current?.labelPageId, p.id)
        XCTAssertFalse(try String(contentsOf: file(p, "json"), encoding: .utf8).contains("private-server-text"))
        signedIn = nil
        await q.kick()?.value
        XCTAssertTrue(q.pages.isEmpty)
        XCTAssertNil(q.tracker.current)
        signedIn = b
        let reopened = queue()
        await reopened.kick()?.value
        XCTAssertNil(reopened.tracker.current)
        XCTAssertNil(reopened.lastError)
        XCTAssertEqual(reopened.capturedCount, 0)
        XCTAssertEqual(sent.count, 1)
        signedIn = a
        await reopened.kick()?.value
        XCTAssertEqual(sent.map(\.accountID), [a, a])
        XCTAssertEqual(sent.map(\.id), [p.id, p.id])
        XCTAssertEqual(reopened.tracker.current?.labelPageId, p.id)
        XCTAssertEqual(reopened.uploadedCount, 1)
        signedIn = b
        await reopened.kick()?.value
        XCTAssertEqual(reopened.capturedCount, 0)
        XCTAssertNil(reopened.tracker.current)
    }

    func testAccountChangeBeforeResponseCannotSettleOrChargeThePage() async throws {
        let q = queue { page, _ in
            self.signedIn = self.b
            return self.receipt(page)
        }
        let p = try await stage(q)
        paused = false
        await q.kick()?.value
        await q.kick()?.value
        XCTAssertEqual(q.capturedCount, 0)
        signedIn = a
        let pending = queue()
        XCTAssertEqual(pending.pages.first?.id, p.id)
        XCTAssertEqual(pending.pages.first?.attempts, 0)
        XCTAssertEqual(pending.uploadedCount, 0)
    }

    func testLegacyFilesAndLabelsStayUnclaimed() async throws {
        let old = PaperworkPage(id: UUID().uuidString, documentId: UUID().uuidString, pageIndex: 0,
            pageCount: 1, scannedAt: Date(), sequence: 1, explicitLabel: true, ocrDone: true, ocrText: "private")
        let bytes = try JSONEncoder().encode(old)
        let jpg = root.appendingPathComponent("\(old.id).jpg")
        let json = root.appendingPathComponent("\(old.id).json")
        try bytes.write(to: json)
        try Data([1, 2]).write(to: jpg)
        paused = false
        let q = queue()
        for owner in [a, b] {
            signedIn = owner
            await q.kick()?.value
            XCTAssertEqual(q.pendingCount, 0)
            XCTAssertNil(q.tracker.current)
        }
        XCTAssertEqual(try Data(contentsOf: json), bytes)
        XCTAssertEqual(try Data(contentsOf: jpg), Data([1, 2]))
        XCTAssertTrue(sent.isEmpty)
    }

    func testWrongAccountAndPageStayPendingUntilVerifiedRetry() async throws {
        let q = queue { page, _ in
            if self.sent.count == 1 { return self.receipt(page, account: self.b) }
            if self.sent.count == 2 { return self.receipt(page, pageID: UUID()) }
            return self.receipt(page)
        }
        let p = try await stage(q)
        paused = false
        for expected in [1, 2] {
            await q.kick()?.value
            XCTAssertEqual(q.uploadedCount, 0)
            XCTAssertEqual(q.pages.first?.attempts, expected)
        }
        await q.kick()?.value
        XCTAssertEqual(q.uploadedCount, 1)
        XCTAssertEqual(sent.map(\.id), [p.id, p.id, p.id])
    }

    func testLostResponseRecoversByReadingEvidenceWithoutPostingTwice() async throws {
        let q = httpQueue()
        let p = try await stage(q)
        let proof = try json(for: p)
        ScannerHTTP.install([.init(200, "[]"), .init(500, "{}"), .init(200, proof)])
        paused = false
        await q.kick()?.value
        XCTAssertEqual(q.pendingCount, 1)
        XCTAssertEqual(q.uploadedCount, 0)
        let recovered = httpQueue()
        await recovered.kick()?.value
        XCTAssertEqual(ScannerHTTP.methods, ["GET", "POST", "GET"])
        XCTAssertEqual(recovered.uploadedCount, 1)
        XCTAssertEqual(recovered.pendingCount, 0)
        XCTAssertTrue(ScannerHTTP.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer fixture" })
        for request in ScannerHTTP.requests where request.httpMethod == "GET" {
            let query = try XCTUnwrap(request.url?.query)
            XCTAssertTrue(query.contains("uploaded_by=eq.\(a.uuidString)"))
            XCTAssertTrue(query.contains("client_page_id=eq.\(p.id)"))
            XCTAssertFalse(query.contains("ocr_text"))
        }
    }

    func testDuplicateReplyNeedsMatchingEvidenceAndCannotCreateTwoReceipts() async throws {
        let q = httpQueue()
        let p = try await stage(q)
        let proof = try json(for: p)
        ScannerHTTP.install([.init(200, "[]"), .init(200, #"{"ok":true,"duplicate":true}"#),
                             .init(200, "[]"), .init(200, "[]"),
                             .init(200, #"{"ok":true}"#), .init(200, proof)])
        paused = false
        await q.kick()?.value
        XCTAssertEqual(q.pendingCount, 1)
        XCTAssertEqual(q.uploadedCount, 0)
        await q.kick()?.value
        XCTAssertEqual(q.pendingCount, 0)
        XCTAssertEqual(q.uploadedCount, 1)
        await httpQueue().kick()?.value
        XCTAssertEqual(ScannerHTTP.methods, ["GET", "POST", "GET", "GET", "POST", "GET"])
    }

    func testMismatchedOrAmbiguousEvidenceStopsBeforeUpload() async throws {
        let q = httpQueue()
        let p = try await stage(q)
        let invalid: [[String: Any]] = [
            ["uploaded_by": b.uuidString], ["uploaded_by": NSNull()], ["client_page_id": UUID().uuidString],
            ["document_id": UUID().uuidString], ["page_index": 1], ["page_count": 2],
            ["scanned_at": "2021-01-01T00:00:00Z"], ["storage_path": "documents/wrong.jpg"],
            ["storage_path": receipt(p).storage_path.replacingOccurrences(of: "/12/", with: "/../")]
        ]
        for change in invalid {
            let restored = httpQueue()
            ScannerHTTP.install([.init(200, try json(for: p, changing: change))])
            paused = false
            restored.retryFailed()
            await restored.kick()?.value
            XCTAssertEqual(ScannerHTTP.methods, ["GET"])
            XCTAssertEqual(restored.uploadedCount, 0)
            XCTAssertEqual(restored.pendingCount, 1)
        }
        let proof = try json(for: p)
        ScannerHTTP.install([.init(200, String(proof.dropLast()) + "," + String(proof.dropFirst()))])
        await q.kick()?.value
        XCTAssertEqual(q.uploadedCount, 0)
        XCTAssertEqual(q.pendingCount, 1)
        XCTAssertEqual(ScannerHTTP.methods, ["GET"])
    }

    private func json(for p: PaperworkPage, changing: [String: Any] = [:]) throws -> String {
        let fields: [String: Any] = [
            "id": UUID().uuidString, "uploaded_by": a.uuidString, "client_page_id": p.id,
            "document_id": p.documentId, "page_index": p.pageIndex, "page_count": p.pageCount,
            "scanned_at": PaperworkPagePayload.isoFormatter.string(from: p.scannedAt).replacingOccurrences(of: "Z", with: "+00:00"),
            "storage_path": receipt(p).storage_path
        ]
        let data = try JSONSerialization.data(withJSONObject: [fields.merging(changing) { _, new in new }])
        return String(decoding: data, as: UTF8.self)
    }

    private func httpQueue() -> PaperworkQueue {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ScannerHTTP.self]
        let client = PaperworkIntake.boundClient(url: URL(string: "https://scanner.invalid")!, key: "fixture-anon",
                                                token: "fixture", transport: URLSession(configuration: config))
        return queue { page, bytes in
            try await PaperworkIntake.confirm(page, data: bytes, client: client) { self.signedIn }
        }
    }
}

/// No network, auth credentials, camera or Photos library. Exercise the real SDK's reads and POST.
private final class ScannerHTTP: URLProtocol {
    struct Reply {
        let status: Int
        let body: String
        init(_ status: Int, _ body: String) { self.status = status; self.body = body }
    }
    private static let lock = NSLock()
    private static var responses: [Reply] = []
    private static var history: [URLRequest] = []
    static var requests: [URLRequest] { lock.withLock { history } }
    static var methods: [String] { requests.compactMap(\.httpMethod) }
    static func install(_ plan: [Reply]) {
        lock.withLock { responses = plan; history = [] }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let reply = Self.lock.withLock {
            Self.history.append(request)
            return Self.responses.isEmpty ? Reply(400, "{}") : Self.responses.removeFirst()
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
