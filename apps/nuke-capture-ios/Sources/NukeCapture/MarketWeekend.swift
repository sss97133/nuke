// Market's dated reading. A day identifies the issue, an event identifies a lot.
// No person identifiers, client joins by model, or live bids used as sale prices.
import Foundation
import Supabase

struct MarketWeekend: Decodable {
    static let christmas = "2026-12-27"

    enum House: String, Codable, CaseIterable {
        case bat
        case carsAndBids = "cars_and_bids"
        var name: String { self == .bat ? "Bring a Trailer" : "Cars & Bids" }
        var short: String { self == .bat ? "BaT" : name }
        var host: String { self == .bat ? "bringatrailer.com" : "carsandbids.com" }
        var path: String { self == .bat ? "/listing/" : "/auctions/" }
    }

    enum Lens: String, Codable, CaseIterable {
        case bids, sales
        var name: String { self == .bids ? "Bidding" : "Sales" }
    }
    enum Side: String, Codable { case current, prior, year }
    enum Filter: String, CaseIterable {
        case active, quiet, missing, sold, priced, unsold, unknown
        var title: String {
            switch self {
            case .active: return "With bids"
            case .sold: return "Sold"
            case .priced: return "USD confirmed"
            case .quiet: return "No bids recorded"
            case .missing: return "No log"
            case .unsold: return "Missed reserve"
            case .unknown: return "Unknown"
            }
        }
        func includes(_ lot: Lot) -> Bool {
            switch self {
            case .quiet: return lot.logged == true && lot.ticks?.isEmpty == true
            case .missing: return lot.logged == false
            case .active: return lot.ticks?.isEmpty == false
            case .priced: return lot.usd != nil
            case .sold, .unsold, .unknown: return lot.outcome == rawValue
            }
        }
    }

    enum Measure: String {
        case lots = "Vehicles", bids = "Bids", accounts = "Bidder accounts", average = "Bids per vehicle"
        case reach = "Share with a recorded bid", sold = "Sold", volume = "USD sales"

        func subset(of t: Total) -> Filter? {
            let subset: Filter
            switch self {
            case .bids, .accounts, .reach: subset = .active
            case .sold: subset = .sold
            case .volume: subset = .priced
            case .lots, .average: return nil
            }
            return t.filters(hasWindow: true).contains(subset) ? subset : nil
        }

        func explain(_ t: Total) -> String {
            switch self {
            case .lots: return "Public vehicle auctions with a model year and a known close. A vehicle can appear in separate auctions."
            case .bids: return "\((t.bids ?? 0).formatted()) distinct bids on \((t.active ?? 0).formatted()) vehicles. Nuke uses the time each bid was posted."
            case .accounts: return "Each linked account counts once across the group. One bidder can bid on several vehicles."
            case .average: return "\((t.bids ?? 0).formatted()) recorded bids divided by all \(t.lots.formatted()) eligible vehicles, including those with no recorded bids."
            case .reach: return "\((t.active ?? 0).formatted()) of \(t.lots.formatted()) vehicles drew at least one recorded bid."
            case .sold: return "\((t.sold ?? 0).formatted()) sales out of \((t.known ?? 0).formatted()) known results. Later deals can count."
            case .volume: return "Winning bids in confirmed USD for \((t.priced ?? 0).formatted()) of \((t.sold ?? 0).formatted()) sales. Fees excluded."
            }
        }
    }

    struct Board: Decodable {
        let day: String
        let lots: Int?
        let change: Double?
    }
    struct Preview: Decodable {
        let board: [Board]
        let sunday: String
        let view: String
        let source: House
        static func fetch(_ sunday: String, _ house: House) async throws -> Preview {
            let response = try await SupabaseService.client.rpc("market_weekend_read",
                params: ["p_sunday": sunday, "p_source": house.rawValue, "p_view": "board"]).execute()
            let preview = try JSONDecoder().decode(Preview.self, from: response.data)
            guard preview.view == "board", preview.source == house, preview.sunday == sunday, preview.board.count == 3, preview.board.last?.day == sunday else {
                throw URLError(.cannotParseResponse)
            }
            return preview
        }
    }

