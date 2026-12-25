import SwiftUI
import MapKit

struct GuideSearch: View {
    @Environment(GuideStore.self) private var store
    @State private var live = IslandLive.shared
    @State private var search = ""
    @State private var reading: MagazineService.Issue?
    @State private var pin: IslandPin?
    @State private var printPage: MagazineService.Appearance?
    @State private var archive: MagazineService.Archive?
    @State private var archiveTerm = ""
    @State private var attempt = 0

    private struct Lookup: Equatable {
        let term: String
        let shelf: [MagazineService.Issue]
        let attempt: Int
        let checked: Bool
    }

    private func searchResults(_ term:String) -> [GuideEvent] {
        let now = store.now
        if term.isEmpty {
            return store.events.filter { $0.programme.days.count == 1 && !$0.finished(now) }
        }
        let hits = store.events.filter { $0.matches(term) }
        let upcoming = hits.filter { !$0.finished(now) }
        return upcoming + hits.filter { $0.finished(now) }.reversed()
    }

    var body: some View {
        let term = search.trimmingCharacters(in:.whitespacesAndNewlines)
        // One-off dates across the island are more useful here than a long
        // run of identical dinner shifts. A query still finds every date.
        let lookup = Lookup(term:term,shelf:store.issues,attempt:attempt,checked:store.shelfChecked)
        let searchPrint = MagazineService.printPattern(term) != nil
        let result = archiveTerm == term ? archive : nil
        let matches = searchResults(term)
        let directory = term.isEmpty ? [] : store.search(term)
        let known = Set(directory.map { IslandPlace.plain($0.name) })
        let places = term.isEmpty ? [] : live.pins.filter {
            $0.kind != .event && ($0.name + " " + ($0.area ?? "")).localizedStandardContains(term) &&
            !known.contains(IslandPlace.plain($0.name))
        }
        let issues = term.isEmpty ? [] : store.issues.filter {
            $0.searchCredit.localizedStandardContains(term)
        }
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                if term.isEmpty { IslandKinds() }
                if !directory.isEmpty {
                    Eyebrow("Places").padding(.vertical,14)
                    ForEach(directory) { place in
                        Button { store.follow(.place(place)) } label: {
                            PlaceRow(place:place,next:store.upcoming(at:place).first)
                        }.buttonStyle(.plain).accessibilityIdentifier("place." + place.id)
                        Divider()
                    }
                }
                if !matches.isEmpty {
                    Eyebrow(term.isEmpty ? "Coming up on the island" : "Programme").padding(.vertical,14)
                    ForEach(matches) { event in
                        NavigationLink(value:GuidePage.event(event.id,.search)) {
                            HStack {
                                VStack(alignment:.leading,spacing:4) {
                                    Text(event.title).font(.didot(23,relativeTo:.title3))
                                    let when = event.hasBarryPortrait ? "Doors at midnight" : event.programme.start == nil ? "Time unconfirmed" : event.listedStart
                                    Text(IslandDay.label(event.day) + "  ·  " + when + "  ·  " + event.place.name)
                                        .font(.footnote).foregroundStyle(.secondary)
                                    if event.finished(store.now) {
                                        Text("Passed").font(.caption).foregroundStyle(.secondary)
                                    } else if event.programme.basis == "reported" {
                                        Text("Reported · Check with the host").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName:"chevron.right").font(.caption)
                            }.padding(.vertical,13).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("find."+event.id)
                        Divider()
                    }
                }
                if !issues.isEmpty {
                    Eyebrow("Issues").padding(.vertical,14)
                    ForEach(issues) { issue in
                        Button { reading = issue } label: {
                            HStack {
                                Text(issue.displayCredit).multilineTextAlignment(.leading)
                                Spacer()
                                Text(issue.caption).font(.caption).foregroundStyle(.secondary)
                            }.frame(minHeight:52).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                if !places.isEmpty {
                    Eyebrow(directory.isEmpty ? "Places":"More places").padding(.vertical,14)
                    ForEach(places) { place in
                        Button { pin = place } label: {
                            HStack {
                                Text(place.name).font(.body)
                                Spacer()
                                Text(place.area ?? "").foregroundStyle(.secondary).font(.subheadline)
                            }.frame(minHeight:46).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }
                if searchPrint {
                    if let result {
                        if result.incomplete {
                            VStack(alignment:.leading,spacing:8) {
                                Text(result.savedOn != nil ? "Couldn’t refresh the full list." :
                                     result.pages.isEmpty ? "The archive couldn’t be searched." : "Only part of the archive was searched.")
                                Button("Try again") { attempt += 1 }.buttonStyle(.bordered)
                            }.font(.subheadline).padding(.vertical,12)
                        }
                        if !result.pages.isEmpty {
                            ArchiveMatches(archive:result,term:term) { printPage = $0 }
                                .id(lookup.term).padding(.vertical,18)
                        }
                    } else {
                        ProgressView("Searching the magazine…").padding(.vertical,18)
                    }
                }
                if matches.isEmpty && issues.isEmpty && places.isEmpty && directory.isEmpty &&
                    (!searchPrint || (result?.pages.isEmpty == true && result?.incomplete == false && !store.shelfError)) {
                    if term.isEmpty { Text("Search the programme, places, brands and magazine pages.").foregroundStyle(.secondary) }
                    else { ContentUnavailableView.search(text:term) }
                }
            }.padding(.horizontal,Edition.margin)
        }.background(Color.roomBackground).searchable(text:$search,placement:.navigationBarDrawer(displayMode:.always),prompt:"Brand, artist, place or issue")
            .navigationTitle("Search").navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.immediately)
            .task(id:lookup) {
                guard searchPrint else { archive = nil; return }
                let saved = MagazineService.BrandIndex.bundled?.find(term,allowed:lookup.checked ? lookup.shelf : nil)
                guard !Task.isCancelled else { return }
                archiveTerm = term
                archive = saved
                do {
                    try await Task.sleep(for:.milliseconds(280))
                    if !lookup.checked || store.shelfError {
                        await store.fetchShelf()
                        try Task.checkCancellation()
                        if lookup.shelf != store.issues || lookup.checked != store.shelfChecked { return }
                        if store.shelfError { throw URLError(.resourceUnavailable) }
                    }
                    let found = try await MagazineService.archive(term,shelf:lookup.shelf)
                    try Task.checkCancellation()
                    archive = found.preferComplete(saved)
                } catch {
                    guard !Task.isCancelled else { return }
                    archive = MagazineService.Archive(incomplete:true).preferComplete(saved)
                }
            }
            .fullScreenCover(item:$printPage) { hit in
                ReaderView(issue:hit.issue,initialPage:hit.page,shelf:store.issues,exactPage:true)
            }
            .fullScreenCover(item:$reading) { ReaderView(issue:$0,shelf:store.issues) }
            .sheet(item:$pin) { value in UnitDossier(pin:value,onShowOnMap:{ chosen in
                pin = nil; store.directoryPin = chosen; store.returnTo(.map)
            }) }
            .task { if live.pins.isEmpty { live.loadCached(); await live.refreshPins() } }
    }
}

struct GuideLibrary: View {
    @Environment(GuideStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @State private var reading:MagazineService.Issue?
    private var issues: [MagazineService.Issue] { store.issues.filter { $0.publisher == "lofficiel_stbarth" } }

    var body: some View {
        GeometryReader { space in
            let short = space.size.width < 500 && space.size.height < 690
            let width = space.size.width - 2*Edition.margin
            let count = type.isAccessibilitySize ? 1 : max(1,Int((width + 12)/160))
            PaperTab(tab:.magazine,singleRow:short) {
                if let lead = issues.first {
                    let others = issues.filter { $0.storyCanon != lead.storyCanon }
                    // One vertical stop per printed row, including the opening
                    // issue. The horizontal run of alternate covers is its own axis.
                    LazyVStack(alignment:.leading,spacing:0) {
                        opening(lead,short:short)
                        ForEach(Array(stride(from:0,to:others.count,by:count)),id:\.self) { start in
                            VStack(alignment:.leading,spacing:0) {
                                if start == 0 { Text("Earlier issues").font(Edition.title).padding(.bottom,14) }
                                archiveRow(others,start:start,columns:count)
                            }
                            .padding(.horizontal,Edition.margin).padding(.vertical,12)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.bottom,12)
                } else if store.shelfError {
                    ContentUnavailableView {
                        Label("Couldn’t load the issues", systemImage:"book")
                    } actions: {
                        Button("Try again") { Task { await store.fetchShelf() } }
                            .buttonStyle(.glass)
                    }
                } else {
                    ProgressView("Opening the archive").padding(21).frame(maxWidth:.infinity)
                }
            }
        }
        .refreshable { await store.fetchShelf() }
        .fullScreenCover(item:$reading) { ReaderView(issue:$0,shelf:store.issues) }
    }

    private func opening(_ lead:MagazineService.Issue,short:Bool) -> some View {
        let covers = issues.filter { $0.storyCanon == lead.storyCanon }
        return VStack(alignment:.leading,spacing:0) {
            if store.shelfError {
                HStack {
                    Text("Showing the saved catalogue").foregroundStyle(.secondary)
                    Spacer()
                    Button("Try again") { Task { await store.fetchShelf() } }
                }.font(.footnote).padding(.horizontal,Edition.margin).padding(.top,14)
            }
            HStack(alignment:.firstTextBaseline) {
                Text(lead.issueNumber.map { "Issue " + $0.replacingOccurrences(of:"#",with:"") } ?? lead.brandName)
                    .font(short ? .didot(32):Edition.headline).tracking(-1.1)
                Spacer()
                Eyebrow([lead.season,lead.year.map(String.init)].compactMap{$0}.joined(separator:" "),color:.secondary)
            }.padding(.horizontal,Edition.margin).padding(.top,short ? 5:18).padding(.bottom,short ? 11:19)
            ScrollView(.horizontal) {
                LazyHStack(alignment:.top,spacing:10) {
                    ForEach(covers) { issue in
                        Button { reading = issue } label: {
                            VStack(alignment:.leading,spacing:short ? 8:12) {
                                PrintedCoverImage(issue:issue, thumbnail:false)
                                HStack {
                                    CoverCaption(issue:issue,lead:true)
                                    Spacer()
                                    Image(systemName:"chevron.right").accessibilityHidden(true)
                                }
                            }.containerRelativeFrame(.horizontal) { w,_ in min(420,w * (short ? 0.88:0.91)) }
                        }.buttonStyle(.plain).accessibilityIdentifier("issue."+issue.slug)
                    }
                }.scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal,Edition.margin,for:.scrollContent)
        }
        .padding(.bottom,18)
    }

    // Only the row containing a longer title needs its extra line.
    private func archiveRow(_ items:[MagazineService.Issue],start:Int,columns:Int) -> some View {
        HStack(alignment:.top,spacing:12) {
            ForEach(0..<columns,id:\.self) { offset in
                if start + offset < items.count {
                    let issue = items[start + offset]
                    Button { reading = issue } label: {
                        VStack(alignment:.leading,spacing:5) {
                            // Reserve the tallest printed trim while the original
                            // loads. A shorter page meets its caption at the foot.
                            Color.clear.aspectRatio(1500.0/1989,contentMode:.fit)
                                .overlay(alignment:.top) { PrintedCoverImage(issue:issue) }
                                .fixedSize(horizontal:false,vertical:true)
                            CoverCaption(issue:issue)
                        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("issue."+issue.slug)
                } else { Color.clear.frame(maxWidth:.infinity) }
            }
        }.fixedSize(horizontal:false,vertical:true)
    }
}

struct GuidePlans: View {
    @Environment(GuideStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var session: SessionStore
    @State private var requests = RequestStore.shared
    @State private var reminders = PlanReminders.shared
    @State private var account = PlanSync.shared

    private var offersKeeping: Bool {
        !session.isSignedIn && session.deletion == nil && !store.saved.isEmpty && !store.declinedKeeping
    }
    private var whereKept: String {
        guard session.isSignedIn, session.deletion == nil else { return "Saved on this phone only." }
        return account.kept ? "Upcoming plans are kept with your account." : "Saved on this phone, not yet with your account."
    }

    private var heading: some View {
        VStack(alignment:.leading,spacing:4) {
            Text("My plans").font(Edition.headline).tracking(-1.3)
                .accessibilityAddTraits(.isHeader)
            if !offersKeeping { Text(whereKept).font(.avenir(13)).foregroundStyle(Color.roomInkSoft) }
        }
    }

    private var keepThem: some View {
        HStack(spacing:0) {
            Button { store.sheet = .account } label: {
                HStack(spacing:6) {
                    Text("Saved on this phone only. \(Text("Keep them").font(.avenir(13,.medium)).foregroundStyle(Color.roomInk))")
                        .multilineTextAlignment(.leading)
                    Image(systemName:"chevron.right").imageScale(.small).accessibilityHidden(true)
                }.font(.avenir(13)).foregroundStyle(Color.roomInkSoft).frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("plans.keep")
                .accessibilityHint("Opens Account, where you can sign in with Apple.")
            Spacer(minLength:0)
            Button { store.declineKeeping() } label: {
                Image(systemName:"xmark").font(.footnote.weight(.medium)).foregroundStyle(Color.roomInkSoft)
                    .frame(width:44,height:44).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.trailing,-15)
                .accessibilityLabel("Don’t show this again").accessibilityIdentifier("plans.keep.dismiss")
        }
    }

    private var preferences: some View {
        Button { store.sheet = .preferences } label: {
            Label(store.activity.learning ? "Your guide" : "Personalise",systemImage:"slider.horizontal.3")
                .font(.subheadline.weight(.medium)).frame(minHeight:32)
        }.buttonStyle(.glass).tint(.primary)
            .accessibilityIdentifier("plans.preferences")
            .accessibilityHint("Choose personal picks and whether to share activity with the editors.")
    }

    private var remindersOff: some View {
        Button {
            if let settings = URL(string:UIApplication.openNotificationSettingsURLString) { openURL(settings) }
        } label: {
            HStack(spacing:6) {
                Text("Reminders are off")
                Image(systemName:"chevron.right").imageScale(.small).accessibilityHidden(true)
            }.font(.avenir(13)).foregroundStyle(Color.roomInkSoft).frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("plans.reminders")
            .accessibilityHint("Opens your phone’s settings for this app.")
    }

    var body: some View {
        PaperTab(tab:.plans) {
            VStack(alignment:.leading,spacing:0) {
                VStack(alignment:.leading,spacing:0) {
                    ViewThatFits(in:.horizontal) {
                        HStack { heading.fixedSize(); Spacer(minLength:12); preferences.fixedSize() }
                        VStack(alignment:.leading,spacing:12) { heading; preferences }
                    }
                    if offersKeeping { keepThem }
                    if reminders.refused, !store.saved.isEmpty { remindersOff }
                }.padding(.horizontal,Edition.margin).padding(.vertical,23)
                if store.saved.isEmpty {
                    VStack(alignment:.leading,spacing:14) {
                        Text("Keep an idea for later.").font(.didot(28))
                        Text("Tap a bookmark to keep the date, the place and the details together. Saving doesn’t reserve a place.")
                            .foregroundStyle(.secondary)
                        Button("Explore the guide") { store.tab = .guide }.buttonStyle(.glass)
                    }.padding(.horizontal,Edition.margin).padding(.bottom,26)
                } else {
                    ForEach(store.saved) { saved in
                        if let event = store.event(saved.id) { savedEvent(event,saved) }
                        else {
                            VStack(alignment:.leading,spacing:9) {
                                Text(saved.title).font(.title2)
                                Text(IslandDay.label(saved.day) + " · No longer listed. Check with the venue before you go.")
                                Button("Remove bookmark") { store.removeSaved(saved.id) }
                            }.padding(21)
                        }
                    }
                }
                if !store.saved.isEmpty {
                    Text(requests.requests.isEmpty ? "Saving an idea doesn’t reserve a place." : "Answers from the house appear under Requests.")
                        .font(.footnote).foregroundStyle(Color.roomInkSoft).padding(.horizontal,Edition.margin).padding(.bottom,14)
                }
                if let picks = store.planIdeas {
                    Divider().padding(.horizontal,Edition.margin)
                    PlanIdeas(from:picks.from,ideas:picks.ideas)
                        .id(picks.from.id).padding(.horizontal,Edition.margin).padding(.top,16).padding(.bottom,9)
                }
                Divider().padding(.horizontal,Edition.margin)
                Button { store.sheet = .consult } label: {
                    HStack {
                        VStack(alignment:.leading,spacing:6) {
                            Text("Plan your stay").font(.didot(25))
                            Text(store.currentStay?.caption ?? "Find ideas for your dates").foregroundStyle(.secondary).font(.subheadline)
                        }
                        Spacer()
                        Image(systemName:"chevron.right").accessibilityHidden(true)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).padding(21).accessibilityIdentifier("plans.consult")
                Divider().padding(.horizontal,Edition.margin)
                row("Villas and tables",.operations).accessibilityIdentifier("guide.operations")
                Divider().padding(.horizontal,Edition.margin)
                row("Account",.account).accessibilityIdentifier("plans.account")
            }.padding(.bottom,22)
        }.refreshable { await store.refresh(force:true) }
            .task { await requests.refresh() }
    }

    private func row(_ title: String,_ sheet: GuideSheet) -> some View {
        Button { store.sheet = sheet } label: {
            HStack {
                Text(title).font(.avenir(17,.medium))
                Spacer()
                Image(systemName:"chevron.right").accessibilityHidden(true)
            }.frame(minHeight:44).padding(.horizontal,21).padding(.vertical,9).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func savedEvent(_ event: GuideEvent,_ saved: SavedDate) -> some View {
        let request = requests.request(for:event.key)
        let poster = event.portrait
        return VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                Eyebrow(IslandDay.label(event.day,"EEEE  d  MMMM"))
                if poster != nil {
                    Countdown(event:event,small:true)
                    Spacer(minLength:0)
                    SaveAction(event:event,surface:.plans).padding(.trailing,-9)
                }
            }.padding(.horizontal,Edition.margin).padding(.bottom,poster == nil ? 15:8)
            if let portrait = poster {
                Button { store.follow(.event(event.id,.plans)) } label: {
                    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:12)) : AnyLayout(HStackLayout(spacing:16))
                    layout {
                        BarryPortrait(image:portrait).frame(width:106)
                        VStack(alignment:.leading,spacing:5) {
                            Text(event.title).font(.didot(34,relativeTo:.title)).tracking(-1)
                            Text(event.place.name + " · " + event.place.area).font(.subheadline.weight(.medium))
                            Text("Doors from midnight").font(.subheadline)
                            Text("Set time unconfirmed").font(.subheadline)
                            Text(BarryPortrait.credit).font(.caption2).foregroundStyle(.secondary).padding(.top,3)
                        }.fixedSize(horizontal:false,vertical:true)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,Edition.margin).contentShape(Rectangle())
                }.buttonStyle(.plain).multilineTextAlignment(.leading)
                    .accessibilityLabel("Open " + event.title + " at " + event.place.name + ". Doors from midnight. Set time unconfirmed. " + BarryPortrait.credit)
            } else if let photo = event.image {
                Button { store.follow(.event(event.id,.plans)) } label: {
                    EditionPhoto(url:photo,contain:event.isParty).frame(height:212)
                }.buttonStyle(.plain).accessibilityLabel("Open " + event.title)
            }
            VStack(alignment:.leading,spacing:7) {
                if poster == nil {
                    HStack {
                        Text(event.when).font(.body.weight(.medium)).monospacedDigit()
                        Spacer()
                        if let price = store.estimate(for:event), request == nil {
                            Text((price.example ? "Sample · ":"") + price.label)
                                .font(.subheadline.weight(.medium)).monospacedDigit()
                                .multilineTextAlignment(.trailing)
                                .accessibilityIdentifier("plans.estimate." + event.id)
                        } else {
                            Text("Saved").font(.subheadline)
                        }
                        SaveAction(event:event,surface:.plans).padding(.trailing,-9)
                    }
                }
                if event.isParty {
                    Text("Festival hours. Set time unconfirmed.").font(.footnote).foregroundStyle(.secondary)
                }
                if saved.time != event.when {
                    Text("Time changed from \(saved.time)").foregroundStyle(Color.roomRed).font(.footnote)
                }
                if poster == nil {
                    Button { store.follow(.event(event.id,.plans)) } label: {
                        Text(event.title).font(.didot(33)).tracking(-1)
                    }.buttonStyle(.plain)
                    Text(event.place.name + " · " + event.place.area).font(.body).foregroundStyle(.secondary)
                    Divider().padding(.vertical,9)
                }
                if let request {
                    Button { store.sheet = .inbox } label: {
                        Label(RequestLadder.label(request.status) + " · View request",systemImage:"tray")
                    }.buttonStyle(.glass)
                    if let reply = request.houseReply { Text(reply).font(.subheadline) }
                } else if event.finished(store.now) { Text("Past event").font(.subheadline) }
                else if poster == nil {
                    Button { store.follow(.event(event.id,.plans)) } label: {
                        Text("View details").font(.subheadline.weight(.medium))
                            .frame(minHeight:33)
                    }.buttonStyle(.glass).tint(.primary).padding(.top,5)
                }
            }.padding(.horizontal,Edition.margin).padding(.top,8).padding(.bottom,poster == nil ? 31:14)
        }
    }
}

private struct PlanIdeas: View {
    let from: GuideEvent
    let ideas: [GuideEvent]
    @Environment(GuideStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Int? = 0
    private var index: Int { min(page ?? 0,ideas.count - 1) }

    private var heading: some View {
        VStack(alignment:.leading,spacing:4) {
            Eyebrow("For you").accessibilityAddTraits(.isHeader)
            Text("Because you saved " + from.title)
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }

    private func arrow(_ delta:Int) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) { page = index + delta }
        } label: {
            Image(systemName:delta > 0 ? "chevron.right":"chevron.left")
                .font(.subheadline.weight(.semibold))
                .frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .disabled(!ideas.indices.contains(index + delta))
            .accessibilityLabel(delta > 0 ? "Next idea":"Previous idea")
            .accessibilityIdentifier(delta > 0 ? "ideas.next":"ideas.previous")
    }

    @ViewBuilder private var paging: some View {
        if ideas.count > 1 {
            HStack(spacing:0) {
                arrow(-1)
                Text("\(index+1) / \(ideas.count)").font(.footnote.weight(.medium)).monospacedDigit()
                    .accessibilityLabel("Idea \(index+1) of \(ideas.count)")
                arrow(1)
            }.padding(2).fixedSize().glassEffect(.regular.interactive(),in:Capsule())
        }
    }

    private func idea(_ event:GuideEvent) -> some View {
        Button { store.follow(.event(event.id,.suggestion)) } label: {
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:8) {
                        Text(IslandDay.label(event.day)).font(.subheadline.weight(.semibold))
                        Countdown(event:event,small:true)
                    }
                    Text(event.title).font(.didot(32,relativeTo:.title)).tracking(-0.9)
                    Text(event.place.name + " · " + event.place.area).font(.subheadline)
                    if let take = event.programme.take {
                        Text(take).font(.subheadline).foregroundStyle(.secondary)
                    }
                }.fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                VenueBubble(place:event.place).accessibilityHidden(true)
            }.padding(.vertical,8).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityHint("Open event details")
            .accessibilityIdentifier("plans.idea." + event.id)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            ViewThatFits(in:.horizontal) {
                HStack { heading.fixedSize(); Spacer(minLength:12); paging }
                VStack(alignment:.leading,spacing:10) { heading; paging }
            }
            ScrollView(.horizontal) {
                HStack(alignment:.top,spacing:0) {
                    ForEach(ideas.indices,id:\.self) { i in
                        idea(ideas[i]).containerRelativeFrame(.horizontal).id(i)
                    }
                }.scrollTargetLayout()
            }.scrollIndicators(.hidden)
                .scrollTargetBehavior(.paging).scrollPosition(id:$page)
                .onChange(of:ideas.count) { _,_ in page = index }
                // Observe the visible page in the vertical list, never the
                // off-screen buttons that SwiftUI prepares for the next swipe.
                .guideExposure(ideas[index],surface:.suggestion,enabled:store.activity.sharing,tab:.plans)
        }
    }
}
