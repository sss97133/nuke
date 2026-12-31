// GarageView.swift — account vehicles, searchable by year, make or model, as cards in the order of their recorded activity. The phone's
// copy of the web garage (PR #3612): one list, newest dated activity first, year headings, undated cars last;
// the relationship is the first item on the card's lane, not a section.
// Relationship and work controls remain under Garage details (the card's menu).
//
// Reads: get_user_garage + get_my_garage_owner_corrections (GarageReaders.ownGarage, shared with ProfileView),
// get_vehicle_contribution_days_batch (all cards share one scale) and the account's live listings.
// Saved cars remain a separate collection. Photo filing and local albums live in Photos.

import SwiftUI

/// Where a tap came from: a card (garage.vehicle.profile.<id>) or the activity feed (garage.activity.profile.<id>).
struct GarageRoute: Hashable, Identifiable {
    let id: String
    let fromCard: Bool
}

struct GarageView: View {
    let userId: String
    var profile: (() -> Void)? = nil

    @State private var garage: OwnGarage?
    @State private var readAt: Date?
    @State private var cachedAt: Date?
    /// Approved title verifications (TitleBackedOwnership); nil until read or when the read failed.
    @State private var titleIds: Set<String>?
    @State private var failure: JobRefusal?
    @State private var timelines: JobLoad<[String: GarageTimeline]> = .loading
    @State private var axis = GarageAxis.make([])
    @State private var query = ""
    @State private var manageVehicle: GarageVehicle?
    @State private var logBookVehicle: GarageVehicle?
    @State private var agentVehicle: GarageVehicle?
    @State private var requests = ReadRequestGuard()
    @State private var openRoute: GarageRoute?
    @State private var timelineID: String?
    @State private var showingUnlinked = false
    @State private var addingCar = false
    @State private var section: GaragePage?
    @State private var liveByVehicle: [String: LiveListing] = [:]

    private func garageSections(_ vehicles: [GarageVehicle]) -> GarageSections {
        var s = GarageSections(vehicles)
        s.titleIds = titleIds
        return s
    }

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var timelineMap: [String: GarageTimeline] {
        if case .loaded(let map) = timelines { return map }
        return [:]
    }

    private var timelineFailed: Bool {
        if case .refused = timelines { return true }
        return false
    }