    struct Period: Decodable {
        let key: Side
        let cut: TimeInterval
        let first, last: String
        var sunday: String { MarketWeekend.stamp(cut, "yyyy-MM-dd") }
        func label(_ lens: Lens) -> String {
            if lens == .bids { return MarketWeekend.stamp(cut, "MMM d") }
            let start = MarketWeekend.day(first)
            let end = MarketWeekend.day(last, first.prefix(7) == last.prefix(7) ? "d" : "MMM d")
            return start + "–" + end + (key == .year ? ", " + String(last.prefix(4)) : "")
        }
    }
    struct Changes: Decodable {
        let lots: Double
        let people, bids, perLot, activeShare, sold, volume, sellThrough: Double?
    }
    struct Total: Decodable {
        let key: Side
        let make: String?
        let lots: Int
        let bids, people, active, late, unidentified, logged: Int?
        let perLot: Double?
        let sold, unsold, priced: Int?
        let volume, sellThrough: Double?
        let activeShare: Double?
        let quiet, missing, known, unknown, pairBids: Int?
        let changes: Changes?
        func count(_ filter: Filter) -> Int {
            switch filter {
            case .active: return active ?? 0
            case .sold: return sold ?? 0
            case .priced: return priced ?? 0
            case .quiet: return quiet ?? 0
            case .missing: return missing ?? 0
            case .unsold: return unsold ?? 0
            case .unknown: return unknown ?? 0
            }
        }
        func filters(hasWindow: Bool) -> [Filter] {
            hasWindow ? Filter.allCases.filter { count($0) > 0 && count($0) < lots } : []
        }
    }
    struct Lot: Decodable, Identifiable {
        let key: Side
        let event, vehicle: UUID
        let url: String
        let logged: Bool?
        var slug: String { source?.lastPathComponent ?? event.uuidString }
        let year: Int
        let make, model, image: String?
        let ends: TimeInterval
        let closeDay: String?
        let ticks: [TimeInterval]?
        let people, late: Int?
        let before, after: TimeInterval?
        let outcome: String?
        let usd: Double?

        var id: UUID { event }
        var name: String { [String(year), make, model].compactMap { $0 }.joined(separator: " ") }
        var source: URL? {
            guard let u = WebLink.url(url), u.scheme == "https", u.user == nil, u.password == nil, u.port == nil,
                  House.allCases.contains(where: { u.host == $0.host && u.standardized.path.hasPrefix($0.path) }) else { return nil }
            return u
        }
        var closingLabel: String {
            if let closeDay { return "Recorded close · " + MarketWeekend.day(closeDay, "MMM d, yyyy") }
            return "Close " + MarketWeekend.stamp(ends, "MMM d, yyyy, h:mm a") + " Pacific"
        }
        var vehicleRow: VehicleHeaderRow {
            VehicleHeaderRow(id: vehicle, year: year, make: make, model: model, trim: nil,
                             primary_image_url: image, city: nil, state: nil)
        }
        var reading: String {
            if let ticks {
                if logged != true { return "Bid log unavailable" }
                if ticks.isEmpty { return "No bids recorded in 48h" }
                return ticks.count.formatted() + (ticks.count == 1 ? " bid" : " bids")
            }
            if outcome == "sold" { return usd.map { "Sold · " + MarketWeekend.cash($0) } ?? "Sold" }
            return outcome == "unsold" ? "Unsold" : "Result unknown"
        }
    }

    let asOf: TimeInterval
    let sunday: String
    let view: Lens
    let source: House
    let board: [Board]
    let periods: [Period]
    let totals: [Total]
    let lots: [Lot]

    func matches(_ request: Request) -> Bool {
        source == request.p_source && view == request.p_view && sunday == request.p_sunday &&
            periods.count == 2 && Set(periods.map(\.key)) == request.sides
    }

    func total(_ side: Side, make: String?) -> Total? {
        totals.first { $0.key == side && $0.make == make }
    }

    func hasPosts(_ side: Side) -> Bool {
        view == .sales || (total(side, make: nil)?.bids ?? 0) > 0
    }

    var makes: [String] { Set(totals.compactMap(\.make)).sorted() }

    // Each reference period supplies its own movement to the selected week.
    static func movement(_ amount: Double?, points: Bool = false) -> String? {
        guard let amount else { return nil }
        let precision = points ? 1 : 0
        let scale = points ? 10.0 : 1.0
        let rounded = (amount * scale).rounded() / scale
        let sign = rounded > 0 ? "+" : rounded < 0 ? "-" : ""
        return sign + abs(rounded).formatted(.number.precision(.fractionLength(precision))) + (points ? " pts" : "%")
    }

    static func boardChange(_ board: [Board]) -> String? {
        guard board.first?.lots != nil, board.last?.lots != nil, board.count == 3 else { return nil }
        return movement(board.last?.change)
    }

    func saleBasis(make: String?) -> String {
        let excluded = periods.compactMap { period -> String? in
            guard let count = total(period.key, make: make)?.unknown, count > 0 else { return nil }
            let noun = count == 1 ? "unknown result" : "unknown results"
            return "\(count.formatted()) \(noun) from \(period.label(.sales))"
        }
        return excluded.isEmpty ? "Of vehicles with a recorded outcome." : "Excludes " + excluded.joined(separator: " and ") + "."
    }

