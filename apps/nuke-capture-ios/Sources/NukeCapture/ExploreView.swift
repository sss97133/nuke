// Cars owns the trading cards, public search and a map of recorded listings.
// A map push keeps its own location query and leaves the search and card stack intact.
import SwiftUI

/// A clean year-make-model the search resolved to — the push target for the
/// COHORT entry. Hashable so it rides a second .navigationDestination on the same
/// stack that pushes individual vehicles. Built ONLY from an unambiguous parse
/// (see detectCohort) or the dominant make+model in the results (dominantCohort).
struct CohortTarget: Hashable {
    let year: Int
    let make: String
    let model: String
    /// "1966 Ford Mustang" — the row label.
    var label: String { "\(year) \(make) \(model)" }
}

/// Only bring a term to the map when it can represent the whole question.
/// Never strip a model, auction scope or posted date to manufacture a match.
struct CarMapRoute: Hashable {
    let filters: MapListingQuery
    let zip: String?

    init() {
        filters = MapListingQuery()
        zip = nil
    }

    init?(query: String, scope: VehicleSearchScope) {
        guard scope == .all else { return nil }
        if let postal = CountyLocationRow.zip(query) {
            filters = MapListingQuery()
            zip = postal
        } else if case .filters(let match, _) = MapListingQuery.parse(query, within: .init()),
                  match.requestedViewPeriod == nil {
            filters = match
            zip = nil
        } else {
            return nil
        }
    }
}

struct ExploreView: View {
    @State private var path: NavigationPath = {
        var path = NavigationPath()
        #if DEBUG
        if ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_MODE"] == "map" { path.append(CarMapRoute()) }
        #endif
        return path
    }()

    var body: some View {
        NavigationStack(path: $path) {
            CarBrowser()
                .navigationDestination(for: CarMapRoute.self) { route in CarBrowser(map: route) }
                .navigationDestination(for: VehicleHeaderRow.self) { row in
                    VehicleDetailView(vehicleId: row.id.uuidString.lowercased(), embedInNavigationStack: false)
                        .environment(\.vehicleListingContext, true)
                }
                .navigationDestination(for: CohortTarget.self) { target in
                    CohortTerminalView(make: target.make, model: target.model, year: target.year)
                }
                .hostsVehicleFieldPages()
                .task { ExploreDebugOrientation.apply() }
                .task(priority: .utility) { await ListingMapResults.prepareFirstMapVisit() }
        }
    }
}

private struct CarBrowser: View {
    let isMap: Bool
    @State private var query: String

    init(map: CarMapRoute? = nil) {
        isMap = map != nil
        var term = map?.zip ?? ""
        #if DEBUG
        if let q = ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_QUERY"], !q.isEmpty { term = q }
        #endif
        _query = State(initialValue: term)
        _mapListingScope = State(initialValue: map?.filters ?? MapListingQuery())
    }

    /// Year / make / model chips in the search bar, and the bar's scope (All, For Sale, Sold, Auctions).
    @State private var searchTokens: [VehicleSearchToken] = []
    @State private var searchScope: VehicleSearchScope = .all
    /// The door's hit for each listed vehicle (price, platform, body) for the list rows.
    @State private var hitsByID: [UUID: UniversalSearchHit] = [:]
    @State private var mapZIP: String?
    @State private var mapListingScope = MapListingQuery()
    @State private var mapListingSubmission = 0
    @State private var mapSearchPresented = false
    @State private var allAreas = false
    @State private var results: [VehicleHeaderRow] = []
    @State private var searchError = false   // a failed search ≠ "no matches"
    @State private var searchFailureText: String?
    @State private var searched = false
    @State private var searchRequests = ReadRequestGuard()
    @State private var completedScope: VehicleSearchScope?
    /// Browse rolls its bars away while the person scrolls down the cards and brings them back on the way up
    /// (ExploreFeedView reports the direction through `exploreChromeHidden`).
    @State private var chromeHidden = false
    /// The rail stands beside Browse's cards on a wide screen (not in a system column) and holds search and the
    /// filter, so the top bar has nothing left to carry (owner, 2026-12-04: "those controls aint need to be ther").
    @State private var barInRail = false
    @State private var searchPresented = false
    /// Bumped by the rail's filter button; Browse opens its filter sheet on each change.
    @State private var tuneRequests = 0
    @Environment(\.dynamicTypeSize) private var resultTypeSize

