// HubView.swift — the map is the hub; everything else is a descent from it.
//
// NAV_RESTRUCTURE_PLAN: one spine. The island fills the screen; a glass header
// carries the island's live numbers (each opens its definition); a kind filter
// narrows the pins; a drawer holds the latest bookings and tonight. Every pin
// and every card opens its dossier. The reading room, the requests tray and
// "What's new" are one tap from here and always come back here.

import SwiftUI
import MapKit

struct HubView: View {
    @State private var live = IslandLive.shared
    @State private var requests = RequestStore.shared
    @State private var kinds: Set<PinKind> = []          // empty = all
    @State private var opened: IslandPin?
    @State private var focus: IslandPin?
    @State private var drawer: DrawerTab = .bookings
    @State private var drawerOpen = false
    @State private var showTray = false
    @State private var showNews = false
    @State private var showLibrary = false
    @AppStorage("mapImagery") private var imagery = false
    @AppStorage("whatsNewSeen") private var whatsNewSeen = ""
    @Environment(\.scenePhase) private var phase

    enum DrawerTab: String, CaseIterable { case bookings = "Latest bookings", tonight = "Tonight" }

    private var visiblePins: [IslandPin] {
        kinds.isEmpty ? live.pins : live.pins.filter { kinds.contains($0.kind) }
    }
    private var kindCounts: [(PinKind, Int)] {
        PinKind.allCases.map { k in (k, live.pins.filter { $0.kind == k }.count) }.filter { $0.1 > 0 }
    }

    var body: some View {
        ZStack(alignment: .top) {
            ClusterMap(pins: visiblePins, imagery: imagery, focus: focus) { pin in
                opened = pin
            }
            .ignoresSafeArea()

            VStack(spacing: 8) {
                topBar
                IslandHeader(live: live)
                kindFilter
                if live.pins.isEmpty { pinsChip }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)

        }
        .overlay(alignment: .bottom) { drawerView }
        .sheet(item: $opened) { pin in
            UnitDossier(pin: pin, onShowOnMap: { p in opened = nil; focus = p })
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .sheet(isPresented: $showTray) { NavigationStack { RequestsTray() } }
        .sheet(isPresented: $showNews) { WhatsNewSheet().onDisappear { whatsNewSeen = WhatsNew.build } }
        .fullScreenCover(isPresented: $showLibrary) {
            NavigationStack { MagazineShelfView() }
        }
        .task {
            let t0 = Date()
            #if DEBUG
            if ProcessInfo.processInfo.environment["LOFFICIEL_RESET_CACHE"] == "1" {
                try? FileManager.default.removeItem(at: IslandCache.dir)
            }
            #endif
            live.loadCached()
            Diagnostics.mark("hub.cache", since: t0, count: live.pins.count)
            await live.refreshAll()
            Diagnostics.mark("hub.network", since: t0, count: live.pins.count)
            live.startRealtime()
            await requests.refresh()
            #if DEBUG
            applyDebugHooks()
            #endif
        }
        .onChange(of: phase) { _, p in
            if p == .active { Task { await live.refreshAll(); await requests.refresh() } }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    // ─── Top bar: marks only ────────────────────────────────────────────────

    private var topBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                logoBall
                Spacer()
                if Brand.magazineEnabled {
                    iconButton("books.vertical", id: "hub.library", label: "Reading room") { showLibrary = true }
                }
                iconButton(imagery ? "map" : "globe.americas.fill", id: "hub.imagery",
                           label: imagery ? "Plain map" : "Satellite") { imagery.toggle() }
                iconButton("tray", id: "hub.requests", label: "Requests",
                           badge: requests.requests.filter { !RequestLadder.isClosed($0.status) }.count) { showTray = true }
            }
        }
    }

