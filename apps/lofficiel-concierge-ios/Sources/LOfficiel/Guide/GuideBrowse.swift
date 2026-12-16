import SwiftUI
import MapKit

struct GuideSearch: View {
    @Environment(GuideStore.self) private var store
    @State private var live = IslandLive.shared
    @State private var search = ""
    @State private var reading: MagazineService.Issue?
    @State private var pin: IslandPin?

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
        let matches = searchResults(term)
        let places = term.isEmpty ? [] : live.pins.filter {
            $0.kind != .event && ($0.name + " " + ($0.area ?? "")).localizedStandardContains(term)
        }
        let issues = term.isEmpty ? [] : store.issues.filter {
            $0.searchCredit.localizedStandardContains(term)
        }
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                if !matches.isEmpty {
                    Eyebrow(term.isEmpty ? "Coming up on the island" : "Programme").padding(.vertical,14)
                    ForEach(matches) { event in
                        NavigationLink { GuideDetail(id:event.id,nested:true,source:.search) } label: {
                            HStack {
                                VStack(alignment:.leading,spacing:4) {
                                    Text(event.title).font(.didot(23,relativeTo:.title3))
                                    let when = event.hasBarryPortrait ? "Doors at midnight" : event.programme.start == nil ? "Time to confirm" : event.listedStart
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
                    Eyebrow("Places").padding(.vertical,14)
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
                if matches.isEmpty && issues.isEmpty && places.isEmpty {
                    if term.isEmpty { Text("Search the programme, places or issues.").foregroundStyle(.secondary) }
                    else { ContentUnavailableView.search(text:term) }
                }
            }.padding(.horizontal,21)
        }.background(Color.roomBackground).searchable(text:$search,placement:.navigationBarDrawer(displayMode:.always),prompt:"Artist, venue, date or issue")
            .navigationTitle("Search").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) {
                Button("Close",systemImage:"xmark") { store.sheet = nil }
                    .labelStyle(.iconOnly).accessibilityIdentifier("search.close")
            } }
            .fullScreenCover(item:$reading) { ReaderView(issue:$0) }
            .sheet(item:$pin) { value in UnitDossier(pin:value,onShowOnMap:{ chosen in
                pin = nil; store.directoryPin = chosen; store.tab = .map; store.sheet = nil
            }) }
            .task { if live.pins.isEmpty { live.loadCached(); await live.refreshPins() } }
    }
}

struct GuideLibrary: View {
    @Environment(GuideStore.self) private var store
    @State private var reading: MagazineService.Issue?
    @State private var current: String?
    private var issues: [MagazineService.Issue] { store.issues.filter { $0.publisher == "lofficiel_stbarth" } }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                HouseBar(library:true).padding(.top,5)
                if let lead = issues.first {
                    if store.shelfError {
                        HStack {
                            Text("Showing the saved catalogue").foregroundStyle(.secondary)
                            Spacer()
                            Button("Try again") { Task { await store.fetchShelf() } }
                        }.font(.footnote).padding(.horizontal,21).padding(.top,14)
                    }
                    let covers = issues.filter { $0.storyCanon == lead.storyCanon }
                    let others = issues.filter { $0.storyCanon != lead.storyCanon }
                    HStack(alignment:.firstTextBaseline) {
                        Text(lead.issueNumber.map { "Issue " + $0.replacingOccurrences(of:"#",with:"") } ?? lead.brandName)
                            .font(.didot(39)).tracking(-1.1)
                        Spacer()
                        Eyebrow([lead.season,lead.year.map(String.init)].compactMap{$0}.joined(separator:" "),color:.secondary)
                    }.padding(.horizontal,20).padding(.top,26).padding(.bottom,19)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment:.top,spacing:10) {
                            ForEach(covers) { issue in
                                Button { reading = issue } label: {
                                    VStack(alignment:.leading,spacing:12) {
                                        cover(issue)
                                        HStack {
                                            CoverCaption(issue:issue,lead:true)
                                            Spacer()
                                            Image(systemName:"arrow.up.right")
                                        }
                                    }.containerRelativeFrame(.horizontal) { w,_ in min(420,w * 0.91) }
                                }.buttonStyle(.plain).accessibilityIdentifier("issue."+issue.slug)
                            }
                        }.scrollTargetLayout()
                    }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
                        .contentMargins(.horizontal,21,for:.scrollContent)
                    HStack {
                        Text("Other issues").font(.subheadline.weight(.medium))
                        Spacer()
                        Button("All titles") { store.sheet = .shelf }.font(.subheadline.weight(.medium))
                    }.padding(.horizontal,21).padding(.top,24).padding(.bottom,14)
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:148),spacing:12)],alignment:.leading,spacing:24) {
                        ForEach(others) { issue in
                            Button { reading = issue } label: {
                                VStack(alignment:.leading,spacing:7) {
                                    cover(issue)
                                    CoverCaption(issue:issue)
                                }
                            }.buttonStyle(.plain).accessibilityIdentifier("issue."+issue.slug)
                        }
                    }.padding(.horizontal,21)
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
            }.padding(.bottom,24)
        }.background(Color.roomBackground)
            .refreshable { await store.fetchShelf() }
            .fullScreenCover(item:$reading) { ReaderView(issue:$0) }
    }
    private func cover(_ issue: MagazineService.Issue) -> some View {
        Color.roomInk.opacity(0.06).aspectRatio(0.75,contentMode:.fit)
            .overlay {
                CachedAsyncImage(url:issue.coverURL) { image in
                    image.resizable().scaledToFit().frame(maxHeight:.infinity,alignment:.bottom)
                } placeholder: { Image(systemName:"book").foregroundStyle(.secondary) }
            }
    }
}

