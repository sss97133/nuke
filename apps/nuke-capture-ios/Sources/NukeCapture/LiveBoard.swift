// LiveBoard.swift — the open board, read from the same door as the web Market tab.
//
// nuke.ag's Market tab stands on `market_pulse_live()` for open lots: one call, the whole board,
// with the clock it was read at (`synced_at`) and the sentence naming its source. The rows are
// compact positional arrays (supabase/migrations/20260927193000_market_pulse_live_board.sql);
// nuke_frontend/src/pages/market/useMarketPulse.ts is the web's decoder and this file keeps the
// same positions. The phone shows the board as a list that ends soonest first, with the count,
// the source and the clock above it, so "one spot for listings" (owner anchor O15) is one spot
// on the phone too: the same population, the same clock, nothing invented in between.

import SwiftUI
import Supabase
import CoreFoundation

/// One open lot, as the board returns it.
struct LiveAuction: Decodable, Identifiable, Hashable {
    let id: String
    let year: Int?
    let make: String?
    let model: String?
    private(set) var currentBid: Double?
    /// Bids so far, as the house's reader recorded them. Nil when it didn't, and on a Bring a Trailer lot.
    private(set) var bidCount: Int? = nil
    /// What the lot opens at while nobody has bid. Never a bid.
    private(set) var openingPrice: Double? = nil
    /// When the house's reader last read this lot. Nil when no read is on record, on an older board and on a
    /// Bring a Trailer lot.
    private(set) var readAt: Date? = nil
    /// Only when the board says so: a count of zero, or the 0 Bring a Trailer's board carries before the first bid.
    var hasNoBids: Bool { (currentBid ?? 0) <= 0 && (bidCount == 0 || (house == nil && currentBid == 0)) }
    /// The row's line when it has no bid to print. The board withholds the bid and the count once its last read
    /// is older than the house allows, and somebody may have bid since: say when it was checked, not that nobody has.
    func noBidLine(now: Date) -> String {
        let reserve = noReserve ? "no reserve" : nil
        if let checked = bidChecked(now: now) { return [checked, reserve].compactMap { $0 }.joined(separator: " · ") }
        return ["No bids yet", openingPrice.map { "opens at " + LiveMoney.text($0, currency: currency) }, reserve]
            .compactMap { $0 }.joined(separator: " · ")
    }
    /// When a withheld bid was last checked; nil for a lot nobody has bid on and where no read is on record.
    func bidChecked(now: Date) -> String? { hasNoBids ? nil : readAt.map { "Bid checked " + ExploreAnalytics.ago($0, now: now) } }
    private(set) var endsAt: String?
    let updatedAt: String?
    let listedAt: String?
    let imageUrl: String?
    let noReserve: Bool
    let listingUrl: String?
    let title: String?
    /// Expected-price band from comparable sales on the lot's model page; nil when the lot is not priced.
    /// Parsed once at decode time: the list sorts on it, and parsing an ISO string per
    /// comparison cost about 100 ms of main thread per evaluation over 1,100 lots.
    private(set) var endsAtDate: Date?
    let listedAtDate: Date?
    /// The expected-price band (positions 12 to 16) from comparable BaT sales on the lot's model
    /// page (scripts/market/live-bands.mjs), present only when p10, p50 and p90 all came, as
    /// useMarketPulse.ts maps it. The web renders it inside the heat reading, not as a graded
    /// band on the row; the phone does the same.
    struct Band: Hashable { let p10: Double; let p50: Double; let p90: Double; let tier: String; let comps: Int }
    private(set) var band: Band?
    /// The auction house on a market_pulse_live_houses row; nil on a Bring a Trailer row, which names none.
    let house: String?
    /// The house's name as shown; set by LiveHouses from the read's own house list.
    var houseName: String? = nil
    /// The unit on this appearance. An empty code leaves an unverified amount unmarked.
    private(set) var currency: String

    /// One row is a positional array; a value whose type drifted is read as missing, never
    /// as a reason to drop the whole board (the web coerces with Number()).
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        // Each helper consumes exactly one position. A null is consumed by decodeNil; a value of
        // the wrong type is consumed by AnyValue. (The first version used decodeIfPresent under
        // `try?`, whose flattened nil could not tell "null" from "threw", so a null was consumed
        // twice and every field after it shifted one place: a lot with no image URL read its
        // listing URL as its title and its band one position off. Caught by the band test, 2026-10-13.)
        // A value of the wrong shape, scalar or not, is consumed by a reader that reads nothing
        // (AnyValue), so the next helper always sees the next position (review round two, 2026-10-13:
        // an object in a slot had emptied the rest of the row).
        func skip() { _ = try? c.decode(AnyValue.self) }
        func str() -> String? {
            if (try? c.decodeNil()) == true { return nil }
            if let s = try? c.decode(String.self) { return s }
            skip(); return nil
        }
        /// A finite number, from a number or a numeric string; "nan", "inf" and 1e400 read as missing.
        func num() -> Double? {
            if (try? c.decodeNil()) == true { return nil }
            if let d = try? c.decode(Double.self) { return d.isFinite ? d : nil }
            if let s = try? c.decode(String.self) { return Double(s).flatMap { $0.isFinite ? $0 : nil } }
            skip(); return nil
        }
        /// An integer only when in range, so a huge value never traps in Int(_:).
        func int() -> Int? { num().flatMap { abs($0) < 1e15 ? Int($0) : nil } }
        func bool() -> Bool {
            if (try? c.decodeNil()) == true { return false }
            if let b = try? c.decode(Bool.self) { return b }
            skip(); return false
        }
        let houseRow = decoder.userInfo[.houseRows] as? Bool == true
        id = try c.decode(String.self)
        year = int()
        let rowMake = str()
        make = houseRow ? rowMake?.uppercased() : rowMake   // the web uppercases these too
        model = str()
        currentBid = num()
        endsAt = str()
        updatedAt = str()
        listedAt = str()
        imageUrl = str()
        noReserve = bool()
        listingUrl = str()
        title = str()
        if houseRow {
            house = str()
            currency = LiveMoney.code(str())
            // Sent after the first 14 slots since 20261230051500. An older board ends before them.
            if !c.isAtEnd { bidCount = int() }
            if !c.isAtEnd { openingPrice = num() }
            if !c.isAtEnd { readAt = ProfileClock.date(str()) }
            band = nil
            endsAtDate = ProfileClock.date(endsAt)
            listedAtDate = ProfileClock.date(listedAt)
            return
        }
        house = nil
        currency = "USD"
        let p10 = num(), p50 = num(), p90 = num(), tier = str(), comps = int()
        if let p10, let p50, let p90 { band = Band(p10: p10, p50: p50, p90: p90, tier: tier ?? "", comps: comps ?? 0) } else { band = nil }
        endsAtDate = ProfileClock.date(endsAt)
        listedAtDate = ProfileClock.date(listedAt)
    }

    /// One vehicle can be offered again under another currency. Resolve the
    /// exact URL from this reading, before presenting prices or matching bids.
    fileprivate func priced(using units: [String: String]) -> Self {
        var lot = self
        var url = listingUrl ?? ""
        while url.hasSuffix("/") { url.removeLast() }
        lot.currency = url.isEmpty ? "" : units[url] ?? ""
        if lot.currency != "USD" { lot.band = nil }
        return lot
    }

    /// MarketTape has already checked the auction, source clocks and amount. Apply to a
    /// copy only. Keep the underlying record clock distinct from the newer source event.
    func withNewerReport(_ report: MarketTape.Receipt) -> Self {
        var lot = self
        lot.currentBid = report.amount
        if let original = endsAtDate, let raw = report.end_at ?? report.listing_end_at,
           let extended = ProfileClock.date(raw), extended > original {
            lot.endsAt = raw
            lot.endsAtDate = extended
        }
        return lot
    }

    // ─── Hot / cold: the bid against where comparable sales usually sit at this point in the
    // auction, exactly MarketPulse.tsx heatOf (#1064): the curve gives, per price tier, the median
    // share of the final price that sold cars had been bid to with this many hours left; typical
    // now = band p50 × that share; hot at 1.25× typical or more, cold at 0.8× or less; past 120 h
    // the curve rests on thin early data, so no verdict. The track record of lots tagged this way
    // is typed into the web page today, not carried by any read; the phone shows the tag and the
    // reading and leaves that sentence until a read carries it (market lane, 2026-10-13).
    struct Heat {
        enum State { case hot, cold, inLine }
        let ratio: Double, state: State, typicalNow: Double, share: Double, hoursLeft: Double
    }
    static let heatMaxHours = 120.0, hotAt = 1.25, coldAt = 0.8

    func heat(curve: BidCurve?, at now: Date) -> Heat? {
        guard let curve, let band, let bid = currentBid, bid.isFinite, bid > 0, let ends = endsAtDate else { return nil }
        let hoursLeft = ends.timeIntervalSince(now) / 3600
        guard hoursLeft > 0, hoursLeft <= Self.heatMaxHours else { return nil }
        guard let share = curve.share(tier: band.tier, hours: hoursLeft), share > 0, band.p50 > 0 else { return nil }
        let typical = band.p50 * share
        let ratio = bid / typical
        return Heat(ratio: ratio, state: ratio >= Self.hotAt ? .hot : ratio <= Self.coldAt ? .cold : .inLine,
                    typicalNow: typical, share: share, hoursLeft: hoursLeft)
    }

    /// Only a row with a real vehicle id can navigate; a malformed id is skipped, never replaced by a random one.
    var vehicleUUID: UUID? { UUID(uuidString: id) }

    /// The listing's own title, else the identity the board carries. BaT publishes titles
    /// with HTML entities ("Chairs &#038; Flares"); the few that occur are decoded here.
    var headline: String {
        if let t = title, !t.isEmpty { return Self.decodeEntities(t) }
        return [year.map(String.init), make, model].compactMap { $0 }.joined(separator: " ")
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        for (code, ch) in [("&#215;", "×"), ("&#038;", "&"), ("&amp;", "&"), ("&#8217;", "\u{2019}"), ("&#8216;", "\u{2018}"),
                           ("&#8220;", "\u{201C}"), ("&#8221;", "\u{201D}"), ("&quot;", "\""), ("&#039;", "'"),
                           ("&lt;", "<"), ("&gt;", ">"), ("&#8211;", "\u{2013}"), ("&#8212;", "\u{2014}"), ("&#8242;", "\u{2032}"), ("&#8243;", "\u{2033}")] {
            out = out.replacingOccurrences(of: code, with: ch)
        }
        return out
    }
}

/// A value of any JSON shape, consumed and discarded when a position is not what the row promised.
struct AnyValue: Decodable { init(from decoder: Decoder) throws {} }

/// An array whose undecodable elements are skipped and counted instead of failing the whole array.
struct LossyArray<Element: Decodable>: Decodable {
    let elements: [Element]
    let skipped: Int
    private struct Any_: Decodable { init(from decoder: Decoder) throws {} }
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [Element] = []
        var bad = 0
        while !c.isAtEnd {
            if let e = try? c.decode(Element.self) { out.append(e) } else { _ = try? c.decode(Any_.self); bad += 1 }
        }
        elements = out; skipped = bad
    }
}

/// The board: its clock, its source sentence and its lots.
/// Per price tier, [hours left, median share of the final price bid by then], hours descending.
/// Measured on 36,700 BaT sales (migration 20260927230000). A malformed curve reads as absent.
struct BidCurve: Decodable {
    let tiers: [String: [[Double]]]
    init(from decoder: Decoder) throws {
        tiers = (try? decoder.singleValueContainer().decode([String: [[Double]]].self)) ?? [:]
    }
    /// The web's curveAt: clamp to the measured hours, interpolate between the two marks around it.
    func share(tier: String, hours: Double) -> Double? {
        guard let pts = tiers[tier], !pts.isEmpty, pts.allSatisfy({ $0.count >= 2 }) else { return nil }
        let h = max(pts[pts.count - 1][0], min(pts[0][0], hours))
        for i in 0..<(pts.count - 1) {
            let (h1, v1, h2, v2) = (pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1])
            if h <= h1, h >= h2, h1 != h2 { return v1 + ((v2 - v1) * (h1 - h)) / (h1 - h2) }
        }
        return pts[pts.count - 1][1]
    }
}

/// The board a week ago (BAT-LIVE-BIDS index reading): bids across the board and the lot count
/// at that hour, from the live reading or rebuilt from BaT bid history ("archive").
struct WeekAgo: Decodable {
    let at: String?, bids: Double?, n: Int?, source: String?
    private enum K: String, CodingKey { case at, bids, n, source }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        at = try? c.decodeIfPresent(String.self, forKey: .at)
        bids = (try? c.decodeIfPresent(Double.self, forKey: .bids)) ?? nil
        n = (try? c.decodeIfPresent(Int.self, forKey: .n)) ?? nil
        source = try? c.decodeIfPresent(String.self, forKey: .source)
    }
}
struct Baseline: Decodable {
    let week_ago: WeekAgo?
    private enum K: String, CodingKey { case week_ago }
    init(from decoder: Decoder) throws {
        week_ago = (try? decoder.container(keyedBy: K.self).decodeIfPresent(WeekAgo.self, forKey: .week_ago)) ?? nil
    }
}

