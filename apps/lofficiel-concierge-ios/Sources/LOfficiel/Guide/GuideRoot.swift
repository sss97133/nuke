import SwiftUI

struct GuideRoot: View {
    @State private var store = GuideStore()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView(selection: $store.tab) {
            Tab("Guide", systemImage:"list.bullet", value: GuideTab.guide) { GuideDayView() }
            Tab("Map", systemImage:"map", value: GuideTab.map) { GuideMap() }
            Tab("Magazine", systemImage:"book", value: GuideTab.magazine) { GuideLibrary() }
            Tab("Plans", systemImage:"bookmark", value: GuideTab.plans) { GuidePlans() }
        }
        .tint(Color.roomRed)
        .sheet(item:$store.sheet) { destination in
            switch destination {
            case .calendar: GuideCalendar()
            case .search: NavigationStack { GuideSearch() }
            case .consult: NavigationStack { Consultation() }
            case .evening: NavigationStack { Consultation(evening:true) }
            case .today: NavigationStack { Consultation(todayOnly:true) }
            case .pulse: NavigationStack { IslandPulseView() }
            case .preferences: NavigationStack { GuideChoices() }
            case .event(let id,let source): NavigationStack { GuideDetail(id:id,source:source) }
            case .operations: NavigationStack { HubView().toolbar {
                ToolbarItem(placement:.cancellationAction) { GuideClose() }
            } }
            case .inbox: NavigationStack { RequestsTray() }
            case .shelf: NavigationStack { MagazineShelfView() }
            case .place(let pin):
                UnitDossier(pin:pin, onShowOnMap: { _ in
                    store.sheet = nil
                    store.tab = .map
                })
            }
        }
        .environment(store)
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
                do { try await Task.sleep(for:.seconds(241)) } catch { break }
            }
        }
    }
}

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
    var overPhoto = false
    var library = false
    var plans = false
    var narrow = false
    var body: some View {
        HStack {
            if plans {
                GlassButton("Requests",RequestStore.shared.requests.isEmpty ? "tray":"tray.full") {
                    store.sheet = .inbox
                }.accessibilityIdentifier("plans.requests")
            } else if library {
                GlassButton("All issues", "books.vertical") { store.sheet = .shelf }
            } else {
                GlassButton("Choose a date","calendar") { store.sheet = .calendar }
            }
            Spacer()
            VStack(spacing:3) {
                Image("LOfficielWordmark").renderingMode(.template).resizable().scaledToFit().frame(width:narrow ? 112:156)
                Text("ST BARTH").font(.system(size:9,weight:.semibold)).tracking(3.8).padding(.leading,4)
            }.foregroundStyle(overPhoto ? Color.white:Color.roomInk)
                .accessibilityElement(children:.ignore).accessibilityLabel("L’Officiel St Barth")
            Spacer()
            GlassButton("Search the island","magnifyingglass") { store.sheet = .search }
        }.padding(.horizontal,18)
    }
}

struct EditionPhoto: View {
    let url: URL?
    var contain = false
    var anchor: Alignment = .center

