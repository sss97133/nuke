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
    @StateObject private var store = CaptureIngestStore()
    @State private var viewer: CapturePhotoViewerContext?
    @State private var filter = CaptureReceiptFilter.all
    @State private var requested = false

    var body: some View {
        let visible = store.rows.filter(filter.includes)
        Group {
            if !requested || store.loadingRecent {
                ProgressView("Reading photo deliveries")
            } else if store.recentUnavailable {
                ContentUnavailableView {
                    Label("Photo deliveries unavailable", systemImage: "wifi.exclamationmark")
                } actions: {
                    Button("Try again") { Task { await store.loadRecent() } }
                }
            } else if store.rows.isEmpty {
                ContentUnavailableView("No deliveries in seven days", systemImage: "photo.stack",
                    description: Text("This list starts when Nuke receives a record from the phone."))
            } else {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(store.summary.text).font(.subheadline.weight(.medium))
                            if store.summary.linkedItems > 0 {
                                Text("Linked photo versions · \(store.summary.linkedItems)")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Picker("Show", selection: $filter) {
                            ForEach(CaptureReceiptFilter.allCases, id: \.self) { option in
                                Text("\(option.rawValue) (\(store.rows.count(where: option.includes)))").tag(option)
                            }
                        }
                    } header: {
                        Text("Last 7 days · \(store.rows.count) shown")
                    } footer: {
                        Text("Up to 200 recent deliveries, timed by arrival. Retries can link to one photo version. Metadata only means the image stayed on the phone.")
                    }
                    Section {
                        if visible.isEmpty {
                            Text("No deliveries in this filter").foregroundStyle(.secondary)
                        }
                        ForEach(visible) { row in
                            VStack(alignment: .leading, spacing: 0) {
                                CaptureIngestRowView(row: row, names: store.vehicleNames,
                                    photo: store.photo(for: row), onInspect: {
                                        guard let lineup = CapturePhotoLineup.lineup(rows: visible, photos: store.photos,
                                                                                     selectedId: row.id) else { return }
                                        viewer = CapturePhotoViewerContext(photos: lineup.photos, startIndex: lineup.startIndex)
                                    })
                                if let date = row.createdAt {
                                    Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 8)
                                }
                            }.listRowInsets(EdgeInsets())
                        }
                    }
                }
                .refreshable { await store.loadRecent() }
            }
        }
        .navigationTitle("Photo deliveries")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard !requested else { return }
            await store.loadRecent()
            requested = true
        }
        .fullScreenCover(item: $viewer) { context in
            FullScreenGalleryView(photos: context.photos, startIndex: context.startIndex)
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
                Text(row.stageLabel(names: names))
                    .font(.headline)
                Text(row.liveLine(names: names))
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
        if row.stage == .failed { return .orange }
        return row.isOnVehicle ? .green : .secondary
    }
}
