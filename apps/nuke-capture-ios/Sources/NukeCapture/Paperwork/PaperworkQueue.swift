// PaperworkQueue.swift — the persisted Paperwork pipeline: scan → on-device OCR → classify (label
// card / batch / date hint) → upload to the documents path.
//
// Storage: Application Support/PaperworkQueue/<account>/<page-id>.jpg + <page-id>.json per account. A page leaves the
// queue only after paperwork-intake confirms it, with its evidence ID checkpointed locally.
//
// Where pages go: the paperwork-intake edge function (service role on the server) writes the JPEG to
// the private deal-documents bucket under documents/YYYY/MM/DD/, adds a pending document_ocr_queue
// row (what document-ocr-worker drains) and a paperwork_page_evidence row. NEVER vehicle_images,
// never a capture set.
//
// Heat: OCR and upload both stop when SyncEngine.deviceTooHotOrLow (serious/critical thermal, or Low
// Power Mode on battery), the same gate the photo drain uses, and resume when it lifts.

import Foundation
import UIKit
import Vision

enum PaperworkOCR {
    static func read(_ data: Data) async -> String? {
        await Task.detached(priority: .utility) {
            guard let cg = UIImage(data: data)?.cgImage else { return nil as String? }
            return recognize(cg)
        }.value
    }