struct GuidePlans: View {
    @Environment(GuideStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @State private var requests = RequestStore.shared

    private var heading: some View {
        Text("My plans").font(.didot(44)).tracking(-1.7)
            .accessibilityAddTraits(.isHeader)
    }

    private var preferences: some View {
        Button { store.sheet = .preferences } label: {
            Label(store.activity.learning ? "Your guide" : "Personalise",systemImage:"slider.horizontal.3")
                .font(.subheadline.weight(.medium)).frame(minHeight:32)
        }.buttonStyle(.glass).tint(.primary)
            .accessibilityIdentifier("plans.preferences")
            .accessibilityHint("Choose personal picks and whether to share activity with the editors.")
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                HouseBar(plans:true).padding(.top,5)
                ViewThatFits(in:.horizontal) {
                    HStack { heading.fixedSize(); Spacer(minLength:12); preferences.fixedSize() }
                    VStack(alignment:.leading,spacing:12) { heading; preferences }
                }.padding(.horizontal,21).padding(.vertical,23)
                if store.saved.isEmpty {
                    VStack(alignment:.leading,spacing:14) {
                        Text("Keep an idea for later.").font(.didot(28))
                        Text("Tap a bookmark to keep the date, the place and the details together. Saving doesn’t reserve a place.")
                            .foregroundStyle(.secondary)
                        Button("Explore the guide") { store.tab = .guide }.buttonStyle(.glass)
                    }.padding(.horizontal,21).padding(.bottom,26)
                } else {
                    ForEach(store.saved) { saved in
                        if let event = store.event(saved.id) { savedEvent(event,saved) }
                        else {
                            VStack(alignment:.leading,spacing:9) {
                                Text(saved.title).font(.title2)
                                Text(IslandDay.label(saved.day) + " · No longer listed. Check with the desk.")
                                Button("Remove bookmark") { store.removeSaved(saved.id) }
                            }.padding(21)
                        }
                    }
                }
                if !store.saved.isEmpty {
                    Text(requests.requests.isEmpty ? "Saving an idea doesn’t reserve a place." : "Check the inbox for replies to your requests.")
                        .font(.footnote).foregroundStyle(Color.roomInkSoft).padding(.horizontal,21).padding(.bottom,14)
                }
                if let picks = store.planIdeas {
                    Divider().padding(.horizontal,21)
                    PlanIdeas(from:picks.from,ideas:picks.ideas)
                        .id(picks.from.id).padding(.horizontal,21).padding(.top,16).padding(.bottom,9)
                }
                Divider().padding(.horizontal,21)
                Button { store.sheet = .consult } label: {
                    HStack {
                        VStack(alignment:.leading,spacing:6) {
                            Text("Plan a stay").font(.didot(25))
                            Text(store.currentStay?.caption ?? "Find ideas for your dates").foregroundStyle(.secondary).font(.subheadline)
                        }
                        Spacer()
                        Image(systemName:"arrow.up.right")
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).padding(21).accessibilityIdentifier("plans.consult")
                Divider().padding(.horizontal,21)
                Button { store.sheet = .operations } label: {
                    HStack {
                        Label("Island data & availability",systemImage:"globe.americas")
                        Spacer()
                        Image(systemName:"chevron.right")
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).padding(21).accessibilityIdentifier("guide.operations")
            }.padding(.bottom,22)
        }.safeAreaInset(edge:.top,spacing:0) {
            Color.clear.frame(height:1).background(.regularMaterial,ignoresSafeAreaEdges:.top)
        }.background(Color.roomBackground)
            .refreshable { await store.refresh(force:true) }.task { await requests.refresh() }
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
            }.padding(.horizontal,21).padding(.bottom,poster == nil ? 15:8)
            if let portrait = poster {
                Button { store.sheet = .event(event.id,.plans) } label: {
                    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:12)) : AnyLayout(HStackLayout(spacing:16))
                    layout {
                        BarryPortrait(image:portrait).frame(width:106).clipShape(.rect(cornerRadius:7))
                        VStack(alignment:.leading,spacing:5) {
                            Text(event.title).font(.didot(34,relativeTo:.title)).tracking(-1)
                            Text(event.place.name + " · " + event.place.area + " ↗").font(.subheadline.weight(.medium))
                            Text("Doors from midnight").font(.subheadline)
                            Text("Set time unconfirmed").font(.subheadline)
                            Text(BarryPortrait.credit).font(.caption2).foregroundStyle(.secondary).padding(.top,3)
                        }.fixedSize(horizontal:false,vertical:true)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,21).contentShape(Rectangle())
                }.buttonStyle(.plain).multilineTextAlignment(.leading)
                    .accessibilityLabel("Open " + event.title + " at " + event.place.name + ". Doors from midnight. Set time unconfirmed. " + BarryPortrait.credit)
            } else if let photo = event.image {
                Button { store.sheet = .event(event.id,.plans) } label: {
                    EditionPhoto(url:photo,contain:event.isParty).frame(height:212)
                }.buttonStyle(.plain).accessibilityLabel("Open " + event.title)
            }
            VStack(alignment:.leading,spacing:7) {
                if poster == nil {
                    HStack {
                        Text(event.when).font(.body.weight(.medium)).monospacedDigit()
                        Spacer()
                        Text("Saved").font(.subheadline)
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
                    Button { store.sheet = .event(event.id,.plans) } label: {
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
                    Button { store.sheet = .event(event.id,.plans) } label: {
                        Label("View details",systemImage:"arrow.up.right").font(.subheadline.weight(.medium))
                            .frame(minHeight:33)
                    }.buttonStyle(.glass).tint(.primary).padding(.top,5)
                }
            }.padding(.horizontal,21).padding(.top,8).padding(.bottom,poster == nil ? 31:14)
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
        Button { store.sheet = .event(event.id,.suggestion) } label: {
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
