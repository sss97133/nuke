import Foundation

/// Runs without a simulator or network. From apps/lofficiel-concierge-ios:
/// swiftc Sources/LOfficiel/Guide/IslandPlanning.swift Sources/LOfficiel/Guide/GuideProgramme.swift Sources/LOfficiel/Island/RequestState.swift Checks/GuideChecks.swift -o /tmp/guide-checks && /tmp/guide-checks
@main struct GuideChecks {
    static func main() throws {
        let raw = try Data(contentsOf: URL(fileURLWithPath:"Resources/IslandEdition.json"))
        let e = try IslandEdition.decode(raw)
        let rows = e.occurrences
        let hotel = rows.first { $0.id == "christmas@2026-12-26" }!
        precondition(hotel.place.address == "Colombier Hill" && hotel.programme.priceNote != nil)
        precondition(PartyPrice.estimate(hotel,people:3)?.total == 255)
        precondition(e.places.first { $0.id == "gyp" }?.address == "Saint-Jean Bay")
        precondition(e.places.filter { $0.latitude != nil }.allSatisfy { $0.address != nil && $0.mapSource != nil })
        checkTimeline(rows)
        let portraits = rows.filter(\.hasBarryPortrait)
        precondition(portraits.count == 1 && portraits[0].id == "barry-guy-gerber@2026-12-26")
        precondition(portraits[0].programme.start == "00:00" && portraits[0].openingDay == "2026-12-27")
        precondition(portraits[0].programme.basis == nil && portraits[0].programme.source.host == "festive.barrysbh.com")
        precondition(EventClock.read(portraits[0],IslandDay.clock("2026-12-26","23:15")!).title == "Doors in 45m")
        precondition(!portraits[0].finished(IslandDay.clock("2026-12-27","00:01")!))
        precondition(portraits[0].finished(IslandDay.clock("2026-12-27","05:00")!))
        func mapped(_ day: String) -> [GuideEvent] {
            rows.filter { $0.day == day && $0.place.latitude != nil && $0.place.longitude != nil }
        }
        let xmas = MapProgrammeSummary(events:mapped("2026-12-25"),day:"2026-12-25",today:"2026-12-15",evening:false)
        precondition(xmas.count == 20 && xmas.listings == 20 && xmas.accessibility == "Christmas Day, 20 places on map")
        let eve = MapProgrammeSummary(events:mapped("2026-12-31"),day:"2026-12-31",today:"2026-12-15",evening:false)
        precondition(eve.count == 29 && eve.listings == 32 && eve.detail == "29 places on map · 32 listings")
        let room = MapProgrammeSummary(events:[mapped("2026-12-31").first { $0.place.area == "Gustavia" }!],day:"2026-12-31",today:"2026-12-31",evening:true)
        precondition(room.accessibility == "Gustavia · Tonight, 1 place on map")
        precondition(MapProgrammeSummary(events:[],day:portraits[0].day,today:portraits[0].day,evening:false).detail == "No places on this map")
        precondition(rows.count == Set(rows.map(\.id)).count)
        let two = rows.filter { ["Black Coffee", "Peggy Gou"].contains($0.title) }
        precondition(two.count == 2)
        precondition(two.allSatisfy { $0.subtitle.contains("Set time unconfirmed") && $0.listedStart == "Event " + $0.hour })
        let gou = two.first { $0.title == "Peggy Gou" }!
        precondition(gou.when == "From 20:00" && gou.programmeTime == "Festival · From 20:00 · Set time unconfirmed")
        precondition(two.first { $0.title == "Black Coffee" }!.programmeTime == "Festival · 12:00 – 21:00 · Set time unconfirmed")
        precondition(rows.filter { !$0.isParty && $0.place.id != "petite" }.allSatisfy { $0.programmeTime == $0.when && $0.listedStart == $0.hour })
        try checkPlanning(rows)
        let now = IslandDay.clock("2026-12-15","10:00")!
        try checkRetry(now:now)
        let late = rows.first { $0.id == "barry-nye@2026-12-31" }!
        precondition(late.openingDay == "2027-01-01" && late.start == IslandDay.clock("2027-01-01","00:00"))
        precondition(late.sortKey > "23:59" && late.when.contains("1 Jan 2027"))
        precondition(!late.finished(IslandDay.clock("2027-01-01","00:05")!))
        var b = GuideBrief(from:"2026-12-27", through:"2026-12-31", people:4)
        let current = "2026-12-15"
        precondition(b.remaining(on:current) == b)
        precondition(b.remaining(on:"2026-12-29")?.from == "2026-12-29")
        precondition(b.remaining(on:"2027-01-01") == nil)
        let night = b.evening(current,area:"Gustavia")
        precondition(night.from == current && night.through == current && night.people == 4 && night.area == "Gustavia")
        precondition(night.period == "evening" && b.period == "any")
        precondition(late.eveningStart && !two.first { $0.title == "Black Coffee" }!.eveningStart)
        let meal = GuideBrief(from:b.from,through:b.through,people:4,tastes:["dinner","music"])
        precondition(GuideMatch.ordered(two,meal,now:now).allSatisfy { $0.fit == .check && $0.explanation.contains("Dinner isn’t listed.") })
        let mealHere = rows.first { $0.id == "bonito@2026-12-15" }!
        var dinner = meal.evening(current,area:"Gustavia")
        precondition(GuideMatch.evaluate(mealHere,dinner,now:now).fit == .suitable)
        let dinnerOnly = rows.first { $0.id == "zuma@2026-12-15" }!
        precondition(GuideMatch.evaluate(dinnerOnly,dinner,now:now).checks.contains("Music isn’t listed."))
        dinner.tastes.insert("relaxed")
        precondition(GuideMatch.evaluate(mealHere,dinner,now:now).fit == .check)
        func result() -> [GuideMatch] { GuideMatch.ordered(two,b,now:now) }
        b.tastes = ["music","deep"]
        precondition(result().first?.event.title == "Black Coffee")
        precondition(result().last?.fit == .check)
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
        // Both list a table minimum: over a small budget, and only a starting price under a large one.
        b.people = 4; b.maximum = 10_000
        precondition(result().allSatisfy { $0.fit == .check && $0.checks.contains("Only a starting price is listed.") })
        b.maximum = 200
        precondition(result().allSatisfy { $0.fit == .outside })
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
        precondition(n.filter { $0.programme.basis == "hours" }.map(\.programme.id) == ["cabane-lunch"])
        let family = GuideBrief(from:evt.day,through:evt.day,people:4,tastes:["family","music"])
        precondition(GuideMatch.evaluate(evt,family,now:now).fit == .outside)
        let concerts = rows.filter { $0.programme.series == "St Barth Music Festival" }
        precondition(concerts.count == 10 && concerts.allSatisfy{ !$0.isParty && $0.start != nil && $0.programme.price != nil })
        let sunday = concerts.first { $0.day == "2027-01-17" }!
        let music = GuideBrief(from:sunday.day,through:sunday.day,people:2,tastes:["music"])
        precondition(GuideMatch.evaluate(sunday,music,now:now).fit == .check)
        precondition(sunday.hour == "18:00" && sunday.place.area == "Gustavia")
        let showing = rows.first { $0.id == "dune-3@2026-12-18" }!
        precondition(showing.hour == "19:50" && showing.programme.price == 6 && !showing.programme.offersTables)
        let evening = rows.filter { $0.day == current && $0.eveningStart }
        let flamands = evening.filter { $0.place.area == "Flamands" }
        let dinnerAtHotel = flamands.first { $0.place.id == "langosteria" }!
        let tapas = flamands.first { $0.place.id == "cabane" }!
        precondition(dinnerAtHotel.key != tapas.key && dinnerAtHotel.place.orgId == tapas.place.orgId)
        precondition(dinnerAtHotel.when == "18:00 – 23:00" && dinnerAtHotel.programme.article != nil)
        precondition(tapas.when == "17:30 – 20:00" && tapas.programme.basis == "hours")
        var coast = GuideBrief(from:current,through:current,people:2,period:"evening",tastes:["sunset"],area:"Flamands")
        precondition(GuideMatch.ordered(flamands,coast,now:now).first?.event.id == tapas.id)
        coast.tastes = ["dinner"]
        precondition(GuideMatch.ordered(flamands,coast,now:now).first?.event.id == dinnerAtHotel.id)
        let market = rows.first { $0.id == "saint-jean-noel@2026-12-20" }!
        precondition(market.when == "09:00 – 13:00" && market.programme.basis == "reported" && !market.programme.offersTables)
        let preview = evening.first { $0.programme.id == "schoettel-preview" }!
        precondition(preview.place.id == "tropical" && preview.programme.basis == "reported" && preview.hour == "18:00")
        precondition(preview.finished(IslandDay.clock(current,"21:00")!))
        precondition(evening.first { $0.place.id == "casa-coloniale" }?.programme.start == nil)
        precondition(n.first { $0.programme.id == "bagatelle-voyage" }?.programme.start == "19:30")
        precondition(rows.filter { $0.day == "2026-12-27" && $0.place.id == "nao" }.map(\.hour) == ["11:00"])
        let insecure = String(decoding:raw,as:UTF8.self).replacingOccurrences(of:"https:",with:"http:")
        let document = try JSONSerialization.jsonObject(with:raw) as! [String:Any]
        try checkHostNotes(document)
        for invalid in [document.merging(["places":[]]){ _,b in b },document.merging(["programmes":[]]){ _,b in b },document.merging(["revision":1]){ _,b in b }] {
            let data = try JSONSerialization.data(withJSONObject:invalid)
            precondition((try? IslandEdition.decode(data)) == nil)
        }
        precondition((try? IslandEdition.decode(Data(insecure.utf8))) == nil)
        try checkNames()
        print("PASS • \(rows.count) dates across \(e.programmes.count) programmes • schedule, fit, bounds, local time, provenance, receipt recovery")
    }

