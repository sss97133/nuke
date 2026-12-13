import SwiftUI
import Supabase

/// The private Favorites relationship shared with the web. Include only vehicles
/// that still have a public card when the collection is read.
struct SavedVehiclesView: View {
    let accountID: String
    var onRemove: (UUID) -> Void = { _ in }
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var showMarkets = false
    @State private var marketStart = 0
    @State private var rows: [SavedRow] = []
    @State private var next: SavedRow?
    @State private var loading = true
    @State private var failure: String?
    @State private var removing: UUID?
    @State private var removalError: String?
    @State private var requests = ReadRequestGuard()

    private struct SavedRow: Decodable, Identifiable {
        let vehicles: VehicleHeaderRow
        let updated_at: String?
        var id: UUID { vehicles.id }
    }

    private var ownAccount: Bool {
        session.viewerId == accountID.lowercased() && SupabaseService.currentUserId == session.viewerId
    }

    var body: some View {
        Group {
            if !ownAccount {
                ContentUnavailableView("Sign in to see your saved vehicles", systemImage: "bookmark")
            } else if loading && rows.isEmpty {
                NukeTileGridSkeleton(message: "Loading saved vehicles…")
            } else if let failure, rows.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t load saved vehicles", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failure)
                } actions: {
                    Button("Retry") { Task { await load(after: nil) } }
                }
            } else if rows.isEmpty {
                ContentUnavailableView("No saved vehicles", systemImage: "bookmark",
                    description: Text("Save a vehicle from its card in Browse."))
            } else {
                VStack(spacing: NukeSpace.sm) {
                    Picker("Saved", selection: $showMarkets) {
                        Text("Vehicles").tag(false)
                        Text("Markets").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("saved.section")
                    .onChange(of: showMarkets) { marketStart = 0 }
                    ScrollView {
                        if showMarkets {
                            marketPage
                        } else {
                            vehicleGrid
                        }
                        if let next, !showMarkets || marketEnd == rows.count {
                            if let failure { Text(failure).font(.footnote).foregroundStyle(.secondary) }
                            if loading {
                                ProgressView()
                            } else {
                                Button(failure == nil ? (showMarkets ? "Next saved vehicles" : "Load more vehicles") : "Retry") {
                                    Task { await load(after: next) }
                                }.disabled(removing != nil)
                            }
                        }
                    }
                }
                .padding(.horizontal, NukeSpace.lg)
            }
        }
        .refreshable { await load(after: nil) }
        .navigationTitle("Saved vehicles")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: ownAccount) { await load(after: nil) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load(after: nil) } }
        }
        .alert("Couldn’t remove vehicle", isPresented: Binding(get: { removalError != nil && ownAccount },
                                                               set: { if !$0 { removalError = nil } })) {
            Button("OK") { removalError = nil }
        } message: { Text(removalError ?? "") }
    }

    private var marketEnd: Int { min(marketStart + SavedMarket.pageSize, rows.count) }

    @ViewBuilder private var marketPage: some View {
        let ids = rows.dropFirst(marketStart).prefix(SavedMarket.pageSize).map(\.id)
        if rows.count > SavedMarket.pageSize {
            HStack {
                Button("Previous") { marketStart -= SavedMarket.pageSize }
                    .disabled(marketStart == 0)
                Spacer()
                Text("Saves \(marketStart + 1)–\(marketEnd)").font(.subheadline.monospacedDigit())
                Spacer()
                Button("Next") { marketStart = marketEnd }
                    .disabled(marketEnd == rows.count)
            }
            .frame(minHeight: NukeSize.minTap)
        }
        SavedCohortMarkets(accountID: accountID, ids: ids)
            .id(ids)
    }

    private var vehicleGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: NukeSpace.md)],
                  alignment: .leading, spacing: NukeSpace.lg) {
            ForEach(rows) { row in
                NavigationLink {
                    VehicleDetailView(vehicleId: row.id.uuidString.lowercased(), embedInNavigationStack: false)
                        .environment(\.savedVehicleBeingViewed, row.id)
                } label: {
                    let car = row.vehicles
                    NukeVehicleCard(size: .tile, photoURL: NukeImage.thumb(car.primary_image_url, width: 600),
                        name: NukeDisplay.joined([NukeDisplay.vehicleName(year: car.year, make: car.make, model: car.model), car.trim], separator: " ") ?? "Vehicle",
                        year: car.year, make: car.make, model: car.model,
                        detail: NukeDisplay.joined([car.city, car.state], separator: ", "), vehicleId: row.id.uuidString)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("saved.vehicle.\(row.id.uuidString.lowercased())")
                .contextMenu {
                    Button("Remove from saved vehicles", systemImage: "bookmark.slash") {
                        Task { await remove(row.id) }
                    }.disabled(removing != nil || loading)
                }
            }
        }
    }

    @MainActor
    private func load(after cursor: SavedRow?) async {
        if cursor != nil && loading { return }
        let request = requests.begin()
        if cursor == nil { rows = []; next = nil; marketStart = 0 }
        failure = nil
        guard ownAccount else { loading = false; return }
        loading = true
        defer { if requests.isCurrent(request) { loading = false } }

        let columns = "updated_at,vehicles!inner(id,year,make,model,trim,primary_image_url,city,state)"
        let query = SupabaseService.client.from("user_vehicle_preferences")
            .select(columns)
            .eq("user_id", value: accountID.lowercased())
            .eq("is_favorite", value: true)
            .eq("vehicles.is_public", value: true)
            .is("vehicles.deleted_at", value: nil)
            .is("vehicles.merged_into_vehicle_id", value: nil)
        // updated_at is the last preference edit. UUID orders ties, including legacy null clocks.
        if let cursor {
            let id = cursor.id.uuidString.lowercased()
            if let timestamp = cursor.updated_at {
                guard let time = ProfileClock.utcFilterTimestamp(timestamp) else {
                    failure = "The next page has an unreadable update time. Refresh saved vehicles to try again."
                    return
                }
                _ = query.or("updated_at.lt.\(time),and(updated_at.eq.\(time),vehicle_id.gt.\(id)),updated_at.is.null")
            } else {
                _ = query.is("updated_at", value: nil).gt("vehicle_id", value: id)
            }
        }
        do {
            let pageSize = SavedMarket.pageSize
            let page: [SavedRow] = try await query.order("updated_at", ascending: false, nullsFirst: false)
                .order("vehicle_id").limit(pageSize + 1).execute().value
            guard ownAccount, requests.isCurrent(request), !Task.isCancelled else { return }
            let visible = page.prefix(pageSize)
            let shown = Set(rows.map(\.id))
            let previousCount = rows.count
            rows.append(contentsOf: visible.filter { !shown.contains($0.id) })
            if showMarkets, cursor != nil, rows.count > previousCount {
                marketStart = previousCount / pageSize * pageSize
            }
            next = page.count > pageSize ? visible.last : nil
        } catch {
            guard ownAccount, requests.isCurrent(request), !Task.isCancelled else { return }
            failure = ReadFailure.text(error)
        }
    }

    @MainActor
    private func remove(_ id: UUID) async {
        guard ownAccount, removing == nil, !loading else { return }
        removing = id
        defer { removing = nil }
        do {
            try await VehicleSaves.set(false, vehicleID: id, accountID: accountID)
            guard ownAccount else { return }
            rows.removeAll { $0.id == id }
            marketStart = 0
            onRemove(id)
            if rows.isEmpty || loading { await load(after: nil) }
        } catch {
            if ownAccount { removalError = ReadFailure.text(error) }
        }
    }
}
