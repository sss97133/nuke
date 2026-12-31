import SwiftUI

enum GuideTab: String, Hashable {
    case guide, map, magazine, plans
    var title: String { rawValue.capitalized }
}
enum GuestView: String, CaseIterable {
    case following, here, planning
    var title: String {
        switch self {
        case .following: "Just looking"
        case .here: "I’m here"
        case .planning: "Planning a stay"
        }
    }
}
// Following a story always pushes on the current edition. Only temporary
// choices and tools interrupt it. Returning never reconstructs the root tab.
enum GuidePage: Hashable {
    case search, pulse
    case event(String, GuideSurface = .guide)
    case browse(IslandKind)
    case place(IslandPlace)
    case tables, yachts, cars
    /// The pieces the guest has saved, and what they come to.
    case collection
    /// Free villas for a stay: the guest's own, or one around a place.
    case villas(VillaStay)
    case yacht(IslandVessel)
    /// A rental car and the first day of the week it is wanted.
    case car(IslandCar,String)
}
enum GuideSheet: Identifiable {
    case calendar, consult, evening, inbox, shelf, today, preferences
    case place(IslandPin,night:String? = nil)
    var id: String {
        switch self {
        case .calendar: "calendar"
        case .consult: "consult"
        case .evening: "evening"
        case .today: "today"
        case .inbox: "inbox"
        case .shelf: "shelf"
        case .preferences: "preferences"
        case let .place(pin,night): "place/" + pin.id + "/" + (night ?? "")
        }
    }
}

struct SavedDate: Identifiable, Codable {
    let id, title, venue, day, time: String
    // Older bookmarks have no party. Never store a computed or quoted price.
    var people: Int?
    init(_ event: GuideEvent, people: Int? = nil) {
        self.people = people
        id = event.id; title = event.title; venue = event.place.name
        day = event.day; time = event.when
    }
}

@Observable @MainActor
final class GuideStore {
    let activity: GuideActivity
    var tab = GuideTab.guide
    var path: [GuidePage] = []
    var sheet: GuideSheet?
    var readingPhoto = false
    var showsTab: Bool { path.isEmpty && sheet == nil && !readingPhoto }

    /// Counts each time the guide goes to a page or a tab. A sheet or a reader lying over it closes then.
    private(set) var moves = 0

    func follow(_ page: GuidePage) {
        sheet = nil; moves += 1
        guard path.last != page else { return }
        path.append(page)
    }

    func returnTo(_ target:GuideTab) {
        sheet = nil; moves += 1
        path.removeAll()
        tab = target
    }

