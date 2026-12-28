// LibraryView.swift — the original Photos grid, opened for one date or the entire library.
//
// Operating table (so each phase is safe to reopen):
//   • data source + image requests + caching → LibraryStore.swift
//   • glasses (classification / badges / personal) → LibraryGlasses.swift
//   • fullscreen pager + zoom → LibraryDetail.swift
//   • THIS file → the grid screen + its cell, nothing else.

import Photos
import PhotosUI
import SwiftUI

struct LibraryView: View {
    @State private var selecting = false
    var body: some View { NavigationStack { LibraryContents(standalone: true, selectMode: $selecting) } }
}

struct LibraryContents: View {
    var selectedOnly = false
    private var scopeTitle: String { selectedOnly ? "Selected photos" : "All photos" }
    private func photoCount(_ n: Int) -> String { n == 1 ? "1 photo" : "\(n.formatted()) photos" }
    var standalone = false
    @State private var requestedDay: Date?
    @ObservedObject private var store = LibraryStore.shared
    @State private var detailIndex: Int?
    // Nuke is a vehicle library: irrelevant (personal, no-vehicle) photos are softened
    // by DEFAULT, the owner reveals via this toggle or Select. Was `.show` — which opened
    // the whole camera roll wide (79k daycare/family shots) in a vehicle app.
    @AppStorage("personalMode.v2") private var personalMode = PersonalMode.blur
    @Namespace private var zoomNS
    @State private var preheater = LibraryGridPreheater()
    @Binding var selectMode: Bool
    @State private var selected: Set<String> = []
    @State private var showDays = false
    @State private var showAlbums = false

    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase
    @State private var leading: Int?
    @State private var focusedDay: LibraryDates.Group?
    @State private var pendingDay: Date?
    @State private var pendingIndex: Int?
    @State private var focusedSource: ObjectIdentifier?
    @State private var anchor: Int?
    @State private var columns = 3
    @State private var gestureStartColumns: Int?
    private let columnSteps = [2, 3, 4, 6]      // pinch density stops: big ↔ dense (gentle gaps)
    private let spacing: CGFloat = 2

