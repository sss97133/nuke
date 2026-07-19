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
    @State private var activeCategories: Set<String> = [
        "villa", "dining_nightlife", "retail", "experience",
    ]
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
    @AppStorage("houseGreeted") private var houseGreeted = false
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
        return .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 17.905, longitude: -62.83),
            span: MKCoordinateSpan(latitudeDelta: 0.075, longitudeDelta: 0.11)))
    }()

    private var visible: [ConciergeService.MapPin] {
        activeCategories.isEmpty ? pins : pins.filter { activeCategories.contains($0.concierge_category) }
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

    @ViewBuilder
    private func categoryChip(_ chip: (slug: String, label: String, count: Int)) -> some View {
        let isOn = activeCategories.contains(chip.slug)
        Button {
            Haptics.touch()
            if isOn { activeCategories.remove(chip.slug) } else { activeCategories.insert(chip.slug) }
        } label: {
            HStack(spacing: 6) {
                // The dot IS the island's legend — this is the exact colour the
                // category's pins carry on the map. It stays for that reason and
                // no other: tenet 7, colour is data. Remove it and the pin
                // colours have no key anywhere in the app.
                Circle().fill(Self.color(for: chip.slug)).frame(width: 7, height: 7)
                Text(chip.label)
                    .font(.avenir(12, .medium))
                    .foregroundStyle(.white)
                Text("\(chip.count)")
                    .font(.avenir(11)).monospacedDigit()
                    .foregroundStyle(.white.opacity(isOn ? 0.75 : 0.45))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)                       // HIG 44pt floor (was 28pt)
            // `.interactive()`: measured on device, glass without it registers
            // no press at all (mean |Δ| 1.15 vs 12.83).
            .glassEffect(isOn ? .regular.tint(Color.lofficielGold.opacity(0.45)).interactive()
                              : .regular.interactive(),
                         in: .capsule)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(chip.label), \(chip.count) places")
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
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
                    Image(systemName: "tray")
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Haptics.touch()
                    showingSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Haptics.touch()
                    showingLibrary = true
                } label: {
                    Image(systemName: "books.vertical")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await ensureDirectory(force: true) }
                } label: {
                    switch directoryState {
                    case .downloading: ProgressView()
                    case .carried:     Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.lofficielGold)
                    case .none:        Image(systemName: "arrow.down.circle")
                    }
                }
                .disabled(directoryState == .downloading)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    imagery.toggle()
                } label: {
                    Image(systemName: imagery ? "map" : "globe.americas.fill")
                }
            }
        }
        .overlay(alignment: .top) {
            if !pins.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach(categoryChips, id: \.slug) { chip in
                                categoryChip(chip)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.top, 8)
                    }
                }
                // The strip ran off the right edge mid-word with nothing to say
                // there was more — the reader read it as broken, not scrollable.
                // A trailing fade is the scroll affordance (and the leading one
                // appears only once you've scrolled off the start).
                .mask(
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.88),
                        .init(color: .clear, location: 1.0),
                    ], startPoint: .leading, endPoint: .trailing)
                )
            }
        }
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
        .overlay(alignment: .bottomLeading) {
            Button {
                loupeMode.toggle()
                loupeMode ? Haptics.press() : Haptics.touch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .frame(width: 46, height: 46)
                    .glassEffect(loupeMode ? .regular.tint(Color.lofficielGold.opacity(0.5)) : .regular, in: .circle)
            }
            .padding(.leading)
            .padding(.bottom, 64)
        }
        .sheet(item: $selected) { pin in
            DossierSheet(pin: pin)
                .presentationDetents([.large, .medium])
        }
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
        .safeAreaInset(edge: .bottom) {
            // The monogram is the action (operator's call): tap = the brief,
            // hold = the agent on your own subscription (first-haptic key
            // onboarding). No jargon on the button.
            Image("LOfficielWordmark")
                .resizable()
                .renderingMode(.template)
                .scaledToFit()
                .frame(height: 17)
                .foregroundStyle(Color.lofficielGold)
                .frame(maxWidth: .infinity, minHeight: 52)
                .glassEffect(.regular.tint(Color.lofficielGold.opacity(0.28)).interactive(), in: .capsule)
                .contentShape(Capsule())
                // A Button, not a bare tap gesture: it cancels when the finger
                // slides off (a tap gesture does not), carries the button trait
                // for VoiceOver / Switch Control, and is focusable by keyboard.
                .onTapGesture { Haptics.touch(); navBrief = true }
                // `maximumDistance` was never set, so the 0.45s timer fired even
                // when the finger had already left the control — reproduced on
                // device: a 0.4s hold plus a drag away still opened the agent
                // sheet. System long-presses cancel on drag-off; this now does.
                // NOTE: this makes the hidden gesture behave correctly. It does
                // NOT make it discoverable — there is still no affordance saying
                // the hold exists. That needs an owner decision (see report).
                .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 10) {
                    Haptics.press()
                    showingAgent = true
                }
                // The mark is not a label. Until the copy is decided, at least
                // name the control for assistive tech instead of announcing an
                // unlabelled image.
                .accessibilityElement()
                .accessibilityLabel("Start a brief with the house")
                .accessibilityHint("Double tap and hold to open the concierge")
                .accessibilityAddTraits(.isButton)
                .padding(.horizontal)
                .padding(.bottom, 6)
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
        .sheet(isPresented: Binding(get: { !houseGreeted }, set: { if $0 == false { houseGreeted = true } })) {
            GreetingSheet(guestName: $guestName, onEnter: { houseGreeted = true }, pinCount: pins.count)
                .presentationDetents([.medium])
                .interactiveDismissDisabled(false)
        }
        .sheet(isPresented: $showingAgent) {
            AgentSheet()
        }
        .sheet(isPresented: $showingSearch) {
            SearchView()
        }
        .fullScreenCover(isPresented: $showingLibrary) {
            NavigationStack { MagazineShelfView() }
        }
        .task {
            #if DEBUG
            // Screenshot-loop hooks: open any surface on launch (simctl can't
            // tap). LOFFICIEL_DEBUG_ORG=<uuid>|house opens a profile;
            // LOFFICIEL_DEBUG_SCREEN=brief|requests|search|library|agent
            // opens that surface. Release ignores both.
            if let dbg = ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_ORG"] {
                selected = .bare(orgId: dbg == "house" ? Config.houseOrgId : dbg,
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
        case "villa":            return .lofficielGold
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