    static func checkPlanning(_ rows:[GuideEvent]) throws {
        func pick(_ id:String) -> GuideEvent { rows.first { $0.id == id }! }
        let date = "2026-12-15"
        let late = IslandDay.clock(date,"23:00")!
        let concert = pick("petite-ruckus@2027-01-01")
        precondition(concert.programmeTime == "Party · 19:00 – 02:00 · Set time unconfirmed")
        precondition(EventClock.read(concert,IslandDay.clock(date,"21:00")!).title == "Reported · Party in 16d 22h")
        precondition(EventClock.read(concert,IslandDay.clock(concert.day,"04:30")!).tone == .today)
        precondition(EventClock.read(concert,IslandDay.clock(concert.day,"18:58")!).short == "In 2m")
        precondition(EventClock.read(concert,IslandDay.clock("2027-01-02","00:52")!).short == "1h 8m left")
        precondition(EventClock.read(concert,IslandDay.clock("2027-01-02","02:00")!).tone == .past)
        let pablo = rows.first { $0.place.id == "pablo" && $0.day == concert.day }!
        precondition(EventClock.read(pablo,IslandDay.clock("2026-12-31","23:59")!).title == "Tomorrow · Time to confirm")
        precondition(EventClock.read(pablo,IslandDay.clock(concert.day,"01:00")!).title == "Today · Time to confirm")
        precondition(PartyPrice.estimate(concert,people:3)?.total == 339)
        precondition(PartyPrice.estimate(pick("petite-massuma@2026-12-31"),people:3)?.total == 2850)
        precondition(PartyPrice.estimate(pick("beefbar@2026-12-15"),people:3)?.total == 330)
        precondition(PartyPrice.estimate(concert,people:0) == nil && PartyPrice.estimate(concert,people:41) == nil)
        var draft = GuideBrief(from:date,through:date,people:2)
        let choices = IslandSuggestions(events:rows,brief:draft,now:late)
        precondition(choices.tastes.map(\.0).contains("dinner") && choices.preview.count == 2)
        precondition(choices.tastes.allSatisfy { !["lunch","beach","sunset","wellness"].contains($0.0) })
        draft.tastes = ["lunch"]
        precondition(IslandSuggestions(events:rows,brief:draft,now:late).tastes.map(\.0).contains("lunch"))
        draft.area = "Grande Saline"
        precondition(IslandSuggestions(events:rows,brief:draft,now:late).preview.isEmpty)
        let areas = try JSONDecoder().decode([IslandArea].self,from:Data(contentsOf:URL(fileURLWithPath:"Resources/IslandAreas.json")))
        precondition(areas.count == 36 && Set(areas.map(\.id)).count == areas.count)
        precondition(areas.allSatisfy { IslandArea.nearIsland(lat:$0.lat,lon:$0.lon) })
        precondition(!IslandArea.nearIsland(lat:48.86,lon:2.35))
        precondition(Set(rows.map(\.place.area)).isSubset(of:Set(areas.map(\.name))))
        precondition(areas.filter { $0.matches("saline") }.count == 2)
        let from = areas.first { $0.name == "Gustavia" }!
        let near = IslandArea.sorted(areas,counts:["Flamands":3],from:from)
        precondition(near.first == from && IslandArea.sorted(areas,counts:["Flamands":3],from:nil).first?.name == "Flamands")
        let distances = near.map { $0.distance(to:from) }
        precondition(distances == distances.sorted())
        let source = IslandRequest(id:UUID(),kind:"island_event",subject:concert.title,context:["guide_key":concert.key],
                                   createdAt:late,status:"requested",pendingMessage:nil)
        precondition(EventClock.booking(concert,[source])?.1 == false)
        precondition(EventClock.booking(pablo,[source]) == nil)
    }

