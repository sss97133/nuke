// GarageActivityViews.swift — "Today in your garage": what happened to your vehicles, newest first.
//
// Jobs open the order. Photo entries open their own frames. Only events with a real clock are shown
// (GarageActivity.swift); a missing photo is a calm plate, a missing value is hidden, and a
// source that could not be read is named under the feed instead of passing for a quiet day.

import SwiftUI

struct GarageActivityPage: View {
    let vehicles: [GarageVehicle]
    @StateObject private var activity = GarageActivityStore()
    @State private var selected: GarageActivityEvent?
    @EnvironmentObject private var session: SessionStore
    @State private var pictures: PhotoSelection?

    private struct PhotoSelection: Identifiable {
        let event: GarageActivityEvent
        let account: String
        var id: String { event.id }
    }
    @State private var openReads = OpenReads()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            GarageActivitySections(store: activity, retry: refresh, open: { selected = $0 }, openPhotos: { event in
                guard let account = session.viewerId, account == SupabaseService.currentUserId else { return }
                pictures = PhotoSelection(event: event, account: account)
            })
        }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: vehicles.map(\.vehicle_id)) {
            openReads.started()
            await activity.refresh(vehicles: vehicles)
        }
        .refreshable { await activity.refresh(vehicles: vehicles) }
        .onChange(of: scenePhase) { _, phase in
            if openReads.shouldRead(on: phase) { refresh() }
        }
        .onChange(of: session.viewerId) { _, _ in pictures = nil }
        .fullScreenCover(item: $pictures) { entry in
            ActivityPhotos(event: entry.event, account: entry.account)
        }
        .navigationDestination(item: $selected) { event in
            if let order = event.workOrderId {
                JobView(workOrderId: order, titleHint: nil, vehicleHint: event.vehicleTitle)
            } else {
                VehicleDetailView(vehicleId: event.vehicleId, embedInNavigationStack: false)
                    .accessibilityIdentifier("garage.activity.profile.\(event.vehicleId)")
            }
        }
    }

    private func refresh() { Task { await activity.refresh(vehicles: vehicles) } }
}

struct GarageActivitySections: View {
    @ObservedObject var store: GarageActivityStore
    /// Re-reads the sources (the screen supplies its vehicles).
    let retry: () -> Void
    let open: (GarageActivityEvent) -> Void
    let openPhotos: (GarageActivityEvent) -> Void

    var body: some View {
        switch store.state {
        case .idle:
            EmptyView()
        case .loading:
            Section {
                NukeHeroCardSkeleton()
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    .padding(.vertical, NukeSpace.sm)
            } header: { Text("Today in your garage") }
        case .failed:
            Section {
                NukeEmptyState(icon: "exclamationmark.triangle", title: "Couldn't load garage activity",
                               message: "Check your connection and try again.",
                               actionTitle: "Retry", action: retry)
                    .frame(minHeight: 220)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("garage.activity.error")
            } header: { Text("Today in your garage") }
        case .loaded(let result):
            loaded(result)
        }
    }

    @ViewBuilder private func loaded(_ result: GarageActivityResult) -> some View {
        let groups = GarageActivityFeed.group(result.events, now: result.readAt)
        Section {
            if groups.isQuietToday {
                if let latest = groups.latestWhenQuiet {
                    row(latest, now: result.readAt, tag: "Latest")
                } else if result.unavailable.isEmpty {
                    Text("No recorded activity in the last 30 days")
                        .accessibilityIdentifier("garage.activity.quiet")
                }
            } else {
                ForEach(groups.today) { row($0, now: result.readAt) }
            }
        } header: {
            if groups.latestWhenQuiet != nil {
                Text(result.unavailable.isEmpty ? "Nothing new today · Latest activity" : "Latest activity")
            } else {
                Text("Today in your garage")
            }
        } footer: {
            if groups.yesterday.isEmpty && groups.thisWeek.isEmpty { footer(result) }
        }
        if !groups.yesterday.isEmpty {
            Section {
                ForEach(groups.yesterday) { row($0, now: result.readAt) }
            } header: { Text("Yesterday") } footer: {
                if groups.thisWeek.isEmpty { footer(result) }
            }
        }
        if !groups.thisWeek.isEmpty {
            Section {
                ForEach(groups.thisWeek) { row($0, now: result.readAt) }
            } header: { Text("This week") } footer: { footer(result) }
        }
    }

    @ViewBuilder private func footer(_ result: GarageActivityResult) -> some View {
        VStack(alignment: .leading, spacing: NukeSpace.xs) {
            Text("Updated \(result.readAt.formatted(date: .omitted, time: .shortened)). Photos are placed by when they were taken.")
            if !result.unavailable.isEmpty {
                HStack {
                    Text("Couldn't read \(GarageActivityFeed.listed(result.unavailable)) just now, so some activity may be missing.")
                    Button("Retry", action: retry).font(.footnote.weight(.semibold))
                }
            }
            if store.refreshFailed {
                Text("Couldn't refresh. Showing what loaded earlier.")
            }
        }
    }

