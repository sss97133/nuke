import Photos
import SwiftUI

/// A position in the fetch can change underneath a day or album. An edit can
/// also replace the pixels of the same local identifier.
struct LibraryGridKey: Hashable {
    let identifier: String
    let modified: Date?

    init?(identifier: String, modified: Date?, expectedID: String?) {
        guard expectedID == nil || expectedID == identifier else { return nil }
        self.identifier = identifier
        self.modified = modified
    }
}

/// LibraryStore owns the single PhotoKit cache and its 24-behind / 60-ahead
/// window. Move it in chunks within that overlap, even on a direction change.
@MainActor
final class LibraryGridPreheater {
    private weak var fetch: AnyObject?
    private var anchor = 0

    func follow(from previous: Int?, to index: Int?, in fetch: AnyObject, update: (Int) -> Void) {
        guard let previous, let index, previous != index else { return }
        advance(to: index, in: fetch, update: update)
    }

    func advance(to index: Int, in fetch: AnyObject, update: (Int) -> Void) {
        guard self.fetch !== fetch || abs(index - anchor) >= 12 else { return }
        self.fetch = fetch
        anchor = index
        update(index)
    }
}

/// One visible lifetime of a keyed tile. PhotoKit can call back multiple times,
/// including after cancellation or before requestThumbnail returns.
@MainActor
final class LibraryThumbLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var unavailable = false
    private var requestID: PHImageRequestID?
    private var generation = 0

    func load(_ request: (@escaping (UIImage?) -> Void) -> PHImageRequestID) {
        guard requestID == nil else { return }
        let current = generation
        requestID = request { [weak self] image in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == current else { return }
                if let image {
                    self.image = image
                    if self.unavailable { self.unavailable = false }
                } else if self.image == nil {
                    self.unavailable = true
                }
            }
        }
    }

    func cancel(using cancelRequest: (PHImageRequestID) -> Void) {
        guard let id = requestID else { return }
        generation &+= 1
        requestID = nil
        image = nil
        unavailable = false
        cancelRequest(id)
    }
}
