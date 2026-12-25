import Foundation

/// The server's answer to one album capture.
struct NativeAlbumReceipt: Decodable, Sendable {
    let status: String
    var image_set_id: String?
    var capture_id: String?
    var current_capture_id: String?
    var current_set_id: String?
    var is_current: Bool?
    var source_count: Int?
    var linked_count: Int?
    var unlinked_count: Int?
}

/// Sends recorded album captures one by one. Separate from the network so its limits can be tested.
@MainActor enum NativeAlbumCatchUp {
    struct Outcome {
        var captured = 0
        var pendingGroups = Set<String>()
        var needsReview = false
        /// What ended the run early. Nothing was recorded for that capture, so the next run sends it again.
        var error: Error?
    }

    /// At most `budget` requests. An adopted conflict used its request like any other, so a conflict that
    /// repeats ends with the budget.
    static func run(store: LocalStore, userId: String, budget: Int, isCurrent: () -> Bool,
                    send: (NativeAlbumCaptureRequest) async throws -> NativeAlbumReceipt) async -> Outcome {
        var outcome = Outcome()
        do {
            for _ in 0..<max(0, budget) {
                guard !Task.isCancelled, isCurrent() else { break }
                guard let request = try await Task.detached(operation: {
                    try store.nextNativeAlbumCapture(userId: userId)
                }).value else { break }
                let receipt = try await send(request)
                guard isCurrent() else { break }
                if receipt.status == "predecessor_conflict", let current = receipt.current_capture_id,
                   let setId = receipt.current_set_id,
                   try await Task.detached(operation: {
                       try store.adoptNativeAlbumCapture(after: request, currentCaptureId: current, setId: setId)
                   }).value { continue }
                guard receipt.status == "retained", receipt.is_current == true,
                      let setId = receipt.image_set_id, let captureId = receipt.capture_id else {
                    outcome.needsReview = true
                    break
                }
                try await Task.detached {
                    try store.acknowledgeNativeAlbumCapture(request, setId: setId, captureId: captureId)
                }.value
                outcome.captured += 1
                if (receipt.unlinked_count ?? 0) > 0 { outcome.pendingGroups.insert(request.albumId) }
            }
        } catch { outcome.error = error }
        return outcome
    }
}
