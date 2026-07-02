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
    @State private var activeCategories: Set<String> = []
    @AppStorage("mapImagery") private var imagery = false   // standard ↔ satellite
    @State private var loupeMode = false                     // the jeweler's glass
    @State private var examining: ConciergeService.MapPin?  // loupe release target
    /// The electron rule: at distance the island is a probability cloud
    /// (heat, colored by source data); zooming collapses it into particles.
    @State private var visibleRegion: MKCoordinateRegion?
    /// The thermal field, computed only when the camera RESTS — radiance
    /// never swims under a gesture; it glows back in when the map settles.
    @State private var thermalGrid: DensityField.Grid?
    @State private var contoursVisible = false
    @State private var canvasSize: CGSize = .zero
    @State private var navBrief = false        // L'O tap → the brief
    @State private var showingAgent = false    // L'O hold → the agent

    // St Barth, whole-island frame.
    private static let island = MapCameraPosition.region(
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 17.905, longitude: -62.83),
            span: MKCoordinateSpan(latitudeDelta: 0.075, longitudeDelta: 0.11)
        )
    )

    private var visible: [ConciergeService.MapPin] {
        activeCategories.isEmpty ? pins : pins.filter { activeCategories.contains($0.concierge_category) }
    }

    /// Zoom factor 0…1: 0 = whole-island (cloud), 1 = street level (particles).
    private var collapse: Double {
        guard let span = visibleRegion?.span.latitudeDelta else { return 0 }
        return min(1, max(0, (0.055 - span) / 0.035))
    }

    /// Thermal mode: the dark ground + radiance; daylight returns on zoom.
    private var thermalMode: Bool { collapse < 0.55 && !imagery }

    /// Particles: address-grade only, and non-featured dots only materialize
    /// as the cloud collapses. Featured are always particles — the house's
    /// editorial layer never dissolves (as reticles under thermal).
    private var particles: [ConciergeService.MapPin] {
        let base = visible.filter { $0.isParticle && ($0.isFeatured || collapse > 0.55) }
        // Viewport cull + cap: only pins in (padded) view, max 220 — SwiftUI
        // annotation diffing is the frame-rate ceiling, not MapKit.
        guard let r = visibleRegion else { return Array(base.prefix(220)) }
        let latPad = r.span.latitudeDelta * 0.6, lonPad = r.span.longitudeDelta * 0.6
        let culled = base.filter {
            abs($0.lat - r.center.latitude) < latPad && abs($0.lon - r.center.longitude) < lonPad
        }
        return Array(culled.prefix(220))
    }

    /// Thermal marker: the seer stone over the pin's own emission.
    @ViewBuilder
    private func pinReticle(_ pin: ConciergeService.MapPin) -> some View {
        seerStone(diameter: 16, ring: Color.lofficielGold, featured: pin.isFeatured)
            .frame(width: 36, height: 36)
            .contentShape(Circle())
            .onTapGesture {
                Haptics.touch()
                selected = pin
            }
    }

    /// The seer stone — a clear orb: untinted interactive glass, a specular
    /// glint high-left, a gradient hairline rim. Category speaks only through
    /// the faint outer ring; featured stones carry the gold whisper.
    @ViewBuilder
    func seerStone(diameter: CGFloat, ring: Color, featured: Bool) -> some View {
        ZStack {
            Circle().fill(.clear)
                .frame(width: diameter, height: diameter)
                .glassEffect(.regular.interactive(), in: .circle)
            Circle()
                .strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.05)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.8
                )
                .frame(width: diameter, height: diameter)
            Circle().fill(.white.opacity(0.85))
                .frame(width: diameter * 0.16, height: diameter * 0.16)
                .blur(radius: 0.4)
                .offset(x: -diameter * 0.22, y: -diameter * 0.22)
            if featured {
                Circle()
                    .strokeBorder(Color.lofficielGold.opacity(0.8), lineWidth: 1.1)
                    .frame(width: diameter + 4, height: diameter + 4)
            } else {
                Circle()
                    .strokeBorder(ring.opacity(0.5), lineWidth: 0.9)
                    .frame(width: diameter + 3, height: diameter + 3)
            }
        }
    }

    private var presentCategories: [String] {
        Array(Set(pins.map(\.concierge_category))).sorted()
    }

    var body: some View {
        MapReader { proxy in
            mapBody(proxy)
        }
    }

    @ViewBuilder
    private func mapBody(_ proxy: MapProxy) -> some View {
        Map(initialPosition: Self.island) {
            ForEach(particles) { pin in
                if pin.isFeatured {
                    // The house's editorial layer — the only names on the island.
                    // Thermal mode: a thin FLIR instrument ring over the pin's own
                    // emission spike in the field. Daylight: the gold puck.
                    Annotation(pin.name, coordinate: pin.coordinate) {
                        if thermalMode {
                            pinReticle(pin)
                        } else {
                            pinDot(pin, size: 14, fill: Color.lofficielGold, stroke: 2)
                                .shadow(radius: 2)
                        }
                    }
                } else {
                    Annotation(pin.name, coordinate: pin.coordinate) {
                        pinDot(pin, size: 9, fill: Self.color(for: pin.concierge_category), stroke: 1)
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
                        ForEach(presentCategories, id: \.self) { cat in
                            let isOn = activeCategories.contains(cat)
                            Button {
                                Haptics.touch()
                                if isOn { activeCategories.remove(cat) } else { activeCategories.insert(cat) }
                            } label: {
                                HStack(spacing: 5) {
                                    Circle().fill(Self.color(for: cat)).frame(width: 7, height: 7)
                                    Text(cat.replacingOccurrences(of: "_", with: " "))
                                        .font(.caption)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .glassEffect(isOn ? .regular.tint(Color.lofficielGold.opacity(0.45)) : .regular, in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                        .padding(.horizontal)
                        .padding(.top, 8)
                    }
                }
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
            if contoursVisible { withAnimation(.easeOut(duration: 0.15)) { contoursVisible = false } }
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
            recomputeContours()
        }
        .overlay {
            // The cartographer's heat: gold isopleths over the density field.
            GeometryReader { geo in
                Color.clear
                    .onAppear { canvasSize = geo.size; recomputeContours() }
                    .onChange(of: geo.size) { _, s in canvasSize = s; recomputeContours() }
                    .onChange(of: pins.count) { _, _ in recomputeContours() }
                if collapse < 1, !imagery, contoursVisible, let grid = thermalGrid, let region = visibleRegion {
                    ThermalLayer(grid: grid, intensity: 1 - collapse, pins: visible, region: region)
                        .transition(.opacity)
                }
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
            PinSheet(pin: pin)
                .presentationDetents([.height(430), .large])
                .preferredColorScheme(imagery ? .light : .dark)   // sheets follow the ground
        }
        .sheet(item: $examining) { pin in
            DossierSheet(pin: pin)
                .presentationDetents([.large, .medium])
                .preferredColorScheme(imagery ? .light : .dark)
        }
        .safeAreaInset(edge: .bottom) {
            // The monogram is the action (operator's call): tap = the brief,
            // hold = the agent on your own subscription (first-haptic key
            // onboarding). No jargon on the button.
            Text("L'O")
                .font(.system(size: 24, weight: .heavy, design: .serif))
                .kerning(1)
                .foregroundStyle(Color.lofficielGold)
                .frame(maxWidth: .infinity, minHeight: 52)
                .glassEffect(.regular.tint(Color.lofficielGold.opacity(0.28)).interactive(), in: .capsule)
                .contentShape(Capsule())
                .onTapGesture {
                    Haptics.touch()
                    navBrief = true
                }
                .onLongPressGesture(minimumDuration: 0.45) {
                    Haptics.press()
                    showingAgent = true
                }
                .padding(.horizontal)
                .padding(.bottom, 6)
        }
        .navigationDestination(isPresented: $navBrief) { BriefView() }
        .sheet(isPresented: $showingAgent) {
            AgentSheet()
                .preferredColorScheme(imagery ? .light : .dark)
        }
        .task {
            do {
                pins = try await ConciergeService.mapPins()
                recomputeContours()
            }
            catch { loadError = "Could not reach the concierge — \(error.localizedDescription)" }
        }
        .navigationTitle("St Barth")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The probability cloud as a GOLD INK WASH — the artist's hand, not a
    /// thermal camera. Density is a magnitude job: ONE hue, light→dark
    /// (cream wash → gold → deep amber core), never seven category colors
    /// multiplying to mud (that version was shit; Skylar said so; he was right).
    /// Category identity lives in the particles and chips, never the cloud.
    ///
    /// Two-pass accumulated-alpha wash: blooms drawn into a clip layer where
    /// overlap accumulates opacity, then ONE gold fill through the mask —
    /// dense areas saturate toward the hue's own dark end, structurally unable
    /// to go muddy. A tighter second pass inks the amber core only where
    /// density genuinely stacks. Pure mercator-linear math, no per-frame MapKit.
    private struct HeatLayer: View {
        let pins: [ConciergeService.MapPin]
        let region: MKCoordinateRegion
        let intensity: Double   // 1 = full cloud, 0 = collapsed

        private static let wash = Color(red: 0.78, green: 0.64, blue: 0.36)   // gold ink
        private static let core = Color(red: 0.47, green: 0.34, blue: 0.12)   // deep amber

        var body: some View {
            Canvas { ctx, size in
                let latMin = region.center.latitude - region.span.latitudeDelta / 2
                let lonMin = region.center.longitude - region.span.longitudeDelta / 2

                func point(_ pin: ConciergeService.MapPin) -> CGPoint? {
                    let x = (pin.lon - lonMin) / region.span.longitudeDelta * size.width
                    let y = (1 - (pin.lat - latMin) / region.span.latitudeDelta) * size.height
                    guard x > -70, x < size.width + 70, y > -70, y < size.height + 70 else { return nil }
                    return CGPoint(x: x, y: y)
                }

                // Kernels are constant ON THE GROUND (degrees), not on screen —
                // zooming out shrinks the blooms so density stays a signal
                // instead of saturating the whole island into sepia tint.
                func washPass(kernelDegrees: Double, alpha: Double, ink: Color, maxOpacity: Double) {
                    let radius = max(6, CGFloat(kernelDegrees / region.span.latitudeDelta) * size.height)
                    ctx.drawLayer { layer in
                        layer.clipToLayer(opacity: maxOpacity) { mask in
                            for pin in pins {
                                guard let p = point(pin) else { continue }
                                let r = pin.isParticle ? radius : radius * 1.4  // coarse data washes wider
                                let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
                                mask.fill(
                                    Path(ellipseIn: rect),
                                    with: .radialGradient(
                                        Gradient(colors: [.white.opacity(alpha), .white.opacity(0)]),
                                        center: p, startRadius: 0, endRadius: r
                                    )
                                )
                            }
                        }
                        layer.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ink))
                    }
                }

                // Pass 1 — the wash (~440m kernel): a lone org is a visible
                // cream breath; 3-4 neighbors reach full gold. Between "sepia
                // everywhere" (α.32) and "invisible" (α.11) — both simulated.
                washPass(kernelDegrees: 0.004, alpha: 0.20 * intensity, ink: Self.wash, maxOpacity: 0.6 * intensity)
                // Pass 2 — the amber core (~170m kernel): only real clusters ink.
                washPass(kernelDegrees: 0.0016, alpha: 0.12 * intensity, ink: Self.core, maxOpacity: 0.5 * intensity)
            }
            .blur(radius: 5)
            .allowsHitTesting(false)
        }
    }

    /// One dot, full hand: tap = open (light click), long-press = the
    /// possibilities (the island's right-click). Generous tap target — the
    /// visible dot is small, the finger's landing zone is not.
    @ViewBuilder
    private func pinDot(_ pin: ConciergeService.MapPin, size: CGFloat, fill: Color, stroke: CGFloat) -> some View {
        // A seer stone: clear transparent orb — glass with a specular glint
        // and a hairline rim. Category speaks only through the faint ring;
        // featured stones are a touch larger with a gold whisper.
        seerStone(diameter: size + 8, ring: fill, featured: pin.isFeatured)
            .frame(width: 34, height: 34)          // tap target ≫ stone
            .contentShape(Circle())
            .onTapGesture {
                Haptics.touch()
                selected = pin
            }
            .contextMenu {
                Button {
                    Haptics.touch(); selected = pin
                } label: { Label(pin.name, systemImage: "doc.text.magnifyingglass") }
                if let phone = pin.phone, !phone.isEmpty {
                    Button {
                        let digits = phone.filter { !$0.isWhitespace && $0 != "/" }
                        if let url = URL(string: "tel:\(digits.prefix(14))") { UIApplication.shared.open(url) }
                    } label: { Label("Call", systemImage: "phone") }
                }
                Button {
                    let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: pin.coordinate))
                    mapItem.name = pin.name
                    mapItem.openInMaps()
                } label: { Label("Directions", systemImage: "arrow.triangle.turn.up.right.circle") }
                if pin.isFeatured, let page = pin.featured_page {
                    Button {
                        if let url = URL(string: "https://online.anyflip.com/ukwp/iciy/mobile/index.html#p=\(page)") {
                            UIApplication.shared.open(url)
                        }
                    } label: { Label("Guest Book · p.\(page)", systemImage: "book") }
                }
            } preview: {
                PinSheet(pin: pin)
            }
    }

    private func recomputeContours() {
        guard let region = visibleRegion ?? Self.island.region, !visible.isEmpty,
              canvasSize.width > 0 else { return }
        let pinsSnapshot = visible
        Task.detached(priority: .userInitiated) {
            let result = DensityField.grid(pins: pinsSnapshot, region: region)
            await MainActor.run {
                thermalGrid = result
                withAnimation(.easeIn(duration: 0.45)) { contoursVisible = true }
            }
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
            .navigationTitle(pin.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