    static func checkHostNotes(_ document: [String:Any]) throws {
        var programmes = document["programmes"] as! [[String:Any]]
        let index = programmes.firstIndex { $0["id"] as? String == "festive-lunch" }!
        let notice = [
            "day":"2026-12-31","checked":"2026-12-15","name":"Fixture host","detail":"Use the main entrance.",
            "source":"https://example.test/announcement","instagram":"example_host","menu":"https://example.test/menu.pdf"
        ]
        func read(_ notes: [[String:String]]) throws -> IslandEdition {
            programmes[index]["notes"] = notes
            let data = try JSONSerialization.data(withJSONObject:document.merging(["programmes":programmes]) { _,b in b })
            return try IslandEdition.decode(data)
        }
        let updated = try read([notice]).occurrences
        let target = updated.first { $0.id == "festive-lunch@2026-12-31" }!.programme
        precondition(target.host?.profile?.absoluteString == "https://www.instagram.com/example_host/")
        precondition(target.menu?.url.absoluteString == notice["menu"] && target.menu?.dishes == nil)
        precondition(updated.filter { $0.programme.host?.name == "Fixture host" }.count == 1)
        precondition((try? read([notice,notice])) == nil)
        precondition((try? read([notice.merging(["instagram":"bad/profile"]) { _,b in b }])) == nil)
        precondition((try? read([notice.merging(["day":"2026-12-18"]) { _,b in b }])) == nil)
        precondition((try? read([notice.merging(["menu":"file:///bad"]) { _,b in b }])) == nil)
        let beef = updated.first { $0.id == "beefbar@2026-12-19" }!
        precondition(beef.hour == "18:00" && beef.programme.menu?.dishes?.map(\.euros) == [25,35,75])
        precondition(beef.cost == nil && beef.place.id == "beefbar")
    }