struct LiveBoard: Decodable {
    let synced_at: String?
    let source: String?
    let curve: BidCurve?
    let baseline: Baseline?
    let auctions: [LiveAuction]
    let skippedRows: Int
    var weekAgo: WeekAgo? { baseline?.week_ago.flatMap { $0.bids == nil ? nil : $0 } }

    private enum CodingKeys: String, CodingKey { case synced_at, source, auctions, curve, baseline, bid_units }

    private struct UnitCode: Decodable {
        let value: String
        init(from decoder: Decoder) throws {
            let code = try? decoder.singleValueContainer().decode(String.self)
            value = LiveMoney.verifiedCode(code)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        synced_at = try c.decodeIfPresent(String.self, forKey: .synced_at)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        curve = try c.decodeIfPresent(BidCurve.self, forKey: .curve)
        baseline = try c.decodeIfPresent(Baseline.self, forKey: .baseline)
        let rows = try c.decode(LossyArray<LiveAuction>.self, forKey: .auctions)
        skippedRows = rows.skipped
        if c.contains(.bid_units) {
            let codes = (try? c.decode([String: UnitCode].self, forKey: .bid_units)) ?? [:]
            let units = codes.mapValues(\.value)
            auctions = rows.elements.map { $0.priced(using: units) }
        } else {
            // Boards recorded before the unit map retain their original contract.
            auctions = rows.elements
        }
    }

    /// `synced_at` is max(vehicles.updated_at) over live rows: the last record write by any
    /// writer, not the source read time (which the board does not carry). The web says both;
    /// so does the phone, and warns when that write clock is more than 45 minutes behind.
    var syncedAtDate: Date? { ProfileClock.date(synced_at) }
    static let staleAfter: TimeInterval = 45 * 60

    /// Lots still open at `now`, the web's count (`endsAt > now`): a lot that closed since the
    /// last poll is not an open lot, and neither is one with no recorded end time (the web's
    /// `Date.parse(null) > now` is false).
    func open(at now: Date) -> [LiveAuction] { Self.open(auctions, at: now) }

    static func open(_ lots: [LiveAuction], at now: Date) -> [LiveAuction] {
        #if DEBUG
        let now = CardListingVenueFixture.replayTime ?? now
        #endif
        return lots.filter { lot in
            guard let end = lot.endsAtDate else { return false }
            return end > now
        }
    }

    /// The population line (fleet-relative reporting): how many open lots, the record clock
    /// and what it is, the source read time's absence, and a lag warning when it applies.
    func coverageSentence(at now: Date) -> String {
        (["\(open(at: now).count.formatted()) open lots"] + recordParts(at: now)).joined(separator: " · ")
    }

    /// The record clock and its caveats, without the lot count.
    func recordParts(at now: Date) -> [String] {
        var parts = Self.recordClock(syncedAtDate, at: now)
        if skippedRows > 0 { parts.append(skippedRows == 1 ? "1 unreadable row skipped" : "\(skippedRows) unreadable rows skipped") }
        return parts
    }

    static func recordClock(_ write: Date?, at now: Date) -> [String] {
        let clock = write?.formatted(.dateTime.month(.abbreviated).day().hour().minute()) ?? "unavailable"
        var parts = ["record updated \(clock)", "source check time unavailable"]
        if let write, now.timeIntervalSince(write) > staleAfter {
            parts.append("latest record update over 45 minutes old")
        }
        return parts
    }

    // One read per 30 seconds across lens switches, as the web caches it (useMarketPulse staleTime).
    // A user-initiated Browse refresh passes maxAge 0 so this cache cannot satisfy the pull.
    private static var cached: (board: LiveBoard, at: Date)?
    /// The 30-second board cache is for lens switches, not for a user-initiated refresh.
    /// A maxAge of 0 (or a missing cache) always re-queries.
    static func shouldReuseCache(cachedAt: Date?, now: Date = Date(), maxAge: TimeInterval) -> Bool {
        guard maxAge > 0, let cachedAt else { return false }
        return now.timeIntervalSince(cachedAt) < maxAge
    }
    static func fetch(maxAge: TimeInterval = 30) async throws -> LiveBoard {
        if shouldReuseCache(cachedAt: cached?.at, maxAge: maxAge), let c = cached { return c.board }
        let res = try await SupabaseService.client.rpc("market_pulse_live").execute()
        ServerClock.observe(dateHeader: res.response.value(forHTTPHeaderField: "Date"))
        try BoardContract.check(res.data)       // a renamed or moved slot stops the read (BoardContract.swift)
        let board = try JSONDecoder().decode(LiveBoard.self, from: res.data)
        cached = (board, Date())
        return board
    }
}

/// The server's clock as the phone sees it: the offset between the HTTP Date header of the board read and the
/// phone's clock. Countdowns tick on the phone against this, so a phone whose clock is off still counts down to
/// the recorded end. The header is whole seconds, so an offset under 2 s is treated as none.
enum ServerClock {
    private(set) static var offset: TimeInterval = 0

    static func now(_ device: Date = Date()) -> Date {
        #if DEBUG
        if let replay = CardListingVenueFixture.replayTime { return replay }
        #endif
        return device.addingTimeInterval(offset)
    }

    static func observe(dateHeader: String?, at device: Date = Date()) {
        guard let header = dateHeader, let server = parse(header) else { return }
        offset = measured(server: server, device: device)
    }

    static func measured(server: Date, device: Date) -> TimeInterval {
        let o = server.timeIntervalSince(device)
        return abs(o) < 2 ? 0 : o
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    /// RFC 7231 IMF-fixdate ("Mon, 23 Nov 2026 23:53:34 GMT").
    static func parse(_ header: String) -> Date? { formatter.date(from: header) }
}

// MARK: - Model 32/33 Live Finish Estimates (useFinishEstimates.ts twin)

struct FinishEstimate: Equatable {
    let vehicleId: String
    let estimate: Double
    let low: Double
    let high: Double
    let grade: String? // "A", "B", "C"
    let coverage: Double?
    let sentence: String?
    let estimatedAt: Date
    let bidAtEstimate: Double?
    let compsThrough: String?
    /// The estimating model's name or number as the board reports it (nil when the column is absent).
    var model: String? = nil
    /// The factor breakdown as plain "name: value" lines, in the board's own terms.
    var factors: [String] = []
}

struct FinishAnalog: Equatable, Identifiable {
    let url: String?
    let title: String
    let closed: String?
    let bid: Double?
    let finalPrice: Double?
    let outcome: String?
    var id: String { "\(title)|\(closed ?? "")|\(url ?? "")" }

    /// The model records the last bid separately from whether the lot sold.
    var recordedResult: String? {
        let bid = finalPrice.flatMap { $0.isFinite && $0 > 0 ? "Final bid " + AskPlacement.dollars($0) : nil }
        let raw = outcome?.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = raw.flatMap { $0.isEmpty ? nil : "Outcome: " + String($0.prefix(80)) }
        let parts = [bid, result ?? (bid == nil ? nil : "Outcome not recorded")].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct FinishBoard: Equatable {
    let fresh: Bool
    let writerAt: Date?
    let byId: [String: FinishEstimate]

    /// The writer's heartbeat is global. A particular lot can still have an old
    /// reading, or a reading made before its latest recorded bid.
    static func isRecent(_ date: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(date)
        return age >= -60 && age < 2 * 60 * 60
    }

    func currentEstimate(for id: String, bid: Double?, now: Date = ServerClock.now()) -> FinishEstimate? {
        guard fresh, let writerAt, Self.isRecent(writerAt, now: now),
              let estimate = byId[id], Self.isRecent(estimate.estimatedAt, now: now),
              let bid, bid.isFinite, bid > 0, let estimatedBid = estimate.bidAtEstimate,
              estimatedBid.isFinite, estimatedBid == bid else { return nil }
        return estimate
    }

    /// The other houses' lots carry no estimate on the phone: their rows show no band and no verdict.
    func currentEstimate(for lot: LiveAuction, now: Date = ServerClock.now()) -> FinishEstimate? {
        lot.house == nil && lot.currency == "USD" ? currentEstimate(for: lot.id, bid: lot.currentBid, now: now) : nil
    }
    func currentEstimate(for item: ExploreFeedItem, now: Date = ServerClock.now()) -> FinishEstimate? {
        guard item.house == nil, item.currency == "USD", let id = item.lotId else { return nil }
        return currentEstimate(for: id, bid: item.amount, now: now)
    }

    static func decode(_ data: Data) -> FinishBoard {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return FinishBoard(fresh: false, writerAt: nil, byId: [:])
        }
        let fresh = (obj["fresh"] as? Bool) == true
        let writerAt = (obj["writer_at"] as? String).flatMap(ProfileClock.date)
        let cols = (obj["columns"] as? [Any])?.map { String(describing: $0) } ?? []
        func at(_ name: String) -> Int? { cols.firstIndex(of: name) }
        func num(_ x: Any?) -> Double? {
            if let d = x as? Double, d.isFinite { return d }
            if let i = x as? Int { return Double(i) }
            if let s = x as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty, let d = Double(s), d.isFinite { return d }
            return nil
        }
        func str(_ x: Any?) -> String? {
            guard let s = x as? String else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        var byId: [String: FinishEstimate] = [:]
        if fresh, let rows = obj["rows"] as? [[Any]] {
            for row in rows {
                func get(_ name: String) -> Any? {
                    guard let idx = at(name), idx < row.count else { return nil }
                    return row[idx]
                }
                guard let id = str(get("vehicle_id")),
                      let est = num(get("estimate")),
                      let lo = num(get("low")),
                      let hi = num(get("high")),
                      let estAtStr = str(get("estimated_at")),
                      let estAt = ProfileClock.date(estAtStr),
                      lo <= est, est <= hi else { continue }
                let gRaw = str(get("grade"))
                let grade = (gRaw == "A" || gRaw == "B" || gRaw == "C") ? gRaw : nil
                byId[id] = FinishEstimate(
                    vehicleId: id,
                    estimate: est,
                    low: lo,
                    high: hi,
                    grade: grade,
                    coverage: num(get("coverage")),
                    sentence: str(get("sentence")),
                    estimatedAt: estAt,
                    bidAtEstimate: num(get("bid_at_estimate")),
                    compsThrough: str(get("comps_through")),
                    model: modelText(get("model")),
                    factors: factorLines(get("factors"))
                )
            }
        }
        return FinishBoard(fresh: fresh, writerAt: writerAt, byId: byId)
    }

    static func modelText(_ raw: Any?) -> String? {
        if let s = raw as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let i = raw as? Int { return String(i) }
        return nil
    }

    /// The factor column as "name: value" lines. A dictionary of scalars is read in key order; an array holds
    /// strings or objects with a name and a value. Anything else reads as no factors.
    static func factorLines(_ raw: Any?) -> [String] {
        func scalar(_ x: Any?) -> String? {
            if let d = x as? Double, d.isFinite { return d.formatted(.number.precision(.fractionLength(0...3))) }
            if let i = x as? Int { return String(i) }
            if let s = x as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s }
            return nil
        }
        func pretty(_ k: String) -> String { k.replacingOccurrences(of: "_", with: " ") }
        if let d = raw as? [String: Any] {
            return d.keys.sorted().compactMap { k in scalar(d[k]).map { "\(pretty(k)): \($0)" } }
        }
        if let a = raw as? [Any] {
            return a.compactMap { e -> String? in
                if let s = e as? String, !s.isEmpty { return s }
                guard let o = e as? [String: Any] else { return nil }
                let name = (o["name"] as? String) ?? (o["factor"] as? String) ?? (o["label"] as? String)
                let value = scalar(o["value"] ?? o["effect"] ?? o["weight"])
                guard let name else { return nil }
                return value.map { "\(pretty(name)): \($0)" } ?? pretty(name)
            }
        }
        return []
    }

    static func decodeAnalogs(_ data: Data, vehicleId: String) -> [FinishAnalog] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let analogsMap = obj["analogs"] as? [String: Any],
              let list = analogsMap[vehicleId] as? [[String: Any]] else { return [] }
        func num(_ x: Any?) -> Double? {
            if let d = x as? Double, d.isFinite { return d }
            if let i = x as? Int { return Double(i) }
            if let s = x as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty, let d = Double(s), d.isFinite { return d }
            return nil
        }
        func str(_ x: Any?) -> String? {
            guard let s = x as? String else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        return list.compactMap { o in
            guard let title = str(o["title"]) else { return nil }
            let rawUrl = str(o["url"])
            let validUrl = (rawUrl?.hasPrefix("https://bringatrailer.com/listing/") == true) ? rawUrl : nil
            return FinishAnalog(
                url: validUrl,
                title: title,
                closed: str(o["closed"]),
                bid: num(o["bid"]),
                finalPrice: num(o["final"]),
                outcome: str(o["outcome"])
            )
        }
    }

    static func fetch() async -> FinishBoard? {
        guard let res = try? await SupabaseService.client.rpc("live_finish_estimates").execute() else { return nil }
        return decode(res.data)
    }

    private struct AnalogParams: Encodable { let p_vehicle_ids: [String] }
    static func readAnalogs(vehicleId: String) async throws -> [FinishAnalog] {
        let res = try await SupabaseService.client
            .rpc("live_finish_estimates", params: AnalogParams(p_vehicle_ids: [vehicleId]))
            .execute()
        return decodeAnalogs(res.data, vehicleId: vehicleId)
    }

}

/// A projection returned for one exact, verified auction episode. The ordinary finish board is
/// keyed by vehicle; a vehicle may have another listing, so this read also checks the source URL.
struct EpisodeFinish: Equatable {
    let estimate: FinishEstimate
    let analogs: [FinishAnalog]

