import SwiftUI
@preconcurrency import MapKit

/// The same MapKit canvas as the ZIP inspector, painted with the public listing reader's current grain.
enum ListingBoundaries {
    // Census static geometry is independent of listing data. A cold national paint need only decode 56 features.
    static let states = Task.detached(priority: .userInitiated) { () -> [MKOverlay] in
        let shapes = CountyChoropleth.Coordinator.parseOverlays(resource: "us-listing-states")
        for case let shape as MKShape in shapes {
            shape.title = shape.title.flatMap { MapListingQuery.codeByFIPS[$0] }
        }
        return shapes
    }
    /// MapKit's raw multipolygon rectangle covers the entire world for the Aleutian Islands.
    /// Join components across the date line before fitting or labeling island jurisdictions.
    static func focusRect(_ area: MKOverlay) -> MKMapRect {
        let rect = area.boundingMapRect
        let width = MKMapRect.world.width
        guard rect.width > width / 2, let islands = area as? MKMultiPolygon else { return rect }
        let wrapped = islands.polygons.reduce(MKMapRect.null) { bounds, polygon in
            var part = polygon.boundingMapRect
            if part.midX > width / 2 { part.origin.x -= width }
            return bounds.union(part)
        }
        return wrapped.width < rect.width ? wrapped : rect
    }

    static let counties = Task.detached(priority: .userInitiated) { () -> [String: [MKOverlay]] in
        Dictionary(grouping: CountyChoropleth.Coordinator.parseOverlays()) {
            MapListingQuery.codeByFIPS[String((($0 as? MKShape)?.title ?? "").prefix(2))] ?? ""
        }
    }
}

@MainActor final class ListingMapResults: ObservableObject {
    struct Request: Hashable {
        let query: MapListingQuery
        let offset, limit, revision: Int
        let viewer: String?
    }
    @Published private(set) var displayed: MapListingQuery?
    @Published private(set) var page: MapListingPage?
    @Published private(set) var vehicles: [MapListingPage.Vehicle] = []
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    @Published private(set) var historyIssue: String?
    @Published private(set) var historyCoverage: String?
    @Published private(set) var needsFirstPage = false
    @Published private(set) var viewer: String?
    private(set) var qualifiedOpenIDs: [UUID]?
    private struct NationalSummary: Codable {
        var at: Date
        var total: Int
        var coarseCount: Int?
        var areas: [MapListingPage.Area]
        var asOf: String?
    }
    private static let nationalKey = "map.publicListingStateCounts.v1"

    private static var nationalRead: Task<MapListingPage, Error>?
    private static var latestNational: (date: Date, page: MapListingPage)?
    private static var preparedThisLaunch = false

    private static var storedNational: NationalSummary? {
        guard let data = UserDefaults.standard.data(forKey: nationalKey),
              let stored = try? JSONDecoder().decode(NationalSummary.self, from: data),
              Date().timeIntervalSince(stored.at) < 86400 else { return nil }
        return stored
    }

    private static var recentNational: MapListingPage? {
        guard let latestNational, Date().timeIntervalSince(latestNational.date) < 60 else { return nil }
        return latestNational.page
    }

    /// Explore warms only the public national count on first use. A tap during the request joins the same read.
    static func prepareFirstMapVisit() async {
        guard !preparedThisLaunch, storedNational == nil, recentNational == nil else { return }
        preparedThisLaunch = true
        _ = try? await nationalAggregate(allowRecent: true)
    }

    private static func nationalAggregate(allowRecent: Bool) async throws -> MapListingPage {
        if allowRecent, let recentNational { return recentNational }
        if let nationalRead { return try await nationalRead.value }
        let read = Task { try await MapListingPage.read(.init(), offset: 0, limit: 0) }
        nationalRead = read
        defer { nationalRead = nil }
        let page = try await read.value
        if page.coverage_ready, page.area_level == "state", page.total >= 0, page.coarse_count >= 0 {
            latestNational = (Date(), page)
        }
        return page
    }

