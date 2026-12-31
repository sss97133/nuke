import SwiftUI

/// Shared trim and type for the daily edition, its map and the print reader.
enum Edition {
    static let margin: CGFloat = 20
    static let column: CGFloat = 680
    static var headline:Font { .didot(44,relativeTo:.largeTitle) }
    static var title:Font { .didot(24,relativeTo:.title3) }
}

struct GuideRoot: View {
    @State private var store = GuideStore()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var guide = store
        NavigationStack(path:$guide.path) {
            TabView(selection:$guide.tab) {
                Tab("Guide", systemImage:"list.bullet", value: GuideTab.guide) { GuideDayView() }
                Tab("Map", systemImage:"map", value: GuideTab.map) { GuideMap() }
                Tab("Magazine", systemImage:"book", value: GuideTab.magazine) { GuideLibrary() }
                Tab("Plans", systemImage:"bookmark", value: GuideTab.plans) { GuidePlans() }
            }
            .tabBarMinimizeBehavior(.never)
            .navigationTitle(store.tab.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(.hidden,for:.navigationBar)
            .navigationDestination(for:GuidePage.self) { page in
                switch page {
                case .event(let id,let source): GuideDetail(id:id,source:source)
                case .search: GuideSearch()
                case .pulse: IslandPulseView()
                case .browse(let kind): IslandBrowse(kind:kind)
                case .place(let place): PlacePage(place:place)
                case .tables: TablesTonight()
                case .villas(let stay): VillaList(stay:stay)
                case .yachts: YachtIndex()
                case .cars: CarList()
                case .collection: CollectionPage()
                case .car(let car,let week): CarPage(car:car,week:week)
                case .yacht(let vessel): VesselSheet(vessel:vessel) { store.showMap($0) }.toolbarVisibility(.visible,for:.navigationBar)
                }
            }
        }
        .tint(Color.roomRed)
        .sheet(item:$store.sheet) { destination in
            switch destination {
            case .calendar: GuideCalendar()
            case .consult: NavigationStack { Consultation() }
            case .evening: NavigationStack { Consultation(evening:true) }
            case .today: NavigationStack { Consultation(todayOnly:true) }
            case .preferences: NavigationStack { GuideChoices() }
            case .inbox: NavigationStack { RequestsTray() }
            case .shelf: NavigationStack { MagazineShelfView() }
            case .place(let pin,let night):
                UnitDossier(pin:pin, onShowOnMap: { chosen in
                    store.directoryPin = chosen
                    store.returnTo(.map)
                }, night:night)
            }
        }
        .environment(store)
        .onOpenURL { url in Task { await store.arrive(url) } }
        .onChange(of:phase) { _, value in
            if value == .background { store.activity.resetVisit() }
        }
        .task(id:phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                let now = Date()
                store.updateClock(now)
                let seconds = 60 - now.timeIntervalSince1970.truncatingRemainder(dividingBy:60)
                do { try await Task.sleep(for:.seconds(seconds + 0.05)) } catch { break }
            }
        }
        .task(id:phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await store.refresh()
                do { try await Task.sleep(for:.seconds(store.reached ? 241 : 20)) } catch { break }
            }
        }
    }
}

/// A sheet or a reader closes when the guide goes somewhere beneath it: a row in it, "Show on the map" or a friend's link.
private struct ClosesOnMove: ViewModifier {
    @Environment(GuideStore.self) private var store: GuideStore?
    @Environment(\.dismiss) private var dismiss
    func body(content:Content) -> some View { content.onChange(of:store?.moves) { dismiss() } }
}
extension View { func closesOnMove() -> some View { modifier(ClosesOnMove()) } }

struct GuideClose: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Button("Close",systemImage:"xmark") { dismiss() }.labelStyle(.iconOnly)
    }
}

/// Native interactive glass sits over the page. Display typography stays on the page itself.
struct GlassButton: View {
    let title: String, icon: String
    var action: () -> Void
    init(_ title: String, _ icon: String, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.action = action
    }
    var body: some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:18, weight:.medium)).frame(width:30,height:30)
        }.buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
            .tint(.primary).accessibilityLabel(title)
    }
}

