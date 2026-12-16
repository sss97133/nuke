import SwiftUI
import MapKit

/// The programme and map read the same date and filters. One mark per place, even
/// when there's a lunch, dinner and afterparty at the same address.
struct GuideMap: View {
    // When opened inside a listing, this map owns its selection. Dismissing it
    // must not change the underlying route, tab, area, stay or scroll position.
    var origin: GuideEvent? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var anotherListing: GuideEvent?
    @State private var fitAll = false
    private var directory: IslandPin? { origin == nil ? store.directoryPin : nil }
    private var itinerary: [GuideEvent] {
        guard let origin else { return store.mapEvents }
        return [origin] + store.events.filter {
            $0.day == origin.day && $0.id != origin.id &&
            (origin.day != store.today || (!$0.finished(store.now) && !$0.daytimeToCheck(store.now)))
        }
    }
    private func openListing(_ event:GuideEvent) {
        if let origin {
            if origin.id == event.id { dismiss() }
            else { anotherListing = event }
        } else { store.sheet = .event(event.id,.map) }
    }

    @Environment(GuideStore.self) private var store
    @State private var camera: MapCameraPosition = .automatic
    @State private var imagery = true
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @State private var selection: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mapped: [GuideEvent] {
        itinerary.filter { $0.place.latitude != nil && $0.place.longitude != nil }
    }
    private var places: [IslandEdition.Place] {
        var ids = Set<String>()
        return mapped.map(\.place).filter { ids.insert($0.id).inserted }
    }
    @State private var mapSize: CGSize = .zero
    @State private var footprint: Footprint?
    private var hasFrame:Bool { footprint != nil && mapSize.width > 0 }
    @State private var expanded = false
    private var visiblePlaces: [IslandEdition.Place] {
        // The Map is measured inside its safeAreaInset. It already excludes
        // the programme, including when the list is expanded.
        let bounds = CGRect(origin:.zero,size:mapSize)
        guard hasFrame, !bounds.isEmpty else { return [] }
        return places.filter { place in points[place.id].map { bounds.contains($0) } ?? false }
    }
    private var addresses: [GuideEvent] {
        let ids = Set(visiblePlaces.map(\.id))
        return mapped.filter { ids.contains($0.place.id) }.sorted { a,b in
            if (a.id == selection) != (b.id == selection) { return a.id == selection }
            return a.sortKey < b.sortKey
        }
    }
    private var active: GuideEvent? {
        let rows = addresses
        return rows.first { $0.id == selection } ?? rows.first
    }
    private func fit() {
        if origin == nil { store.directoryPin = nil; store.mapFocus = nil }
        fitAll = true
        frameDay()
    }

    private func trayHeight(_ available:CGFloat) -> CGFloat {
        expanded ? available*0.68 : min(408,max(202,available*0.47))
    }