    func headline(make: String?, against: Side) -> String {
        if !hasPosts(.current) || !hasPosts(against) { return "Bidding coverage is incomplete." }
        guard let a = total(against, make: make), let b = total(.current, make: make) else {
            return "One side of this comparison is missing"
        }
        if view == .bids && (a.logged == 0 || b.logged == 0) { return "Bidding coverage is incomplete." }
        if view == .sales {
            guard let prior = a.sellThrough, let current = b.sellThrough else { return "Reported sales" }
            if let sold = b.sold, let previous = a.sold {
                if current > prior && sold < previous { return "Fewer sold. A larger share found buyers." }
                if current < prior && sold > previous { return "More sold. A smaller share found buyers." }
            }
            return current > prior ? "A larger share sold." : current < prior ? "A smaller share sold." : "The same share sold."
        }
        if make == nil, let change = Self.boardChange(board), change.hasPrefix("-") {
            return "Open lots fell \(change.dropFirst()) in two weeks."
        }
        if let n = b.bids, n > 0, n == a.bids, b.lots < a.lots {
            let bids = n.formatted() + (n == 1 ? " bid" : " bids")
            if let make { return "\(make) drew \(bids) each weekend." }
            return "\(bids) again, spread across fewer vehicles."
        }
        if let left = a.perLot, let right = b.perLot, b.lots < a.lots {
            if right > left { return "Fewer vehicles. More bids per vehicle." }
            if right < left { return "Fewer vehicles and less bidding per vehicle." }
        }
        if a.unidentified == 0, b.unidentified == 0, let a = a.people, let b = b.people, a != b {
            return b > a ? "More accounts joined the bidding." : "Fewer accounts placed bids."
        }
        return "Two weekends of bidding"
    }

    func summary(make: String?, against: Side) -> String? {
        if !hasPosts(.current) || !hasPosts(against) {
            return "Nuke has no timed bid posts for at least one of these weekends. Demand is unknown."
        }
        guard let a = total(against, make: make), let b = total(.current, make: make) else { return nil }
        if view == .sales {
            guard let sold = b.sold, let known = b.known, known > 0 else { return nil }
            let results: String
            if let previous = a.sold, let outcomes = a.known, outcomes > 0 {
                let when = against == .year ? "a year earlier" : "the week before"
                results = "\(sold.formatted()) of \(known.formatted()) sold, compared with \(previous.formatted()) of \(outcomes.formatted()) \(when)."
            } else if known == 1 {
                results = sold == 1 ? "The one vehicle with a known outcome sold." : "The one vehicle with a known outcome missed reserve."
            } else {
                results = "\(sold.formatted()) of \(known.formatted()) vehicles with a known outcome sold."
            }
            guard let priced = b.priced, priced > 0, let volume = b.volume else { return results }
            let money = volume >= 1_000_000
                ? "$" + (volume / 1_000_000).formatted(.number.precision(.fractionLength(1))) + "M"
                : "$" + volume.formatted(.number.precision(.fractionLength(0)))
            return results + " Winning bids totaled \(money) across \(priced.formatted()) \(priced == 1 ? "sale" : "sales") with confirmed USD amounts."
        }
        if a.logged == 0 || b.logged == 0 { return "Nuke is missing the bid history for this group in at least one weekend." }
        guard let earlier = a.people, let later = b.people else { return nil }
        if make == nil, let supply = Self.movement(a.changes?.lots), supply.hasPrefix("-"),
           let bids = Self.movement(a.changes?.bids), bids.hasPrefix("-"),
           let perLot = Self.movement(a.changes?.perLot), perLot.hasPrefix("+") {
            let opening: String
            if b.unidentified == 0, later > 1, let count = b.bids {
                opening = "For Monday–Thursday closings, \(later.formatted()) accounts placed \(count.formatted()) bids in 48 hours. That’s "
            } else {
                opening = "For Monday–Thursday closings, there were "
            }
            let crowd = a.unidentified == 0 && b.unidentified == 0 && later < earlier ? "Fewer accounts bid. " : ""
            return crowd + "Bids per vehicle rose \(perLot.dropFirst()) from the prior weekend. "
                + opening + "\(bids.dropFirst()) fewer bids on \(supply.dropFirst()) fewer vehicles."
        }
        let accounts = a.unidentified == 0 && b.unidentified == 0
            ? "Bidding accounts went from \(earlier.formatted()) to \(later.formatted())."
            : "Nuke could identify \(earlier.formatted()) and \(later.formatted()) bidding accounts. Some posts were unlinked."
        if make != nil, let n = b.bids, n > 0, n == a.bids, b.lots < a.lots {
            return "Listings fell from \(a.lots.formatted()) to \(b.lots.formatted()). " + accounts
        }
        if make == nil, Self.boardChange(board)?.hasPrefix("-") == true,
           let change = Self.movement(a.changes?.perLot), change != "0%" {
            let verb = change.hasPrefix("-") ? "fell" : "rose"
            return "Bids per vehicle \(verb) \(change.dropFirst()) for Monday–Thursday closings. " + accounts
        }
        return accounts
    }