    /// Pinch to change grid density — spread = fewer/bigger, pinch = more/denser.
    /// Simultaneous with scroll (2-finger pinch vs 1-finger scroll). Symmetric +
    /// gentle: one density step per ~45% pinch in either direction, so it's
    /// controllable instead of jumping multiple stops at once.
    private var densityPinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if gestureStartColumns == nil { gestureStartColumns = columns }
                let startIdx = columnSteps.firstIndex(of: gestureStartColumns ?? columns) ?? 1
                let m = max(value.magnification, 0.05)
                // Log-symmetric: spread (m>1) → fewer columns; pinch (m<1) → more.
                let step = Int((-log(m) / log(1.45)).rounded(.towardZero))
                let newIdx = min(max(startIdx + step, 0), columnSteps.count - 1)
                if columnSteps[newIdx] != columns {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                        columns = columnSteps[newIdx]
                    }
                }
            }
            .onEnded { _ in gestureStartColumns = nil }
    }

    private var day: LibraryDates.Group? {
        guard focusedSource == ObjectIdentifier(store.assets),
              let focusedDay, focusedDay.indices.upperBound <= store.count else { return nil }
        return focusedDay
    }

    private func focus(_ group: LibraryDates.Group?, index: Int? = nil) {
        requestedDay = group?.start
        let target = index ?? group?.indices.lowerBound ?? leading ?? day?.indices.lowerBound ?? 0
        if let index { anchor = index }
        else if group != nil { anchor = nil }
        focusedSource = ObjectIdentifier(store.assets)
        if group == nil, day != nil { anchor = target }
        focusedDay = group
        let scope = group?.indices ?? 0..<store.count
        leading = scope.contains(target) ? target : scope.first
    }

    private func resolve(_ date: Date) {
        let group = LibraryDates(store.assets, calendar: calendar).group(.day, at: date)
        focus(group)
        // If a move or permission change removed the day, stay there. Another
        // date or the full library must be a deliberate choice.
        requestedDay = date
    }

    private var grid: some View {
        let scope = day
        let indices = scope?.indices ?? 0..<store.count
        let single = indices.count == 1
        let density = min(columns, max(1, indices.count))
        return ScrollView {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: density),
                spacing: spacing
            ) {
                ForEach(indices, id: \.self) { idx in
                    LibraryCell(index: idx, selecting: selectMode, selected: selected, viewportOnly: true,
                                showTime: scope != nil, single: single, focused: anchor == idx) { id in
                        if selectMode {
                            if selected.contains(id) { selected.remove(id) }
                            else { selected.insert(id) }
                        } else {
                            detailIndex = idx
                        }
                    }
                    .overlay {
                        if anchor == idx && !selectMode && !single {
                            Rectangle().strokeBorder(.tint, lineWidth: 3).allowsHitTesting(false)
                        }
                    }
                    .matchedTransitionSource(id: idx, in: zoomNS)
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $leading, anchor: .top)
        // LazyVGrid prepares cells out of order, including rows below the fold.
        // Only a change in the leading photo should move the PhotoKit cache.
        .onChange(of: leading) { previous, current in
            preheater.follow(from: previous, to: current, in: store.assets, update: store.updateCache)
        }
        .simultaneousGesture(densityPinch)
    }

    private var empty: some View {
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let available = access == .authorized || access == .limited
        return ContentUnavailableView {
            Label(available ? "No photos available" : "Photos access is off", systemImage: "photo.on.rectangle.angled")
        } description: {
            Text(available ? (selectedOnly ? "Use Edit selection to choose pictures." : "Photos you add to this library will appear here.") : "Check Photos access for Nuke in Settings to see photos here.")
        }
        .accessibilityIdentifier("library.empty")
    }

    var body: some View {
        Group {
            VStack(spacing: 0) {
                AuthProblemBanner()
                if store.count == 0 { empty }
                else if let requestedDay, day == nil {
                    ContentUnavailableView {
                        Label("No photos on this day", systemImage: "calendar")
                    } description: {
                        Text(requestedDay.formatted(date: .complete, time: .omitted))
                    } actions: {
                        Button(scopeTitle) { focus(nil) }
                    }
                } else {
                    let date = day?.start ?? store.asset(at: leading ?? 0)?.creationDate
                    LibraryDateStrip(assets: store.assets, date: date, focused: day, leading: leading, selectedOnly: selectedOnly,
                                     jumpToIndex: { index in focus(self.day, index: index) },
                                     select: { group in focus(group) })
                    if personalMode != .show && !selectMode {
                        LibraryCoverHint(firstID: store.asset(at: leading ?? day?.indices.lowerBound ?? 0)?.localIdentifier)
                    }
                    // A change of scope can also change the number of columns. A new scroll view
                    // uses the retained global position without reusing the old row measurements.
                    grid.id(day?.start)
                }
            }
            .onAppear { store.readIfAllowed() }
            .onChange(of: ObjectIdentifier(store.assets)) { _, _ in
                // A revised selection no longer authorizes any retained numeric position or draft.
                if selectedOnly {
                    detailIndex = nil
                    selected.removeAll()
                    selectMode = false
                }
                // Keep the selected date when a new photo shifts every subsequent index.
                if let requestedDay { resolve(requestedDay) }
                anchor = nil
                pendingDay = nil
                pendingIndex = nil
            }
            .onChange(of: calendar) { _, _ in
                if let requestedDay { resolve(requestedDay) }
            }
            .onChange(of: phase) { _, new in if new == .active { store.readIfAllowed() } }
            .navigationTitle(selectMode ? "\(selected.count) selected" : (day.map { photoCount($0.indices.count) } ?? (standalone || selectedOnly ? scopeTitle : "Photos")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: standalone || selectMode ? .topBarLeading : .topBarTrailing) {
                    Button {
                        withAnimation { selectMode.toggle() }
                        selected.removeAll()
                    } label: {
                        if !selectMode && type.isAccessibilitySize {
                            Label("Select", systemImage: "checkmark.circle").labelStyle(.iconOnly)
                        } else { Text(selectMode ? "Done" : "Select") }
                    }
                    .disabled(store.count == 0 && !selectMode)
                }
                if !selectMode && standalone {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showAlbums = true } label: { Image(systemName: "rectangle.stack") }
                            .accessibilityLabel("Albums")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showDays = true } label: { Image(systemName: "calendar") }
                            .accessibilityLabel("Days")
                            .accessibilityHint("Open work day records")
                    }
                }
                if !selectMode && standalone {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            PhotoVisibilityChoices()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: personalMode == .show ? "slider.horizontal.3" : "eye.slash.circle.fill")
                                    .font(.caption)
                                if !type.isAccessibilitySize && standalone { Text("\(store.count)").font(.subheadline).monospacedDigit() }
                            }
                            .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel("Photo visibility")
                        .accessibilityValue(photoCount(store.count))
                        .accessibilityIdentifier("library.visibility")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selectMode {
                    // setVerdict writes LocalStore only; no server writer backs it yet.
                    VStack(spacing: 6) {
                        JobAttachBar(localIdentifiers: selected.sorted())
                        HStack(spacing: 12) {
                            Button(role: .destructive) { applyVerdict(approved: false) } label: {
                                Label("Reject", systemImage: "eye.slash").frame(maxWidth: .infinity)
                            }
                            Button { applyVerdict(approved: true) } label: {
                                Label("Approve", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                            }
                            .tint(.green)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(selected.isEmpty)
                        Text("On this phone only · not sent to your Nuke record")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal).padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                }
            }
        }
        .fullScreenCover(item: Binding(
            get: { detailIndex.map(IndexBox.init) },
            set: { detailIndex = $0?.id }
        ), onDismiss: {
            defer { pendingDay = nil; pendingIndex = nil }
            guard let index = pendingIndex, let date = pendingDay, let photo = store.asset(at: index),
                  date == photo.creationDate else { return }
            let dates = LibraryDates(store.assets, calendar: calendar)
            if let group = dates.group(.day, at: date) { focus(group, index: index) }
        }) { box in
            LibraryDetailView(startIndex: box.id, localOnly: selectedOnly, bounds: day?.indices, showDay: { date, index in
                pendingDay = date
                pendingIndex = index
            })
                .navigationTransition(.zoom(sourceID: box.id, in: zoomNS))
        }
        // The server's privacy verdicts for this account's photos (cached on disk, refreshed here).
        .task { await LibraryServerPrivacy.shared.refresh() }
        .sheet(isPresented: $showDays) { LibraryDaysView() }   // the local-first day receipt
        .sheet(isPresented: $showAlbums) { LibraryAlbumsView() }
    }

    private func applyVerdict(approved: Bool) {
        LibraryOverlayStore.shared.setVerdict(selected.sorted(), approved: approved)
        withAnimation { selected.removeAll() }
    }
}

