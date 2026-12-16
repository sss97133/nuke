import Foundation

/// From apps/lofficiel-concierge-ios, compile with GuideProgramme.swift,
/// RequestState.swift and BeforeDinner.swift. No network or simulator required.
@main struct ShoppingChecks {
    static func main() throws {
        func data(_ name: String) throws -> Data {
            try Data(contentsOf: URL(fileURLWithPath: "Resources/" + name + ".json"))
        }
        let rows = try IslandEdition.decode(data("IslandEdition")).occurrences
        let guide = try JSONDecoder().decode(ShoppingGuide.self, from: data("Boutiques"))
        let now = IslandDay.clock("2026-12-15", "20:12")!
        func event(_ id: String) -> GuideEvent { rows.first { $0.id == id }! }
        let dinner = event("barry-dinner@2026-12-16")
        let plan = guide.plan(dinner, now: now)!
        precondition(plan.intents == ["A look", "Jewels", "A gift"])
        precondition(plan.stops.first?.shop.id == "jaca-night")
        precondition(plan.stops.first?.visit == "18:00–18:30")
        precondition(plan.stops.first?.hours == "18:00–24:00")
        precondition(guide.plan(dinner, now: dinner.start!.addingTimeInterval(-3600)) != nil)
        precondition(guide.plan(dinner, now: dinner.start!.addingTimeInterval(-3599)) == nil)
        precondition(guide.plan(dinner, now: dinner.start!) == nil)
        precondition(guide.plan(dinner, now: now, requested: "24:00") == nil)
        precondition(guide.plan(dinner, now: now, requested: "18:30") == nil)
        precondition(guide.plan(event("beefbar@2026-12-16"), now: now, requested: "23:00") == nil)
        let early = guide.plan(event("bonito@2026-12-16"), now: now)!.stops.map { $0.shop.id }
        precondition(early.contains("jaca-day") && !early.contains("jaca-night"))
        let late = guide.plan(dinner, now: now, requested: "20:30")!
        precondition(late.stops.map { $0.shop.id } == ["jaca-night", "hermes"])
        precondition(late.stops[0].visit == "19:30–20:00")
        precondition(guide.plan(dinner, now: now, requested: "23:30")!.stops.map { $0.shop.id } == ["jaca-night"])
        precondition(guide.plan(dinner, now: now)?.dinner == "19:00")

        for id in ["toiny-nye@2026-12-31", "pablo-villanova@2027-01-01", "bagatelle-white@2026-12-26",
                   "barry-nye@2026-12-31", "bonito@2027-01-18"] {
            precondition(guide.plan(event(id), now: now) == nil)
        }
        for date in ["2026-12-20", "2026-12-27", "2027-01-03"] {
            let sunday = guide.plan(event("piano@" + date), now: now)!
            precondition(sunday.stops.map { $0.shop.id } == ["bulgari", "hermes", "vuitton"])
            precondition(sunday.stops[0].hours == "11:00–19:30")
            precondition(sunday.stops[1].seasonal && sunday.stops[1].hours == "16:00–19:30")
        }
        precondition(guide.plan(event("piano@2027-01-10"), now: now)!.stops.map { $0.shop.id } == ["bulgari", "vuitton"])
        let holiday = guide.plan(event("petite-ruckus@2027-01-01"), now: now)!
        precondition(!holiday.stops.isEmpty && holiday.stops.allSatisfy {
            $0.shop.id != "hermes" && $0.visit == nil && $0.hours == nil
        })
        let christmas = GuideEvent(day: "2026-12-25", programme: dinner.programme, place: dinner.place)
        precondition(guide.plan(christmas, now: now)!.stops.allSatisfy {
            !["hermes", "vuitton"].contains($0.shop.id)
        })

        let plans = rows.compactMap { guide.plan($0, now: now) }
        let served = Set(plans.flatMap { $0.stops.map { $0.shop.id } })
        precondition(guide.shops.count == served.count)
        for shop in guide.shops {
            precondition(served.contains(shop.id) && shop.source.scheme == "https")
            let link = URLComponents(url: shop.map(in: guide.area)!, resolvingAgainstBaseURL: false)!
            precondition(link.host == "maps.apple.com")
            precondition(link.queryItems == [URLQueryItem(name: "q", value: shop.query + ", Gustavia, Saint Barthélemy")])
            let days = shop.weekly.flatMap(\.days)
            precondition(Set(days).count == days.count && Set(days).isSubset(of: 0...6))
            for hours in shop.weekly.map(\.hours) + Array(shop.exceptions.values) {
                for span in hours {
                    precondition(span.count == 2 && span[0] < span[1])
                    precondition(IslandDay.clock(dinner.day, span[0]) != nil)
                    precondition(span[1] == "24:00" || IslandDay.clock(dinner.day, span[1]) != nil)
                }
            }
        }
        print("Shopping checks passed for \(served.count) locations, \(plans.count) eligible dinners of \(rows.count) listings.")
    }
}
