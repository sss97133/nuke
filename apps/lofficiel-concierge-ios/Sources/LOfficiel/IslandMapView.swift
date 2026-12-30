// IslandMapView.swift — the island, all at once.
//
// Jenny's ask (2026-07-02): "wife wants to see the map." Every pin is a real
// org from the supply view with real coordinates — 339 of them (villa-dense;
// retail/wellness pins arrive as the geocoding backfill lands). Apple owns
// the map; the pins are the only ink we add (C5). Tap a pin → its real
// claims, same RootedValue grammar as everywhere else.

import MapKit
import SwiftUI

struct IslandMapView: View {
    @State private var pins: [ConciergeService.MapPin] = []
    @State private var loadError: String?
    @State private var selected: ConciergeService.MapPin?
    /// EMPTY MEANS ALL (see `visible`). It defaulted to four of the eight
    /// categories, so the front door silently hid ~40% of the island with
    /// nothing on screen saying so — and this file's own first line is "the
    /// island, all at once." Narrowing is now an explicit, labelled act taken
    /// inside a category's expansion, never the resting state.
    @State private var activeCategories: Set<String> = []
    @AppStorage("mapImagery") private var imagery = false   // standard ↔ satellite
    /// THE SINGLE APPEARANCE AUTHORITY. Every surface this screen presents
    /// inherits `room` and nothing else. Nine `.preferredColorScheme` calls used
    /// to live on the sheets below, seven of them keyed to `imagery` — so
    /// flipping the map to satellite flipped every sheet to LIGHT. Measured on
    /// device: the same search sheet rendered meanRGB (28,29,33) with imagery
    /// off and (235,236,236) with it on — a 207-point luminance swing, a
    /// full-screen white flash in a dark room, decided by the map's tile style.
    /// Map style is not an appearance preference. Tenet 7 — structure before
    /// colour; "the absence of color IS the design" (01-foundations.md:171).
    @AppStorage("readerRoom") private var roomRaw = ReaderRoom.system.rawValue
    private var room: ReaderRoom { ReaderRoom(rawValue: roomRaw) ?? .system }
    @State private var fullDossier: ConciergeService.MapPin?  // the deep Form
    /// The drawer's two heights, as fractions of the screen. `rest` is the third
    /// that used to be dead ocean; open matches the reader's expanded fraction so
    /// the same pull reaches the same place on both screens.
    @State private var dockOpen = false
    @State private var loupeMode = false                     // the jeweler's glass
    @State private var examining: ConciergeService.MapPin?  // loupe release target
    @State private var visibleRegion: MKCoordinateRegion?
    @State private var canvasSize: CGSize = .zero
    @State private var stackChoice: PinStack?   // same-point fan-out
    @State private var navBrief = false        // L'O tap → the brief
    @State private var showingAgent = false    // L'O hold → the agent
    @State private var navRequests = false     // the living thread
    @State private var showingSearch = false   // offline directory search
    @State private var showingLibrary = false  // the reading room
    /// Set when a page thumbnail is tapped, so the shelf opens on that page.
    @State private var openIssue: (slug: String, page: Int)? = nil
    @AppStorage("houseGreeted") private var houseGreeted = false
    /// One-shot: raised on appear when the house hasn't greeted yet. See the
    /// sheet's comment for why this is state rather than a derived predicate.
    @State private var showGreeting = false
    @AppStorage("guestName") private var guestName = ""
    /// The carried directory: downloaded the whole island for offline use.
    enum DirState { case none, downloading, carried }
    @State private var directoryState: DirState = IslandStore.shared.isDownloaded ? .carried : .none

    /// Pull the whole island to disk so the map & dossiers work with no signal.
    private func ensureDirectory(force: Bool = false) async {
        if directoryState == .carried && !force { return }
        directoryState = .downloading
        Haptics.touch()
        do {
            _ = try await ConciergeService.downloadDirectory()
            pins = try await ConciergeService.mapPins()
            directoryState = .carried
            Haptics.commit()
        } catch {
            directoryState = IslandStore.shared.isDownloaded ? .carried : .none
        }
    }

