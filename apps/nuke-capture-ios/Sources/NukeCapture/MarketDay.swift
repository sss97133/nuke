// MarketDay.swift — the public auction reads behind Explore's opening screen.
// Three different clocks: a bid's own timestamp, a scheduled close, and a Pacific results day.
import Foundation
import Supabase

struct MarketDay: Decodable {
    let v: Int
    let day: String
    let timezone: String
    let as_of: String
    let met, unmet, unscored, no_reserve_sold, awaiting: Int
    let state: String
    let usual_share: Double?
    let days: [ResultDay]
    let houses: [House]

    struct House: Decodable {
        let source, label: String
        let met, unmet, no_reserve_sold, awaiting: Int
        let usual_share: Double?
    }

    struct ResultDay: Decodable, Equatable {
        let day: String
        let met, unmet: Int
        let state: String

        init(_ day: String, _ met: Int, _ unmet: Int, _ state: String) {
            self.day = day
            self.met = met
            self.unmet = unmet
            self.state = state
        }

        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            self.init(try c.decode(String.self), try c.decode(Int.self), try c.decode(Int.self), try c.decode(String.self))
        }

        var count: Int { met + unmet }
        var share: Double? { count > 0 ? Double(met) / Double(count) : nil }

        // The reader compares the day's mix to the weekday history of each house with enough evidence.
        var comparison: String? {
            switch state {
            case "up": return "Well above usual"
            case "up_slight": return "Above usual"
            case "down": return "Well below usual"
            case "down_slight": return "Below usual"
            case "normal": return "Near usual"
            case "early": return "Few results"
            default: return nil
            }
        }
    }

    var today: ResultDay { ResultDay(day, met, unmet, state) }

    // SQL omits dates without comparable outcomes. Preserve those holes in the calendar.
    struct Slot: Identifiable {
        let id: String
        let date: Date
        let result: ResultDay?

        var label: String {
            date.formatted(Date.FormatStyle(timeZone: MarketDay.zone).month(.abbreviated).day())
        }
    }

    static let zone = TimeZone(identifier: "America/Los_Angeles")!

    var calendar: [Slot] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = Self.zone
        let key = DateFormatter()
        key.locale = Locale(identifier: "en_US_POSIX")
        key.calendar = cal
        key.timeZone = Self.zone
        key.dateFormat = "yyyy-MM-dd"
        guard let last = key.date(from: day) else { return [] }
        let history = Dictionary((days + [today]).map { ($0.day, $0) }, uniquingKeysWith: { _, next in next })
        return (-30...0).compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: offset, to: last) else { return nil }
            let id = key.string(from: date)
            return Slot(id: id, date: date, result: history[id].flatMap { $0.count > 0 ? $0 : nil })
        }
    }

    static func decode(_ data: Data) throws -> Self {
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.v == 1, value.timezone == zone.identifier, ProfileClock.date(value.as_of) != nil,
              (value.days + [value.today]).allSatisfy({ (0...Int(Int32.max)).contains($0.met) &&
                                                       (0...Int(Int32.max)).contains($0.unmet) }),
              !value.calendar.isEmpty else { throw URLError(.cannotParseResponse) }
        return value
    }

    static func fetch() async throws -> Self {
        let res = try await SupabaseService.client.rpc("market_day_read").execute()
        return try decode(res.data)
    }
}

struct MarketTape: Decodable {
    let receipt_version, minutes: Int
    let as_of: String
    let bids: LossyArray<Receipt>
    private let source_status: SourceNotes?

    /// Collection status belongs to the source, not a particular car. These optional notes
    /// should never prevent an otherwise readable set of receipts from reaching the screen.
    private struct SourceNotes: Decodable {
        struct Status: Decodable {
            let house: String
            let has_error: Bool?
            let collection_state: String?
            let native_poll_minutes: Int?
        }
        let rows: [Status]
        init(from decoder: Decoder) {
            rows = (try? LossyArray<Status>(from: decoder))?.elements ?? []
        }
    }