    static func canonicalListing(_ raw: String) -> String? {
        let value = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        guard value.range(of: #"^https://bringatrailer\.com/listing/[A-Za-z0-9._~%-]+$"#,
                          options: .regularExpression) != nil else { return nil }
        return value
    }

    static func decode(_ data: Data, vehicleId: String, listingURL: String) -> EpisodeFinish? {
        guard let id = UUID(uuidString: vehicleId)?.uuidString.lowercased(),
              let source = canonicalListing(listingURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["fresh"] as? Bool == true, let rows = obj["rows"] as? [[String: Any]] else { return nil }
        let matching = rows.filter {
            ($0["vehicle_id"] as? String)?.lowercased() == id
                && ($0["listing_url"] as? String).flatMap(canonicalListing) == source
        }
        guard rows.count == 1, matching.count == 1, let row = matching.first,
              let event = row["auction_event_id"] as? String, let eventID = UUID(uuidString: event),
              eventID.uuidString != "00000000-0000-0000-0000-000000000000",
              let model = row["model"] as? Int, model == 32,
              let estimatedAt = (row["estimated_at"] as? String).flatMap(ProfileClock.date) else { return nil }
        func number(_ name: String) -> Double? {
            let raw = row[name]
            if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite { return n.doubleValue }
            if let s = raw as? String, let n = Double(s), n.isFinite { return n }
            return nil
        }
        guard let estimate = number("estimate"), let low = number("low"), let high = number("high"),
              low > 0, low <= estimate, estimate <= high else { return nil }
        let grade = row["grade"] as? String
        let value = FinishEstimate(vehicleId: id, estimate: estimate, low: low, high: high,
                                   grade: ["A", "B", "C"].contains(grade ?? "") ? grade : nil,
                                   coverage: number("coverage"), sentence: row["sentence"] as? String,
                                   estimatedAt: estimatedAt, bidAtEstimate: number("bid_at_estimate"),
                                   compsThrough: row["comps_through"] as? String, model: "32")
        let wrapped: [String: Any] = ["analogs": [id: row["analogs"] as? [[String: Any]] ?? []]]
        guard let analogData = try? JSONSerialization.data(withJSONObject: wrapped) else { return nil }
        return EpisodeFinish(estimate: value, analogs: FinishBoard.decodeAnalogs(analogData, vehicleId: id))
    }

    private struct Lot: Encodable { let vehicle_id: String; let listing_url: String }
    private struct Params: Encodable { let p_lots: [Lot] }
    private enum ReadError: LocalizedError {
        case invalidResponse
        var errorDescription: String? { "The price context response could not be verified." }
    }

    static func read(vehicleId: String, listingURL: String) async throws -> EpisodeFinish? {
        guard let id = UUID(uuidString: vehicleId)?.uuidString.lowercased(),
              let source = canonicalListing(listingURL) else { return nil }
        let params = Params(p_lots: [Lot(vehicle_id: id, listing_url: source)])
        let data = try await SupabaseService.client.rpc("live_finish_episode_estimates", params: params).execute().data
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fresh = obj["fresh"] as? Bool, let rows = obj["rows"] as? [[String: Any]] else {
            throw ReadError.invalidResponse
        }
        if rows.isEmpty { return nil }
        guard fresh, let value = decode(data, vehicleId: id, listingURL: source) else { throw ReadError.invalidResponse }
        return value
    }
}

// MARK: - Auction Calendar (useAuctionCalendar.ts twin)

struct AuctionCalendar: Decodable, Equatable {
    struct RunDay: Decodable, Equatable, Identifiable {
        let day: String
        let lots: Int
        var id: String { day }
    }
    struct PriorSale: Decodable, Equatable {
        let sale_key: String
        let lots: Int
        let vehicle_lots: Int?
        let sold: Int?
        let bid_goes_on: Int?
        let median_price: Double?
        let ends_on: String?
    }
    struct CalendarSale: Decodable, Equatable, Identifiable {
        let house: String
        let sale_key: String
        let sale_name: String
        let location: String?
        let starts_on: String
        let ends_on: String
        let lots: Int
        let seen_before: Int
        let no_reserve: Int
        let first_seen_at: String?
        let first_seen_7d: Int
        let updated_at: String?
        let run_days: [RunDay]
        let lots_listed: Int?
        let listed_at: String?
        let prior_sale: PriorSale?

        var id: String { "\(house)|\(sale_key)" }
    }
    struct UnplacedSale: Decodable, Equatable, Identifiable {
        let house: String
        let sale_key: String
        let sale_name: String
        let lots_listed: Int
        let listed_at: String?
        var id: String { "\(house)|\(sale_key)" }
    }
    struct PriorResult: Decodable, Equatable, Identifiable {
        let house: String
        let on: String?
        let outcome: String
        let amount: Double?
        let currency: String?
        let basis: String?
        let url: String?
        var id: String { "\(house)|\(on ?? "")|\(outcome)|\(amount ?? 0)" }
    }
    struct RosterLot: Decodable, Equatable, Identifiable {
        let event_id: String
        let vehicle_id: String
        let source_url: String?
        let lot_number: String?
        let run_on: String
        let year: Int?
        let make: String?
        let model: String?
        let image: String?
        let vin_present: Bool?
        let has_reserve: Bool?
        let estimate_low: Double?
        let estimate_high: Double?
        let currency: String?
        let first_seen_at: String?
        let prior: [PriorResult]?

        var id: String { event_id }
        var vehicleUUID: UUID? { UUID(uuidString: vehicle_id) }
        var title: String {
            let ym = [year.map(String.init), make, model].compactMap { $0 }.joined(separator: " ")
            return ym.isEmpty ? "Consigned lot" : ym
        }
    }
    struct Roster: Decodable, Equatable {
        let house: String
        let sale_key: String
        let lots: Int
        let offset: Int
        let rows: [RosterLot]
    }
    struct Population: Decodable, Equatable {
        let lots: Int
        let sales: Int
        let houses: Int
        let seen_before: Int
        let no_reserve: Int
        let first_seen_7d: Int
        let updated_at: String?
        let listed: Int?
        /// Snapshot of the lot read model, distinct from the source-write and request clocks.
        let lots_built_at: String?
    }

    let as_of: String
    let horizon_days: Int
    let population: Population
    let sales: [CalendarSale]
    let unplaced: [UnplacedSale]?
    let roster: Roster?

    static let houseNames: [String: String] = [
        "mecum": "Mecum",
        "gooding": "Gooding & Co",
        "barrett-jackson": "Barrett-Jackson",
        "barrettjackson": "Barrett-Jackson",
        "rm-sothebys": "RM Sotheby's",
        "bonhams": "Bonhams",
        "broad_arrow": "Broad Arrow",
        "broad-arrow": "Broad Arrow",
        "bat": "Bring a Trailer",
        "cars_and_bids": "Cars & Bids",
        "pcarmarket": "PCarMarket",
        "collecting_cars": "Collecting Cars"
    ]

    static func houseName(_ house: String) -> String {
        houseNames[house] ?? house
    }

    static func daysUntil(_ day: String, now: Date = Date()) -> Int {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return 0 }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let compsNow = Calendar.current.dateComponents([.year, .month, .day], from: now)
        guard let targetUTC = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let todayUTC = cal.date(from: DateComponents(year: compsNow.year, month: compsNow.month, day: compsNow.day)) else {
            return 0
        }
        return Int((targetUTC.timeIntervalSince(todayUTC) / 86_400.0).rounded())
    }

    static func saleTimer(startsOn: String, endsOn: String, now: Date = Date()) -> String {
        let toStart = daysUntil(startsOn, now: now)
        let toEnd = daysUntil(endsOn, now: now)
        if toEnd < 0 { return "ended" }
        if toStart <= 0 {
            let total = toEnd - toStart + 1
            let today = 1 - toStart
            return total > 1 ? "running · day \(today) of \(total)" : "running today"
        }
        return toStart == 1 ? "tomorrow" : "in \(toStart) days"
    }

    static func priorSaleLine(house: String, prior: PriorSale?) -> String? {
        guard let prior, prior.lots > 0 else { return nil }
        let name = prior.sale_key.split(separator: "-").map { w -> String in
            let s = String(w)
            if Int(s) != nil { return s }
            return s.prefix(1).uppercased() + s.dropFirst()
        }.joined(separator: " ")
        let base = "\(houseName(house)) ran \(prior.lots.formatted()) lots at \(name)"
        if let vLots = prior.vehicle_lots, vLots > 0, let sold = prior.sold {
            let pct = Int((Double(sold) * 100.0 / Double(vLots)).rounded())
            return "\(base) · \(pct)% of its vehicles sold"
        }
        return base
    }

    static let rosterPageSize = 100
    private struct Params: Encodable {
        let p_days: Int
        let p_house: String?
        let p_sale_key: String?
        let p_limit: Int
        let p_offset: Int
    }

    static func fetch(house: String? = nil, saleKey: String? = nil, offset: Int = 0) async throws -> AuctionCalendar {
        try await SupabaseService.client
            .rpc("auction_calendar_read", params: Params(p_days: 200, p_house: house, p_sale_key: saleKey, p_limit: rosterPageSize, p_offset: offset))
            .execute()
            .value
    }
}

// MARK: - Sources Board (SourcesBoard.tsx twin)

enum LandingHorizon: String, CaseIterable, Identifiable {
    case d14 = "14d"
    case h24 = "24h"
    case h1 = "1h"
    var id: String { rawValue }
}

struct SourcesBoardData: Equatable {
    struct BoardLandingMeta: Equatable {
        let hour: String?
        let bucket5m: String?
        let landed15m: Int
        let landed1h: Int
        let landed24: Int
        let landed7: Int
        let hours24: [Int]
        let mins60: [Int]
    }

    /// An earlier labelled reference graded by the exact census that followed it; error is (reference − census) / census.
    struct PopulationGrade: Equatable {
        let reference: Int
        let referenceMethod: String
        let referenceAt: String?
        let census: Int
        let censusAt: String?
        let error: Double
    }

    /// What share of the source's own total we hold, in words that keep the total's method (SourcesBoard.tsx heldShare).
    struct HeldShare: Equatable {
        /// nil when the source's total is unknown: the bar is drawn hatched, never filled from a guess.
        let share: Double?
        let text: String
        /// A labelled reference's kind and as-of day ("owner reference · Oct 17"); nil for a census.
        var reference: String? = nil
    }

    struct SourceRow: Equatable, Identifiable {
        let source: String
        let name: String
        let category: String?
        let house: String?
        let held: Int?
        let heldAt: String?
        let population: Int?
        let populationMethod: String?
        let populationConfidence: Double?
        var populationAt: String? = nil
        var populationGrade: PopulationGrade? = nil
        let mapSales: Int?
        let mapUsd: Double?
        let sales12: Int?
        let usd12: Double?
        let salesPrior12: Int?
        let usdPrior12: Double?
        let live: Int
        var landed15m: Int = 0
        var landed1h: Int = 0
        let landed24: Int
        let landed7: Int
        let lastLanded: String?
        var days14: [Int] = []
        var hours24: [Int] = []
        var mins60: [Int] = []
        let logoUrl: String?
        let businessType: String?
        var species: String? = nil
        var speciesLabel: String? = nil
        var countsAsHeld: Bool? = nil

        var id: String { source }

        /// Use the reader's evidenced source kind; a source's name cannot establish its type.
        var typeLabel: String? {
            if let label = speciesLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { return label }
            switch species ?? category ?? businessType {
            case "timed_auction": return "Timed auction"
            case "block_house": return "Auction house"
            case "online_auction": return "Online auction"
            case "auction", "auction_house": return "Auction house"
            case "dealer": return "Dealer / consignor"
            case "classifieds": return "Classifieds"
            case "marketplace", "auth_walled_marketplace": return "Marketplace"
            case "aggregator": return "Aggregator"
            default: return nil
            }
        }

        /// Labelled references in source_census: a figure someone supplied or a catalogue estimated, never a count of
        /// the source (data-machine.md, fleet-relative reporting). They print as estimates with their kind and as-of day.
        static let referenceKinds: [String: String] = [
            "owner_reference": "owner reference",
            "catalogue_estimate": "catalogue estimate",
            "estimate": "earlier estimate",
        ]
        static let methodNotes: [String: String] = [
            "owner_reference": "owner reference, an estimate, not a count",
            "catalogue_estimate": "catalogue estimate, not a count",
            "estimate": "earlier estimate, not a count",
            "enumerated": "counted from their own listings",
            "bounded": "estimated within a range",
            "search_index": "from their search index",
            "api_count": "from their API total",
            "sitemap": "from their sitemap index",
            "docket_and_broadcast_census": "from docket & broadcast census",
            "window_extrapolated": "extrapolated from cohort window & gap density",
            "turnover_model": "modeled from active inventory & daily turnover",
            "capture_model": "modeled from capture velocity & unseen-mass prior",
        ]

