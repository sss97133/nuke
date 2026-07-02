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
        Map(initialPosition: Self.island) {
            ForEach(visible) { pin in
                if pin.isFeatured {
                    // The house's editorial layer — the only names on the island.
                    Annotation(pin.name, coordinate: pin.coordinate) {
                        Circle()
                            .fill(Color.lofficielGold)
                            .frame(width: 14, height: 14)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .shadow(radius: 2)
                            .onTapGesture { selected = pin }
                    }
                } else {
                    Annotation(pin.name, coordinate: pin.coordinate) {
                        Circle()
                            .fill(Self.color(for: pin.concierge_category))
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(.white, lineWidth: 1))
                            .onTapGesture { selected = pin }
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
        .sheet(item: $selected) { pin in
            PinSheet(pin: pin)
                .presentationDetents([.height(260)])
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
