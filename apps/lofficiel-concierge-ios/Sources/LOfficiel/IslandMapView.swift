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
            ForEach(visible) { pin in
                if pin.isFeatured {
                    // The house's editorial layer — the only names on the island.
                    Annotation(pin.name, coordinate: pin.coordinate) {
                        pinDot(pin, size: 14, fill: Color.lofficielGold, stroke: 2)
                            .shadow(radius: 2)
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
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.regularMaterial, in: Capsule())
                                .overlay(Capsule().stroke(isOn ? Color.lofficielGold : .clear, lineWidth: 1.5))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.top, 8)
                }
            }
        }
        .overlay {
            if pins.isEmpty && loadError == nil { ProgressView("Developing the island…") }
            if let loadError {
                Text(loadError).font(.footnote).foregroundStyle(.red).padding()
            }
        }
        .overlay {
            if loupeMode {
                LoupeOverlay(pins: visible, proxy: proxy) { hit in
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
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().stroke(loupeMode ? Color.lofficielGold : .clear, lineWidth: 2))
            }
            .padding(.leading)
            .padding(.bottom, 64)
        }
        .sheet(item: $selected) { pin in
            PinSheet(pin: pin)
                .presentationDetents([.height(430), .large])
        }
        .sheet(item: $examining) { pin in
            DossierSheet(pin: pin)
                .presentationDetents([.large, .medium])
        }
        .safeAreaInset(edge: .bottom) {
            NavigationLink {
                BriefView()
            } label: {
                Text("DEVELOP A BRIEF")
                    .font(.headline)
                    .kerning(2)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal)
            .padding(.bottom, 6)
        }
        .task {
            do { pins = try await ConciergeService.mapPins() }
            catch { loadError = "Could not reach the concierge — \(error.localizedDescription)" }
        }
        .navigationTitle("St Barth")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// One dot, full hand: tap = open (light click), long-press = the
    /// possibilities (the island's right-click). Generous tap target — the
    /// visible dot is small, the finger's landing zone is not.
    @ViewBuilder
    private func pinDot(_ pin: ConciergeService.MapPin, size: CGFloat, fill: Color, stroke: CGFloat) -> some View {
        Circle()
            .fill(fill)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(.white, lineWidth: stroke))
            .frame(width: 34, height: 34)          // tap target ≫ dot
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