        var shortName: String {
            guard let range = name.range(of: #"\s*\([^)]*\)\s*$"#, options: .regularExpression) else { return name }
            let trimmed = String(name[..<range.lowerBound])
            return trimmed.isEmpty ? name : trimmed
        }

        /// The share comes only from the total the read carries; an unknown total stays unknown.
        var heldShare: HeldShare {
            guard let held else { return HeldShare(share: nil, text: "") }
            guard let pop = population, pop > 0 else { return HeldShare(share: nil, text: "their total unknown") }
            let share = Double(held) / Double(pop)
            let pct = share >= 0.995 ? "100%" : (share < 0.01 ? "<1%" : "\(Int((share * 100.0).rounded()))%")
            if let kind = Self.referenceKinds[populationMethod ?? ""] {
                let day = Self.shortDay(populationAt)
                return HeldShare(share: min(1, share), text: "\(pct) of ≈ \(Self.count(pop))",
                                 reference: day.map { "\(kind) · \($0)" } ?? kind)
            }
            let ofWord = populationMethod == "enumerated" ? "of" : "of about"
            return HeldShare(share: min(1, share), text: "\(pct) \(ofWord) \(Self.count(pop))")
        }

        /// The web row's title: the total with its method, clock and confidence, and an earlier reference's grade.
        var totalSentence: String {
            guard let pop = population else { return "their total is not counted yet" }
            let conf = populationConfidence.map { String(format: "%.2f", $0) }
            if let ref = heldShare.reference {
                return "≈ \(Self.count(pop)) · \(ref)" + (conf.map { " · confidence \($0)" } ?? "")
                    + " · an estimate, not a count of their listings"
            }
            let graded = Self.gradeText(populationGrade)
            return "\(Self.count(pop)) \(Self.methodNotes[populationMethod ?? ""] ?? "(\(populationMethod ?? "method unrecorded"))")"
                + (Self.shortDay(populationAt).map { ", \($0)" } ?? "")
                + (conf.map { ", confidence \($0)" } ?? "")
                + (graded.isEmpty ? "" : "; \(graded)")
        }

        /// An earlier reference against the census that followed it, e.g. "earlier estimate 95,000 (Jan 28) was 65% low".
        static func gradeText(_ g: PopulationGrade?) -> String {
            guard let g, g.census > 0 else { return "" }
            let off = Int((abs(g.error) * 100).rounded())
            let kind = referenceKinds[g.referenceMethod] ?? g.referenceMethod
            let day = shortDay(g.referenceAt).map { " (\($0))" } ?? ""
            return "\(kind) \(count(g.reference))\(day) was \(off == 0 ? "within 1%" : "\(off)% \(g.error < 0 ? "low" : "high")")"
        }

        static func count(_ n: Int) -> String {
            let f = NumberFormatter()
            f.locale = Locale(identifier: "en_US")
            f.numberStyle = .decimal
            return f.string(from: NSNumber(value: n)) ?? String(n)
        }

        /// "Oct 17", in UTC, from a timestamp or a bare day; nil when missing or unparseable.
        static func shortDay(_ iso: String?) -> String? {
            guard let iso, !iso.isEmpty else { return nil }
            guard let d = ProfileClock.date(iso.count <= 10 ? "\(iso)T00:00:00Z" : iso) else { return nil }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "MMM d"
            return f.string(from: d)
        }

        func bins(for horizon: LandingHorizon) -> [Int] {
            switch horizon {
            case .d14: return days14
            case .h24: return hours24
            case .h1: return mins60
            }
        }

        func landingText(horizon: LandingHorizon = .d14, now: Date = Date()) -> (active: Bool, text: String) {
            switch horizon {
            case .h1:
                if landed1h > 0 {
                    let sub = landed15m > 0 ? " (+\(landed15m.formatted()) in 15m)" : ""
                    return (true, "+\(landed1h.formatted()) in 1h\(sub)")
                }
            case .h24:
                if landed24 > 0 {
                    let sub = landed1h > 0 ? " (+\(landed1h.formatted()) in 1h)" : ""
                    return (true, "+\(landed24.formatted()) in 24h\(sub)")
                }
            case .d14:
                if landed24 > 0 {
                    return (true, "+\(landed24.formatted()) today")
                }
            }
            guard let lastLanded else { return (false, "idle 14+ days") }
            guard let d = ProfileClock.date(lastLanded) else { return (false, "idle") }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(secondsFromGMT: 0)
            f.dateFormat = "MMM d"
            return (false, "idle since \(f.string(from: d))")
        }
    }

    let asOf: String
    let day: String?
    let rows: [SourceRow]
    let notRanked: [String: Int]
    var landing: BoardLandingMeta = BoardLandingMeta(hour: nil, bucket5m: nil, landed15m: 0, landed1h: 0, landed24: 0, landed7: 0, hours24: Array(repeating: 0, count: 24), mins60: Array(repeating: 0, count: 12))

    static func parse(_ data: Data) -> SourcesBoardData? {
        guard let v = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let asOf = v["as_of"] as? String,
              let cols = (v["columns"] as? [Any])?.map({ String(describing: $0) }),
              let rawRows = v["rows"] as? [[Any]] else { return nil }
        func at(_ name: String) -> Int? { cols.firstIndex(of: name) }
        guard at("source") != nil, at("name") != nil, at("held_lots") != nil else { return nil }
        func num(_ x: Any?) -> Double? {
            if let d = x as? Double, d.isFinite { return d }
            if let i = x as? Int { return Double(i) }
            if let s = x as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty, let d = Double(s), d.isFinite { return d }
            return nil
        }
        func str(_ x: Any?) -> String? {
            guard let s = x as? String, !s.isEmpty else { return nil }
            return s
        }
        func intArray(_ x: Any?, len: Int? = nil) -> [Int] {
            guard let arr = x as? [Any] else {
                return len.map { Array(repeating: 0, count: $0) } ?? []
            }
            let parsed = arr.map { Int((num($0) ?? 0).rounded()) }
            if let len, parsed.count < len {
                return Array(repeating: 0, count: len - parsed.count) + parsed
            }
            return parsed
        }
        func grade(_ x: Any?) -> PopulationGrade? {
            guard let g = x as? [String: Any],
                  let reference = num(g["reference"]), let census = num(g["census"]), let error = num(g["error"]),
                  let referenceMethod = str(g["reference_method"]) else { return nil }
            return PopulationGrade(reference: Int(reference.rounded()), referenceMethod: referenceMethod,
                                   referenceAt: str(g["reference_at"]), census: Int(census.rounded()),
                                   censusAt: str(g["census_at"]), error: error)
        }

        let rawLanding = v["landing"] as? [String: Any]
        let rawSourcesLanding = (rawLanding?["sources"] as? [String: Any]) ?? [:]
        let rawTotals = (rawLanding?["totals"] as? [String: Any]) ?? [:]

        var out: [SourceRow] = []
        for r in rawRows {
            func get(_ c: String) -> Any? {
                guard let idx = at(c), idx < r.count else { return nil }
                return r[idx]
            }
            guard let source = str(get("source")), let name = str(get("name")) else { continue }
            let srcLand = rawSourcesLanding[source] as? [String: Any]
            let l24 = Int((num(srcLand?["landed_24h"]) ?? num(get("landed_24h")) ?? 0).rounded())
            let l7 = Int((num(srcLand?["landed_7d"]) ?? num(get("landed_7d")) ?? 0).rounded())
            let l15m = Int((num(srcLand?["landed_15m"]) ?? 0).rounded())
            let l1h = Int((num(srcLand?["landed_1h"]) ?? 0).rounded())
            let lastAt = str(srcLand?["last_at"]) ?? str(get("last_landed"))
            let d14 = intArray(get("days14"))
            let h24 = (srcLand?["hours24"] != nil) ? intArray(srcLand?["hours24"], len: 24) : (Array(repeating: 0, count: 23) + [l24])
            let m60 = (srcLand?["mins60"] != nil) ? intArray(srcLand?["mins60"], len: 12) : (Array(repeating: 0, count: 11) + [l1h])

            out.append(SourceRow(
                source: source,
                name: name,
                category: str(get("category")),
                house: str(get("house")),
                held: num(get("held_lots")).map { Int($0.rounded()) },
                heldAt: str(get("held_at")),
                population: num(get("population")).map { Int($0.rounded()) },
                populationMethod: str(get("population_method")),
                populationConfidence: num(get("population_confidence")),
                populationAt: str(get("population_at")),
                populationGrade: grade(get("population_grade")),
                mapSales: num(get("map_sales")).map { Int($0.rounded()) },
                mapUsd: num(get("map_usd")),
                sales12: num(get("sales_12m")).map { Int($0.rounded()) },
                usd12: num(get("usd_12m")),
                salesPrior12: num(get("sales_prior_12m")).map { Int($0.rounded()) },
                usdPrior12: num(get("usd_prior_12m")),
                live: Int((num(get("live_lots")) ?? 0).rounded()),
                landed15m: l15m,
                landed1h: l1h,
                landed24: l24,
                landed7: l7,
                lastLanded: lastAt,
                days14: d14,
                hours24: h24,
                mins60: m60,
                logoUrl: str(get("logo_url")),
                businessType: str(get("business_type")),
                species: str(get("species")),
                speciesLabel: str(get("species_label")),
                countsAsHeld: get("counts_as_held") as? Bool
            ))
        }
        var notRanked: [String: Int] = [:]
        if let nr = v["not_ranked"] as? [String: Any] {
            for (k, val) in nr {
                if let c = num(val), c > 0 { notRanked[k] = Int(c.rounded()) }
            }
        }
        let landingMeta = BoardLandingMeta(
            hour: str(rawLanding?["hour"]) ?? asOf,
            bucket5m: str(rawLanding?["bucket_5m"]) ?? asOf,
            landed15m: Int((num(rawTotals["landed_15m"]) ?? Double(out.reduce(0) { $0 + $1.landed15m })).rounded()),
            landed1h: Int((num(rawTotals["landed_1h"]) ?? Double(out.reduce(0) { $0 + $1.landed1h })).rounded()),
            landed24: Int((num(rawTotals["landed_24h"]) ?? Double(out.reduce(0) { $0 + $1.landed24 })).rounded()),
            landed7: Int((num(rawTotals["landed_7d"]) ?? Double(out.reduce(0) { $0 + $1.landed7 })).rounded()),
            hours24: intArray(rawTotals["hours24"], len: 24),
            mins60: intArray(rawTotals["mins60"], len: 12)
        )
        return SourcesBoardData(asOf: asOf, day: str(v["day"]), rows: out, notRanked: notRanked, landing: landingMeta)
    }

    static func fetch() async -> SourcesBoardData? {
        guard let res = try? await SupabaseService.client.rpc("market_sources_read").execute() else { return nil }
        return parse(res.data)
    }
}

/// Hourly & live landing drill-down for a source (`market_source_landing_read` #1825).
struct SourceLandingDetail: Equatable {
    struct RecentEvent: Equatable, Identifiable {
        let id: String
        let source: String
        let eventType: String?
        let eventStatus: String?
        let price: Double?
        let title: String?
        let lot: String?
        let vehicleId: String?
        let sourceUrl: String?
        let createdAt: String
        var year: Int? = nil
        var make: String? = nil
        var model: String? = nil
        var trim: String? = nil
        var recordDate: String? = nil