    init() {
        if let recent = Self.recentNational {
            displayed = MapListingQuery(); page = recent
            return
        }
        guard let stored = Self.storedNational else { return }
        displayed = MapListingQuery()
        let coarseCount = stored.coarseCount ?? max(0, stored.total - stored.areas.reduce(0) { $0 + $1.count })
        page = MapListingPage(total: stored.total, coarse_count: coarseCount, area_level: "state", areas: stored.areas,
                              vehicles: [], next_offset: nil, coverage_ready: true, as_of: stored.asOf)
    }
    private var cache: [MapListingQuery: (date: Date, page: MapListingPage, rowsLoaded: Bool)] = [:]

    func load(_ request: Request) async {
        let query = request.query
        if displayed != query || viewer != request.viewer || query.requestedViewPeriod != nil && request.offset == 0 {
            displayed = query; viewer = request.viewer
            vehicles = []; page = nil; qualifiedOpenIDs = nil
        }
        loading = true; failed = false; historyIssue = nil; historyCoverage = nil; needsFirstPage = false
        if query.requestedViewPeriod == nil, request.offset == 0, request.revision == 0,
           let cached = cache[query], Date().timeIntervalSince(cached.date) < 60,
           request.limit == 0 || cached.rowsLoaded {
            page = cached.page; vehicles = cached.page.vehicles; loading = false
            return
        }
        do {
            var opened: [UUID]?
            if let period = query.requestedViewPeriod {
                let history = try await MapListingPage.openedVehicles(period, viewer: request.viewer)
                try Task.checkCancellation()
                opened = history.ids; historyCoverage = history.coverage
            }
            try Task.checkCancellation()
            let result: MapListingPage
            if query == MapListingQuery(), request.offset == 0, request.limit == 0 {
                result = try await Self.nationalAggregate(allowRecent: request.revision == 0)
            } else {
                result = try await MapListingPage.read(query, offset: request.offset, limit: request.limit, opened: opened)
            }
            try Task.checkCancellation()
            guard result.total >= 0, result.coarse_count >= 0 else { throw URLError(.cannotParseResponse) }
            if let next = result.next_offset, request.limit > 0, next <= request.offset { throw URLError(.cannotParseResponse) }
            if request.offset == 0 {
                vehicles = result.vehicles
                if cache.count >= 16 { cache = cache.filter { Date().timeIntervalSince($0.value.date) < 60 } }
                if cache.count >= 16, let oldest = cache.min(by: { $0.value.date < $1.value.date })?.key { cache[oldest] = nil }
                if opened == nil { cache[query] = (Date(), result, request.limit > 0) }
            } else {
                let previous = Set(vehicles.map(\.id))
                guard result.total == page?.total, previous.isDisjoint(with: result.vehicles.map(\.id)) else {
                    needsFirstPage = true
                    throw URLError(.cannotParseResponse)
                }
                vehicles.append(contentsOf: result.vehicles)
            }
            if query == MapListingQuery(), result.coverage_ready, result.area_level == "state" {
                let snapshot = NationalSummary(at: Date(), total: result.total, coarseCount: result.coarse_count,
                                               areas: result.areas, asOf: result.as_of)
                if let data = try? JSONEncoder().encode(snapshot) { UserDefaults.standard.set(data, forKey: Self.nationalKey) }
            }
            qualifiedOpenIDs = opened
            page = result; loading = false
        } catch {
            guard !Task.isCancelled else { return }
            loading = false; failed = true
            if let history = error as? MapListingPage.HistoryError {
                historyIssue = history == .tooBroad
                    ? "You opened more than 500 vehicles in that time. Pick a shorter one."
                    : "We can't tell which vehicles you opened. You can search by the date they were posted."
                page = nil; vehicles = []
            }
        }
    }
}