/// Both the calendar and the grid offer the same explicit, on-device setting.
struct PhotoVisibilityChoices: View {
    @AppStorage("personalMode.v2") private var personalMode = PersonalMode.blur
    @AppStorage("showVisionTags") private var showVisionTags = false

    var body: some View {
        Section {
            Picker("Private photos", selection: $personalMode) {
                Label("Show all", systemImage: "eye").tag(PersonalMode.show)
                Label("Cover", systemImage: "shield").tag(PersonalMode.blur)
                Label("Hide", systemImage: "eye.slash").tag(PersonalMode.black)
            }
        } header: {
            Text("Private and unchecked photos")
        }
        Divider()
        Toggle(isOn: $showVisionTags) {
            Label("Show vision tags", systemImage: "tag")
        }
    }
}

/// Only the leading photo can change the hint. A scroll never starts extra classification.
private struct LibraryCoverHint: View {
    let firstID: String?
    @ObservedObject private var overlay = LibraryOverlayStore.shared
    @ObservedObject private var server = LibraryServerPrivacy.shared

    var body: some View {
        if let firstID {
            let verdict = overlay.pixelVerdict(firstID, server: server.reason(for: firstID))
            if !verdict.paintsPixels {
                let failed = verdict == .unchecked && overlay.unread.contains(firstID)
                Label(failed ? "Check unavailable. Tap a photo to review it." : "Covered photos stay private. Tap one to review.",
                      systemImage: failed ? "exclamationmark.shield" : "eye.slash")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal).padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Filter the person's own names in Photos, including enclosing folders. This
/// is a local lookup. A match never assigns a car or starts an analysis.
struct PhotoAlbumQuery {
    private let words: [String]
    var isEmpty: Bool { words.isEmpty }

    init(_ text: String) {
        words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    func matches(_ title: String) -> Bool {
        words.allSatisfy { title.localizedStandardContains($0) }
    }

    func albums(in catalog: LocalAlbumCatalog) -> [LocalPhotoAlbum] {
        guard catalog.accessScope == "full" else { return [] }
        return catalog.albums.filter { album in
            isEmpty || matches((album.folderPath + [album.name ?? ""]).joined(separator: " "))
        }.sorted { lhs, rhs in
            let order = (lhs.name ?? "").localizedStandardCompare(rhs.name ?? "")
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }
}

/// The human grouping and the agent pass share the original Photos grid. Album
/// names and memberships remain visible even before a vehicle identity is known.
struct LibraryAlbumsView: View {
    var userId: String? = nil
    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var ingest = LibraryIngest.shared
    @Environment(\.dismiss) private var dismiss
    @State private var evidence: LocalProfileEvidence?
    @State private var workPoolCount = 0
    @State private var discoveryAnchorIds: Set<String> = []
    @State private var exactSerialCounts: [String: Int] = [:]
    @State private var evidenceReloadGeneration = 0
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                let query = PhotoAlbumQuery(search)
                // Albums are what a person came for. The reading counts, serial evidence and the
                // on-device pass are engineering detail: one collapsed row, closed by default
                // (owner, 2026-10-20: "too much noise").
                if let catalog = store.albumCatalog, catalog.accessScope == "full" {
                    let albums = query.albums(in: catalog)
                    Section("Albums · \(albums.count)") {
                        if albums.isEmpty {
                            Text(query.isEmpty ? "No albums found in Photos on this phone." : "No matching album or folder.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(albums) { album in
                            NavigationLink {
                                LibraryAlbumPhotosView(albumId: album.id, userId: userId)
                            } label: {
                                HStack(spacing: 12) {
                                    LibraryAlbumCover(album: album)
                                        .frame(width: 76, height: 76)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .allowsHitTesting(false)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(album.name ?? "Album name unavailable")
                                        if !album.folderPath.isEmpty {
                                            Text(album.folderPath.joined(separator: " / ")).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Text(album.photos.count == 1 ? "1 photo" : "\(album.photos.count.formatted()) photos")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }.padding(.vertical, 3)
                            }
                        }
                    }
                } else if let catalog = store.albumCatalog {
                    Section {
                        Text(catalog.accessScope == "limited"
                            ? "Photos provides selected images but hides your albums with limited access. Album coverage is unknown."
                            : "Albums are unavailable with the current Photos access.")
                    }
                }
                if let error = store.albumError { Section { Text(error).foregroundStyle(.secondary) } }
                if store.refreshingAlbums && store.albumCatalog == nil { Section { ProgressView("Reading albums…") } }
                if query.isEmpty && workPoolCount > 0 {
                    Section("Unfiled photos") {
                        NavigationLink {
                            LibraryAlbumPhotosView(userId: userId, workPool: true)
                        } label: {
                            LabeledContent("Work-tagged photos to review", value: workPoolCount.formatted())
                        }
                        Text("On-device tags suggest work. These photos are not filed to a vehicle. Videos are outside this image inventory.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let evidence {
                    let anchored = evidence.vehicles.filter { discoveryAnchorIds.contains($0.id) && query.matches($0.title) }
                    if !anchored.isEmpty {
                        Section("Possible vehicle matches") {
                            ForEach(anchored) { vehicle in
                                NavigationLink {
                                    LibraryAlbumPhotosView(userId: userId, discoveryVehicleId: vehicle.id)
                                } label: {
                                    Text(vehicle.title)
                                }
                            }
                            Text("A serial number in a photo points to these cars. Review nearby photos before filing.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if query.isEmpty {
                    details
                }
            }
            .navigationTitle("Albums")
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Album, folder or car")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            // Browsing, searching and refreshing the local catalog never initiate an upload.
            .task { await LibraryServerPrivacy.shared.refreshIfNeeded() }
            .task { await store.refreshAlbums(); await reloadEvidence() }
            .refreshable { await store.refreshAlbums(force: true); await reloadEvidence() }
            .onChange(of: ingest.running) { _, running in if !running { Task { await reloadEvidence() } } }
        }
    }

    private var details: some View {
        Section {
            DisclosureGroup("Reading details") {
                if let evidence, let total = evidence.catalog.photos?.count {
                    NavigationLink {
                        LibraryAlbumPhotosView(userId: userId)
                    } label: { LabeledContent("Accessible photos", value: total.formatted()) }
                    LabeledContent("Read on-device", value: evidence.reviewed.formatted())
                    LabeledContent("Awaiting read", value: (total - evidence.reviewed).formatted())
                }
                if let evidence {
                    let supported = evidence.vehicles.filter { exactSerialCounts[$0.id] != nil }
                    ForEach(supported) { vehicle in
                        NavigationLink {
                            LibraryAlbumPhotosView(userId: userId, candidateVehicleId: vehicle.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(vehicle.title)
                                Text("\(exactSerialCounts[vehicle.id] ?? 0) photos matched by serial number · \(vehicle.relationshipLabel)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if evidence.sourceInventoryCount > 0 {
                        NavigationLink {
                            LibraryAlbumPhotosView(userId: userId, needsIdentity: true)
                        } label: {
                            LabeledContent("Unplaced source photos", value: evidence.sourceInventoryCount.formatted())
                        }
                    }
                    if evidence.conflicted > 0 {
                        NavigationLink {
                            LibraryAlbumPhotosView(userId: userId, conflictingIdentity: true)
                        } label: { LabeledContent("Conflicting serial matches", value: evidence.conflicted.formatted()) }
                    }
                    NavigationLink {
                        LibraryAlbumPhotosView(userId: userId, unreadOnly: true)
                    } label: { Text("Unread source photos") }
                }
                if store.albumCatalog?.accessScope == "full" || store.albumCatalog?.accessScope == "limited" {
                    Button("Analyze on this device") {
                        Task { await ingest.runAlbumReview(); await reloadEvidence() }
                    }.disabled(ingest.running)
                    if ingest.running { ProgressView("\(ingest.albumReviewDone) photos read this pass") }
                    if let summary = ingest.albumReviewSummary { Text(summary).font(.caption).foregroundStyle(.secondary) }
                    if let summary = ingest.albumSyncSummary { Text(summary).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func reloadEvidence() async {
        evidenceReloadGeneration += 1
        let generation = evidenceReloadGeneration
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard access == .authorized || access == .limited else {
            evidence = nil; workPoolCount = 0; discoveryAnchorIds = []; exactSerialCounts = [:]
            return
        }
        let owner = userId ?? ""
        let method = LibraryIngest.albumMethodVersion
        let loaded = await Task.detached { () -> (LocalProfileEvidence?, Int, Set<String>, [String: Int]) in
            guard let evidence = try? LocalStore.shared.profileEvidence(userId: owner, methodVersion: method) else {
                return (nil, 0, [], [:])
            }
            var serialCounts: [String: Int] = [:]
            for photo in evidence.photos where photo.candidateVehicleIds.count == 1 {
                serialCounts[photo.candidateVehicleIds[0], default: 0] += 1
            }
            return (evidence, LibraryCandidateDiscovery.workPoolCount(evidence.discoveryAssets),
                evidence.anchorVehicleIds, serialCounts)
        }.value
        guard generation == evidenceReloadGeneration else { return }
        let currentAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard currentAccess == .authorized || currentAccess == .limited else {
            evidence = nil; workPoolCount = 0; discoveryAnchorIds = []; exactSerialCounts = [:]
            return
        }
        evidence = loaded.0; workPoolCount = loaded.1; discoveryAnchorIds = loaded.2; exactSerialCounts = loaded.3
    }
}

/// Resolve one thumbnail per visible album with the grid's local-only loader,
/// privacy verdict, identity check, and cancellation on disappearance.
private struct LibraryAlbumCover: View {
    let album: LocalPhotoAlbum
    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var server = LibraryServerPrivacy.shared

    var body: some View {
        if server.isCurrentAccount, let asset = store.coverAsset(for: album),
           let key = LibraryGridKey(identifier: asset.localIdentifier, modified: asset.modificationDate,
                                    expectedID: album.photos.last?.localIdentifier) {
            LibraryGridTile(asset: asset, selecting: false, isSelected: false, showTime: false,
                            single: false, focused: false, albumCover: true)
                .id(key)
        } else {
            Color(.secondarySystemFill).overlay { Image(systemName: "photo.on.rectangle").foregroundStyle(.secondary) }
        }
    }
}

private struct LibraryAlbumPhotosView: View {
    var albumId: String? = nil
    var userId: String? = nil
    var candidateVehicleId: String? = nil
    var needsIdentity = false
    var conflictingIdentity = false
    var unreadOnly = false
    var discoveryVehicleId: String? = nil
    var workPool = false
    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var ingest = LibraryIngest.shared
    @State private var indices: [String: Int] = [:]
    @State private var coverage: LocalAlbumCoverage?
    @State private var readError: String?
    @State private var detailIndex: Int?
    @State private var evidence: LocalProfileEvidence?
    @State private var selectedSeedId: String?
    @State private var candidatePhotos: [LocalAlbumPhoto] = []
    @State private var candidateReasons: [String: String] = [:]
    @State private var reloadGeneration = 0
    @State private var loading = true
    @State private var showAnalysis = false

    private var album: LocalPhotoAlbum? {
        guard store.albumCatalog?.accessScope == "full" else { return nil }
        return store.albumCatalog?.albums.first { $0.id == albumId }
    }

    private var scopedPhotos: [LocalAlbumPhoto] {
        if selectedSeedId != nil || discoveryVehicleId != nil || workPool || needsIdentity {
            return candidatePhotos
        }
        if let album { return album.photos }
        // A removed/inaccessible named album never falls through to the whole
        // library. Its recorded grouping remains, but this scope is unavailable.
        if albumId != nil { return [] }
        return evidence?.photos.filter {
            if let candidateVehicleId { return $0.candidateVehicleIds == [candidateVehicleId] }
            if conflictingIdentity { return $0.candidateVehicleIds.count > 1 }
            if unreadOnly { return $0.review == nil }
            return true
        }.map(\.photo) ?? []
    }

    private var scopeTitle: String {
        if selectedSeedId != nil { return "Nearby work candidates" }
        if workPool { return "Work photos to review" }
        if let id = discoveryVehicleId { return evidence?.vehicles.first { $0.id == id }?.title ?? "Vehicle candidates" }
        if let album { return album.name ?? "Album" }
        if let id = candidateVehicleId { return evidence?.vehicles.first { $0.id == id }?.title ?? "Matched photos" }
        if albumId != nil { return "Album unavailable" }
        return needsIdentity ? "Unplaced source photos" : (conflictingIdentity ? "Photos that may show more than one vehicle" : (unreadOnly ? "Unread photos" : "Source photos"))
    }

    var body: some View {
        ScrollView {
            if album != nil || (albumId == nil && evidence != nil) {
                VStack(alignment: .leading, spacing: 8) {
                    if selectedSeedId != nil || discoveryVehicleId != nil || workPool {
                        Text("Possible matches from Photos. Nothing has been filed.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    DisclosureGroup(isExpanded: $showAnalysis) {
                        analysis.padding(.top, 8)
                    } label: {
                        HStack {
                            Text(scopedPhotos.count == 1 ? "1 photo" : "\(scopedPhotos.count.formatted()) photos")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text("Analysis").font(.subheadline)
                        }
                    }
                    if let readError { Text(readError).font(.caption).foregroundStyle(.secondary) }
                    if loading && indices.isEmpty { ProgressView("Opening photos…") }
                }.padding()
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                    ForEach(scopedPhotos, id: \.localIdentifier) { photo in
                        if let index = indices[photo.localIdentifier] {
                            VStack(spacing: 2) {
                                LibraryCell(index: index, expectedID: photo.localIdentifier) { _ in detailIndex = index }
                                    .contextMenu {
                                        Button("Find work photos near this source") { selectedSeedId = photo.localIdentifier }
                                    }
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("Photo. \(candidateReasons[photo.localIdentifier] ?? "Choose as a source seed from the context menu")")
                                    .accessibilityAddTraits(.isButton)
                                if let reason = candidateReasons[photo.localIdentifier] {
                                    Text(reason).font(.caption2).lineLimit(2).frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                }
                if !loading && indices.count < scopedPhotos.count {
                    Text("\(scopedPhotos.count - indices.count) photos are currently unavailable.")
                        .font(.caption).foregroundStyle(.secondary).padding()
                }
            } else if loading {
                ProgressView("Opening photos…").padding()
            } else {
                Text(readError ?? "This album is currently unavailable.").foregroundStyle(.secondary).padding()
            }
        }
        .navigationTitle(scopeTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if selectedSeedId != nil { ToolbarItem(placement: .topBarTrailing) {
                Button("All sources") { selectedSeedId = nil }
            } }
        }
        .task(id: ObjectIdentifier(store.assets)) { await reload() }
        .onChange(of: selectedSeedId) { _, _ in Task { await reload() } }
        .onChange(of: store.albumCatalog?.observedAt) { _, _ in Task { await reload() } }
        .onChange(of: ingest.running) { _, running in if !running { Task { await reload() } } }
        .fullScreenCover(item: Binding(get: { detailIndex.map(IndexBox.init) }, set: { detailIndex = $0?.id })) {
            LibraryDetailView(startIndex: $0.id, indices: scopedPhotos.compactMap { indices[$0.localIdentifier] }, localOnly: true)
        }
    }

    private var analysis: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let coverage {
                Text("\(coverage.reviewed) / \(coverage.total) photos read on-device")
                    .font(.subheadline).monospacedDigit()
                if coverage.reviewed > 0 {
                    Text("\(coverage.vehicleFrames) vehicle/work frames among the read photos")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if coverage.otherFrames > 0 {
                    Text("\(coverage.otherFrames) other frames to review").font(.caption).foregroundStyle(.secondary)
                }
                if !coverage.vinReadings.isEmpty {
                    Text("\(coverage.vinReadings.count) distinct VIN-shaped text readings · vehicle identity needs review")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if coverage.cachedDeepReads > 0 {
                    Text("\(coverage.cachedDeepReads) photos also have cached deep analysis")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Button(ingest.running ? "Reading photos…" : (album == nil ? "Analyze library" : "Analyze album")) {
                Task { await ingest.runAlbumReview(albumId: albumId); await reload() }
            }.disabled(ingest.running || scopedPhotos.isEmpty)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @MainActor private func reload() async {
        reloadGeneration += 1
        let generation = reloadGeneration
        loading = true
        defer { if generation == reloadGeneration { loading = false } }
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard access == .authorized || access == .limited else {
            evidence = nil; indices = [:]; candidatePhotos = []; candidateReasons = [:]
            coverage = nil; readError = "Photos access is unavailable."
            return
        }
        let method = LibraryIngest.albumMethodVersion
        let owner = userId ?? ""
        let seed = selectedSeedId
        let vehicle = discoveryVehicleId
        let selectedWorkPool = workPool
        let selectedUnplaced = needsIdentity
        let needsDiscovery = seed != nil || vehicle != nil || selectedWorkPool || selectedUnplaced
        let namedAlbum = albumId != nil && !needsDiscovery
        do {
            let loaded = try await Task.detached { () throws -> (LocalProfileEvidence?, [LocalAlbumPhoto], [String: String]) in
                // Membership in a named Photos album is already known. Opening it does
                // not require constructing the owner's entire work history.
                if namedAlbum { return (nil, [], [:]) }
                let evidence = try LocalStore.shared.profileEvidence(userId: owner, methodVersion: method)
                guard needsDiscovery, let evidence else { return (evidence, [], [:]) }
                let result = evidence.discovery(vehicleId: vehicle ?? "", seedIds: seed.map { [$0] } ?? [])
                let candidates = selectedWorkPool && seed == nil ? result.workPool :
                    (selectedUnplaced && seed == nil ? result.unplaced : result.candidates)
                let byID = Dictionary(evidence.photos.map { ($0.photo.localIdentifier, $0.photo) },
                    uniquingKeysWith: { first, _ in first })
                let selectedPhotos = candidates.compactMap { byID[$0.id] }
                let titles = Dictionary(evidence.vehicles.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
                let reasons = Dictionary(uniqueKeysWithValues: candidates.map { candidate in
                    var words: [String] = []
                    if candidate.reasons.contains(.personal) { words.append("Personal frame · review privately") }
                    if !candidate.conflictingVehicleIds.isEmpty {
                        words.append("Vehicle conflict: " + candidate.conflictingVehicleIds.map { titles[$0] ?? $0 }.joined(separator: ", "))
                    }
                    if candidate.reasons.contains(.chosenSource) { words.append("Chosen source") }
                    if candidate.reasons.contains(.exactSerial) { words.append("Exact serial candidate") }
                    if candidate.reasons.contains(.existingBinding) { words.append("Recorded local association") }
                    if candidate.reasons.contains(.nearAnchor) { words.append("Near source in time") }
                    if candidate.reasons.contains(.shopLocation) { words.append("Near source place") }
                    if candidate.reasons.contains(.workLabel) { words.append("Work tag") }
                    if candidate.reasons.contains(.missingGPS) { words.append("GPS unknown") }
                    if candidate.reasons.contains(.noCurrentRead) { words.append("Image not read") }
                    return (candidate.id, words.joined(separator: " · "))
                })
                return (evidence, selectedPhotos, reasons)
            }.value
            guard generation == reloadGeneration else { return }
            let currentAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            guard currentAccess == .authorized || currentAccess == .limited else {
                evidence = nil; indices = [:]; candidatePhotos = []; candidateReasons = [:]
                coverage = nil; readError = "Photos access is unavailable."
                return
            }
            evidence = loaded.0; candidatePhotos = loaded.1; candidateReasons = loaded.2
            let mappedIndices = await store.indexMap(forLocalIdentifiers: scopedPhotos.map(\.localIdentifier))
            guard generation == reloadGeneration else { return }
            indices = mappedIndices
            let scope = LocalAlbumCoverageScope.choose(album: album, displayedPhotos: scopedPhotos, seeded: seed != nil)
            let loadedCoverage = try await Task.detached { try LocalStore.shared.albumCoverage(scope, methodVersion: method) }.value
            guard generation == reloadGeneration else { return }
            coverage = loadedCoverage
            readError = nil
        } catch {
            guard generation == reloadGeneration else { return }
            coverage = nil; readError = "Analysis coverage could not load. Totals are unknown."
        }
    }
}

/// Identifiable wrapper so an Int index can drive .fullScreenCover(item:).
/// Non-private: the day-receipt drill (LibraryDaysView) reuses it.
struct IndexBox: Identifiable { let id: Int }

// ─── One cell — pure PhotoKit, decorated async ───────────────────────────────

/// Keep the outer ForEach cheap. Resolve PhotoKit inside a lazy cell, using
/// the same asset for the privacy verdict and the image request.
struct LibraryCell: View {
    let index: Int
    var expectedID: String?
    var selecting = false
    var selected: Set<String> = []
    var viewportOnly = false
    var showTime = false
    var single = false
    var focused = false
    let onTap: (String) -> Void
    @ObservedObject private var store = LibraryStore.shared
    @State private var visible = false

    var body: some View {
        if let asset = store.asset(at: index),
           let key = LibraryGridKey(identifier: asset.localIdentifier, modified: asset.modificationDate,
                                    expectedID: expectedID) {
            let isSelected = selecting && selected.contains(key.identifier)
            LibraryGridTile(asset: asset, selecting: selecting, isSelected: isSelected, showTime: showTime,
                            single: single, focused: focused, active: !viewportOnly || visible)
                .id(key)
                .onScrollVisibilityChange(threshold: 0.01) { onScreen in
                    if viewportOnly { visible = onScreen }
                }
                .onTapGesture {
                    guard store.asset(at: index)?.localIdentifier == key.identifier else { return }
                    onTap(key.identifier)
                }

        } else {
            Color(.secondarySystemFill).aspectRatio(1, contentMode: .fill)
                .accessibilityLabel("Photo unavailable")
        }
    }
}

private struct LibraryGridTile: View {
    let asset: PHAsset
    let selecting: Bool
    let isSelected: Bool
    let showTime: Bool
    let single: Bool
    let focused: Bool
    var active = true
    var albumCover = false
    @State private var reader = UUID()
    @ObservedObject private var overlay = LibraryOverlayStore.shared
    @ObservedObject private var serverPrivacy = LibraryServerPrivacy.shared
    @StateObject private var loader = LibraryThumbLoader()
    private var localID: String { asset.localIdentifier }
    @AppStorage("personalMode.v2") private var personalMode = PersonalMode.blur
    @AppStorage("showVisionTags") private var showVisionTags = false

    var body: some View {
        let verdict = overlay.pixelVerdict(localID, server: serverPrivacy.reason(for: localID))
        let coverVerdict = personalMode == .show || verdict.paintsPixels ? nil : verdict
        let gatedJunk = overlay.isGatedJunk(localID)
        let date = asset.creationDate?.formatted(date: .abbreviated, time: .standard) ?? "Date unknown"
        let status = coverVerdict.map { $0 == .unchecked && overlay.unread.contains(localID) ? "Check unavailable" : $0.coverText }
        let value = status.map { date + ", " + $0 } ?? (loader.unavailable ? date + ", preview unavailable" : date)
        let ratio = single && coverVerdict == nil && asset.pixelHeight > 0 && asset.pixelWidth > 0
            ? CGFloat(asset.pixelWidth) / CGFloat(asset.pixelHeight) : 1
        Color(.secondarySystemFill)
            .aspectRatio(ratio, contentMode: single ? .fit : .fill)
            .overlay {
                if let cover = coverVerdict {
                    // Fail closed: no pixels of a blocked or not-yet-checked photo, in either mode.
                    // "Hide" = blacked out; "Blur" = a neutral frosted tile. Layout stays intact.
                    if albumCover {
                        if personalMode == .black { Color.black }
                        Image(systemName: "eye.slash").foregroundStyle(personalMode == .black ? Color.white : Color.secondary)
                    } else {
                        LibraryPrivacyCover(verdict: cover, black: personalMode == .black,
                                            unread: overlay.unread.contains(localID), capture: asset.creationDate)
                    }
                } else if loader.unavailable {
                    VStack(spacing: 4) {
                        Image(systemName: "photo.badge.exclamationmark")
                        if !albumCover, !showTime, let date = asset.creationDate {
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                } else if let image = loader.image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .blur(radius: gatedJunk ? 14 : 0)
                }
            }
            .overlay {
                if gatedJunk && coverVerdict == nil {
                    // Clutter set aside by default: a faint scrim + a glyph so it reads as
                    // "filtered noise", still tappable to reveal, never fully removed.
                    Color.black.opacity(0.28)
                }
            }
            .overlay(alignment: .center) {
                if gatedJunk && coverVerdict == nil {
                    Image(systemName: "rectangle.on.rectangle.slash")
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .overlay { if selecting && isSelected { Color.accentColor.opacity(0.28) } }
            .overlay(alignment: .topLeading) {
                if selecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, isSelected ? Color.accentColor : Color.black.opacity(0.35))
                        .padding(4)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if coverVerdict == nil, let deco = overlay.decoration(for: localID), deco.known {
                    Image(systemName: deco.glyph)
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(.black.opacity(0.45), in: Circle())
                        .padding(3)
                }
            }
            .overlay(alignment: .bottomLeading) {
                // Vision-tag propagation, made visible (Blur has this; Nuke didn't): the
                // label appears the instant the live classifier reads the photo; a dim dot
                // means "not read yet". Toggle in the toolbar menu.
                if showTime && !selecting && coverVerdict == nil, let date = asset.creationDate {
                    Text(date.formatted(date: .omitted, time: .standard))
                        .font(.caption2.weight(.medium)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .foregroundStyle(.white).background(.black.opacity(0.6), in: Capsule())
                        .padding(3)
                } else if !albumCover && showVisionTags && !selecting && coverVerdict == nil {
                    let visionTag = overlay.label(for: localID)
                    Text(visionTag ?? "·")
                        .font(.system(.caption2, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 3).padding(.vertical, 1)
                        .background(.black.opacity(0.55), in: Capsule())
                        .foregroundStyle(visionTag == nil ? .white.opacity(0.5) : .white)
                        .padding(3)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Photo")
            .accessibilityIdentifier(focused ? "library.focusedPhoto" : "Photo")
            .accessibilityValue(value)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .task(id: active && coverVerdict == nil) {
                guard !Task.isCancelled else { return }
                guard active, coverVerdict == nil else {
                    loader.cancel(using: LibraryStore.shared.cancel)
                    return
                }
                loader.load { receive in
                    LibraryStore.shared.requestThumbnail(for: asset, single: single, allowNetwork: false, receive)
                }
            }
            .task(id: active) {
                guard active else {
                    overlay.releaseTile(localID, reader: reader)
                    return
                }
                // Skip short-lived cells during a flick. Unchecked photos stay covered.
                do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
                overlay.observeTile(localID, reader: reader)
            }
            .onDisappear {
                loader.cancel(using: LibraryStore.shared.cancel)
                overlay.releaseTile(localID, reader: reader)
            }
    }
}

/// The server refused the sign-in during a sync: nothing uploads until it is fixed. Shown on the
/// Library because that is where a signed-in owner lands. Its own view, so SyncEngine's frequent
/// publishes re-render this line and not the grid.
struct AuthProblemBanner: View {
    @ObservedObject private var engine = SyncEngine.shared
    var body: some View {
        if let problem = engine.authProblem {
            Label(problem, systemImage: "person.crop.circle.badge.exclamationmark")
                .font(.footnote)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }
}
