import SwiftUI
import MapKit
import SafariServices

struct GuideDetail: View {
    let id: String
    var brief: GuideBrief?
    var nested = false
    var source: GuideSurface = .related
    // A hit pushed from Search or a match must participate in the system
    // navigation stack, including its interactive edge swipe and Back menu.
    private var pushed: Bool { nested && (source == .search || source == .matches) }
    @State private var opened: String?
    @Environment(GuideStore.self) private var store
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.dismiss) private var dismiss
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
            .navigationBarBackButtonHidden(!pushed)
            .toolbarVisibility(pushed ? .visible : .hidden,for:.navigationBar)
            .toolbar {
                if pushed, let item = store.event(id) {
                    if !item.hasBarryPortrait {
                        ToolbarItem(placement:.principal) {
                            Text(item.place.name).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                        }
                    }
                    ToolbarItem(placement:.topBarTrailing) {
                        ShareLink(item:shareURL(item),subject:Text(item.title)) {
                            Label("Share event",systemImage:"square.and.arrow.up")
                        }
                    }
                }
            }
            .sheet(isPresented:$showLocation) {
                if let event = store.event(id) {
                    GuideMap(origin:event).presentationDragIndicator(.visible)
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
            return .systemAction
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

    private func page(_ event: GuideEvent) -> some View {
        GeometryReader { geo in
            let wide = geo.size.fitsGuideColumns
            HStack(spacing:0) {
                if wide {
                    if let image = event.portrait {
                        portrait(event,image:image,height:geo.size.height - 37)
                            .frame(width:geo.size.width * 0.45)
                    } else {
                        ScrollView {
                            heading(event).frame(minHeight:geo.size.height)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .background { artwork(event).ignoresSafeArea(edges:[.leading,.bottom,.top]) }
                        .frame(width:geo.size.width * 0.45)
                    }
                }
                // A pushed detail scrolls under its transparent navigation bar.
                information(event,wide:wide,height:geo.size.height + (nested ? geo.safeAreaInsets.top : 0))
            }
        }
    }

    @ViewBuilder private func artwork(_ event:GuideEvent) -> some View {
        if let image = event.image {
            ZStack {
                EditionPhoto(url:image,contain:event.programme.artwork != nil && event.isParty)
                LinearGradient(colors:[.black.opacity(0.27),.clear,.black.opacity(0.85)],startPoint:.top,endPoint:.bottom)
            }
        } else {
            ProgrammeArt(event:event)
        }
    }

    private func posterButtons(_ event:GuideEvent) -> some View {
        HStack {
            GlassButton(nested ? "Back":"Close event",nested ? "chevron.left":"xmark") { dismiss() }
            Spacer(minLength:4)
            PosterMark(place:event.place)
            Spacer(minLength:4)
            ShareLink(item:shareURL(event),subject:Text(event.title),message:Text("L’Officiel St Barth · \(event.title) · \(event.place.name) · \(IslandDay.label(event.day))")) {
                Image(systemName:"square.and.arrow.up").frame(width:30,height:30)
            }.buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).tint(.primary)
                .accessibilityLabel("Share event")
        }.padding(.top,17).environment(\.colorScheme,.dark)
    }

    private func portrait(_ event:GuideEvent,image:UIImage,height:CGFloat) -> some View {
        VStack(spacing:8) {
            BarryPortrait(image:image)
                .frame(maxWidth:.infinity,maxHeight:max(185,height))
                .accessibilityIdentifier("event.artist")
                .overlay(alignment:.top) { if !pushed { posterButtons(event).padding(.horizontal,18) } }
            if let original = event.programme.artwork {
                Link(BarryPortrait.credit,destination:original)
                    .font(.caption).foregroundStyle(Color.roomInkSoft)
                    .accessibilityIdentifier("event.artist.credit")
            }
        }
    }

    private func heading(_ event:GuideEvent) -> some View {
        let p = event.programme
        return VStack {
            if !pushed { posterButtons(event) }
            Spacer()
            VStack(alignment:.leading,spacing:6) {
                Eyebrow((event.festival ? "Festive Week" : p.series ?? event.place.name) + "  /  " + IslandDay.label(event.day,"d MMMM"),color:.white)
                Text(event.title).font(.didot(event.title.count < 17 ? 53:37)).tracking(-1.1).minimumScaleFactor(0.77)
                if event.festival {
                    Text("Hosted by Cathy Guetta").font(.subheadline.weight(.medium))
                }
            }.frame(maxWidth:.infinity,alignment:.leading).foregroundStyle(.white).padding(.bottom,19)
        }.padding(.horizontal,20)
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
                Image(systemName:"arrow.up.right").font(.footnote.weight(.medium)).accessibilityHidden(true)
            }.frame(maxWidth:.infinity,minHeight:52,alignment:.leading).padding(.vertical,4)
        }.buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius:24))
            .tint(Color.roomInk).accessibilityIdentifier("event.musicLink")
    }

    @ViewBuilder private func location(_ event:GuideEvent) -> some View {
        if event.place.latitude != nil {
            Button { store.observe(.map,event); showLocation = true } label: {
                HStack {
                    Image(systemName:"mappin.and.ellipse").foregroundStyle(Color.roomRed)
                    let layout = size >= .xxxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) : AnyLayout(HStackLayout())
                    layout {
                        Text(event.place.name).font(.body.weight(.medium))
                        if size < .xxxLarge { Spacer() }
                        Text(event.place.area).font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,size >= .xxxLarge ? 10:0)
                    Image(systemName:"chevron.right").font(.caption)
                }.frame(minHeight:60).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("event.map")
        } else {
            VStack(alignment:.leading,spacing:4) {
                if !event.hasBarryPortrait { Text(event.place.name).font(.body.weight(.medium)) }
                if let address = event.place.address, let link = Self.addressLink(address) {
                    Link(address + " ↗",destination:link).font(.subheadline)
                } else { Text(event.place.area).font(.subheadline).foregroundStyle(.secondary) }
            }.padding(.vertical,13)
        }
    }

    private func information(_ event: GuideEvent, wide:Bool, height:CGFloat) -> some View {
        let p = event.programme
        let upcoming = !event.finished(store.now)
        // At large sizes a pinned action bar can cover the entire schedule.
        let inlineActions = size.isAccessibilitySize || (wide && size >= .xxxLarge)
        return ScrollView {
            VStack(alignment:.leading,spacing:0) {
                if !wide {
                    if let image = event.portrait {
                        // Leave space for the act, date and timing before the glass controls.
                        // Scale the complete artwork down on shorter phones.
                        portrait(event,image:image,height:min(515,height - 272))
                    } else {
                        heading(event).frame(minHeight:event.image == nil ? (event.festival ? 255:220):354)
                            .background { artwork(event) }
                    }
                }
                VStack(alignment:.leading,spacing:0) {
                    let scheduleHeader = size >= .xxxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) : AnyLayout(HStackLayout())
                    if event.hasBarryPortrait {
                        scheduleHeader {
                            Eyebrow(event.place.name + "  /  " + IslandDay.label(event.day,"EEE d MMM"))
                            if size < .xxxLarge { Spacer() }
                            Text("Island time").font(.caption).foregroundStyle(Color.roomInkSoft)
                        }.padding(.top,13)
                        Text(event.title).font(.didot(41)).padding(.vertical,5)
                        Text("DJ set · Doors from midnight").font(.headline.weight(.medium))
                            .fixedSize(horizontal:false,vertical:true)
                            .padding(.bottom,9)
                    } else {
                        location(event)
                        Divider()
                        scheduleHeader {
                            Eyebrow(IslandDay.label(event.day,"EEEE, d MMMM"))
                            if size < .xxxLarge { Spacer() }
                            Text(event.isParty ? "Festival · Island time":"Island time").font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical,17)
                    }
                    VStack(alignment:.leading,spacing:7) {
                        Countdown(event:event)
                        if let booking = EventClock.booking(event,requests.requests) {
                            Label(booking.0,systemImage:booking.1 ? "checkmark.circle.fill":"clock")
                                .font(.footnote.weight(.semibold)).foregroundStyle(booking.1 ? Color.green:.primary)
                        }
                    }.padding(.bottom,9)
                    if event.hasBarryPortrait {
                        Divider().padding(.top,5)
                        location(event)
                    }
                    if let track = event.musicLink { recording(track) }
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
                        Text(event.place.id == "petite" ? "Party " + event.when.lowercased() : event.when)
                            .font(.title2.weight(.medium)).monospacedDigit()
                        if event.isParty {
                            Text("Artist set time unconfirmed.").font(.footnote).foregroundStyle(.secondary).padding(.top,6)
                        }
                    }
                    if let price = event.priceLine { Text(price).font(.headline).padding(.top,12) }
                    if let check = p.check { Text(check).font(.subheadline.weight(.medium)).padding(.top,12) }
                    if p.basis != nil && event.flyer == nil {
                        Text(p.label).font(.subheadline.weight(.medium)).padding(.top,12)
                    }
                    if let minimum = p.minTable {
                        Text("Table requests for \(minimum) or more. Check other entry with the host.")
                            .font(.subheadline).padding(.top,12)
                    }
                    if let take = p.take {
                        Text(take).font(.didot(23,relativeTo:.title3)).fixedSize(horizontal:false,vertical:true)
                            .padding(.top,18).accessibilityIdentifier("event.take")
                    }
                    VenueSources(event:event)
                    if let host = p.host, host.name != event.place.name {
                        publicHost(host,reported:p.basis == "reported")
                    }
                    Divider().padding(.top,18)
                    Button { showSource = true } label: {
                        scheduleHeader {
                            Label {
                                Text(p.basis == "hours" ? "See published hours" : p.tickets == true ? "See ticket details" : "See the programme")
                                    .font(.subheadline.weight(.medium)).fixedSize(horizontal:false,vertical:true)
                            } icon: { Image(systemName:"arrow.up.right").font(.caption) }
                            if size < .xxxLarge { Spacer() }
                            if let checked = p.checked ?? store.edition?.checked {
                                Text("Checked " + IslandDay.label(checked,"d MMM")).font(.caption).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading).frame(minHeight:52)
                            .padding(.vertical,size >= .xxxLarge ? 10:0).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("event.evidence")
                    Text(p.description).font(.body).lineSpacing(3).padding(.top,8)
                    if let menu = p.menu {
                        restaurantMenu(menu,place:event.place.id)
                    }
                    PriceForParty(event:event,count:Binding(get:{ enquiryBrief(event).people },set:{ partySize = $0 })).id(event.id)
                    BeforeDinner(event:event)
                    if let host = p.host, host.name == event.place.name && event.flyer == nil {
                        publicHost(host,reported:p.basis == "reported")
                    }
                    if let article = p.article, let title = p.articleTitle {
                        Link(destination:article) {
                            VStack(alignment:.leading,spacing:7) {
                                Eyebrow("From L’Officiel")
                                Text(title + " ↗").font(.didot(22,relativeTo:.title3)).foregroundStyle(Color.roomInk)
                            }.padding(.vertical,17)
                        }
                    }
                    if let myBrief = brief {
                        let match = GuideMatch.evaluate(event,myBrief,now:store.now)
                        Eyebrow(match.verdict).padding(.top,24)
                        Text(match.explanation).font(.subheadline).padding(.top,6)
                    }
                    if store.activity.learning && upcoming { feedback(event) }
                    if !upcoming {
                        if let next = store.events.first(where:{ ($0.programme.occurrenceKey ?? $0.programme.id) == (p.occurrenceKey ?? p.id) && $0.day > event.day && !$0.finished(store.now) }) {
                            NavigationLink {
                                GuideDetail(id:next.id,nested:true)
                            } label: {
                                Text("Next listing · " + IslandDay.label(next.day,"EEE d MMM") + " →")
                            }.buttonStyle(.glass).padding(.vertical,14)
                        } else {
                            Button("See today’s programme") {
                                store.select(store.today); store.tab = .guide; store.sheet = nil
                            }.buttonStyle(.glass).padding(.vertical,14)
                        }
                    } else if let destination = Self.organizerLink(event.id) {
                        Link("For organizers and photographers ↗",destination:destination)
                            .font(.footnote.weight(.medium)).frame(minHeight:44)
                            .foregroundStyle(.secondary).padding(.top,14)
                    }
                }.padding(.horizontal,21)
                if inlineActions { actions(event) }
            }.padding(.bottom,10)
        }.ignoresSafeArea(.container,edges:nested ? .top : [])
        .scrollEdgeEffectHidden(pushed && event.hasBarryPortrait && !wide,for:.top)
        .scrollEdgeEffectStyle(.soft,for:.bottom)
        .safeAreaBar(edge:.bottom,spacing:0) {
            if !inlineActions { actions(event) }
        }
    }

    private func feedback(_ event:GuideEvent) -> some View {
        let choice = store.activity.taste.choice(for:event)
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:9)) : AnyLayout(HStackLayout(spacing:10))
        return VStack(alignment:.leading,spacing:10) {
            Divider()
            Eyebrow("Your picks")
            layout {
                Button { store.observe(choice == .more ? .undo:.more,event) } label: {
                    Label(choice == .more ? "More like this ✓" : "More like this",systemImage:"hand.thumbsup")
                }.accessibilityIdentifier("event.more")
                Button { store.observe(choice == .less ? .undo:.less,event) } label: {
                    Label(choice == .less ? "Hidden ✓" : "Suggest less",systemImage:"minus.circle")
                }.accessibilityIdentifier("event.less")
            }.font(.footnote.weight(.medium)).buttonStyle(.glass).tint(.primary)
            if let choice {
                Text(choice == .less ? "Left out of your picks. Tap again to undo." : "Use this for your picks. Tap again to undo.")
                    .font(.footnote).foregroundStyle(Color.roomInkSoft)
            }
        }.padding(.top,18)
    }

    private static func organizerLink(_ id: String) -> URL? {
        guard var link = URLComponents(string:MagazineService.webBase + "/island/guide/host") else { return nil }
        link.queryItems = [URLQueryItem(name:"event",value:id)]
        return link.url
    }

    private func publicHost(_ host: IslandEdition.PublicHost, reported: Bool) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Eyebrow(reported ? "Listed host" : "Host")
            Text(host.name).font(.headline)
            if let detail = host.detail { Text(detail).font(.subheadline).lineSpacing(2) }
            if let url = host.profile, let username = host.instagram {
                Link("Instagram · @" + username + " ↗",destination:url)
                    .font(.subheadline.weight(.medium)).frame(minHeight:44)
                    .accessibilityIdentifier("event.instagram")
            }
            if let url = host.source {
                Link("Source for this date ↗",destination:url).font(.footnote.weight(.semibold)).frame(minHeight:44)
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
                    Image(systemName:"arrow.up.right").font(.subheadline)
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
        if let partySize { result.people = partySize }
        return result
    }

    private func actions(_ event: GuideEvent) -> some View {
        let saved = store.hasSaved(event.id)
        let upcoming = !event.finished(store.now)
        let request = requests.request(for:event.key)
        let buttons = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:10)) : AnyLayout(HStackLayout(spacing:11))
        return GlassEffectContainer(spacing:9) {
            buttons {
                Button { store.toggle(event) } label: {
                    actionTitle(saved ? "Saved":"Save", saved ? "bookmark.fill":"bookmark")
                        .foregroundStyle(saved ? Color.roomRed:Color.roomInk)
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
            }.buttonStyle(.glass).tint(.primary)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth:510)
        }.padding(.horizontal,16).padding(.vertical,9)
    }

    private func actionTitle(_ title:String,_ symbol:String) -> some View {
        HStack(spacing:6) {
            Image(systemName:symbol).imageScale(.medium)
            Text(title).lineLimit(1).minimumScaleFactor(0.82)
        }.frame(maxWidth:.infinity,minHeight:38).contentShape(Capsule())
    }

    private static func addressLink(_ address:String) -> URL? {
        var link = URLComponents(string:"https://maps.apple.com/")
        link?.queryItems = [URLQueryItem(name:"q",value:address + ", Saint-Barthélemy")]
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
                                    Image(systemName:"arrow.up.right")
                                }.frame(minHeight:44)
                            }.tint(.primary).accessibilityIdentifier("source.reference.\(i)")
                        }
                        if let location = event.locationReference {
                            Divider()
                            Link((event.place.usesOpenStreetMap ? "View map · " : "Address source · ") +
                                 (location.host ?? "Source") + " ↗",destination:location)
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
