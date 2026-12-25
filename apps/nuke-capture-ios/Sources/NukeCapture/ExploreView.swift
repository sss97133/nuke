// ExploreView.swift — the consumer MARKET READ TERMINAL (the decided frame,
// 2026-06-14: Explore is a read terminal onto a market dataset, NOT an Instagram
// wall of newest vehicles; it's the Build-1 form of the cut Map).
//
// LANDING (no query): the live market pulse by metro — marketplace_metro_pulse
//   (clean per-metro rollups: price, turnover, active, avg year). Tap a metro →
//   its make breakdown (marketplace_velocity, the drill). Pure market data.
// SEARCH (≥2 chars): the existing vehicles query → a list of individuals,
//   plus a COHORT row that pushes CohortTerminalView (the reverse-DSO instrument).
// Cells/rows PUSH via .navigationDestination — back chevron, never a dead-end.
// Reuses VehicleHeaderRow + CohortTerminalView. anon client only (explore-without-auth).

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

/// One metro's market pulse (marketplace_metro_pulse) — the clean LANDING row.
struct MarketMetro: Decodable, Hashable, Identifiable {
    let metro: String              // "City, ST" — may be multi-word ("Colorado Springs, CO")
    let total_listings: Int
    let active: Int
    let sold: Int?
    let avg_price: Int?
    let turnover_pct: Double?
    let avg_year: Int?
    let unique_sellers: Int?

    var id: String { metro }

