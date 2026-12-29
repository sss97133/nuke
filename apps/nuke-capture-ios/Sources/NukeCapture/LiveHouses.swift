// LiveHouses.swift — the open lots of the other auction houses, beside Bring a Trailer's board.
//
// The web's rules (nuke_frontend useMarketPulse.ts): market_pulse_live_houses is a second read with its own
// 14-slot row (house and currency in slots 12 and 13), it carries no similar-sales band, and either read can fail
// without taking the other down. LiveBoard stays Bring a Trailer's own board; only the Live board and Explore merge
// the two. A lot the two reads share is shown once, as Bring a Trailer's row (the web has no rule for this).

import Foundation

extension CodingUserInfoKey {
    /// Set when the rows being decoded are market_pulse_live_houses rows: slots 12 and 13 are house and currency.
    static let houseRows = CodingUserInfoKey(rawValue: "nuke.live.houseRows")!
}

struct LiveHouses: Decodable {
    struct House: Decodable {
        let house: String
        let label: String?
        let on_board: Bool?
        let read_at: String?
    }
    struct MissingBoard: LocalizedError { var errorDescription: String? { "Missing auction house board" } }

    let auctions: [LiveAuction]
    let skippedRows: Int
    /// The weekly series can include a house whose current lot list the server has withheld.
    /// A reported, empty list is different from the absence of that list.
    let reporting: Set<String>
    /// A withheld lot list can also disappear from the next weekly chart snapshot.
    /// Keep the explicit exclusion visible even when both sets omit its lots.
    private let withheld: [String: String]

    func excludedLabels(chartHouses: [String]) -> [String] {
        let missing = Set(chartHouses).union(withheld.keys)
            .subtracting(reporting).subtracting(["bringatrailer", ""])
        return missing.map { withheld[$0] ?? Self.name($0) }.sorted()
    }


    /// The RPC names this read_at. Its definition is max(vehicles.updated_at) per house.
    let recordWrites: [String: Date]

    private enum CodingKeys: String, CodingKey { case houses, auctions }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard c.contains(.auctions), let rows = try? c.decode(LossyArray<LiveAuction>.self, forKey: .auctions)
        else { throw MissingBoard() }
        let houses = (try? c.decode(LossyArray<House>.self, forKey: .houses))?.elements ?? []
        let byHouse = Dictionary(houses.map { ($0.house, $0) }, uniquingKeysWith: { first, _ in first })
        withheld = byHouse.filter { $0.value.on_board == false }
            .mapValues { Self.name($0.house, label: $0.label) }
        recordWrites = byHouse.filter { $0.value.on_board != false }.compactMapValues { ProfileClock.date($0.read_at) }
        auctions = rows.elements.compactMap { row in
            guard let house = row.house, byHouse[house]?.on_board != false else { return nil }
            var lot = row
            lot.houseName = Self.name(house, label: byHouse[house]?.label)
            return lot
        }
        reporting = Set(byHouse.compactMap { $0.value.on_board == true ? $0.key : nil })
            .union(auctions.compactMap(\.house))
        skippedRows = rows.skipped
    }

    static func name(_ house: String, label: String? = nil) -> String {
        switch house {
        case "bringatrailer": return "Bring a Trailer"
        case "collecting-cars": return "Collecting Cars"
        case "pcarmarket": return "PCarMarket"
        case "cars-and-bids": return "Cars & Bids"
        default: return label.flatMap { $0.isEmpty ? nil : $0 } ?? house
        }
    }

    static func decode(_ data: Data) throws -> LiveHouses {
        try BoardContract.check(data, columns: BoardContract.houseColumns)
        let decoder = JSONDecoder()
        decoder.userInfo[.houseRows] = true
        return try decoder.decode(LiveHouses.self, from: data)
    }

    private static let cache = Cache()
    private actor Cache {
        var held: (board: LiveHouses, at: Date)?
        func hold(_ board: LiveHouses) { held = (board, Date()) }
    }

    static func fetch(maxAge: TimeInterval = 30) async throws -> LiveHouses {
        if let held = await cache.held, LiveBoard.shouldReuseCache(cachedAt: held.at, maxAge: maxAge) { return held.board }
        let res = try await SupabaseService.client.rpc("market_pulse_live_houses").execute()
        ServerClock.observe(dateHeader: res.response.value(forHTTPHeaderField: "Date"))
        let board = try decode(res.data)
        await cache.hold(board)
        return board
    }

    /// The other houses' open lots as Explore cards, mapped off the main thread.
    static func readCards(bypassCache: Bool) async -> Result<[(item: ExploreFeedItem, lot: LiveAuction)], Error> {
        do {
            let houses = try await fetch(maxAge: bypassCache ? 0 : 30)
            return .success(LiveBoard.open(houses.auctions, at: Date()).map { (ExploreFeedItem.from($0), $0) })
        } catch { return .failure(error) }
    }

    /// One population: each lot id once, Bring a Trailer's row first, then the earliest to end; ending soonest first.
    static func merge(bat: [LiveAuction], houses: [LiveAuction]) -> [LiveAuction] {
        func byEnd(_ lots: [LiveAuction]) -> [LiveAuction] {
            lots.sorted { ($0.endsAtDate ?? .distantFuture) < ($1.endsAtDate ?? .distantFuture) }
        }
        guard !houses.isEmpty else { return bat }
        var seen = Set<String>()
        return byEnd((bat + byEnd(houses)).filter { seen.insert($0.id.lowercased()).inserted })
    }
}

