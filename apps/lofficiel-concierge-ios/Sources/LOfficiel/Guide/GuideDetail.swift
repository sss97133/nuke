import SwiftUI
import MapKit
import SafariServices

struct GuideDetail: View {
    let id: String
    var brief: GuideBrief?
    var source: GuideSurface = .related
    var centreOnMap:(() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var opened: String?
    @Environment(GuideStore.self) private var store
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var actionGlass
    @Namespace private var mapZoom
    @State private var mapOrigin = "location"
    @State private var partySize:Int?
    @State private var showSource = false
    @State private var showLocation = false
    @State private var showConsult = false
    @State private var requests = RequestStore.shared

    var body: some View {
        Group {
            if let event = store.event(id) {
                page(event)
                    .onAppear {
                        if opened != id { opened = id; store.observe(.open,event,at:source) }
                    }
                    .environment(\.openURL,guideLinks(event))
            }
            else {
                ContentUnavailableView("Listing changed",systemImage:"calendar.badge.exclamationmark",
                                       description:Text("This date is no longer in the current selection. Check with the desk."))
            }
        }.background(Color.roomBackground).navigationBarTitleDisplayMode(.inline)
            .navigationTitle(store.event(id).map { IslandDay.label($0.day,"EEE, d MMM") } ?? "Programme")
            .toolbarVisibility(.visible,for:.navigationBar)
            .toolbar {
                if let item = store.event(id) {
                    ToolbarItem(placement:.topBarTrailing) {
                        ShareLink(item:shareURL(item),subject:Text(item.title),
                                  message:Text("L’Officiel St Barth · \(item.title) · \(item.place.name) · \(IslandDay.label(item.day))")) {
                            Label("Share event",systemImage:"square.and.arrow.up")
                        }
                    }
                }
            }
            .navigationDestination(isPresented:$showLocation) {
                if let event = store.event(id) {
                    let chart = GuideMap(origin:event)
                    if reduceMotion { chart }
                    else { chart.navigationTransition(.zoom(sourceID:mapOrigin,in:mapZoom)) }
                }
            }
            .sheet(isPresented:$showSource) {
                if let event = store.event(id) { EvidenceView(event:event).environment(\.openURL,guideLinks(event)) }
            }.sheet(isPresented:$showConsult) {
                NavigationStack { Consultation(startingWith:store.event(id)) }
            }
    }

    private func guideLinks(_ event:GuideEvent) -> OpenURLAction {
        OpenURLAction { url in
            if let action = event.linkAction(url) { store.observe(action,event) }
            return .overTheApp(url)
        }
    }

    /// Share a dated house link only after this edition was read from the web.
    /// While travelling offline, the original announcement remains shareable.
    private func shareURL(_ event: GuideEvent) -> URL {
        guard store.checkedOnline, var link = URLComponents(string:MagazineService.webBase + "/island/guide") else {
            return event.programme.source
        }
        link.queryItems = [URLQueryItem(name:"event",value:event.id)]
        return link.url ?? event.programme.source
    }

    // The address and the title remain part of the article. Only a supplied
    // image earns a separate print area. Rotation keeps a single reading column.
    private func page(_ event: GuideEvent) -> some View {
        GeometryReader { geo in
            let wide = geo.size.fitsGuideColumns
            let hasArt = event.portrait != nil || event.image != nil
            let inline = size.isAccessibilitySize || (wide && size >= .xxxLarge)
            HStack(spacing:0) {
                if wide {
                    Group {
                        if hasArt { artwork(event,height:geo.size.height) }
                        else {
                            ScrollView {
                                headline(event)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                                    .padding(.horizontal,Edition.margin)
                            }.scrollBounceBehavior(.basedOnSize)
                        }
                    }.frame(width:geo.size.width * 0.43)
                    Divider()
                }
                VStack(spacing:0) {
                    ScrollView {
                        VStack(alignment:.leading,spacing:0) {
                            if !wide && hasArt {
                                artwork(event,height:min(536,max(202,geo.size.height - 265)))
                            }
                            article(event,showHeadline:!wide || hasArt)
                            if inline { actions(event) }
                        }
                        .frame(maxWidth:Edition.column,alignment:.leading)
                        .frame(maxWidth:.infinity)
                        .padding(.bottom,16)
                    }
                    .accessibilityIdentifier("event.article")
                    if !inline { actions(event) }
                }
            }
        }
    }

    @ViewBuilder private func artwork(_ event:GuideEvent,height:CGFloat) -> some View {
        if let image = event.portrait {
            VStack(spacing:6) {
                BarryPortrait(image:image)
                    .frame(maxWidth:.infinity,maxHeight:max(158,height - 28))
                    .accessibilityIdentifier("event.artist")
                if let original = event.programme.artwork {
                    Link(BarryPortrait.credit,destination:original)
                        .font(.caption).foregroundStyle(Color.roomInkSoft)
                        .accessibilityIdentifier("event.artist.credit")
                }
            }
        } else if let url = event.image {
            CachedAsyncImage(url:url) { image in
                image.resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:height)
            } placeholder: { EmptyView() }
        }
    }

