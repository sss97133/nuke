import SwiftUI

enum GuideTab: Hashable { case guide, map, magazine, plans }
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
enum GuideSheet: Identifiable {
    case calendar, search, consult, evening, operations, inbox, shelf, pulse, today, preferences
    case event(String, GuideSurface = .guide), place(IslandPin)
    var id: String {
        switch self {
        case .calendar: "calendar"
        case .search: "search"
        case .consult: "consult"
        case .evening: "evening"
        case .today: "today"
        case .pulse: "pulse"
        case .operations: "island"
        case .inbox: "inbox"
        case .shelf: "shelf"
        case .preferences: "preferences"
        case let .event(id,_): "event/" + id
        case let .place(pin): "place/" + pin.id
        }
    }
}

struct SavedDate: Identifiable, Codable {
    let id, title, venue, day, time: String
    init(_ event: GuideEvent) {
        id = event.id; title = event.title; venue = event.place.name
        day = event.day; time = event.when
    }
}

@Observable @MainActor
final class GuideStore {
    let activity: GuideActivity
    var tab = GuideTab.guide
    var sheet: GuideSheet?
    var day = IslandDay.key(.now)
    var area = ""
    private(set) var eveningOnly = false
    private(set) var view = GuestView.following
    var directoryPin: IslandPin?
    var mapFocus: String?
    var compact = false
    var now = Date()
    private(set) var edition: IslandEdition?
    private(set) var events: [GuideEvent] = []
    private var byDay: [String:[GuideEvent]] = [:]
    private(set) var saved: [SavedDate] = []
    private(set) var brief: GuideBrief?
    private(set) var checkedOnline = false
    var issues: [MagazineService.Issue] = []
    var shelfError = false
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
    var hero: URL? {
        guard let edition else { return nil }
        return dayEvents.contains { $0.place.id == "toiny" } ? edition.cover : edition.bay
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
        case "search": sheet = .search
        case "detail": if let focus { sheet = .event(focus.id) }
        default: break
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
        sheet = nil
        tab = .map
    }
    func event(_ id: String) -> GuideEvent? { events.first { $0.id == id } }
    func hasSaved(_ id: String) -> Bool { saved.contains { $0.id == id } }
    func removeSaved(_ id: String, surface:GuideSurface = .plans) {
        if hasSaved(id), let item = event(id) { observe(.remove,item,at:surface) }
        saved.removeAll { $0.id == id }
        saveChoices()
    }
    func toggle(_ event: GuideEvent, surface:GuideSurface = .detail) {
        if hasSaved(event.id) { removeSaved(event.id,surface:surface) }
        else {
            observe(.save,event,at:surface)
            saved.append(SavedDate(event))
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
    func apply(_ value: GuideBrief?) {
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
        if let stay = currentStay, stay.from <= event.day && event.day <= stay.through { return stay }
        let start = max(today,event.day)
        var value = suggestedBrief
        value.from = start
        value.through = IslandDay.shift(start,6)
        value.area = ""
        value.period = "any"
        return value
    }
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
        _ = await (edition,shelf,inquiries,calendars)
    }

    private func refreshEdition() async {
        guard let url = URL(string:MagazineService.webBase + "/api/island/guide") else { return }
        do {
            let (bytes, response) = try await URLSession.shared.data(for: URLRequest(url:url, timeoutInterval:10))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { checkedOnline = false; return }
            let document = try IslandEdition.decode(bytes)
            guard document.revision > (edition?.revision ?? 0) || document == edition else {
                checkedOnline = false
                return
            }
            install(document)
            checkedOnline = true
            IslandCache.write(Self.editionKey,bytes)
        } catch { checkedOnline = false }
    }

    func fetchShelf() async {
        do {
            let shelf = try await MagazineService.issues()
            if !shelf.isEmpty {
                issues = shelf
                if let raw = try? JSONEncoder().encode(shelf) { IslandCache.write(Self.shelfKey, raw) }
            }
            shelfError = shelf.isEmpty
        } catch { shelfError = true }
    }
}