    static func checkTimeline(_ rows: [GuideEvent]) {
        let before = IslandDay.clock("2026-12-14","12:00")!
        for (date,entries) in Dictionary(grouping:rows,by:\.day) {
            for selected in [entries,entries.filter(\.eveningStart)] {
                let shown = GuideTimeline(selected,day:date,now:before).visible
                precondition(shown.map(\.id).sorted() == selected.map(\.id).sorted())
                if let firstUntimed = shown.firstIndex(where:{ $0.start == nil }) {
                    precondition(shown[firstUntimed...].allSatisfy { $0.start == nil })
                }
            }
        }
        let day = "2026-12-15"
        func at(_ hour: String) -> Date { IslandDay.clock(day,hour)! }
        func item(_ name: String) -> GuideEvent { rows.first { $0.id == name + "@" + day }! }
        let gallery = item("space-winter")
        precondition(gallery.phase(at("08:59")) == .scheduled)
        precondition(gallery.phase(at("09:00")) == .inWindow && gallery.windowEnd(at("12:59")) == "13:00")
        precondition(gallery.phase(at("13:00")) == .intermission && gallery.phase(at("15:59")) == .intermission)
        precondition(gallery.phase(at("16:00")) == .inWindow && gallery.windowEnd(at("16:00")) == "19:00")
        precondition(gallery.serviceBoundary(at("12:59"))?.time == "13:00")
        precondition(gallery.serviceBoundary(at("13:00"))?.label == "Returns")
        precondition(gallery.serviceBoundary(at("13:00"))?.time == "16:00")
        precondition(gallery.serviceBoundary(at("16:00"))?.time == "19:00")
        precondition(item("beefbar").serviceBoundary(at("20:04"))?.time == "23:00")
        precondition(item("beefbar").serviceBoundary(at("23:00")) == nil)
        let paused = GuideTimeline([gallery],day:day,now:at("13:01"))
        precondition(paused.active.isEmpty && paused.nextTime == "16:00")
        let now = at("19:00")
        let list = rows.filter { $0.day == day }
        let board = GuideTimeline(list,day:day,now:now)
        precondition(Set((board.visible + board.earlier + board.daytime).map(\.id)) == Set(list.map(\.id)))
        precondition(board.visible.count + board.earlier.count + board.daytime.count == list.count)
        precondition(board.daytime.contains(item("yoga")) && !board.visible.contains(item("nao")))
        precondition(board.earlier.contains(item("camellia")) && !board.visible.contains(gallery))
        precondition(board.active.contains(item("beefbar")) && !board.active.contains(item("bonito")))
        precondition(item("yoga").phase(now) == .unconfirmed && item("bonito").phase(now) == .started)
        precondition(board.nextTime == "20:00")
        let midnight = IslandDay.clock("2026-12-16","00:45")!
        precondition(item("pres").phase(midnight) == .inWindow)
        precondition(item("pres").serviceBoundary(midnight)?.time == "01:00")
        precondition(item("bonito").phase(midnight) == .ended)
        precondition(item("pres").phase(IslandDay.clock("2026-12-16","01:00")!) == .ended)
        let late = rows.first { $0.id == "barry-nye@2026-12-31" }!
        precondition(late.phase(IslandDay.clock("2026-12-31","23:59")!) == .scheduled)
        // The listing gained a 05:00 close on 24 Dec, so past midnight it is in its window.
        precondition(late.phase(IslandDay.clock("2027-01-01","00:05")!) == .inWindow)
        precondition(late.phase(IslandDay.clock("2027-01-01","05:00")!) == .ended)
    }