        var vehicleUUID: UUID? { vehicleId.flatMap(UUID.init(uuidString:)) }
        var headline: String {
            let identity = [year.map(String.init), make, model, trim].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " ")
            return identity.isEmpty ? (title ?? lot.map { "Lot \($0)" } ?? "Retained record") : identity
        }
        /// The reader's date may be a year, a listing date or an auction date. Keep its precision;
        /// the dealer reader's intake-clock fallback does not establish a source event date.
        var recordDateLabel: String {
            guard let raw = recordDate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
                  raw.range(of: #"^\d{4}(-\d{2}(-\d{2})?)?([ T].*)?$"#, options: .regularExpression) != nil else { return "Undated" }
            func clock(_ s: String) -> Date? {
                let iso = s.replacingOccurrences(of: " ", with: "T")
                    .replacingOccurrences(of: #"([+-]\d{2})$"#, with: "$1:00", options: .regularExpression)
                return ProfileClock.date(iso)
            }
            if raw == createdAt || (clock(raw) != nil && clock(raw) == clock(createdAt)) { return "Undated" }
            return "Record date " + String(raw.prefix(10))
        }
        var openableURL: URL? {
            guard let sourceUrl, let url = URL(string: sourceUrl),
                  ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
            return url
        }
    }

    let asOf: String
    let source: String?
    let hour: String?
    let selectedHour: String?
    let bucket5m: String?
    let landed15m: Int
    let landed1h: Int
    let landed24: Int
    let landed7: Int
    let lastLanded: String?
    let hours24: [Int]
    let mins60: [Int]
    let days14: [Int]
    let recent: [RecentEvent]

    static func parse(_ data: Data) -> SourceLandingDetail? {
        guard let v = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let asOf = v["as_of"] as? String else { return nil }
        func num(_ x: Any?) -> Double? {
            if let d = x as? Double, d.isFinite { return d }
            if let i = x as? Int { return Double(i) }
            if let s = x as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty, let d = Double(s), d.isFinite { return d }
            return nil
        }
        func str(_ x: Any?) -> String? {
            guard let s = x as? String, !s.isEmpty else { return nil }
            return s
        }
        func intArray(_ x: Any?, len: Int) -> [Int] {
            guard let arr = x as? [Any] else { return Array(repeating: 0, count: len) }
            let parsed = arr.map { Int((num($0) ?? 0).rounded()) }
            if parsed.count < len { return Array(repeating: 0, count: len - parsed.count) + parsed }
            return parsed
        }
        var recent: [RecentEvent] = []
        if let rawRecent = v["recent"] as? [[String: Any]] {
            for ev in rawRecent {
                guard let id = str(ev["id"]),
                      let source = str(ev["source"]),
                      let createdAt = str(ev["created_at"]) else { continue }
                recent.append(RecentEvent(
                    id: id,
                    source: source,
                    eventType: str(ev["event_type"]),
                    eventStatus: str(ev["event_status"]),
                    price: num(ev["price"]),
                    title: str(ev["title"]),
                    lot: str(ev["lot"]),
                    vehicleId: str(ev["vehicle_id"]),
                    sourceUrl: str(ev["source_url"]),
                    createdAt: createdAt,
                    year: num(ev["year"]).flatMap { abs($0) < 1e5 ? Int($0) : nil },
                    make: str(ev["make"]),
                    model: str(ev["model"]),
                    trim: str(ev["trim"]),
                    recordDate: str(ev["record_date"])
                ))
            }
        }
        return SourceLandingDetail(
            asOf: asOf,
            source: str(v["source"]),
            hour: str(v["hour"]),
            selectedHour: str(v["selected_hour"]),
            bucket5m: str(v["bucket_5m"]),
            landed15m: Int((num(v["landed_15m"]) ?? 0).rounded()),
            landed1h: Int((num(v["landed_1h"]) ?? 0).rounded()),
            landed24: Int((num(v["landed_24h"]) ?? 0).rounded()),
            landed7: Int((num(v["landed_7d"]) ?? 0).rounded()),
            lastLanded: str(v["last_landed"]),
            hours24: intArray(v["hours24"], len: 24),
            mins60: intArray(v["mins60"], len: 12),
            days14: intArray(v["days14"], len: 14),
            recent: recent
        )
    }

    private struct Params: Encodable {
        let p_source: String?
        let p_hour: String?
    }

    static func fetch(source: String, hour: String? = nil) async -> SourceLandingDetail? {
        guard let res = try? await SupabaseService.client
            .rpc("market_source_landing_read", params: Params(p_source: source, p_hour: hour))
            .execute() else { return nil }
        return parse(res.data)
    }
}

/// The web Market's windows and ordering, evaluated against the same open-lot population.
enum LiveAuctionWindow: String, CaseIterable, Identifiable {
    case all = "Live lots", noReserve = "No reserve", hour = "Ending in 1 h"
    case day = "Ending in 24 h", new = "New in 24 h"
    var id: String { rawValue }

    func includes(_ lot: LiveAuction, at now: Date) -> Bool {
        switch self {
        case .all: return true
        case .noReserve: return lot.noReserve
        case .hour: return lot.endsAtDate.map { $0.timeIntervalSince(now) < 3600 } ?? false
        case .day: return lot.endsAtDate.map { $0.timeIntervalSince(now) < 86400 } ?? false
        case .new: return lot.listedAtDate.map { now.timeIntervalSince($0) < 86400 } ?? false
        }
    }
}

/// The web's BID_BUCKETS/bidBucket: current USD bids, never sale prices or estimates.
/// A recorded zero belongs under $10,000; absent, negative and nonfinite bids stay unrecorded.
enum LiveBidRange: String, CaseIterable, Identifiable {
    case all, under10k, from10kTo25k, from25kTo50k, from50kTo100k, over100k, otherCurrency, unrecorded
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return "Any current bid"
        case .under10k: return "Under $10,000"
        case .from10kTo25k: return "$10,000–24,999"
        case .from25kTo50k: return "$25,000–49,999"
        case .from50kTo100k: return "$50,000–99,999"
        case .over100k: return "$100,000+"
        case .otherCurrency: return "Other currency"
        case .unrecorded: return "Unrecorded"
        }
    }
    static func bucket(_ bid: Double?) -> Self {
        guard let bid, bid.isFinite, bid >= 0 else { return .unrecorded }
        if bid < 10_000 { return .under10k }
        if bid < 25_000 { return .from10kTo25k }
        if bid < 50_000 { return .from25kTo50k }
        if bid < 100_000 { return .from50kTo100k }
        return .over100k
    }
    /// A recorded bid in pounds, euros or any other currency has no place in a dollar range.
    static func range(of lot: LiveAuction) -> Self {
        let range = bucket(lot.currentBid)
        return range == .unrecorded || lot.currency == "USD" ? range : .otherCurrency
    }
    func includes(_ lot: LiveAuction) -> Bool { self == .all || Self.range(of: lot) == self }
}

enum LiveAuctionOrder: String, CaseIterable, Identifiable {
    case ending = "Ending first", bid = "Highest bid", newest = "Newest"
    var id: String { rawValue }

    func sorted(_ lots: [LiveAuction]) -> [LiveAuction] {
        switch self {
        case .ending: return lots.sorted { ($0.endsAtDate ?? .distantFuture) < ($1.endsAtDate ?? .distantFuture) }
        // Dollars first, then each other currency on its own: amounts in two currencies are never compared.
        case .bid: return lots.sorted { a, b in
            let (x, y) = (a.currentBid ?? 0, b.currentBid ?? 0)
            if a.currency == b.currency || x <= 0 || y <= 0 { return x > y }
            if a.currency == "USD" || b.currency == "USD" { return a.currency == "USD" }
            return a.currency < b.currency
        }
        case .newest: return lots.sorted { ($0.listedAtDate ?? .distantPast) > ($1.listedAtDate ?? .distantPast) }
        }
    }
}

/// A push from the market chart keeps the house fixed. The regular Auctions section
/// still opens the complete board, calendar and source directory.
struct MarketBoardScope: Hashable {
    let house: String?
    let label: String?

    var reports: [MarketTape.Receipt] = []

    struct Selection: Hashable {
        let period: MarketWindow.Period
        private let listings: Set<MarketLotKey>

        init(period: MarketWindow.Period, rows: [MarketWindow.Entry]) {
            self.period = period
            listings = Set(rows.compactMap { MarketLotKey($0.lot) })
        }

        func includes(_ lot: LiveAuction) -> Bool {
            guard let key = MarketLotKey(lot), listings.contains(key) else { return false }
            if period.lane == .closing {
                guard let end = lot.endsAtDate else { return false }
                return MarketWindow.Lane.closing.contains(end, in: period.range)
            }
            return true
        }
    }

    var selection: Selection? = nil

    func includes(_ lot: LiveAuction) -> Bool { house == nil || house == (lot.house ?? "bringatrailer") }

    func visible(_ lots: [LiveAuction], at now: Date) -> [LiveAuction] {
        let scoped = lots.filter(includes)
        let updated = MarketTape.reconcile(scoped, reports: reports, at: now)
        let open = LiveBoard.open(updated.lots, at: now)
        guard let selection else { return open }
        return open.filter(selection.includes)
    }

    static func hasLiveList(for house: String, bat: LiveBoard?, other: LiveHouses?) -> Bool {
        house == "bringatrailer" ? bat != nil : other?.reporting.contains(house) == true
    }

    /// Keep each board's caveats with its own houses. The board read times are record writes.
    func qualifications(bat: LiveBoard?, other: LiveHouses?, at now: Date) -> [String] {
        var parts = [String]()
        if house == nil || house == "bringatrailer", let bat {
            let prefix = house == nil ? "Bring a Trailer " : ""
            parts.append(prefix + bat.recordParts(at: now).joined(separator: " · "))
        }
        if house != "bringatrailer", let other {
            if let house {
                parts += LiveBoard.recordClock(other.recordWrites[house], at: now)
            } else {
                let old = other.recordWrites.filter { now.timeIntervalSince($0.value) > LiveBoard.staleAfter }
                if !old.isEmpty {
                    parts.append("Record updates over 45 minutes old at " +
                                 old.keys.sorted().map { LiveHouses.name($0) }.joined(separator: ", "))
                }
            }
            if other.skippedRows > 0 {
                parts.append(other.skippedRows == 1 ? "1 unreadable row skipped across other houses"
                    : "\(other.skippedRows) unreadable rows skipped across other houses")
            }
        }
        return parts
    }
}

/// The board as a list ending soonest first, refetched every minute as on the web.
struct LiveBoardView: View {
    var marketScope: MarketBoardScope? = nil
    enum SubLens: String, CaseIterable, Identifiable {
        case live = "Live Auctions"
        case calendar = "Calendar"
        case sources = "Sources"
        var id: String { rawValue }
    }

    @State private var subLens: SubLens = .live
    @State private var board: LiveBoard?
    @State private var finishBoard: FinishBoard?
    @State private var calendar: AuctionCalendar?
    @State private var calendarLoading = false
    @State private var calendarFailure: String?
    @State private var sourcesBoard: SourcesBoardData?
    @State private var selectedSale: AuctionCalendar.CalendarSale?
    @State private var selectedSource: SourcesBoardData.SourceRow?
    @State private var loadError = false
    @State private var loadErrorDetail: String?
    // The map's selection narrows the list to one brand, then one decade: one population, one
    // filter, never a second read. The web Market tab's mapFocus/mapChild do the same.
    @State private var filterMake: String? = {
        #if DEBUG
        if let m = ProcessInfo.processInfo.environment["NUKE_DEBUG_LIVE_MAKE"], !m.isEmpty { return m }
        #endif
        return nil
    }()
    @State private var filterDecade: String? = nil
    @State private var auctionWindow: LiveAuctionWindow = .all
    @State private var auctionOrder: LiveAuctionOrder = .ending
    @State private var bidRange: LiveBidRange = .all

    /// The clock the board is read against; set when a read lands so one evaluation shares it.
    @State private var now = Date()

    /// The other houses' last good read. Merged with `board`, never in place of it.
    @State private var houses: LiveHouses?
    /// Said beside the counts when one of the two reads failed, so a total never passes for the whole market.
    @State private var missingNote: String?
    /// Every open lot under the filters, worked out by `rebuild` (LiveSelection).
    @State private var selection: LiveSelection?

    private var filter: LiveSelection.Filter {
        .init(make: filterMake, decade: filterDecade, window: auctionWindow, range: bidRange, order: auctionOrder)
    }

    private func rebuild() {
        guard board != nil || houses?.auctions.isEmpty == false else { selection = nil; return }
        let merged = LiveHouses.merge(bat: board?.auctions ?? [], houses: houses?.auctions ?? [])
        let open = marketScope?.visible(merged, at: ServerClock.now(now)) ?? LiveBoard.open(merged, at: now)
        selection = LiveSelection(open: open, filter: filter, finish: finishBoard, now: now)
    }

    /// The population line: every open lot, each house's share when there is more than one, and the record clock.
    private func coverage(_ selection: LiveSelection) -> String {
        var parts = ["\(selection.openCount.formatted()) open lots"]
        if let marketScope {
            if let chosen = marketScope.selection {
                parts.append(chosen.period.label + " · " + chosen.period.times)
            }
            parts += marketScope.qualifications(bat: board, other: houses, at: ServerClock.now(now))
            if let missingNote { parts.append(missingNote) }
            return parts.joined(separator: " · ")
        }
        if selection.houseCounts.contains(where: { $0.name != LiveHouses.name("bringatrailer") }) {
            parts += selection.houseCounts.map { "\($0.name) \($0.count.formatted())" }
        }
        parts += board?.recordParts(at: now) ?? []
        if let skipped = houses?.skippedRows, skipped > 0 { parts.append("\(skipped) other-house rows unreadable, skipped") }
        if let missingNote { parts.append(missingNote) }
        return parts.joined(separator: " · ")
    }

    private var filterLine: String? {
        guard let m = filterMake else { return nil }
        return [m, filterDecade].compactMap { $0 }.joined(separator: " · ")
    }

    /// The web's head line: the board's current bids against the same hour a week ago, only on
    /// the whole board (the baseline is board-wide), "≈" when the week-ago reading was rebuilt.
    private var weekAgoLine: String? {
        guard filterMake == nil, let selection, !selection.hasOtherBatBids, let board, let wk = board.weekAgo, let before = wk.bids, before > 0 else { return nil }
        let pct = (selection.batBids - before) / before * 100
        let signed = (pct >= 0 ? "+" : "") + LedgerMap.oneDecimal(pct) + "%"
        return "\(selection.houseCounts.count > 1 ? "Bring a Trailer " : "")vs same time last week \(wk.source == "archive" ? "≈" : "")\(signed) from \(Self.bidNumber(before, compact: true))"
    }