struct ListingMapView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var saveSelection: VehicleSaveSelection
    @Environment(\.openURL) private var openURL
    @AppStorage(ExploreSignalLog.uploadFlagKey) private var sharingEnabled = true
    @Binding var scope: MapListingQuery
    let submission: Int
    let showZIPActivity: (String) -> Void
    @StateObject private var results = ListingMapResults()
    @State private var sheet = false
    @State private var showPostingDates = false
    @State private var wantsRows = false
    @State private var offset = 0
    @State private var pagingScope: MapListingQuery?
    @State private var revision = 0
    @State private var geometries: [MKOverlay] = []
    @State private var labels: [ZIPAreaLabel] = []
    @State private var focus: MKMapRect?
    @State private var geometryFailed = false
    @State private var path = NavigationPath()
    @State private var detent = PresentationDetent.medium
    @State private var inspectAreas = false
    @State private var countyLabel: String?
    @State private var gestureFloor: MapListingQuery?
    @State private var gestureGeography: Geography?
    @State private var lastCamera: MKCoordinateRegion?
    @State private var cameraRevision = 0
    @State private var suggestions: MapListingSuggestions?
    @State private var suggestedFor: MapListingSuggestions.Request?
    @State private var suggestionFailed = false
    @State private var suggestionRevision = 0
    @State private var saveHost = UUID()
    @State private var bookmarkAccount: String?
    @State private var bookmarks: [UUID: Bool] = [:]
    @State private var saving: Set<UUID> = []
    @State private var bookmarkReadFailed = false
    @State private var bookmarkRevision = 0
    @State private var saveError: String?
    private struct BookmarkRead: Hashable { let account: String?; let ids: [UUID]; let revision: Int }
    private var suggestionRequest: MapListingSuggestions.Request? {
        guard sheet, let page, page.coverage_ready, page.total == 0, !results.loading, !results.failed,
              scope.state != nil || scope.zip != nil || scope.county != nil || scope.coarseOnly else { return nil }
        return .init(query: scope, viewer: request.viewer, opened: results.qualifiedOpenIDs, revision: suggestionRevision)
    }
    private var displayedSuggestions: MapListingSuggestions? {
        guard let suggestedFor, suggestedFor == suggestionRequest else { return nil }
        return suggestions
    }
    private var bookmarkRead: BookmarkRead {
        let cards = results.vehicles + (displayedSuggestions?.vehicles ?? [])
        return .init(account: session.viewerId, ids: sheet && path.isEmpty ? cards.map(\.id) : [], revision: bookmarkRevision)
    }
    private enum InspectorRoute: Hashable { case saved, timing(MapListingQuery) }
    private var page: MapListingPage? { results.displayed == scope && results.viewer == request.viewer ? results.page : nil }
    private var title: String {
        scope.county == nil || scope.zip != nil || scope.coarseOnly ? scope.geographicTitle : countyLabel ?? scope.geographicTitle
    }
    private var resultsDetent: PresentationDetent {
        scope.filtersLabel.isEmpty && scope.requestedViewPeriod == nil ? .medium : .large
    }
    private var selectedArea: String? { scope.coarseOnly ? (scope.county ?? scope.state) : scope.zip }
    private var counts: [String: Int] {
        guard let page else { return [:] }
        if let selectedArea { return [selectedArea: page.total] }
        return Dictionary(page.areas.map { ($0.key, $0.count) }, uniquingKeysWith: max)
    }
    private var request: ListingMapResults.Request {
        .init(query: scope, offset: pagingScope == scope ? offset : 0, limit: wantsRows ? 24 : 0, revision: revision,
              viewer: scope.requestedViewPeriod == nil ? nil : session.viewerId)
    }
    private struct Geography: Hashable { let state, county, zip: String?; let coarse: Bool }
    private var geography: Geography { .init(state: scope.state, county: scope.county, zip: scope.zip, coarse: scope.coarseOnly) }

    var body: some View {
        CountyChoropleth(counts: counts, geometry: geometries, focus: focus, highlighted: selectedArea, areaLabels: labels, listingGeography: true,
                         onUserCamera: { region in
                             guard !sheet else { return }
                             lastCamera = region; cameraRevision += 1
                         }) { key in
            if key == selectedArea { openSheet(); return }
            guard let area = page?.areas.first(where: { $0.key == key }) else { return }
            drill(area); openSheet()
        }
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
            if counts.count > 1 { shadingKey.padding(.trailing).padding(.bottom, 8) }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Button(action: openSheet) {
                    VStack(spacing: 1) {
                        HStack(spacing: 4) {
                            Text(title).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2)
                        }.font(.subheadline.weight(.semibold))
                        Text(countWithClock(short: true)).font(.caption2).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("\(title), \(countWithClock(short: false))")
                .accessibilityIdentifier("explore.map.listings.scope")
            }
        }
        .onAppear { if scope.zip != nil { openSheet() } }
        .onChange(of: submission) { _, _ in
            gestureFloor = nil; pagingScope = nil; offset = 0; revision = 0
            if scope.state != nil || scope.county != nil || scope.zip != nil || scope.requestedViewPeriod != nil { openSheet() }
        }
        .task(id: cameraRevision) {
            if let camera = lastCamera, cameraRevision > 0 { await followCamera(camera) }
        }
        .onChange(of: sharingEnabled) { _, enabled in
            if !enabled {
                MapOpenHistory.standard.setEnabled(false, viewer: session.viewerId, authenticated: SupabaseService.currentUserId)
            }
            if scope.requestedViewPeriod != nil { revision += 1 }
        }
        .task(id: request) { await results.load(request) }
        .task(id: geography) { await updateGeometry() }
        .task(id: page?.coverage_ready) {
            while page?.coverage_ready == false {
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                if !results.loading, !results.failed, request.offset == 0 { revision += 1 }
            }
        }
        .sheet(isPresented: $sheet) { inspector }
    }

    // The shading compares each area with the busiest one, so its key has no numbers.
    private var shadingKey: some View {
        HStack(spacing: 6) {
            Text("Fewer")
            ForEach(ZIPMapPalette.labels.indices, id: \.self) { bin in
                Rectangle().fill(Color(uiColor: ZIPMapPalette.color(bin: bin))).frame(width: 12, height: 12)
            }
            Text("More")
        }
        .font(.caption)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stronger color means more listed vehicles")
    }

    private var countLabel: String {
        if let page {
            if !page.coverage_ready { return page.total == 0 ? "Loading listings…" : "\(page.total.formatted()) so far" }
            return NukeDisplay.count(page.total, "listed vehicle", "listed vehicles")
        }
        return results.failed ? "We couldn't load the listings" : "Loading listings…"
    }

    private func countWithClock(short: Bool) -> String {
        guard let page else { return countLabel }
        guard let date = ProfileClock.date(page.as_of) else { return countLabel + " · date unknown" }
        if short {
            return countLabel + " · " + date.formatted(.dateTime.month(.abbreviated).day())
        }
        return countLabel + " · as of " + date.formatted(date: .abbreviated, time: .shortened)
    }

    private var inspector: some View {
        NavigationStack(path: $path) {
            List {
                if let period = scope.requestedViewPeriod {
                    Section {
                        Text(results.historyIssue ?? "Opened in Explore " + period + ". " + (results.historyCoverage ?? "Loading your history…"))
                        if session.viewerId != nil, sharingEnabled {
                            historyToggle
                            Text("This iPhone remembers the vehicles you open on the map for 30 days, up to 2,000. Turning this off erases them from this iPhone.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Use posted dates") {
                            if case .filters(let next, _) = MapListingQuery.parse("posted " + period, within: scope) { change(next) }
                        }
                    }
                }
                DisclosureGroup {
                    if session.viewerId != nil { historyToggle }
                    Button(scope.trucks ? "All vehicle types" : "Trucks") {
                        var next = scope; next.trucks.toggle(); change(next)
                    }
                    Button("Choose posting dates") { showPostingDates = true }
                        .accessibilityIdentifier("listing.choose-posting-dates")
                    Button("All posting dates") {
                        var next = scope; next.postedFrom = nil; next.postedBefore = nil; next.requestedViewPeriod = nil; change(next)
                    }
                    ForEach(["last week", "last 7 days"], id: \.self) { period in
                        Button("Posted " + period) {
                            if case .filters(let next, _) = MapListingQuery.parse("posted " + period, within: scope) { change(next) }
                        }
                    }
                } label: { Label("Listing filters", systemImage: "slider.horizontal.3") }
                if !scope.filtersLabel.isEmpty {
                    Section {
                        HStack {
                            Text(scope.filtersLabel).font(.subheadline)
                            Spacer()
                            Button("Clear") {
                                var next = MapListingQuery()
                                next.state = scope.state; next.county = scope.county; next.zip = scope.zip
                                next.coarseOnly = scope.coarseOnly
                                change(next)
                            }.buttonStyle(.borderless)
                        }
                    }
                }
                if let page, page.coverage_ready, page.total == 0, !results.failed {
                    Section(countWithClock(short: false)) {
                        Text("No listed vehicles match these filters in " + title + ".").foregroundStyle(.secondary)
                    }
                    if let wider = displayedSuggestions {
                        Section(wider.label) {
                            ForEach(wider.vehicles) { listingCard($0) }
                        }
                    } else if let suggestionRequest {
                        if suggestedFor != suggestionRequest {
                            ProgressView("Checking wider areas…")
                        } else if suggestionFailed {
                            Button("Try nearby areas again") { suggestionRevision += 1 }
                        }
                    }
                }
                if scope.state != nil || scope.zip != nil || scope.coarseOnly {
                    Button(scope.county != nil || scope.zip != nil && scope.state != nil || scope.coarseOnly ? "Broader area" : "All US states", systemImage: "arrow.up.left") {
                        var next = scope
                        if next.coarseOnly { next.coarseOnly = false }
                        else if next.zip != nil { next.zip = nil }
                        else if next.county != nil { next.county = nil }
                        else { next.state = nil }
                        change(next)
                    }
                }
                if let page {
                    if !page.areas.isEmpty || page.coarse_count > 0 && !scope.coarseOnly {
                        DisclosureGroup(isExpanded: $inspectAreas) {
                            ForEach(page.areas) { area in
                                Button { drill(area) } label: {
                                    LabeledContent(area.label, value: area.count.formatted())
                                }.accessibilityIdentifier("listing.area.\(area.key)")
                            }
                            if page.coarse_count > 0 && !scope.coarseOnly, let level = page.area_level {
                                Button {
                                    var next = scope; next.coarseOnly = true; change(next)
                                } label: {
                                    LabeledContent("\(level == "zip" ? "ZIP" : level.capitalized) unrecorded", value: page.coarse_count.formatted())
                                }
                            }
                        } label: {
                            Text(page.area_level == "state" ? "States" : page.area_level == "county" ? "Counties" : "ZIP areas")
                        }
                    }
                    if scope.requestedViewPeriod == nil {
                        NavigationLink(value: InspectorRoute.timing(scope)) { Label("Sale timing", systemImage: "calendar") }
                    }
                    if let zip = scope.zip {
                        Button("Vehicles seen in ZIP \(zip)", systemImage: "map") { sheet = false; showZIPActivity(zip) }
                    }
                    if page.total > 0 || !page.coverage_ready {
                        Section(countWithClock(short: false)) {
                            if results.vehicles.isEmpty && page.total == 0 {
                                Text("Some listings are still being added.").foregroundStyle(.secondary)
                            }
                            ForEach(results.vehicles) { listingCard($0) }
                            if let next = page.next_offset, !results.loading, !results.failed, !results.vehicles.isEmpty {
                                Button("More vehicles") { pagingScope = scope; offset = next }
                            }
                        }
                    }
                }
                if results.loading || page == nil && !results.failed { ProgressView("Loading listings…") }
                if results.failed {
                    Button(results.needsFirstPage ? "The list changed. Load it again" : "Try again", systemImage: "arrow.clockwise") {
                        if results.needsFirstPage { offset = 0; pagingScope = nil }
                        revision += 1
                    }
                }
                if geometryFailed {
                    Button("Load the map areas again", systemImage: "arrow.clockwise") { Task { await updateGeometry() } }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if session.viewerId != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink(value: InspectorRoute.saved) { Label("Saved vehicles", systemImage: "bookmark.square") }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { sheet = false } }
            }
            .navigationDestination(for: InspectorRoute.self) { route in
                switch route {
                case .saved:
                    if let account = session.viewerId { SavedVehiclesView(accountID: account).id(account) }
                case .timing(let query):
                    MapSaleTiming(query: query.parameters, openProfile: openProfile, openSource: openSource)
                }
            }
            .navigationDestination(for: UUID.self) { id in
                VehicleDetailView(vehicleId: id.uuidString.lowercased(), embedInNavigationStack: false)
                    .environment(\.vehicleListingContext, true)
            }
        }
        .task(id: bookmarkRead) { [read = bookmarkRead] in await readBookmarks(read) }
        .task(id: suggestionRequest) {
            guard let request = suggestionRequest else {
                suggestions = nil; suggestedFor = nil; suggestionFailed = false
                return
            }
            do {
                let wider = try await MapListingSuggestions.read(request)
                guard !Task.isCancelled, request == suggestionRequest else { return }
                suggestedFor = request; suggestions = wider; suggestionFailed = false
                if wider != nil, path.isEmpty { detent = .large }
            } catch {
                guard !Task.isCancelled, request == suggestionRequest else { return }
                suggestedFor = request; suggestions = nil; suggestionFailed = true
            }
        }
        .onChange(of: path.isEmpty) { _, atRoot in detent = atRoot ? resultsDetent : .large }
        .sheet(isPresented: $showPostingDates) {
            MapDateWindowPicker(window: Binding(get: {
                MapObservationWindow(start: ProfileClock.date(scope.postedFrom), end: ProfileClock.date(scope.postedBefore))
            }, set: { window in
                var next = scope
                next.postedFrom = window.start?.ISO8601Format()
                next.postedBefore = window.end?.ISO8601Format()
                next.requestedViewPeriod = nil
                change(next)
            }), earliest: nil, latest: nil, undatedRecords: nil, clock: .sellerPosted)
        }
        .modifier(VehicleSaveHost(id: saveHost))
        .alert("Couldn’t confirm the bookmark", isPresented: Binding(get: { saveError == session.viewerId && saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK") { saveError = nil }
        } message: { Text("Check the bookmark on this card and retry if needed.") }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.automatic)
    }

    private var historyToggle: some View {
        Toggle("Remember map opens on this iPhone", isOn: Binding(get: {
            MapOpenHistory.standard.enabled(viewer: session.viewerId, authenticated: SupabaseService.currentUserId)
        }, set: { enabled in
            MapOpenHistory.standard.setEnabled(enabled, viewer: session.viewerId, authenticated: SupabaseService.currentUserId)
            revision += 1
        })).disabled(!sharingEnabled)
    }

    private func remember(_ kind: MapOpenHistory.Kind, _ vehicle: UUID, viewer: String?, at: Date? = nil) {
        MapOpenHistory.standard.record(kind, vehicle: vehicle, viewer: viewer, authenticated: SupabaseService.currentUserId,
                                       sharing: ExploreSignalLog.uploadEnabled(), at: at)
    }

    private func openProfile(_ id: UUID) {
        remember(.profile, id, viewer: session.viewerId)
        path.append(id)
    }

    private func openSource(_ id: UUID, _ url: URL) {
        let viewer = sharingEnabled && MapOpenHistory.standard.enabled(viewer: session.viewerId, authenticated: SupabaseService.currentUserId)
            ? session.viewerId : nil
        let openedAt = Date()
        openURL(url) { accepted in
            if accepted { remember(.originalListing, id, viewer: viewer, at: openedAt) }
        }
    }

    private func listingCard(_ vehicle: MapListingPage.Vehicle) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                openProfile(vehicle.id)
            } label: {
                NukeVehicleCard(size: .tile, photoURL: NukeImage.thumb(vehicle.primary_image_url, width: 640), maxPixel: 640,
                                name: vehicle.title, year: vehicle.year, make: vehicle.make,
                                price: NukeCardPrice("Asking", vehicle.asking_price), expandsIdentity: true) {
                    if let place = vehicle.location {
                        Text(place).font(.caption)
                    }
                    if let source = vehicle.source {
                        Text(source.replacingOccurrences(of: "_", with: " ").capitalized).font(.caption)
                    }
                    if let date = vehicle.posted_at.flatMap(AuctionLocationClock.day) {
                        Text("Posted \(AuctionLocationClock.label(date)) UTC").font(.caption)
                    } else {
                        Text("Posting date unrecorded").font(.caption)
                    }
                }
            }.buttonStyle(.plain).accessibilityHint("Open vehicle profile").accessibilityIdentifier("listing.vehicle.\(vehicle.id.uuidString.lowercased())")
            HStack {
                if let url = vehicle.link {
                    Button {
                        openSource(vehicle.id, url)
                    } label: { Label("Original listing", systemImage: "arrow.up.right.square") }
                    .accessibilityIdentifier("listing.source.\(vehicle.id.uuidString.lowercased())")
                }
                Spacer()
                saveButton(vehicle)
            }
            .font(.subheadline).buttonStyle(.borderless)
        }
    }

    @ViewBuilder private func saveButton(_ vehicle: MapListingPage.Vehicle) -> some View {
        if let account = session.viewerId {
            if let saved = bookmarkAccount == account ? bookmarks[vehicle.id] : nil {
                Button(saved ? "Saved" : "Save", systemImage: saved ? "bookmark.fill" : "bookmark") {
                    Task { await setBookmark(!saved, vehicle: vehicle.id, account: account) }
                }.disabled(saving.contains(vehicle.id))
                .accessibilityLabel(saved ? "Unsave \(vehicle.title)" : "Save \(vehicle.title)")
                .accessibilityIdentifier("listing.bookmark.\(vehicle.id.uuidString.lowercased())")
            } else if bookmarkReadFailed {
                Button("Try again") { bookmarkRevision += 1 }
            } else { ProgressView().accessibilityLabel("Reading bookmark") }
        } else {
            Button("Save", systemImage: "bookmark") {
                saveSelection.select(vehicle.id, title: vehicle.title, viewer: nil, host: saveHost)
            }.accessibilityIdentifier("listing.bookmark.\(vehicle.id.uuidString.lowercased())")
        }
    }

    @MainActor private func readBookmarks(_ request: BookmarkRead) async {
        guard !Task.isCancelled, request == bookmarkRead else { return }
        if request.account != bookmarkAccount { bookmarks = [:]; saving = []; saveError = nil; bookmarkAccount = request.account }
        bookmarkReadFailed = false
        guard let account = request.account, !request.ids.isEmpty else { return }
        do {
            let saved = try await VehicleSaves.savedIDs(request.ids, accountID: account)
            guard !Task.isCancelled, request == bookmarkRead else { return }
            for id in request.ids where !saving.contains(id) { bookmarks[id] = saved.contains(id) }
        } catch {
            guard !Task.isCancelled, request == bookmarkRead else { return }
            for id in request.ids where !saving.contains(id) { bookmarks.removeValue(forKey: id) }
            bookmarkReadFailed = true
        }
    }

    @MainActor private func setBookmark(_ value: Bool, vehicle: UUID, account: String) async {
        guard session.viewerId == account, bookmarkAccount == account, saving.insert(vehicle).inserted else { return }
        defer { if bookmarkAccount == account { saving.remove(vehicle) } }
        do {
            try await VehicleSaves.set(value, vehicleID: vehicle, accountID: account)
            guard session.viewerId == account, bookmarkAccount == account else { return }
            bookmarks[vehicle] = value
        } catch {
            guard session.viewerId == account, bookmarkAccount == account else { return }
            bookmarks.removeValue(forKey: vehicle); saveError = account
        }
        bookmarkRevision += 1
    }

    private func openSheet() {
        wantsRows = true; inspectAreas = scope.state == nil; path = NavigationPath(); detent = resultsDetent; sheet = true
    }

    private func change(_ next: MapListingQuery) {
        gestureFloor = nil; gestureGeography = nil
        offset = 0; pagingScope = nil; revision = 0; inspectAreas = next.state == nil; scope = next
    }

    private func drill(_ area: MapListingPage.Area) {
        var next = scope
        switch page?.area_level {
        case "state": next.state = area.key; countyLabel = nil
        case "county": next.county = area.key; countyLabel = area.label
        case "zip": next.zip = area.key
        default: return
        }
        change(next)
    }

    /// Auto-drill only within the place explicitly selected in search. A pan never moves
    /// the camera programmatically; zooming back out recovers that original scope.
    private func followCamera(_ camera: MKCoordinateRegion) async {
        let floor = gestureFloor ?? scope
        guard !sheet, floor.zip == nil, !floor.coarseOnly else { return }
        let states = await ListingBoundaries.states.value
        let span = camera.span.longitudeDelta
        let center = MKMapPoint(camera.center)
        let next = await Task.detached(priority: .userInitiated) { () -> MapListingQuery in
            var next = floor
            if span < 14, next.state == nil {
                next.state = states.first { CountyChoropleth.Coordinator.contains($0, center) }.flatMap { ($0 as? MKShape)?.title }
            }
            if span < 2, next.county == nil, let code = next.state {
                let counties = await ListingBoundaries.counties.value
                next.county = counties[code]?.first { CountyChoropleth.Coordinator.contains($0, center) }.flatMap { ($0 as? MKShape)?.title }
            }
            return next
        }.value
        guard !Task.isCancelled, !sheet, next != scope else { return }
        gestureFloor = floor; countyLabel = nil
        gestureGeography = .init(state: next.state, county: next.county, zip: next.zip, coarse: next.coarseOnly)
        wantsRows = false
        offset = 0; pagingScope = nil; revision = 0; scope = next
    }

    private func updateGeometry() async {
        let snapshot = scope
        let states = await ListingBoundaries.states.value
        guard !Task.isCancelled else { return }
        geometryFailed = false
        var shapes: [MKOverlay]
        var marks: [ZIPAreaLabel]
        var selection = states.first { ($0 as? MKShape)?.title == snapshot.state }
        if snapshot.coarseOnly, let county = snapshot.county {
            let counties = await ListingBoundaries.counties.value
            guard !Task.isCancelled else { return }
            let state = MapListingQuery.codeByFIPS[String(county.prefix(2))]
            selection = state.flatMap { counties[$0]?.first { ($0 as? MKShape)?.title == county } }
            geometryFailed = selection == nil
            shapes = selection.map { [$0] } ?? []
        } else if snapshot.state == nil && snapshot.zip == nil {
            shapes = states
        } else if let county = snapshot.county ?? snapshot.zip.flatMap({ CountyEvidenceSummary.zipCounties[$0] }) {
            do {
                let boundary = try await Task.detached { try CountyZIPGeometry.county(county) }.value
                selection = boundary.outline.first
                let areas = try await boundary.areas(fips: county)
                try Task.checkCancellation()
                shapes = areas.overlays
            } catch {
                guard !Task.isCancelled else { return }
                shapes = []; geometryFailed = true
            }
        } else {
            let counties = await ListingBoundaries.counties.value
            guard !Task.isCancelled else { return }
            shapes = counties[snapshot.state ?? ""] ?? []
        }
        marks = shapes.compactMap { area in
            guard let key = (area as? MKShape)?.title else { return nil }
            let rect = ListingBoundaries.focusRect(area)
            return ZIPAreaLabel(zip: key, coordinate: MKMapPoint(x: rect.midX, y: rect.midY).coordinate)
        }
        let selectedZIP = snapshot.zip.flatMap { zip in shapes.first { ($0 as? MKShape)?.title == zip } }
        if geography != gestureGeography {
            focus = (selectedZIP ?? selection).map(ListingBoundaries.focusRect) ?? Self.nationalRect
        }
        if snapshot.coarseOnly || snapshot.zip != nil {
            let selected = snapshot.coarseOnly ? selection : selectedZIP
            shapes = selected.map { [$0] } ?? []
            marks = []
        }
        geometries = shapes; labels = marks
    }

    private static let nationalRect: MKMapRect = {
        let nw = MKMapPoint(CLLocationCoordinate2D(latitude: 49.8, longitude: -126))
        let se = MKMapPoint(CLLocationCoordinate2D(latitude: 24, longitude: -66))
        return MKMapRect(x: nw.x, y: nw.y, width: se.x - nw.x, height: se.y - nw.y)
    }()
}