    static func checkRetry(now: Date) throws {
        let id = UUID()
        var lost = IslandRequest(id:id,kind:"island_event",subject:"Peggy Gou",context:[:],
                                 createdAt:now,status:"unsent",pendingMessage:"For four")
        let booking = IslandStatus.Placement(desk_event:"super-peggy-gou@2026-12-31",desk_place:"Gyp Sea Beach",
                                             desk_title:"Peggy Gou",desk_day:"2026-12-31",desk_start:"20:00",
                                             desk_arrival_day:"2026-12-31",desk_arrival_time:"22:30")
        let confirmed = IslandStatus(id:id,status:"order_confirmed",updated_at:now.addingTimeInterval(60),
                                     house_reply:"See you at 22:30",house_reply_at:now,context:booking)
        // Only a draft which is known never to have left the phone can be discarded offline.
        func relaunch(_ value: IslandRequest) throws -> IslandRequest {
            try JSONDecoder().decode(IslandRequest.self, from: JSONEncoder().encode(value))
        }
        let older = try relaunch(lost)
        precondition(older.submissionAttempted == nil && older.needsStatus && !older.localDraft)
        var draft = lost
        draft.submissionAttempted = false
        draft = try relaunch(draft)
        precondition(draft.localDraft && !draft.needsStatus && !draft.apply(confirmed))
        draft.status = "sending"
        precondition(!draft.localDraft && !draft.needsStatus)
        draft.submissionAttempted = true
        draft = try relaunch(draft)
        draft.status = "unsent"
        precondition(!draft.localDraft && draft.needsStatus && draft.apply(confirmed))
        precondition(draft.houseReply == confirmed.house_reply)
        var recovered = lost
        precondition(recovered.apply(confirmed) && recovered.pendingMessage == nil)
        precondition(recovered.placement?.contains("22:30") == true && recovered.houseReply == confirmed.house_reply)
        var retry = lost
        retry.status = "sending"
        precondition(!retry.apply(confirmed))
        retry.acknowledge("order_confirmed")
        precondition(retry.serverUpdatedAt == nil && retry.apply(confirmed))
        precondition(retry == recovered)
        let earlier = IslandStatus(id:id,status:"requested",updated_at:now,house_reply:nil,house_reply_at:nil,context:nil)
        precondition(!retry.apply(earlier) && retry == recovered)
        let other = IslandStatus(id:UUID(),status:"closed",updated_at:now.addingTimeInterval(90),house_reply:nil,house_reply_at:nil,context:nil)
        precondition(!retry.apply(other) && retry == recovered)

        // A pre-upgrade device stored its local retry time under updatedAt.
        // It must not suppress the earlier, authoritative confirmation.
        lost.status = "order_confirmed"
        var legacy = try JSONSerialization.jsonObject(with:JSONEncoder().encode(lost)) as! [String:Any]
        legacy["updatedAt"] = now.addingTimeInterval(3600).timeIntervalSinceReferenceDate
        var restored = try JSONDecoder().decode(IslandRequest.self,from:JSONSerialization.data(withJSONObject:legacy))
        precondition(restored.serverUpdatedAt == nil && restored.apply(confirmed) && restored == recovered)
        let saved = try JSONDecoder().decode(IslandRequest.self,from:JSONEncoder().encode(restored))
        precondition(saved == recovered)
    }