    /// One of our own pages on the web, opened in the app: from Safari's banner or a friend's link.
    /// An address this version doesn't know leaves the guest where they were.
    func arrive(_ url:URL) async {
        guard let link = SharedPage.Address(url) else { return }
        let live = IslandLive.shared
        live.loadCached()
        // An answer that comes late doesn't take the guest away from what they have opened since.
        let (pages,over,at) = (path,sheet?.id,tab)
        var waited: Bool { path == pages && sheet?.id == over && tab == at }
        switch link {
        case .villa(let id,let night):
            if live.pins.isEmpty { await live.refreshPins() }
            guard waited, let pin = live.pins.first(where:{ $0.id == id }) else { return }
            returnTo(.guide)
            sheet = .place(pin,night:night)
        case .place(let id):
            // The first launch has no list of its own yet.
            if !live.places.contains(where:{ $0.place_id == id }) { await live.refreshPlaces() }
            guard waited, let place = live.places.first(where:{ $0.place_id == id }) else { return }
            returnTo(.guide)
            follow(.place(place))
        case .yacht(let id):
            guard let vessel = await live.vessel(id), waited else { return }
            returnTo(.guide)
            follow(.yacht(vessel))
        case .event(let id):
            if event(id) == nil { await refresh() }
            guard waited, let event = event(id) else { return }
            select(event.day)
            returnTo(.guide)
            follow(.event(id))
        }
    }
    var day = IslandDay.key(.now)
    var area = ""
    private(set) var eveningOnly = false
    private(set) var view = GuestView.following
    var directoryPin: IslandPin?
    /// A yacht to go to when the map next shows.
    var yachtFocus: IslandVessel?
    var directoryPlace: IslandPlace?
    /// The map shows this kind of place in place of the day's events.
    var mapKind: IslandKind?
    let villaStay = VillaStay()
    var mapFocus: String?
    var now = Date()
    private(set) var edition: IslandEdition?
    private(set) var events: [GuideEvent] = []
    private var byDay: [String:[GuideEvent]] = [:]
    private(set) var saved: [SavedDate] = []
    private var draftGuests: [String:Int] = [:]
    private(set) var brief: GuideBrief?
    private(set) var checkedOnline = false
    var issues: [MagazineService.Issue] = []
    var shelfError = false
    private(set) var shelfChecked = false
    private var updating = false
    private var lastAttempt: Date?
    private var followsToday = true
    private let defaults: UserDefaults
    private static let saveKey = "sbh.guide.choices.v1"
    private static let viewKey = "sbh.guide.view.v1"
    private static let planningKey = "sbh.guide.planning.v1"
    private static let briefKey = "sbh.guide.brief.v1"
    private static let editionKey = "sbh.guide.edition.v1"
    private static let shelfKey = "sbh.guide.library.v1"
    #if DEBUG
    static var testing: Bool { ProcessInfo.processInfo.environment["LOFFICIEL_GUIDE_TEST"] == "1" }
    #endif
    var today: String { IslandDay.key(now) }
    var time: String {
        let parts = IslandDay.calendar.dateComponents([.hour,.minute],from:now)
        return String(format:"%02d:%02d",parts.hour ?? 0,parts.minute ?? 0)
    }
    private var periodEvents: [GuideEvent] {
        let previous = day == today ? (byDay[IslandDay.shift(day,-1)] ?? []).filter { $0.phase(now) == .inWindow } : []
        return (previous + (byDay[day] ?? [])).filter { !eveningOnly || $0.eveningStart }
    }
    var areas: [String] { Array(Set(IslandArea.map.map(\.name) + (edition?.places.map(\.area) ?? []))).sorted() }
    var unfilteredVisible: [GuideEvent] { GuideTimeline(periodEvents,day:day,now:now).visible }
    var dayEvents: [GuideEvent] {
        periodEvents.filter { area.isEmpty || $0.place.area == area }
    }
    var biggestNames: [GuideEvent] {
        guard day == today, !eveningOnly, area.isEmpty else { return [] }
        return GuideEvent.biggest(events,after:day,now:now)
    }
    var timeline: GuideTimeline { GuideTimeline(dayEvents,day:day,now:now) }
    var mapEvents: [GuideEvent] {
        guard day == today else { return dayEvents }
        return dayEvents.filter { (!$0.finished(now) && !$0.daytimeToCheck(now)) || $0.id == mapFocus }
    }
    var firstUpcoming: String? { events.first { $0.day > day && (area.isEmpty || $0.place.area == area) && (!eveningOnly || $0.eveningStart) }?.day }
    var dayTitle: String {
        if day == today && !eveningOnly && view != .planning && !["12-25","12-31","01-01"].contains(String(day.suffix(5))) {
            return time >= "17:00" ? "St Barth now" : "Today in St Barth"
        }
        guard eveningOnly else { return IslandDay.title(day) }
        if day.suffix(5) == "12-31" { return "New Year’s Eve" }
        return day == today ? "Tonight in St Barth" : IslandDay.label(day,"EEEE") + " night"
    }
    func changePeriod() {
        eveningOnly.toggle()
        mapFocus = nil
        if !areas.contains(area) { area = "" }
    }
    var photograph: GuideFolio.Photograph? {
        GuideFolio.bundled?.photograph(on:day, evening:eveningOnly, now:now)
    }
    var hero: URL? {
        guard let photo = photograph else { return edition?.bay }
        return MagazineService.pageURL(slug:photo.story.slug,page:photo.page)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        activity = GuideActivity(defaults:defaults)
        if let raw = defaults.data(forKey: Self.saveKey),
           let values = try? JSONDecoder().decode([SavedDate].self, from: raw) { saved = values }
        if let raw = defaults.data(forKey: Self.briefKey),
           let b = try? JSONDecoder().decode(GuideBrief.self,from:raw) { brief = b }
        view = GuestView(rawValue:defaults.string(forKey:Self.viewKey) ?? "") ?? .following
        if view == .planning {
            if let date = planningDate { select(date) }
            else { view = .following }
        }
        if let resource = Bundle.main.url(forResource: "IslandEdition", withExtension:"json"),
           let contents = try? Data(contentsOf: resource),
           let bundled = try? IslandEdition.decode(contents) { install(bundled) }
        if let (bytes, _) = IslandCache.read(Self.editionKey), let recent = try? IslandEdition.decode(bytes) {
            install(recent)
        }
        if let (raw, _) = IslandCache.read(Self.shelfKey),
           let cached = try? JSONDecoder().decode([MagazineService.Issue].self, from: raw) {
            issues = cached
            shelfChecked = true
        } else if let url = Bundle.main.url(forResource: "StBarthLibrary", withExtension: "json"),
                  let raw = try? Data(contentsOf: url),
                  let catalogue = try? JSONDecoder().decode([MagazineService.Issue].self, from: raw) {
            issues = catalogue
        }
        #if DEBUG
        if Self.testing {
            saved = []
            brief = nil
            let env = ProcessInfo.processInfo.environment
            view = GuestView(rawValue:env["LOFFICIEL_GUIDE_VIEW"] ?? "") ?? .following
            now = IslandDay.clock(env["LOFFICIEL_GUIDE_TODAY"] ?? "2026-12-15",env["LOFFICIEL_GUIDE_TIME"] ?? "12:00") ?? IslandDay.clock("2026-12-15","12:00")!
            day = IslandDay.key(now)
            eveningOnly = env["LOFFICIEL_GUIDE_EVENING"] == "1"
        }
        if let forced = ProcessInfo.processInfo.environment["LOFFICIEL_GUIDE_DATE"], IslandDay.date(forced) != nil {
            select(forced)
        }
        let environment = ProcessInfo.processInfo.environment
        let focus = environment["LOFFICIEL_GUIDE_EVENT"].flatMap { event($0) }
        switch environment["LOFFICIEL_DEBUG_SCREEN"] {
        case "map":
            tab = .map
            if let focus { showMap(focus) }
        case "magazine": tab = .magazine
        case "plans": tab = .plans
        case "consult": sheet = .consult
        case "calendar": sheet = .calendar
        case "privacy": sheet = .preferences
        case "search": follow(.search)
        case "tables": follow(.tables)
        case "villas": follow(.villas(villaStay))
        case "yachts": follow(.yachts)
        case "cars": follow(.cars)
        case "collection": tab = .plans; follow(.collection)
        case "shopping": follow(.browse(.shop))
        case "detail": if let focus { follow(.event(focus.id)) }
        default: break
        }
        // A villa's own page, once its pin is read.
        if let unit = environment["LOFFICIEL_DEBUG_UNIT"] {
            Task {
                IslandLive.shared.loadCached()
                if IslandLive.shared.pins.isEmpty { await IslandLive.shared.refreshPins() }
                if let pin = IslandLive.shared.pins.first(where:{ $0.id == unit }) { sheet = .place(pin) }
            }
        }
        // A friend's link that comes while the app is open: "<seconds> <address>".
        if let link = environment["LOFFICIEL_DEBUG_LINK"]?.split(separator:" "), link.count == 2,
           let wait = Double(link[0]), let url = URL(string:String(link[1])) {
            Task { try? await Task.sleep(for:.seconds(wait)); await arrive(url) }
        }
        #endif
    }

