// HubView.swift — villas and tables on the map, opened from Plans.
//
// The island fills the screen; the chips narrow the pins; the drawer lists
// tonight's parties and tables. Every pin opens its dossier. The reading room
// and the requests tray are one tap from here and always come back here.

import SwiftUI
import MapKit

struct HubView: View {
    @State private var live = IslandLive.shared
    @State private var requests = RequestStore.shared
    @State private var kinds: Set<PinKind> = []          // empty = all
    @State private var opened: IslandPin?
    @State private var focus: IslandPin?
    @State private var drawerOpen = false
    @State private var showTray = false
    @State private var showLibrary = false
    @AppStorage("mapImagery") private var imagery = false
    @Environment(\.scenePhase) private var phase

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
        .navigationTitle("Villas and tables")
        .navigationBarTitleDisplayMode(.inline)
        // The map runs under the bar, so the title needs paper behind it.
        .toolbarBackground(Color.roomBackground, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
    }

    // ─── Top bar: marks only ────────────────────────────────────────────────

    private var topBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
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
                Text("\(kind.plural) \(n)").monospacedDigit()
            }
            .font(.avenir(14, .medium))
            .frame(minHeight: 30)
        }
        .buttonBorderShape(.capsule)
        if on { chip.buttonStyle(.glassProminent).tint(Color.lofficielRed) }
        else { chip.buttonStyle(.glass).tint(.primary) }
    }

    // ─── Drawer ─────────────────────────────────────────────────────────────

    private var drawerView: some View {
        VStack(spacing: 0) {
            Capsule().fill(.secondary.opacity(0.5)).frame(width: 36, height: 5).padding(.top, 8)
            Text("Tonight").font(.avenir(17, .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .accessibilityAddTraits(.isHeader)
            TonightList(live: live) { pin in opened = pin }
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

    #if DEBUG
    private func open(unit: String) {
        if let p = live.pins.first(where: { $0.id == unit }) { opened = p; return }
        // A booked unit with no coordinates still has a dossier.
        opened = IslandPin(id: unit, kind: .villa, name: "Villa", area: nil, lat: 0, lon: 0, bedrooms: nil,
                           state: .unknown, metric: nil, asOf: nil, orgId: nil)
    }

    private func applyDebugHooks() {
        let env = ProcessInfo.processInfo.environment
        if let u = env["LOFFICIEL_DEBUG_UNIT"] { open(unit: u == "first" ? (live.pins.first { $0.kind == .villa }?.id ?? "") : u) }
        switch env["LOFFICIEL_DEBUG_SCREEN"] {
        case "requests": showTray = true
        case "library": showLibrary = true
        case "tonight", "drawer": drawerOpen = true
        default: break
        }
        if let k = env["LOFFICIEL_DEBUG_KIND"], let kind = PinKind(rawValue: k) { kinds = [kind] }
    }
    #endif
}
