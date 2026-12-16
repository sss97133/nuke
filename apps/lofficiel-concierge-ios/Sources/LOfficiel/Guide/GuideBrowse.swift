import SwiftUI
import MapKit

struct GuideSearch: View {
    @Environment(GuideStore.self) private var store
    @State private var live = IslandLive.shared
    @State private var search = ""
    @State private var reading: MagazineService.Issue?
    @State private var pin: IslandPin?
    var body: some View {
        let term = search.trimmingCharacters(in:.whitespacesAndNewlines)
        let matches = store.events.filter { e in
            term.isEmpty ? (e.isParty && !e.finished(store.now)):e.matches(term)
        }
        let places = term.isEmpty ? [] : live.pins.filter {
            $0.kind != .event && ($0.name + " " + ($0.area ?? "")).localizedStandardContains(term)
        }
        let issues = term.isEmpty ? [] : store.issues.filter {
            $0.searchCredit.localizedStandardContains(term)
        }
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                if !matches.isEmpty {
                    Eyebrow(term.isEmpty ? "Super Island" : "Programme").padding(.vertical,14)
                    ForEach(matches) { event in
                        NavigationLink { GuideDetail(id:event.id,nested:true) } label: {
                            HStack {
                                VStack(alignment:.leading,spacing:4) {
                                    Text(event.title).font(.didot(23,relativeTo:.title3))
                                    Text(IslandDay.label(event.day) + "  ·  " + event.listedStart + "  ·  " + event.place.name)
                                        .font(.footnote).foregroundStyle(.secondary)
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
    @State private var requests = RequestStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                HouseBar().padding(.top,5)
                HStack {
                    Text("My plans").font(.didot(44)).tracking(-1.7)
                    Spacer()
                    Button { store.sheet = .inbox } label: {
                        Label("Requests",systemImage:"tray").font(.subheadline.weight(.medium))
                    }.tint(.primary).buttonStyle(.glass)
                }.padding(.horizontal,21).padding(.vertical,23)
                if store.saved.isEmpty {
                    VStack(alignment:.leading,spacing:14) {
                        Text("Keep an idea for later.").font(.didot(28))
                        Text("Tap a bookmark in the guide to keep a date here. The desk’s replies are in Requests.")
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
                Divider().padding(.horizontal,21)
                Button { store.sheet = .consult } label: {
                    HStack {
                        VStack(alignment:.leading,spacing:6) {
                            Text("Ask for advice").font(.didot(25))
                            Text(store.currentStay?.caption ?? "Tell us about your stay").foregroundStyle(.secondary).font(.subheadline)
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
            }.padding(.bottom,18)
        }.background(Color.roomBackground)
            .refreshable { await store.refresh(force:true) }.task { await requests.refresh() }
    }

    private func savedEvent(_ event: GuideEvent,_ saved: SavedDate) -> some View {
        let request = requests.request(for:event.key)
        return VStack(alignment:.leading,spacing:0) {
            Eyebrow(IslandDay.label(event.day,"EEEE  d  MMMM")).padding(.horizontal,21).padding(.bottom,15)
            if let photo = event.image {
                Button { store.sheet = .event(event.id) } label: {
                    EditionPhoto(url:photo,contain:event.isParty).frame(height:212)
                }.buttonStyle(.plain).accessibilityLabel("Open " + event.title)
            }
            VStack(alignment:.leading,spacing:7) {
                HStack {
                    Text(event.when).font(.body.weight(.medium)).monospacedDigit()
                    Spacer()
                    Text("Saved").font(.subheadline)
                    SaveAction(event:event).padding(.trailing,-9)
                }
                if event.isParty {
                    Text("Festival hours. Set time unconfirmed.").font(.footnote).foregroundStyle(.secondary)
                }
                if saved.time != event.when {
                    Text("Time changed from \(saved.time)").foregroundStyle(Color.roomRed).font(.footnote)
                }
                Button { store.sheet = .event(event.id) } label: {
                    Text(event.title).font(.didot(33)).tracking(-1)
                }.buttonStyle(.plain)
                Text(event.place.name + " · " + event.place.area).font(.body).foregroundStyle(.secondary)
                Divider().padding(.vertical,9)
                if let request {
                    Button { store.sheet = .inbox } label: {
                        Label(RequestLadder.label(request.status) + " · View request",systemImage:"tray")
                    }.buttonStyle(.glass)
                    if let reply = request.houseReply { Text(reply).font(.subheadline) }
                } else if event.finished(store.now) { Text("Past event").font(.subheadline) }
                else {
                    Text("No reservation yet").font(.headline)
                    Text("Ask the desk about arrangements at \(event.place.name).").font(.subheadline).foregroundStyle(.secondary)
                    Button("View details and ask") { store.sheet = .event(event.id) }.buttonStyle(.glass).tint(.primary).padding(.top,8)
                }
            }.padding(.horizontal,21).padding(.top,8).padding(.bottom,31)
        }
    }
}