    private var effectiveQuery: String { VehicleSearchToken.query(tokens: searchTokens, text: query) }

    private var isSearching: Bool { (!isMap || allAreas) && effectiveQuery.count >= 2 }

    /// The cohort the query resolves to. FIRST the strict explicit parse (a leading
    /// 4-digit year + make + model). Failing that — so "mustang" / "k5 blazer" /
    /// "ford mustang" no longer DEAD-END in the photo grid (the buried-instrument
    /// defect) — DERIVE it from the search results: the dominant make+model among the
    /// matched rows, year taken from those same rows. Grounded in real data, never a
    /// guess. When non-nil, a COHORT TERMINAL row leads the results.
    private var cohort: CohortTarget? {
        if let strict = Self.detectCohort(effectiveQuery) { return strict }
        guard effectiveQuery.count >= 2, !results.isEmpty else { return nil }
        return Self.dominantCohort(in: results)
    }

    /// Derive a cohort from search results when the user didn't type a clean YMM:
    /// the most-common make+model pair (require ≥2 hits so we never guess off a
    /// single row), with the year = the MODE year among that pair's rows. This
    /// un-buries CohortTerminalView for natural queries without inventing data.
    static func dominantCohort(in rows: [VehicleHeaderRow]) -> CohortTarget? {
        struct Acc { var make: String; var model: String; var years: [Int] }
        var groups: [String: Acc] = [:]
        for r in rows {
            guard let mk = r.make?.trimmingCharacters(in: .whitespaces), !mk.isEmpty,
                  let md = r.model?.trimmingCharacters(in: .whitespaces), !md.isEmpty else { continue }
            let key = (mk + "|" + md).lowercased()
            var acc = groups[key] ?? Acc(make: mk, model: md, years: [])
            if let y = r.year, y > 1885 { acc.years.append(y) }
            groups[key] = acc
        }
        guard let top = groups.values.max(by: { $0.years.count < $1.years.count }),
              top.years.count >= 2 else { return nil }
        let modeYear = top.years.reduce(into: [Int: Int]()) { $0[$1, default: 0] += 1 }
            .max(by: { $0.value < $1.value })!.key
        return CohortTarget(year: modeYear, make: titleCase(top.make), model: titleCase(top.model))
    }

    /// Parse a clean year-make-model out of the search term, or nil. STRICT: the
    /// first token must be a valid 4-digit year, then at least two more tokens (a
    /// make + a model remainder). "1966 ford mustang" → (1966, "Ford", "Mustang");
    /// "mustang" / "ford mustang" / "1966 ford" → nil (no clean YMM to resolve).
    static func detectCohort(_ raw: String) -> CohortTarget? {
        let tokens = raw.trimmingCharacters(in: .whitespaces)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard tokens.count >= 3 else { return nil }            // need year + make + model
        let yearTok = tokens[0]
        guard yearTok.count == 4, let year = Int(yearTok) else { return nil }
        // Calendar year ceiling: next model year is valid (e.g. 2027 in late 2026).
        let nextYear = (Calendar.current.component(.year, from: Date())) + 1
        guard year > 1885, year <= nextYear else { return nil }
        let make = tokens[1]
        let model = tokens[2...].joined(separator: " ")
        guard !make.isEmpty, !model.isEmpty else { return nil }
        return CohortTarget(year: year, make: titleCase(make), model: titleCase(model))
    }

    /// Title-case each word ("ford" → "Ford", "model t" → "Model T"). Leaves
    /// already-uppercase tokens (e.g. "GT350") intact rather than lowercasing them.
    private static func titleCase(_ s: String) -> String {
        s.split(separator: " ").map { word -> String in
            let str = String(word)
            if str == str.uppercased() { return str }          // GT350, K-code stay as typed
            return str.prefix(1).uppercased() + str.dropFirst().lowercased()
        }.joined(separator: " ")
    }

