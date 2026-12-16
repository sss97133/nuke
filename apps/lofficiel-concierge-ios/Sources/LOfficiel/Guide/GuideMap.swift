import SwiftUI
import MapKit

/// The programme and map read the same date and filters. One mark per place, even
/// when there's a lunch, dinner and afterparty at the same address.
struct GuideMap: View {
    @Environment(GuideStore.self) private var store
    @State private var camera: MapCameraPosition = .automatic
    @State private var imagery = true
    @State private var selection: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mapped: [GuideEvent] {
        store.mapEvents.filter { $0.place.latitude != nil && $0.place.longitude != nil }
    }
    private var places: [IslandEdition.Place] {
        var ids = Set<String>()
        return mapped.map(\.place).filter { ids.insert($0.id).inserted }
    }
    private var active: GuideEvent? {
        mapped.first { $0.id == selection } ?? mapped.first
    }
    private var addresses: [GuideEvent] {
        store.mapEvents.sorted { a,b in
            if (a.id == selection) != (b.id == selection) { return a.id == selection }
            return a.sortKey < b.sortKey
        }
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.fitsGuideColumns
            let layout = wide ? AnyLayout(HStackLayout(spacing:0)) : AnyLayout(VStackLayout(spacing:0))
            layout {
                map
                    .overlay(alignment:.top) { top.padding(.top,geo.safeAreaInsets.top+6) }
                    .overlay(alignment:.bottomTrailing) { controls }
                    .overlay(alignment:.bottomLeading) {
                        if store.directoryPin == nil && places.contains(where:\.usesOpenStreetMap) {
                            Link("Pins © OpenStreetMap contributors",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                                .font(.caption2.weight(.medium)).tint(.primary)
                                .padding(.horizontal,9).padding(.vertical,6)
                                .background(.regularMaterial,in:Capsule()).padding(.leading,10).padding(.bottom,33)
                        }
                    }
                    .frame(width:wide ? geo.size.width * 0.5:nil)
                if let pin = store.directoryPin {
                    HStack {
                        Button { store.sheet = .place(pin) } label: {
                            VStack(alignment:.leading,spacing:6) {
                                Text(pin.name).font(.didot(26))
                                Text(pin.area ?? "St Barth").font(.subheadline)
                            }
                        }.buttonStyle(.plain)
                        Spacer()
                        GlassButton("Back to events","xmark") { store.directoryPin = nil; frameDay() }
                    }.frame(minHeight:137).padding(.horizontal,21)
                } else if addresses.isEmpty {
                    VStack(spacing:10) {
                        Text("No listed events here").font(.didot(24))
                        if store.eveningOnly { EveningSwitch() }
                        Button("Change date") { store.sheet = .calendar }.buttonStyle(.glass)
                    }.frame(minHeight:155)
                } else {
                    VStack(spacing:0) {
                        HStack {
                            AreaPicker()
                            Spacer()
                            if store.eveningOnly { EveningSwitch() }
                            else { Button("Full programme") { store.tab = .guide }.font(.subheadline.weight(.medium)) }
                        }.padding(.horizontal,20)
                        ScrollView {
                            VStack(alignment:.leading,spacing:0) {
                                ForEach(addresses) { event in
                                    Divider()
                                    HStack(spacing:12) {
                                        Button {
                                            if event.place.latitude != nil { choose(event) }
                                            else { store.sheet = .event(event.id) }
                                        } label: {
                                            VStack(alignment:.leading,spacing:4) {
                                                Text(event.place.name).font(.didot(25,relativeTo:.title2))
                                                Text((event.status(store.now) ?? event.when) + "   " + event.title).font(.subheadline)
                                                if event.id == active?.id, let take = event.programme.take, !wide {
                                                    Text(take).font(.footnote).fixedSize(horizontal:false,vertical:true)
                                                }
                                                if event.isParty {
                                                    Text("Festival hours. Set time unconfirmed.").font(.caption).foregroundStyle(.secondary)
                                                }
                                                if event.place.latitude == nil {
                                                    Text(event.place.address ?? "Location to check").font(.caption).foregroundStyle(.secondary)
                                                }
                                            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                                        }.buttonStyle(.plain)
                                        GlassButton("Open " + event.title,"arrow.up.right") { store.sheet = .event(event.id) }
                                    }.padding(.vertical,11)
                                    if event.id == active?.id, let steps = event.programme.steps {
                                        ForEach(steps.indices,id:\.self) { i in
                                            HStack {
                                                Text(steps[i][0]).font(.footnote.weight(.medium)).frame(minWidth:103,alignment:.leading)
                                                Text(steps[i][1]).font(.subheadline)
                                            }.frame(minHeight:27)
                                        }
                                        Spacer(minLength:12)
                                    }
                                }
                            }.padding(.horizontal,20)
                        }
                    }.frame(height:wide ? nil:min(250,geo.size.height*0.34))
                }
            }.ignoresSafeArea(edges:.top).background(Color.roomBackground)
        }
        .onAppear { frameDay() }
        .onChange(of:store.day) { frameDay() }
        .onChange(of:store.eveningOnly) { frameDay() }
        .onChange(of:store.area) { frameDay() }
        .onChange(of:store.mapFocus) { frameDay() }
        .onChange(of:store.directoryPin) { frameDay() }
        .onChange(of:store.edition?.revision) { frameDay() }
    }

    @State private var points: [String:CGPoint] = [:]
    @State private var cluster: GuidePinGroup?

    private var compareAll: Bool {
        #if DEBUG
        return GuideStore.testing && ProcessInfo.processInfo.environment["LOFFICIEL_MAP_STYLE"] == "all"
        #else
        return false
        #endif
    }

    private func project(_ proxy: MapProxy) {
        var next = [String:CGPoint]()
        for place in places {
            if let lat = place.latitude, let lon = place.longitude,
               let point = proxy.convert(.init(latitude:lat,longitude:lon),to:.local),
               point.x.isFinite, point.y.isFinite { next[place.id] = point }
        }
        if next != points { points = next }
    }

    private var map: some View {
        let focus = active
        let groups = GuidePinGroup.layout(places,projected:compareAll ? [:]:points,focus:focus?.place.id)
        return MapReader { proxy in
            Map(position:$camera,interactionModes:[.pan,.zoom,.rotate]) {
                if let pin = store.directoryPin {
                    Marker(pin.name,coordinate:.init(latitude:pin.lat,longitude:pin.lon)).tint(Color.roomRed)
                } else {
                    ForEach(groups) { group in
                        let place = group.lead
                        if let lat = place.latitude, let lon = place.longitude,
                           let first = mapped.first(where:{ $0.place.id == place.id }) {
                            Annotation(place.name,coordinate:.init(latitude:lat,longitude:lon),anchor:.bottom) {
                                let selected = focus?.place.id == place.id
                                mapButton(group,event:selected ? (focus ?? first):first,selected:selected)
                            }.annotationTitles(.hidden)
                        }
                    }
                }
            }.mapStyle(imagery ? MapStyle.imagery(elevation:.flat):.standard(elevation:.flat,pointsOfInterest:.excludingAll))
                .mapControls { MapCompass() }
                .onMapCameraChange(frequency:.onEnd) { _ in project(proxy) }
                .onChange(of:places) { project(proxy) }
                .sheet(item:$cluster) { group in
                    NavigationStack {
                        List {
                            ForEach(group.members) { place in
                                Button {
                                    cluster = nil
                                    if let event = mapped.first(where:{ $0.place.id == place.id }) { choose(event) }
                                } label: {
                                    HStack(spacing:12) {
                                        Group {
                                            if VenueMark.hasArtwork(place) { VenueMark(place:place) }
                                            else { Image(systemName:"mappin").foregroundStyle(Color.roomRed) }
                                        }.frame(width:60)
                                        VStack(alignment:.leading,spacing:4) {
                                            Text(place.name).font(.headline)
                                            Text(place.area).font(.subheadline).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName:"chevron.right").font(.caption)
                                    }.contentShape(Rectangle()).frame(minHeight:46)
                                }.buttonStyle(.plain).accessibilityIdentifier("map.choose." + place.id)
                            }
                        }.navigationTitle("Places on the map").navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement:.confirmationAction) {
                                    Button("Done") { cluster = nil }
                                }
                            }
                    }.presentationDetents([.medium,.large])
                }
        }
    }

    @ViewBuilder private func mapButton(_ group: GuidePinGroup, event: GuideEvent, selected: Bool) -> some View {
        let place = group.lead
        let count = group.members.count
        let action = {
            if count > 1 { cluster = group }
            else if selected { store.sheet = .event(event.id) }
            else { choose(event) }
        }
        Button(action:action) {
            if selected && !compareAll {
                VStack(spacing:2) {
                    HStack(spacing:7) {
                        VenueMark(place:place)
                        VStack(alignment:.leading,spacing:0) {
                            Text(place.name).font(.subheadline.weight(.semibold))
                                .lineLimit(place.name.count > 22 ? 2:1).minimumScaleFactor(0.8)
                                .fixedSize(horizontal:false,vertical:true)
                            if selection != nil {
                                Text(event.listedStart).font(.caption.weight(.medium)).monospacedDigit()
                            }
                        }.frame(maxWidth:145,alignment:.leading)
                        if count > 1 {
                            Text("+\(count-1)").font(.caption.bold()).monospacedDigit()
                                .padding(.horizontal,7).frame(minHeight:29)
                                .foregroundStyle(.white).background(Color.roomInk,in:Capsule())
                        }
                    }
                    .padding(.leading,VenueMark.hasArtwork(place) ? 5:14).padding(.trailing,count > 1 ? 7:14)
                    .padding(.vertical,4).frame(minHeight:46)
                    .glassEffect(.regular,in:Capsule())
                    .fixedSize(horizontal:true,vertical:false)
                    dot(true)
                }.contentShape(Rectangle())
            } else {
                Group {
                    if count > 1 {
                        Text("\(count)").monospacedDigit().font(.subheadline.bold()).foregroundStyle(.white)
                            .frame(width:36,height:36).background(Color.roomInk,in:Circle())
                            .overlay(Circle().strokeBorder(.white,lineWidth:2))
                    } else if VenueMark.hasArtwork(place) {
                        VenueMark(place:place)
                            .overlay(Capsule().strokeBorder(selected ? Color.roomRed:Color.white,lineWidth:2))
                    } else { dot(selected) }
                }.shadow(color:.black.opacity(0.25),radius:3,y:2)
                    .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }
        }.buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .accessibilityLabel(count > 1 ? "\(count) places including \(place.name)" : place.name)
            .accessibilityIdentifier((count > 1 ? "map.group.":"map.mark.") + place.id)
    }

    private func dot(_ selected: Bool) -> some View {
        Circle().fill(selected ? Color.roomRed:Color.roomInk)
            .frame(width:selected ? 15:12,height:selected ? 15:12)
            .overlay(Circle().stroke(.white,lineWidth:2))
    }

    private var top: some View {
        HStack {
            GlassButton("Choose a date","calendar") { store.sheet = .calendar }
            Spacer()
            Button { store.sheet = .calendar } label: {
                Label(IslandDay.label(store.day),systemImage:store.eveningOnly ? "moon.fill":"chevron.down").font(.subheadline.weight(.semibold))
            }.buttonStyle(.glass).tint(.primary).controlSize(.large)
            Spacer()
            GlassButton("Search the island","magnifyingglass") { store.sheet = .search }
        }.padding(.horizontal,19)
    }
    private var controls: some View {
        VStack {
            GlassButton("Change map style",imagery ? "map":"globe.americas") { imagery.toggle() }
            GlassButton("Fit all locations","arrow.up.left.and.arrow.down.right") {
                store.directoryPin = nil; store.mapFocus = nil; frameDay()
            }
        }.padding(.trailing,14).padding(.bottom,37)
    }
    private func choose(_ event: GuideEvent) {
        selection = event.id
        guard let lat = event.place.latitude, let lon = event.place.longitude else { return }
        withAnimation(reduceMotion ? nil:.smooth) {
            camera = .region(.init(center:.init(latitude:lat,longitude:lon),span:.init(latitudeDelta:0.009,longitudeDelta:0.009)))
        }
    }
    private func frameDay() {
        if let pin = store.directoryPin {
            camera = .region(.init(center:.init(latitude:pin.lat,longitude:pin.lon),span:.init(latitudeDelta:0.005,longitudeDelta:0.005)))
        } else if let id = store.mapFocus, let event = mapped.first(where:{ $0.id == id }) {
            choose(event)
        } else if let event = mapped.first, places.count == 1 { choose(event) }
        else {
            selection = nil
            let lat = places.compactMap(\.latitude), lon = places.compactMap(\.longitude)
            let north = lat.max() ?? 17.925, south = lat.min() ?? 17.875
            let east = lon.max() ?? -62.79, west = lon.min() ?? -62.88
            camera = .region(.init(center:.init(latitude:(north+south)/2,longitude:(east+west)/2),
                                  span:.init(latitudeDelta:max(0.012,2.1*(north-south)),longitudeDelta:max(0.013,1.92*(east-west)))))
        }
    }
}