    /// The download names performers and venue profiles; older documents do not.
    static func checkNames() throws {
        var raw = try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:"Resources/IslandEdition.json"))) as! [String:Any]
        func listing(_ id: String, _ title: String, _ day: String, _ artists: [[String:Any]]) -> [String:Any] {
            ["id":id,"venue":"gyp","title":title,"days":[day],"period":"evening","tags":["music"],"description":"Test",
             "source":"https://example.com/","start":"20:00","artists":artists]
        }
        raw["places"] = (raw["places"] as! [[String:Any]]).map { place in
            var place = place
            if place["id"] as? String == "gyp" { place["instagram"] = "gypsea_stbarth" }
            return place
        }
        raw["programmes"] = [
            listing("gala","Gala","2026-12-27",[["name":"Small","instagram":"small","followers":10],["name":"Star","instagram":"star","followers":900]]),
            listing("again","Star again","2026-12-28",[["name":"Star","instagram":"star","followers":900]]),
            listing("later","Mid","2026-12-26",[["name":"Mid","followers":500]]),
            listing("tonight","Tonight","2026-12-24",[["name":"Huge","followers":9999]]),
            listing("bad","Bad link","2026-12-29",[["name":"Bad","instagram":"no spaces/allowed"]])
        ]
        let events = try IslandEdition.decode(JSONSerialization.data(withJSONObject:raw)).occurrences
        let now = IslandDay.clock("2026-12-24","18:00")!
        let names = GuideEvent.biggest(events,after:"2026-12-24",now:now)
        precondition(names.map(\.id) == ["later@2026-12-26","gala@2026-12-27"])
        precondition(names[1].unnamedAct == "Star" && names[0].unnamedAct == nil)
        precondition(GuideEvent.biggest(events,after:"2026-12-24",now:now,count:1).map(\.id) == ["gala@2026-12-27"])
        precondition(names[1].profiles.map(\.handle) == ["small","star","gypsea_stbarth"])
        precondition(events.first { $0.programme.id == "bad" }!.profiles.map(\.handle) == ["gypsea_stbarth"])
    }
}