    /// Detects whether a query looks like a vehicle search (make, model, body style, year)
    /// rather than a person/organization name. Used to hide actor results when searching
    /// for vehicles — "Mustang" wants cars, not BaT usernames like "MustangEd69".
    private static func looksLikeVehicleQuery(_ query: String) -> Bool {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return false }

        // Year patterns: 4-digit year or 'XX (decade shorthand)
        if q.range(of: #"^(19|20)\d{2}$"#, options: .regularExpression) != nil { return true }
        if q.range(of: #"'\d{2}"#, options: .regularExpression) != nil { return true }

        // Common makes (case-insensitive)
        let makes: Set<String> = [
            "ford", "chevy", "chevrolet", "dodge", "chrysler", "plymouth", "pontiac", "buick",
            "oldsmobile", "olds", "cadillac", "lincoln", "mercury", "gmc", "jeep", "amc",
            "porsche", "ferrari", "lamborghini", "maserati", "alfa", "fiat", "lancia",
            "bmw", "mercedes", "benz", "audi", "volkswagen", "vw", "volvo", "saab",
            "jaguar", "aston", "bentley", "rolls", "lotus", "triumph", "mg", "austin", "rover",
            "toyota", "honda", "nissan", "datsun", "mazda", "subaru", "mitsubishi", "lexus", "acura",
            "tesla", "rivian", "lucid", "hyundai", "kia", "genesis"
        ]

        // Iconic models that double as names or common words
        let models: Set<String> = [
            "mustang", "camaro", "corvette", "firebird", "challenger", "charger", "cuda", "barracuda",
            "impala", "chevelle", "nova", "malibu", "el camino", "monte carlo", "c10", "k5",
            "bronco", "f100", "f150", "f250", "f350", "ranger", "raptor", "lightning", "thunderbird",
            "911", "356", "944", "928", "cayenne", "boxster", "cayman", "panamera", "taycan",
            "gtr", "gt40", "gt350", "gt500", "boss", "shelby", "cobra", "mach 1", "bullitt",
            "supra", "nsx", "rx7", "skyline", "miata", "mx5", "240z", "280z", "300zx", "370z",
            "m3", "m5", "m6", "e30", "e36", "e46", "e92", "f80", "s2000", "type r", "sti", "wrx",
            "gallardo", "huracan", "aventador", "countach", "diablo", "murcielago",
            "f40", "f50", "enzo", "laferrari", "testarossa", "308", "328", "458", "488", "812",
            "ghibli", "quattroporte", "mc12", "granturismo",
            "db5", "db9", "vantage", "vanquish", "dbs",
            "continental", "phantom", "ghost", "wraith", "cullinan",
            "elise", "exige", "evora", "esprit",
            "tr6", "spitfire", "herald", "gt6",
            "model s", "model 3", "model x", "model y", "roadster", "cybertruck",
            "wrangler", "cj5", "cj7", "willys", "scrambler", "gladiator", "cherokee", "grand cherokee"
        ]

        // Body styles and vehicle terms
        let vehicleTerms: Set<String> = [
            "coupe", "sedan", "convertible", "roadster", "wagon", "hatchback", "fastback",
            "pickup", "truck", "suv", "crossover", "van", "minivan", "bus",
            "hardtop", "softtop", "targa", "spyder", "spider", "cabriolet", "drophead",
            "4x4", "4wd", "awd", "rwd", "fwd",
            "v8", "v6", "v10", "v12", "inline", "flat", "boxer", "turbo", "supercharged",
            "manual", "stick", "auto", "automatic", "cvt", "dct", "pdk",
            "restomod", "resto", "patina", "barn find", "survivor", "numbers matching",
            "classic", "vintage", "antique", "muscle", "pony", "sports car", "supercar", "hypercar"
        ]

        // Check for any matching token
        let tokens = q.split(whereSeparator: { $0.isWhitespace || $0 == "-" }).map(String.init)
        for token in tokens {
            if makes.contains(token) { return true }
            if models.contains(token) { return true }
            if vehicleTerms.contains(token) { return true }
        }

        // Also check multi-word matches
        if models.contains(q) { return true }
        if vehicleTerms.contains(q) { return true }

        // Numeric model names (911, 944, 356, etc.)
        if let num = Int(q), num >= 100 && num < 1000 { return true }

        return false
    }

    var body: some View {
        Group {
            if isMap {
                mapLanding
                    .navigationTitle("Map")
                    .navigationBarTitleDisplayMode(.inline)
                    .searchable(text: Binding(get: { query }, set: { text in
                        // Closing the system field must not clear a submitted ZIP.
                        if mapSearchPresented { query = text }
                    }), isPresented: $mapSearchPresented, placement: .toolbar, prompt: "State, ZIP or vehicle")
                    .onSubmit(of: .search) { submitMapSearch() }
                    .searchToolbarBehavior(.minimize)
                    .searchPresentationToolbarBehavior(.avoidHidingContent)
                    .toolbarBackgroundVisibility(.hidden, for: .navigationBar, .tabBar)
            } else {
                cards
            }
        }
        .onChange(of: query) { _, value in
            if value.isEmpty || (isMap && CountyLocationRow.zip(value) != nil) { allAreas = false }
        }
        .task(id: isSearching ? effectiveQuery + "\u{1F}" + searchScope.rawValue : "") {
            let term = effectiveQuery
            // A tab switch or a push must not throw away already paged results.
            if isSearching && searchMeta?.query == term && completedScope == searchScope { return }
            let request = beginSearch()
            guard isSearching else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, searchRequests.isCurrent(request) else { return }
            await search(term, request: request)
        }
    }

    private var cards: some View {
        GeometryReader { geometry in
            Group {
                if isSearching { searchResults } else { browse }
            }
            .toolbar {
                OrbSocketItem()
                if !usesSideRail(geometry) || isSearching {
                    if inSystemColumn(geometry) {
                        ToolbarItem(placement: .topBarTrailing) { mapLink.labelStyle(.iconOnly) }
                    } else {
                        ToolbarItem(placement: .topBarLeading) { mapLink.labelStyle(.titleAndIcon) }
                    }
                }
                DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
            }
        }
        .navigationTitle("Cars")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, tokens: $searchTokens, isPresented: $searchPresented, placement: .toolbar,
                    prompt: Text("Year, make or model")) { token in
            Label(token.text, systemImage: token.symbol)
        }
        .searchSuggestions {
            ForEach(VehicleSearchToken.suggestions(text: query, tokens: searchTokens, rows: results)) { token in
                Label(token.text, systemImage: token.symbol).searchCompletion(token)
            }
        }
        .searchScopes($searchScope, activation: .onSearchPresentation) {
            ForEach(VehicleSearchScope.allCases) { scope in Text(scope.title).tag(scope) }
        }
        .searchToolbarBehavior(.minimize)
        .toolbarVisibility((chromeHidden || barInRail) && !isSearching && !searchPresented ? .hidden : .visible,
                           for: .navigationBar)
        .toolbarVisibility(chromeHidden && !isSearching ? .hidden : .visible, for: .tabBar)
        .onChange(of: isSearching) { _, _ in chromeHidden = false }
        .onChange(of: Orb.shared.find, initial: true) { _, words in
            guard !isMap, let words else { return }
            Orb.shared.find = nil; searchTokens = []; searchScope = .all; query = words
        }
    }

