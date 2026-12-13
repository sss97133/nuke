// CaptureIngestBar.swift — the per-photo ingest list, and the slim fallback bar.
//
// The Live Activity (WorkLiveActivity.swift) is where progress shows now; tapping it opens
// CaptureIngestListSheet. The bar below is drawn only when Live Activities are switched off and
// work is live (MainTabView.showsFallbackBar).
//
// One line of plain words ("12 uploaded · 9 classified · 9 on 1973 Firebird · 1 failed"). Tap it and
// it opens a list: one entry per photo with where it is, plus a live line of what the app is doing
// with it right now. Each entry shows the photo itself (the store resolves it from vehicle_images
// by the row's own key) and tapping it opens the photo in the full-screen gallery viewer.
// Hidden when there is nothing to show (and when the backend isn't there).

import SwiftUI

/// What the full-screen viewer opens with: the list's photos in display order,
/// starting at the tapped one.
struct CapturePhotoViewerContext: Identifiable {
    let id = UUID()
    let photos: [VehicleGalleryImage]
    let startIndex: Int
}

struct CaptureIngestBar: View {
    @ObservedObject var store: CaptureIngestStore
    @State private var expanded = false
    @State private var viewer: CapturePhotoViewerContext?

    var body: some View {
        if !store.isHidden {
            VStack(spacing: 0) {
                header
                if expanded { list }
            }
            .background(.regularMaterial)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityIdentifier("captureIngestBar")
            .animation(.easeInOut(duration: 0.2), value: expanded)
            .fullScreenCover(item: $viewer) { context in
                FullScreenGalleryView(photos: context.photos, startIndex: context.startIndex)
            }
        }
    }

    private var header: some View {
        Button { expanded.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: store.summary.failed > 0 ? "exclamationmark.circle.fill" : "arrow.up.circle.fill")
                    .foregroundStyle(store.summary.failed > 0 ? Color.orange : Color.accentColor)
                Text(store.summary.text)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(store.summary.text)
        .accessibilityHint(expanded ? "Hides the photo list" : "Shows each photo and what is happening with it")
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(store.rows) { row in
                    CaptureIngestRowView(row: row, names: store.vehicleNames,
                                         photo: store.photo(for: row),
                                         onInspect: { inspect(row) })
                    Divider().padding(.leading, 16)
                }
                Button("Clear this list") {
                    expanded = false
                    store.clear()
                }
                .font(.body)
                .padding(16)
            }
        }
        .frame(maxHeight: 340)
    }

    /// Open the tapped photo in the full-screen viewer, lined up with the list's other photos.
    private func inspect(_ row: CaptureUploadRow) {
        guard let lineup = CapturePhotoLineup.lineup(rows: store.rows, photos: store.photos,
                                                      selectedId: row.id) else { return }
        viewer = CapturePhotoViewerContext(photos: lineup.photos, startIndex: lineup.startIndex)
    }
}

/// The same owner-only receipts after the Live Activity has ended. Count deliveries,
/// linked library items and vehicle filings separately. Nothing here requests an upload.
struct RecentCaptureHistory: View {
    @EnvironmentObject private var session: SessionStore

    var body: some View {
        if let account = session.viewerId, account == SupabaseService.currentUserId {
            AccountDeliveryHistory(account: account).id(account)
        } else {
            ContentUnavailableView("Sign in to see deliveries", systemImage: "lock")
        }
    }
}

private struct AccountDeliveryHistory: View {
    let account: String
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = CaptureIngestStore()
    @State private var viewer: CapturePhotoViewerContext?
    @State private var filter = CaptureReceiptFilter.all
    @State private var requested = false
    @State private var requests = ReadRequestGuard()
    private var reviews: CaptureDeliveryReviews { store.deliveries }

    private var current: Bool {
        session.viewerId == account && SupabaseService.currentUserId == account
    }