    // The magazine pages already in this edition can lead immediately,
    // even on the first offline launch. Other URLs keep the usual loader.
    private var local: UIImage? {
        let pages = "https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/public/magazines/lofficiel-stbarth-05/page-"
        switch url?.absoluteString {
        case pages + "81.jpg": return UIImage(named:"LindseyWixsonLeToiny81.jpg")
        case pages + "87.jpg": return UIImage(named:"LindseyWixsonLeToiny87.jpg")
        default: return nil
        }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors:[Color(red:0.11,green:0.25,blue:0.31), Color(red:0.06,green:0.11,blue:0.14)],
                               startPoint:.topLeading,endPoint:.bottomTrailing)
                if let local {
                    Image(uiImage:local).resizable().scaledToFill()
                        .frame(width:geo.size.width,height:geo.size.height,alignment:anchor)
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
    @State private var showEarlier = false
    @State private var coverStory: MagazineService.Issue?

    var body: some View {
        GeometryReader { geo in
            if geo.size.fitsGuideColumns {
                wideDay(geo.size)
            } else {
                singleDay(geo)
            }
        }.fullScreenCover(item:$coverStory) { issue in
            ReaderView(issue:issue,initialPage:store.hero == store.edition?.cover ? 81:87)
        }
    }

    private func wideDay(_ bounds:CGSize) -> some View {
        let photo = !store.compact && !size.isAccessibilitySize
        return HStack(spacing:0) {
            ScrollView {
                compact(top:6,sidebar:true,photo:photo)
                    .frame(minHeight:bounds.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .environment(\.colorScheme,photo ? .dark:scheme)
            .background {
                if photo {
                    coverImage
                        .overlay { LinearGradient(colors:[.clear,.black.opacity(0.52)],startPoint:.top,endPoint:.bottom) }
                        .ignoresSafeArea(edges:[.top,.leading,.bottom])
                }
            }
            .frame(width:max(294,bounds.width * 0.455))
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    programme(canShowCover:false,showFeature:false).id("top")
                }
                .refreshable { await store.refresh(force:true) }
                .onChange(of:store.day) { reader.scrollTo("top",anchor:.top) }
                .onChange(of:store.eveningOnly) { reader.scrollTo("top",anchor:.top) }
            }
        }.background(Color.roomBackground)
    }

    private func singleDay(_ geo:GeometryProxy) -> some View {
        let top = geo.safeAreaInsets.top
        let coverHeight = min(452, max(318,geo.size.width * 0.94))
        let canShowCover = geo.size.height >= 500 && !size.isAccessibilitySize
        return ScrollViewReader { reader in
            ScrollView {
                VStack(spacing:0) {
                    if store.compact || !canShowCover {
                        compact(top:top).id("top")
                    } else {
                        cover(top:top).frame(height:coverHeight).id("top")
                            .contentShape(Rectangle())
                            .simultaneousGesture(DragGesture(minimumDistance:32).onEnded { value in
                                let shift = value.translation
                                guard abs(shift.width) > max(54,geo.size.width / 6),
                                      abs(shift.width) > 2 * abs(shift.height) else { return }
                                moveDay(shift.width < 0 ? 1 : -1)
                            })
                            .accessibilityAction(named:"Previous day") { moveDay(-1) }
                            .accessibilityAction(named:"Next day") { moveDay(1) }
                    }
                    // The cover collapses at larger text sizes. Keep the
                    // editorial feature available in its accessible layout.
                    programme(canShowCover:canShowCover,showFeature:geo.size.height >= 500)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            .refreshable { await store.refresh(force:true) }
            .onScrollGeometryChange(for:Bool.self) { g in
                g.contentOffset.y > coverHeight - top - 40
            } action: { _, raised in offsetHigh = raised }
            .overlay(alignment:.top) {
                if offsetHigh && !size.isAccessibilitySize {
                    HStack(spacing:10) {
                        Button { store.sheet = .calendar } label: {
                            Label(IslandDay.label(store.day),systemImage:"calendar")
                                .font(.subheadline.weight(.semibold))
                        }.buttonStyle(.glass).controlSize(.large).tint(.primary)
                        GlassButton("Back to the cover","arrow.up") {
                            withAnimation(reduceMotion ? nil:.smooth) { reader.scrollTo("top",anchor:.top) }
                        }
                    }.padding(.top,top + 4)
                }
            }
            .onChange(of:store.day) { reader.scrollTo("top", anchor:.top) }
            .onChange(of:store.compact) { reader.scrollTo("top", anchor:.top) }
            .background(Color.roomBackground).ignoresSafeArea(edges:.top)
        }
    }

    private func moveDay(_ step: Int) {
        let next = IslandDay.shift(store.day,step)
        guard next != store.day else { return }
        store.select(next)
        Haptics.select()
    }

    private var coverImage: some View {
        ZStack {
            EditionPhoto(url:store.hero,anchor:.top)
            LinearGradient(stops:[.init(color:.black.opacity(0.52),location:0),
                .init(color:.black.opacity(0.08),location:0.29),.init(color:.clear,location:0.42),
                .init(color:.black.opacity(0.49),location:0.61),.init(color:.black.opacity(0.72),location:1)],
                           startPoint:.top,endPoint:.bottom)
        }
    }

    private var issue: MagazineService.Issue? {
        guard let issue = store.issues.first(where:{ $0.slug == "lofficiel-stbarth-05" }),
              let hero = store.hero, [81,87].contains(where:{ MagazineService.pageURL(slug:issue.slug,page:$0) == hero }) else { return nil }
        return issue
    }

    private var masthead: some View {
        HStack(spacing:8) {
            Button {
                if let issue { coverStory = issue } else { store.tab = .magazine }
            } label: {
                VStack(spacing:3) {
                    Image("LOfficielWordmark").renderingMode(.template).resizable().scaledToFit()
                        .frame(maxWidth:124)
                    Text("ST BARTH").font(.system(size:8,weight:.semibold)).tracking(3.2).padding(.leading,4)
                }.foregroundStyle(.white).shadow(color:.black.opacity(0.18),radius:3)
                    .frame(minHeight:46).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(issue == nil ? "Open the magazine":"Read the cover story")
                .accessibilityIdentifier("guide.masthead")
            Spacer(minLength:0)
            GlassButton("Search the island","magnifyingglass") { store.sheet = .search }
        }.padding(.horizontal,19)
    }

    private func cover(top:CGFloat) -> some View {
        ZStack {
            coverImage
            VStack(spacing:0) {
                masthead.padding(.top,top+6)
                Spacer(minLength:10)
                VStack(alignment:.leading,spacing:4) {
                    HStack(spacing:10) {
                        Button { store.sheet = .calendar } label: {
                            HStack(spacing:6) {
                                Image(systemName:"calendar").font(.subheadline)
                                Text(IslandDay.label(store.day,"EEE  d  MMM").uppercased())
                                    .font(.system(size:12,weight:.semibold)).tracking(1.15)
                                    .minimumScaleFactor(0.84).lineLimit(1)
                                Image(systemName:"chevron.down").font(.caption2.weight(.bold))
                            }.frame(minHeight:44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel("Choose a date")
                            .accessibilityValue(IslandDay.label(store.day,"EEEE d MMMM yyyy"))
                        Spacer(minLength:0)
                        EveningSwitch().environment(\.colorScheme,.dark)
                    }
                    Text(store.dayTitle).font(.didot(46)).tracking(-1.6)
                        .minimumScaleFactor(0.60).lineLimit(1)
                        .contentTransition(.opacity)
                    PulseControls(overPhoto:true).padding(.top,9)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,20)
                    .padding(.bottom,19).foregroundStyle(.white)
            }
        }
    }

    private func compact(top:CGFloat,sidebar:Bool = false,photo:Bool = false) -> some View {
        VStack(spacing:18) {
            HouseBar(overPhoto:photo,narrow:sidebar)
            if sidebar { Spacer(minLength:0) }
            HStack(alignment:.center) {
                VStack(alignment:.leading,spacing:5) {
                    Text(IslandDay.label(store.day,"EEE, d MMMM yyyy").uppercased())
                        .font(.caption2.weight(.semibold)).tracking(1)
                        .foregroundStyle(photo ? Color.white:Color.secondary)
                    Text(store.dayTitle).font(.didot(35)).tracking(-1.1)
                        .minimumScaleFactor(0.7).lineLimit(size.isAccessibilitySize ? nil:1)
                }
                Spacer(minLength:4)
                if !size.isAccessibilitySize && !sidebar { DayArrows() }
            }.padding(.horizontal,21)
            HStack {
                EveningSwitch()
                Spacer()
                if size.isAccessibilitySize || sidebar { DayArrows() }
            }.padding(.horizontal,21)
            PulseControls().padding(.horizontal,21)
        }.padding(.top,top+5).padding(.bottom,sidebar ? 14:5)
    }

    @ViewBuilder private func programmeTitle(canShowCover:Bool) -> some View {
        let label = Eyebrow(store.eveningOnly ? "Evening":"Programme")
        if canShowCover {
            Button {
                withAnimation(reduceMotion ? nil:.smooth) { store.compact.toggle() }
            } label: {
                HStack(spacing:5) {
                    label
                    Image(systemName:store.compact ? "chevron.down":"chevron.up").font(.caption2.weight(.semibold))
                }.fixedSize(horizontal:true,vertical:false).frame(minHeight:48)
            }.accessibilityLabel(store.compact ? "Show the cover":"Compact programme")
        } else {
            label.accessibilityAddTraits(.isHeader)
        }
    }

    private var matchButton: some View {
        Button { store.sheet = store.consultation } label: {
            Text("Match me").font(.footnote.weight(.semibold))
        }.accessibilityIdentifier("guide.consult").buttonStyle(.glass).tint(.primary)
    }

    @ViewBuilder private var featuredArtist: some View {
        if store.area.isEmpty, !store.compact,
           let event = store.events.first(where: { $0.hasBarryPortrait }),
           (store.day == store.today && !store.eveningOnly || store.day == event.day),
           !event.finished(store.now), let image = event.portrait {
            Button { store.sheet = .event(event.id,.feature) } label: {
                let arrangement = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:10)) : AnyLayout(HStackLayout(spacing:16))
                arrangement {
                    BarryPortrait(image:image)
                        .frame(width:size.isAccessibilitySize ? 129:103)
                        .clipShape(.rect(cornerRadius:7))
                    VStack(alignment:.leading,spacing:6) {
                        Eyebrow("DJ set · " + IslandDay.label(event.day,"EEE d MMM"))
                        Text(event.title).font(.didot(32,relativeTo:.title)).tracking(-0.65)
                        Text(event.place.name + " · " + event.place.area + " ↗").font(.footnote.weight(.medium))
                        Text(BarryPortrait.credit).font(.caption2).foregroundStyle(.secondary)
                    }.fixedSize(horizontal:false,vertical:true)
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).multilineTextAlignment(.leading)
                .accessibilityLabel("Guy Gerber at Barry Club, 26 December. " + BarryPortrait.credit)
                .accessibilityIdentifier("guide.artist").padding(.vertical,16)
                .guideExposure(event,surface:.feature,enabled:store.activity.sharing)
            Divider()
        }
    }

    @ViewBuilder private func programme(canShowCover:Bool,showFeature:Bool) -> some View {
        let events = store.dayEvents
        let board = store.timeline
        VStack(alignment:.leading,spacing:0) {
            let onIsland = store.view == .here && store.day == store.today && !board.sections.isEmpty
            if showFeature && !onIsland { featuredArtist }
            ViewThatFits(in:.horizontal) {
                HStack(spacing:9) {
                    programmeTitle(canShowCover:canShowCover)
                    Spacer(minLength:0)
                    AreaPicker()
                    matchButton
                }
                VStack(alignment:.leading,spacing:4) {
                    programmeTitle(canShowCover:canShowCover)
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:12) { AreaPicker(); Spacer(minLength:0); matchButton }
                        VStack(alignment:.leading,spacing:8) { AreaPicker(); matchButton }
                    }
                }
            }.padding(.vertical,4)
            if store.eveningOnly && !events.isEmpty {
                Text("Evening programme · Island time").font(.footnote).foregroundStyle(.secondary).padding(.bottom,10)
            }
            let pick = store.suggestedEvent
            ForEach(board.sections) { section in
                if !section.title.isEmpty {
                    Eyebrow(section.title,color:section.title.hasPrefix("Now") ? .roomRed:.secondary).padding(.vertical,13)
                }
                GuideList(events:section.events,pick:pick)
                if showFeature && onIsland && section.id == board.sections.first?.id { featuredArtist }
            }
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
                if !store.compact, let story = issue {
                    Button { coverStory = story } label: {
                        VStack(alignment:.leading,spacing:4) {
                            Text("Lindsey Wixson at Le Toiny · Issue 10 ↗").font(.footnote.weight(.medium))
                            Text("Photography by Skylar Williams").font(.caption).foregroundStyle(.secondary)
                        }.frame(minHeight:44)
                    }.buttonStyle(.plain).accessibilityIdentifier("guide.coverStory")
                }
            }
            Button { store.sheet = .consult } label: {
                HStack {
                    VStack(alignment:.leading,spacing:6) {
                        Text("What suits us?").font(.didot(28))
                        Text(store.currentStay?.caption ?? "Compare plans for your stay").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName:"arrow.up.right").font(.title3)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.vertical,24).accessibilityIdentifier("guide.stay")
        }.padding(.horizontal,21).padding(.bottom,24)
    }
}

struct EveningSwitch: View {
    @Environment(GuideStore.self) private var store
    var body: some View {
        let title = store.day == store.today ? "Tonight" : "Evening"
        Button { store.changePeriod() } label: {
            HStack(spacing:7) {
                Image(systemName:store.eveningOnly ? "moon.fill":"moon")
                Text(title)
                if store.eveningOnly { Image(systemName:"xmark").font(.caption2.weight(.bold)) }
            }.font(.footnote.weight(.semibold)).frame(minHeight:28).padding(.horizontal,2)
                .contentShape(Capsule())
        }.buttonStyle(.glass).tint(.primary)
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
            GuideRow(event:event,scope:scope,reason:reason,source:source) { store.sheet = .event(event.id,source) }
                .guideExposure(event,surface:source,enabled:source != .pulse && store.activity.sharing)
            Divider()
        }
    }
}

struct GuideRow: View {
    let event: GuideEvent
    var scope = "guide.row."
    var dated = false
    var reason: String?
    var source: GuideSurface = .guide
    var open: () -> Void
    @Environment(GuideStore.self) private var store
    @Environment(\.dynamicTypeSize) private var size

    @ViewBuilder private var copy: some View {
        let p = event.programme
        #if DEBUG
        if GuideStore.testing && ProcessInfo.processInfo.environment["LOFFICIEL_COPY_STYLE"] == "pick" && p.id == "festive-lunch" {
            Eyebrow("L’Officiel pick")
        }
        #endif
        Text(event.title).font(.didot(22,relativeTo:.title3)).tracking(-0.4)
        if let take = p.take, !dated {
            let terms = [event.cost,p.basis == "reported" ? "Reported":nil,
                         event.isParty ? "Event start · Set time unconfirmed":nil].compactMap { $0 }
            Text(event.place.name + " · " + take)
                .font(.footnote).foregroundStyle(Color.primary.opacity(0.78)).fixedSize(horizontal:false,vertical:true)
            if !terms.isEmpty { Text(terms.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary) }
        } else {
            Text(event.subtitle).font(.footnote).foregroundStyle(.secondary)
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
                    }.frame(minWidth:dated ? 62:53,alignment:.leading)
                    VStack(alignment:.leading,spacing:4) {
                        if let reason {
                            Eyebrow("For you · "+reason).accessibilityLabel(Text("For you. "+reason))
                        }
                        copy
                    }
                    Spacer(minLength:0)
                }.contentShape(Rectangle()).padding(.vertical,13)
            }.buttonStyle(.plain).accessibilityIdentifier(reason == nil ? scope + event.id : "guide.suggestion")
            Spacer(minLength:0)
            SaveAction(event:event,surface:source).padding(.trailing,-9)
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