    func collectionNote(for house: String) -> String? {
        guard let status = source_status?.rows.first(where: { $0.house == house }) else { return nil }
        if status.collection_state == "paused" { return "Automatic collection paused" }
        if status.has_error == true { return "Inventory check failed" }
        if house == "purplewave", let minutes = status.native_poll_minutes, (1...10_080).contains(minutes) {
            return "Collection scheduled every \(minutes) min"
        }
        return nil
    }

    struct Receipt: Decodable, Hashable {
        let id, house, vehicle_id, source_url, currency, event_kind, bid_at: String
        let ingested_at: String
        let end_at, listing_end_at: String?
        let received_at: String?
        let recovered: Bool?
        let amount: Double
        let projection_error: String?
        let clock_basis: String?
        let bid_count: Int?

        // The same listing check as the web tape. A car can be relisted at the same house.
        static func listing(_ raw: String?) -> String? {
            guard let raw, let url = URLComponents(string: raw), url.scheme?.lowercased() == "https",
                  var host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
                  url.port == nil || url.port == 443 else { return nil }
            if host.hasPrefix("www.") { host.removeFirst(4) }
            var path = url.percentEncodedPath
            if path.hasSuffix("/") { path.removeLast() }
            guard !path.isEmpty else { return nil }
            return host + path
        }

        func matches(_ lot: LiveAuction) -> Bool {
            guard event_kind == "bid" || event_kind == "bid_snapshot", projection_error == nil, !id.isEmpty,
                  amount.isFinite, amount > 0, amount < 10_000_000_000,
                  let uuid = lot.vehicleUUID, uuid == UUID(uuidString: vehicle_id),
                  house == (lot.house ?? "bringatrailer"), currency == lot.currency,
                  let episode = Self.listing(source_url) else { return false }
            return episode == Self.listing(lot.listingUrl)
        }
    }

    /// Same precedence as the web's withTapeBids. A standing high can update a lot,
    /// but only an individual bid enters the activity strip. Match the exact episode
    /// and compare source time, never arrival time, before removing expired lots.
    static func reconcile(_ lots: [LiveAuction], reports: [Receipt], at now: Date)
        -> (lots: [LiveAuction], applied: [String: Receipt]) {
        guard !reports.isEmpty else { return (lots, [:]) }
        let grouped = Dictionary(grouping: reports) { $0.vehicle_id.lowercased() }
        var applied = [String: Receipt]()
        let adjusted = lots.map { lot -> LiveAuction in
            guard let candidates = grouped[lot.id.lowercased()], let updated = ProfileClock.date(lot.updatedAt),
                  updated.timeIntervalSince1970 > 0 else { return lot }
            var newest: Receipt?
            var sourceTime = updated
            for report in candidates {
                guard report.matches(lot), let time = ProfileClock.date(report.bid_at), time > sourceTime, time <= now,
                      let recorded = ProfileClock.date(report.ingested_at), recorded <= now else { continue }
                newest = report
                sourceTime = time
            }
            guard let newest else { return lot }
            applied[lot.id] = newest
            return lot.withNewerReport(newest)
        }
        return (adjusted, applied)
    }

    /// New *reports*, not necessarily new bids. A reopened screen or a retry after a long gap
    /// starts with an ordinary reading. Only the displayed, matched entries can carry this cue.
    func newReports(since previous: Self?, kind: String = "bid") -> Set<String> {
        guard let previous, let start = ProfileClock.date(previous.as_of), let end = ProfileClock.date(as_of),
              end > start, end.timeIntervalSince(start) <= 75 else { return [] }
        let known = Set(previous.bids.elements.map(\.id))
        return Set(bids.elements.compactMap { row -> String? in
            guard row.event_kind == kind, !known.contains(row.id), let date = ProfileClock.date(row.ingested_at),
                  start < date, date <= end else { return nil }
            return row.id
        })
    }

    static func decode(_ data: Data) throws -> Self {
        let tape = try JSONDecoder().decode(Self.self, from: data)
        guard tape.receipt_version == 2, tape.minutes == 30, ProfileClock.date(tape.as_of) != nil else {
            throw URLError(.cannotParseResponse)
        }
        return tape
    }

    static func fetch() async throws -> Self {
        let res = try await SupabaseService.client.rpc("live_bid_tape", params: ["p_minutes": 30]).execute()
        return try decode(res.data)
    }
}

