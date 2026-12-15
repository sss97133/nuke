import Foundation

/// Runs without a simulator or network. From apps/lofficiel-concierge-ios:
/// swiftc Sources/LOfficiel/Guide/GuideProgramme.swift Checks/GuideChecks.swift -o /tmp/guide-checks && /tmp/guide-checks
@main struct GuideChecks {
    static func main() throws {
        let raw = try Data(contentsOf: URL(fileURLWithPath:"Resources/IslandEdition.json"))
        let e = try IslandEdition.decode(raw)
        let rows = e.occurrences
        precondition(rows.count == Set(rows.map(\.id)).count)
        let two = rows.filter { ["Black Coffee", "Peggy Gou"].contains($0.title) }
        precondition(two.count == 2)
        let now = IslandDay.clock("2026-12-15","10:00")!
        let late = rows.first { $0.id == "barry-nye@2026-12-31" }!
        precondition(late.openingDay == "2027-01-01" && late.start == IslandDay.clock("2027-01-01","00:00"))
        precondition(late.sortKey > "23:59" && late.when.contains("1 Jan 2027"))
        precondition(!late.finished(IslandDay.clock("2027-01-01","00:05")!))
        var b = GuideBrief(from:"2026-12-27", through:"2026-12-31", people:4)
        func result() -> [GuideMatch] { GuideMatch.ordered(two,b,now:now) }
        b.tastes = ["music","deep"]
        precondition(result().first?.event.title == "Black Coffee")
        b.tastes = ["disco","celebration"]
        precondition(result().first?.event.title == "Peggy Gou")
        b.tastes = ["music"]
        b.period = "day"
        precondition(result().first?.event.title == "Black Coffee" && result().last?.fit == .outside)
        b.period = "evening"
        precondition(result().first?.event.title == "Peggy Gou" && result().last?.fit == .outside)
        b.through = "2026-12-30"
        precondition(result().allSatisfy { $0.fit == .outside })
        b.period = "any"; b.through = "2026-12-31"; b.people = 2
        precondition(result().allSatisfy { $0.fit == .check })
        b.table = true
        precondition(result().allSatisfy { $0.fit == .outside })
        b.people = 4; b.maximum = 200
        precondition(result().allSatisfy { $0.fit == .check })
        let n = rows.filter { $0.day == "2026-12-31" }
        precondition(n.filter { $0.place.id == "toiny" }.map(\.hour) == ["20:30"])
        precondition(n.filter { $0.place.id == "pearl" }.first?.start == nil)
        b.tastes = ["dinner"]
        let ranked = GuideMatch.ordered(n, b, now:now)
        precondition(ranked.first { $0.event.place.id == "pearl" }?.fit == .check)
        precondition(ranked.first { $0.event.place.id == "nikki" && $0.event.hour == "20:30" }?.fit == .outside)
        precondition(GuideMatch.ordered(two,b,now:IslandDay.date("2027-01-02")!).allSatisfy { $0.fit == .outside })
        precondition(IslandDay.key(ISO8601DateFormatter().date(from:"2027-01-01T03:59:59Z")!) == "2026-12-31")
        precondition(IslandDay.clock("2026-12-31","25:30") == nil)
        precondition(IslandDay.date("2026-12-32") == nil)
        precondition(rows.first { $0.day == "2026-12-15" && $0.place.id == "hotel" }?.place.area == "Colombier")
        let evt = two[0]
        let direct = b.context(event:evt,alternatives:false)
        precondition(direct["alternatives"] == "false" && direct["tastes"] == "" && direct["area"] == "")
        precondition(direct["from"] == evt.day && direct["through"] == evt.day && direct["period"] == "any")
        precondition(b.context(event:evt,alternatives:true)["tastes"] == "dinner")
        let art = GuideBrief(from:"2026-12-16",through:"2026-12-16",people:2,tastes:["culture"])
        let museum = rows.first { $0.place.id == "museum" && $0.day == art.from }!
        precondition(GuideMatch.evaluate(museum,art,now:IslandDay.clock(art.from,"13:00")!).fit == .check)
        precondition(GuideMatch.evaluate(museum,art,now:IslandDay.clock(art.from,"14:00")!).fit == .suitable)
        let report = n.first { $0.place.id == "bagatelle" }!
        precondition(GuideMatch.evaluate(report,GuideBrief(from:report.day,through:report.day,people:4),now:now).fit == .check)
        precondition(n.filter { $0.programme.basis == "hours" }.isEmpty)
        let family = GuideBrief(from:evt.day,through:evt.day,people:4,tastes:["family","music"])
        precondition(GuideMatch.evaluate(evt,family,now:now).fit == .outside)
        let concerts = rows.filter { $0.programme.series == "St Barth Music Festival" }
        precondition(concerts.count == 10 && concerts.allSatisfy{ !$0.isParty && $0.start != nil && $0.programme.price != nil })
        let sunday = concerts.first { $0.day == "2027-01-17" }!
        let music = GuideBrief(from:sunday.day,through:sunday.day,people:2,tastes:["music"])
        precondition(GuideMatch.evaluate(sunday,music,now:now).fit == .check)
        precondition(sunday.hour == "18:00" && sunday.place.area == "Gustavia")
        let insecure = String(decoding:raw,as:UTF8.self).replacingOccurrences(of:"https:",with:"http:")
        let document = try JSONSerialization.jsonObject(with:raw) as! [String:Any]
        for invalid in [document.merging(["places":[]]){ _,b in b },document.merging(["programmes":[]]){ _,b in b },document.merging(["revision":1]){ _,b in b }] {
            let data = try JSONSerialization.data(withJSONObject:invalid)
            precondition((try? IslandEdition.decode(data)) == nil)
        }
        precondition((try? IslandEdition.decode(Data(insecure.utf8))) == nil)
        print("PASS • \(rows.count) dates across \(e.programmes.count) programmes • schedule, fit, bounds, local time, provenance")
    }
}