struct HouseBar: View {
    @Environment(GuideStore.self) private var store
    let tab: GuideTab
    var overPhoto = false
    var photo:GuideFolio.Photograph? = nil
    var openPhoto:(() -> Void)? = nil

    private var masthead:some View {
        VStack(spacing:3) {
            Image("LOfficielWordmark").renderingMode(.template).resizable().scaledToFit()
                .frame(width:110)
            Text("ST BARTH").font(.system(size:8,weight:.semibold)).tracking(3.2).padding(.leading,4)
        }
        .foregroundStyle(overPhoto ? Color.white:Color.roomInk)
        .shadow(color:overPhoto ? .black.opacity(0.25):.clear,radius:3)
        .frame(minHeight:46).contentShape(Rectangle())
        .accessibilityElement(children:.ignore).accessibilityLabel("L’Officiel St Barth")
    }

    var body:some View {
        HStack(spacing:8) {
            if let openPhoto {
                Button(action:openPhoto) { masthead }.buttonStyle(.plain)
                    .accessibilityLabel("Read the cover story")
                    .accessibilityIdentifier("guide.masthead")
            } else { masthead }
            Spacer(minLength:0)
            GlassEffectContainer(spacing:6) {
                HStack(spacing:0) {
                    if tab == .plans {
                        Button { store.sheet = .inbox } label: {
                            Image(systemName:RequestStore.shared.requests.isEmpty ? "tray":"tray.full")
                                .frame(width:48,height:48).contentShape(Rectangle())
                        }.accessibilityLabel("Requests").accessibilityIdentifier("plans.requests")
                    } else if tab == .magazine {
                        Button { store.sheet = .shelf } label: {
                            Image(systemName:"books.vertical").frame(width:48,height:48).contentShape(Rectangle())
                        }.accessibilityLabel("All issues")
                    } else if let photo, let openPhoto {
                        Button(action:openPhoto) {
                            HStack(spacing:6) {
                                Image(systemName:"book").font(.subheadline)
                                Text("p. \(photo.page)").font(.footnote.weight(.semibold))
                                    .monospacedDigit().contentTransition(.numericText())
                            }
                            .padding(.leading,16).padding(.trailing,10)
                            .frame(minHeight:48).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Open photograph. " + photo.label)
                        .accessibilityIdentifier("guide.photo")
                    } else {
                        Button { store.sheet = .calendar } label: {
                            Image(systemName:"calendar").frame(width:48,height:48).contentShape(Rectangle())
                        }.accessibilityLabel("Choose a date")
                    }
                    Divider().frame(height:18)
                    Button { store.follow(.search) } label: {
                        Image(systemName:"magnifyingglass").frame(width:48,height:48).contentShape(Rectangle())
                    }.accessibilityLabel("Search the island")
                }
                .font(.body.weight(.medium)).buttonStyle(.plain)
                .foregroundStyle(overPhoto ? .white:Color.roomInk)
                .glassEffect(overPhoto ? .clear.tint(.black.opacity(0.33)).interactive():.regular.interactive(),in:Capsule())
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .frame(minHeight:54)
        .padding(.horizontal,Edition.margin).padding(.vertical,4)
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("edition.masthead")
    }
}

/// A persistent edge with the same reading width on both paper tabs. Content
/// clips at the masthead instead of sliding through the status indicators.
/// Choose a stop using the actual printed rows. When only one full pair
/// fits, momentum must not leave the second pair stranded under the tabs.
private struct ShelfTurn: ScrollTargetBehavior {
    let singleRow:Bool

    func updateTarget(_ target:inout ScrollTarget, context:TargetContext) {
        let start = context.originalTarget.rect
        let layout = ViewAlignedScrollTargetBehavior(limitBehavior:.never,anchor:.top)
        layout.updateTarget(&target,context:context)
        guard singleRow, context.velocity.dy != 0,
              abs(target.rect.minY-start.minY) > start.height else { return }
        // Ask the layout for the row nearest half a page away. Keep the
        // original landing if the opening cover itself fills the viewport.
        let direction:CGFloat = target.rect.minY > start.minY ? 1 : -1
        var nearer = target
        nearer.rect = start.offsetBy(dx:0,dy:direction*start.height/2)
        layout.updateTarget(&nearer,context:context)
        if direction*(nearer.rect.minY-start.minY) > 1 { target = nearer }
    }
}

struct PaperTab<Content:View>:View {
    let tab:GuideTab
    var singleRow = false
    @ViewBuilder let content:() -> Content
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var vertical

    private var pages:some View {
        ScrollView {
            content()
                .frame(maxWidth:tab == .plans ? Edition.column : nil,alignment:.leading)
                .frame(maxWidth:.infinity,alignment:.leading)
        }
        .scrollEdgeEffectStyle(.soft,for:.bottom)
        .accessibilityIdentifier("edition." + tab.rawValue)
    }

    var body:some View {
        VStack(spacing:0) {
            HouseBar(tab:tab)
            if tab == .magazine && !type.isAccessibilitySize && vertical != .compact {
                pages.scrollTargetBehavior(ShelfTurn(singleRow:singleRow))
            } else {
                pages
            }
        }.background(Color.roomBackground)
    }
}

struct EditionDate:View {
    @Environment(GuideStore.self) private var store
    var short = false
    var body:some View {
        Button { store.sheet = .calendar } label: {
            HStack(spacing:7) {
                if !short { Image(systemName:"calendar").font(.subheadline) }
                Text(IslandDay.label(store.day,short ? "d MMM":"EEE, d MMM"))
                    .font(.footnote.weight(.semibold)).fixedSize(horizontal:true,vertical:false)
                Image(systemName:"chevron.down").font(.caption2.weight(.bold))
            }.frame(minHeight:44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose a date")
        .accessibilityValue(IslandDay.label(store.day,"EEEE d MMMM yyyy"))
    }
}

struct EditionPhoto: View {
    let url: URL?
    var contain = false
    var anchor: Alignment = .center
    var offsetPercent = 0
    var headroom: CGFloat = 0

    // The magazine pages already in this edition can lead immediately,
    // even on the first offline launch. Other URLs keep the usual loader.
    private var local: UIImage? {
        guard let url, let name = BundledPages.resources[url] else { return nil }
        return UIImage(named:name)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors:[Color(red:0.11,green:0.25,blue:0.31), Color(red:0.06,green:0.11,blue:0.14)],
                               startPoint:.topLeading,endPoint:.bottomTrailing)
                if let local {
                    let surplus = max(0,geo.size.width * local.size.height / max(1,local.size.width) - geo.size.height)
                    let art = Image(uiImage:local).resizable().scaledToFill()
                    VStack(spacing:0) {
                        if headroom > 0 {
                            // Only the status bar gets an extension of the top
                            // edge. The original page below it stays in ratio.
                            art.frame(width:geo.size.width,height:headroom,alignment:.top)
                                .clipped().scaleEffect(x:1,y:-1)
                                .blur(radius:12,opaque:true)
                        }
                        art.frame(width:geo.size.width,height:max(1,geo.size.height-headroom),alignment:anchor)
                            .offset(y: -surplus * CGFloat(offsetPercent) / 100)
                            .clipped()
                    }
                } else {
                    CachedAsyncImage(url:url) { image in
                        if contain {
                            image.resizable().scaledToFill()
                                .frame(width:geo.size.width,height:geo.size.height)
                                .clipped().blur(radius:22,opaque:true)
                                .overlay { image.resizable().scaledToFit() }
                        } else {
                            image.resizable().scaledToFill()
                                .frame(width:geo.size.width,height:geo.size.height,alignment:anchor)
                        }
                    } placeholder: { Color.clear }.id(url)
                }
            }.frame(width:geo.size.width,height:geo.size.height).clipped()
        }.accessibilityHidden(true)
    }
}

extension CGSize {
    // Both panes need room for controls inside the iPhone's safe insets.
    var fitsGuideColumns: Bool { width >= 600 && width > height }
}

struct GuideDayView: View {
    @Environment(GuideStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorScheme) private var scheme
    @State private var offsetHigh = false
    @State private var position = ScrollPosition(edge:.top)
    @State private var showEarlier = false
    /// How tall the strip of kinds stands between the cover and the filter line.
    @State private var strip: CGFloat = 0
    private struct CoverStory: Identifiable {
        let issue: MagazineService.Issue
        let photo: GuideFolio.Photograph
        var id: String { photo.id }
    }
    @Namespace private var photoTransition
    @State private var coverStory: CoverStory?

    var body: some View {
        GeometryReader { geo in
            if geo.size.fitsGuideColumns {
                wideDay(geo.size)
            } else {
                singleDay(geo)
            }
        }.fullScreenCover(item:$coverStory,onDismiss:{ store.readingPhoto = false }) { story in
            let reader = ReaderView(issue:story.issue,initialPage:story.photo.page,origin:story.photo,shelf:store.issues).closesOnMove()
            if reduceMotion || offsetHigh || size.isAccessibilitySize {
                reader
            } else {
                reader.navigationTransition(.zoom(sourceID:"picture",in:photoTransition))
            }
        }
    }

    private func wideDay(_ bounds:CGSize) -> some View {
        let photo = !size.isAccessibilitySize
        return HStack(spacing:0) {
            ScrollView {
                compact(top:6,sidebar:true,photo:photo)
                    .frame(minHeight:bounds.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .environment(\.colorScheme,photo ? .dark:scheme)
            .background {
                if photo {
                    coverImage()
                        .overlay { LinearGradient(colors:[.clear,.black.opacity(0.52)],startPoint:.top,endPoint:.bottom) }
                        .contentShape(Rectangle()).onTapGesture { openPhotograph() }
                        .matchedTransitionSource(id:"picture",in:photoTransition)
                        .ignoresSafeArea(edges:[.top,.leading,.bottom])
                }
            }
            .frame(width:max(294,bounds.width * 0.425))
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    programmeLine(onCover:false).id("top")
                    // On its side a phone has room for the strip or for the day. The day comes first.
                    let low = bounds.height < 600
                    if !size.isAccessibilitySize && !low { KindStrip() }
                    programme()
                    if !size.isAccessibilitySize && low { KindStrip().padding(.bottom,20) }
                }
                .refreshable { await store.refresh(force:true) }
                .onChange(of:store.day) { reader.scrollTo("top",anchor:.top) }
                .onChange(of:store.eveningOnly) { reader.scrollTo("top",anchor:.top) }
            }
        }.background(Color.roomBackground)
    }

    // The top of the printed programme is the filter line itself. It pins at
    // the safe edge when the cover leaves, then travels back with the cover.
    // Nothing is inserted over a row as it scrolls into view.
    private func singleDay(_ geo:GeometryProxy) -> some View {
        let inset = geo.safeAreaInsets.top
        let photo = geo.size.height >= 485 && !size.isAccessibilitySize
        let height = min(464,max(309,geo.size.width * 0.94))
        return ScrollView {
            LazyVStack(spacing:0,pinnedViews:size.isAccessibilitySize ? []:[.sectionHeaders]) {
                if photo {
                    cover(top:inset,height:height)
                        .id("top")
                        .contentShape(Rectangle())
                        .simultaneousGesture(DragGesture(minimumDistance:32).onEnded { v in
                            let shift = v.translation
                            guard abs(shift.width) > max(54,geo.size.width / 6),
                                  abs(shift.width) > 2 * abs(shift.height) else { return }
                            moveDay(shift.width < 0 ? 1:-1)
                        })
                        .accessibilityAction(named:"Previous day") { moveDay(-1) }
                        .accessibilityAction(named:"Next day") { moveDay(1) }
                } else { compact(top:0).id("top") }
                if !size.isAccessibilitySize {
                    KindStrip().onGeometryChange(for:CGFloat.self) { $0.size.height } action: { strip = $0 }
                }
                Section {
                    programme()
                } header: {
                    programmeLine(onCover:photo)
                }
            }
        }
        .accessibilityIdentifier("edition.guide")
        .scrollPosition($position)
        .coordinateSpace(name:"edition.fold")
        .scrollEdgeEffectHidden(photo,for:.top)
        // While paging through the programme, the pinned line and
        // status indicators share the paper. Only art crosses that edge.
        .overlay(alignment:.top) {
            if offsetHigh || !photo {
                Color.roomBackground.frame(height:inset)
                    .offset(y:-inset).allowsHitTesting(false)
            }
        }
        .refreshable { await store.refresh(force:true) }
        .onScrollGeometryChange(for:Bool.self) { g in
            g.contentOffset.y + g.contentInsets.top >= height - inset - 1
        } action: { _,raised in offsetHigh = raised }
        .onChange(of:store.day) { position.scrollTo(edge:.top) }
        .onChange(of:store.area) { if offsetHigh { position.scrollTo(y:photo ? max(0,height + strip - inset):0) } }
        .onChange(of:store.eveningOnly) { if offsetHigh { position.scrollTo(y:photo ? max(0,height + strip - inset):0) } }
        .background(Color.roomBackground)
    }

    private func moveDay(_ step: Int) {
        let next = IslandDay.shift(store.day,step)
        guard next != store.day else { return }
        store.select(next)
        Haptics.select()
    }

    private func coverImage(top:CGFloat = 0) -> some View {
        ZStack {
            EditionPhoto(url:store.hero,anchor:.top,offsetPercent:store.photograph?.offset ?? 0,
                         headroom:store.photograph?.headroom == true ? top * 0.65 : 0)
                .id(store.hero).transition(.opacity)
            LinearGradient(stops:[.init(color:.clear,location:0.42),
                .init(color:.black.opacity(0.49),location:0.61),.init(color:.black.opacity(0.72),location:1)],
                           startPoint:.top,endPoint:.bottom)
        }
        .overlay(alignment:.top) {
            // Light for the clock stays with the phone as the artwork travels.
            LinearGradient(colors:[.black.opacity(0.68),.black.opacity(0.45),.clear],
                           startPoint:.top,endPoint:.bottom)
                .frame(height:top+78)
                .visualEffect { view, proxy in
                    view.offset(y:top > 0 ? max(0,-proxy.frame(in:.named("edition.fold")).minY - top):0)
                }
        }
        .clipped()
        .animation(reduceMotion ? nil:.smooth(duration:0.44),value:store.hero)
    }

    private var issue: CoverStory? {
        guard let photo = store.photograph,
              let issue = store.issues.first(where:{ $0.slug == photo.story.slug }),
              issue.pageCount >= photo.story.last else { return nil }
        return CoverStory(issue:issue,photo:photo)
    }

    private func openPhotograph() {
        guard let issue else { store.tab = .magazine; return }
        Haptics.select()
        store.readingPhoto = true
        coverStory = issue
    }

    private func cover(top:CGFloat,height:CGFloat) -> some View {
        VStack(spacing:0) {
            HouseBar(tab:.guide,overPhoto:true,photo:issue?.photo,openPhoto:openPhotograph)
            Spacer(minLength:12)
            VStack(alignment:.leading,spacing:9) {
                Text(store.dayTitle)
                    .font(.didot(46)).tracking(-1.6)
                    .minimumScaleFactor(0.61).lineLimit(1)
                    .contentTransition(.opacity)
                    .accessibilityAddTraits(.isHeader)
                PulseControls(overPhoto:true)
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(.horizontal,Edition.margin).padding(.bottom,9)
            .foregroundStyle(.white)
        }
        .frame(height:height-top)
        // The cover has two different edges. Its photograph can run all the
        // way to the glass. Its live type stops at the safe reading edge.
        .mask {
            GeometryReader { frame in
                let y = max(0,-frame.frame(in:.named("edition.fold")).minY)
                Rectangle().padding(.top,y)
            }
        }
        .background(alignment:.bottom) {
            // The print continues behind the status indicators. Text and
            // controls stay inside the system's actual margins.
            coverImage(top:top).frame(height:height)
                .contentShape(Rectangle()).onTapGesture { openPhotograph() }
                .matchedTransitionSource(id:"picture",in:photoTransition)
        }
    }

    private func compact(top:CGFloat,sidebar:Bool = false,photo:Bool = false) -> some View {
        VStack(spacing:18) {
            HouseBar(tab:.guide,overPhoto:photo,photo:issue?.photo,openPhoto:openPhotograph)
            if sidebar { Spacer(minLength:0) }
            HStack(alignment:.center) {
                VStack(alignment:.leading,spacing:5) {
                    EditionDate()
                    Text(store.dayTitle).font(.didot(35)).tracking(-1.1)
                        .minimumScaleFactor(0.7).lineLimit(size.isAccessibilitySize ? nil:1)
                }
                Spacer(minLength:4)
                if !size.isAccessibilitySize && !sidebar { DayArrows() }
            }.padding(.horizontal,Edition.margin)
            HStack {
                EveningSwitch(overArt:photo)
                Spacer()
                if size.isAccessibilitySize || sidebar { DayArrows() }
            }.padding(.horizontal,Edition.margin)
            PulseControls().padding(.horizontal,Edition.margin)
        }.padding(.top,top+5).padding(.bottom,sidebar ? 14:5)
    }

    private func programmeLine(onCover:Bool) -> some View {
        VStack(spacing:0) {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:7) {
                    if onCover { EditionDate(short:true); Spacer(minLength:0); EveningSwitch() }
                    else { Eyebrow(store.eveningOnly ? "Evening":"Programme") }
                    Spacer(minLength:0)
                    AreaPicker()
                    Spacer(minLength:0)
                    matchButton
                }.fixedSize(horizontal:false,vertical:true)
                VStack(spacing:0) {
                    if onCover { HStack { EditionDate(); Spacer(); EveningSwitch() } }
                    HStack { AreaPicker(); Spacer(minLength:8); matchButton }
                }
            }
            .padding(.horizontal,Edition.margin).padding(.vertical,4)
            Divider()
        }
        .background(Color.roomBackground)
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("programme.controls")
    }

    private var matchButton: some View {
        Button { store.sheet = store.consultation } label: {
            Text("Match me").font(.footnote.weight(.semibold))
                .fixedSize(horizontal:true,vertical:false).frame(minHeight:44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("guide.consult").buttonStyle(.plain).foregroundStyle(Color.roomRed)
    }

    @ViewBuilder private func programme() -> some View {
        let events = store.dayEvents
        let board = store.timeline
        // The selected timeline owns inclusion and order. A photograph belongs
        // to the listing a reader opens, never to a slot above another date.
        VStack(alignment:.leading,spacing:0) {
            let pick = store.suggestedEvent
            ForEach(board.sections) { section in
                if !section.title.isEmpty {
                    Eyebrow(section.title,color:section.title.hasPrefix("Now") ? .roomRed:.secondary).padding(.vertical,13)
                }
                GuideList(events:section.events,pick:pick)
            }
            let names = store.biggestNames
            if !names.isEmpty {
                Eyebrow("Biggest names this week").padding(.top,26).padding(.bottom,13)
                    .accessibilityIdentifier("guide.names")
                Divider()
                ForEach(names) { event in
                    GuideRow(event:event,scope:"guide.name.",dated:true,act:event.unnamedAct) { store.follow(.event(event.id,.guide)) }
                    Divider()
                }
                Text("Chosen by the artists’ public following").font(.caption).foregroundStyle(.secondary).padding(.vertical,12)
            }
            if !store.specialEvents.isEmpty {
                wayOn("All \(store.specialEvents.count) special events",id:"guide.special") { store.follow(.browse(.special)) }
            }
            if size.isAccessibilitySize { IslandKinds().padding(.top,18) }
            if !board.earlier.isEmpty {
                DisclosureGroup(isExpanded:$showEarlier) {
                    GuideList(events:board.earlier.reversed())
                } label: {
                    Text("Earlier today · \(board.earlier.count)").font(.subheadline.weight(.medium)).frame(minHeight:46)
                }.padding(.vertical,12).onChange(of:store.day) { showEarlier = false }
            }
            if !board.daytime.isEmpty {
                DisclosureGroup {
                    GuideList(events:board.daytime)
                } label: {
                    Text("Daytime · Time unconfirmed (\(board.daytime.count))")
                        .font(.subheadline.weight(.medium)).frame(minHeight:46)
                }.id(store.day)
            }
            if events.isEmpty {
                VStack(alignment:.leading,spacing:14) {
                    Text(store.eveningOnly ? "No evening starts listed." : "No listings checked for this date.").font(.didot(24))
                    if store.eveningOnly {
                        Button("Show the full day") { store.changePeriod() }.buttonStyle(.glass)
                    }
                    if !store.area.isEmpty {
                        Button("Show all areas") { store.area = "" }.buttonStyle(.glass)
                    }
                    if let day = store.firstUpcoming {
                        Button("See " + IslandDay.label(day)) { store.select(day) }.buttonStyle(.glass)
                    }
                    Button("Ask for ideas") { store.sheet = store.consultation }
                }.padding(.vertical,22)
            }
            if let edition = store.edition {
                HStack {
                    Text("Selected events · Island time\nChecked " + IslandDay.label(edition.checked,"d MMM yyyy") + (store.checkedOnline ? "" : " · On device"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    DayArrows()
                }.padding(.vertical,20)
                if let story = issue {
                    Button(action:openPhotograph) {
                        VStack(alignment:.leading,spacing:4) {
                            Text("\(story.photo.story.title) · p. \(story.photo.page)").font(.footnote.weight(.medium))
                            Text("Photography by " + story.photo.story.photographer).font(.caption).foregroundStyle(.secondary)
                        }.frame(minHeight:44)
                    }.buttonStyle(.plain).accessibilityIdentifier("guide.coverStory")
                        .accessibilityLabel(story.photo.label)
                }
            }
            Button { store.sheet = .consult } label: {
                HStack {
                    VStack(alignment:.leading,spacing:6) {
                        Text("What suits us?").font(.didot(28))
                        Text(store.currentStay?.caption ?? "Compare plans for your stay").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName:"chevron.right").font(.title3)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.vertical,24).accessibilityIdentifier("guide.stay")
        }.padding(.horizontal,Edition.margin).padding(.bottom,24)
    }
}

struct EveningSwitch: View {
    var overArt = false
    var compact = false
    @Environment(GuideStore.self) private var store
    var body: some View {
        let title = store.day == store.today ? "Tonight" : "Evening"
        Button { store.changePeriod() } label: {
            HStack(spacing:7) {
                Image(systemName:store.eveningOnly ? "moon.fill":"moon")
                if !compact { Text(title) }
                if store.eveningOnly { Image(systemName:"xmark").font(.caption2.weight(.bold)) }
            }.font(.footnote.weight(store.eveningOnly ? .bold:.medium)).fixedSize(horizontal:true,vertical:false)
                .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .foregroundStyle(store.eveningOnly && !overArt ? Color.roomRed:Color.primary)
            .accessibilityIdentifier("guide.evening")
            .accessibilityLabel(title)
            .accessibilityValue(store.eveningOnly ? "Selected":"All day")
            .accessibilityHint(store.eveningOnly ? "Show all day" : "Show evening starts")
            .accessibilityAddTraits(store.eveningOnly ? .isSelected:[])
    }
}

struct DayArrows: View {
    @Environment(GuideStore.self) private var store
    var body: some View {
        HStack(spacing:0) {
            ForEach([-1,1],id:\.self) { n in
                Button { store.select(IslandDay.shift(store.day,n)) } label: {
                    Image(systemName:n == -1 ? "chevron.left":"chevron.right").font(.subheadline.weight(.medium))
                        .frame(width:44,height:44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(n == -1 ? "Previous day":"Next day")
            }
        }.glassEffect()
    }
}

struct GuideList: View {
    let events: [GuideEvent]
    var scope = "guide.row."
    var pick: (event:GuideEvent,reason:String)?
    @Environment(GuideStore.self) private var store
    var body: some View {
        Divider()
        ForEach(events) { event in
            let reason = pick?.event.id == event.id ? pick?.reason : nil
            let source: GuideSurface = scope == "pulse.row." ? .pulse : reason == nil ? .guide : .suggestion
            GuideRow(event:event,scope:scope,reason:reason,source:source) { store.follow(.event(event.id,source)) }
                .guideExposure(event,surface:source,enabled:source != .pulse && store.activity.sharing)
            Divider()
        }
    }
}

struct GuideRow: View {
    let event: GuideEvent
    var scope = "guide.row."
    var dated = false
    var act: String?
    var reason: String?
    var source: GuideSurface = .guide
    @ScaledMetric(relativeTo:.caption2) private var timeWidth:CGFloat = 65
    var open: () -> Void
    @Environment(GuideStore.self) private var store
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.verticalSizeClass) private var vertical

    @ViewBuilder private var copy: some View {
        let p = event.programme
        #if DEBUG
        if GuideStore.testing && ProcessInfo.processInfo.environment["LOFFICIEL_COPY_STYLE"] == "pick" && p.id == "festive-lunch" {
            Eyebrow("L’Officiel pick")
        }
        #endif
        Text(event.title).font(Edition.title).tracking(-0.4)
        if let take = p.take, !dated {
            let terms = [event.cost,p.basis == "reported" ? "Reported":nil,
                         event.isParty ? "Event start · Set time unconfirmed":nil].compactMap { $0 }
            Text(event.place.name + " · " + take)
                .font(.footnote).foregroundStyle(Color.primary.opacity(0.78)).fixedSize(horizontal:false,vertical:true)
            if !terms.isEmpty { Text(terms.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary) }
        } else {
            Text([act,event.subtitle].compactMap { $0 }.joined(separator:"  ·  ")).font(.footnote).foregroundStyle(.secondary)
        }

    }

    var body: some View {
        HStack(spacing:0) {
            Button(action:open) {
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:6)) : AnyLayout(HStackLayout(alignment:.top,spacing:11))
                layout {
                    VStack(alignment:.leading,spacing:4) {
                        if dated { Text(IslandDay.label(event.day,"d MMM")).font(.caption.weight(.medium)) }
                        if let next = event.serviceBoundary(store.now), !dated || event.phase(store.now) == .intermission {
                            Text(next.label).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                            Text(next.time).font(.subheadline.weight(.medium)).monospacedDigit()
                        } else {
                            Text(event.hour).font(.subheadline.weight(.medium)).monospacedDigit()
                        }
                        Countdown(event:event,small:true)
                        if event.programme.start == nil && event.hour != "TBC" {
                            Text("Time TBC").font(.caption2).foregroundStyle(.secondary)
                        }
                    }.frame(width:size.isAccessibilitySize ? nil:timeWidth,alignment:.leading)
                    VStack(alignment:.leading,spacing:4) {
                        if let reason {
                            Eyebrow("For you · "+reason).accessibilityLabel(Text("For you. "+reason))
                        }
                        copy
                    }
                    Spacer(minLength:0)
                }.padding(.vertical,vertical == .compact ? 11:15).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier(reason == nil ? scope + event.id : "guide.suggestion")
            Spacer(minLength:0)
            SaveAction(event:event,surface:source)
        }
    }
}

struct SaveAction: View {
    let event: GuideEvent
    var surface:GuideSurface = .plans
    @Environment(GuideStore.self) private var store
    var body: some View {
        let saved = store.hasSaved(event.id)
        Button { store.toggle(event,surface:surface) } label: {
            Image(systemName:saved ? "bookmark.fill":"bookmark").font(.body)
                .foregroundStyle(saved ? Color.roomRed:Color.primary).frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel((saved ? "Remove from plans, ":"Save to plans, ") + event.title)
            .accessibilityIdentifier("guide.save."+event.id)
    }
}

struct GuideCalendar: View {
    @Environment(GuideStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:15) {
                    DatePicker("Island date", selection:Binding(get:{ IslandDay.date(store.day) ?? Date() },
                        set:{ store.select(IslandDay.key($0)); dismiss() }), displayedComponents:.date)
                        .datePickerStyle(.graphical).environment(\.timeZone,IslandDay.zone)
                    HStack {
                        Button("Today") { store.select(store.today); dismiss() }.buttonStyle(.glass)
                        Button("Tomorrow") { store.select(IslandDay.shift(store.today,1)); dismiss() }.buttonStyle(.glass)
                    }
                    Eyebrow("Dates with listings").padding(.top,12)
                    ForEach(Array(Set(store.events.map(\.day))).sorted().filter { $0 >= IslandDay.key(store.now) },id:\.self) { key in
                        Button {
                            store.select(key); dismiss()
                        } label: {
                            HStack {
                                Text(IslandDay.label(key,"EEE d MMM")).font(.subheadline.weight(.medium))
                                Spacer()
                                let events = store.events.filter { $0.day == key && (!store.eveningOnly || $0.eveningStart) }
                                Text(events.first(where:{ $0.isParty })?.title ?? "\(events.count) listed")
                                    .foregroundStyle(.secondary).font(.subheadline)
                            }.frame(minHeight:44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }.padding(.horizontal,20)
            }.navigationTitle("St Barth").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { GuideClose() } }
        }
    }
}