/// A bid in the currency its house recorded. The phone converts nothing, and only US dollars print a dollar sign.
enum LiveMoney {
    static func verifiedCode(_ raw: String?) -> String {
        guard let raw, raw != "XXX", raw.utf8.count == 3,
              raw.utf8.allSatisfy({ (65...90).contains($0) }) else { return "" }
        return raw
    }

    static func text(_ n: Double?, currency: String, compact: Bool = false) -> String {
        guard let n, n.isFinite else { return "—" }
        let usd: String
        if !compact && n.rounded() != n {
            usd = "$" + n.formatted(.number.precision(.fractionLength(0...2)))
        } else {
            usd = LiveBoardView.bidNumber(n, compact: compact)
        }
        guard currency != "USD", usd.hasPrefix("$") else { return usd }
        if currency.isEmpty { return String(usd.dropFirst()) }
        let mark: String
        switch currency {
        case "GBP": mark = "£"
        case "EUR": mark = "€"
        case "JPY": mark = "¥"
        default: mark = currency + " "
        }
        return mark + usd.dropFirst()
    }

    /// The row's currency code; a row that names none is US dollars, as the web reads it.
    static func code(_ raw: String?) -> String {
        let code = (raw ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        return code.isEmpty ? "USD" : code
    }
}

/// What the Live board draws from its lots under the current filters. Worked out once when a read lands or a filter
/// changes, not on every body pass: the board holds about 3,000 lots.
struct LiveSelection {
    struct Filter: Equatable {
        var make: String? = nil
        var decade: String? = nil
        var window: LiveAuctionWindow = .all
        var range: LiveBidRange = .all
        var order: LiveAuctionOrder = .ending
    }

    let openCount: Int
    /// Open lots per house, Bring a Trailer first, then most lots first.
    let houseCounts: [(name: String, count: Int)]
    let windowCounts: [LiveAuctionWindow: Int]
    let windowedCount: Int
    let ranges: Set<LiveBidRange>
    let lots: [LiveAuction]
    let mapped: [LiveAuction]
    let estimates: Int
    /// Earlier baselines may mix units. Suppress the week comparison when this board includes other bids.
    let batBids: Double
    let hasOtherBatBids: Bool
    private let index: [String: Int]

    init(open: [LiveAuction], filter: Filter, finish: FinishBoard?, now: Date) {
        var counts: [LiveAuctionWindow: Int] = [:]
        var houses: [String: Int] = [:]
        var ranges = Set<LiveBidRange>()
        var windowed = 0, estimates = 0, bids = 0.0, otherBids = false
        var picked: [LiveAuction] = [], mapped: [LiveAuction] = []
        let clock = ServerClock.now(now)
        for lot in open {
            houses[lot.houseName ?? "", default: 0] += 1
            if lot.house == nil, let bid = lot.currentBid, bid > 0 {
                if lot.currency == "USD" { bids += bid }
                else { otherBids = true }
            }
            let inWindow = filter.window.includes(lot, at: now)
            let inRange = filter.range.includes(lot)
            if inWindow && inRange { mapped.append(lot) }
            guard filter.make == nil || LiveInventory.make(lot) == filter.make,
                  filter.decade == nil || LiveInventory.decade(lot) == filter.decade else { continue }
            for window in LiveAuctionWindow.allCases where window.includes(lot, at: now) { counts[window, default: 0] += 1 }
            guard inWindow else { continue }
            windowed += 1
            ranges.insert(LiveBidRange.range(of: lot))
            guard inRange else { continue }
            picked.append(lot)
            if finish?.currentEstimate(for: lot, now: clock) != nil { estimates += 1 }
        }
        openCount = open.count
        houseCounts = houses.map { (name: $0.key, count: $0.value) }.sorted { a, b in
            if a.name.isEmpty != b.name.isEmpty { return a.name.isEmpty }
            return a.count == b.count ? a.name < b.name : a.count > b.count
        }.map { ($0.name.isEmpty ? LiveHouses.name("bringatrailer") : $0.name, $0.count) }
        windowCounts = counts
        windowedCount = windowed
        self.ranges = ranges
        lots = filter.order.sorted(picked)
        self.mapped = mapped
        self.estimates = estimates
        batBids = bids
        hasOtherBatBids = otherBids
        index = Dictionary(lots.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func after(_ lot: LiveAuction, count: Int) -> ArraySlice<LiveAuction> {
        guard let i = index[lot.id] else { return [] }
        return lots.dropFirst(i + 1).prefix(count)
    }
}