    private func panel(wide:Bool, height:CGFloat) -> some View {
        let rows = addresses
        let overImage = imagery && !wide && !opaque && contrast != .increased
        let context = MapProgrammeSummary(events:rows,day:origin?.day ?? store.day,
            today:store.today,evening:origin == nil && store.eveningOnly)
        return VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                let caption = VStack(alignment:.leading,spacing:1) {
                    Text(context.title).font(.subheadline.weight(.semibold))
                    Text(context.detail).font(.caption.weight(.medium))
                        .monospacedDigit().foregroundStyle(.secondary)
                }.lineLimit(1).minimumScaleFactor(0.82)
                if !wide {
                    Button {
                        withAnimation(reduceMotion ? nil:.smooth) { expanded.toggle() }
                    } label: {
                        HStack(spacing:11) {
                            Image(systemName:expanded ? "chevron.down" : "chevron.up").font(.footnote.weight(.semibold))
                            caption
                        }.frame(maxWidth:.infinity,minHeight:52,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                      .accessibilityLabel((expanded ? "Reduce":"Expand") + " list, " + context.accessibility)
                      .accessibilityIdentifier("map.scope")
                } else {
                    caption.frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
                        .accessibilityElement(children:.combine).accessibilityIdentifier("map.scope")
                }
                if origin == nil {
                    AreaPicker()
                        .frame(maxWidth:125,alignment:.trailing)
                }
            }.frame(minHeight:52).padding(.horizontal,18)
                .contentShape(Capsule())
                .glassEffect(.regular.interactive(),in:Capsule())
                .padding(.horizontal,12).padding(.top,wide ? 8:0).padding(.bottom,5)
                .gesture(DragGesture(minimumDistance:16).onEnded { v in
                    guard !wide, abs(v.translation.height) > 24 else { return }
                    withAnimation(reduceMotion ? nil:.smooth) { expanded = v.translation.height < 0 }
                })
            if !hasFrame && !mapped.isEmpty {
                ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if rows.isEmpty {
                VStack(spacing:12) {
                    Text(mapped.isEmpty ? "No mapped places" : "No places in this area").font(.didot(24)).fixedSize(horizontal:false,vertical:true)
                    if !mapped.isEmpty {
                        Button("Show all pins",action:fit).buttonStyle(.glass)
                    } else if !store.area.isEmpty && origin == nil {
                        Button("Show all areas") { store.area = "" }.buttonStyle(.glass)
                    } else if origin == nil && store.eveningOnly { EveningSwitch() }
                    else if origin == nil {
                        Button("Full programme") { store.tab = .guide }.buttonStyle(.glass)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                    .glassEffect(.regular,in:.rect(cornerRadius:30)).padding(.horizontal,12)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment:.leading,spacing:0) {
                            VStack(alignment:.leading,spacing:0) {
                                ForEach(rows) { event in
                                    if event.id != rows.first?.id {
                                        Divider().padding(.leading,19).padding(.trailing,104)
                                    }
                                    row(event,singleArea:context.area != nil)
                                }
                            }.background {
                                // Keep the text on one continuous reading surface.
                                // Each separate opening control lenses the chart directly.
                                Color.clear.glassEffect(overImage ? .clear.tint(.black.opacity(0.56)):.regular,in:.rect(cornerRadius:34))
                                    .padding(.trailing,86)
                            }
                            .environment(\.colorScheme,overImage ? .dark:scheme)
                            if origin == nil {
                                Button { store.tab = .guide } label: {
                                    HStack {
                                        Text("Full programme")
                                        Spacer()
                                        let missing = itinerary.count - mapped.count
                                        if missing > 0 {
                                            Text("\(missing) without a pin").foregroundStyle(.secondary)
                                        }
                                        Image(systemName:"arrow.right")
                                    }
                                    .font(.subheadline.weight(.medium))
                                    .frame(minHeight:47).padding(.horizontal,18)
                                }.buttonStyle(.plain)
                                    .accessibilityIdentifier("map.programme")
                                    .glassEffect(.regular.interactive()).padding(.top,10)
                            }
                        }.padding(.horizontal,12).padding(.bottom,22)
                    }.clipped().onChange(of:rows.first?.id) { _,id in
                        if let id { reader.scrollTo(id,anchor:.top) }
                    }
                }
            }
        }
        .frame(maxWidth:.infinity,alignment:.topLeading)
        .frame(height:wide ? nil : trayHeight(height))
    }

    @ViewBuilder private func mapClock(_ event:GuideEvent) -> some View {
        Text(event.mapTime(at:store.now)).monospacedDigit()
        Text("·")
        Countdown(event:event,small:true)
    }

