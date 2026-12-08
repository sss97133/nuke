import SwiftUI

struct ResearchPhotoOpen: Decodable, Identifiable {
    let image_id: UUID
    let opens: Int
    let last_at: String
    var id: UUID { image_id }
}

/// Resolve the exact gallery row and the current account's dated research receipt whenever the photo is opened.
struct ResearchPhotoView: View {
    let accountID: String
    let vehicleID: UUID
    let imageID: UUID
    let isStillInResearch: () async throws -> Bool

    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var phase
    @State private var state: LoadState = .loading
    @State private var retry = 0

    private enum LoadState { case loading, missing, failed, found(VehicleGalleryImage) }
    private var ownAccount: Bool {
        session.isSignedIn && session.viewerId == accountID.lowercased() && session.viewerId == SupabaseService.currentUserId
    }
    private var refreshKey: String { "\(phase)|\(ownAccount)|\(retry)" }

    var body: some View {
        Group {
            if !ownAccount {
                ContentUnavailableView("Sign in to see your research photo", systemImage: "person.crop.circle")
            } else if phase != .active {
                ProgressView("Refreshing photograph…")
            } else {
                switch state {
                case .loading: ProgressView("Opening photograph…")
                case .missing:
                    ContentUnavailableView("Photograph unavailable", systemImage: "photo.badge.exclamationmark",
                        description: Text("This photograph is no longer available in your research on this vehicle."))
                case .failed:
                    ContentUnavailableView {
                        Label("Couldn’t load the photograph", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text("Try again to open the current gallery image.")
                    } actions: { Button("Retry") { retry += 1 } }
                case .found(let image):
                    FullScreenGalleryView(photos: [image])
                        .toolbar(.hidden, for: .navigationBar)
                        .accessibilityIdentifier("research.openedPhoto.\(image.id.uuidString.lowercased())")
                }
            }
        }
        .navigationTitle("Research photo")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: phase) { _, next in if next != .active { state = .loading } }
        .task(id: refreshKey) { await load() }
    }

    @MainActor private func load() async {
        state = .loading
        guard ownAccount, phase == .active else { return }
        do {
            let photo = try await VehicleImageLoader.currentSourceImage(id: imageID, vehicleId: vehicleID.uuidString.lowercased())
            guard !Task.isCancelled, ownAccount else { return }
            guard let photo, photo.id == imageID,
                  let url = NukeImage.thumb(photo.image_url, width: 2048), let scheme = url.scheme?.lowercased(),
                  ["http", "https"].contains(scheme), url.host != nil, url.user == nil, url.password == nil else {
                state = .missing; return
            }
            let current = try await isStillInResearch()
            guard !Task.isCancelled, ownAccount else { return }
            guard current else { state = .missing; return }
            let bytes = await RemoteImageCache.shared.image(url)
            guard !Task.isCancelled, ownAccount else { return }
            state = bytes == nil ? .failed : .found(photo)
        } catch {
            guard !Task.isCancelled, ownAccount else { return }
            state = .failed
        }
    }
}