    // St Barth, whole-island frame. DEBUG env override drops the camera onto a
    // quarter for the screenshot loop (simctl can't pinch) — release ignores it.
    private static let island: MapCameraPosition = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_REGION"] == "gustavia" {
            return .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 17.8975, longitude: -62.8505),
                span: MKCoordinateSpan(latitudeDelta: 0.009, longitudeDelta: 0.012)))
        }
        #endif
        // CAMERA SHIFTED SOUTH for the drawer. The map stays full-bleed (glass
        // wants something to refract), but a camera centred on the island would
        // now put a third of St Barth behind the dock. Centring 0.19 of a span
        // south lands the island in the middle of the VISIBLE band above the
        // drawer — otherwise the composition trades dead ocean for hidden island,
        // which is the same tenet-2 failure pointing the other way.
        // Shift MEASURED, not reasoned. At 0.19 the island still sat in the
        // lower 64% of the visible band with 156.7pt of empty ocean above it and
        // its south coast clipped by the drawer. MapKit portrait-fits longitude
        // and inflates the effective latitude span (~2.3×), so the on-screen
        // travel per degree is much smaller than the raw span suggests — the
        // factor had to be found by rendering and measuring, not computed.
        // Span tightened so St Barth FILLS the band rather than floating in it:
        // at 0.075/0.11 the island covered 79.9% of the width and only 64.5% of
        // the band's height. Zooming to ~0.065/0.096 trades the empty northern
        // ocean for the island itself; the outlying islets fall outside the
        // frame, which is correct — they hold no pins.
        let span = 0.065
        return .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 17.905 - span * 0.35, longitude: -62.83),
            span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: 0.096)))
    }()

    private var visible: [ConciergeService.MapPin] {
        activeCategories.isEmpty ? pins : pins.filter { activeCategories.contains($0.concierge_category) }
    }

    /// Rest = the third of the screen that used to be dead ocean. Open = the
    /// reader's expanded fraction, so one learned pull serves both screens.
    private var dockHeight: CGFloat {
        let h = canvasSize.height > 0 ? canvasSize.height : 874
        return dockOpen ? h * 0.90 : h * 0.38
    }

    /// Ground-true stone: a loupe must never outgrow the building it marks.
    /// ~16 m of footprint projected to points at the current zoom, clamped so
    /// it stays a visible fleck at the island frame and a jewel at street level.
    /// QUANTIZED to whole points: a camera tick that doesn't cross a 1pt
    /// boundary leaves every stone's view tree identical, so SwiftUI's diff
    /// costs nothing — fractional per-tick resizes re-laid-out all ~220
    /// annotations every gesture update (the glitch).
    private var stoneDiameter: CGFloat {
        guard let span = visibleRegion?.span.latitudeDelta, span > 0, canvasSize.height > 0
        else { return 5 }
        let groundDegrees = 16.0 / 111_320.0
        let pts = CGFloat(groundDegrees / span) * canvasSize.height
        return min(max(pts.rounded(), 4), 22)
    }

    /// Street scale = identity scale. The chip gate keys on the CAMERA's span,
    /// not stoneDiameter: MapKit portrait-fits the requested longitude across
    /// a narrow width and inflates the effective latitude span ~2.3×, so the
    /// old `diameter >= 12` gate never fired at any practical zoom (audit
    /// 2026-07-18, blocker #18 — the chips were verified only at a hand-picked
    /// debug frame).
    private var chipScale: Bool {
        (visibleRegion?.span.latitudeDelta ?? 1) < 0.035
    }

    /// Particles: address-grade pins only — coarse geocodes never fake a point.
    private var particles: [ConciergeService.MapPin] {
        let base = visible.filter(\.isParticle)
        // Viewport cull + cap: only pins in (padded) view, max 220 — SwiftUI
        // annotation diffing is the frame-rate ceiling, not MapKit.
        guard let r = visibleRegion else { return Array(base.prefix(220)) }
        let latPad = r.span.latitudeDelta * 0.6, lonPad = r.span.longitudeDelta * 0.6
        let culled = base.filter {
            abs($0.lat - r.center.latitude) < latPad && abs($0.lon - r.center.longitude) < lonPad
        }
        return Array(culled.prefix(220))
    }

    /// The store's own face where one exists (operator, 2026-07-18: "replace
    /// the seer stones with logos of the stores"): the mirrored mark on a
    /// paper chip, category speaking through the hairline ring, gold ring for
    /// house-featured. Flat composite — cheaper than glass at ~220 annotations.
    /// Below chip scale the mark is noise, so the fleck stone still rules there.
    @ViewBuilder
    func logoChip(_ logo: String, diameter: CGFloat, ring: Color, featured: Bool) -> some View {
        ZStack {
            Circle().fill(Color(red: 0.98, green: 0.98, blue: 0.97))
            CachedAsyncImage(url: URL(string: logo)) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Circle().fill(ring.opacity(0.35))
            }
            .frame(width: diameter * 0.72, height: diameter * 0.72)
            .clipShape(Circle())
            Circle().strokeBorder(featured ? Color.lofficielGold : ring.opacity(0.8),
                                  lineWidth: featured ? 1.2 : 0.8)
        }
        .frame(width: diameter, height: diameter)
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
    }

    /// The villa mark: a simplified house on the paper chip — one glyph for
    /// the whole class, gold-ringed, never an agency's favicon.
    @ViewBuilder
    func villaChip(diameter: CGFloat, featured: Bool) -> some View {
        ZStack {
            Circle().fill(Color(red: 0.98, green: 0.98, blue: 0.97))
            Image(systemName: "house.fill")
                .font(.system(size: diameter * 0.42, weight: .medium))
                .foregroundStyle(Color.lofficielGold)
            Circle().strokeBorder(Color.lofficielGold.opacity(featured ? 0.95 : 0.6),
                                  lineWidth: featured ? 1.2 : 0.8)
        }
        .frame(width: diameter, height: diameter)
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
    }

    /// The seer stone, color-swapped (operator: category must READ) — the
    /// COLOR is the glass itself: a tinted transparent orb, white hairline
    /// rim + specular glint for the jewel read. Featured stones are gold glass.
    @ViewBuilder
    func seerStone(diameter: CGFloat, ring: Color, featured: Bool) -> some View {
        let stone = featured ? Color.lofficielGold : ring
        if diameter < 9 {
            // Fleck scale: rim and glint are sub-pixel here, and ~220 live
            // glass composites was the other half of the frame-rate glitch.
            // A tinted disc is visually identical below jewel size.
            Circle()
                .fill(stone.opacity(0.85))
                .overlay(Circle().strokeBorder(.white.opacity(featured ? 0.9 : 0.45), lineWidth: 0.7))
                .frame(width: diameter, height: diameter)
        } else {
            ZStack {
                Circle().fill(.clear)
                    .frame(width: diameter, height: diameter)
                    .glassEffect(.regular.tint(stone.opacity(0.62)).interactive(), in: .circle)
                Circle()
                    .strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.8), .white.opacity(0.08)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 0.9
                    )
                    .frame(width: diameter, height: diameter)
                Circle().fill(.white.opacity(0.9))
                    .frame(width: diameter * 0.16, height: diameter * 0.16)
                    .blur(radius: 0.4)
                    .offset(x: -diameter * 0.22, y: -diameter * 0.22)
                if featured {
                    Circle()
                        .strokeBorder(Color.lofficielGold.opacity(0.9), lineWidth: 1.1)
                        .frame(width: diameter + 4, height: diameter + 4)
                }
            }
        }
    }

    // ─── The filter strip ─────────────────────────────────────────────────────

    /// A chip is a FILTER, and by tenet 1 a filter states its depth BEFORE the
    /// tap — "Villas 356" is the same contract the analyst dock's badges keep
    /// (click-anxiety-and-trust.md §IV, "Depth Indication": the preview forms
    /// the mental model before the action). The count is the real number of
    /// places the chip holds, counted from the loaded directory — never a
    /// static or decorative number.
    ///
    /// DEPTH-ORDERED, not alphabetical. `sorted()` on the slug put Villas — 356
    /// places, the largest class on the island — dead last and off the right
    /// edge, so the densest filter was the one you could not reach.
    private var categoryChips: [(slug: String, label: String, count: Int)] {
        Dictionary(grouping: pins, by: \.concierge_category)
            .map { (slug: $0.key, label: Self.categoryLabel($0.key), count: $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.slug < $1.slug }
    }

    /// A taxonomy key is not a label. These are the eight classes the directory
    /// actually returns (verified live: villa 356, home_services 191,
    /// experience 178, retail 177, dining_nightlife 113, transport 48,
    /// infrastructure 40, provisioning 39). There is no label table server-side
    /// — checked — so the mapping lives here beside `color(for:)`, which is
    /// already the presentation layer for the same closed set. Anything new
    /// degrades to a humanised slug rather than shipping a raw key to a reader.
    static func categoryLabel(_ slug: String) -> String {
        switch slug {
        case "villa":            return "Villas"
        case "home_services":    return "Home services"
        case "experience":       return "Experiences"
        case "retail":           return "Boutiques"
        case "dining_nightlife": return "Dining & nightlife"
        case "transport":        return "Transport"
        case "infrastructure":   return "Infrastructure"
        case "provisioning":     return "Provisioning"
        default:
            return slug.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// Same-point stacks: shared block-centroid geocodes put up to 35 orgs on
    /// ONE coordinate (Chrome Hearts was buried under 34 neighbors — operator,
    /// 2026-07-18). Until each has its own storefront point, the honest render
    /// is one marker that says how many doors it holds and fans out on tap —
    /// never 34 untappable pins hiding under a 35th.
    struct PinStack: Identifiable {
        let pins: [ConciergeService.MapPin]   // tier-sorted, featured first
        var top: ConciergeService.MapPin { pins[0] }
        var id: String { top.org_id }
        var count: Int { pins.count }
    }

    private var stacks: [PinStack] {
        var groups: [String: [ConciergeService.MapPin]] = [:]
        for p in particles {
            let key = "\(String(format: "%.5f", p.lat)),\(String(format: "%.5f", p.lon))"
            groups[key, default: []].append(p)
        }
        return groups.values.map { g in
            PinStack(pins: g.sorted {
                if $0.isFeatured != $1.isFeatured { return $0.isFeatured }
                if $0.relevance_tier != $1.relevance_tier { return $0.relevance_tier < $1.relevance_tier }
                return ($0.logo != nil) && ($1.logo == nil)
            })
        }
    }

    var body: some View {
        MapReader { proxy in
            mapBody(proxy)
        }
    }

    @ViewBuilder
    private func mapBody(_ proxy: MapProxy) -> some View {
        Map(initialPosition: Self.island) {
            ForEach(stacks) { stack in
                if stack.count > 1 {
                    Annotation(stack.top.displayName, coordinate: stack.top.coordinate) {
                        stackDot(stack)
                    }
                    .annotationTitles(.hidden)
                } else if stack.top.isFeatured {
                    // The house's editorial layer — the only names on the island.
                    Annotation(stack.top.displayName, coordinate: stack.top.coordinate) {
                        pinDot(stack.top, diameter: min(stoneDiameter * 1.35 + 2, 26))
                    }
                } else {
                    Annotation(stack.top.displayName, coordinate: stack.top.coordinate) {
                        pinDot(stack.top, diameter: stoneDiameter)
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        // Apple's POI layer is silenced: nothing renders that the house
        // didn't choose. Prominence on this island is curated, not inherited.
        .mapStyle(imagery ? .hybrid(pointsOfInterest: .excludingAll)
                          : .standard(pointsOfInterest: .excludingAll))
        // The dark ground is PERMANENT in standard mode — swapping tilesets
        // mid-zoom was the clunk. Radiance needs night; night looks premium
        // at every zoom. Satellite is the one alternate, and it gets no thermal.
        .environment(\.colorScheme, imagery ? .light : .dark)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Haptics.touch()
                    navRequests = true
                } label: {
                    Image(systemName: "tray").foregroundStyle(.white)
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Haptics.touch()
                    showingSearch = true
                } label: {
                    Image(systemName: "magnifyingglass").foregroundStyle(.white)
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Haptics.touch()
                    showingLibrary = true
                } label: {
                    Image(systemName: "books.vertical").foregroundStyle(.white)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await ensureDirectory(force: true) }
                } label: {
                    switch directoryState {
                    case .downloading: ProgressView()
                    case .carried:     Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.lofficielRed)
                    case .none:        Image(systemName: "arrow.down.circle").foregroundStyle(.white)
                    }
                }
                .disabled(directoryState == .downloading)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    imagery.toggle()
                } label: {
                    Image(systemName: imagery ? "map" : "globe.americas.fill").foregroundStyle(.white)
                }
                .accessibilityLabel(imagery ? "Show the plain map" : "Show satellite imagery")
            }
            ToolbarItem(placement: .topBarTrailing) {
                // The loupe, relocated out of the bottom-left FAB and given its
                // OWN glyph. It was a second magnifying-glass competing with the
                // toolbar's search — same icon, different outcome, which is the
                // unpredictability the anxiety taxonomy names as the enemy.
                Button {
                    loupeMode.toggle()
                    loupeMode ? Haptics.press() : Haptics.touch()
                } label: {
                    Image(systemName: loupeMode ? "circle.dashed.inset.filled" : "circle.dashed")
                        .foregroundStyle(loupeMode ? Color.lofficielRed : .white)
                }
                .accessibilityLabel(loupeMode ? "Turn the loupe off" : "Turn the loupe on")
            }
        }
        // THE CHIP STRIP IS GONE. It printed the same eight numbers the drawer's
        // index prints, in near-identical treatment, for a DIFFERENT outcome —
        // the chip subtracted pins from the map, the badge expands to the list.
        // Identical appearance with different behaviour is the Badge Contract's
        // own failure case; the contract is worth something only because "every
        // badge everywhere behaves identically" (click-anxiety-and-trust.md §IV).
        // One number, one place. The strip's ~60pt goes back to the island.
        .overlay {
            if pins.isEmpty && loadError == nil { ProgressView("Developing the island…") }
            if let loadError {
                Text(loadError).font(.footnote).foregroundStyle(.red).padding()
            }
        }
        .onMapCameraChange(frequency: .continuous) { context in
            // Throttle: only mutate state on MEANINGFUL camera change —
            // per-frame @State writes re-diffed every annotation per frame
            // (the clunk). Threshold: 2% span change or 5%-of-span pan.
            guard let old = visibleRegion else { visibleRegion = context.region; return }
            let new = context.region
            let spanDelta = abs(new.span.latitudeDelta - old.span.latitudeDelta) / old.span.latitudeDelta
            let panDelta = abs(new.center.latitude - old.center.latitude) / old.span.latitudeDelta
                         + abs(new.center.longitude - old.center.longitude) / old.span.longitudeDelta
            if spanDelta > 0.02 || panDelta > 0.05 {
                visibleRegion = new
            }
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            visibleRegion = context.region
        }
        .overlay {
            // Canvas metrics feed the ground-true stone scale.
            GeometryReader { geo in
                Color.clear
                    .onAppear { canvasSize = geo.size }
                    .onChange(of: geo.size) { _, s in canvasSize = s }
            }
            .allowsHitTesting(false)
        }
        .overlay {
            if loupeMode {
                LoupeOverlay(pins: visible.filter(\.isParticle), proxy: proxy) { hit in
                    examining = hit
                }
            }
        }
        // The floating magnifier that used to live bottom-left is GONE. It sat
        // in what is now the drawer's territory, and it was the second
        // magnifying-glass on one screen — the toolbar's opens Search, this one
        // toggled the loupe. Two identical icons with different outcomes is the
        // anxiety taxonomy's worst case ("Will this navigate? Will it expand?
        // The unknown is the enemy" — click-anxiety-and-trust.md §II), and a
        // redundancy violation besides (tenet 2). The loupe is a real, distinct
        // capability, so it MOVED to the toolbar with its own glyph rather than
        // being deleted.
        .sheet(item: $examining) { pin in
            DossierSheet(pin: pin)
                .presentationDetents([.large, .medium])
        }
        .sheet(item: $stackChoice) { stack in
            // The fan-out: every door this point holds, tier-ordered, each a
            // real profile — nothing buried, nothing untappable.
            NavigationStack {
                List(stack.pins) { p in
                    Button {
                        Haptics.touch()
                        stackChoice = nil
                        selected = p
                    } label: {
                        HStack {
                            Circle().fill(p.isFeatured ? Color.lofficielGold : Self.color(for: p.concierge_category))
                                .frame(width: 8, height: 8)
                            Text(p.displayName)
                            Spacer()
                            Text(p.concierge_category.replacingOccurrences(of: "_", with: " "))
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
                .navigationTitle("\(stack.count) at this address")
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
        }
        // ─── THE ISLAND'S DRAWER ─────────────────────────────────────────
        // An IN-HIERARCHY overlay, deliberately NOT a system sheet. I built it
        // as a `.sheet` first and it failed on device: with a sheet presented,
        // MapKit annotations stop receiving taps (SwiftUI overlays like the
        // chips still work — verified both ways), which kills the one
        // interaction this composition exists for. `presentationBackground-
        // Interaction` does not reach the map's own gesture recognisers.
        // This repo already knew: NavSheets.swift:9-11 uses an in-hierarchy
        // overlay for the reader's Contents/Grid because "a system sheet would
        // otherwise float above the overlay". Same lesson, same remedy.
        //
        // Two heights, dragged between — the reader's grammar, kept by hand.
        .overlay(alignment: .bottom) {
            IslandDock(pins: pins, selected: $selected, isolated: $activeCategories,
                       onFullDossier: { fullDossier = $0 },
                       onBrief: { navBrief = true },
                       onAgent: { showingAgent = true },
                       onOpenPage: { slug, page in openIssue = (slug, page); showingLibrary = true })
                .frame(height: dockHeight)
                .background(.ultraThinMaterial)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
                .overlay(alignment: .top) {
                    Capsule().fill(Color.roomInkFaint.opacity(0.5))
                        .frame(width: 40, height: 5).padding(.top, 8)
                }
                .shadow(color: .black.opacity(0.25), radius: 12, y: -2)
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onEnded { v in
                            let up = v.translation.height < -40 || v.predictedEndTranslation.height < -120
                            let down = v.translation.height > 40 || v.predictedEndTranslation.height > 120
                            guard up || down else { return }
                            Haptics.detent()
                            withAnimation(.easeOut(duration: 0.25)) { dockOpen = up }
                        }
                )
                .animation(.easeOut(duration: 0.25), value: dockOpen)
                .ignoresSafeArea(edges: .bottom)
        }
        // The deep Form stays where it was — the drawer carries the summary and
        // the badges; this is the full record when the reader asks for it.
        .sheet(item: $fullDossier) { pin in
            DossierSheet(pin: pin)
                .presentationDetents([.large, .medium])
        }
        // The map is the backdrop (operator): the brief and the thread are
        // GLASS over the living island, never a painted page.
        .sheet(isPresented: $navBrief) {
            NavigationStack { BriefView() }
                .presentationBackground(.ultraThinMaterial)
                .presentationDetents([.large])
        }
        .sheet(isPresented: $navRequests) {
            NavigationStack { RequestsView() }
                .presentationBackground(.ultraThinMaterial)
                .presentationDetents([.medium, .large])
        }
        // AN EVENT, NOT A PREDICATE. This was
        // `isPresented: Binding(get: { !houseGreeted })` — a derived condition
        // that wants to be presented CONTINUOUSLY until the flag flips, unlike
        // the other eight, which are discrete events. That asymmetry is why it
        // lost silently to an always-true sheet and cost the entire first-run
        // surface with no error anywhere: it was never "triggered", it was
        // "true", so whatever else claimed the slot simply won. Fired once on
        // appear instead, so it competes for the slot exactly like its peers.
        .sheet(isPresented: $showGreeting) {
            GreetingSheet(guestName: $guestName,
                          onEnter: { houseGreeted = true; showGreeting = false },
                          pinCount: pins.count)
                .presentationDetents([.medium])
                .interactiveDismissDisabled(false)
        }
        .onChange(of: showGreeting) { _, shown in
            // Dismissed by swipe rather than the button — still greeted.
            if !shown { houseGreeted = true }
        }
        .sheet(isPresented: $showingAgent) {
            AgentSheet()
        }
        .sheet(isPresented: $showingSearch) {
            SearchView()
        }
        .fullScreenCover(isPresented: $showingLibrary) {
            NavigationStack {
                MagazineShelfView(openSlug: openIssue?.slug, openPage: openIssue?.page ?? 1)
            }
        }
        .task {
            // Raise the greeting ONCE, as an event, before anything else can
            // claim the sheet slot.
            if !houseGreeted { showGreeting = true }
            #if DEBUG
            // Screenshot-loop hooks: open any surface on launch (simctl can't
            // tap). LOFFICIEL_DEBUG_ORG=<uuid>|house opens a profile;
            // LOFFICIEL_DEBUG_SCREEN=brief|requests|search|library|agent
            // opens that surface. Release ignores both.
            if let dbg = ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_ORG"] {
                selected = .bare(orgId: dbg == "house" ? Config.houseOrgId : dbg,
                                 name: dbg == "house" ? Config.houseOrgName : "…")
            }
            // …_ORG_FULL skips the drawer and opens the deep Form directly —
            // the drawer's "Open the full dossier" needs a tap simctl can't do.
            if let dbg = ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_ORG_FULL"] {
                fullDossier = .bare(orgId: dbg == "house" ? Config.houseOrgId : dbg,
                                    name: dbg == "house" ? Config.houseOrgName : "…")
            }
            switch ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SCREEN"] {
            case "brief":    navBrief = true
            case "requests": navRequests = true
            case "search":   showingSearch = true
            case "library", "reader": showingLibrary = true
            case "agent":    showingAgent = true
            default: break
            }
            #endif
            do {
                // The carried island arrives instantly; the live one swaps in
                // when the background refresh lands (and only if it differs).
                pins = try await ConciergeService.mapPins { fresh in pins = fresh }
                loadError = nil
            }
            catch { loadError = "The island didn't answer. Pull down or try again in a moment." }
            // First run online: silently carry the island so the next time
            // signal is bad, the whole directory is already on the phone.
            if !IslandStore.shared.isDownloaded {
                await ensureDirectory()
            }
            // A late success must retire the red line — the error used to
            // outlive the recovery and sit over a working map forever.
            if !pins.isEmpty { loadError = nil }
        }
        .navigationTitle("St Barth")
        .navigationBarTitleDisplayMode(.inline)
        // ONE call, at the root: every sheet this screen presents inherits it.
        // Replaces the nine per-sheet overrides (seven of them keyed to the map's
        // tile style). The reader's room is the only thing that decides.
        .preferredColorScheme(room.scheme)
    }

    /// One dot, full hand: tap = open (light click), long-press = the
    /// possibilities (the island's right-click). Generous tap target — the
    /// visible dot is small, the finger's landing zone is not.
    @ViewBuilder
    private func pinDot(_ pin: ConciergeService.MapPin, diameter: CGFloat) -> some View {
        // The store's face at chip scale, a seer stone otherwise. Category
        // speaks through tint/ring; featured is gold. Visual size is
        // ground-true; the finger's landing zone never shrinks with it.
        Group {
            if pin.concierge_category == "villa", chipScale {
                // Villas are multi-managed properties, not brands (operator:
                // the agency favicon on every villa was wrong) — the mark is
                // the house glyph, gold for the whole class.
                villaChip(diameter: max(diameter, 22), featured: pin.isFeatured)
            } else if let logo = pin.logo, chipScale {
                // Identity outranks the footprint conceit at street scale:
                // floor the chip at 26pt (the viewport cull keeps density sane).
                logoChip(logo, diameter: max(diameter, 26),
                         ring: Self.color(for: pin.concierge_category), featured: pin.isFeatured)
            } else {
                seerStone(diameter: diameter, ring: Self.color(for: pin.concierge_category), featured: pin.isFeatured)
            }
        }
            // Deeply embedded maisons glow — the island reads as the spectrum.
            .shadow(color: pin.isEmbedded ? Color.lofficielGold.opacity(0.9) : .clear,
                    radius: pin.isEmbedded ? 5 : 0)
            .frame(width: 34, height: 34)          // tap target ≫ stone
            .contentShape(Circle())
            .onTapGesture {
                Haptics.touch()
                selected = pin
            }
            .contextMenu {
                Button {
                    Haptics.touch(); selected = pin
                } label: { Label(pin.displayName, systemImage: "doc.text.magnifyingglass") }
                if let phone = pin.phone, !phone.isEmpty {
                    Button {
                        let digits = phone.filter { !$0.isWhitespace && $0 != "/" }
                        if let url = URL(string: "tel:\(digits.prefix(14))") { UIApplication.shared.open(url) }
                    } label: { Label("Call", systemImage: "phone") }
                }
                Button {
                    let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: pin.coordinate))
                    mapItem.name = pin.displayName
                    mapItem.openInMaps()
                } label: { Label("Directions", systemImage: "arrow.triangle.turn.up.right.circle") }
            } preview: {
                PinSheet(pin: pin)
            }
    }

    /// A point that holds several doors: the top org's face + an ink count
    /// badge. Tap fans out to the full list — the burial cure.
    @ViewBuilder
    private func stackDot(_ stack: PinStack) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let logo = stack.top.logo, chipScale {
                    logoChip(logo, diameter: max(stoneDiameter, 26),
                             ring: Self.color(for: stack.top.concierge_category), featured: stack.top.isFeatured)
                } else {
                    seerStone(diameter: max(stoneDiameter, 10),
                              ring: Self.color(for: stack.top.concierge_category), featured: stack.top.isFeatured)
                }
            }
            Text("\(stack.count)")
                .font(.system(size: 9, weight: .bold)).monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 4).padding(.vertical, 1.5)
                .background(Color.black.opacity(0.72), in: Capsule())
                .offset(x: 8, y: -7)
        }
        .frame(width: 40, height: 40)
        .contentShape(Circle())
        .onTapGesture {
            Haptics.touch()
            stackChoice = stack
        }
    }

    static func color(for category: String) -> Color {
        switch category {
        case "villa":            return Color(red: 0.85, green: 0.84, blue: 0.80)  // villa stone (was the retired gold)
        case "dining_nightlife": return .red
        case "retail":           return .purple
        case "experience":       return .blue
        case "transport":        return .teal
        case "provisioning":     return .green
        case "home_services":    return .brown
        default:                 return .gray
        }
    }
}