    static var pacific: TimeZone { TimeZone(identifier: "America/Los_Angeles")! }
    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = pacific
        f.dateFormat = pattern
        return f
    }
    static func stamp(_ seconds: TimeInterval, _ pattern: String = "MMM d, h:mm a") -> String {
        formatter(pattern).string(from: Date(timeIntervalSince1970: seconds))
    }
    static func day(_ iso: String, _ pattern: String = "MMM d") -> String {
        guard let d = formatter("yyyy-MM-dd").date(from: iso) else { return iso }
        return formatter(pattern).string(from: d)
    }
    static func latestSunday(_ now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = pacific
        let date = calendar.date(byAdding: .day, value: 1 - calendar.component(.weekday, from: now), to: now) ?? now
        let cutoff = calendar.date(bySettingHour: 10, minute: 15, second: 0, of: date) ?? date
        let iso = formatter("yyyy-MM-dd").string(from: date)
        return now >= cutoff ? iso : shift(iso, weeks: -1) ?? iso
    }
    static func shift(_ iso: String, weeks: Int) -> String? {
        let f = formatter("yyyy-MM-dd")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = pacific
        guard let base = f.date(from: iso), let t = calendar.date(byAdding: .day, value: weeks * 7, to: base) else { return nil }
        return f.string(from: t)
    }
    static func bidDelay(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "less than a minute" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return minutes == 1 ? "1 minute" : "\(minutes) minutes" }
        let hours = minutes / 60
        if minutes % 60 == 0 { return hours == 1 ? "1 hour" : "\(hours) hours" }
        return "\(hours)h \(minutes % 60)m"
    }
    static func cash(_ amount: Double) -> String {
        amount.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")).precision(.fractionLength(0)))
    }

    struct Request: Hashable, Encodable {
        var p_sunday = MarketWeekend.christmas
        var p_view = Lens.bids {
            didSet { if p_view == .bids { reference = .prior } }
        }
        var p_source = House.bat
        var reference = Side.prior

        var against: Side { p_view == .sales && reference == .year ? .year : .prior }
        var sides: Set<Side> { [against, .current] }
        var wireView: String { p_view == .sales ? "sales_" + against.rawValue : "bids" }

        func encode(to encoder: Encoder) throws {
            try ["p_sunday": p_sunday, "p_source": p_source.rawValue, "p_view": wireView].encode(to: encoder)
        }
    }
    // A selected auction travels with the issue. Opening a share does not depend on device time.
    static func link(_ request: Request, make: String?, side: Side, event: UUID?, filter: Filter? = nil) -> URL? {
        var link = URLComponents(string: "https://nuke.ag/")
        var query = [URLQueryItem(name: "tab", value: "market"), .init(name: "view", value: "weekend"),
                     .init(name: "week", value: request.p_sunday), .init(name: "measure", value: request.p_view.rawValue)]
        if request.p_source != .bat { query.append(.init(name: "house", value: request.p_source.rawValue)) }
        if let make { query.append(.init(name: "brand", value: make)) }
        if request.against == .year { query.append(.init(name: "compare", value: "year")) }
        if side != .current { query.append(.init(name: "side", value: side.rawValue)) }
        if let filter { query.append(.init(name: "show", value: filter.rawValue)) }
        if let event { query.append(.init(name: "lot", value: event.uuidString.lowercased())) }
        link?.queryItems = query
        return link?.url
    }
    static func decode(_ data: Data, for request: Request) throws -> MarketWeekend {
        let story = try JSONDecoder().decode(Self.self, from: data)
        let sides = request.sides
        guard story.matches(request),
              story.lots.allSatisfy({ lot in
                  guard lot.source?.host == story.source.host, sides.contains(lot.key) else { return false }
                  guard let image = lot.image else { return true }
                  guard let url = URL(string: image), url.scheme == "https", url.user == nil, url.password == nil,
                        let host = url.host else { return false }
                  return host == story.source.host || host.hasSuffix("." + story.source.host)
              }),
              story.board.count == 3, story.board.last?.day == story.sunday,
              Set(story.lots.map(\.id)).count == story.lots.count else { throw URLError(.cannotParseResponse) }
        let utc = formatter("yyyy-MM-dd")
        utc.timeZone = TimeZone(secondsFromGMT: 0)
        for period in story.periods {
            let cars = story.lots.filter { $0.key == period.key }
            guard cars.allSatisfy({ lot in
                guard lot.valid(for: story.view, cut: period.cut) else { return false }
                guard let day = lot.closeDay else { return true }
                return day >= period.first && day <= period.last && lot.ends.truncatingRemainder(dividingBy: 86400) == 0
                    && utc.string(from: Date(timeIntervalSince1970: lot.ends)) == day
            }) else { throw URLError(.cannotParseResponse) }
            let makes = Dictionary(grouping: cars.compactMap { lot in lot.make.map { ($0, lot) } }, by: \.0)
            let totals = story.totals.filter { $0.key == period.key }
            guard totals.count == makes.count + (cars.isEmpty ? 0 : 1),
                  Set(totals.map(\.make)).count == totals.count else { throw URLError(.cannotParseResponse) }
            for total in totals {
                let rows = total.make.map { makes[$0]?.map(\.1) ?? [] } ?? cars
                guard total.matches(rows, view: story.view) else { throw URLError(.cannotParseResponse) }
            }
        }
        guard story.totals.allSatisfy({ sides.contains($0.key) }) else { throw URLError(.cannotParseResponse) }
        return story
    }

    static func fetch(_ request: Request) async throws -> MarketWeekend {
        let response = try await SupabaseService.client.rpc("market_weekend_read", params: request).execute()
        ServerClock.observe(dateHeader: response.response.value(forHTTPHeaderField: "Date"))
        return try decode(response.data, for: request)
    }
}