    func install(_ newer: IslandEdition) {
        guard newer.revision > (edition?.revision ?? 0) else { return }
        events = newer.occurrences
        byDay = Dictionary(grouping:events,by:\.day)
        edition = newer
        if !areas.contains(area) { area = "" }
        if let mapFocus, event(mapFocus) == nil { self.mapFocus = nil }
    }

    private var planningDate: String? {
        if let date = defaults.string(forKey:Self.planningKey), IslandDay.date(date) != nil, date >= today { return date }
        return currentStay?.from
    }
    private func rememberView() {
        #if DEBUG
        if Self.testing { return }
        #endif
        defaults.set(view.rawValue,forKey:Self.viewKey)
        if view == .planning && day >= today { defaults.set(day,forKey:Self.planningKey) }
    }
    func setView(_ choice: GuestView) {
        let previousDay = day
        view = choice
        area = ""
        eveningOnly = false
        if choice == .planning {
            select(previousDay > today ? previousDay : planningDate ?? today)
            sheet = .calendar
        } else { select(today) }
        rememberView()
    }

    func select(_ date: String) {
        guard IslandDay.date(date) != nil else { return }
        directoryPin = nil
        mapKind = nil
        day = date
        followsToday = date == IslandDay.key(now)
        mapFocus = nil
        if view == .planning { rememberView() }
        if !areas.contains(area) { area = "" }
    }
    func updateClock(_ time: Date) {
        #if DEBUG
        if Self.testing { return }
        #endif
        now = time
        activity.expire(at:time)
        if followsToday, day != IslandDay.key(time) { select(IslandDay.key(time)) }
        if !areas.contains(area) { area = "" }
    }
    func showMap(_ event: GuideEvent) {
        if !event.eveningStart { eveningOnly = false }
        select(event.day)
        if area != event.place.area { area = "" }
        mapFocus = event.id
        returnTo(.map)
    }
    func event(_ id: String) -> GuideEvent? { events.first { $0.id == id } }
    func hasSaved(_ id: String) -> Bool { saved.contains { $0.id == id } }
    // The quantity belongs to one occurrence. Unbookmarked edits live only
    // for this visit. A saved plan can be reopened against the latest menu.
    func estimate(for event:GuideEvent) -> PartyPrice? {
        guard let people = draftGuests[event.id] ?? saved.first(where:{ $0.id == event.id })?.people else { return nil }
        return PartyPrice.estimate(event,people:people)
    }
    func adjustGuests(_ people:Int, for event:GuideEvent) {
        guard PartyPrice.estimate(event,people:people) != nil else { return }
        if let index = saved.firstIndex(where:{ $0.id == event.id }) {
            saved[index].people = people
            saveChoices()
        } else {
            draftGuests[event.id] = people
        }
    }
    func removeSaved(_ id: String, surface:GuideSurface = .plans) {
        draftGuests[id] = nil
        if hasSaved(id), let item = event(id) { observe(.remove,item,at:surface) }
        saved.removeAll { $0.id == id }
        saveChoices()
    }
    func toggle(_ event: GuideEvent, surface:GuideSurface = .detail, people:Int? = nil) {
        if hasSaved(event.id) { removeSaved(event.id,surface:surface) }
        else {
            observe(.save,event,at:surface)
            let count = (people ?? draftGuests[event.id]).flatMap { PartyPrice.estimate(event,people:$0)?.people }
            draftGuests[event.id] = nil
            saved.append(SavedDate(event,people:count))
            saved.sort { ($0.day, $0.time) < ($1.day, $1.time) }
            saveChoices()
        }
        Haptics.select()
    }