    private func row(_ event:GuideEvent,singleArea:Bool) -> some View {
        let place = event.place
        let focused = selection == event.id
        return HStack(spacing:8) {
            Button { if focused { openListing(event) } else { choose(event) } } label: {
                VStack(alignment:.leading,spacing:3) {
                    HStack(spacing:6) {
                        Text(place.name).font(.didot(23,relativeTo:.title2))
                            .fixedSize(horizontal:false,vertical:true)
                        if focused {
                            Image(systemName:"mappin.circle.fill").font(.footnote)
                                .foregroundStyle(Color.roomRed).accessibilityHidden(true)
                        }
                    }
                    Text(event.title).font(.subheadline.weight(.medium))
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:5) {
                            if !singleArea { Text(place.area); Text("·") }
                            mapClock(event)
                        }.fixedSize()
                        VStack(alignment:.leading,spacing:2) {
                            if !singleArea { Text(place.area) }
                            ViewThatFits(in:.horizontal) {
                                HStack(spacing:5) { mapClock(event) }.fixedSize()
                                VStack(alignment:.leading,spacing:2) {
                                    Text(event.mapTime(at:store.now)).monospacedDigit()
                                    Countdown(event:event,small:true)
                                }
                            }
                        }
                    }.font(.caption.weight(.medium)).foregroundStyle(.primary.opacity(0.87))
                    if expanded && focused, let take = event.programme.take {
                        Text(take).font(.footnote).fixedSize(horizontal:false,vertical:true)
                    }
                }.frame(maxWidth:.infinity,minHeight:60,alignment:.leading).padding(.vertical,9)
                    .padding(.horizontal,20).contentShape(.rect(cornerRadius:30))
            }.buttonStyle(.plain)
                .accessibilityAddTraits(focused ? .isSelected:[])
                .accessibilityHint(focused ? "Opens listing":"Centre on this address")
            Button { openListing(event) } label: {
                VenueBubble(place:place)
            }.buttonStyle(.plain).accessibilityLabel("Open " + event.title)
        }.padding(.vertical,4).id(event.id)
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.fitsGuideColumns
            // Float the glass scope above the chart. Reserve that edge
            // in MapKit too, keeping its attribution and fitted pins clear.
            let overlap:CGFloat = wide || directory != nil ? 0 : trayHeight(geo.size.height)
            let layout = wide ? AnyLayout(HStackLayout(spacing:0)) : AnyLayout(VStackLayout(spacing:-overlap))
            layout {
                map
                    .safeAreaInset(edge:.top,spacing:0) {
                        Color.clear.frame(height:wide ? 0:geo.safeAreaInsets.top+51).allowsHitTesting(false)
                    }
                    .safeAreaInset(edge:.bottom, spacing:0) {
                        Color.clear.frame(height:overlap).allowsHitTesting(false)
                    }
                    .overlay(alignment:.top) { top.padding(.top,geo.safeAreaInsets.top+6) }
                    .overlay(alignment:.bottomTrailing) { controls.padding(.bottom,overlap) }
                    .overlay(alignment:.bottomLeading) {
                        if directory == nil && places.contains(where:\.usesOpenStreetMap) {
                            Link("Pins © OpenStreetMap contributors",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                                .font(.caption2.weight(.medium)).tint(.primary)
                                .padding(.horizontal,9).padding(.vertical,6)
                                .background(.regularMaterial,in:Capsule()).padding(.leading,10).padding(.bottom,33 + overlap)
                        }
                    }
                    .frame(width:wide ? geo.size.width * 0.5:nil)
                if let pin = directory {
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
                } else {
                    panel(wide:wide,height:geo.size.height)
                }
            }.ignoresSafeArea(edges:.top).background(Color.roomBackground)
        }
        .overlay(alignment:.leading) {
            if origin != nil {
                // A narrow edge target preserves pan and zoom on the chart.
                Color.clear.frame(width:18).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:16,coordinateSpace:.global).onEnded { v in
                        if v.translation.width > 54 && v.translation.width > abs(v.translation.height) { dismiss() }
                    }).accessibilityHidden(true)
            }
        }
        .onAppear { frameDay() }
        .sheet(item:$anotherListing) { event in
            NavigationStack { GuideDetail(id:event.id,nested:true,source:.map) }.presentationDragIndicator(.visible)
        }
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

    // At a flat pitch, MapKit's Mercator coordinates map linearly to screen
    // points. Use the completed camera's rect and heading together. Asking an
    // old MapProxy for a just-zoomed camera can return no projected addresses.
    private struct Footprint {
        let centre: MKMapPoint
        let box: MKMapRect
        let angle: Double

        init(_ value:MapCameraUpdateContext) {
            centre = MKMapPoint(x:value.rect.midX, y:value.rect.midY)
            box = value.rect
            angle = value.camera.heading * .pi / 180
        }
        func project(_ places:[IslandEdition.Place],in size:CGSize) -> [String:CGPoint] {
            let c = cos(angle),s = sin(angle)
            guard size.width > 0, size.height > 0, !box.isEmpty else { return [:] }
            let scale = (size.width*abs(c) + size.height*abs(s)) / box.width
            var projected: [String:CGPoint] = [:]
            for place in places {
                guard let lat = place.latitude, let lon = place.longitude else { continue }
                let point = MKMapPoint(.init(latitude:lat,longitude:lon))
                let x = point.x-centre.x, y = point.y-centre.y
                projected[place.id] = CGPoint(x:size.width/2 + scale*(x*c+y*s),
                                              y:size.height/2 + scale*(y*c-x*s))
            }
            return projected
        }
    }

    private func project(_ value:Footprint?) {
        guard let value else { return }
        let next = value.project(places,in:mapSize)
        if next != points { points = next }
    }

    private var map: some View {
        let focus = active
        let groups = GuidePinGroup.layout(hasFrame ? visiblePlaces:places,projected:compareAll ? [:]:points,focus:focus?.place.id)
        return Group {
            Map(position:$camera,interactionModes:[.pan,.zoom,.rotate]) {
                if let pin = directory {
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
                .onGeometryChange(for:CGSize.self) { $0.size } action: { size in
                    mapSize = size
                    project(footprint)
                }
                .onMapCameraChange(frequency:.onEnd) { context in
                    let value = Footprint(context)
                    footprint = value
                    project(value)
                }
                .onChange(of:places) { project(footprint) }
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
            else if selected { openListing(event) }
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
                                Text(event.mapTime(at:store.now)).font(.caption.weight(.medium)).monospacedDigit()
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
            .accessibilityValue(selected && selection != nil ? event.mapTime(at:store.now) : "")
            .accessibilityIdentifier((count > 1 ? "map.group.":"map.mark.") + place.id)
    }

    private func dot(_ selected: Bool) -> some View {
        Circle().fill(selected ? Color.roomRed:Color.roomInk)
            .frame(width:selected ? 15:12,height:selected ? 15:12)
            .overlay(Circle().stroke(.white,lineWidth:2))
    }

    @ViewBuilder private var top: some View {
        if let origin {
            HStack {
                Button { dismiss() } label: {
                    HStack(spacing:6) {
                        Image(systemName:"chevron.left").font(.footnote.weight(.semibold))
                        Text("Back to " + origin.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                }.accessibilityIdentifier("map.back").buttonStyle(.glass).tint(.primary).controlSize(.large)
                Spacer(minLength:0)
            }.padding(.horizontal,18).padding(.top,13)
                .contentShape(Rectangle()).highPriorityGesture(DragGesture(minimumDistance:12,coordinateSpace:.global).onEnded { v in
                    let dy = max(v.translation.height,v.predictedEndTranslation.height)
                    if dy > 50 && dy > abs(v.translation.width) { dismiss() }
                })
        } else {
        HStack {
            Button { store.sheet = .calendar } label: {
                Label(IslandDay.label(store.day),systemImage:store.eveningOnly ? "moon.fill":"calendar").font(.subheadline.weight(.semibold))
            }.buttonStyle(.glass).tint(.primary).controlSize(.large)
                .accessibilityLabel("Choose a date").accessibilityValue(IslandDay.label(store.day))
            Spacer()
            if store.eveningOnly { EveningSwitch() }
            GlassButton("Search the island","magnifyingglass") { store.sheet = .search }
        }.padding(.horizontal,19)
        }
    }
    private var controls: some View {
        Menu {
            Picker("Map style",selection:$imagery) {
                Label("Satellite",systemImage:"globe.americas").tag(true)
                Label("Street map",systemImage:"map").tag(false)
            }
        } label: {
            Image(systemName:"arrow.up.left.and.arrow.down.right").font(.system(size:17,weight:.medium))
                .frame(width:30,height:30)
        } primaryAction: { fit() }
        .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).tint(.primary)
        .accessibilityLabel("Fit all locations")
        .accessibilityHint("Touch and hold for map styles")
        .accessibilityAction(named:"Change map style") { imagery.toggle() }
        .padding(.trailing,14).padding(.bottom,37)
    }
    private func choose(_ event: GuideEvent) {
        selection = event.id
        guard let lat = event.place.latitude, let lon = event.place.longitude else { return }
        withAnimation(reduceMotion ? nil:.smooth) {
            camera = .region(.init(center:.init(latitude:lat,longitude:lon),span:.init(latitudeDelta:0.009,longitudeDelta:0.009)))
        }
    }
    private func frameDay() {
        if let pin = directory {
            camera = .region(.init(center:.init(latitude:pin.lat,longitude:pin.lon),span:.init(latitudeDelta:0.005,longitudeDelta:0.005)))
        } else if let id = origin == nil ? store.mapFocus : (fitAll ? nil : origin?.id), let event = mapped.first(where:{ $0.id == id }) {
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

/// Keep the actual mark clear of the refracting edge. Some original site icons
/// contain substantial whitespace, so their optical sizes differ.
private struct VenueBubble: View {
    let place: IslandEdition.Place
    private var diameter:CGFloat { 78 }
    private var artwork:CGFloat {
        switch place.id {
        case "bagatelle": return 92
        case "casa-coloniale","nao": return 85
        case "nikki","pearl","sail": return 53
        case "gyp","guerite","petite","pablo": return 54
        case "hotel","ti","langosteria": return 43
        default: return 51
        }
    }

    var body: some View {
        let paper = ["nikki","bagatelle","toiny"].contains(place.id)
        let seal = ["pres","beefbar","lecafe"].contains(place.id)
        let dark = place.id == "tropical"
        // Keep the artwork above the lens. Glass on the outer control would
        // sample the logo as a background and wash out the small lettering.
        return Circle().fill(dark ? Color.black.opacity(0.72):Color.white.opacity(place.id == "petite" ? 0.98:0.80))
            .padding(8)
            .frame(width:diameter,height:diameter)
            .contentShape(Circle())
            .glassEffect(.clear.tint(.white.opacity(0.09)).interactive(),in:Circle())
            .overlay {
                if VenueMark.hasArtwork(place) {
                    Image("Venue-" + place.id).renderingMode(.original).resizable().scaledToFit()
                        .frame(width:artwork,height:artwork)
                        .frame(width:seal ? 49:diameter-10,height:seal ? 49:diameter-10)
                        .clipShape(Circle())
                        .blendMode(paper ? .multiply:.normal)
                } else {
                    Image(systemName:"mappin.and.ellipse").font(.title2.weight(.medium))
                        .foregroundStyle(Color(red:0.72,green:0.01,blue:0.09))
                }
            }
            .overlay(alignment:.topTrailing) {
                Image(systemName:"arrow.up.right").font(.system(size:10,weight:.bold))
                    .frame(width:22,height:22)
                    .glassEffect(.regular,in:Circle())
            }
            .accessibilityHidden(true)
    }
}
