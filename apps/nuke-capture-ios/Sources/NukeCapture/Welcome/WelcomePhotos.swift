// WelcomePhotos.swift — the real car behind the welcome page.
//
// Nothing is bundled and nothing is invented: the same two public reads Explore uses (open auction lots and the
// last 72 hours of classified listings) are fetched at runtime. The page opens the car it shows, so only a listing
// with a car's page counts. With no photo the page stays plain gray.

import Foundation

enum WelcomePhotos {
    /// Up to `count` items with distinct photos, spread across makes when the feed allows.
    static func pick(from items: [ExploreFeedItem], count: Int) -> [ExploreFeedItem] {
        guard count > 0 else { return [] }
        var seenImages = Set<String>()
        let withPhotos = items.filter { item in
            guard let image = item.image, !image.isEmpty else { return false }
            return seenImages.insert(image).inserted
        }
        var picked: [ExploreFeedItem] = []
        var makes = Set<String>()
        // First pass: one per make, so four pages do not show four of the same car.
        for item in withPhotos where picked.count < count {
            let make = (item.make ?? item.id).lowercased()
            if makes.insert(make).inserted { picked.append(item) }
        }
        // Second pass: top up from whatever is left.
        for item in withPhotos where picked.count < count && !picked.contains(where: { $0.id == item.id }) {
            picked.append(item)
        }
        return picked
    }

    /// A full-screen size of the photo. A Bring a Trailer URL that already carries a resize query (the board's
    /// thumbnails do) would otherwise be used as-is and stretched across the phone, which read as blurry.
    static func fullScreen(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        if var parts = URLComponents(string: raw), let host = parts.host?.lowercased(),
           host == "bringatrailer.com" || host.hasSuffix(".bringatrailer.com") {
            parts.queryItems = [URLQueryItem(name: "w", value: "1600")]
            return parts.url
        }
        return NukeImage.thumb(raw, width: 1600)
    }

    /// The order the page picks in: an auction before an ad, and among auctions a lot with similar sales first. A road car
    /// has those; a tank or a motorcycle doesn't. Otherwise the order given is kept.
    static func openable(live: [ExploreFeedItem], classified: [ExploreFeedItem]) -> [ExploreFeedItem] {
        (live.filter { $0.band != nil } + live.filter { $0.band == nil } + classified)
            .filter { $0.vehicleId != nil && $0.canShowInBrowse }
    }

    /// The runtime read: same sources as ExploreFeedView, soonest-ending lots first. Throws when a read failed and left
    /// nothing to show.
    static func fetch(count: Int) async throws -> [ExploreFeedItem] {
        async let lots = liveItems()
        async let asks = classifiedItems()
        var live: [ExploreFeedItem] = []
        var classified: [ExploreFeedItem] = []
        var failure: Error?
        do { live = try await lots } catch { failure = error }
        do { classified = try await asks } catch { failure = failure ?? error }
        let picked = pick(from: openable(live: live, classified: classified), count: count)
        if picked.isEmpty, let failure { throw failure }
        return picked
    }

    private static func liveItems() async throws -> [ExploreFeedItem] {
        try await LiveBoard.fetch().open(at: Date())
            .sorted { ($0.endsAtDate ?? .distantFuture) < ($1.endsAtDate ?? .distantFuture) }
            .map(ExploreFeedItem.from)
    }

    private static func classifiedItems() async throws -> [ExploreFeedItem] {
        try await AskBoard.fetch(hours: 72, sort: .newest, limit: 20).rows.map(ExploreFeedItem.from)
    }
}

@MainActor
final class WelcomePhotoModel: ObservableObject {
    /// One slot per page; nil until its car has loaded.
    @Published private(set) var items: [ExploreFeedItem?]
    /// The last try failed because the phone has no connection.
    @Published private(set) var offline = false
    private var loaded = false

    init(pages: Int) {
        items = Array(repeating: nil, count: pages)
    }

    /// Tries until one read works, so a page opened with no connection fills in when it comes back. It ends with the
    /// page's own task. A failing server is asked far less often than a phone that is offline.
    func load(wait: Duration = .seconds(3), fetch: (Int) async throws -> [ExploreFeedItem] = WelcomePhotos.fetch(count:)) async {
        while !loaded, !Task.isCancelled {
            do {
                let picked = try await fetch(items.count)
                loaded = true
                offline = false
                for (index, item) in picked.enumerated() where index < items.count { items[index] = item }
            } catch {
                offline = ReadFailure.isOffline(error)
                try? await Task.sleep(for: offline ? wait : wait * 10)
            }
        }
    }
}