/// The pin's claims — same rooted grammar as the darkroom.
private struct PinSheet: View {
    let pin: ConciergeService.MapPin

    var body: some View {
        NavigationStack {
            Form {
                if let url = NukeImage.thumb(pin.lead_image, width: 640) {
                    Section {
                        CachedAsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color(.secondarySystemBackground)
                        }
                        .frame(maxWidth: .infinity, minHeight: 140, maxHeight: 140)
                        .clipped()
                        .listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    RootedValueView(label: "category",
                                    value: pin.concierge_category.replacingOccurrences(of: "_", with: " "),
                                    status: .attributed)
                    if let phone = pin.phone, !phone.isEmpty {
                        RootedValueView(label: "contact", value: phone, status: .attributed,
                                        onDrill: {
                                            let digits = phone.filter { !$0.isWhitespace }
                                            if let url = URL(string: "tel:\(digits)") {
                                                UIApplication.shared.open(url)
                                            }
                                        })
                    } else {
                        RootedValueView(label: "contact", value: "sourcing…", status: .pending)
                    }
                }
            }
            .navigationTitle(pin.displayName)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// ─── The island's drawer ─────────────────────────────────────────────────────
//
// The island now has the READER'S SHAPE: subject above, instrument below,
// everything expanding in place. Two problems this composition answers.
//
// 1. The front door's bottom third was ocean that earned nothing — the largest
//    region on the screen carrying no information (tenet 2: every element earns
//    its slot or is cut).
// 2. A pin tap threw a MODAL over the map. That is precisely the move the Badge
//    Contract exists to avoid: "Navigation replaces context. Expansion augments
//    context. The user's working memory doesn't have to release the old
//    information to absorb the new" (click-anxiety-and-trust.md §IV, Visual
//    Continuity). The island is the context; covering it to describe one pin
//    threw away the thing the pin was located in.
//
// At rest the drawer is the island's INDEX — the same categories the chips
// filter by, now as entry points that lead somewhere instead of only subtracting
// pins. Select a pin and the same drawer becomes that place. The map stays live
// underneath (`presentationBackgroundInteraction`), so nothing is ever covered.
struct IslandDock: View {
    let pins: [ConciergeService.MapPin]
    @Binding var selected: ConciergeService.MapPin?
    /// Empty = the whole island is on the map. Non-empty = only those categories.
    @Binding var isolated: Set<String>
    var onFullDossier: (ConciergeService.MapPin) -> Void
    var onBrief: () -> Void
    var onAgent: () -> Void
    /// Turn the book to a specific page of a specific issue.
    var onOpenPage: (String, Int) -> Void

    @State private var openKey: String?
    @State private var dossier: ConciergeService.Dossier?
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 12)
            Divider().overlay(Color.roomHairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let pin = selected { placeBody(pin) } else { indexBody }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Clearance for the pinned CTA below — without it the last row
                // ("Open the full dossier") sits under the footer divider.
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 76)
            }
            .scrollIndicators(.hidden)
            ctaFooter
        }
        .task(id: selected?.org_id) { await loadDossier() }
        .onChange(of: selected?.org_id) { _, _ in openKey = nil }
    }

    /// The house CTA, pinned to the drawer's foot. It used to float in a
    /// `safeAreaInset` at the bottom of the map — which is now the drawer's
    /// territory. Pinning it here keeps it reachable in BOTH drawer states and
    /// puts the primary action on the instrument, the same shape as the analyst
    /// dock's pinned totals row.
    /// NOTE: still an unlabelled mark. The copy is an owner decision (flagged
    /// twice now); this move fixes the collision, not the labelling.
    private var ctaFooter: some View {
        VStack(spacing: 0) {
            Divider().overlay(Color.roomHairline)
            Image("LOfficielWordmark")
                .resizable().renderingMode(.template).scaledToFit()
                .frame(height: 15)
                // The mark is NOT a datum, so it carries no accent (tenet 7 —
                // colour is data only; "the absence of color IS the design",
                // 01-foundations.md:171). Ink on plain glass; the wordmark is
                // legible because it is the wordmark, not because it is tinted.
                .foregroundStyle(Color.roomInk)
                .frame(maxWidth: .infinity, minHeight: 52)
                .glassEffect(.regular.interactive(), in: .capsule)
                .contentShape(Capsule())
                .onTapGesture { Haptics.touch(); onBrief() }
                .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 10) {
                    Haptics.press(); onAgent()
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .accessibilityElement()
                .accessibilityLabel("Start a brief with the house")
                .accessibilityHint("Double tap and hold to open the concierge")
                .accessibilityAddTraits(.isButton)
        }
    }

    // ── Header: the island, or the place ──────────────────────────────────
    @ViewBuilder
    private var header: some View {
        if let pin = selected {
            HStack(alignment: .center, spacing: 12) {
                BrandMark(brand: pin.displayName, logo: pin.logo,
                          category: pin.concierge_category, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pin.displayName).font(.didot(24)).foregroundStyle(Color.roomInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(IslandMapView.categoryLabel(pin.concierge_category))
                        .font(.avenir(11)).foregroundStyle(Color.roomInkSoft)
                }
                Spacer(minLength: 6)
                // Back to the index — reversible, the contract's second property.
                Button { Haptics.select(); selected = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.roomInk)
                        .frame(width: 44, height: 44)          // HIG floor
                        .glassEffect(.regular.interactive(), in: .circle)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to the island index")
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Eyebrow("The island")
                Text("\(pins.count) places").font(.didot(24)).monospacedDigit()
                    .foregroundStyle(Color.roomInk)
            }
        }
    }

    // ── At rest: the index. Categories are ENTRY POINTS, not just filters ──
    @ViewBuilder
    private var indexBody: some View {
        if pins.isEmpty {
            Text("The island hasn’t answered yet.")
                .font(.avenir(13)).foregroundStyle(Color.roomInkSoft)
        } else {
            ForEach(categories, id: \.slug) { cat in
                DepthBadge(key: "cat:\(cat.slug)", label: cat.label,
                           depth: "\(cat.count)", openKey: $openKey) {
                    // Real places, alphabetical — tapping one selects the pin,
                    // which swaps this same drawer to that place. No navigation.
                    VStack(alignment: .leading, spacing: 0) {
                        // THE FILTER, made explicit — deliberately NOT folded
                        // into the badge tap. Expansion must stay ADDITIVE ("I
                        // will show you more"); narrowing the map REMOVES pins,
                        // a different promise on a different surface. Merging
                        // them would rebuild the same-look-different-outcome
                        // problem the chips were deleted for, one layer down.
                        // So it gets its own control that says what it will do
                        // before it does it, and undoes itself on a second tap.
                        Button {
                            Haptics.touch()
                            withAnimation(.easeOut(duration: 0.2)) {
                                isolated = (isolated == [cat.slug]) ? [] : [cat.slug]
                            }
                        } label: {
                            let on = isolated == [cat.slug]
                            HStack(spacing: 7) {
                                Image(systemName: on ? "line.3.horizontal.decrease.circle.fill"
                                                     : "line.3.horizontal.decrease.circle")
                                    .font(.system(size: 13))
                                Text(on ? "Showing only these — show the whole island"
                                        : "Show only these on the map")
                                    .font(.avenir(11, .medium))
                                Spacer(minLength: 4)
                            }
                            .foregroundStyle(on ? Color.roomRed : Color.roomInkSoft)
                            .frame(minHeight: 44)                    // HIG floor
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(Color.roomHairline)
                        ForEach(places(in: cat.slug).prefix(60), id: \.org_id) { p in
                            Button { Haptics.select(); selected = p } label: {
                                HStack(spacing: 9) {
                                    Circle().fill(IslandMapView.color(for: p.concierge_category))
                                        .frame(width: 6, height: 6)
                                    Text(p.displayName).font(.avenir(12))
                                        .foregroundStyle(Color.roomInk)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                }
                                .frame(minHeight: 44)                 // HIG floor
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider().overlay(Color.roomHairline)
                        }
                        if places(in: cat.slug).count > 60 {
                            // Honest about the cap rather than silently truncating.
                            Text("Showing 60 of \(places(in: cat.slug).count) — search for the rest.")
                                .font(.avenir(10)).foregroundStyle(Color.roomInkFaint)
                                .padding(.top, 8)
                        }
                    }
                }
            }
        }
    }

    // ── Selected: the place, from its real dossier ─────────────────────────
    @ViewBuilder
    private func placeBody(_ pin: ConciergeService.MapPin) -> some View {
        if let phone = pin.phone, !phone.isEmpty {
            detail("Phone", phone)
        }
        if let mag = dossier?.magazine, mag.total > 0 {
            DepthBadge(key: "mag", label: "In the magazine",
                       depth: "\(mag.total) pages · \(mag.issues) \(mag.issues == 1 ? "issue" : "issues")",
                       openKey: $openKey) {
                // SHOW THE PAGES. The badge promises "20 pages"; the expansion
                // has to deliver twenty pages, not a second number describing
                // them. Every page is rendered from the issue it appears in —
                // `by_issue[].slug` + `by_issue[].pages[]` through the same
                // render endpoint the reader uses — and tapping one turns the
                // book to it. Tenet 1: a datum you can't drill is a failure.
                VStack(alignment: .leading, spacing: 14) {
                    if let ads = mag.ads, ads > 0, let ed = mag.editorial, ed > 0 {
                        Text("\(ads) advertising · \(ed) editorial")
                            .font(.avenir(11)).foregroundStyle(Color.roomInkFaint)
                    }
                    ForEach(mag.by_issue.prefix(8), id: \.slug) { issue in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                Text(issue.title ?? issue.slug)
                                    .font(.avenir(11, .semibold)).foregroundStyle(Color.roomInk)
                                if let d = issue.date, d.count >= 4 {
                                    Text(String(d.prefix(4)))
                                        .font(.avenir(10)).monospacedDigit()
                                        .foregroundStyle(Color.roomInkFaint)
                                }
                                Spacer(minLength: 4)
                                Text("\(issue.pages.count) \(issue.pages.count == 1 ? "page" : "pages")")
                                    .font(.avenir(10)).monospacedDigit()
                                    .foregroundStyle(Color.roomInkFaint)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(issue.pages.prefix(24), id: \.self) { p in
                                        Button {
                                            Haptics.select()
                                            onOpenPage(issue.slug, p)
                                        } label: {
                                            VStack(spacing: 3) {
                                                CachedAsyncImage(
                                                    url: MagazineService.pageRenderURL(
                                                        slug: issue.slug, page: p, width: 240)
                                                ) { img in
                                                    img.resizable().scaledToFit()
                                                } placeholder: {
                                                    Color.roomHairline.aspectRatio(0.707, contentMode: .fit)
                                                }
                                                .frame(width: 62, height: 88)
                                                .clipShape(RoundedRectangle(cornerRadius: 3))
                                                .overlay(RoundedRectangle(cornerRadius: 3)
                                                    .stroke(Color.roomHairline, lineWidth: 1))
                                                Text("p. \(p)")
                                                    .font(.avenir(9)).monospacedDigit()
                                                    .foregroundStyle(Color.roomInkFaint)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    if mag.by_issue.count > 8 {
                        Text("Showing 8 of \(mag.by_issue.count) issues.")
                            .font(.avenir(10)).foregroundStyle(Color.roomInkFaint)
                    }
                }
            }
        }
        if let products = dossier?.products, !products.isEmpty {
            DepthBadge(key: "products", label: "Products",
                       depth: "\(products.count)", openKey: $openKey) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(products.prefix(40)) { p in
                        HStack(spacing: 8) {
                            Text(p.name).font(.avenir(12)).foregroundStyle(Color.roomInk).lineLimit(1)
                            Spacer(minLength: 6)
                            if let price = p.price {
                                Text("\(p.currency ?? "€")\(Int(price))")
                                    .font(.avenir(11)).monospacedDigit()
                                    .foregroundStyle(Color.roomInkFaint)
                            }
                        }
                        .frame(minHeight: 44)
                        Divider().overlay(Color.roomHairline)
                    }
                }
            }
        }
        if let photos = dossier?.photos, !photos.isEmpty {
            DepthBadge(key: "photos", label: "Photographs",
                       depth: "\(photos.count)", openKey: $openKey) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(photos.prefix(20), id: \.self) { url in
                            CachedAsyncImage(url: URL(string: url)) { img in
                                img.resizable().scaledToFill()
                            } placeholder: { Color.roomHairline }
                            .frame(width: 96, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
        }
        if loading && dossier == nil {
            Text("Reading the record…").font(.avenir(11)).foregroundStyle(Color.roomInkFaint)
        } else if dossier?.carried == true {
            // NOT the same sentence as an empty record, and it must never be:
            // the stub cannot see the magazine layer at all, so "nothing on the
            // record" would be the app stating a falsehood about its own best
            // data. Say what is actually true — this is the carried copy.
            Text("Carried record — the magazine and the measure need signal.")
                .font(.avenir(12)).foregroundStyle(Color.roomInkSoft)
        } else if dossier != nil, (dossier?.magazine?.total ?? 0) == 0,
                  (dossier?.products.isEmpty ?? true), (dossier?.photos.isEmpty ?? true) {
            // Absent layers say so — never a placeholder (tenet 8).
            Text("Nothing on the record for this door yet.")
                .font(.avenir(12)).foregroundStyle(Color.roomInkSoft)
        }
        Button { Haptics.select(); onFullDossier(pin) } label: {
            HStack(spacing: 6) {
                Text("Open the full dossier").font(.avenir(12, .medium))
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(Color.roomRed)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func detail(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k.uppercased()).font(.avenir(9, .medium)).kerning(0.8)
                .foregroundStyle(Color.roomInkFaint)
            Spacer(minLength: 8)
            Text(v).font(.avenir(12)).foregroundStyle(Color.roomInk)
        }
        .frame(minHeight: 30)
    }

    // ── Derived, from the same array the map draws ─────────────────────────
    private var categories: [(slug: String, label: String, count: Int)] {
        Dictionary(grouping: pins, by: \.concierge_category)
            .map { (slug: $0.key, label: IslandMapView.categoryLabel($0.key), count: $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.slug < $1.slug }
    }
    private func places(in slug: String) -> [ConciergeService.MapPin] {
        pins.filter { $0.concierge_category == slug }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    private func loadDossier() async {
        dossier = nil
        guard let pin = selected else { return }
        loading = true; defer { loading = false }
        // The carried stub carries no magazine, so the drawer would show a
        // maison with 119 pages in L'Officiel as "nothing on the record".
        // `onRefresh` upgrades it in place the moment the record answers.
        do {
            dossier = try await ConciergeService.dossier(orgId: pin.org_id) { net in
                dossier = net
            }
        } catch {
            Diagnostics.degraded("drawer dossier", subject: pin.org_id, error)
            dossier = nil
        }
    }
}