private extension MarketWeekend.Lot {
    func valid(for view: MarketWeekend.Lens, cut: TimeInterval) -> Bool {
        if view == .sales {
            guard let outcome, ["sold", "unsold", "unknown"].contains(outcome),
                  ticks == nil else { return false }
            return usd.map { outcome == "sold" && $0 > 0 } ?? true
        }
        guard let ticks, let logged, let people, let late,
              outcome == nil, usd == nil, (0...ticks.count).contains(people), (0...ticks.count).contains(late),
              logged || (ticks.isEmpty && before == nil && after == nil),
              before.map({ $0 <= cut - 172800 }) ?? true, after.map({ $0 > cut }) ?? true else { return false }
        return ticks.allSatisfy { $0 > cut - 172800 && $0 <= cut } && ticks == ticks.sorted()
    }
}

private extension MarketWeekend.Total {
    /// Each figure must open exactly its own auction rows, including zeroes and unknowns.
    func matches(_ rows: [MarketWeekend.Lot], view: MarketWeekend.Lens) -> Bool {
        guard lots > 0, lots == rows.count else { return false }
        if view == .bids {
            guard let bids, let perLot, let people, let unidentified, unidentified >= 0,
                  let activeShare, let active, let logged, missing == lots - logged, quiet == logged - active,
                  abs(activeShare - 100 * Double(active) / Double(lots)) <= 0.00001,
                  pairBids == (rows.count >= 2 ? rows.prefix(2).reduce(0, { $0 + ($1.ticks?.count ?? 0) }) : nil),
                  bids == rows.reduce(0, { $0 + ($1.ticks?.count ?? 0) }),
                  late == rows.reduce(0, { $0 + ($1.late ?? 0) }),
                  people >= rows.compactMap(\.people).max() ?? 0, people <= bids - unidentified else { return false }
            return abs(perLot - Double(bids) / Double(lots)) <= 0.000001 &&
                active == rows.filter { $0.ticks?.isEmpty == false }.count &&
                logged == rows.filter { $0.logged == true }.count
        }
        let amounts = rows.compactMap(\.usd)
        guard let sold, let unsold, known == sold + unsold, unknown == lots-sold-unsold,
              sold == rows.filter({ $0.outcome == "sold" }).count,
              unsold == rows.filter({ $0.outcome == "unsold" }).count, priced == amounts.count,
              amounts.isEmpty == (volume == nil), abs((volume ?? 0) - amounts.reduce(0, +)) <= 0.005 else { return false }
        if sold + unsold == 0 { return sellThrough == nil }
        guard let sellThrough else { return false }
        return abs(sellThrough - 100 * Double(sold) / Double(sold + unsold)) <= 0.00001
    }
}