/// Both timelines use the same open lots. The quarter-hour aggregate remains a separate reading.
struct MarketWindow {
    struct Entry: Identifiable {
        let id: String
        let lot: LiveAuction
        let time: Date
        let receipt: MarketTape.Receipt?
        var standing: MarketTape.Receipt?
        var priorHigh: MarketTape.Receipt?

        var isHigh: Bool { receipt?.event_kind == "bid_snapshot" }

        var observedChange: Double? {
            guard isHigh, let receipt, let priorHigh, priorHigh.amount != receipt.amount else { return nil }
            return receipt.amount - priorHigh.amount
        }

        var reportDelay: TimeInterval? {
            guard let date = ProfileClock.date(receipt?.ingested_at), date >= time else { return nil }
            return date.timeIntervalSince(time)
        }

        var vehicle: VehicleHeaderRow? {
            lot.vehicleUUID.map { VehicleHeaderRow(id: $0, year: lot.year, make: lot.make, model: lot.model,
                                                    trim: nil, primary_image_url: lot.imageUrl, city: nil, state: nil) }
        }
        var house: String { lot.house ?? "bringatrailer" }
        var venue: String { lot.houseName ?? LiveHouses.name(lot.house ?? "bringatrailer") }
    }

    enum Lane: String {
        case bids, highs, closing

        var binCount: Int { self != .closing ? 30 : 24 }
        var span: TimeInterval { self != .closing ? 60 : 3600 }

        /// Bid and observed-high bins end at the reading and run left to right. Scheduled closes begin at the reading.
        func index(_ time: Date, now: Date) -> Int? {
            let age = self != .closing ? now.timeIntervalSince(time) : time.timeIntervalSince(now)
            guard age >= 0, age < span * Double(binCount) else { return nil }
            let i = Int(age / span)
            return self != .closing ? binCount - 1 - i : i
        }

        func interval(_ index: Int, now: Date) -> DateInterval {
            let offset = self != .closing ? index - binCount : index
            return DateInterval(start: now.addingTimeInterval(Double(offset) * span), duration: span)
        }

        func contains(_ time: Date, in range: DateInterval) -> Bool {
            self != .closing ? time > range.start && time <= range.end : time >= range.start && time < range.end
        }
    }

    struct Track {
        let lane: Lane
        let rows: [Entry]
        let bins: [Int]
        let anchor: Date

        func interval(for bin: Int?) -> DateInterval? {
            guard let bin, bins.indices.contains(bin) else { return nil }
            return lane.interval(bin, now: anchor)
        }

        func entries(in bin: Int?) -> [Entry] {
            guard let bin, bins.indices.contains(bin) else { return rows }
            return rows.filter { lane.index($0.time, now: anchor) == bin }
        }

        init(_ lane: Lane, _ rows: [Entry], now: Date) {
            self.lane = lane
            self.rows = rows
            anchor = now
            var counts = Array(repeating: 0, count: lane.binCount)
            for row in rows {
                if let bin = lane.index(row.time, now: now) { counts[bin] += 1 }
            }
            bins = counts
        }
    }

    let bids: Track
    let highs: Track
    let recentHighs: [MarketTape.Receipt]
    let closing: Track
    let now: Date
    let open: [LiveAuction]
    let overlappingRows: Int
    let updates: [MarketTape.Receipt]
    let names: [String: String]

    func track(_ lane: Lane, house: String?) -> Track {
        let all = switch lane {
        case .bids: bids
        case .highs: highs
        case .closing: closing
        }
        guard let house else { return all }
        return Track(lane, all.rows.filter { $0.house == house }, now: now)
    }

