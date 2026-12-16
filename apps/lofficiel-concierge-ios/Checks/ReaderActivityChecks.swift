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
