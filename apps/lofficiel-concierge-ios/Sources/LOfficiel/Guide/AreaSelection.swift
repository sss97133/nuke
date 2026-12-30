import SwiftUI
import CoreLocation
import Combine

/// A one-shot sort. The reference point is held only by this sheet. Never
/// request a location while a guest is simply reading the guide.
@MainActor private final class AreaOrigin: NSObject, @preconcurrency CLLocationManagerDelegate, ObservableObject {
    @Published var start: IslandArea?
    @Published var note: String?
    @Published var busy = false
    private var service: CLLocationManager?
    private var waitingForPermission = false

    func select(_ place:IslandArea?) {
        service?.delegate = nil
        service = nil
        busy = false
        waitingForPermission = false
        note = nil
        start = place
    }
    func nearby() {
        select(nil)
        busy = true
        let manager = CLLocationManager()
        service = manager
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        switch manager.authorizationStatus {
        case .notDetermined:
            waitingForPermission = true
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse,.authorizedAlways: manager.requestLocation()
        default: unavailable()
        }
    }
    private func unavailable() {
        select(nil)
        note = "Choose a starting area to sort by distance."
    }
    func locationManagerDidChangeAuthorization(_ manager:CLLocationManager) {
        guard service === manager, waitingForPermission, manager.authorizationStatus != .notDetermined else { return }
        waitingForPermission = false
        switch manager.authorizationStatus {
        case .authorizedWhenInUse,.authorizedAlways: manager.requestLocation()
        default: unavailable()
        }
    }
    func locationManager(_ manager:CLLocationManager,didFailWithError error:Error) {
        if service === manager { unavailable() }
    }
    func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]) {
        guard service === manager else { return }
        guard let last = locations.last, (0...2000).contains(last.horizontalAccuracy),
              abs(last.timestamp.timeIntervalSinceNow) < 180 else { unavailable(); return }
        let c = last.coordinate
        guard IslandArea.nearIsland(lat:c.latitude,lon:c.longitude) else {
            select(nil)
            note = "Off island? Choose an area near your stay."
            return
        }
        select(IslandArea(name:"Me",lat:c.latitude,lon:c.longitude,hint:nil))
    }
}

struct AreaPicker: View {
    @Environment(GuideStore.self) private var store
    var body: some View {
        @Bindable var guide = store
        AreaSelection(area:$guide.area,events:store.unfilteredVisible,
                      caption:IslandDay.label(store.day) + (store.eveningOnly ? " · Evening":""))
    }
}

struct AreaSelection: View {
    @Binding var area:String
    let events:[GuideEvent]
    let caption:String
    var full = false
    @State private var choosing = false
    var body: some View {
        Button { choosing = true } label: {
            HStack(spacing:5) {
                if full { Text("Where").foregroundStyle(.secondary); Spacer() }
                Text(area.isEmpty ? "All areas":area).font(full ? .body:.footnote.weight(.medium)).lineLimit(1)
                Image(systemName:"chevron.down").font(.caption2)
            }.frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("areas.show")
            .sheet(isPresented:$choosing) {
                AreaSheet(area:$area,events:events,caption:caption).presentationDragIndicator(.visible).closesOnMove()
            }
    }
}

private struct AreaSheet: View {
    @Binding var area:String
    let events:[GuideEvent]
    let caption:String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @StateObject private var origin = AreaOrigin()
    private var locations:[IslandArea] {
        var items = IslandArea.map
        for e in events where !items.contains(where: { $0.name == e.place.area }) {
            if let lat = e.place.latitude, let lon = e.place.longitude {
                items.append(.init(name:e.place.area,lat:lat,lon:lon,hint:e.place.name))
            }
        }
        return items
    }
    private var counts:[String:Int] { Dictionary(grouping:events,by:\.place.area).mapValues(\.count) }
    private var sorted:[IslandArea] {
        IslandArea.sorted(locations.filter { $0.matches(query) },counts:counts,from:origin.start)
    }
    var body: some View {
        NavigationStack {
            List {
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        Button { origin.nearby() } label: {
                            Label(origin.busy ? "Locating…" : "Near me",systemImage:"location")
                        }.buttonStyle(.glass).disabled(origin.busy).accessibilityIdentifier("areas.near")
                        Menu {
                            Button("Listings first") { origin.select(nil) }
                            ForEach(locations) { place in
                                Button(place.name) { origin.select(place) }
                            }
                        } label: {
                            HStack {
                                Text(origin.start.map { "From " + $0.name } ?? "From an area")
                                Image(systemName:"chevron.down").font(.caption)
                            }
                        }.buttonStyle(.glass).accessibilityIdentifier("areas.start")
                    }.tint(.primary)
                    if let note = origin.note { Text(note).font(.footnote) }
                    Text(caption + (origin.start == nil ? " · Areas with listings first" : " · Straight-line distance to each area"))
                        .font(.footnote).foregroundStyle(.secondary)
                }.listRowSeparator(.hidden)
                row(nil,count:events.count)
                ForEach(sorted) { place in
                    row(place,count:counts[place.name] ?? 0)
                }
                if sorted.isEmpty { Text("No matching area").foregroundStyle(.secondary) }
                Link("Area centres © OpenStreetMap contributors",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                    .font(.caption).tint(.secondary)
            }
            .listStyle(.plain).navigationTitle("Areas").navigationBarTitleDisplayMode(.inline)
            .searchable(text:$query,placement:.navigationBarDrawer(displayMode:.always),prompt:"Area, beach or landmark")
            .toolbar { ToolbarItem(placement:.cancellationAction) { GuideClose() } }
        }
        .onDisappear { origin.select(nil) }
    }
    private func row(_ place:IslandArea?,count:Int) -> some View {
        let name = place?.name ?? ""
        let chosen = area == name
        let quiet = count == 0 && place != nil
        return Button {
            area = name
            dismiss()
        } label: {
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:4) {
                    Text(place?.name ?? "All areas").font(.body.weight(.medium))
                    if let hint = place?.hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if let ref = origin.start, let place {
                    Text(String(format:"≈ %.1f km",place.distance(to:ref))).font(.footnote).monospacedDigit()
                }
                if chosen { Image(systemName:"checkmark").font(.footnote.bold()).foregroundStyle(Color.roomRed) }
                Text(count > 0 ? "\(count)":"—").monospacedDigit().font(.footnote.weight(.medium))
                    .frame(minWidth:26,minHeight:26).background(.primary.opacity(0.06),in:Capsule())
                    .accessibilityLabel(count == 1 ? "One listing" : "\(count) listings")
            }.foregroundStyle(quiet ? Color.secondary:Color.primary)
                .frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityIdentifier("areas." + (name.isEmpty ? "all":name))
            .accessibilityAddTraits(chosen ? .isSelected:[])
    }
}
