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
            case .event(let id): NavigationStack { GuideDetail(id:id) }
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
        .task(id:phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                store.updateClock(.now)
                await store.refresh()
                do { try await Task.sleep(for:.seconds(45)) } catch { break }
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
    var narrow = false
    var body: some View {
        HStack {
            if library {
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
    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors:[Color(red:0.11,green:0.25,blue:0.31), Color(red:0.06,green:0.11,blue:0.14)],
                               startPoint:.topLeading,endPoint:.bottomTrailing)
                CachedAsyncImage(url:url) { image in
                    if contain {
                        image.resizable().scaledToFill()
                            .frame(width:geo.size.width,height:geo.size.height)
                            .clipped().blur(radius:22,opaque:true)
                            .overlay { image.resizable().scaledToFit() }
                    } else {
                        image.resizable().scaledToFill()
                            .frame(width:geo.size.width,height:geo.size.height)
                    }
                } placeholder: { Color.clear }.id(url)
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

    var body: some View {
        GeometryReader { geo in
            if geo.size.fitsGuideColumns {
                wideDay(geo.size)
            } else {
                singleDay(geo)
            }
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
                    programme(canShowCover:false).id("top")
                }
                .refreshable { await store.refresh(force:true) }
                .onChange(of:store.day) { reader.scrollTo("top",anchor:.top) }
                .onChange(of:store.eveningOnly) { reader.scrollTo("top",anchor:.top) }
            }
        }.background(Color.roomBackground)
    }

    private func singleDay(_ geo:GeometryProxy) -> some View {
        let top = geo.safeAreaInsets.top
        let coverHeight = min(475, max(325,geo.size.width * 1.04))
        let canShowCover = geo.size.height >= 500 && !size.isAccessibilitySize
        return ScrollViewReader { reader in
            ScrollView {
                VStack(spacing:0) {
                    if store.compact || !canShowCover {
                        compact(top:top).id("top")
                    } else {
                        cover(top:top).frame(height:coverHeight).id("top")
                    }
                    programme(canShowCover:canShowCover)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            .refreshable { await store.refresh(force:true) }
            .onScrollGeometryChange(for:Bool.self) { g in
                g.contentOffset.y > coverHeight - top - 40
            } action: { _, raised in offsetHigh = raised }
            .overlay(alignment:.top) {
                if offsetHigh {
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

    private var coverImage: some View {
        ZStack {
            EditionPhoto(url:store.hero)
            LinearGradient(stops:[.init(color:.black.opacity(0.39),location:0),
                .init(color:.black.opacity(0.16),location:0.29),.init(color:.clear,location:0.49),
                .init(color:.black.opacity(0.59),location:1)],startPoint:.top,endPoint:.bottom)
        }
    }

    private func cover(top:CGFloat) -> some View {
        ZStack {
            coverImage
            VStack(spacing:0) {
                HouseBar(overPhoto:true).padding(.top,top+5)
                Spacer()
                VStack(alignment:.leading,spacing:4) {
                    HStack(spacing:6) {
                        Button { store.sheet = .calendar } label: {
                            HStack(spacing:5) {
                                Text(IslandDay.label(store.day,"EEEE  d  MMMM  yyyy").uppercased())
                                    .font(.system(size:11,weight:.semibold)).tracking(1.25)
                                    .minimumScaleFactor(0.82)
                                Image(systemName:"chevron.down").font(.caption2.weight(.bold))
                            }.frame(minHeight:44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Spacer(minLength:0)
                        EveningSwitch().environment(\.colorScheme,.dark)
                    }
                    Text(store.dayTitle).font(.didot(46)).tracking(-1.6)
                        .minimumScaleFactor(0.61).lineLimit(1)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,21)
                    .padding(.bottom,19).foregroundStyle(.white)
            }
        }
    }

    private func compact(top:CGFloat,sidebar:Bool = false,photo:Bool = false) -> some View {
        VStack(spacing:18) {
            HouseBar(overPhoto:photo,narrow:sidebar)
            if sidebar { Spacer(minLength:0) }
            HStack(alignment:.center) {
                Button { store.sheet = .calendar } label: {
                    VStack(alignment:.leading,spacing:5) {
                        Text(IslandDay.label(store.day,"EEEE, d MMMM yyyy").uppercased())
                            .font(.caption2.weight(.semibold)).tracking(1)
                            .foregroundStyle(photo ? Color.white:Color.secondary)
                        Text(store.dayTitle).font(.didot(35)).tracking(-1.1)
                            .minimumScaleFactor(0.7).lineLimit(size.isAccessibilitySize ? nil:1)
                    }
                }.buttonStyle(.plain)
                Spacer(minLength:4)
                if !size.isAccessibilitySize && !sidebar { DayArrows() }
            }.padding(.horizontal,21)
            HStack {
                EveningSwitch()
                Spacer()
                if size.isAccessibilitySize || sidebar { DayArrows() }
            }.padding(.horizontal,21)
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

    @ViewBuilder private func programme(canShowCover:Bool) -> some View {
        let events = store.dayEvents
        let announced = events.filter { $0.programme.basis == nil }
        let timed = announced.filter { $0.programme.start != nil }
        let other = announced.filter { $0.programme.start == nil }
        let reported = events.filter { $0.programme.basis == "reported" }
        let regular = events.filter { $0.programme.basis == "hours" }
        VStack(alignment:.leading,spacing:0) {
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
                Text("Evening starts · Island time").font(.footnote).foregroundStyle(.secondary).padding(.bottom,12)
            }
            if !timed.isEmpty { GuideList(events:timed) }
            if !other.isEmpty {
                Eyebrow("Time unconfirmed",color:.secondary).padding(.vertical,17)
                GuideList(events:other)
            }
            if !reported.isEmpty {
                Eyebrow("Reported · Check with the host",color:.secondary).padding(.vertical,17)
                GuideList(events:reported)
            }
            if !regular.isEmpty {
                Eyebrow("Regular hours & weekly programmes",color:.secondary).padding(.vertical,17)
                GuideList(events:regular)
            }
            if events.isEmpty {
                VStack(alignment:.leading,spacing:14) {
                    Text(store.eveningOnly ? "No evening starts listed." : "No listings checked for this date.").font(.didot(24))
                    if store.eveningOnly {
                        Button("Show the full day") { store.changePeriod() }.buttonStyle(.glass)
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
                if !store.compact {
                    Link(destination:store.hero == edition.cover ? URL(string:"https://letoiny.com/")! : URL(string:"https://nikkibeach.com/saint-barth/")!) {
                        Text(store.hero == edition.cover ? "Cover · Le Toiny ↗":"Cover · Saint-Jean by Nikki Beach ↗").font(.caption)
                    }.tint(.secondary)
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
        Button { store.changePeriod() } label: {
            Label(store.eveningOnly ? "All day" : store.day == store.today ? "Tonight" : "Evening",
                  systemImage:store.eveningOnly ? "sun.max" : "moon")
                .font(.footnote.weight(.semibold))
        }.buttonStyle(.glass).tint(.primary).accessibilityIdentifier("guide.evening")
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

struct AreaPicker: View {
    @Environment(GuideStore.self) private var store
    var body: some View {
        @Bindable var guide = store
        Menu {
            Picker("Area", selection:$guide.area) {
                Text("All areas").tag("")
                ForEach(store.areas,id:\.self) { Text($0).tag($0) }
            }
        } label: {
            HStack(spacing:5) {
                Text(store.area.isEmpty ? "All areas":store.area).font(.footnote.weight(.medium)).lineLimit(1)
                Image(systemName:"chevron.down").font(.caption2)
            }.frame(minHeight:44)
        }.tint(.primary)
    }
}

struct GuideList: View {
    let events: [GuideEvent]
    @Environment(GuideStore.self) private var store
    var body: some View {
        Divider()
        ForEach(events) { event in
            GuideRow(event:event) { store.sheet = .event(event.id) }
            Divider()
        }
    }
}

struct GuideRow: View {
    let event: GuideEvent
    var dated = false
    var open: () -> Void
    @Environment(GuideStore.self) private var store
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing:0) {
            Button(action:open) {
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:6)) : AnyLayout(HStackLayout(alignment:.top,spacing:11))
                layout {
                    VStack(alignment:.leading,spacing:4) {
                        if dated { Text(IslandDay.label(event.day,"d MMM")).font(.caption.weight(.medium)) }
                        Text(event.hour).font(.subheadline.weight(.medium)).monospacedDigit()
                        if event.programme.start == nil && event.hour != "TBC" {
                            Text("Time TBC").font(.caption2).foregroundStyle(.secondary)
                        }
                    }.frame(minWidth:dated ? 62:53,alignment:.leading)
                    VStack(alignment:.leading,spacing:4) {
                        Text(event.title).font(.didot(22,relativeTo:.title3)).tracking(-0.4)
                        Text(event.subtitle).font(.footnote).foregroundStyle(.secondary)
                        if event.finished(store.now) { Text("Past").font(.caption) }
                    }
                    Spacer(minLength:0)
                }.contentShape(Rectangle()).padding(.vertical,13)
            }.buttonStyle(.plain).accessibilityIdentifier("guide.row." + event.id)
            Spacer(minLength:0)
            SaveAction(event:event).padding(.trailing,-9)
        }
    }
}

struct SaveAction: View {
    let event: GuideEvent
    @Environment(GuideStore.self) private var store
    var body: some View {
        let saved = store.hasSaved(event.id)
        Button { store.toggle(event) } label: {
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