    private func saveChoices() {
        #if DEBUG
        if Self.testing { return }
        #endif
        defaults.set(try? JSONEncoder().encode(saved),forKey:Self.saveKey)
    }
    func applyTemporaryParty(_ value: GuideBrief, previous:Int) {
        guard value.people != previous else { return }
        // Clearing an unsaved estimate for this outing leaves other days
        // and any party already attached to a saved plan intact.
        for event in events where event.day == value.from {
            draftGuests[event.id] = nil
        }
    }
    func apply(_ value: GuideBrief?) {
        if value == nil || value?.people != suggestedBrief.people { draftGuests.removeAll() }
        brief = value
        if view == .planning, let value, value.from >= today { select(value.from) }
        #if DEBUG
        if Self.testing { return }
        #endif
        if let value { defaults.set(try? JSONEncoder().encode(value), forKey:Self.briefKey) }
        else { defaults.removeObject(forKey:Self.briefKey) }
    }
    // Reopening a saved stay should never substitute the week currently
    // on screen. Browsing one evening is a separate, temporary consultation.
    var currentStay: GuideBrief? { brief?.remaining(on:today) }
    var suggestedBrief: GuideBrief {
        let start = max(day,today)
        return currentStay ?? GuideBrief(from:start,through:IslandDay.shift(start,6),people:2,area:area)
    }
    var eveningBrief: GuideBrief { suggestedBrief.evening(max(day,today),area:area) }
    var consultation: GuideSheet {
        if eveningOnly && day >= today { return .evening }
        return view == .here && day == today ? .today : .consult
    }
    var dayBrief: GuideBrief {
        var value = suggestedBrief
        value.from = today; value.through = today
        value.period = "any"; value.area = area
        return value
    }
    func briefForEvent(_ event: GuideEvent) -> GuideBrief {
        var value = suggestedBrief
        if let count = estimate(for:event)?.people { value.people = count }
        if let stay = currentStay, stay.from <= event.day && event.day <= stay.through { return value }
        let start = max(today,event.day)
        value.from = start
        value.through = IslandDay.shift(start,6)
        value.area = ""
        value.period = "any"
        return value
    }
    /// False after a round that couldn't reach the island, and the next one then comes soon.
    @ObservationIgnored private(set) var reached = true
    func refresh(force: Bool = false) async {
        #if DEBUG
        if Self.testing { return }
        #endif
        guard !updating, force || lastAttempt.map({ Date().timeIntervalSince($0) > 240 }) ?? true else { return }
        updating = true
        defer { updating = false }
        lastAttempt = .now
        async let edition: Void = refreshEdition()
        async let shelf: Void = fetchShelf()
        async let inquiries: Void = RequestStore.shared.refresh()
        async let calendars: Void = IslandLive.shared.refreshVenues()
        async let places: Void = IslandLive.shared.refreshPlaces()
        _ = await (edition,shelf,inquiries,calendars,places)
        if !reached { lastAttempt = nil }
    }

    private func refreshEdition() async {
        guard let url = URL(string:MagazineService.webBase + "/api/island/guide") else { return }
        do {
            let (bytes, response) = try await Net.read(url)
            reached = true
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { checkedOnline = false; return }
            let document = try IslandEdition.decode(bytes)
            guard document.revision > (edition?.revision ?? 0) || document == edition else {
                checkedOnline = false
                return
            }
            install(document)
            checkedOnline = true
            IslandCache.write(Self.editionKey,bytes)
        } catch {
            checkedOnline = false
            if error is URLError { reached = false }
        }
    }

    func fetchShelf() async {
        do {
            let shelf = try await MagazineService.issues()
            try Task.checkCancellation()
            issues = shelf
            shelfChecked = true
            if let raw = try? JSONEncoder().encode(shelf) { IslandCache.write(Self.shelfKey, raw) }
            shelfError = shelf.isEmpty
        } catch { if !Task.isCancelled { shelfError = true } }
    }
}