    private func row(_ e: GarageActivityEvent, now: Date, tag: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            Button { e.kind == .photos ? openPhotos(e) : open(e) } label: {
                GarageActivityRow(event: e, tag: tag, now: now)
            }
            .accessibilityIdentifier("garage.activity.\(e.id)")
            if e.kind == .photos {
                Button { open(e) } label: {
                    HStack {
                        Text(e.vehicleTitle ?? "Open vehicle").font(.nukeCardTitle)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: NukeSpace.xs)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("garage.activity.car.\(e.vehicleId)")
            }
        }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: NukeSpace.sm, leading: NukeSpace.lg, bottom: NukeSpace.sm, trailing: NukeSpace.lg))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// One big photo row: the event's photo (else the vehicle's cover), what happened, and when.
struct GarageActivityRow: View {
    let event: GarageActivityEvent
    var tag: String? = nil
    let now: Date

    var body: some View {
        let pictures = event.kind == .photos
        NukePhoto(url: NukeImage.thumb(event.imageURL, width: 900), maxPixel: 900, emptyIcon: event.kind.symbol)
            .environment(\.nukePhotoWholeSubject, pictures)
            .aspectRatio(pictures ? 3.0 / 2.0 : 16.0 / 10.0, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                if pictures {
                    NukePill(text: NukeDisplay.count(event.frames.count, "photo"),
                             icon: "photo.on.rectangle", onPhoto: true).padding(NukeSpace.md)
                } else {
                    NukePill(text: tag ?? event.kind.label, icon: event.kind.symbol, onPhoto: true).padding(NukeSpace.md)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if pictures {
                    Text(event.at.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption.weight(.medium)).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.65), in: Capsule())
                        .padding(NukeSpace.md)
                } else {
                    ZStack(alignment: .bottomLeading) {
                        LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.headline)
                                .font(.nukeHeadline).foregroundStyle(.white)
                                .lineLimit(2).multilineTextAlignment(.leading)
                            if let sub = subtitle {
                                Text(sub).font(.nukeDetail).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                            }
                            TimelineView(.periodic(from: .now, by: 60)) { context in
                                Text(GarageActivityFeed.relative(event.at, now: max(context.date, now)))
                                    .font(.caption).foregroundStyle(.white.opacity(0.85))
                            }
                        }
                        .padding(NukeSpace.lg)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: NukeRadius.hero, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(event.kind == .photos ? "Opens these photos" :
                (event.workOrderId == nil ? "Opens the vehicle profile" : "Opens this job"))
    }

    /// The vehicle's name, unless the headline already names it.
    private var subtitle: String? {
        NukeDisplay.joined([event.headlineNamesVehicle ? nil : event.vehicleTitle, event.detail])
    }

    private var accessibilityText: String {
        NukeDisplay.joined([event.headline, subtitle, GarageActivityFeed.relative(event.at, now: now)], separator: ", ") ?? event.headline
    }
}


private struct ActivityPhotos: View {
    let event: GarageActivityEvent
    let account: String
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var attempt = 0
    @State private var activeID: UUID?
    @State private var state: LoadState = .loading

    private enum LoadState { case loading, failed, ready([VehicleGalleryImage]) }
    private var current: Bool {
        session.isSignedIn && account == session.viewerId && account == SupabaseService.currentUserId
    }

    var body: some View {
        Group {
            if !current || phase != .active {
                Color.black.ignoresSafeArea()
            } else if case .ready(let images) = state, !images.isEmpty {
                FullScreenGalleryView(photos: images, startIndex: images.firstIndex { $0.id == activeID } ?? 0,
                                      expectedCount: event.frames.count, onIndexChange: { index in
                    if images.indices.contains(index) { activeID = images[index].id }
                })
            } else {
                NavigationStack {
                    Group {
                        switch state {
                        case .loading: ProgressView("Opening photos…")
                        case .ready:
                            ContentUnavailableView("Photos unavailable", systemImage: "photo.badge.exclamationmark",
                                description: Text("These photos are no longer available for this entry."))
                        case .failed:
                            ContentUnavailableView {
                                Label("Couldn’t load photos", systemImage: "wifi.exclamationmark")
                            } actions: { Button("Retry") { attempt += 1 } }
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                    }
                }
            }
        }
        .task(id: "\(phase)|\(current)|\(attempt)") {
            state = .loading
            guard current, phase == .active else { return }
            do {
                let images = try await GarageActivityReader.openPhotos(event, account: account)
                guard !Task.isCancelled, current else { return }
                state = .ready(images)
            } catch {
                guard !Task.isCancelled, current else { return }
                state = .failed
            }
        }
    }
}
