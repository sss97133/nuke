// LibraryDetailImage.swift — the current rendition in Photos, or the original
// for the local-only album inspector. No account or HTTP reader in this path.
import Photos
import UIKit
import Combine

@MainActor
final class LibraryDetailImage: ObservableObject {
    enum Pass: Equatable {
        case local, refine

        func options(localOnly: Bool) -> PHImageRequestOptions {
            let options = PHImageRequestOptions()
            options.version = localOnly ? .original : .current
            options.deliveryMode = self == .local ? .opportunistic : .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = self == .refine && !localOnly
            return options
        }
    }

    struct Frame {
        let image: UIImage?
        let preview: Bool
        let cloud: Bool
    }

    typealias Receive = @MainActor (Frame) -> Void
    typealias Request = (Pass, @escaping Receive) -> PHImageRequestID

    @Published private(set) var image: UIImage?
    @Published private(set) var unavailable = false
    @Published private(set) var refining = false

    private var generation = 0
    private var cancelRequest: (() -> Void)?
    private var refinement: Task<Void, Never>?
    private var finished = false
    private var key: String?

    func open(_ asset: PHAsset, localOnly: Bool, selected: Bool) {
        let manager = PHImageManager.default()
        let screen = UIScreen.main
        let side = max(screen.bounds.width, screen.bounds.height) * screen.scale
        let target = CGSize(width: side, height: side)
        start(id: asset.localIdentifier, localOnly: localOnly, selected: selected, request: { pass, receive in
            manager.requestImage(for: asset, targetSize: target, contentMode: .aspectFit,
                                 options: pass.options(localOnly: localOnly)) { image, info in
                guard (info?[PHImageCancelledKey] as? Bool) != true else { return }
                let preview = (info?[PHImageResultIsDegradedKey] as? Bool) == true
                let cloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
                Task { @MainActor in
                    receive(Frame(image: image, preview: preview, cloud: cloud))
                }
            }
        }, cancel: { manager.cancelImageRequest($0) })
    }

    // Only the settled page can ask Photos for an iCloud rendition. Never make
    // the first frame wait for it. Keep the existing image view and zoom.
    func start(id: String, localOnly: Bool, selected: Bool, delay: Duration = .milliseconds(280),
               request: @escaping Request, cancel: @escaping (PHImageRequestID) -> Void) {
        let identity = (localOnly ? "original:" : "current:") + id
        if key == identity, finished { return }
        stop(clear: key != identity)
        key = identity
        unavailable = false
        let ticket = generation
        let requestID = request(.local) { [weak self] frame in
            guard let self, self.generation == ticket else { return }
            if let pixels = frame.image {
                self.image = pixels
                if !frame.preview {
                    self.complete()
                    return
                }
            }
            // An opportunistic preview may be the only callback when the
            // high-quality rendition is absent. Don't schedule a second fetch
            // for a neighbor or for an album constrained to local originals.
            guard selected, !localOnly, frame.cloud || frame.preview || self.image != nil else {
                if frame.image == nil {
                    self.unavailable = true
                    self.complete()
                }
                return
            }
            guard self.refinement == nil else { return }
            self.refinement = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self, self.generation == ticket else { return }
                self.refinement = nil
                self.stop(clear: false)
                self.refining = true
                let next = self.generation
                let refined = request(.refine) { [weak self] result in
                    guard let self, self.generation == next else { return }
                    if let pixels = result.image { self.image = pixels }
                    self.unavailable = result.image == nil
                    self.complete()
                }
                if self.generation == next { self.cancelRequest = { cancel(refined) } }
            }
        }
        // PhotoKit is allowed to deliver a result before requestImage returns.
        if generation == ticket { cancelRequest = { cancel(requestID) } }
    }

    private func complete() {
        generation += 1
        cancelRequest = nil
        refinement?.cancel()
        refinement = nil
        refining = false
        finished = image != nil && !unavailable
    }

    func stop(clear: Bool = true) {
        generation += 1
        refinement?.cancel()
        refinement = nil
        cancelRequest?()
        cancelRequest = nil
        refining = false
        finished = false
        if clear {
            image = nil
            key = nil
            unavailable = false
        }
    }
}
