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
    @State private var framed = false
    private var directory: IslandPin? { origin == nil ? store.directoryPin : nil }
    /// Browsing one kind of place. The date then has no bearing on the pins.
    private var kind: IslandKind? { origin == nil ? store.mapKind : nil }
    @State private var listed: [IslandPlace] = []
    @State private var marks: [IslandEdition.Place] = []
    private func loadKind() {
        listed = (kind.map(store.places) ?? []).filter { $0.lat != nil && $0.lon != nil }
        marks = listed.map(\.mark)
    }
    // An event reached from the programme inherits its exact date and
    // period. A saved idea on another date opens its own day, without
    // moving the reader's underlying Guide or changing its filters.
    private var followsProgramme:Bool {
        guard let origin else { return true }
        return origin.day == store.day && store.mapEvents.contains(where:{ $0.id == origin.id })
    }
    private var scopedEvening:Bool { followsProgramme && store.eveningOnly }
    private var itinerary: [GuideEvent] {
        guard let origin, !followsProgramme else { return store.mapEvents }
        return [origin] + store.events.filter {
            $0.day == origin.day && $0.id != origin.id &&
            (origin.day != store.today || (!$0.finished(store.now) && !$0.daytimeToCheck(store.now)))
        }
    }
    private func openListing(_ event:GuideEvent) {
        if let origin {
            if origin.id == event.id { dismiss() }
            else { anotherListing = event }
        } else { store.follow(.event(event.id,.map)) }
    }

    @Environment(GuideStore.self) private var store
    @State private var camera: MapCameraPosition = .automatic
    /// The yacht last brought close, named on the map among its neighbours.
    @State private var approached: IslandVessel.ID?
    // The local aerial mosaic has cloud over the anchorage. Open the fleet
    // on cartography while respecting an explicit style in either direction.
    @State private var aerialOverride: Bool?
    private var imagery: Bool { aerialOverride ?? !showsReports }
    @AppStorage("mapYachts") private var showsYachts = true
    @State private var live = IslandLive.shared
    @State private var harbourScale = false
    @State private var onlyVessels = false
    @State private var ground = MapGround()
    @State private var vessel: IslandVessel?
    @State private var listsYachts = false
    @State private var listsVillas = false
    private var showsModelHomes: Bool {
        origin == nil && directory == nil && (kind == nil || kind == .villa) && !live.villaModels.isEmpty
    }
    @State private var villa: IslandPin?
    @Environment(\.scenePhase) private var scenePhase
    // Keep the 3D archive reachable even if every reported yacht has since left.
    // Other programme dates must never inherit these last known positions.
    private var allowsYachts: Bool {
        showsYachts && origin == nil && directory == nil && kind == nil && store.day == store.today
    }
    private var yachts: [IslandVessel] {
        guard allowsYachts else { return [] }
        #if DEBUG
        if GuideStore.testing && ProcessInfo.processInfo.environment["LOFFICIEL_TEST_NO_OPEN_VISITS"] == "1" { return [] }
        #endif
        return live.vessels
    }
    // Keep an unlocated vessel in the directory but never use a substitute
    // position on the chart. These are the bounds of the bay intake.
    private var charted: [IslandVessel] {
        yachts.filter { $0.canMarkIsland }
    }
    private var atSea: Bool { onlyVessels && allowsYachts }
    private var showsReports: Bool {
        allowsYachts && (!yachts.isEmpty || live.fetchedAt["vessels"] != nil || live.failures["vessels"] != nil)
    }
    /// The yacht the map has moved in on, while the map is still close enough to name her.
    private var close: IslandVessel? { harbourScale ? yachts.first { $0.id == approached } : nil }
    @State private var selection: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mapped: [GuideEvent] {
        itinerary.filter { $0.place.latitude != nil && $0.place.longitude != nil }
    }
    private var places: [IslandEdition.Place] {
        if kind != nil { return marks }
        var ids = Set<String>()
        return mapped.map(\.place).filter { ids.insert($0.id).inserted }
    }
    @State private var mapSize: CGSize = .zero
    @State private var footprint: MapFrame?
    private var hasFrame:Bool { footprint != nil && mapSize.width > 0 }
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
        if atSea { fitYachts(); return }
        if origin == nil { store.directoryPin = nil; store.mapFocus = nil }
        if split == .map { resize(.both) }
        fitAll = true
        frameDay()
    }

    // The chart ends where the programme starts. Changes in the set of
    // visible pins never resize the chart (which would change that set again).
    private enum Split { case map, both, listings }
    @State private var split:Split = .both
    @State private var rowsAtExpansion = 0
    @GestureState private var drag:CGFloat = 0
    @Environment(\.dynamicTypeSize) private var type
    private var expanded:Bool { split == .listings }
    private var movement:Animation? { reduceMotion ? nil:.smooth(duration:0.3) }
    private var focusedVisit:Bool { origin != nil ? !fitAll : store.mapFocus != nil }

    private func listHeight(_ available:CGFloat) -> CGFloat {
        let minimum:CGFloat = type.isAccessibilitySize ? 108:68
        let most = max(minimum,available - 231)
        let resting = min(most,max(minimum,min(available * (focusedVisit ? 0.32:0.45),focusedVisit ? 234:366)))
        // Snapshot the list at gesture commit. A lone address doesn't need
        // a blank half-screen, and measuring the changing viewport here
        // would create a feedback loop with the map's own projection.
        let cap = rowsAtExpansion == 0 || type >= .xxLarge ? most :
            min(most,max(resting + 44,CGFloat(rowsAtExpansion) * 112 + (origin == nil ? 160:115)))
        let normal = split == .map ? minimum : expanded ? cap : resting
        return min(most,max(minimum,normal - drag))
    }

    private func resize(_ next:Split) {
        guard next != split else { return }
        if next == .listings { rowsAtExpansion = addresses.count }
        withAnimation(movement) { split = next }
        Haptics.select()
    }

    private var handle:some Gesture {
        DragGesture(minimumDistance:8,coordinateSpace:.global)
            .updating($drag) { v,state,_ in state = v.translation.height }
            .onEnded { v in
                let y = v.predictedEndTranslation.height
                guard abs(y) > 32 else { return }
                if y < 0 { resize(split == .map && y > -240 ? .both:.listings) }
                else { resize(expanded && y < 280 ? .both:.map) }
            }
    }

    @ViewBuilder private func scope(_ context:MapProgrammeSummary,wide:Bool) -> some View {
        let caption = VStack(alignment:.leading,spacing:2) {
            Text(context.title).font(.subheadline.weight(.semibold))
            Text(context.detail).font(.caption).monospacedDigit().foregroundStyle(Color.roomInkSoft)
        }
        .lineLimit(type.isAccessibilitySize ? 2:1).minimumScaleFactor(0.82)
        HStack(spacing:10) {
            if wide {
                caption.frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
                    .accessibilityElement(children:.combine).accessibilityIdentifier("map.scope")
            } else {
                Button { resize(expanded ? .both:.listings) } label: {
                    HStack(spacing:10) {
                        caption
                        Image(systemName:"chevron.up").font(.caption.weight(.bold))
                            .rotationEffect(.degrees(expanded ? 180:0))
                    }
                    .frame(maxWidth:.infinity,minHeight:54,alignment:.leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel((expanded ? "Reduce":"Expand") + " list, " + context.accessibility)
                .accessibilityIdentifier("map.scope")
                .accessibilityAction(named:"Show more map") { resize(.map) }
            }
            if origin == nil {
                AreaPicker().frame(maxWidth:type.isAccessibilitySize ? 146:128,alignment:.trailing)
            }
        }
        .padding(.horizontal,Edition.margin)
        .padding(.top,wide ? 0:11)
        .overlay(alignment:.top) {
            if !wide {
                Capsule().fill(.tertiary).frame(width:36,height:4).padding(.top,7)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .highPriorityGesture(handle,isEnabled:!wide)
    }

    private func panel(wide:Bool) -> some View {
        let rows = addresses
        let context = MapProgrammeSummary(events:rows,day:origin?.day ?? store.day,
            today:store.today,evening:scopedEvening)
        return VStack(alignment:.leading,spacing:0) {
            scope(context,wide:wide)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment:.leading,spacing:0) {
                        if !hasFrame && !mapped.isEmpty {
                            ProgressView().frame(maxWidth:.infinity).padding(.vertical,24)
                        } else if rows.isEmpty, let close {
                            Button { vessel = close } label: {
                                VesselRow(vessel:close).padding(.vertical,14).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("map.close")
                            Divider()
                        } else if rows.isEmpty {
                            emptyList
                        } else {
                            ForEach(rows) { event in
                                row(event,singleArea:context.area != nil)
                                Divider()
                            }
                        }
                        if origin == nil {
                            Button { store.tab = .guide } label: {
                                HStack {
                                    Text("Full programme")
                                    Spacer()
                                    let missing = itinerary.count - mapped.count
                                    if missing > 0 {
                                        Text("\(missing) without a pin").foregroundStyle(.secondary)
                                    }
                                    Image(systemName:"chevron.right").accessibilityHidden(true)
                                }.font(.subheadline.weight(.medium)).frame(minHeight:52).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("map.programme")
                        }
                    }
                    .padding(.horizontal,Edition.margin)
                    .padding(.bottom,12)
                }
                .accessibilityIdentifier("map.list")
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of:selection) { _,id in
                    if let id { reader.scrollTo(id,anchor:.top) }
                }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .background(Color.roomBackground)
        .clipped()
    }

    private var emptyList:some View {
        VStack(alignment:.leading,spacing:12) {
            Text(mapped.isEmpty ? "No mapped places" : "No places in this area")
                .font(.didot(26,relativeTo:.title3)).fixedSize(horizontal:false,vertical:true)
            if !mapped.isEmpty {
                Button("Show all pins",action:fit)
            } else if !store.area.isEmpty && origin == nil {
                Button("Show all areas") { store.area = "" }
            } else if origin == nil && store.eveningOnly { EveningSwitch() }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,18)
    }

    @ViewBuilder private func mapClock(_ event:GuideEvent) -> some View {
        Text(event.mapTime(at:store.now)).monospacedDigit()
        Text("·")
        Countdown(event:event,small:true)
    }

    private func row(_ event:GuideEvent,singleArea:Bool) -> some View {
        let place = event.place
        let focused = selection == event.id
        return Button { openListing(event) } label: {
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:3) {
                    HStack(spacing:6) {
                        Text(place.name).font(Edition.title)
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
                }.frame(maxWidth:.infinity,minHeight:60,alignment:.leading)
                if !type.isAccessibilitySize {
                    VenueBubble(place:place)
                }
            }.padding(.vertical,12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open " + event.title)
        .accessibilityValue(place.name + ", " + place.area + ", " + event.mapTime(at:store.now))
        .accessibilityAddTraits(focused ? .isSelected:[])
        .contextMenu {
            Button("Centre on map",systemImage:"scope") { choose(event) }
            Button("Open event") { openListing(event) }
        }
        .accessibilityAction(named:"Centre on map") { choose(event) }
        .id(event.id)
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.fitsGuideColumns
            let layout = wide ? AnyLayout(HStackLayout(spacing:0)):AnyLayout(VStackLayout(spacing:0))
            layout {
                chart(topInset:geo.safeAreaInsets.top)
                    .safeAreaInset(edge:.top,spacing:0) {
                        Color.clear.frame(height:geo.safeAreaInsets.top+(atSea || origin != nil ? 56:104)).allowsHitTesting(false)
                    }
                    .overlay(alignment:.top) { top.padding(.top,geo.safeAreaInsets.top+6) }
                    .safeAreaInset(edge:.bottom,alignment:.leading,spacing:0) {
                        VStack(alignment:.leading,spacing:6) {
                        HStack(spacing: 6) {
                            if showsReports { yachtChip }
                            if !atSea && !charted.isEmpty { allPositions }
                            if !atSea && showsModelHomes {
                                Button { listsVillas = true } label: {
                                    Label("Villas in 3D", systemImage: "house.fill")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12).frame(minHeight: 44, maxHeight: .infinity)
                                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                                }
                                .buttonStyle(.plain).accessibilityIdentifier("map.villas3D")
                            }
                        }.fixedSize(horizontal: false, vertical: true)
                        credits
                        }.padding(.horizontal,10).padding(.vertical,showsReports ? 6:0)
                        .padding(.bottom,showsReports ? 0:33)
                    }
                    .frame(width:wide && !atSea ? geo.size.width * 0.5:nil)
                    .clipped()
                if atSea {
                    EmptyView()
                } else if let pin = directory {
                    HStack {
                        Button {
                            if let place = store.directoryPlace, place.id == pin.id { store.follow(.place(place)) }
                            else { store.sheet = .place(pin) }
                        } label: {
                            VStack(alignment:.leading,spacing:6) {
                                Text(pin.name).font(.didot(26))
                                Text(pin.area ?? "St Barth").font(.subheadline)
                            }
                        }.buttonStyle(.plain)
                        Spacer()
                        GlassButton(kind == nil ? "Back to events":"Back to the map","xmark") { store.directoryPin = nil; frameDay() }
                    }.frame(minHeight:100).padding(.horizontal,Edition.margin)
                } else if kind == .villa {
                    VillaMapPanel(ground:ground,size:mapSize,expanded:expanded,handle:handle,
                                  toggle:{ resize(expanded ? .both:.listings) },open:{ villa = $0 })
                        .frame(height:wide ? nil:listHeight(geo.size.height))
                } else if let kind {
                    kindPanel(kind)
                        .frame(height:wide ? nil:listHeight(geo.size.height))
                } else {
                    panel(wide:wide)
                        .frame(height:wide ? nil:listHeight(geo.size.height))
                }
            }
            .ignoresSafeArea(edges:wide ? []:.top)
            .background(Color.roomBackground)
        }
        .toolbarVisibility(.hidden,for:.navigationBar)
        .overlay(alignment:.leading) {
            if origin != nil {
                // A narrow edge target preserves pan and zoom on the chart.
                Color.clear.frame(width:18).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:16,coordinateSpace:.global).onEnded { v in
                        if v.translation.width > 54 && v.translation.width > abs(v.translation.height) { dismiss() }
                    }).accessibilityHidden(true)
            }
        }
        .onAppear {
            if !framed {
                framed = true
                // Saved positions first, so the opening frame already holds the
                // anchorage and doesn't jump when the network answers.
                live.loadSavedVessels()
                loadKind()
                frameDay()
            }
        }
        .task(id: scenePhase) {
            guard origin == nil, scenePhase == .active else { return }
            await live.refreshVessels()
        }
        .task {
            guard origin == nil else { return }
            async let counts: Void = live.refreshCounts()
            await live.refreshVillaModels()
            await counts
        }
        .onChange(of:yachts.isEmpty) { _, none in
            if !none && !atSea && footprint != nil && selection == nil && directory == nil && store.mapFocus == nil { frameDay() }
        }
        .navigationDestination(item:$anotherListing) { event in
            GuideDetail(id:event.id,source:.map,centreOnMap:{ choose(event) })
        }
        .onChange(of:store.mapKind) { onlyVessels = false; split = .both; loadKind(); frameDay() }
        .onChange(of:showsYachts) { _, enabled in
            if !enabled && onlyVessels { onlyVessels = false; frameDay() }
        }
        .onChange(of:live.places.count) { if kind != nil { loadKind() } }
        .onChange(of:store.day) { onlyVessels = false; split = .both; frameDay() }
        .onChange(of:store.eveningOnly) { frameDay() }
        .onChange(of:store.area) { frameDay() }
        .onChange(of:store.mapFocus) { frameDay() }
        .onChange(of:store.directoryPin) { frameDay() }
        .task(id:store.yachtFocus) {
            guard origin == nil, let yacht = store.yachtFocus else { return }
            store.yachtFocus = nil
            approach(yacht)
        }
        .onChange(of:store.edition?.revision) { if !atSea { frameDay() } }
    }

    @State private var points: [String:CGPoint] = [:]
    @State private var hullPoints: [String:CGPoint] = [:]
    @State private var cluster: GuidePinGroup?

    private var compareAll: Bool {
        #if DEBUG
        return GuideStore.testing && ProcessInfo.processInfo.environment["LOFFICIEL_MAP_STYLE"] == "all"
        #else
        return false
        #endif
    }

    private func project(_ value:MapFrame?) {
        guard let value else { return }
        let next = value.project(places.compactMap { place in
            guard let lat = place.latitude, let lon = place.longitude else { return nil }
            return (place.id,.init(latitude:lat,longitude:lon))
        },in:mapSize)
        if next != points { points = next }
        let hulls = value.project(yachts.compactMap { yacht in yacht.coordinate.map { ("\(yacht.id)",$0) } },in:mapSize)
        if hulls != hullPoints { hullPoints = hulls }
    }

    private func chart(topInset:CGFloat) -> some View {
        // Only a place someone asked for is marked and given room for its
        // name. The first listing of the day is not a choice: reserving its
        // label here once folded the whole island into one number.
        let focus = kind == nil && (selection != nil || focusedVisit) ? active:nil
        let groups = atSea ? [] : GuidePinGroup.layout(hasFrame ? visiblePlaces:places,projected:compareAll ? [:]:points,focus:focus?.place.id)
        // MapKit gives a tap to a hull under a venue's mark, whatever the draw
        // order. From afar, leave those hulls out; they return on the way in.
        // While panning, distant contacts stay as cheap dots until MapKit
        // settles. Only load detailed plans within one viewport of the chart.
        let visible = CGRect(origin:.zero,size:mapSize).insetBy(dx:-mapSize.width,dy:-mapSize.height)
        let clear = (atSea || harbourScale) ? charted:charted.filter { yacht in
            guard let hull = hullPoints["\(yacht.id)"] else { return true }
            return !groups.contains { $0.covers(hull) }
        }
        return Group {
            Map(position:$camera,interactionModes:[.pan,.zoom,.rotate]) {
                // Drawn first, so a venue is never under a hull.
                ForEach(clear.sorted { ($0.id == approached ? 0:1,$0.metres) > ($1.id == approached ? 0:1,$1.metres) }) { yacht in
                    if let at = yacht.coordinate {
                        Annotation(yacht.title,coordinate:at) {
                            if harbourScale && (approached == yacht.id || hullPoints[yacht.id].map { visible.contains($0) } ?? true) {
                                Button { vessel = yacht } label: { VesselMark(vessel:yacht,named:approached == yacht.id,ground:ground) }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(yacht.title + ", " + yacht.shape)
                                    .accessibilityValue(yacht.positionLabel + " island time")
                                    .accessibilityIdentifier("map.vessel")
                            } else {
                                VesselDot(vessel:yacht).onTapGesture { approach(yacht, glide:true) }
                                    .accessibilityHidden(true)
                            }
                        }.annotationTitles(.hidden)
                    }
                }
                if let pin = directory {
                    if pin.kind == .villa, let villa = live.villaModels.first(where: { $0.id == pin.id }) {
                        Annotation(pin.name, coordinate: .init(latitude: pin.lat, longitude: pin.lon)) {
                            Button { store.sheet = .place(pin) } label: {
                                VStack(spacing: 2) {
                                    CachedAsyncImage(url: villa.previewURL) { $0.resizable().scaledToFit() }
                                        placeholder: { Image(systemName: "house") }.frame(width: 92, height: 58)
                                    Text(villa.approximate ? "Approximate area" : villa.name).font(.caption2)
                                }
                                .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain).accessibilityLabel(villa.name + (villa.approximate ? ", approximate area" : ""))
                            .accessibilityIdentifier("map.modelVilla")
                        }.annotationTitles(.hidden)
                    } else {
                        Marker(pin.name,coordinate:.init(latitude:pin.lat,longitude:pin.lon)).tint(Color.roomRed)
                    }
                } else if kind != nil {
                    ForEach(groups) { group in
                        if let lat = group.lead.latitude, let lon = group.lead.longitude {
                            Annotation(group.lead.name,coordinate:.init(latitude:lat,longitude:lon),anchor:.bottom) {
                                kindMark(group)
                            }.annotationTitles(groups.count <= 12 && group.members.count == 1 ? .visible:.hidden)
                        }
                    }
                } else {
                    ForEach(groups) { group in
                        let place = group.lead
                        if let lat = place.latitude, let lon = place.longitude,
                           let first = mapped.first(where:{ $0.place.id == place.id }) {
                            Annotation(place.name,coordinate:.init(latitude:lat,longitude:lon),anchor:.bottom) {
                                let selected = focus?.place.id == place.id
                                // Leave the active dot visible when a full wordmark
                                // would run underneath the calendar or search.
                                let room = (points[place.id]?.y ?? 0) > topInset + (origin == nil ? 190:142)
                                mapButton(group,event:selected ? (focus ?? first):first,selected:selected,showName:room && (selected || group.roomy))
                            }.annotationTitles(.hidden)
                        }
                    }
                }
            }.mapStyle(imagery ? MapStyle.imagery(elevation:.flat):.standard(elevation:.flat,pointsOfInterest:.excludingAll))
                .mapControls { MapCompass() }
                .overlay { if kind == .villa && directory == nil { VillaDots(ground:ground) } }
                .onTapGesture { if kind == .villa && directory == nil { touch($0) } }
                .onGeometryChange(for:CGSize.self) { $0.size } action: { size in
                    mapSize = size
                    project(footprint)
                }
                .onMapCameraChange(frequency:.continuous) { context in
                    let now = MapFrame(context)
                    ground.pointsPerMetre = now.pointsPerMetre(in:mapSize)
                    ground.heading = context.camera.heading
                    if kind == .villa { ground.frame = now }
                }
                .onMapCameraChange(frequency:.onEnd) { context in
                    let value = MapFrame(context)
                    footprint = value
                    ground.frame = value; ground.rested = value
                    harbourScale = context.region.span.longitudeDelta < 0.045
                    project(value)
                }
                .onChange(of:places) { project(footprint) }
                .onChange(of:yachts) {
                    project(footprint)
                    if onlyVessels && charted.isEmpty { onlyVessels = false; frameDay() }
                }
                .sheet(item:$vessel) { yacht in
                    NavigationStack { VesselSheet(vessel:yacht) { vessel = nil; approach($0) } }.presentationDetents([.medium,.large]).closesOnMove()
                }
                .sheet(item:$villa) { pin in
                    UnitDossier(pin:pin,onShowOnMap:{ chosen in villa = nil; store.directoryPin = chosen },night:store.villaStay.night).closesOnMove()
                }
                .sheet(isPresented:$listsYachts) { VesselList(vessels:yachts) { listsYachts = false; approach($0) }.presentationDetents([.medium,.large]).closesOnMove() }
                .sheet(isPresented: $listsVillas) {
                    ModelledVillas(live: live) { pin in
                        listsVillas = false
                        store.directoryPin = pin
                    }
                    .presentationDetents([.medium, .large])
                    .closesOnMove()
                }
                .sheet(item:$cluster) { group in
                    NavigationStack {
                        List {
                            ForEach(group.members) { place in
                                Button {
                                    cluster = nil
                                    if let row = listed.first(where:{ $0.id == place.id }), kind != nil { store.follow(.place(row)) }
                                    else if let event = mapped.first(where:{ $0.place.id == place.id }) { choose(event) }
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
                    }.presentationDetents([.medium,.large]).closesOnMove()
                }
        }
    }

    @ViewBuilder private func mapButton(_ group: GuidePinGroup, event: GuideEvent, selected: Bool,showName:Bool) -> some View {
        let place = group.lead
        let count = group.members.count
        let action = {
            if count > 1 { cluster = group }
            else if selected { openListing(event) }
            else { choose(event) }
        }
        Button(action:action) {
            if selected && !compareAll && showName {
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
                    if !showName && count == 1 {
                        dot(selected)
                    } else if count > 1 {
                        Text("\(count)").monospacedDigit().font(.subheadline.bold()).foregroundStyle(.white)
                            .frame(width:36,height:36).background(Color.roomInk,in:Circle())
                            .overlay(Circle().strokeBorder(.white,lineWidth:2))
                    } else if VenueMark.hasArtwork(place) {
                        VenueMark(place:place)
                            .overlay(Capsule().strokeBorder(selected ? Color.roomRed:Color.white,lineWidth:2))
                    } else { dot(selected) }
                }.shadow(color:.black.opacity(0.25),radius:3,y:2)
                    .frame(minWidth:44,minHeight:44,alignment:showName ? .center:.bottom)
                    .contentShape(Rectangle())
            }
        }.buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .accessibilityLabel(count > 1 ? "\(count) places including \(place.name)" : place.name)
            .accessibilityValue(selected && selection != nil ? event.mapTime(at:store.now) : "")
            .accessibilityIdentifier((count > 1 ? "map.group.":"map.mark.") + place.id)
    }

    private func kindMark(_ group:GuidePinGroup) -> some View {
        let count = group.members.count
        return Button {
            if count > 1 { cluster = group }
            else if let row = listed.first(where:{ $0.id == group.lead.id }) { store.follow(.place(row)) }
        } label: {
            Group {
                if count > 1 {
                    Text("\(count)").monospacedDigit().font(.subheadline.bold()).foregroundStyle(.white)
                        .frame(width:36,height:36).background(Color.roomInk,in:Circle())
                        .overlay(Circle().strokeBorder(.white,lineWidth:2))
                } else {
                    Image(systemName:kind?.glyph ?? "mappin").font(.system(size:12,weight:.semibold)).foregroundStyle(.white)
                        .frame(width:28,height:28).background(Color.roomInk,in:Circle())
                        .overlay(Circle().strokeBorder(.white,lineWidth:2))
                }
            }.frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).dynamicTypeSize(...DynamicTypeSize.xLarge)
            .accessibilityLabel(count > 1 ? "\(count) places including \(group.lead.name)" : group.lead.name)
            .accessibilityIdentifier((count > 1 ? "map.group.":"map.mark.") + group.lead.id)
    }

    /// The places in view, in the same rows as the browse list.
    private func kindPanel(_ kind:IslandKind) -> some View {
        let ids = Set(visiblePlaces.map(\.id))
        let rows = listed.filter { ids.contains($0.id) }
        return VStack(alignment:.leading,spacing:0) {
            Button { resize(expanded ? .both:.listings) } label: {
                HStack(spacing:10) {
                    VStack(alignment:.leading,spacing:2) {
                        Text(kind.title).font(.subheadline.weight(.semibold))
                        Text("\(rows.count) of \(listed.count) in view").font(.caption).monospacedDigit().foregroundStyle(Color.roomInkSoft)
                    }
                    Spacer()
                    Image(systemName:"chevron.up").font(.caption.weight(.bold)).rotationEffect(.degrees(expanded ? 180:0))
                }.frame(maxWidth:.infinity,minHeight:54,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal,Edition.margin).padding(.top,11)
                .overlay(alignment:.top) {
                    Capsule().fill(.tertiary).frame(width:36,height:4).padding(.top,7).accessibilityHidden(true)
                }
                .highPriorityGesture(handle).accessibilityIdentifier("map.scope")
            Divider()
            PaperList(foot:12) {
                ForEach(rows) { place in
                    PaperRow(id:"place." + place.id) { store.follow(.place(place)) } label: { PlaceRow(place:place) }
                }
                if rows.isEmpty && hasFrame {
                    Button("Show all pins",action:fit).padding(.vertical,18)
                }
            }.accessibilityIdentifier("map.list")
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .background(Color.roomBackground).clipped()
    }

    /// What the map shows: the day's events, or one kind of place.
    private var kinds: some View {
        ScrollView(.horizontal) {
            HStack(spacing:7) {
                chip("Events",nil)
                if !live.villaNights.isEmpty || kind == .villa { chip(IslandKind.villa.title,.villa) }
                ForEach(IslandKind.places) { chip($0.title,$0) }
            }.padding(.horizontal,Edition.margin)
        }.scrollIndicators(.hidden).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    private func chip(_ title:String,_ value:IslandKind?) -> some View {
        let on = kind == value
        return Button {
            store.directoryPin = nil; store.mapFocus = nil
            store.mapKind = value
            Haptics.select()
        } label: {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(on ? Color.white:Color.primary)
                .padding(.horizontal,13).frame(height:36)
                .background(on ? AnyShapeStyle(Color.roomInk):AnyShapeStyle(.regularMaterial),in:Capsule())
                .frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected:[])
            .accessibilityIdentifier("map.kind." + (value?.rawValue ?? "events"))
    }

    /// A tap goes to the villa under it: a free one before one that is taken. Several together come closer first.
    private func touch(_ at:CGPoint) {
        let stay = store.villaStay
        guard let calendar = stay.calendar, let answer = stay.answer, let frame = ground.rested else { return }
        // A price opens the villa it belongs to, also where the dot of another one is nearer to the finger.
        if let price = ground.prices.first(where:{ $0.plate.insetBy(dx:-2,dy:-2).contains(at) }) { villa = price.villa; return }
        let free = Set(answer.free.map(\.id)), (width,points) = VillaDots.place(calendar,frame,in:mapSize)
        let near = zip(calendar.villas,points).compactMap { villa,point in
            point.map { (villa:villa,away:hypot($0.x - at.x,$0.y - at.y),free:free.contains(villa.id)) }
        }.filter { $0.away < 24 }.sorted { $0.away < $1.away }
        let choice = near.filter(\.free)
        guard let first = choice.first ?? near.first else { return }
        if choice.count > 1 && choice[1].away - first.away < width && frame.box.width > MKMapSize.world.width / 40_000 {
            guard let middle = frame.coordinate(at,in:mapSize) else { return }
            let span = MKCoordinateRegion(frame.box).span
            withAnimation(reduceMotion ? nil:.smooth) {
                camera = .region(.init(center:middle,span:.init(latitudeDelta:span.latitudeDelta/3,longitudeDelta:span.longitudeDelta/3)))
            }
            Haptics.select()
        } else { villa = first.villa.pin }
    }

    private func dot(_ selected: Bool) -> some View {
        Circle().fill(selected ? Color.roomRed:Color.roomInk)
            .frame(width:selected ? 15:12,height:selected ? 15:12)
            .overlay(Circle().stroke(.white,lineWidth:2))
    }

    /// Whose signals and whose pins, on one line.
    @ViewBuilder private var credits: some View {
        let signals = showsReports ? IslandVessel.creditNames(yachts) : ""
        let pins = !atSea && directory == nil && places.contains(where:\.usesOpenStreetMap)
        let names = [signals.isEmpty ? nil : signals,pins ? "© OpenStreetMap" : nil].compactMap { $0 }.joined(separator:" · ")
        if !names.isEmpty {
            Group {
                if pins { Link(names,destination:URL(string:"https://www.openstreetmap.org/copyright")!).tint(.primary) } else { Text(names) }
            }.font(.caption2).padding(.horizontal,9).padding(.vertical,4).background(.regularMaterial,in:Capsule())
        }
    }

    /// How many and how old. Opens the list.
    private var yachtChip: some View {
        let newest = yachts.compactMap(\.lastHeard).max()
        let count = yachts.filter { $0.modelURL != nil }.count
        return Button { listsYachts = true } label: {
            VStack(alignment:.leading,spacing:1) {
                Label(yachts.isEmpty ? "Yacht reports" : "Yachts · \(yachts.count)", systemImage:"ferry.fill")
                if yachts.isEmpty {
                    Text("See past visits").font(.caption2)
                } else {
                    Text("Last signal · " + IslandVessel.signalTime(newest)).font(.caption2)
                }
            }
            .font(.caption.weight(.medium)).padding(.horizontal,10).padding(.vertical,6)
            .frame(minHeight: 44)
            .lineLimit(1).minimumScaleFactor(0.78)
            .glassEffect(.regular.interactive(),in:RoundedRectangle(cornerRadius:16))
        }.buttonStyle(.plain).accessibilityIdentifier("map.yachts")
            .accessibilityValue("\(count) in 3D")
    }

    private var allPositions: some View {
        Button {
            onlyVessels = true
            fitYachts()
        } label: {
            Image(systemName:"water.waves").font(.body.weight(.medium))
                .frame(width:46,height:46)
                .glassEffect(.regular.interactive(),in:Circle())
                .contentShape(Circle())
        }.buttonStyle(.plain)
        .accessibilityLabel("Show all \(charted.count) yacht positions")
        .accessibilityIdentifier("map.allYachts")
    }

    private var seaBar: some View {
        HStack(spacing:8) {
            GlassButton("Back to places","chevron.left") {
                onlyVessels = false
                approached = nil
                frameDay()
            }.accessibilityIdentifier("map.leaveYachts")
            Spacer(minLength:0)
            VStack(spacing:1) {
                Text("Last reports · \(charted.count)").font(.subheadline.weight(.semibold))
                Text("\(charted.filter { $0.modelURL != nil }.count) in 3D · May have moved").font(.caption2)
            }.padding(.horizontal,16).frame(minHeight:48)
                .lineLimit(1).minimumScaleFactor(0.78)
                .glassEffect(.regular,in:Capsule())
                .accessibilityElement(children:.combine)
                .accessibilityIdentifier("map.yachtCoverage")
            Spacer(minLength:0)
            controls
        }.padding(.horizontal,Edition.margin)
    }

    @ViewBuilder private var top: some View {
        if atSea {
            seaBar
        } else if let origin {
            HStack {
                Button { dismiss() } label: {
                    HStack(spacing:6) {
                        Image(systemName:"chevron.left").font(.footnote.weight(.semibold))
                        Text("Back to " + origin.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                }.accessibilityIdentifier("map.back").buttonStyle(.glass).tint(.primary).controlSize(.large)
                Spacer(minLength:0)
                controls
            }.padding(.horizontal,Edition.margin)
                .contentShape(Rectangle()).highPriorityGesture(DragGesture(minimumDistance:12,coordinateSpace:.global).onEnded { v in
                    let dy = max(v.translation.height,v.predictedEndTranslation.height)
                    if dy > 50 && dy > abs(v.translation.width) { dismiss() }
                })
        } else {
            VStack(spacing:2) {
            HStack(spacing:6) {
                // Same controls and island day as the Guide. One piece of
                // glass provides contrast over the moving map, in either style.
                if kind != .villa {
                    ViewThatFits(in:.horizontal) {
                        mapDate(short:false)
                        mapDate(short:true)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .glassEffect(.regular.interactive(),in:Capsule())
                }
                Spacer(minLength:0)
                controls
                GlassButton("Search the island","magnifyingglass") { store.follow(.search) }
            }
            .padding(.horizontal,Edition.margin)
            kinds
            }
        }
    }

    private func mapDate(short:Bool) -> some View {
        HStack(spacing:11) {
            EditionDate(short:short)
            Divider().frame(height:18)
            EveningSwitch(overArt:true,compact:short)
        }
        .padding(.horizontal,short ? 8:14).frame(minHeight:48)
        .fixedSize(horizontal:true,vertical:false)
    }

    private var controls: some View {
        Menu {
            Picker("Map style",selection:Binding(get:{ imagery },set:{ aerialOverride = $0 })) {
                Label("Satellite",systemImage:"globe.americas").tag(true)
                Label("Street map",systemImage:"map").tag(false)
            }
            Toggle("Yachts",systemImage:"ferry",isOn:$showsYachts)
        } label: {
            Image(systemName:"arrow.up.left.and.arrow.down.right").font(.system(size:17,weight:.medium))
                .frame(width:30,height:30)
        } primaryAction: { fit() }
        .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).tint(.primary)
        .accessibilityLabel("Fit all locations")
        .accessibilityHint("Touch and hold for map styles")
        .accessibilityAction(named:"Change map style") { aerialOverride = !imagery }
    }
    private func choose(_ event: GuideEvent) {
        selection = event.id
        guard let lat = event.place.latitude, let lon = event.place.longitude else { return }
        withAnimation(reduceMotion ? nil:.smooth) {
            // After a deliberate choice, show its street and nearby rooms.
            // The wide overview is still available from the fit control.
            camera = .region(.init(center:.init(latitude:lat,longitude:lon),span:.init(latitudeDelta:0.0045,longitudeDelta:0.0045)))
        }
    }
    /// From the wide view a dot brings its anchorage close enough to choose a hull.
    private func approach(_ yacht: IslandVessel, glide:Bool = false) {
        guard yacht.canMarkIsland, let at = yacht.coordinate else { return }
        onlyVessels = true
        approached = yacht.id
        // For a directory selection, go directly to the fix while its sheet
        // closes. Reserve the camera move for a deliberate tap on the chart.
        let span = max(0.002, min(0.009, yacht.metres / 19_000))
        withAnimation(glide && !reduceMotion ? .smooth : nil) {
            camera = .region(.init(center:at,span:.init(latitudeDelta:span,longitudeDelta:span)))
        }
    }
    private func fitYachts() {
        let coordinates = charted.compactMap(\.coordinate)
        let lat = coordinates.map(\.latitude), lon = coordinates.map(\.longitude)
        guard let n = lat.max(), let s = lat.min(), let e = lon.max(), let w = lon.min() else { return }
        approached = nil
        let span = MKCoordinateSpan(latitudeDelta:max(0.012, (n-s)*1.62), longitudeDelta:max(0.013,(e-w)*1.16))
        withAnimation(reduceMotion ? nil:.smooth) {
            camera = .region(.init(center:.init(latitude:(n+s)/2,longitude:(e+w)/2),span:span))
        }
    }

    private func frameDay() {
        if atSea { fitYachts() }
        else if let pin = directory {
            camera = .region(.init(center:.init(latitude:pin.lat,longitude:pin.lon),span:.init(latitudeDelta:0.005,longitudeDelta:0.005)))
        } else if let id = origin == nil ? store.mapFocus : (fitAll ? nil : origin?.id), let event = mapped.first(where:{ $0.id == id }) {
            choose(event)
        } else if kind == nil, let event = mapped.first, places.count == 1 { choose(event) }
        else if kind == .villa {
            // The villas from coast to coast, raised a little clear of the button at the foot.
            let spots = live.pins.filter { $0.kind == .villa }, lat = spots.map(\.lat), lon = spots.map(\.lon)
            let north = lat.max() ?? 17.921, south = lat.min() ?? 17.886, east = lon.max() ?? -62.791, west = lon.min() ?? -62.867
            selection = nil
            camera = .region(.init(center:.init(latitude:(north+south)/2-0.003,longitude:(east+west)/2),
                                  span:.init(latitudeDelta:1.1*(north-south),longitudeDelta:1.1*(east-west))))
        } else {
            selection = nil
            // The guide frames its places. A distant report must never zoom
            // the entire programme out into a single cluster. The waves
            // button always fits every position, including offshore signals.
            if places.isEmpty && !charted.isEmpty { fitYachts(); return }
            let lat = places.compactMap(\.latitude)
            let lon = places.compactMap(\.longitude)
            let north = lat.max() ?? 17.925, south = lat.min() ?? 17.875
            let east = lon.max() ?? -62.79, west = lon.min() ?? -62.88
            // MapKit fits the remaining area after date, reports and credits.
            let padding = charted.isEmpty ? 2.1:1.62
            camera = .region(.init(center:.init(latitude:(north+south)/2,longitude:(east+west)/2),
                                  span:.init(latitudeDelta:max(0.012,padding*(north-south)),longitudeDelta:max(0.013,1.34*(east-west)))))
        }
    }
}

/// Keep the actual mark clear of the refracting edge. Some original site icons
/// contain substantial whitespace, so their optical sizes differ.
struct VenueBubble: View {
    let place: IslandEdition.Place
    private var diameter:CGFloat { 60 }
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
        let dark = place.id == "tropical"
        // One interactive glass surface. The venue mark always stays sharp.
        return ZStack {
            if VenueMark.hasArtwork(place) {
                Image("Venue-" + place.id).renderingMode(.original).resizable().scaledToFit()
                    .frame(width:artwork,height:artwork)
                    .frame(width:diameter-8,height:diameter-8)
                    .clipShape(Circle())
                    .blendMode(paper ? .multiply:.normal)
            } else {
                Image(systemName:"chevron.right").font(.body.weight(.medium))
            }
        }
        .frame(width:diameter,height:diameter)
        .contentShape(Circle())
        .glassEffect(.regular.tint(dark ? .black:.white.opacity(0.7)).interactive(),in:Circle())
        .accessibilityHidden(true)
    }
}

/// The public model directory and the villa calendar share unit identifiers.
/// Tapping a villa reuses the full dossier, including rates and requests.
private struct ModelledVillas: View {
    let live: IslandLive
    let locate: (IslandPin) -> Void
    @State private var selected: IslandPin?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(live.villaModels) { model in
                Button {
                    selected = model.pin(in: live.pins)
                } label: {
                    HStack(spacing: 14) {
                        CachedAsyncImage(url: model.previewURL) { $0.resizable().scaledToFit() }
                            placeholder: { Color.clear }
                            .frame(width: 104, height: 72)
                            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.name).font(.didot(23))
                            Text([model.area, model.bedrooms?.asBedrooms].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                            Text("3D exterior · \(model.fileSize)").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("villa3D." + model.id)
            }
            .listStyle(.plain)
            .navigationTitle("Villas in 3D").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await live.refreshPins() }
            .sheet(item: $selected) { pin in
                UnitDossier(pin: live.pins.first { $0.kind == .villa && $0.id == pin.id } ?? pin,
                            onShowOnMap: { place in selected = nil; locate(place) })
                .presentationDetents([.large])
            }
        }
    }
}