    init(bat: [LiveAuction], houses: [LiveAuction], tape: MarketTape?, now: Date,
         priorReadings: [MarketTape.Receipt] = []) {
        self.now = now
        let merged = LiveHouses.merge(bat: bat, houses: houses)
        overlappingRows = bat.count + houses.count - merged.count
        let updated = MarketTape.reconcile(merged, reports: tape?.bids.elements ?? [], at: now)
        let available = LiveBoard.open(updated.lots, at: now)
        updates = updated.applied.values.sorted { $0.id < $1.id }
        var lots = [String: LiveAuction]()
        var labels = ["bringatrailer": LiveHouses.name("bringatrailer")]
        var scheduled = [Entry]()
        var valid: [LiveAuction] = []
        for lot in available {
            let key = lot.id.lowercased()
            guard lot.vehicleUUID != nil, let end = lot.endsAtDate, lots[key] == nil else { continue }
            lots[key] = lot
            valid.append(lot)
            if let house = lot.house { labels[house] = lot.houseName ?? LiveHouses.name(house) }
            if Lane.closing.index(end, now: now) != nil {
                scheduled.append(Entry(id: lot.id, lot: lot, time: end, receipt: nil, standing: updated.applied[lot.id]))
            }
        }
        names = labels
        open = valid
        closing = Track(.closing, scheduled.sorted { $0.time < $1.time }, now: now)

        // The RPC window is by admission. Restrict its individual bids to the source times shown,
        // so replaying a backlog can never paint an arrival spike at the right edge.
        var seen = Set<String>()
        var events = [Entry]()
        for bid in tape?.bids.elements ?? [] {
            guard bid.event_kind == "bid", let lot = lots[bid.vehicle_id.lowercased()], bid.matches(lot),
                  let time = ProfileClock.date(bid.bid_at), let admitted = ProfileClock.date(bid.ingested_at),
                  admitted <= now, Lane.bids.index(time, now: now) != nil,
                  seen.insert(bid.id).inserted else { continue }
            events.append(Entry(id: bid.id, lot: lot, time: time, receipt: bid))
        }
        bids = Track(.bids, events.sorted { $0.time > $1.time }, now: now)
        let observations = Self.observedHighs(tape: tape, prior: priorReadings, lots: lots, now: now)
        highs = Track(.highs, observations.entries, now: now)
        recentHighs = observations.recent
    }

    /// The latest standing high per open lot, at the time the source was read.
    /// The extra half-hour of in-memory history is for a comparison only. An
    /// earlier reading can never add to the visible window or extend a deadline.
    private static func observedHighs(tape: MarketTape?, prior: [MarketTape.Receipt],
                                      lots: [String: LiveAuction], now: Date)
        -> (entries: [Entry], recent: [MarketTape.Receipt]) {
        typealias Reading = (date: Date, row: MarketTape.Receipt)
        let current = tape?.bids.elements.filter { $0.event_kind == "bid_snapshot" } ?? []
        let ids = Set(current.map(\.id))
        var seen = Set<String>()
        var groups = [String: [Reading]]()
        for row in current + prior {
            let key = row.vehicle_id.lowercased()
            guard row.event_kind == "bid_snapshot", (row.bid_count ?? 0) > 0,
                  row.clock_basis == "board_read" || row.clock_basis == "source_read",
                  let lot = lots[key], row.matches(lot),
                  let time = ProfileClock.date(row.bid_at), time <= now, now.timeIntervalSince(time) <= 3600,
                  let recorded = ProfileClock.date(row.ingested_at), recorded <= now,
                  seen.insert(row.id).inserted else { continue }
            groups[key, default: []].append((time, row))
        }

        var entries = [Entry]()
        var recent = [Reading]()
        for (key, readings) in groups {
            let ordered = readings.sorted { $0.date == $1.date ? $0.row.id < $1.row.id : $0.date > $1.date }
            recent.append(contentsOf: ordered.prefix(2))
            guard let newest = ordered.first, ids.contains(newest.row.id), let lot = lots[key],
                  Lane.highs.index(newest.date, now: now) != nil,
                  !ordered.contains(where: { $0.date == newest.date && $0.row.amount != newest.row.amount })
            else { continue }
            let prior = ordered.first { $0.date < newest.date && $0.row.clock_basis == newest.row.clock_basis }
            var entry = Entry(id: newest.row.id, lot: lot, time: newest.date, receipt: newest.row)
            if let prior, !ordered.contains(where: { $0.date == prior.date && $0.row.amount != prior.row.amount }) {
                entry.priorHigh = prior.row
            }
            entries.append(entry)
        }
        let sorted = entries.sorted { $0.time == $1.time ? $0.id < $1.id : $0.time > $1.time }
        return (sorted, recent.sorted { $0.date > $1.date }.prefix(1024).map(\.row))
    }
}