    /// Accurate-mode text recognition for one page. Call off the main thread.
    static func recognize(_ cgImage: CGImage) -> String {
        autoreleasepool {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do { try handler.perform([request]) } catch { return "" }
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
    }
}

@MainActor
final class PaperworkQueue: ObservableObject {
    static let shared: PaperworkQueue = {
        let queue = PaperworkQueue(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PaperworkQueue", isDirectory: true),
            currentAccount: { SupabaseService.currentUserId.flatMap(UUID.init(uuidString:)) },
            shouldHold: { SyncEngine.deviceTooHotOrLow }, send: PaperworkIntake.send)
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange,
                     UIDevice.batteryStateDidChangeNotification, UIApplication.protectedDataDidBecomeAvailableNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak queue] _ in
                Task { @MainActor in queue?.kick() }
            }
        }
        Task {
            for await _ in SupabaseService.client.auth.authStateChanges {
                if queue.accountID != queue.currentAccount() { queue.kick() }
            }
        }
        return queue
    }()

    @Published private(set) var accountID: UUID?
    @Published private(set) var pages: [PaperworkPage] = []
    @Published private(set) var tracker = BatchTracker()
    @Published private(set) var uploadedCount = 0
    @Published private(set) var held = false
    @Published private(set) var lastError: String?
    private var worker: Task<Void, Never>?
    private var sequence = 0
    @Published private var needsReload = false
    private let directory: URL
    private let currentAccount: () -> UUID?
    private let shouldHold: () -> Bool
    private let send: (PaperworkPage, Data) async throws -> PaperworkReceipt
    private let recognize: (Data) async -> String?

    init(directory: URL, currentAccount: @escaping () -> UUID?, shouldHold: @escaping () -> Bool,
         send: @escaping (PaperworkPage, Data) async throws -> PaperworkReceipt,
         recognize: @escaping (Data) async -> String? = PaperworkOCR.read) {
        self.directory = directory
        self.currentAccount = currentAccount
        self.shouldHold = shouldHold
        self.send = send
        self.recognize = recognize
        refreshAccount()
    }

    var pendingCount: Int { pages.count }
    var capturedCount: Int { uploadedCount + pages.count }
    var canScan: Bool { !needsReload && accountID != nil && accountID == currentAccount() }

    // The old flat queue and global batch defaults have no reliable account. Never load,
    // migrate, display or submit them on the strength of the current sign-in.
    private func folder(_ owner: UUID) -> URL {
        directory.appendingPathComponent(owner.uuidString.lowercased(), isDirectory: true)
    }

    private func refreshAccount() {
        let owner = currentAccount()
        guard owner != accountID || needsReload else { return }
        worker?.cancel()
        worker = nil
        pages = []
        tracker = BatchTracker()
        uploadedCount = 0
        sequence = 0
        lastError = nil
        needsReload = false
        accountID = owner
        guard let owner else { return }
        var dir = folder(owner)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try dir.setResourceValues(values)
            let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            let decoder = JSONDecoder()
            for file in files where file.pathExtension == "json" {
                let page = try decoder.decode(PaperworkPage.self, from: Data(contentsOf: file))
                guard page.accountID == owner, UUID(uuidString: page.id) != nil,
                      file.lastPathComponent == "\(page.id).json" else { continue }
                sequence = max(sequence, page.sequence)
                if page.receiptID != nil { uploadedCount += 1 } else { pages.append(page) }
            }
            pages.sort { ($0.sequence, $0.pageIndex) < ($1.sequence, $1.pageIndex) }
            lastError = pages.compactMap(\.lastError).first
            let batch = dir.appendingPathComponent("tracker")
            if files.contains(batch) { tracker = try decoder.decode(BatchTracker.self, from: Data(contentsOf: batch)) }
        } catch {
            needsReload = true
            lastError = "Saved scans could not be opened. Unlock the phone and retry."
        }
    }

    private func active(_ owner: UUID) -> Bool {
        !Task.isCancelled && !needsReload && accountID == owner && currentAccount() == owner
    }

    // MARK: capture

    /// The account comes from opening the scanner, before VisionKit or JPEG encoding can suspend.
    func enqueue(document images: [UIImage], explicitLabel: Bool, account owner: UUID, scannedAt: Date = Date()) async {
        guard !images.isEmpty, accountID == owner, !needsReload else { return }
        let documentId = UUID().uuidString.lowercased()
        let dir = folder(owner)
        let first = sequence + 1
        sequence += images.count
        var newPages: [PaperworkPage] = []
        for (i, image) in images.enumerated() {
            let page = PaperworkPage(id: UUID().uuidString.lowercased(), documentId: documentId, pageIndex: i,
                                     pageCount: images.count, scannedAt: scannedAt, sequence: first + i,
                                     explicitLabel: explicitLabel, accountID: owner)
            let saved = await Task.detached(priority: .userInitiated) { () -> PaperworkPage? in
                autoreleasepool {
                    guard let jpeg = image.jpegData(compressionQuality: 0.8) else { return nil }
                    var staged = page
                    staged.jpegSHA256 = SupabaseService.sha256Hex(jpeg)
                    do {
                        try jpeg.write(to: dir.appendingPathComponent("\(page.id).jpg"), options: [.atomic, .completeFileProtection])
                        try Self.persist(staged, in: dir)
                        return staged
                    } catch { return nil }
                }
            }.value
            if let saved { newPages.append(saved) }
        }
        guard accountID == owner, currentAccount() == owner else { return }
        if newPages.count != images.count { lastError = "Some pages could not be saved. Check storage before scanning again." }
        pages.append(contentsOf: newPages.filter { staged in !pages.contains { $0.id == staged.id } })
        pages.sort { $0.sequence < $1.sequence }
        kick()
    }

    func closeBatch() {
        guard let owner = accountID, active(owner) else { return }
        var closed = tracker
        closed.close()
        saveTracker(closed, owner: owner)
    }

    // MARK: pipeline

    @discardableResult
    func kick() -> Task<Void, Never>? {
        refreshAccount()
        held = shouldHold()
        guard let owner = accountID, !needsReload, !held, worker == nil, !pages.isEmpty else { return worker }
        worker = Task {
            await run(owner)
            if !Task.isCancelled { worker = nil }
        }
        return worker
    }

    private func run(_ owner: UUID) async {
        while active(owner), !shouldHold() {
            // A label governs later documents. Never guess its classification on a failed read.
            if let first = pages.first(where: { !$0.ocrDone }),
               !pages.contains(where: { $0.documentId == first.documentId && $0.attempts >= 8 }) {
                guard await ocrAndClassify(first.documentId, owner: owner) else { break }
                continue
            }
            guard let next = pages.first(where: { $0.ocrDone && $0.attempts < 8 }),
                  await upload(next, owner: owner) else { break }
        }
        if active(owner) { held = shouldHold() }
    }

    private func jpeg(_ page: PaperworkPage, owner: UUID) async -> Data? {
        let url = folder(owner).appendingPathComponent("\(page.id).jpg")
        let data = await Task.detached(priority: .utility) { () -> Data? in
            guard page.accountID == owner, let data = try? Data(contentsOf: url), !data.isEmpty,
                  page.jpegSHA256 == SupabaseService.sha256Hex(data) else { return nil }
            return data
        }.value
        guard active(owner) else { return nil }
        return data
    }

    private func ocrAndClassify(_ documentId: String, owner: UUID) async -> Bool {
        var doc = pages.filter { $0.documentId == documentId }.sorted { $0.pageIndex < $1.pageIndex }
        for i in doc.indices where !doc[i].ocrDone {
            guard let data = await jpeg(doc[i], owner: owner), let text = await recognize(data) else {
                return fail(doc[i], owner: owner, read: true)
            }
            guard active(owner) else { return false }
            doc[i].ocrText = text
            doc[i].ocrDone = true
            doc[i].attempts = 0
            doc[i].lastError = nil
        }
        var next = tracker
        doc = PaperworkRules.classify(document: doc, tracker: &next)
        for p in doc where !save(p, owner: owner) { return false }
        return saveTracker(next, owner: owner)
    }

    private func upload(_ page: PaperworkPage, owner: UUID) async -> Bool {
        guard let data = await jpeg(page, owner: owner) else { return fail(page, owner: owner, read: true) }
        do {
            let receipt = try await send(page, data)
            guard active(owner), pages.contains(page) else { return false }
            guard receipt.matches(page) else { return fail(page, owner: owner) }
            // Checkpoint first. Losing the response or the checkpoint retries the same page ID.
            var confirmed = page
            confirmed.receiptID = receipt.id
            confirmed.lastError = nil
            guard save(confirmed, owner: owner) else { return false }
            pages.removeAll { $0.id == page.id }
            uploadedCount += 1
            lastError = pages.compactMap(\.lastError).first
            return true
        } catch {
            return fail(page, owner: owner)
        }
    }

    private func fail(_ page: PaperworkPage, owner: UUID, read: Bool = false) -> Bool {
        guard active(owner) else { return false }
        var pending = page
        pending.attempts += 1
        // Never persist server text, tokens, OCR contents or filenames in an error.
        pending.lastError = read ? "A saved page could not be read. It remains queued for retry."
                                 : "Page delivery was not confirmed. It remains queued for retry."
        lastError = pending.lastError
        save(pending, owner: owner)
        return false
    }

    func retryFailed() {
        refreshAccount()
        guard let owner = accountID, active(owner), worker == nil else { return }
        for var p in pages where p.attempts > 0 {
            p.attempts = 0
            save(p, owner: owner)
        }
        kick()
    }

    // MARK: persistence

    nonisolated private static func persist(_ page: PaperworkPage, in dir: URL) throws {
        try JSONEncoder().encode(page).write(to: dir.appendingPathComponent("\(page.id).json"),
                                             options: [.atomic, .completeFileProtection])
    }

    @discardableResult
    private func save(_ page: PaperworkPage, owner: UUID) -> Bool {
        guard active(owner), page.accountID == owner, let i = pages.firstIndex(where: { $0.id == page.id }) else { return false }
        do {
            try Self.persist(page, in: folder(owner))
            pages[i] = page
            return true
        } catch {
            lastError = "Could not save page progress. Check storage and retry."
            return false
        }
    }

    @discardableResult
    private func saveTracker(_ value: BatchTracker, owner: UUID) -> Bool {
        do {
            try JSONEncoder().encode(value).write(to: folder(owner).appendingPathComponent("tracker"),
                                                   options: [.atomic, .completeFileProtection])
            tracker = value
            return true
        } catch {
            lastError = "Could not save the current batch. Check storage and retry."
            return false
        }
    }
}
