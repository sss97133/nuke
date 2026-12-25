import Foundation

// Compile with GuideProgramme, ReaderTaste, IslandPlanning and RequestState.
@main struct ReaderActivityChecks {
    static func main() throws {
        let data = try Data(contentsOf:URL(fileURLWithPath:"Resources/IslandEdition.json"))
        let edition = try IslandEdition.decode(data)
        let rows = edition.occurrences
        let now = IslandDay.clock("2026-12-15","20:42")!
        func item(_ name:String,_ day:String = "2026-12-15") -> GuideEvent { rows.first { $0.id == name+"@"+day }! }
        let piano = item("piano"), beef = item("beefbar"), roof = item("barry-dinner"), zuma = item("zuma")
        let guy = item("barry-guy-gerber","2026-12-26"), reported = item("petite-ruckus","2027-01-01")
        var taste = ReaderTaste()
        func pick(_ rows:[GuideEvent],_ time:Date = now,_ saved:Set<String> = [],_ brief:GuideBrief? = nil) -> String? {
            taste.suggestion(in:rows,saved:saved,brief:brief,now:time)?.event.id
        }
        let track = guy.musicLink!
        precondition(rows.compactMap(\.musicLink) == [track])
        precondition(guy.linkAction(track) == .musicLink)
        precondition(guy.linkAction(guy.programme.more!.first { $0.host == "ra.co" }!) == .source)
        precondition(guy.linkAction(guy.programme.more!.first { $0.host == "www.barrysbh.com" }!) == .venue)
        precondition(guy.linkAction(guy.programme.artwork!) == .source)
        precondition(reported.linkAction(reported.programme.source) == .source)
        precondition(reported.linkAction(reported.serviceLink!) == .tables)
        let pablo = item("pablo-villanova","2026-12-26")
        precondition(pablo.place.mapSource != nil && pablo.locationReference == nil)
        for event in rows {
            guard let url = event.place.mapSource else { continue }
            let cited = url == event.programme.source || event.programme.more?.contains(url) == true
            precondition((event.locationReference == nil) == cited)
            let direct = ["nikki","toiny","bonito","beefbar","pres","zuma","museum","tropical","casa-coloniale","cine-ajoe","space"]
            let expected:GuideAction = cited && direct.contains(event.place.id) ? .venue : .source
            precondition(event.linkAction(url) == (event.place.usesOpenStreetMap ? .map : expected))
        }
        let searches = rows.filter { $0.place.id == "guanahani" && $0.serviceLink != nil }
        precondition(searches.map(\.day).sorted() == ["2026-12-23","2026-12-24","2027-01-01"])
        for search in searches {
            let link = search.serviceLink!
            precondition(search.linkAction(link) == .tables)
            precondition(link.absoluteString.contains("date=" + search.day + "&lang=en"))
            precondition(search.linkAction(track) == nil)
            precondition(search.linkAction(reported.serviceLink!) == nil)
        }
        taste.accept(.musicLink,beef,now:now)
        precondition(taste.notes.isEmpty)
        taste.accept(.source,guy,now:now)
        precondition(taste.notes.isEmpty)
        for _ in 0..<4 { taste.accept(.musicLink,guy,now:now) }
        precondition(taste.notes.count == 1 && pick([piano,beef]) == nil)
        taste = ReaderTaste()
        taste.accept(.seen,beef,now:now)
        precondition(taste.notes.isEmpty)
        for _ in 0..<4 { taste.accept(.open,beef,now:now) }
        precondition(taste.notes.count == 1 && pick([piano]) == nil)
        taste.accept(.open,zuma,now:now)
        precondition(pick([piano]) == piano.id)
        taste.accept(.less,piano,now:now)
        precondition(pick([piano]) == nil && pick([roof]) == roof.id)
        taste.accept(.undo,piano,now:now)
        precondition(pick([piano]) == piano.id)
        taste = ReaderTaste()
        taste.accept(.save,beef,now:now)
        precondition(pick([beef]) == nil && pick([piano]) == piano.id)
        precondition(pick([piano],now,[piano.id]) == nil)
        precondition(pick([reported,guy,item("bonito")]) == nil)
        let late = IslandDay.clock("2026-12-15","23:26")!
        precondition(pick([zuma,roof,piano],late) == piano.id)
        let after = IslandDay.clock("2026-12-16","00:37")!
        precondition(pick([roof,piano],after) == piano.id)
        let wrongArea = GuideBrief(from:beef.day,through:beef.day,people:2,area:"Saint-Jean")
        precondition(pick([piano],now,[],wrongArea) == nil)
        taste.accept(.remove,beef,now:now)
        precondition(pick([piano]) == nil)
        taste.accept(.more,piano,now:now)
        precondition(pick([beef]) == beef.id)
        taste.expire(at:now.addingTimeInterval(30*86400))
        precondition(taste.notes.isEmpty)
        // A shared soundtrack does not make a recital or a dinner a dance set.
        let black = item("super-black-coffee","2026-12-28")
        let peggy = item("super-peggy-gou","2026-12-31"),other = item("mosimann","2026-12-28")
        let ballet = item("music-festival-8","2027-01-08"),gallery = item("venet-week","2026-12-16")
        let night = IslandDay.clock("2026-12-16","01:11")!
        taste.accept(.save,guy,now:now)
        precondition(pick([piano,ballet,beef],night) == nil)
        precondition(pick([piano,ballet,black]) == black.id)
        precondition(taste.suggestion(in:[peggy],saved:[],brief:nil,now:now)?.reason == "Music & dancing · From your saves")
        var plans = ReaderTaste()
        func ideaIDs(_ saved:Set<String> = [guy.id], _ stay:GuideBrief? = nil, _ time:Date = now) -> [String] {
            plans.planIdeas(in:rows,saved:saved,brief:stay,now:time)?.ideas.map(\.id) ?? []
        }
        precondition(ideaIDs().isEmpty)
        plans.accept(.more,guy,now:now)
        precondition(ideaIDs().isEmpty)
        plans.accept(.save,guy,now:now.addingTimeInterval(23))
        precondition(ideaIDs([]).isEmpty)
        precondition(ideaIDs().starts(with:["super-whomadewho@2026-12-27",black.id]))
        precondition(ideaIDs().contains(peggy.id))
        let shortStay = GuideBrief(from:guy.day,through:black.day,people:2)
        precondition(ideaIDs([guy.id],shortStay).count == 2)
        var evenings = shortStay
        evenings.period = "evening"
        precondition(ideaIDs([guy.id],evenings).isEmpty)
        precondition(ideaIDs([guy.id,"nikki-nye@2026-12-31"]).allSatisfy { !$0.hasSuffix(peggy.day) })
        precondition(ideaIDs([guy.id],nil,IslandDay.clock(black.day,"12:00")!).isEmpty)
        plans.accept(.less,black,now:now.addingTimeInterval(32))
        precondition(!ideaIDs().contains(black.id))
        plans.accept(.remove,guy,now:now.addingTimeInterval(35))
        precondition(ideaIDs().isEmpty)
        plans.accept(.save,gallery,now:now.addingTimeInterval(36))
        let others = plans.planIdeas(in:rows,saved:[gallery.id],brief:nil,now:now)!.ideas
        precondition(others.allSatisfy { $0.title != gallery.title })
        precondition(Set(others.map(\.day)).count == others.count)
        plans.expire(at:now.addingTimeInterval(31*86400))
        precondition(ideaIDs([gallery.id]).isEmpty)
        taste = ReaderTaste()
        taste.accept(.save,black,now:now)
        precondition(pick([peggy,ballet,piano]) == nil)
        let package = item("nikki-nye","2026-12-31")
        precondition(package.programme.price == 1000)
        precondition(pick([peggy,package]) == nil)
        var brief = GuideBrief(from:package.day,through:package.day,people:2,period:"evening",tastes:["music","dance"])
        precondition(pick([package],now,[],brief) == nil)
        brief.tastes = ["dinner","dance"]
        precondition(pick([package],now,[],brief) == package.id)
        brief.maximum = 100
        precondition(pick([package],now,[],brief) == nil)
        taste = ReaderTaste()
        taste.accept(.save,peggy,now:now)
        precondition(pick([black]) == nil)
        taste = ReaderTaste()
        taste.accept(.save,ballet,now:now)
        precondition(pick([gallery,black,piano]) == nil)
        taste = ReaderTaste()
        taste.accept(.save,item("nao-ameme","2026-12-27"),now:now)
        let deep = taste.suggestion(in:[other,black],saved:[],brief:nil,now:now)
        precondition(deep?.event.id == black.id && deep?.reason.contains("Deep & Afro-house") == true)
        taste = ReaderTaste()
        let dance = item("saturdance","2026-12-19"),lunch = item("langosteria-lunch","2026-12-16")
        taste.accept(.save,item("cabane-lunch"),now:now)
        precondition(pick([dance,item("space-winter"),black]) == nil)
        precondition(pick([dance,lunch]) == lunch.id)
        taste = ReaderTaste()
        taste.accept(.tables,reported,now:now)
        taste.accept(.menu,beef,now:now)
        precondition(taste.themes == ["Dinner"] && pick([black]) == nil)
        precondition(taste.suggestion(in:[piano],saved:[],brief:nil,now:now)?.reason == "Dinner · From your recent choices")
        taste = ReaderTaste()
        for e in rows { taste.accept(.save,e,now:now) }
        precondition(taste.notes.count == 120)
        precondition(taste.notes.allSatisfy{Set($0.tags).isDisjoint(with:["family","wellness"])})
        var visit = GuideVisit()
        func count(_ action:GuideAction, _ e:GuideEvent,_ at:Date = now) -> GuideVisit.Count? {
            visit.count(action,listing:e.id,edition:String(edition.revision),surface:.guide,now:at)
        }
        precondition(count(.seen,piano)?.prior == "none")
        precondition(count(.seen,piano) == nil && count(.open,piano)?.prior == "seen")
        precondition(count(.open,piano) == nil && count(.less,piano) == nil)
        precondition(count(.open,zuma)?.prior == "none")
        let record = count(.save,piano)!
        precondition(record.prior == "open")
        precondition(count(.open,piano,now.addingTimeInterval(1800))?.prior == "none")
        let wire = try JSONSerialization.jsonObject(with:JSONEncoder().encode(record)) as! [String:String]
        precondition(Set(wire.keys) == ["edition","version","client","action","listing","prior","surface"])
        precondition(wire["version"] == "guide-counts-1" && wire["client"] == "ios")
        print("Passed personal picks, late and overnight windows, explicit feedback, deletion, storage cap, visit isolation, step expiry and wire fields.")
    }
}