    /// The dollar formatter. Bids with a recorded unit go through LiveMoney first.
    static func bidNumber(_ n: Double?, compact: Bool = false) -> String {
        guard let n, n.isFinite else { return "—" }
        if compact, abs(n) >= 1_000_000 { return "$" + LedgerMap.oneDecimal(n / 1_000_000) + "M" }
        if compact, abs(n) >= 10_000 { return "$\(Int((n / 1_000).rounded()))K" }
        return "$" + Int(n.rounded()).formatted()
    }
    /// Three significant figures: about $166,000, not $166,323.
    static func about(_ n: Double) -> Double {
        let step = pow(10.0, max(0, floor(log10(max(n, 1))) - 2))
        return (n / step).rounded() * step
    }
    /// Past 3× the comps mostly do not describe the car, so it reads as 3×+ rather than a precise number.
    static func multiple(_ ratio: Double) -> String {
        ratio >= 3 ? "3×+" : ratio < 0.1 ? "<0.1×" : LedgerMap.oneDecimal(ratio) + "×"
    }

    @State private var reading: LiveAuction?

    var body: some View {
        Group {
            if let house = marketScope?.house, board != nil || houses != nil,
               !MarketBoardScope.hasLiveList(for: house, bat: board, other: houses) {
                ContentUnavailableView {
                    Label("Live lots unavailable", systemImage: "clock.badge.exclamationmark")
                } description: {
                    Text("No current lot list for \(LiveHouses.name(house)).")
                } actions: {
                    Button("Check again") { Task { await load() } }.buttonStyle(.bordered)
                }
            } else if let selection {
                List {
                    // The confirmed-sales map lives once, full screen, in Explore → Trends (GlassTreemap.swift).
                    if marketScope == nil {
                        Section {
                            Text("Live auctions, calendar and sources across all makes.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Picker("Board", selection: $subLens) {
                                ForEach(SubLens.allCases) { lens in
                                    Text(lens.rawValue).tag(lens)
                                }
                            }
                            .pickerStyle(.segmented)
                            .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 6, trailing: 12))
                            .listRowBackground(Color.clear)
                        } header: {
                            Text("ALL MAKES · MARKET")
                                .font(.headline).textCase(nil)
                        }
                    }

                    switch subLens {
                    case .live:
                        Section {
                            if marketScope == nil { MarketWeekendLink() }
                            HStack {
                                Picker("Auction window", selection: $auctionWindow) {
                                    ForEach(LiveAuctionWindow.allCases.filter { window in
                                        window == .all || window == auctionWindow || selection.windowCounts[window] != nil
                                    }) { window in
                                        Text("\(window.rawValue) (\(selection.windowCounts[window] ?? 0))").tag(window)
                                    }
                                }
                                .pickerStyle(.menu)
                                .onChange(of: auctionWindow) { _, _ in bidRange = .all }
                                Spacer(minLength: 4)
                                Picker("Sort auctions", selection: $auctionOrder) {
                                    ForEach(LiveAuctionOrder.allCases) { order in
                                        Text(order.rawValue).tag(order)
                                    }
                                }
                                .pickerStyle(.menu)
                            }
                            .labelsHidden()
                            .font(.caption)
                            Picker("Current bid (USD)", selection: $bidRange) {
                                ForEach(LiveBidRange.allCases) { range in
                                    Text(range.label).tag(range)
                                        .disabled(range != .all && range != bidRange && !selection.ranges.contains(range))
                                }
                            }
                            .pickerStyle(.menu)
                            if marketScope == nil {
                                RootedValueView(label: "Open lots in selection",
                                    value: "\(selection.lots.count.formatted()) of \(selection.windowedCount.formatted())",
                                    status: .recorded,
                                    decay: "Selection checked " + now.formatted(date: .abbreviated, time: .shortened))
                                Text("Current bids in each house's own currency, not sold prices or valuations. Unrecorded bids stay separate from recorded zero.")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        // The board drawn as the web draws it: brands as boxes, decades inside.
                        Section {
                            Group {
                                if marketScope != nil {
                                    inventory(selection)
                                } else {
                                    DisclosureGroup("Browse live auctions by make") { inventory(selection) }
                                }
                            }
                            .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                            .listRowBackground(Color.clear)
                            if let f = filterLine {
                                HStack(spacing: 8) {
                                    Text(f).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Button("All makes") { filterMake = nil; filterDecade = nil; bidRange = .all }.font(.caption2)
                                }
                                .listRowBackground(Color.clear)
                            }
                            if marketScope == nil, let w = weekAgoLine {
                                Text(w).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                    .listRowBackground(Color.clear)
                            }
                        } header: {
                            Text(coverage(selection))
                                .font(.caption2.monospaced())
                                .textCase(nil)
                        }
                        Section {
                            if selection.lots.isEmpty {
                                Text("No open lots in this selection. Choose another current bid range or auction window.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            // One link per lot, never an if/else: with a choice of views the List builds every row to
                            // count them, and stops for a third of a second whenever a board of 3,000 lands.
                            ForEach(selection.lots) { lot in
                                NavigationLink(value: MarketLotRoute(lot)) { row(lot).orbCar(lot.vehicleUUID?.uuidString, [lot.year.map(String.init), lot.make, lot.model]) }
                                    .buttonStyle(.plain)
                                    .listRowInsets(EdgeInsets())
                                    .listRowSeparator(.hidden)
                            }
                        } header: {
                            HStack {
                                Text(auctionOrder.rawValue)
                                    .font(.caption2.monospaced())
                                    .textCase(nil)
                                Spacer(minLength: 4)
                                if selection.estimates > 0 {
                                    Text("\(selection.estimates.formatted()) finish est.")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .textCase(nil)
                                }
                            }
                        } footer: {
                            Text("Bids are as the board recorded them, in each house's own currency; Bring a Trailer and PCarMarket run in US dollars. Similar cars sold is the 10th–90th percentile of comparable recorded sales, shown with 20 or more; Est. is a live finish estimate with its 80% interval (low–high). Tap the tag for the reading and comparable sales.")
                        }

                    case .calendar:
                        calendarSection

                    case .sources:
                        sourcesSection
                    }
                }
                .listStyle(.plain)
                .sheet(item: $reading) { lot in
                    HeatReadingSheet(
                        lot: lot,
                        heat: LiveBoardView.showsHeatVerdict ? lot.heat(curve: board?.curve, at: now) : nil,
                        finishEstimate: finishBoard?.currentEstimate(for: lot, now: ServerClock.now(now)),
                        now: now
                    )
                }
                .sheet(item: $selectedSale) { sale in
                    SaleRosterSheet(sale: sale)
                }
                .sheet(item: $selectedSource) { src in
                    SourceLandingSheet(sourceRow: src, readAt: sourcesBoard?.asOf)
                }
            } else if loadError {
                ContentUnavailableView {
                    Label("Couldn't read the board", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(loadErrorDetail ?? "The read failed.")
                } actions: {
                    Button("Retry") { Task { await load() } }.buttonStyle(.borderedProminent)
                    if marketScope == nil { MarketWeekendLink() }
                }
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Reading the open board…")
                        .font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            while !Task.isCancelled {
                if board == nil || UIApplication.shared.applicationState == .active { await load() }
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .onChange(of: filter) { rebuild() }
        .onChange(of: subLens) {
            Task { await loadSubLensIfNeeded() }
        }
    }

    private func inventory(_ selection: LiveSelection) -> some View {
        LiveInventoryMapView(lots: selection.mapped) { make, decade in
            if filterMake != make { bidRange = .all }
            filterMake = make
            filterDecade = decade
        }
    }

    @ViewBuilder private var calendarSection: some View {
        Section {
            Button(calendarLoading ? "Reading calendar…" : "Refresh calendar") { Task { await loadCalendar() } }
                .disabled(calendarLoading)
            if let calendarFailure { Text(calendarFailure).font(.footnote).foregroundStyle(.secondary) }
        }
        if let cal = calendar {
            Section {
                if cal.sales.isEmpty { Text("No scheduled sale has a lot landed for the next \(cal.horizon_days) days.") }
                ForEach(cal.sales) { sale in
                    Button {
                        selectedSale = sale
                    } label: {
                        calendarSaleRow(sale)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(cal.population.lots.formatted())\(cal.population.listed.flatMap { $0 > cal.population.lots ? " of \($0.formatted())" : nil } ?? "") lots · \(cal.population.sales) sale rosters · \(cal.population.houses) houses · \(cal.horizon_days)-day lot window")
                        .font(.caption2.monospaced())
                        .textCase(nil)
                    Text("\(cal.population.seen_before.formatted()) with an earlier record · \(cal.population.no_reserve.formatted()) no reserve · \(cal.population.first_seen_7d.formatted()) first seen in 7d · \(AuctionCalendar.updatedAgo(cal.population.updated_at, now: now))")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                }
            } footer: {
                Text("Retained lots for the next \(cal.horizon_days) days, against house-listed counts where recorded. Listed counts can include undated rosters below. Whole-market coverage is unknown.")
                if let unplaced = cal.unplaced, !unplaced.isEmpty {
                    let line = unplaced.map { "\(AuctionCalendar.houseName($0.house)) \($0.sale_name) (\($0.lots_listed.formatted()) listed on site)" }.joined(separator: " · ")
                    Text("Listed on house site without run dates yet: \(line)")
                        .font(.caption2)
                }
            }
        } else if calendarLoading {
            Section {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Reading auction calendar…")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func calendarSaleRow(_ sale: AuctionCalendar.CalendarSale) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(AuctionCalendar.houseName(sale.house)) · \(sale.sale_name)")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                Text(AuctionCalendar.saleTimer(startsOn: sale.starts_on, endsOn: sale.ends_on, now: now))
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text("\(sale.starts_on) → \(sale.ends_on)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                if let loc = sale.location, !loc.isEmpty {
                    Text("· \(loc)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            HStack(spacing: 8) {
                Text("\(sale.lots.formatted()) lots in Nuke")
                    .font(.caption2.monospaced().weight(.semibold))
                if let listed = sale.lots_listed {
                    Text("of \(listed.formatted()) on site")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                if sale.no_reserve > 0 {
                    Text("· \(sale.no_reserve.formatted()) NR")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                if sale.seen_before > 0 {
                    Text("· \(sale.seen_before.formatted()) with an earlier record")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            if let priorLine = AuctionCalendar.priorSaleLine(house: sale.house, prior: sale.prior_sale) {
                Text(priorLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(AuctionCalendar.updatedAgo(sale.updated_at, now: now))
                .font(.caption2).foregroundStyle(.secondary)
            if sale.lots_listed != nil {
                Text("House roster \(AuctionCalendar.updatedAgo(sale.listed_at, now: now).replacingOccurrences(of: "updated", with: "read"))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var sourcesSection: some View {
        if let sb = sourcesBoard {
            Section {
                ForEach(sb.rows) { src in
                    Button {
                        selectedSource = src
                    } label: {
                        sourceRow(src)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sources · all makes")
                        .font(.caption2.monospaced())
                        .textCase(nil)
                    Text("Open a source to explore its retained vehicle records and results.")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                }
            }
            if !sb.notRanked.isEmpty {
                Section {
                    DisclosureGroup("Data coverage") {
                        let nr = sb.notRanked.sorted { $0.value > $1.value }.map { "\($0.key): \($0.value.formatted())" }.joined(separator: " · ")
                        Text("Additional sources not ranked: \(nr)")
                            .font(.caption2)
                    }
                }
            }
        } else {
            Section {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Reading sources board…")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func sourceRow(_ src: SourcesBoardData.SourceRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                MarketSourceIdentity(source: src)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            if let held = src.held, src.countsAsHeld != false {
                Text("\(held.formatted()) retained records · counted \(ProfileClock.Absolute(src.heldAt))")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private func loadSubLensIfNeeded() async {
        switch subLens {
        case .live:
            break
        case .calendar:
            if calendar == nil {
                await loadCalendar()
            }
        case .sources:
            if sourcesBoard == nil {
                sourcesBoard = await SourcesBoardData.fetch()
            }
        }
    }

    private func loadCalendar() async {
        guard !calendarLoading else { return }
        calendarLoading = true
        defer { calendarLoading = false }
        do {
            let read = try await AuctionCalendar.fetch()
            try Task.checkCancellation()
            calendar = read
            calendarFailure = nil
            now = Date()
        } catch is CancellationError {
        } catch {
            calendarFailure = ReadFailure.text(error)
            NSLog("NukeCapture auction calendar read failed: %@", String(describing: error))
        }
    }

    /// Two reads side by side. Bring a Trailer's board is on screen as soon as it lands; the other houses join when
    /// theirs does. A failed refresh never wipes what is already on screen, and neither read can fail the other.
    private func load() async {
        async let bTask = LiveBoard.fetch()
        async let fTask = FinishBoard.fetch()
        async let hTask = LiveHouses.fetch()
        var failure: Error?
        do {
            let (b, fb) = try await (bTask, fTask)
            board = b
            if let fb { finishBoard = fb }
            now = Date()
            loadError = false
            rebuild()
            #if DEBUG
            // Screenshot loop: NUKE_DEBUG_LIVE_READING=1 opens the reading of the first lot running
            // hot or cold once the board lands (DEBUG only, never ships).
            if ProcessInfo.processInfo.environment["NUKE_DEBUG_LIVE_READING"] == "1", reading == nil,
               let first = selection?.lots.first(where: { ($0.heat(curve: board?.curve, at: now)?.state ?? .inLine) != .inLine }) {
                reading = first
            }
            #endif
        } catch {
            failure = error
            NSLog("NukeCapture live board read failed: %@", String(describing: error))
        }
        do {
            houses = try await hTask
            missingNote = board == nil ? "Bring a Trailer is unavailable. Totals cover the other houses shown." : nil
        } catch {
            NSLog("NukeCapture other houses read failed: %@", String(describing: error))
            if Task.isCancelled { return }
            missingNote = houses == nil ? "Other houses are unavailable. Totals cover Bring a Trailer only."
                                        : "Other houses could not refresh; their lots are from an earlier read."
        }
        guard !Task.isCancelled else { return }
        now = Date()
        rebuild()
        if let failure, selection == nil {
            loadError = true
            loadErrorDetail = (failure as? BoardContract.Mismatch)?.errorDescription ?? ReadFailure.text(failure)
        }
    }

    /// The hot/cold verdict is retired from the feed (2026-10-24 owner review). Its own backtest,
    /// carried in market_pulse_live.backtest, shows lots tagged hot sold above the band median at
    /// almost exactly the rate of lots tagged cold (5 days out: 78.4% vs 78.1%; 12 hours: 91.5% vs
    /// 87.6%), while 74% of eligible lots wore a tag. The band is a make/model-wide p10–p90 spanning
    /// ~3× and the early-auction curve share is small, so the ratio swung wildly (e.g. a 2018 Camaro
    /// ZL1 read "cold" against all Camaros). A tag that does not separate outcomes is not shown.
    static let showsHeatVerdict = false

    /// Comparable sales are shown as facts, only when there are enough of them to mean something.
    static let minComps = 20

    /// Full-width hero for a BaT lot: the board ships a 470×318 crop (?w=470&h=318&crop=1), soft
    /// at full width. Ask BaT's CDN for a width that fills the screen; other hosts pass through.
    static func heroURL(_ raw: String?) -> URL? {
        guard let raw, var c = URLComponents(string: raw), let host = c.host?.lowercased(),
              host == "bringatrailer.com" || host.hasSuffix(".bringatrailer.com") else { return NukeImage.thumb(raw, width: 1080) }
        c.queryItems = [URLQueryItem(name: "w", value: "1080")]
        return c.url
    }
    static let heroMaxPixel: CGFloat = 1280

    /// An auction on the board: the bid beside its label, the countdown, comparable sales and the finish estimate.
    @ViewBuilder private func row(_ lot: LiveAuction) -> some View {
        let est = finishBoard?.currentEstimate(for: lot, now: ServerClock.now(now))
        let bid: Double? = lot.hasNoBids ? nil : lot.currentBid.flatMap { $0.isFinite ? $0 : nil }
        NukeVehicleCard(size: .board, photoURL: Self.heroURL(lot.imageUrl), maxPixel: Self.heroMaxPixel,
                        name: lot.headline, year: lot.year, make: lot.make, model: lot.model,
                        price: bid.map { NukeCardPrice(label: lot.noReserve ? "Bid · no reserve" : "Bid",
                                                       amount: LiveMoney.text($0, currency: lot.currency)) },
                        vehicleId: lot.vehicleUUID?.uuidString,
                        live: CardFoilLive.strength(endsAt: lot.endsAtDate, now: ServerClock.now(now))) {
            let line = bid == nil ? lot.noBidLine(now: ServerClock.now(now)) : nil
            // One row when it fits. Else the line takes its own, and at the largest type so do the house and the clock.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: NukeSpace.sm) {
                    noBidText(line)
                    houseText(lot)
                    Spacer(minLength: 0)
                    clock(lot)
                }
                VStack(alignment: .leading, spacing: NukeSpace.xs) {
                    // An empty ideal width: this row wraps, and only the house and the clock decide the fit.
                    noBidText(line).frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                    HStack(alignment: .firstTextBaseline, spacing: NukeSpace.sm) {
                        houseText(lot)
                        Spacer(minLength: 0)
                        clock(lot)
                    }
                }
                VStack(alignment: .leading, spacing: NukeSpace.xs) {
                    noBidText(line)
                    houseText(lot)
                    clock(lot)
                }
            }
            // Transparent context in place of the verdict: the bid beside what comparable
            // cars actually sold for, with the sample size. Shown only with enough comps.
            if let band = lot.band, band.comps >= Self.minComps, band.p10 > 0, band.p90 > 0 {
                Text("Similar cars sold \(Self.bidNumber(band.p10, compact: true))–\(Self.bidNumber(band.p90, compact: true)) · median \(Self.bidNumber(band.p50, compact: true)) · \(band.comps.formatted()) sales")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let est {
                Button { reading = lot } label: {
                    Text("Est. finish \(Self.bidNumber(est.estimate, compact: true)) (\(Self.bidNumber(est.low, compact: true))–\(Self.bidNumber(est.high, compact: true)))")
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Finish estimate for \(lot.headline)")
            }
            if Self.showsHeatVerdict, let heat = lot.heat(curve: board?.curve, at: now), heat.state != .inLine {
                Text((heat.state == .hot ? "Running hot" : "Running cold") + " · " + Self.multiple(heat.ratio))
                    .font(.caption2.monospaced().weight(.semibold))
            }
        }
        .task(id: lot.id) { prefetch(after: lot) }
    }

    @ViewBuilder private func noBidText(_ line: String?) -> some View {
        if let line {
            // Wraps, never cut: the age is at its end.
            Text(line).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func houseText(_ lot: LiveAuction) -> some View {
        if selection?.houseCounts.count ?? 0 > 1 || lot.house != nil {
            Text(lot.houseName ?? LiveHouses.name("bringatrailer"))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                .accessibilityIdentifier("live-lot-house")
        }
    }

    @ViewBuilder private func clock(_ lot: LiveAuction) -> some View {
        if let ends = lot.endsAtDate {
            TimelineView(ExploreClockSchedule(ends: ends)) { ctx in
                let instant = ServerClock.now(ctx.date)
                let soon = ends.timeIntervalSince(instant) < 3600
                Text(Self.countdown(ends, now: instant))
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(soon ? Color.red : Color.secondary)
            }
        }
    }

    /// Warm the next few heroes so they are decoded before they scroll in.
    private func prefetch(after lot: LiveAuction) {
        guard let selection else { return }
        let next = selection.after(lot, count: 3).compactMap { Self.heroURL($0.imageUrl) }
        let px = Self.heroMaxPixel
        for url in next where RemoteImageCache.shared.cached(url, maxPixel: px) == nil {
            Task(priority: .utility) { _ = await RemoteImageCache.shared.image(url, maxPixel: px) }
        }
    }

    /// Second precision belongs on a ticking surface. A snapshot only promises the minute.
    static func countdown(_ ends: Date, now: Date) -> String {
        let seconds = ends.timeIntervalSince(now)
        if seconds > 0 && seconds < 1 { return "<1s left" }
        if seconds < 1 { return remaining(ends, now: now) }
        return ExploreClock.text(ends: ends, now: now) + " left"
    }

    static func remaining(_ ends: Date, now: Date) -> String {
        let seconds = ends.timeIntervalSince(now)
        if seconds <= -900 { return "Status unknown" }
        if seconds <= 0 { return "closing" }
        if seconds < 60 { return "<1m left" }
        if seconds < 3600 { return "\(Int(seconds / 60))m left" }
        return ExploreClock.text(ends: ends, now: now) + " left"
    }
}

/// The reasoning behind a heat tag and/or Model 33 live finish estimate, plus comparable finish analogs.
struct HeatReadingSheet: View {
    let lot: LiveAuction
    let heat: LiveAuction.Heat?
    var finishEstimate: FinishEstimate? = nil
    let now: Date
    var showsCurrentBid = true
    /// When the listing reader supplies analogs, keep that exact auction's comparisons.
    var listingBoundAnalogs: [FinishAnalog]? = nil
    @State private var analogs: [FinishAnalog]?
    @State private var analogsFailed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VehiclePopupIdentity(item: .from(lot))
                    VStack(alignment: .leading, spacing: 10) {
                        if showsCurrentBid {
                            line("Current bid", LiveMoney.text(lot.currentBid, currency: lot.currency))
                            if let close = lot.endsAtDate {
                                Text(LiveBoardView.remaining(close, now: now)).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        if let url = WebLink.url(lot.listingUrl) {
                            Link(destination: url) { Label("Open auction listing", systemImage: "arrow.up.right.square") }
                                .buttonStyle(.glass)
                        }
                    }
                    if let estimate = finishEstimate {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Finish estimate").font(.headline).accessibilityAddTraits(.isHeader)
                            line("Expected finish", LiveBoardView.bidNumber(estimate.estimate))
                            line("80% interval", LiveBoardView.bidNumber(estimate.low) + " – " + LiveBoardView.bidNumber(estimate.high))
                            if listingBoundAnalogs == nil {
                                Text("Vehicle-level estimate. Its match to this auction is unconfirmed.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            if let grade = estimate.grade { line("Estimate grade", grade) }
                            if let sentence = estimate.sentence {
                                Text(sentence).font(.subheadline).foregroundStyle(.secondary)
                            }
                            if let through = estimate.compsThrough { line("Sales through", ProfileClock.day(through) ?? through) }
                            if let model = estimate.model { line("Estimation model", model) }
                        }
                    }
                    if let band = lot.band {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Comparable sales").font(.headline).accessibilityAddTraits(.isHeader)
                            Text("\(band.comps.formatted()) Bring a Trailer model-page sales, weighted by version, year, mileage and transmission.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            line("Median price", LiveBoardView.bidNumber(band.p50))
                            line("Middle 80%", LiveBoardView.bidNumber(band.p10) + " – " + LiveBoardView.bidNumber(band.p90))
                            if let bid = lot.currentBid, bid > band.p90 {
                                Text("The current bid exceeds the 90th percentile of these sales.").font(.subheadline)
                            }
                        }
                    }
                    if let heat {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Bidding pace").font(.headline).accessibilityAddTraits(.isHeader)
                            line("Typical bid now", LiveBoardView.bidNumber(LiveBoardView.about(heat.typicalNow)))
                            line("Current pace", "\(LiveBoardView.multiple(heat.ratio)) typical")
                            Text("At this stage, comparable auctions had reached about \(Int((heat.share * 100).rounded()))% of their final bid.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            DisclosureGroup("How bidding pace is measured") {
                                Text("Hot starts at \(LiveBoardView.multiple(LiveAuction.hotAt)) the typical bid. Cold is \(LiveBoardView.multiple(LiveAuction.coldAt)) or lower. The reference is the median share of the final bid at each hour before close among sold Bring a Trailer lots in the same price tier. Pace is measured during the last \(Int(LiveAuction.heatMaxHours)) hours.")
                                    .font(.subheadline).foregroundStyle(.secondary).padding(.top, 6)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Comparable auctions").font(.headline).accessibilityAddTraits(.isHeader)
                        if let analogs = listingBoundAnalogs ?? analogs {
                            if analogs.isEmpty {
                                Text("No comparable auctions were returned for this estimate.").font(.subheadline).foregroundStyle(.secondary)
                            }
                            ForEach(analogs) { analog in
                                VStack(alignment: .leading, spacing: 6) {
                                    if let url = WebLink.url(analog.url) {
                                        Link(destination: url) {
                                            Label(analog.title, systemImage: "arrow.up.right.square")
                                                .font(.subheadline.weight(.semibold))
                                        }
                                        .buttonStyle(.glass)
                                    } else {
                                        Text(analog.title).font(.subheadline.weight(.semibold))
                                    }
                                    if let bid = analog.bid { line("Bid at the same point", LiveBoardView.bidNumber(bid)) }
                                    if let result = analog.recordedResult { Text(result).font(.subheadline) }
                                    if let closed = analog.closed {
                                        Text(ProfileClock.day(closed) ?? closed).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Divider()
                            }
                        } else if analogsFailed {
                            Text("Comparable auctions couldn’t be loaded.").font(.subheadline).foregroundStyle(.secondary)
                            Button("Try again") { Task { await loadAnalogs() } }.buttonStyle(.glass)
                        } else {
                            ProgressView("Reading comparable auctions…")
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Auction reading")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: listingBoundAnalogs == nil ? lot.id : nil) {
                if listingBoundAnalogs == nil { await loadAnalogs() }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func line(_ label: String, _ value: String) -> some View {
        LabeledContent(label, value: value).font(.subheadline).monospacedDigit()
    }

    private func loadAnalogs() async {
        analogs = nil
        analogsFailed = false
        do {
            let rows = try await FinishBoard.readAnalogs(vehicleId: lot.id)
            guard !Task.isCancelled else { return }
            analogs = rows
        } catch {
            if !Task.isCancelled { analogsFailed = true }
        }
    }
}

/// Scheduled auction sale roster sheet (`auction_calendar_read` with `p_house` and `p_sale_key`).
struct SaleRosterSheet: View {
    let sale: AuctionCalendar.CalendarSale
    @State private var roster: AuctionCalendarRoster
    @State private var loading = false
    @State private var failure: String?
    @State private var refreshRequired = false
    @State private var failedOffset = 0
    @Environment(\.dismiss) private var dismiss

    init(sale: AuctionCalendar.CalendarSale) {
        self.sale = sale
        _roster = State(initialValue: AuctionCalendarRoster(house: sale.house, saleKey: sale.sale_key))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if VehicleFirstScreen.sourceMarkURL(label: AuctionCalendar.houseName(sale.house)) != nil {
                        VehicleSourceMark(label: AuctionCalendar.houseName(sale.house))
                    }
                    EvidenceSheetHeader(eyebrow: AuctionCalendar.houseName(sale.house), title: sale.sale_name,
                                        detail: "\(ProfileClock.day(sale.starts_on) ?? sale.starts_on) – \(ProfileClock.day(sale.ends_on) ?? sale.ends_on)")
                    Text("\(AuctionCalendar.saleTimer(startsOn: sale.starts_on, endsOn: sale.ends_on)) · \(AuctionCalendar.updatedAgo(sale.updated_at))")
                        .font(.caption).foregroundStyle(.secondary)
                    if let location = sale.location { Text(location).font(.caption) }
                    if !sale.run_days.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(sale.run_days) { rd in
                                    Text("\(rd.day): \(rd.lots)")
                                        .font(.caption2.monospaced())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color(.secondarySystemFill), in: Capsule())
                                }
                            }
                        }
                    }
                } footer: {
                    Text("The house publishes run days, not a time of day. Lots here are retained vehicle lots; the house's full roster may be larger.")
                }
                if let total = roster.total {
                    Section {
                        if roster.rows.isEmpty {
                            Text("No vehicle lots are available for this sale.").font(.footnote)
                        }
                        ForEach(roster.rows) { lot in
                            SaleRosterLotRow(lot: lot, house: sale.house)
                        }
                    } header: {
                        Text("\(roster.rows.count.formatted()) of \(total.formatted()) retained lots read")
                            .textCase(nil)
                    } footer: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Roster updated \(ProfileClock.day(roster.builtAt) ?? "at an unknown time"). Each lot may include up to five earlier records for that vehicle.")
                            if roster.continuationUnavailable {
                                Text("The roster is incomplete. Refresh to check for more lots.")
                            }
                        }
                    }
                }
                if let failure {
                    Section {
                        Text(failure).font(.footnote).foregroundStyle(.secondary)
                        Button(refreshRequired ? "Refresh roster" : "Retry roster page") {
                            Task { await load(offset: refreshRequired ? 0 : failedOffset) }
                        }.buttonStyle(.glass).disabled(loading)
                    }
                }
                if loading {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(roster.total == nil ? "Reading sale roster…" : "Reading roster page…")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let offset = roster.nextOffset, failure == nil {
                    Section {
                        Button("More lots") { Task { await load(offset: offset) } }.buttonStyle(.glass)
                    }
                }
            }
            .navigationTitle("Sale roster")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Refresh") { Task { await load(offset: 0) } }.disabled(loading)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .refreshable { await load(offset: 0) }
            .task { if roster.total == nil { await load(offset: 0) } }
        }
    }

    private func load(offset: Int) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let response = try await AuctionCalendar.fetch(house: sale.house, saleKey: sale.sale_key, offset: offset)
            try Task.checkCancellation()
            try roster.accept(response, requestedOffset: offset)
            failure = nil
            refreshRequired = false
        } catch is CancellationError {
            // Dismissing the sheet cancels its read; it does not establish an empty roster.
        } catch {
            refreshRequired = error is AuctionCalendarRoster.ReceiptError
            failedOffset = offset
            failure = (error as? AuctionCalendarRoster.ReceiptError)?.errorDescription ?? ReadFailure.text(error)
            NSLog("NukeCapture auction roster read failed: %@", String(describing: error))
        }
    }
}

/// One retained lot of a sale: the shared vehicle row, then the lot's schedule, estimate and earlier records.
private struct SaleRosterLotRow: View {
    let lot: AuctionCalendar.RosterLot
    let house: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let uuid = lot.vehicleUUID {
                NavigationLink {
                    VehicleDetailView(vehicleId: uuid.uuidString.lowercased(), embedInNavigationStack: false)
                } label: { identity }
                .buttonStyle(.plain)
            } else { identity }
            Text("\(lot.run_on) · \(AuctionCalendar.runTimer(lot.run_on))")
                .font(.caption.monospaced()).foregroundStyle(.secondary)
            Text([lot.lot_number.map { "Lot \($0)" },
                  lot.has_reserve.map { $0 ? "reserve" : "no reserve" },
                  lot.vin_present.map { $0 ? "VIN or chassis recorded" : "no VIN recorded" } ?? "VIN status unrecorded"]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
            if let estimate = lot.estimateText(house: house) {
                RootedValueView(label: "House estimate", value: estimate, status: .attributed,
                                decay: "Scheduled lot · \(lot.run_on)",
                                onDrill: sourceAction(AuctionCalendar.houseLink(house: house, value: lot.source_url)))
            }
            if let source = AuctionCalendar.houseLink(house: house, value: lot.source_url) {
                Link("\(AuctionCalendar.houseName(house)) lot page", destination: source).buttonStyle(.glass)
            }
            if let prior = lot.prior, !prior.isEmpty {
                ForEach(Array(prior.enumerated()), id: \.offset) { _, result in
                    VStack(alignment: .leading, spacing: 2) {
                        RootedValueView(label: AuctionCalendar.houseName(result.house), value: result.outcomeText,
                                        status: result.basis == "source" ? .attributed : .recorded,
                                        decay: AuctionCalendar.dayLabel(result.on), onDrill: sourceAction(result.sourceLink))
                        if let url = result.sourceLink { Link("Earlier source record", destination: url).font(.caption2) }
                    }
                }
            } else if lot.prior != nil {
                Text("No earlier record of this vehicle on Nuke").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Earlier records were not returned by this read").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }

    /// The lot's identity on the shared row: thumbnail (https only, no credentials) and title.
    private var identity: some View {
        let photo: URL? = lot.image.flatMap { raw in
            guard let url = URL(string: raw), url.scheme == "https", url.user == nil, url.password == nil else { return nil }
            return NukeImage.thumb(raw, width: 200)
        }
        return NukeVehicleCard(size: .row, photoURL: photo, maxPixel: 200, name: lot.title,
                               year: lot.year, make: lot.make, model: lot.model, vehicleId: lot.vehicleUUID?.uuidString,
                               showsChevron: lot.vehicleUUID != nil)
    }

    private func sourceAction(_ url: URL?) -> (() -> Void)? {
        guard let url else { return nil }
        return { openURL(url) }
    }
}

/// The web row's share track: filled for a census, lighter for a labelled reference, hatched when the total is unknown.
struct SourceShareBar: View {
    let share: SourcesBoardData.HeldShare

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.secondary.opacity(0.15))
                if let s = share.share {
                    Rectangle()
                        .fill(share.reference == nil ? Color.primary : Color.secondary.opacity(0.72))
                        .frame(width: max(1, geo.size.width * s))
                } else {
                    Canvas { ctx, size in
                        var p = Path()
                        var x = -size.height
                        while x < size.width {
                            p.move(to: CGPoint(x: x, y: size.height))
                            p.addLine(to: CGPoint(x: x + size.height, y: 0))
                            x += 4
                        }
                        ctx.stroke(p, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 1))
    }
}

/// The source's recorded identity, retaining readable text if its existing artwork is absent or unreadable.
private struct MarketSourceIdentity: View {
    let source: SourcesBoardData.SourceRow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let url = WebLink.url(source.logoUrl) {
                NukeSourceLogo(url: url, name: source.shortName, height: 36)
                    .font(.title3.weight(.semibold))
            } else {
                Text(source.shortName).font(.title3.weight(.semibold))
            }
            if let type = source.typeLabel {
                Text(type).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Retained source records; technical census and record-intake details are an explicit disclosure.
struct SourceLandingSheet: View {
    let sourceRow: SourcesBoardData.SourceRow
    var readAt: String? = nil
    @State private var detail: SourceLandingDetail?
    @State private var detailFailed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    MarketSourceIdentity(source: sourceRow)
                    if let sales = sourceRow.sales12, sales > 0 {
                        RootedValueView(label: "Measured sales · last 12 months", value: sales.formatted(), status: .recorded,
                                        decay: "Read " + ProfileClock.Absolute(readAt))
                    }
                } footer: {
                    Text("All makes represented by this source. Open a linked record to explore its vehicle on Nuke.")
                }
                if let detail {
                    Section {
                        if detail.recent.isEmpty {
                            Text("No vehicle records are available for this source.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(detail.recent) { event in
                            VStack(alignment: .leading, spacing: 6) {
                                if let id = event.vehicleUUID {
                                    NavigationLink {
                                        VehicleDetailView(vehicleId: id.uuidString, embedInNavigationStack: false)
                                    } label: {
                                        recordIdentity(event)
                                    }
                                } else {
                                    recordIdentity(event)
                                    Text("Vehicle profile not linked")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                if let url = event.openableURL {
                                    Link(destination: url) {
                                        Label("Original source record", systemImage: "arrow.up.right")
                                    }
                                    .buttonStyle(.glass)
                                }
                                if let title = NukeDisplay.text(event.title), title != event.headline {
                                    DisclosureGroup("Original record title") {
                                        Text(title).font(.caption).foregroundStyle(.secondary)
                                    }
                                    .font(.caption)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("Vehicles and results")
                    } footer: {
                        Text("A sample of \(detail.recent.count) retained records across all makes. Record dates retain the source's precision; undated records have no established event date.")
                    }
                } else {
                    Section {
                        if detailFailed {
                            Text("Source records could not be read.").font(.footnote)
                            Button("Retry source records") { Task { await loadDetail() } }.buttonStyle(.glass)
                        } else {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Reading source records…").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section {
                    DisclosureGroup("Data coverage") {
                        coverageInfo
                    }
                }
            }
            .navigationTitle("Source records")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await loadDetail() }
        }
    }

    private func loadDetail() async {
        detailFailed = false
        detail = await SourceLandingDetail.fetch(source: sourceRow.source)
        detailFailed = detail == nil
    }

    private func recordIdentity(_ event: SourceLandingDetail.RecentEvent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            recordTitle(event)
                .font(.subheadline.weight(.semibold))
            Text(EvidenceWords.marketRecord(type: event.eventType, status: event.eventStatus))
                .font(.caption).foregroundStyle(.secondary)
            Text(event.recordDateLabel).font(.caption).foregroundStyle(.secondary)
            if let lot = event.lot {
                Text("Lot \(lot)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private func recordTitle(_ event: SourceLandingDetail.RecentEvent) -> some View {
        NukeVehicleCard(size: .searchRecord, name: event.headline, year: event.year,
                        make: event.make, model: event.model, vehicleId: event.vehicleUUID?.uuidString)
    }

    @ViewBuilder private var coverageInfo: some View {
        let share = sourceRow.heldShare
        VStack(alignment: .leading, spacing: 6) {
            Text("Retained population").font(.subheadline.weight(.semibold))
            if let held = sourceRow.held {
                Text("\(SourcesBoardData.SourceRow.count(held)) records held · counted \(ProfileClock.Absolute(sourceRow.heldAt))")
                    .font(.caption)
            }
            if !share.text.isEmpty {
                HStack {
                    SourceShareBar(share: share).frame(width: 56, height: 6)
                    Text(share.text).font(.caption.monospaced())
                }
            }
            if let ref = share.reference { Text(ref).font(.caption2).foregroundStyle(.secondary) }
            Text(sourceRow.totalSentence).font(.caption2).foregroundStyle(.secondary)
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Records added to Nuke").font(.subheadline.weight(.semibold))
            Text("Intake counts and clocks describe when records reached Nuke, including older auctions and listings.")
                .font(.caption).foregroundStyle(.secondary)
            Text("The record sample is ordered by arrival in Nuke.").font(.caption).foregroundStyle(.secondary)
            HStack {
                metricCell(label: "15m", value: (detail?.landed15m ?? sourceRow.landed15m).formatted())
                Spacer()
                metricCell(label: "1h", value: (detail?.landed1h ?? sourceRow.landed1h).formatted())
                Spacer()
                metricCell(label: "24h", value: (detail?.landed24 ?? sourceRow.landed24).formatted())
                Spacer()
                metricCell(label: "7d", value: (detail?.landed7 ?? sourceRow.landed7).formatted())
            }
            Text("Updated \(ProfileClock.Absolute(detail?.asOf))").font(.caption).foregroundStyle(.secondary)
            if let detail {
                ForEach(detail.recent) { event in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.headline).font(.caption)
                        Text("Added to Nuke \(ProfileClock.Absolute(event.createdAt))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func metricCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(.caption2, design: .monospaced, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
        }
    }

}


extension EvidenceWords {
    static func marketRecord(type: String?, status: String?) -> String {
        let kind: String
        switch type?.lowercased() {
        case "auction": kind = "Auction"
        case "classified", "listing", "asking_price": kind = "Listing"
        case "sale", "sold": kind = "Sale record"
        case "inventory", "for_sale": kind = "Inventory listing"
        case "consignment", "consigned": kind = "Consignment"
        case "dealer": kind = "Dealer record"
        default: kind = "Source record"
        }
        let state: String
        switch status?.lowercased() {
        case "sold": state = "Sold"
        case "active", "live": state = "Active"
        case "upcoming", "scheduled": state = "Upcoming"
        case "ended", "completed", "closed": state = "Ended"
        case "no_sale", "not_sold", "reserve_not_met": state = "Unsold"
        case "withdrawn", "removed": state = "Withdrawn"
        case "pending": state = "Pending"
        case nil: return kind
        default: state = "Status unavailable"
        }
        return "\(kind) · \(state)"
    }
}