    private func openMap(_ event:GuideEvent,from origin:String) {
        mapOrigin = origin
        store.observe(.map,event)
        if source == .map {
            // The map that opened this page is still underneath it.
            if let centreOnMap { centreOnMap() }
            else { store.mapFocus = event.id }
            dismiss()
        } else { showLocation = true }
    }

    private func headline(_ event: GuideEvent) -> some View {
        VStack(alignment:.leading,spacing:9) {
            if let series = event.festival ? "Festive Week" : event.programme.series,
               series != event.title, series != event.place.name {
                Eyebrow(series)
            }
            Text(event.title)
                .font(.didot(event.title.count < 17 ? 49:40,relativeTo:.largeTitle))
                .tracking(-1.05).fixedSize(horizontal:false,vertical:true)
                .accessibilityAddTraits(.isHeader)
            if event.festival { Text("Hosted by Cathy Guetta").font(.subheadline.weight(.medium)) }
            if event.hasBarryPortrait {
                Text("DJ set · Doors from midnight").font(.headline.weight(.medium))
                    .fixedSize(horizontal:false,vertical:true)
            }
            Countdown(event:event)
        }
        .padding(.top,event.hasBarryPortrait ? 12:20)
        .padding(.bottom,17)
    }

    private func recording(_ track:URL) -> some View {
        Link(destination:track) {
            HStack(spacing:12) {
                Image(systemName:"waveform").foregroundStyle(Color.roomRed).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:4) {
                    Text("No Distance").font(.body.weight(.medium))
                    Text("Guy Gerber & Dixon · Bandcamp")
                        .font(.footnote).foregroundStyle(Color.roomInkSoft)
                        .fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.right").font(.footnote.weight(.medium)).accessibilityHidden(true)
            }.frame(maxWidth:.infinity,minHeight:52,alignment:.leading).padding(.vertical,4)
        }.buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius:24))
            .tint(Color.roomInk).accessibilityIdentifier("event.musicLink")
    }

    @ViewBuilder private func location(_ event:GuideEvent) -> some View {
        let place = event.place
        let mapped = place.latitude != nil && place.longitude != nil
        HStack(spacing:12) {
            if mapped {
                Button { openMap(event,from:"location") } label: {
                    VStack(alignment:.leading,spacing:3) {
                        HStack(alignment:.firstTextBaseline,spacing:8) {
                            Text(place.name).font(.body.weight(.semibold))
                            Image(systemName:"chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.roomRed).accessibilityHidden(true)
                        }
                        Text(place.address ?? place.area).font(.subheadline).foregroundStyle(Color.roomInkSoft)
                    }.frame(maxWidth:.infinity,minHeight:50,alignment:.leading)
                        .fixedSize(horizontal:false,vertical:true).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("event.map")
                    .accessibilityHint("Show on the map")
                    .matchedTransitionSource(id:"location",in:mapZoom)
            } else {
                VStack(alignment:.leading,spacing:4) {
                    Text(place.name).font(.body.weight(.semibold))
                    if let address = place.address, let link = Self.addressLink(address) {
                        Link(address,destination:link).font(.subheadline)
                    } else { Text(place.area).font(.subheadline).foregroundStyle(.secondary) }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            if VenueMark.hasArtwork(place) && !size.isAccessibilitySize {
                if mapped {
                    Button { openMap(event,from:"mark") } label: {
                        PosterMark(place:place)
                    }.buttonStyle(.plain)
                        .accessibilityLabel("Show " + place.name + " on the map")
                        .accessibilityIdentifier("event.mark")
                        .matchedTransitionSource(id:"mark",in:mapZoom)
                } else { PosterMark(place:place) }
            }
        }.padding(.vertical,12)
        NavigationLink { PlacePage(place:store.place(for:place)) } label: {
            HStack {
                Text("Everything at " + place.name).font(.subheadline.weight(.medium))
                Spacer()
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            }.frame(minHeight:46).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("event.place")
    }

    private func article(_ event:GuideEvent,showHeadline:Bool) -> some View {
        let p = event.programme
        let upcoming = !event.finished(store.now)
        return VStack(alignment:.leading,spacing:0) {
            let scheduleHeader = size >= .xxxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) : AnyLayout(HStackLayout())
            if showHeadline { headline(event) }
            if let booking = EventClock.booking(event,requests.requests) {
                Label(booking.0,systemImage:booking.1 ? "checkmark.circle.fill":"clock")
                    .font(.footnote.weight(.semibold)).foregroundStyle(booking.1 ? Color.green:.primary)
                    .padding(.bottom,9)
            }
            if let steps = p.steps {
                ForEach(steps.indices,id:\.self) { i in
                    let layout = size >= .xxxLarge
                        ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                        : AnyLayout(HStackLayout(alignment:.firstTextBaseline,spacing:10))
                    layout {
                        Text(steps[i][0]).font(.subheadline.weight(.medium)).monospacedDigit()
                            .fixedSize(horizontal:false,vertical:true).layoutPriority(1)
                            .frame(minWidth:68,alignment:.leading)
                        Text(steps[i][1]).font(.didot(22,relativeTo:.title3))
                            .fixedSize(horizontal:false,vertical:true)
                    }.frame(minHeight:41).padding(.bottom,size >= .xxxLarge ? 13:0)
                }
            } else if !event.hasBarryPortrait && event.phase(store.now) != .unconfirmed {
                let time = Text(event.place.id == "petite" ? "Party " + event.when.lowercased() : event.when)
                    .font(.title2.weight(.medium)).monospacedDigit()
                if let price = event.priceLine {
                    let rate = Text(price).font(.subheadline.weight(.semibold))
                    ViewThatFits(in:.horizontal) {
                        HStack(alignment:.firstTextBaseline,spacing:12) {
                            time.fixedSize()
                            Spacer(minLength:0)
                            rate.fixedSize()
                        }
                        VStack(alignment:.leading,spacing:9) { time; rate }
                    }
                } else { time }
                if event.isParty {
                    Text("Artist set time unconfirmed.").font(.footnote).foregroundStyle(.secondary).padding(.top,6)
                }
            }
            if p.steps != nil || event.hasBarryPortrait || event.phase(store.now) == .unconfirmed,
               let price = event.priceLine { Text(price).font(.headline).padding(.top,12) }
            if let check = p.check { Text(check).font(.subheadline.weight(.medium)).padding(.top,12) }
            if p.basis != nil && event.flyer == nil {
                Text(p.label).font(.subheadline.weight(.medium)).padding(.top,12)
            }
            if let minimum = p.minTable {
                Text("Table requests for \(minimum) or more. Check other entry with the host.")
                    .font(.subheadline).padding(.top,12)
            }
            Text(event.isParty ? "Festival · Island time":"Island time")
                .font(.caption).foregroundStyle(.secondary).padding(.top,4)
            Divider().padding(.top,16)
            location(event)
            Divider()
            if let track = event.musicLink { recording(track) }
            if let take = p.take {
                Text(take).font(.didot(23,relativeTo:.title3)).fixedSize(horizontal:false,vertical:true)
                    .padding(.top,18).accessibilityIdentifier("event.take")
            }
            Text(p.description).font(.body).lineSpacing(3).padding(.top,10)
            // Keep the response beside the reason for the suggestion. A
            // custom match has a more specific explanation further down.
            if store.activity.learning && upcoming && brief == nil { feedback(event) }
            VenueSources(event:event)
            if let host = p.host, host.name != event.place.name {
                publicHost(host,reported:p.basis == "reported")
            }
            profiles(event)
            Divider().padding(.top,18)
            Button { showSource = true } label: {
                scheduleHeader {
                    Text(p.basis == "hours" ? "See published hours" : p.tickets == true ? "See ticket details" : "See the programme")
                        .font(.subheadline.weight(.medium)).fixedSize(horizontal:false,vertical:true)
                    if size < .xxxLarge { Spacer() }
                    if let checked = p.checked ?? store.edition?.checked {
                        Text("Checked " + IslandDay.label(checked,"d MMM")).font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).frame(minHeight:52)
                    .padding(.vertical,size >= .xxxLarge ? 10:0).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("event.evidence")
            if let menu = p.menu {
                restaurantMenu(menu,place:event.place.id)
            }
            PriceForParty(event:event,count:Binding(get:{ enquiryBrief(event).people },set:{ count in
                partySize = count
                store.adjustGuests(count,for:event)
            })).id(event.id)
            BeforeDinner(event:event)
            if let host = p.host, host.name == event.place.name && event.flyer == nil {
                publicHost(host,reported:p.basis == "reported")
            }
            if let article = p.article, let title = p.articleTitle {
                Link(destination:article) {
                    VStack(alignment:.leading,spacing:7) {
                        Eyebrow("From L’Officiel")
                        Text(title).font(.didot(22,relativeTo:.title3)).foregroundStyle(Color.roomInk)
                    }.padding(.vertical,17)
                }
            }
            if let myBrief = brief {
                let match = GuideMatch.evaluate(event,myBrief,now:store.now)
                Eyebrow(match.verdict).padding(.top,24)
                Text(match.explanation).font(.subheadline).padding(.top,6)
                if store.activity.learning && upcoming { feedback(event) }
            }
            if !upcoming {
                if let next = store.events.first(where:{ ($0.programme.occurrenceKey ?? $0.programme.id) == (p.occurrenceKey ?? p.id) && $0.day > event.day && !$0.finished(store.now) }) {
                    NavigationLink {
                        GuideDetail(id:next.id)
                    } label: {
                        HStack(spacing:6) {
                            Text("On again " + IslandDay.label(next.day,"EEE d MMM"))
                            Image(systemName:"chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                        }
                    }.buttonStyle(.glass).padding(.vertical,14)
                } else {
                    Button("See today’s programme") {
                        store.select(store.today); store.returnTo(.guide)
                    }.buttonStyle(.glass).padding(.vertical,14)
                }
            } else if let destination = Self.organizerLink(event.id) {
                Link("For organizers and photographers",destination:destination)
                    .font(.footnote.weight(.medium)).frame(minHeight:44)
                    .foregroundStyle(.secondary).padding(.top,14)
            }
        }.padding(.horizontal,Edition.margin)
            .padding(.top,showHeadline ? 0:20)
    }

    private func feedback(_ event:GuideEvent) -> some View {
        let choice = store.activity.taste.choice(for:event)
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:9)) : AnyLayout(HStackLayout(spacing:10))
        return VStack(alignment:.leading,spacing:10) {
            GlassEffectContainer(spacing:8) {
                layout {
                    tasteButton(event,action:.more,selected:choice == .more)
                    tasteButton(event,action:.less,selected:choice == .less)
                }
            }.sensoryFeedback(.selection,trigger:choice)
            if let choice {
                Text(choice == .less ? "Left out of your picks. Tap again to undo." : "Use this for your picks. Tap again to undo.")
                    .font(.footnote).foregroundStyle(Color.roomInkSoft)
            }
        }.padding(.top,14)
            .animation(reduceMotion ? nil:.smooth(duration:0.25),value:choice)
    }

    private func tasteButton(_ event:GuideEvent, action:GuideAction, selected:Bool) -> some View {
        let more = action == .more
        let symbol = more ? "hand.thumbsup" : "minus.circle"
        let title = more ? "More like this" : "Suggest less"
        return Button { store.observe(selected ? .undo:action,event) } label: {
            Label(title,systemImage:selected ? "checkmark":symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(selected ? Color.roomBackground : Color.roomInk)
                .padding(.horizontal,9)
                .frame(maxWidth:.infinity,minHeight:46)
                .background { if selected { Capsule().fill(Color.roomInk) } }
                .contentShape(Capsule())
                .glassEffect(.regular.interactive(),in:Capsule())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected:[])
            .accessibilityIdentifier(more ? "event.more":"event.less")
    }

    private static func organizerLink(_ id: String) -> URL? {
        guard var link = URLComponents(string:MagazineService.webBase + "/island/guide/host") else { return nil }
        link.queryItems = [URLQueryItem(name:"event",value:id)]
        return link.url
    }

    @ViewBuilder private func profiles(_ event: GuideEvent) -> some View {
        if !event.profiles.isEmpty {
            VStack(alignment:.leading,spacing:0) {
                Eyebrow("On Instagram").padding(.bottom,4)
                ForEach(event.profiles) { person in
                    Link(destination:person.url) {
                        ViewThatFits(in:.horizontal) {
                            HStack { Text(person.name); Spacer(minLength:12); handle(person) }
                            VStack(alignment:.leading,spacing:2) { Text(person.name); handle(person) }
                        }.font(.subheadline.weight(.medium)).frame(minHeight:44).contentShape(Rectangle())
                    }.tint(.primary).accessibilityIdentifier("event.profile." + person.id)
                }
            }.padding(.top,16)
        }
    }
    private func handle(_ person: GuideProfile) -> some View {
        Text("@" + person.handle).foregroundStyle(.secondary)
    }

    private func publicHost(_ host: IslandEdition.PublicHost, reported: Bool) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Eyebrow(reported ? "Listed host" : "Host")
            Text(host.name).font(.headline)
            if let detail = host.detail { Text(detail).font(.subheadline).lineSpacing(2) }
            if let url = host.profile, let username = host.instagram {
                Link("Instagram · @" + username,destination:url)
                    .font(.subheadline.weight(.medium)).frame(minHeight:44)
                    .accessibilityIdentifier("event.instagram")
            }
            if let url = host.source {
                Link("Source for this date",destination:url).font(.footnote.weight(.semibold)).frame(minHeight:44)
            }
        }.padding(.top,16)
    }

    private func restaurantMenu(_ menu: IslandEdition.RestaurantMenu,place:String) -> some View {
        VStack(alignment:.leading,spacing:9) {
            Divider().padding(.bottom,6)
            Link(destination:menu.url) {
                HStack {
                    Text(menu.label).font(.didot(25,relativeTo:.title2))
                    Spacer()
                    Image(systemName:"chevron.right").font(.subheadline).accessibilityHidden(true)
                }.frame(minHeight:44).contentShape(Rectangle())
            }.tint(.primary).accessibilityIdentifier("event.menu")
            if place == "barry-roof" {
                Text("Barry’s linked menu is dated November 2027. Confirm current prices before ordering.")
                    .font(.footnote.weight(.medium))
            } else if place == "petite" {
                Text("Regular menu. Ask the venue about Festive Week pricing.").font(.footnote.weight(.medium))
            }
            if let dishes = menu.dishes {
                ForEach(dishes,id:\.self) { dish in
                    HStack(alignment:.firstTextBaseline,spacing:12) {
                        Text(dish.name)
                        Spacer()
                        Text("€" + String(dish.euros)).monospacedDigit().fixedSize()
                    }.font(.subheadline)
                }
                Text("Prices per dish. Check the current menu for changes.").font(.footnote).foregroundStyle(.secondary)
            }
            Text("Menu checked " + IslandDay.label(menu.checked,"d MMM yyyy"))
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.top,17)
    }

    private func enquiryBrief(_ event:GuideEvent) -> GuideBrief {
        var result = brief ?? store.briefForEvent(event)
        if let count = partySize ?? store.estimate(for:event)?.people { result.people = count }
        return result
    }

    private func actions(_ event: GuideEvent) -> some View {
        let saved = store.hasSaved(event.id)
        let upcoming = !event.finished(store.now)
        let request = requests.request(for:event.key)
        let buttons = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:10)) : AnyLayout(HStackLayout(spacing:0))
        return GlassEffectContainer(spacing:8) {
            buttons {
                Button {
                    if saved { partySize = enquiryBrief(event).people }
                    store.toggle(event,people:enquiryBrief(event).people)
                } label: {
                    actionTitle(saved ? "Saved":"Save", saved ? "bookmark.fill":"bookmark")
                        .foregroundStyle(saved ? Color.roomRed : Color.roomInk)
                }.accessibilityLabel((saved ? "Remove from plans, ":"Save to plans, ") + event.title)
                    .accessibilityIdentifier("guide.save."+event.id)
                if upcoming && brief == nil {
                    Button { store.observe(.compare,event); showConsult = true } label: {
                        actionTitle("Compare","arrow.left.arrow.right")
                    }.accessibilityLabel("Compare other dates").accessibilityIdentifier("event.compare")
                }
                if request != nil {
                    Button { store.sheet = .inbox } label: {
                        actionTitle("Request","tray")
                    }.accessibilityLabel("View request")
                } else if upcoming {
                    NavigationLink {
                        GuideEnquiry(event:event,brief:enquiryBrief(event))
                            .onAppear { store.observe(.ask,event) }
                    } label: {
                        actionTitle("Ask","bubble.left")
                    }.accessibilityLabel(event.programme.tickets == true ? "Ask about tickets":"Ask L’Officiel")
                        .accessibilityIdentifier("event.ask")
                }
            }.buttonStyle(.plain).foregroundStyle(Color.roomInk)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth:510)
                .sensoryFeedback(.selection,trigger:saved)
                .animation(reduceMotion ? nil:.smooth(duration:0.35),value:saved)
        }.padding(.horizontal,16).padding(.vertical,9)
    }

    private func actionTitle(_ title:String,_ symbol:String) -> some View {
        HStack(spacing:6) {
            Image(systemName:symbol).imageScale(.medium)
                .contentTransition(reduceMotion ? .identity:.symbolEffect(.replace))
            Text(title).lineLimit(1).minimumScaleFactor(0.82)
        }.frame(maxWidth:.infinity,minHeight:50).contentShape(Capsule())
            .glassEffect(.regular.interactive(),in:Capsule())
            .glassEffectUnion(id:size.isAccessibilitySize ? title:"actions",namespace:actionGlass)
    }

    private static func addressLink(_ address:String) -> URL? {
        var link = URLComponents(string:"https://maps.apple.com/")
        link?.queryItems = [URLQueryItem(name:"q",value:address.contains("Saint-Barthélemy") ? address:address + ", Saint-Barthélemy")]
        return link?.url
    }
}

struct EvidenceView: View {
    let event: GuideEvent

    private func reference(_ url:URL,position:Int) -> String {
        if url == event.musicLink { return "No Distance · Guy Gerber & Dixon" }
        if url == event.serviceLink { return "Check tables" }
        if url == event.programme.menu?.url { return "Menu" }
        if url == event.flyer { return "Original flyer" }
        if url == event.programme.artwork { return "Artwork" }
        if position == 0 { return event.programme.tickets == true ? "Ticket page" : "Programme" }
        if url == event.place.mapSource { return "Address source" }
        if event.linkAction(url) == .venue { return "Venue website" }
        return "Additional source"
    }

    @Environment(GuideStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let p = event.programme
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    if let art = p.artwork {
                        ZStack {
                            if let bg = p.background { EditionPhoto(url:bg) }
                            else { Color(white:0.06) }
                            CachedAsyncImage(url:art) { image in
                                image.resizable().scaledToFit().padding(p.background != nil ? 20:0)
                            } placeholder: { Text("Open the venue link below for the original.").foregroundStyle(.white).padding() }
                                .frame(maxHeight:.infinity,alignment:p.background == nil ? .center:.bottom)
                        }.frame(height:p.background == nil ? 255:560).clipped()
                    }
                    VStack(alignment:.leading,spacing:12) {
                        Eyebrow(p.label)
                        Text(event.title).font(.didot(31))
                        Text(IslandDay.label(event.day,"d MMMM yyyy") + " · " + event.programmeTime).font(.body)
                        if let check = p.checked ?? store.edition?.checked {
                            Text("Programme checked " + IslandDay.label(check,"d MMMM yyyy") + ". Availability can change.").font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(Array(([p.source] + (p.more ?? []) + [p.artwork].compactMap { $0 }).enumerated()),id:\.offset) { i,url in
                            Divider()
                            Link(destination:url) {
                                HStack{
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(url.host?.replacingOccurrences(of:"www.",with:"") ?? "Source").font(.body.weight(.medium))
                                        Text(reference(url,position:i))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName:"chevron.right").accessibilityHidden(true)
                                }.frame(minHeight:44)
                            }.tint(.primary).accessibilityIdentifier("source.reference.\(i)")
                        }
                        if let location = event.locationReference {
                            Divider()
                            Link((event.place.usesOpenStreetMap ? "View map · " : "Address source · ") +
                                 (location.host ?? "Source"),destination:location)
                                .font(.subheadline).tint(.primary).accessibilityIdentifier("source.location")
                            if event.place.usesOpenStreetMap {
                                Link("© OpenStreetMap contributors",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                                    .font(.footnote).tint(.secondary)
                            }
                        }
                    }.padding(.horizontal,21)
                }.padding(.bottom,24)
            }.navigationTitle(event.place.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) {
                    GuideClose().accessibilityIdentifier("source.close")
                } }
        }
    }
}