    var body: some View {
        let visible = store.rows.filter { reviews.includes($0, filter: filter) }
        let groups = reviews.photosByReview(rows: visible, available: store.photos)
        // A refresh belongs to this List. Replacing it with a loading view
        // cancels the read as soon as the previous receipts are cleared.
        List {
            if current && requested && !store.loadingRecent && !store.recentUnavailable && !store.rows.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(reviews.summary(store.summary)).font(.subheadline.weight(.medium))
                        if store.summary.linkedItems > 0 {
                            Text("Linked photo versions · \(store.summary.linkedItems)")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Show", selection: $filter) {
                        ForEach(CaptureReceiptFilter.allCases, id: \.self) { option in
                            let name = option == .unfiled ? "Held or unsorted" : option.rawValue
                            let count = store.rows.count { reviews.includes($0, filter: option) }
                            Text("\(name) (\(count))").tag(option)
                        }
                    }
                } header: {
                    Text("Last 7 days · \(store.rows.count) shown")
                } footer: {
                    Text("Up to 200 recent deliveries, timed by arrival. Retries can link to one photo version. Metadata only means the image stayed on the phone.")
                }
                if reviews.incomplete || store.recentPhotosUnavailable {
                    Button("Some delivery details are unavailable. Try again") { Task { await reload() } }
                        .accessibilityIdentifier("capture.retryDeliveryStatuses")
                }
                if (filter == .all || filter == .unfiled), reviews.count > 0 {
                    reviewSummary
                }
                Section {
                    if visible.isEmpty {
                        Text("No deliveries in this filter").foregroundStyle(.secondary)
                    }
                    ForEach(visible) { row in
                        delivery(row, visible: visible, groups: groups)
                            .listRowInsets(EdgeInsets())
                    }
                }
            }
        }
        .refreshable { await reload() }
        .overlay {
            if !requested || store.loadingRecent {
                ProgressView("Reading photo deliveries")
            } else if store.recentUnavailable {
                ContentUnavailableView {
                    Label("Photo deliveries unavailable", systemImage: "wifi.exclamationmark")
                } actions: {
                    Button("Try again") { Task { await reload() } }
                }
            } else if store.rows.isEmpty {
                ContentUnavailableView("No deliveries in seven days", systemImage: "photo.stack",
                    description: Text("This list starts when Nuke receives a record from the phone."))
            }
        }
        .navigationTitle("Photo deliveries")
        .navigationBarTitleDisplayMode(.inline)
        .task { if !requested { await reload() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await reload() } }
        }
        .fullScreenCover(item: $viewer) { context in
            if current {
                FullScreenGalleryView(photos: context.photos, startIndex: context.startIndex)
            }
        }
    }

    @MainActor private func reload() async {
        guard current, !store.loadingRecent else { return }
        let request = requests.begin()
        viewer = nil
        await store.loadRecent(account: account) { current && requests.isCurrent(request) }
        guard current, requests.isCurrent(request), !Task.isCancelled else { return }
        requested = true
    }

    private var reviewSummary: some View {
        Section {
            ForEach(CaptureDeliveryReviews.Reason.allCases, id: \.self) { reason in
                let count = reviews.count(reason)
                if count > 0 { LabeledContent(reason.label, value: count.formatted()) }
            }
        } header: {
            Text("Unfiled deliveries in review")
        }
    }

    private func delivery(_ row: CaptureUploadRow, visible: [CaptureUploadRow],
                          groups: [UUID: [VehicleGalleryImage]]) -> some View {
        let hold = reviews.hold(for: row)
        let members = hold.flatMap { groups[$0.review] } ?? []
        return VStack(alignment: .leading, spacing: 0) {
            CaptureIngestRowView(row: row, names: store.vehicleNames,
                photo: store.photo(for: row), onInspect: {
                    guard current else { return }
                    if hold != nil {
                        guard let index = members.firstIndex(where: { $0.id == UUID(uuidString: row.id) }) else { return }
                        viewer = CapturePhotoViewerContext(photos: members, startIndex: index)
                    } else if let lineup = CapturePhotoLineup.lineup(rows: visible, photos: store.photos,
                                                                     selectedId: row.id) {
                        viewer = CapturePhotoViewerContext(photos: lineup.photos, startIndex: lineup.startIndex)
                    }
                }, delivery: reviews.display(row, names: store.vehicleNames))
            if let date = row.createdAt {
                Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 8)
            }
            if hold != nil {
                if members.isEmpty {
                    Text("No photos available here for this review")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 8)
                } else {
                    Button {
                        guard current else { return }
                        viewer = CapturePhotoViewerContext(photos: members, startIndex: 0)
                    } label: {
                        Label("View available photos in this set (\(members.count))", systemImage: "photo.stack")
                            .frame(minHeight: NukeSize.minTap)
                    }
                    .buttonStyle(.borderless).padding(.horizontal, 16)
                }
            } else if let vehicle = reviews.vehicleID(for: row) {
                NavigationLink {
                    if current {
                        VehicleDetailView(vehicleId: vehicle.uuidString.lowercased(), embedInNavigationStack: false)
                    }
                } label: {
                    Label("View vehicle", systemImage: "car").frame(minHeight: NukeSize.minTap)
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

/// The full per-photo list as a sheet: what the Live Activity's tap opens.
struct CaptureIngestListSheet: View {
    @ObservedObject var store: CaptureIngestStore
    @Environment(\.dismiss) private var dismiss
    @State private var viewer: CapturePhotoViewerContext?

    var body: some View {
        NavigationStack {
            Group {
                if store.rows.isEmpty {
                    ContentUnavailableView("No photos in motion", systemImage: "photo.stack",
                                           description: Text("Photos you shoot show here while they upload and are read."))
                } else {
                    List {
                        Section {
                            ForEach(store.rows) { row in
                                CaptureIngestRowView(row: row, names: store.vehicleNames,
                                                     photo: store.photo(for: row),
                                                     onInspect: { inspect(row) })
                                    .listRowInsets(EdgeInsets())
                            }
                        } header: {
                            Text(store.summary.text)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if !store.rows.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Clear") { store.clear() }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .fullScreenCover(item: $viewer) { context in
            FullScreenGalleryView(photos: context.photos, startIndex: context.startIndex)
        }
    }

    /// Open the tapped photo in the full-screen viewer, lined up with the list's other photos.
    private func inspect(_ row: CaptureUploadRow) {
        guard let lineup = CapturePhotoLineup.lineup(rows: store.rows, photos: store.photos,
                                                      selectedId: row.id) else { return }
        viewer = CapturePhotoViewerContext(photos: lineup.photos, startIndex: lineup.startIndex)
    }
}

struct CaptureIngestRowView: View {
    let row: CaptureUploadRow
    let names: [String: String]
    /// The row's photo, once the store has resolved it from vehicle_images.
    var photo: VehicleGalleryImage? = nil
    /// Opens the photo full-screen; with no photo on file yet the row stays inert.
    var onInspect: (() -> Void)? = nil
    var delivery: CaptureDeliveryReviews.Display? = nil

    var body: some View {
        if let onInspect, photo != nil {
            Button(action: onInspect) { content }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the photo full screen")
        } else {
            content
        }
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(delivery?.title ?? row.stageLabel(names: names))
                    .font(.headline)
                Text(delivery?.detail ?? row.liveLine(names: names))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The photo itself when it is on file — the status mark rides it as a badge —
    /// else the status mark alone, as before.
    @ViewBuilder
    private var leading: some View {
        if let photo, let url = NukeImage.thumb(photo.thumbnail_url ?? photo.image_url, width: 132) {
            CachedAsyncImage(url: url, maxPixel: 132) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: symbol).font(.title3).foregroundStyle(tint)
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: symbol)
                    .font(.caption2.weight(.bold))
                    .imageScale(.small)
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(tint, in: Circle())
                    .overlay { Circle().strokeBorder(.white, lineWidth: 1) }
                    .offset(x: 4, y: 4)
            }
        } else {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 28)
        }
    }

    private var symbol: String {
        if let delivery {
            switch delivery.state {
            case .onVehicle: return "car"
            case .held, .waiting, .unverified: return "clock"
            case .keptPrivate, .pulled: return "lock"
            case .failed, nil: return "exclamationmark.triangle"
            case .duplicate: return "square.on.square"
            default: return "doc"
            }
        }
        if row.stage == .failed { return "exclamationmark.triangle.fill" }
        if row.terminal == .metadata { return "iphone" }
        if row.terminal == .duplicate { return "square.on.square" }
        if row.isUnfiled { return "car.side" }
        if row.isOnVehicle { return "checkmark.circle.fill" }
        switch row.stage {
        case .uploaded: return "arrow.up.circle"
        case .classifying, .working: return "ellipsis.circle"
        case .classified, .attached: return "checkmark.circle"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        if let delivery { return delivery.state == .onVehicle ? .green : .secondary }
        if row.stage == .failed { return .orange }
        return row.isOnVehicle ? .green : .secondary
    }
}