    /// Split on the LAST ", " so multi-word cities survive — velocity stores city +
    /// state separately and matches these verbatim (city=eq, state=eq).
    var cityState: (city: String, state: String)? {
        guard let comma = metro.range(of: ", ", options: .backwards) else { return nil }
        let city = String(metro[..<comma.lowerBound]).trimmingCharacters(in: .whitespaces)
        let state = String(metro[comma.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !city.isEmpty, !state.isEmpty else { return nil }
        return (city, state)
    }
}

/// One make's velocity within a metro (marketplace_velocity) — the DRILL row.
struct MarketMake: Decodable, Identifiable {
    let make: String
    let total_listings: Int
    let active_count: Int
    let sold_count: Int?
    let avg_active_price: Double?     // null on low-volume makes
    let avg_sold_price: Double?
    let avg_hours_on_market: Double?
    let turnover_pct: Double?

    var id: String { make }
}

struct ExploreView: View {
    /// Off sends someone who is only looking around to the sign-in page, as the Profile tab does.
    @AppStorage("exploreMode") private var exploreMode = false
    @State private var query: String = {
        #if DEBUG
        // Screenshot loop: NUKE_DEBUG_EXPLORE_QUERY="k5 blazer" lands on the search
        // results deterministically (same NUKE_DEBUG_* convention; DEBUG only).
        if let q = ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_QUERY"], !q.isEmpty { return q }
        #endif
        return ""
    }()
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
    @State private var metros: [MarketMetro] = []
    @State private var results: [VehicleHeaderRow] = []
    @State private var loadingFeed = false
    @State private var feedError = false
    @State private var searchError = false   // a failed search ≠ "no matches"
    @State private var feedFailureText: String?
    @State private var searchFailureText: String?
    @State private var searched = false
    @State private var searchRequests = ReadRequestGuard()
    @State private var feedRetried = false   // cold-launch first call self-heals once
    // The Worklight: report the stage, never a blank spinner; a stall reads as an
    // honest failure with retry, never "nothing here".
    @State private var feedStage = "Reading the market…"
    /// Browse rolls its bars away while the person scrolls down the cards and brings them back on the way up
    /// (ExploreFeedView reports the direction through `exploreChromeHidden`).
    @State private var chromeHidden = false
    /// The rail stands beside Browse's cards on a wide screen (not in a system column) and holds search and the
    /// filter, so the top bar has nothing left to carry (owner, 2026-12-04: "those controls aint need to be ther").
    @State private var barInRail = false
    @State private var searchPresented = false
    /// Bumped by the rail's filter button; Browse opens its filter sheet on each change.
    @State private var tuneRequests = 0
    // Landing has two lenses on the SAME market: the metro list (where) and the
    // treemap (what, by volume). Both drill into the cohort terminal.
    @State private var landingMode: LandingMode = {
        #if DEBUG
        // Screenshot loop: NUKE_DEBUG_EXPLORE_MODE=pulse roots straight on the treemap
        // (matches the NUKE_DEBUG_* deep-link pattern; DEBUG only, never ships).
        if ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_MODE"] == "pulse" { return .treemap }
        if ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_MODE"] == "live" { return .live }
        if ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_MODE"] == "feed" { return .feed }
        if ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_MODE"] == "listings" { return .listings }
        if ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_MODE"] == "map" { return .map }
        #endif
        // Land where the web Market tab lands: the open board, the one population with a
        // recorded clock (market_pulse_live). Map, Pulse and Listings stay one tap away.
        // Land on the passive picture feed (live lots + new classifieds); the lenses
        // stay one tap away in the toggle.
        return .feed
    }()
    enum LandingMode: Hashable { case metros, treemap, map, live, listings, feed }
    private static let sections: [(mode: LandingMode, title: String, symbol: String)] = [
        (.feed, "Browse", "rectangle.grid.2x2"), (.map, "Map", "map"),
        (.treemap, "Trends", "chart.xyaxis.line"), (.live, "Auctions", "hammer"),
        (.listings, "For sale", "tag")
    ]

    @Environment(\.dynamicTypeSize) private var resultTypeSize

    /// The query the door receives: the bar's chips, then the typed text.
    private var effectiveQuery: String { VehicleSearchToken.query(tokens: searchTokens, text: query) }

    /// Search is active once the query (chips + text) has ≥2 chars: the landing (market pulse)
    /// gives way to the search results list + cohort.
    private var isSearching: Bool {
        let term = landingMode == .map ? query.trimmingCharacters(in: .whitespaces) : effectiveQuery
        // Keep ZIP entry on the map, including intermediate digits while typing.
        // Vehicle searches still use the established result/cohort destinations.
        if landingMode == .map && !allAreas { return false }
        if landingMode == .map && !allAreas && !term.isEmpty && term.count <= 10 &&
            term.allSatisfy({ ($0 >= "0" && $0 <= "9") || $0 == "-" }) { return false }
        return term.count >= 2
    }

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
        NavigationStack {
            Group {
                if landingMode == .map {
                    mapLanding
                        .navigationTitle("")
                        .navigationBarTitleDisplayMode(.inline)
                        .searchable(text: Binding(get: { query }, set: { text in
                            // Dismissing system search also clears its field. Keep the term
                            // driving the selected ZIP and results until the next edit.
                            if mapSearchPresented { query = text }
                        }), isPresented: $mapSearchPresented, placement: .toolbar, prompt: "State, ZIP or vehicle")
                        .onSubmit(of: .search) { submitMapSearch() }
                        .searchToolbarBehavior(.minimize)
                        .searchPresentationToolbarBehavior(.avoidHidingContent)
                        .toolbarBackgroundVisibility(.hidden, for: .navigationBar, .tabBar)
                } else {
                    // Every section has the same one bar: the section menu leading, search trailing (a glass
                    // circle until tapped). No title row, no segmented row, nothing floating over the content.
                    GeometryReader { geometry in
                        Group {
                            if isSearching { searchResults } else { marketLanding }
                        }
                        .toolbar {
                            if !usesSideRail(geometry) || isSearching {
                                if inSystemColumn(geometry) {
                                    ToolbarItem(placement: .topBarTrailing) { sectionMenu(iconOnly: true) }
                                } else {
                                    ToolbarItem(placement: .topBarLeading) { sectionMenu() }
                                }
                            }
                            // The title stays "Explore" so a pushed page's back button says where it returns; the
                            // slot itself shows nothing (the treemap puts its path there instead).
                            if landingMode != .treemap || isSearching {
                                ToolbarItem(placement: .principal) {
                                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                                }
                            }
                            DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
                        }
                    }
                    .navigationTitle("Explore")
                    .navigationBarTitleDisplayMode(.inline)
                    .searchable(text: $query, tokens: $searchTokens, isPresented: $searchPresented, placement: .toolbar,
                                prompt: Text("Search cars: year, make or model")) { token in
                        Label(token.text, systemImage: token.symbol)
                    }
                    .searchSuggestions {
                        ForEach(VehicleSearchToken.suggestions(text: query, tokens: searchTokens, rows: results)) { token in
                            Label(token.text, systemImage: token.symbol)
                                .searchCompletion(token)
                        }
                    }
                    .searchScopes($searchScope, activation: .onSearchPresentation) {
                        ForEach(VehicleSearchScope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    .searchToolbarBehavior(.minimize)
                    .toolbarVisibility((chromeHidden || barInRail) && !isSearching && !searchPresented ? .hidden : .visible,
                                       for: .navigationBar)
                    .toolbarVisibility(chromeHidden && !isSearching ? .hidden : .visible, for: .tabBar)
                    .onChange(of: landingMode) { _, _ in chromeHidden = false }
                    .onChange(of: isSearching) { _, _ in chromeHidden = false }
                }
            }
            .navigationDestination(for: VehicleHeaderRow.self) { v in
                // PUSH (back chevron) — kills the Done-only dead-end.
                VehicleDetailView(vehicleId: v.id.uuidString.lowercased(),
                                  embedInNavigationStack: false).environment(\.vehicleListingContext, true)
            }
            .navigationDestination(for: CohortTarget.self) { c in
                // PUSH the cohort instrument. Its comp rows drill back into this
                // same stack via the VehicleHeaderRow destination above.
                CohortTerminalView(make: c.make, model: c.model, year: c.year)
            }
            .navigationDestination(for: MarketMetro.self) { m in
                // PUSH the metro's make breakdown (the C10 drill on a metro number).
                MetroDetailView(metro: m)
            }
            // A trading card's zone panel pushes its field's source trace here (no sheet over the card).
            .hostsVehicleFieldPages()
            .task(id: landingMode) { if landingMode == .metros { await loadMetros() } }
            .task { ExploreDebugOrientation.apply() }
            .task(priority: .utility) { await ListingMapResults.prepareFirstMapVisit() }
            .onChange(of: query) { _, value in
                if value.isEmpty || (landingMode == .map && CountyLocationRow.zip(value) != nil) { allAreas = false }
            }
            .task(id: isSearching ? effectiveQuery + "\u{1F}" + searchScope.rawValue : "") {
                let term = effectiveQuery
                let request = beginSearch()
                guard isSearching else { return }
                try? await Task.sleep(nanoseconds: 300_000_000)   // debounce
                guard !Task.isCancelled, searchRequests.isCurrent(request) else { return }
                await search(term, request: request)
            }
        }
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
            let rail = usesSideRail(geometry)
            ZStack(alignment: .topLeading) {
                marketLanding.accessibilityHidden(isSearching)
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
            .toolbar {
                if !rail || isSearching {
                    if inSystemColumn(geometry) {
                        ToolbarItem(placement: .topBarTrailing) { sectionMenu(iconOnly: true) }
                    } else {
                        ToolbarItem(placement: .topBarLeading) { sectionMenu() }
                    }
                }
                DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
            }
        }
    }

    /// The section switcher, the same control in every section: the section's name with a chevron, opening the
    /// five sections. Where the device gives a trailing column (iPhone landscape, iPhone Duo) the rail holds them.
    private func sectionMenu(iconOnly: Bool = false) -> some View {
        let current = Self.sections.first { $0.mode == landingMode }
        let title = current?.title ?? "Explore"
        return Menu {
            Picker("Explore section", selection: Binding(get: { landingMode }, set: selectSection)) {
                ForEach(Self.sections, id: \.mode) { section in
                    Label(section.title, systemImage: section.symbol).tag(section.mode)
                }
            }
        } label: {
            if iconOnly {
                Image(systemName: current?.symbol ?? "rectangle.grid.2x2")
            } else {
                HStack(spacing: 4) {
                    Text(title).fontWeight(.semibold)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
            }
        }
        .menuIndicator(.hidden)
        .accessibilityLabel("Explore section, \(title)")
        .accessibilityIdentifier("explore.sections")
    }

    private func selectSection(_ mode: LandingMode) {
        guard mode != landingMode else { return }
        if landingMode == .map {
            query = ""
            allAreas = false
        }
        landingMode = mode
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

    /// The rail replaces the menu on a wide landscape screen, and wherever the system leaves a trailing column
    /// (iPhone landscape, the iPhone Duo's status column) that would otherwise stay empty.
    private func usesSideRail(_ geometry: GeometryProxy) -> Bool {
        guard !resultTypeSize.isAccessibilitySize else { return false }
        let size = geometry.size
        // A system column (iPhone on its side, the Duo's status column) already holds the status items, the bar's
        // buttons and the tab bar; a rail there collided with the tab bar (owner's Duo cover, 2026-12-04). The
        // sections join the bar's glass group in the column instead (sectionMenu, icon form).
        if inSystemColumn(geometry) { return false }
        // Upright, only Browse takes the rail (it carries Browse's search and filter, so the bar can go); the map keeps
        // its bar, whose controls it lays out for an upright screen.
        return size.width >= 600 && (size.width > size.height || landingMode == .feed)
    }

    private var marketLanding: some View {
        GeometryReader { geometry in
            let rail = usesSideRail(geometry)
            // In the system's trailing column the rail costs the content nothing; elsewhere it reserves 58 pt.
            let column = geometry.safeAreaInsets.trailing
            let inColumn = rail && column >= 54
            let carriesBar = rail && !inColumn && landingMode == .feed
            ZStack(alignment: inColumn ? .bottomTrailing : .trailing) {
                Group {
                    switch landingMode {
                    case .metros: metroList
                    case .map: MarketMapView(query: $query, selectedZIP: $mapZIP, searchingArea: !allAreas,
                                             searchAll: { allAreas = true }, listingScope: $mapListingScope,
                                             listingSubmission: mapListingSubmission)
                    // The one market treemap: confirmed-sale dollars, makes as glass groups with
                    // their families inside, drilled in place (LedgerMap.swift + GlassTreemap.swift).
                    case .treemap: LedgerMapView()
                    case .feed: ExploreFeedView()
                    case .live: LiveBoardView()
                    case .listings: CapturedListingsView()
                    }
                }
                // Means "a wide landscape screen" to the map's controls (RecordedZIPSearch), not "the rail is shown":
                // the rail now also sits in a narrow screen's trailing column (iPhone Duo, 466 pt).
                .environment(\.exploreHasSideRail, rail && geometry.size.width >= 600)
                .environment(\.exploreSearch) { term in query = term }
                .environment(\.exploreChromeHidden, Binding(get: { chromeHidden }, set: { hidden in
                    guard hidden != chromeHidden else { return }
                    withAnimation(ExploreGlassMotion.curve) { chromeHidden = hidden }
                }))
                .padding(.trailing, rail && !inColumn ? 58 : 0)
                .environment(\.exploreTuneRequests, tuneRequests)
                .onChange(of: rail) { _, now in if !now { barInRail = false } }

                if rail {
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            ForEach(Self.sections, id: \.mode) { section in
                                Button {
                                    selectSection(section.mode)
                                } label: {
                                    Image(systemName: section.symbol)
                                        .font(.body.weight(.semibold))
                                        .frame(width: 44, height: 44)
                                        .foregroundStyle(landingMode == section.mode ? Color.accentColor : .secondary)
                                        .background {
                                            if landingMode == section.mode {
                                                Circle().fill(Color.accentColor.opacity(0.12)).padding(3)
                                            }
                                        }
                                }
                                .accessibilityLabel(section.title)
                                .accessibilityIdentifier("explore.rail." + section.title)
                                .accessibilityAddTraits(landingMode == section.mode ? .isSelected : [])
                            }
                            if carriesBar {
                                Divider().padding(.horizontal, 10).padding(.vertical, 4)
                                railButton("Search", "magnifyingglass") { searchPresented = true }
                                railButton("Tune Browse", "line.3.horizontal.decrease") { tuneRequests += 1 }
                            }
                        }.padding(3)
                    }
                    .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                    .frame(width: 50, height: min(geometry.size.height, carriesBar ? 330 : 226))
                    .onAppear { barInRail = carriesBar }
                    .onChange(of: carriesBar) { _, now in barInRail = now }
                    .glassEffect(.regular, in: .capsule)
                    // Centred in the column, at its foot (the status items sit at its head).
                    .offset(x: inColumn ? (column + 50) / 2 : 0)
                    .padding(.trailing, inColumn ? 0 : 4)
                }
            }
        }
    }

    // ─── The metro-list lens (the market pulse by metro) ─────────────────────────
    @ViewBuilder private var metroList: some View {
        if loadingFeed && metros.isEmpty {
            // Worklight: a labeled, live stage — never a dead blank spinner.
            NukeFeedSkeleton(message: "Checking what's for sale near you…", cards: 2)
        } else if feedError && metros.isEmpty {
            NukeEmptyState(icon: "wifi.exclamationmark", title: "We couldn't load the market",
                           message: feedFailureText,
                           actionTitle: "Try again") { Task { await loadMetros(force: true) } }
        } else if metros.isEmpty {
            NukeEmptyState(icon: "binoculars", title: "No market data yet",
                           message: "Pull down to refresh.")
        } else {
            List {
                Section {
                    ForEach(metros) { m in
                        NavigationLink(value: m) { metroRow(m) }
                    }
                } header: {
                    Text("Where cars are selling")
                } footer: {
                    Text("Tap a city to see which makes are for sale there.")
                }
            }
            .refreshable { await loadMetros(force: true) }
        }
    }

    // ─── SEARCH — a standard list in the door's relevance order (no re-sort on the phone) ───
    @ViewBuilder private var searchResults: some View {
        if searched && searchError && results.isEmpty {
            NukeEmptyState(icon: "wifi.exclamationmark", title: "We couldn't search",
                           message: searchFailureText,
                           actionTitle: "Try again") {
                Task { await search(effectiveQuery) }
            }
        } else if !searched && results.isEmpty && cohort == nil {
            // Debounce in flight — a labeled stage, never a premature "No matches".
            NukeTileGridSkeleton(message: "Looking for cars…")
        } else if results.isEmpty && actorHits.isEmpty && cohort == nil && searchScope == .all
                    && UniversalSearch.isLinkOrVIN(effectiveQuery) {
            // A link or a VIN names one car, so the way on is to add that car (the welcome page's words).
            let signedIn = SupabaseService.currentUserId != nil
            NukeEmptyState(icon: "magnifyingglass", title: "Not on Nuke yet",
                           message: signedIn ? "Add it in Garage with its year, make and model."
                                             : "Sign in and type its year, make and model.",
                           actionTitle: signedIn ? nil : "Sign in") { exploreMode = false }
        } else if results.isEmpty && actorHits.isEmpty && cohort == nil {
            NukeEmptyState(icon: "magnifyingglass", title: "No matches",
                           message: searchScope == .all
                               ? "Try a different make, model or year."
                               : "Nothing \(searchScope.title.lowercased()) matches. Try All.",
                           actionTitle: searchScope == .all ? nil : "Search all") { searchScope = .all }
        } else {
            ScrollViewReader { proxy in
                List {
                    // COHORT entry leads the results — pushes CohortTerminalView.
                    if let c = cohort {
                        Section {
                            NavigationLink(value: c) { cohortRow(c) }
                                .listRowInsets(EdgeInsets(top: NukeSpace.xs, leading: NukeSpace.lg, bottom: NukeSpace.xs, trailing: NukeSpace.lg))
                                .listRowSeparator(.hidden)
                        }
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

    // ─── One metro pulse row — native, mono digits, the 5 reliable signals ──────
    @ViewBuilder private func metroRow(_ m: MarketMetro) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(m.metro)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Text(NukeDisplay.count(m.total_listings, "listing"))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                if let p = m.avg_price { metroStat("average price", "$\(p.formatted())") }
                if let t = m.turnover_pct {
                    metroStat("sell through", "\(t.formatted(.number.precision(.fractionLength(1))))%")
                }
                metroStat("for sale now", "\(m.active)")
                // sold is a real count from the view (0 is a fact, not a missing field) —
                // always render it so the stat columns line up row-to-row.
                if let s = m.sold { metroStat("sold", "\(s)") }
                if let y = m.avg_year { metroStat("average year", "\(y)") }
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private func metroStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(.subheadline, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(.primary)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // ─── The COHORT row — a big, obvious door to how this model is selling.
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
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(NukeSpace.lg)
        .frame(minHeight: NukeSize.minTap)
        .nukeSurface()
        .contentShape(Rectangle())
    }

    // ─── Landing load — the market pulse. The 12s timeout races the fetch so a
    // stalled client request can never leave a dead spinner; retry-once self-heals
    // the cold-launch first call; dirty "Unknown" metros are dropped (honest geo).
    private func loadMetros(force: Bool = false) async {
        guard force || metros.isEmpty else { return }
        loadingFeed = true
        feedError = false
        feedStage = "Reading the market…"
        defer { loadingFeed = false }
        do {
            let raw: [MarketMetro] = try await withMarketTimeout(seconds: 12) {
                try await SupabaseService.client
                    .from("marketplace_metro_pulse")
                    .select("metro,total_listings,active,sold,avg_price,turnover_pct,avg_year,unique_sellers")
                    .order("total_listings", ascending: false)
                    .limit(50)
                    .execute()
                    .value
            }
            // Drop any dirty-geo metro so the clean landing never shows "Unknown".
            metros = raw.filter { !$0.metro.localizedCaseInsensitiveContains("unknown") }
            feedStage = "\(metros.count) metros · live"
            feedRetried = false
        } catch {
            if !feedRetried {
                feedRetried = true
                try? await Task.sleep(nanoseconds: 400_000_000)
                await loadMetros(force: true)
                return
            }
            feedError = true
            feedFailureText = ReadFailure.plain(error)
            NSLog("NukeCapture explore market pulse failed: %@", String(describing: error))
        }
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
            searchFailureText = ReadFailure.plain(error)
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

// ─── Metro detail — the make breakdown behind a metro's pulse ───────────────────
// The C10 drill: a metro number → its composition. The header renders the TAPPED
// row's OWN pulse numbers (the two views don't reconcile — velocity make-rows sum
// ~12-20% under pulse's total — so we never sum the make-rows into a fake total);
// the make section is its own grain. Pure market data, no images, anon.
struct MetroDetailView: View {
    let metro: MarketMetro

    @State private var makes: [MarketMake] = []
    @State private var loading = true
    @State private var loadError = false

    var body: some View {
        List {
            // Header — the pulse the user just tapped, verbatim (no refetch).
            Section {
                HStack(spacing: 18) {
                    stat("listings", "\(metro.total_listings)")
                    stat("for sale now", "\(metro.active)")
                    if let p = metro.avg_price { stat("average price", "$\(p.formatted())") }
                    if let t = metro.turnover_pct {
                        stat("sell through", "\(t.formatted(.number.precision(.fractionLength(1))))%")
                    }
                }
            } footer: {
                Text("Cars listed for sale in \(metro.metro). The makes below are counted separately, so they may not add up to the total.")
            }

            if loading {
                Section {
                    VStack(alignment: .leading, spacing: NukeSpace.sm) {
                        NukeSkeletonBlock(height: 16)
                        NukeSkeletonBlock(height: 16).frame(maxWidth: 220)
                        NukeSkeletonBlock(height: 16).frame(maxWidth: 160)
                    }
                    .accessibilityLabel("Loading makes")
                }
            } else if loadError {
                Section {
                    HStack {
                        Label("Couldn't load the makes", systemImage: "wifi.exclamationmark")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Button("Try again") { Task { await load() } }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: NukeSize.minTap)
                    }
                }
            } else if makes.isEmpty {
                Section {
                    Text("No makes to show for this city yet.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                Section("Makes for sale here") {
                    ForEach(makes) { mk in makeRow(mk) }
                }
            }
        }
        .navigationTitle(metro.metro)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder private func makeRow(_ mk: MarketMake) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                MakeIdentityView(make: mk.make, height: 24, maxWidth: 180)
                    .font(.system(.body, design: .rounded).weight(.semibold)).foregroundStyle(.primary)
                Spacer(minLength: 0)
                Text(NukeDisplay.count(mk.total_listings, "listing"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                stat("for sale", "\(mk.active_count)")
                if let s = mk.sold_count, s > 0 { stat("sold", "\(s)") }
                if let ap = mk.avg_active_price { stat("avg asking", "$\(Int(ap).formatted())") }
                if let sp = mk.avg_sold_price { stat("avg sold", "$\(Int(sp).formatted())") }
                if let h = mk.avg_hours_on_market { stat("hours listed", "\(Int(h))") }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(.subheadline, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(.primary)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func load() async {
        loading = true
        loadError = false
        defer { loading = false }
        guard let cs = metro.cityState else { loadError = true; return }
        do {
            makes = try await withMarketTimeout(seconds: 12) {
                try await SupabaseService.client
                    .from("marketplace_velocity")
                    .select("make,total_listings,active_count,sold_count,avg_active_price,avg_sold_price,avg_hours_on_market,turnover_pct")
                    .eq("city", value: cs.city)
                    .eq("state", value: cs.state)
                    .order("total_listings", ascending: false)
                    .limit(40)
                    .execute()
                    .value
            }
        } catch {
            loadError = true
            NSLog("NukeCapture metro detail failed: %@", String(describing: error))
        }
    }
}

/// Race async work against a timeout — first to finish wins; the loser is
/// cancelled. Converts a stalled network call into a recoverable error. Shared by
/// the market landing (ExploreView) + the metro drill (MetroDetailView).
fileprivate func withMarketTimeout<T: Sendable>(
    seconds: Double, _ work: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw CancellationError()
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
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