    /// Pins not here yet: a small chip, never a card over the sources that did load.
    private var pinsChip: some View {
        Button { Task { await live.refreshAll() } } label: {
            HStack(spacing: 6) {
                if live.failures["pins"] != nil {
                    Image(systemName: "arrow.clockwise")
                    Text("Map pins didn't load · tap to retry")
                } else {
                    ProgressView().controlSize(.mini)
                    Text("Loading map pins…")
                }
            }
            .font(.caption.weight(.medium))
        }
        .buttonStyle(.glass)
        .tint(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("hub.pins.status")
    }

    /// The mark: a clear system-glass ball, nothing drawn on it. Opens What's new.
    private var logoBall: some View {
        Button { Haptics.touch(); showNews = true } label: {
            Color.clear.frame(width: 26, height: 26)
                .overlay(alignment: .topTrailing) {
                    if whatsNewSeen != WhatsNew.build {
                        Circle().fill(Color.lofficielRed).frame(width: 9, height: 9).offset(x: 9, y: -9)
                    }
                }
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel("St Barth · What's new")
        .accessibilityIdentifier("hub.whatsnew")
    }

    private func iconButton(_ glyph: String, id: String, label: String, badge: Int = 0,
                            action: @escaping () -> Void) -> some View {
        Button { Haptics.touch(); action() } label: {
            Image(systemName: glyph)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 24, height: 24)
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.lofficielRed))
                            .offset(x: 10, y: -10)
                    }
                }
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .tint(.primary)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    // ─── Kind filter ────────────────────────────────────────────────────────

    private var kindFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(kindCounts, id: \.0) { kind, n in
                        filterChip(kind, n)
                        .accessibilityLabel("\(kind.plural), \(n)")
                        .accessibilityIdentifier("filter.\(kind.rawValue)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A kind chip: plain glass when off, the house red when it's the shown kind.
    @ViewBuilder private func filterChip(_ kind: PinKind, _ n: Int) -> some View {
        let on = kinds.contains(kind)
        let chip = Button {
            Haptics.select()
            if on { kinds.remove(kind) } else { kinds.insert(kind) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: kind.glyph)
                Text("\(n)").monospacedDigit()
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 2).frame(height: 18)
        }
        .buttonBorderShape(.capsule)
        if on { chip.buttonStyle(.glassProminent).tint(Color.lofficielRed) }
        else { chip.buttonStyle(.glass).tint(.primary) }
    }

    // ─── Drawer ─────────────────────────────────────────────────────────────

    private var drawerView: some View {
        VStack(spacing: 0) {
            Capsule().fill(.secondary.opacity(0.5)).frame(width: 36, height: 5).padding(.top, 8)
            Picker("", selection: $drawer) {
                ForEach(DrawerTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .accessibilityIdentifier("drawer.tabs")
            Group {
                switch drawer {
                case .bookings: BookingFeed(cards: live.feed, pins: live.pins,
                                            failure: live.failures["feed"]) { card in open(unit: card.unitId) }
                case .tonight: TonightList(live: live) { pin in opened = pin }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: drawerOpen ? 520 : 250)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .gesture(DragGesture(minimumDistance: 10).onEnded { v in
            let up = v.translation.height < -40, down = v.translation.height > 40
            guard up || down else { return }
            Haptics.detent()
            withAnimation(.snappy(duration: 0.25)) { drawerOpen = up }
        })
        .accessibilityIdentifier("hub.drawer")
    }

    private func open(unit: String) {
        if let p = live.pins.first(where: { $0.id == unit }) { opened = p; return }
        // A booked unit with no coordinates still has a dossier.
        opened = IslandPin(id: unit, kind: .villa, name: "Villa", area: nil, lat: 0, lon: 0, bedrooms: nil,
                           state: .unknown, metric: nil, asOf: nil, orgId: nil)
    }

    #if DEBUG
    private func applyDebugHooks() {
        let env = ProcessInfo.processInfo.environment
        if let u = env["LOFFICIEL_DEBUG_UNIT"] { open(unit: u == "first" ? (live.pins.first { $0.kind == .villa }?.id ?? "") : u) }
        switch env["LOFFICIEL_DEBUG_SCREEN"] {
        case "requests": showTray = true
        case "whatsnew": showNews = true
        case "library": showLibrary = true
        case "tonight": drawer = .tonight; drawerOpen = true
        case "drawer": drawerOpen = true
        default: break
        }
        if let k = env["LOFFICIEL_DEBUG_KIND"], let kind = PinKind(rawValue: k) { kinds = [kind] }
    }
    #endif
}

// ─── The glass header ───────────────────────────────────────────────────────

struct IslandHeader: View {
    let live: IslandLive

    var body: some View {
        let datums = HeaderDatums.build(live.facts)
        if !datums.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(datums) { d in DatumTile(datum: d, compact: true) }
                }
                HStack(spacing: 6) {
                    Circle().fill(live.realtimeOn ? Color.green : Color.secondary).frame(width: 6, height: 6)
                    Text(asOfLine).font(.system(size: 10)).foregroundStyle(.secondary)
                        .accessibilityIdentifier("header.asof")
                }
            }
            .padding(12)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            .accessibilityIdentifier("hub.header")
        }
    }

    private var asOfLine: String {
        let newest = live.facts.values.compactMap(\.asOf).max()
        var s = "Data as of \(AsOf.absolute(newest))"
        if live.realtimeOn { s += " · live updates on" }
        if let sig = live.lastSignal { s += " · last change \(AsOf.relative(sig))" }
        return s
    }
}

/// The header's four numbers, in plain words. Order is fixed; a missing fact is left out.
enum HeaderDatums {
    static func build(_ f: [String: IslandFact]) -> [Datum] {
        var out: [Datum] = []
        if let s = f["stays_booked_since_snapshot"] {
            let v = f["stays_booked_value"]
            out.append(Datum(
                key: "header.stays_booked", label: s.value == 1 ? "new stay booked" : "new stays booked",
                value: Fmt.count(s.value),
                definition: "Villa stays that turned from free to taken on the public calendars between the last two daily reads. "
                    + (v.map { "Together they are worth about \(Fmt.usd($0.value)) at the agencies' published rates. That value is an estimate: the real price is agreed privately." } ?? ""),
                cite: s.source ?? "booking_event (daily calendar read)",
                asOf: s.asOf, isEstimate: false, method: s.method))
            if let v {
                out.append(Datum(
                    key: "header.stays_value", label: "their value",
                    value: Fmt.usd(v.value),
                    definition: "Nights booked × the agency's published nightly rate for that season, summed over the stays booked since the last read. Published rates, not the price paid, so this is an estimate.",
                    cite: v.source ?? "booking_event × v_unit_rates", asOf: v.asOf, isEstimate: true, method: v.method))
            }
        }
        if let t = f["tonight_villa_fill"] {
            out.append(Datum(
                key: "header.tonight_villas", label: "villas taken tonight",
                value: Fmt.pct(t.value),
                definition: "Share of the villas whose calendars we can read that are taken tonight. A villa counts as taken when any calendar we read for it (agency or booking site) blocks tonight; villas no calendar covers are left out.",
                cite: t.source ?? "island.calendar_span (newest read per listing)", asOf: t.asOf, isEstimate: t.isEstimate, method: t.method))
        }
        if let n = f["nye_villa_fill"] {
            out.append(Datum(
                key: "header.nye_fill", label: "villas taken NYE",
                value: Fmt.pct(n.value),
                definition: "Share of the villas whose calendars we can read that are taken on the night of 31 December.",
                cite: n.source ?? "availability_observation", asOf: n.asOf, isEstimate: n.isEstimate, method: n.method))
        }
        if let r = f["tonight_restaurant_fill"] {
            out.append(Datum(
                key: "header.tonight_tables", label: "tables taken tonight",
                value: Fmt.pct(r.value),
                definition: "Share of tonight's online-bookable covers already taken, across the restaurants whose booking pages we read at 16:00. Restaurants that only take requests are not counted.",
                cite: r.source ?? "restaurant covers (SevenRooms, Zenchef)", asOf: r.asOf, isEstimate: r.isEstimate, method: r.method))
        }
        if let p = f["people_on_island"] {
            let range = (p.low != nil && p.high != nil) ? " The range is \(Fmt.count(p.low))–\(Fmt.count(p.high))." : ""
            // The counter is for one named night ("night of YYYY-MM-DD" in its method).
            let night = p.method.flatMap { m in m.range(of: #"night of (\d{4}-\d{2}-\d{2})"#, options: .regularExpression).map { String(m[$0].suffix(10)) } }
            let nightWords = night.map { $0.hasSuffix("-12-31") ? " NYE" : " \(Fmt.day(LooseDate.parse($0)))" } ?? ""
            out.append(Datum(
                key: "header.people", label: "people here\(nightWords)",
                value: Fmt.count(p.value),
                definition: "Residents, seasonal workers and visitors in villas, hotels and on boats, added up from their sources. It is an estimate, not a count." + range,
                cite: p.source ?? "INSEE, CPS, villa and hotel calendars, harbour capacity", asOf: p.asOf, isEstimate: true, method: p.method))
        }
        return out
    }
}