    private var mapLink: some View {
        NavigationLink(value: CarMapRoute()) {
            Label("Map", systemImage: "map")
        }
        .accessibilityIdentifier("cars.map")
    }

    private func submitMapSearch() {
        mapSearchPresented = false
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        if CountyLocationRow.zip(term) != nil && (mapZIP != nil || mapListingScope == MapListingQuery()) { return }
        switch MapListingQuery.parse(term, within: mapListingScope) {
        case .filters(let filters, let namesPlace) where mapZIP == nil || namesPlace:
            allAreas = false; mapZIP = nil; mapListingScope = filters; mapListingSubmission += 1
        default:
            // A selected ZIP retains its original source-qualified vehicle search.
            if mapZIP == nil { allAreas = true }
        }
    }

    private var mapLanding: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                MarketMapView(query: $query, selectedZIP: $mapZIP, searchingArea: !allAreas,
                              searchAll: { allAreas = true }, listingScope: $mapListingScope,
                              listingSubmission: mapListingSubmission)
                    .environment(\.exploreHasSideRail, usesSideRail(geometry) && geometry.size.width > geometry.size.height)
                    .accessibilityHidden(isSearching)
                if isSearching {
                    VStack(alignment: .leading, spacing: 0) {
                        if let mapZIP {
                            Button { allAreas = false } label: {
                                Label("Back to ZIP \(mapZIP)", systemImage: "chevron.backward")
                            }
                            .buttonStyle(.glass).padding(.horizontal, NukeSpace.lg)
                        }
                        searchResults
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                }
            }
            .toolbar { DefaultToolbarItem(kind: .search, placement: .topBarTrailing) }
        }
    }

    /// The system leaves a trailing column for the status items (iPhone on its side, the iPhone Duo).
    private func inSystemColumn(_ geometry: GeometryProxy) -> Bool { geometry.safeAreaInsets.trailing >= 54 }

    private func railButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .foregroundStyle(.secondary)
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier("explore.rail." + title)
    }

    // On wide screens the controls sit beside the cards. Leave the system
    // column to the system so the map button never collides with the tab bar.
    private func usesSideRail(_ geometry: GeometryProxy) -> Bool {
        !resultTypeSize.isAccessibilitySize && geometry.size.width >= 600 && !inSystemColumn(geometry)
    }

    private var browse: some View {
        GeometryReader { geometry in
            let rail = usesSideRail(geometry)
            HStack(spacing: 0) {
                ExploreFeedView()
                    .environment(\.exploreHasSideRail, rail)
                    .environment(\.exploreSearch) { term in query = term }
                    .environment(\.exploreChromeHidden, Binding(get: { chromeHidden }, set: { hidden in
                        guard hidden != chromeHidden else { return }
                        withAnimation(ExploreGlassMotion.curve) { chromeHidden = hidden }
                    }))
                    .environment(\.exploreTuneRequests, tuneRequests)
                if rail {
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            mapLink.labelStyle(.iconOnly).frame(width: 44, height: 44)
                            railButton("Search", "magnifyingglass") { searchPresented = true }
                            railButton("Tune Browse", "line.3.horizontal.decrease") { tuneRequests += 1 }
                        }.padding(3)
                    }
                    .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                    .frame(width: 50, height: min(geometry.size.height, 140))
                    .glassEffect(.regular, in: .capsule) // glass-control: Explore side bar
                    .padding(.horizontal, 4)
                }
            }
            .onChange(of: rail, initial: true) { _, now in barInRail = now }
        }
    }

    // ─── SEARCH — a standard list in the door's relevance order (no re-sort on the phone) ───
    @ViewBuilder private var searchResults: some View {
        if searched && searchError && results.isEmpty {
            NukeEmptyState(icon: "wifi.exclamationmark", title: "We couldn't search",
                           message: "Check your connection, then try again.",
                           actionTitle: "Try again") {
                Task { await search(effectiveQuery) }
            }
        } else if !searched && results.isEmpty && cohort == nil {
            // Debounce in flight — a labeled stage, never a premature "No matches".
            NukeTileGridSkeleton(message: "Looking for cars…")
        } else if results.isEmpty && actorHits.isEmpty && cohort == nil {
            NukeEmptyState(icon: "magnifyingglass", title: "No matches",
                           message: searchScope == .all
                               ? "Try a different make, model or year."
                               : "Nothing \(searchScope.title.lowercased()) matches. Try All.",
                           actionTitle: searchScope == .all ? nil : "Search all") { searchScope = .all }
        } else {
            ScrollViewReader { proxy in
                List {
                    if !isMap, let route = CarMapRoute(query: effectiveQuery, scope: searchScope) {
                        NavigationLink(value: route) {
                            Label("Map recorded listings", systemImage: "map")
                        }
                        .accessibilityIdentifier("cars.showOnMap")
                    }
                    // COHORT entry leads the results — pushes CohortTerminalView.
                    if let c = cohort {
                        Section {
                            NavigationLink(value: c) { cohortRow(c) }
                                .listRowInsets(EdgeInsets(top: NukeSpace.xs, leading: NukeSpace.lg, bottom: NukeSpace.xs, trailing: NukeSpace.lg))
                                .listRowSeparator(.hidden)
                        }
                    }
                    if !searched && results.isEmpty {
                        ProgressView("Looking for cars…")
                            .frame(maxWidth: .infinity, minHeight: 78)
                            .listRowSeparator(.hidden)
                    } else if searched && results.isEmpty && actorHits.isEmpty {
                        Text("No individual cars matched this search.").foregroundStyle(.secondary)
                            .listRowSeparator(.hidden)
                    }
                    if !actorHits.isEmpty {
                        Section("People and organizations") {
                            ForEach(actorHits) { hit in
                                if let route = hit.actorRoute {
                                    NavigationLink { ActorProfileView(route: route) } label: {
                                        actorRow(hit, icon: route.kind == "identity" ? "person.crop.circle" : "building.2")
                                    }
                                } else {
                                    NavigationLink { ProfileView(userId: hit.id.lowercased(), isOwn: false) } label: { actorRow(hit, icon: "person") }
                                }
                            }
                        }
                    }
                    Section {
                        ForEach(results) { v in
                            NavigationLink(value: v) { SearchResultListRow(vehicle: v, hit: hitsByID[v.id]) }
                        }
                    } header: {
                        if let meta = searchMeta, !results.isEmpty {
                            Text(allAreas ? "All areas · " + meta.plainSentence : meta.plainSentence)
                        }
                    } footer: {
                        // The foot of the walk, as the web's search page ends it: the door's next page
                        // when it says one exists, the refine line when the door capped the walk, and
                        // the web's own failure sentence when a page did not come (never a silent stop;
                        // the button stays as the retry).
                        if let m = searchMeta {
                            VStack(spacing: 8) {
                                if m.nextOffset != nil {
                                    Button {
                                        Task { await loadMoreResults() }
                                    } label: {
                                        if loadingMore { ProgressView() } else { Text("Show more cars") }
                                    }
                                    .buttonStyle(NukeSecondaryButtonStyle())
                                    .disabled(loadingMore)
                                } else if m.limited {
                                    Text("Narrow your search to see more cars.")
                                } else if !results.isEmpty {
                                    Text("End of results")
                                }
                                if let e = loadMoreError { Text(e) }
                            }
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .id("more")
                        }
                    }
                }
                .listStyle(.plain)
                .refreshable { await search(effectiveQuery) }
                .onChange(of: scrollToFootTick) { _, _ in proxy.scrollTo("more", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder private func cohortRow(_ c: CohortTarget) -> some View {
        HStack(spacing: NukeSpace.md) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 40, height: 40)
                .background(Color.accentColor.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(c.label)
                    .font(.nukeCardTitle)
                    .foregroundStyle(.primary)
                Text("See how this model is selling")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(NukeSpace.lg)
        .frame(minHeight: NukeSize.minTap)
        .nukeSurface()
        .contentShape(Rectangle())
    }

    // ─── Search — the web's door. universal-search owns public eligibility, the ranked
    // full-text reader, the year and ILIKE fallbacks and VIN/URL detection; the phone
    // keeps its ranked order, including vehicles without a photo. Later pages use the next_offset and
    // reader it chose on page one. The door counts no total for a text query, so none is shown.
    private func beginSearch() -> UUID {
        let request = searchRequests.begin()
        results = []
        hitsByID = [:]
        actorHits = []
        searchMeta = nil
        searched = false
        searchError = false
        searchFailureText = nil
        loadMoreError = nil
        loadingMore = false
        return request
    }

    private func search(_ term: String, request: UUID? = nil) async {
        guard isSearching, effectiveQuery == term else { return }
        let request = request ?? beginSearch()
        let scope = searchScope
        do {
            let res = try await UniversalSearch.vehicles(query: term, types: UniversalSearch.firstPageTypes, scope: scope)
            guard res.success else { throw URLError(.badServerResponse) }
            guard !Task.isCancelled, searchRequests.isCurrent(request), effectiveQuery == term, searchScope == scope else { return }
            // Actors only when the query doesn't look like a vehicle (make/model/year).
            // When someone searches "Mustang" or "911" they want cars, not BaT usernames like "MustangEd69".
            // Include actors only for queries that look like names (space-separated words without numbers
            // that don't match common vehicle terms).
            let rows = res.vehicleRows(for: term)
            let looksLikeVehicle = !rows.isEmpty || Self.looksLikeVehicleQuery(term)
            actorHits = looksLikeVehicle ? [] : res.results.filter { $0.type == "organization" || $0.type == "external_identity" || ($0.type == "user" && UUID(uuidString: $0.id) != nil) }
            results = rows
            hitsByID = Self.hits(res)
            loadMoreError = nil
            completedScope = scope
            searchMeta = SearchCoverage(query: term, rows: rows, meta: res.meta, milliseconds: res.search_time_ms)
            searched = true
            #if DEBUG
            // Screenshot loop: NUKE_DEBUG_EXPLORE_PAGES=1 walks that many more pages through the
            // door, then NUKE_DEBUG_SCROLL_TO=more lands on the foot of the walk (DEBUG only).
            if let n = Int(ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_PAGES"] ?? ""), n > 0 {
                for _ in 0..<n { await loadMoreResults() }
                if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCROLL_TO"] == "more" { scrollToFootTick += 1 }
            }
            #endif
        } catch {
            guard !Task.isCancelled, searchRequests.isCurrent(request), effectiveQuery == term else { return }
            searchError = true
            searchFailureText = ReadFailure.text(error)
            searched = true
            NSLog("NukeCapture explore search failed: %@", String(describing: error))
        }
    }

    /// The next page from the door, appended, under the web's own guards (useSearchPage.ts
    /// handleLoadMore): the walk needs the reader page one chose, the page must answer at the
    /// offset asked and with that reader, a next offset must move forward, and a capped walk
    /// ends with no offset. A page that fails a guard is reported in the web's sentence and the
    /// button stays as the retry; a page that lands after the query moved on is dropped.
    private func loadMoreResults() async {
        guard let meta = searchMeta, let offset = meta.nextOffset, !loadingMore else { return }
        guard let request = searchRequests.current, effectiveQuery == meta.query else { return }
        guard let reader = meta.reader else { loadMoreError = Self.pageFailure; return }
        loadingMore = true
        loadMoreError = nil
        defer { if searchRequests.isCurrent(request) { loadingMore = false } }
        do {
            let res = try await UniversalSearch.vehicles(query: meta.query, offset: offset, source: reader, scope: searchScope)
            guard res.success, let m = res.meta, m.offset == offset, m.vehicle_source == reader, let more = m.has_more,
                  m.pagination_limited == true ? (more && m.next_offset == nil) : (more ? (m.next_offset ?? 0) > offset : m.next_offset == nil)
            else { throw URLError(.badServerResponse) }
            guard !Task.isCancelled, searchRequests.isCurrent(request), meta.query == searchMeta?.query,
                  effectiveQuery == meta.query else { return }
            let page = res.vehicleRows(for: meta.query, excluding: Set(results.map(\.id)))
            results = results + page
            hitsByID.merge(Self.hits(res)) { first, _ in first }
            searchMeta = SearchCoverage(query: meta.query, rows: results, meta: m, milliseconds: res.search_time_ms)
        } catch {
            guard !Task.isCancelled, searchRequests.isCurrent(request), effectiveQuery == meta.query else { return }
            NSLog("NukeCapture explore search page failed: %@", String(describing: error))
            loadMoreError = Self.pageFailure
        }
    }
    private static let pageFailure = "More results could not be loaded. Try again."

    /// The door's vehicle hits by vehicle id (first occurrence wins, as in vehicleRows).
    private static func hits(_ res: UniversalSearchResponse) -> [UUID: UniversalSearchHit] {
        var out: [UUID: UniversalSearchHit] = [:]
        for hit in res.results where hit.type == "vehicle" {
            if let id = UUID(uuidString: hit.id), out[id] == nil { out[id] = hit }
        }
        return out
    }

    /// What the grid is a window onto: how many public records the door returned so far, how
    /// many lack a photo, whether a next page exists, which reader answered. The door does not
    /// count the whole match set for a text query, so the total is stated as not counted
    /// rather than guessed (fleet-relative reporting).
    struct SearchCoverage {
        let query: String
        let returned: Int
        let withoutPhoto: Int
        /// The next page's offset, only when the door says more exist and did not cap the walk
        /// (the web's hasMore = has_more && !pagination_limited).
        let nextOffset: Int?
        let limited: Bool
        let reader: String?
        let milliseconds: Int?

        init(query: String, rows: [VehicleHeaderRow], meta: UniversalSearchMeta?, milliseconds: Int?) {
            self.query = query
            returned = rows.count
            withoutPhoto = rows.filter { $0.primary_image_url?.isEmpty != false }.count
            limited = meta?.pagination_limited == true
            nextOffset = (meta?.has_more == true && !limited) ? meta?.next_offset : nil
            reader = meta?.vehicle_source
            self.milliseconds = milliseconds
        }

        /// What a person needs to know about this page, in plain words. The engineering detail
        /// (reader, door timing, paging internals) stays in `sentence`, for logs and tests.
        var plainSentence: String {
            var line = NukeDisplay.count(returned, "car") + " shown"
            if withoutPhoto > 0 { line += " · \(withoutPhoto) without a photo" }
            return line
        }

        var sentence: String {
            var parts: [String] = ["\(returned) public records" + (withoutPhoto > 0 ? " · \(withoutPhoto) without a photo" : "")]
            if nextOffset != nil { parts.append("more pages · total not counted") }
            else if limited { parts.append("walk capped by the door · total not counted") }
            else { parts.append("end of results") }
            if let r = reader { parts.append("reader \(r)") }
            if let ms = milliseconds { parts.append("door \(ms) ms") }
            return parts.joined(separator: " · ")
        }
    }
    @State private var searchMeta: SearchCoverage?
    @State private var actorHits: [UniversalSearchHit] = []

    private func actorRow(_ hit: UniversalSearchHit, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(.secondary).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.title ?? "Unnamed").font(.subheadline.weight(.semibold))
                if let sub = hit.subtitle, !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .contentShape(Rectangle())
    }
    @State private var loadingMore = false
    @State private var loadMoreError: String?
    @State private var scrollToFootTick = 0
}

extension EnvironmentValues {
    @Entry var exploreHasSideRail = false
    /// Set by a scrolling section to roll Explore's top bar and the tab bar away (true) or back (false).
    @Entry var exploreChromeHidden: Binding<Bool> = .constant(false)
    /// Set by Explore: puts a term in its search field (a card's make panel searches a make and model).
    @Entry var exploreSearch: ((String) -> Void)? = nil
    /// The space a Browse card may take: the scroll's visible size between its bars, less the row's margins. The
    /// card starts at life size inside it and shrinks only to stay whole (ExploreCardSize).
    @Entry var exploreCardBox: CGSize? = nil
    /// Changes each time Explore's rail asks Browse to open its filter sheet.
    @Entry var exploreTuneRequests = 0
}