    var body: some View {
        List {
            if !isSearching { garageLinks }
            if let garage {
                let matches = GarageSections.matching(garage.vehicles, query: query)
                if isSearching && matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if garage.vehicles.isEmpty {
                    Section {
                        unlinkedStatements
                        Button { addingCar = true } label: { Label("Add a car", systemImage: "plus.circle") }
                    } header: {
                        vehicleHeading("No linked vehicles", first: true)
                    } footer: {
                        Text("You can save a car without adding it to your garage.")
                    }
                } else {
                    let map = timelineMap
                    let groups = GarageOrder.grouped(matches, timelines: map)
                    ForEach(groups) { group in
                        Section {
                            if group.id == groups.first?.id { unlinkedStatements }
                            ForEach(group.vehicles) { v in card(v, timeline: map[v.vehicle_id.lowercased()]) }
                        } header: {
                            vehicleHeading("\(group.label) · \(group.vehicles.count)", first: group.id == groups.first?.id)
                        }
                    }
                }
                Section {} footer: {
                    if isSearching { Text("\(matches.count) matches in the \(garage.vehicles.count) vehicle records loaded for your account.") }
                    Text(garageSections(garage.vehicles).coverage(readAt: readAt, cachedAt: cachedAt))
                }
            } else if let failure {
                Section {
                    JobRefusalRow(refusal: failure)
                    Button("Retry") { Task { await loadGarage() } }
                }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .listSectionSpacing(.custom(8))
        .contentMargins(.top, 4, for: .scrollContent)
        .navigationTitle("Garage")
        .toolbar {
            if let profile {
                ToolbarItem(placement: .topBarLeading) { ProfileButton(open: profile) }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { addingCar = true } label: { Label("Add a car", systemImage: "plus") }
                    .accessibilityIdentifier("garage.addCar")
            }
        }
        .sheet(isPresented: $addingCar) {
            NavigationStack {
                StartCarView(userId: userId) { id in
                    addingCar = false
                    if let id { openRoute = GarageRoute(id: id, fromCard: false) }
                    Task { await loadGarage() }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Year, make or model")
        .refreshable { await load() }
        .task(id: userId) { await load() }
        .navigationDestination(item: $section) { page in
            switch page {
            case .saved: SavedVehiclesView(accountID: userId)
            case .jobs: WorkOrdersView()
            case .listings: MyListingsView()
            case .activity: GarageActivityPage(vehicles: garage?.vehicles ?? [])
            }
        }
        .navigationDestination(item: $timelineID) { id in
            if let car = garage?.vehicles.first(where: { $0.vehicle_id == id }),
               let timeline = timelineMap[id.lowercased()] {
                GarageRecordedDays(vehicle: car, timeline: timeline, axis: axis)
            } else {
                ContentUnavailableView("Timeline unavailable", systemImage: "calendar")
            }
        }
        .navigationDestination(item: $openRoute) { route in
            VehicleDetailView(vehicleId: route.id, embedInNavigationStack: false)
                .accessibilityIdentifier(route.fromCard ? "garage.vehicle.profile.\(route.id)" : "garage.activity.profile.\(route.id)")
        }
        .sheet(item: $manageVehicle) { vehicle in
            NavigationStack {
                GarageVehicleView(vehicle: vehicle)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { manageVehicle = nil } } }
            }
        }
        .sheet(item: $logBookVehicle) { vehicle in GarageLogBookView(vehicle: vehicle) }
        .sheet(item: $agentVehicle) { vehicle in
            AgentChatView(vehicleId: vehicle.vehicle_id, backend: .vehicleAgent,
                          prompt: "Ask about \(vehicle.title.isEmpty ? "this vehicle" : vehicle.title)")
        }
    }

    private func card(_ v: GarageVehicle, timeline: GarageTimeline?) -> some View {
        GarageCard(vehicle: v, timeline: timeline, timelineFailed: timelineFailed, axis: axis,
                   live: liveByVehicle[v.vehicle_id.lowercased()],
                   onOpen: { openRoute = GarageRoute(id: v.vehicle_id, fromCard: true) },
                   onLogBook: { logBookVehicle = v }, onTimeline: { timelineID = v.vehicle_id })
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("garage.vehicle.\(v.vehicle_id)")
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: NukeRadius.card))
            .contextMenu {
                Button { agentVehicle = v } label: { Label("Ask this car's agent", systemImage: "bubble.left.and.text.bubble.right") }
                Button { logBookVehicle = v } label: { Label("Log book", systemImage: "book.closed") }
                Button { manageVehicle = v } label: { Label("Garage details", systemImage: "slider.horizontal.3") }
                if let vin = v.vin, !vin.isEmpty {
                    Button { UIPasteboard.general.string = vin } label: { Label("Copy VIN", systemImage: "doc.on.doc") }
                }
                Button { openRoute = GarageRoute(id: v.vehicle_id, fromCard: true) } label: { Label("Open the profile", systemImage: "car.side") }
            }
    }

    /// Vehicle filing lives in Photos. Personal collections and job history open from the garage.
    private enum GaragePage: String, Hashable, CaseIterable {
        case saved, jobs, listings, activity

        var symbol: String {
            switch self {
            case .saved: "bookmark"
            case .jobs: "wrench.and.screwdriver"
            case .listings: "tag"
            case .activity: "clock"
            }
        }
    }

    private var garageLinks: some View {
        DestinationRow {
            ForEach(GaragePage.allCases, id: \.self) { page in
                DestinationButton(page.rawValue.capitalized, icon: page.symbol, id: "garage." + page.rawValue) {
                    section = page
                }
                .disabled(page == .activity && garage == nil)
            }
        }
    }

    /// One line for the year and the account statements that still need
    /// a vehicle. Opening the disclosure preserves the car list underneath.
    private func vehicleHeading(_ text: String, first: Bool) -> some View {
        HStack {
            Text(text)
            if first, !isSearching, let count = garage?.unresolved.count, count > 0 {
                Spacer()
                Button { showingUnlinked.toggle() } label: {
                    HStack(spacing: 5) {
                        Text("\(count) unlinked")
                        Image(systemName: showingUnlinked ? "chevron.up" : "chevron.down")
                    }
                    .foregroundStyle(.tint)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .textCase(nil)
                .accessibilityLabel("Identity pending, \(count) unlinked vehicle statements")
                .accessibilityValue(showingUnlinked ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("garage.identityPending")
            }
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder private var unlinkedStatements: some View {
        if showingUnlinked && !isSearching, let unresolved = garage?.unresolved {
            ForEach(unresolved) { source in
                NavigationLink {
                    GarageUnresolvedSourceView(userId: userId, sourceId: source.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.label).font(.subheadline)
                        Text("Account statement · vehicle not linked")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("garage.unresolved.\(source.id)")
            }
        }
    }

    private func load() async {
        // The cars saved from the last good read go up at once, with their saved time in the footer; the live
        // read below replaces them (the garage read takes several round trips).
        if garage == nil { showSaved() }
        if case .loading = timelines, let saved = SavedSquares().read(userId: userId) { apply(.loaded(saved)) }
        // The saved cars' squares do not wait for the garage read, which only changes them when the cars changed.
        let shown = (garage?.vehicles ?? []).map(\.vehicle_id)
        async let early: Void = readSquares(shown)
        async let titles = TitleBackedOwnership.approvedTitleVehicleIds(userId: userId)
        await loadGarage()
        if let t = await titles { titleIds = t }
        if let vehicles = garage?.vehicles {
            async let live = LiveListingReader.load(account: userId)
            await early
            let ids = vehicles.map(\.vehicle_id)
            if ids.isEmpty { apply(.loaded([:])) } else if Set(ids) != Set(shown) { await readSquares(ids) }
            if case .loaded(let rows) = await live { liveByVehicle = rows.byGarageVehicle() }
        }
    }

    private func readSquares(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        let read = await GarageTimelineReader.read(ids: ids)
        guard !Task.isCancelled else { return }
        apply(read)
        if case .loaded(let map) = read { SavedSquares().write(map, userId: userId) }
    }

    /// A failed re-read keeps the squares already drawn; the axis is the whole garage's, never the search's.
    private func apply(_ read: JobLoad<[String: GarageTimeline]>) {
        if case .refused = read, case .loaded = timelines { return }
        timelines = read
        if case .loaded(let map) = read { axis = GarageAxis.make(Array(map.values)) }
    }

    private func loadGarage() async {
        let request = requests.begin()
        do {
            let own = try await GarageReaders.ownGarage(userId: userId)
            guard !Task.isCancelled, requests.isCurrent(request) else { return }
            garage = own
            readAt = Date()
            cachedAt = nil
            failure = nil
            LocalStore.shared.cacheGarage(userId: userId, vehicles: own.vehicles)
        } catch {
            guard !Task.isCancelled, requests.isCurrent(request) else { return }
            NSLog("NukeCapture garage screen load failed: %@", String(describing: error))
            if garage == nil { showSaved() }
            if garage == nil {
                failure = JobReaders.refusal(GarageReaders.garageName, error)
            }
        }
    }

    /// The garage as the last good read saved it (owner corrections already applied), marked as saved.
    private func showSaved() {
        guard let cached = LocalStore.shared.cachedGarage(userId: userId), !cached.vehicles.isEmpty else { return }
        let unresolved = (try? LocalStore.shared.cachedUnresolvedGarageSources(userId: userId)) ?? []
        garage = OwnGarage(vehicles: GarageVehicle.applying([], to: cached.vehicles.map(\.projection)), unresolved: unresolved)
        cachedAt = cached.cachedAt
        failure = nil
    }
}

/// The account's recorded source excerpt, re-read on open so changed sources are not shown from cache.
struct GarageUnresolvedSourceView: View {
    let userId: String
    let sourceId: String
    @State private var state: JobLoad<GarageUnresolvedSource?> = .loading
    @State private var requests = ReadRequestGuard()
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var session: SessionStore

    var body: some View {
        List {
            if !session.isSignedIn || SupabaseService.currentUserId != userId.lowercased() {
                Section { Text("Your account changed. Return to Garage to continue.") }
            } else {
                switch state {
                case .loading:
                    ProgressView("Reading statement…")
                case .refused(let refusal):
                    Section {
                        JobRefusalRow(refusal: refusal)
                        Button("Retry") { Task { await load() } }
                    }
                case .loaded(let source):
                    if let source {
                        Section("Account statement") {
                            Text(source.label).font(.headline)
                            if !source.statedRoles.isEmpty {
                                Text("Stated relationship: " + source.statedRoles.map(GarageVehicle.statedRole).joined(separator: ", "))
                            }
                            if let date = ProfileClock.day(source.observedAt) { Text("Recorded \(date)") }
                            if let excerpt = source.sourceExcerpt, !excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Source excerpt").font(.caption).foregroundStyle(.secondary)
                                    Text(excerpt).accessibilityIdentifier("garage.statement.source")
                                }
                            } else {
                                Text("The statement text is unavailable in this read.").foregroundStyle(.secondary)
                            }
                        }
                        Section("Vehicle identity") {
                            Text("No identified vehicle is linked to this statement.")
                            Text("Photo sessions group dated photos uploaded by this app. They may not relate to this statement; other photos aren't included.")
                                .font(.footnote).foregroundStyle(.secondary)
                            NavigationLink("Review photo sessions") { SessionConfirmView() }
                        }
                    } else {
                        Section { Text("This statement wasn't returned in the current Garage read.") }
                    }
                }
            }
        }
        .navigationTitle("Vehicle statement")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: sourceId) { await load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { _ = requests.begin(); state = .loading }
            if phase == .active { Task { await load() } }
        }
    }

    private func load() async {
        let request = requests.begin()
        state = .loading
        let result = await GarageReaders.unresolvedSource(userId: userId, sourceId: sourceId)
        guard !Task.isCancelled, requests.isCurrent(request) else { return }
        guard SupabaseService.currentUserId == userId.lowercased() else { state = .loading; return }
        state = result
    }
}

/// The count of the account's photos with no vehicle, with its population and clock.
struct UnorganizedPhotosRow: View {
    let load: JobLoad<UnorganizedPhotos>

    var body: some View {
        switch load {
        case .loading:
            HStack {
                Text("Photos with no vehicle").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                ProgressView().controlSize(.small)
            }
        case .refused(let refusal):
            JobRefusalRow(refusal: refusal)
        case .loaded(let photos):
            RootedValueView(label: "Photos with no vehicle", value: photos.value, status: .recorded, decay: photos.coverage)
        }
    }
}
