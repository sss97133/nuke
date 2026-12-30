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
    // The day as it goes by. Optional: a reading without them still draws the calendar.
    let weekday: String?
    let upcoming, upcoming_no_reserve: Int?
    let lots: LossyArray<Lot>?

    /// One auction of the day at its closing time. The reader sends [time, code].
    struct Lot: Decodable, Equatable {
        enum Result: String { case met = "s", unmet = "u", noReserve = "n", open = "o", openNoReserve = "q" }
        let ends: Date
        let result: Result

        init(_ ends: Date, _ result: Result) {
            self.ends = ends
            self.result = result
        }

        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            guard let ends = ProfileClock.date(try c.decode(String.self)),
                  let result = Result(rawValue: try c.decode(String.self)) else { throw URLError(.cannotParseResponse) }
            self.init(ends, result)
        }
    }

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

        /// The one-word answer, in the website's words. The reader's state decides it; a screen never does.
        var word: String? {
            switch state {
            case "up", "up_slight": return "Green."
            case "down", "down_slight": return "Red."
            case "normal": return "Flat."
            case "early": return "Too early."
            default: return nil
            }
        }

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

        /// The day's own name. Results days are Pacific, so "today" and "yesterday" would be wrong elsewhere.
        func name(asOf last: Slot?) -> String {
            let days = last.map { Int(($0.date.timeIntervalSince(date) / 86_400).rounded()) } ?? 0
            let style = Date.FormatStyle(timeZone: MarketDay.zone)
            return date.formatted(days < 7 ? style.weekday(.wide) : style.weekday(.abbreviated).month(.abbreviated).day())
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

/// The day in columns of equal time, one square per lot, and the share of reserves met after each close.
struct MarketDayTrack: Equatable {
    let first, last: Date
    let minutes: Int
    let columns: [[MarketDay.Lot]]
    /// From the fifth close with a reserve: before that one lot moves the share by 25 points.
    let running: [Point]

    struct Point: Equatable {
        let time: Date
        let share: Double
    }

    init?(_ lots: [MarketDay.Lot], limit: Int) {
        let lots = lots.sorted { $0.ends < $1.ends }
        guard let first = lots.first?.ends, let last = lots.last?.ends, limit > 1 else { return nil }
        self.first = first
        self.last = last
        let span = last.timeIntervalSince(first) / 60
        // The narrowest whole-minute column that fits the screen.
        let minutes = max(1, Int(span) / limit + 1)
        self.minutes = minutes
        var columns = Array(repeating: [MarketDay.Lot](), count: Int(span) / minutes + 1)
        for lot in lots { columns[Int(lot.ends.timeIntervalSince(first) / 60) / minutes].append(lot) }
        self.columns = columns
        var met = 0, closed = 0
        running = lots.compactMap { lot in
            guard lot.result == .met || lot.result == .unmet else { return nil }
            closed += 1
            if lot.result == .met { met += 1 }
            return closed > 4 ? Point(time: lot.ends, share: Double(met) / Double(closed)) : nil
        }
    }

    /// The column a closing time falls in.
    func column(_ time: Date) -> Int { min(columns.count - 1, max(0, Int(time.timeIntervalSince(first) / 60) / minutes)) }

    /// Where a moment sits between the first column and the end of the last, 0 to 1.
    func position(_ time: Date) -> Double {
        min(1, max(0, time.timeIntervalSince(first) / 60 / Double(minutes * columns.count)))
    }

    func range(_ column: Int) -> ClosedRange<Date> {
        let start = first.addingTimeInterval(Double(column * minutes) * 60)
        return start...start.addingTimeInterval(Double(minutes) * 60)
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

    /// Keep a report reachable across a few checks, but never manufacture a
    /// "new" marker from a first load, a replay or a gap in observations.
    func recentReports(since previous: Self?, retaining marked: Set<String>) -> Set<String> {
        guard let previous, let start = ProfileClock.date(previous.as_of), let end = ProfileClock.date(as_of),
              end >= start, end.timeIntervalSince(start) <= 75 else { return [] }
        var result = newReports(since: previous).union(newReports(since: previous, kind: "bid_snapshot"))
        for row in bids.elements where marked.contains(row.id) {
            guard let date = ProfileClock.date(row.ingested_at), date <= end, end.timeIntervalSince(date) < 120 else { continue }
            result.insert(row.id)
        }
        return result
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

/// One car can be offered several times. Filters carried to another view
/// match the original listing, even if its price or its closing time moves.
struct MarketLotKey: Hashable {
    let vehicle: UUID
    let house, currency, listing: String

    init?(_ lot: LiveAuction) {
        guard let id = lot.vehicleUUID, let url = MarketTape.Receipt.listing(lot.listingUrl) else { return nil }
        vehicle = id
        house = lot.house ?? "bringatrailer"
        currency = lot.currency
        listing = url
    }
}

/// Keep the auction the person opened separate from the car's other appearances.
/// Only an image already on the public board can be offered as a listing link.
struct MarketLotRoute: Hashable {
    let id: UUID
    let entry: MarketWindow.Entry
    var listing: String? { entry.lot.listingUrl }
    var photo: String? { entry.lot.imageUrl }
    var ends: Date? { entry.lot.endsAtDate }

    init?(_ lot: LiveAuction) {
        guard let id = lot.vehicleUUID else { return nil }
        self.id = id
        entry = .init(id: lot.id, lot: lot, time: lot.endsAtDate ?? .distantPast, receipt: nil)
    }

    init?(selection: MarketWindow.Entry) {
        guard let id = selection.lot.vehicleUUID else { return nil }
        self.id = id
        entry = selection
    }

    func matches(_ lot: LiveAuction) -> Bool {
        guard let key = MarketLotKey(entry.lot) else { return false }
        return key == MarketLotKey(lot)
    }

    /// The end of a Bring a Trailer lot can move while opening the car. Only
    /// that handoff warrants checking both the board and the latest bids.
    func nearClose(at now: Date, current: LiveAuction? = nil) -> Bool {
        guard entry.house == "bringatrailer", MarketTape.Receipt.listing(listing) != nil,
              let end = ends else { return false }
        let close = current.flatMap { matches($0) ? $0.endsAtDate : nil } ?? end
        return abs(close.timeIntervalSince(now)) <= 180
    }

    /// The report a person opened stays a dated observation. It is not a new
    /// profile claim and can never be substituted for an ask, a sale or a relist.
    func reading(vehicle: VehicleHeaderRow?, price: Claim?, now: Date, current: LiveAuction? = nil) -> MarketWindow.Entry? {
        guard let report = observation(vehicle: vehicle, now: now) else { return nil }
        if let current {
            guard matches(current), let end = current.endsAtDate, end > now else { return nil }
        } else {
            guard let price, price.source.kind == .listing, price.source.method == "bid",
                  MarketTape.Receipt.listing(listing) == MarketTape.Receipt.listing(price.source.url),
                  let ends, ends > now else { return nil }
        }
        return report
    }

    /// The auction sheet can show both readings. Only compare amounts from
    /// the same auction, with a later source clock and an open, public lot.
    func laterReport(_ latest: MarketWindow.Entry?, vehicle: VehicleHeaderRow?, now: Date) -> MarketWindow.Entry? {
        guard let latest, let next = latest.vehicle, let end = latest.lot.endsAtDate, end > now,
              matches(latest.lot), latest.amount != entry.amount || end != ends,
              observation(vehicle: vehicle, now: now) != nil,
              let before = entry.observedAt, let after = latest.observedAt, after > before else { return nil }
        return next.observation(vehicle: vehicle, now: now)
    }

    /// A link back to the exact report while a close is unresolved. A clock
    /// crossing zero says nothing about a result. Never use this for live state.
    func closingReport(vehicle: VehicleHeaderRow?, now: Date) -> MarketWindow.Entry? {
        guard nearClose(at: now) else { return nil }
        return observation(vehicle: vehicle, now: now)
    }

    private func observation(vehicle: VehicleHeaderRow?, now: Date) -> MarketWindow.Entry? {
        guard let vehicle, vehicle.id == id, vehicle.is_public == true,
              vehicle.deleted_at == nil, vehicle.merged_into_vehicle_id == nil,
              MarketTape.Receipt.listing(listing) != nil,
              let amount = entry.amount, amount.isFinite, amount > 0, amount < 10_000_000_000 else { return nil }
        if let event = entry.receipt ?? entry.standing {
            guard event.matches(entry.lot), event.amount == amount,
                  let time = ProfileClock.date(event.bid_at), time <= now,
                  let admitted = ProfileClock.date(event.ingested_at), admitted <= now else { return nil }
        } else {
            guard let time = ProfileClock.date(entry.lot.updatedAt), time <= now else { return nil }
        }
        return entry
    }

    struct Preview {
        let photo: String
        let destination: URL
    }

    /// Requires both the public record and a fresh matching bid claim. Never
    /// turn this public link into a vehicle image, evidence row or share asset.
    func preview(vehicle: VehicleHeaderRow?, price: Claim?, now: Date) -> Preview? {
        guard let vehicle, vehicle.id == id, vehicle.is_public == true,
              vehicle.deleted_at == nil, vehicle.merged_into_vehicle_id == nil, vehicle.image_count == 0,
              let ends, ends > now, let photo, photo == vehicle.primary_image_url,
              let price, price.source.kind == .listing, price.source.method == "bid",
              let key = MarketTape.Receipt.listing(listing),
              key == MarketTape.Receipt.listing(price.source.url),
              let destination = WebLink.url(listing), var host = destination.host?.lowercased(),
              MarketTape.Receipt.listing(photo) != nil, let imageHost = URL(string: photo)?.host?.lowercased()
        else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard host.contains("."), imageHost == host || imageHost.hasSuffix("." + host) else { return nil }
        return Preview(photo: photo, destination: destination)
    }
}

/// Both timelines use the same open lots. The quarter-hour aggregate remains a separate reading.
struct MarketWindow {
    struct Entry: Identifiable, Hashable {
        let id: String
        let lot: LiveAuction
        let time: Date
        let receipt: MarketTape.Receipt?
        var standing: MarketTape.Receipt?
        var priorHigh: MarketTape.Receipt?
        var priorBid: MarketTape.Receipt?

        var amount: Double? { receipt?.amount ?? lot.currentBid }
        var observedAt: Date? { ProfileClock.date(receipt?.bid_at ?? standing?.bid_at ?? lot.updatedAt) }

        var bidChange: Double? {
            guard let priorBid, priorBid.event_kind == "bid", priorBid.matches(lot),
                  let amount, amount != priorBid.amount else { return nil }
            return amount - priorBid.amount
        }

        func auctionCaption(vehicleTitle: String?) -> String {
            if let title = NukeDisplay.text(lot.title).map(LiveAuction.decodeEntities),
               title.caseInsensitiveCompare(vehicleTitle ?? "") != .orderedSame {
                return title
            }
            if bidChange != nil, let priorBid {
                return "Previous reported bid · " + LiveMoney.text(priorBid.amount, currency: lot.currency)
            }
            return "Auction report"
        }

        var isHigh: Bool { receipt?.event_kind == "bid_snapshot" }

        var observedChange: Double? {
            guard isHigh, let receipt, let priorHigh, priorHigh.amount != receipt.amount else { return nil }
            return receipt.amount - priorHigh.amount
        }

        var reportDelay: TimeInterval? {
            guard let date = ProfileClock.date(receipt?.ingested_at), date >= time else { return nil }
            return date.timeIntervalSince(time)
        }

        var vehicle: MarketLotRoute? { MarketLotRoute(selection: self) }
        var house: String { lot.house ?? "bringatrailer" }
        var venue: String { lot.houseName ?? LiveHouses.name(lot.house ?? "bringatrailer") }
    }

    /// The two spaces on the overview follow different auctions. The timeline
    /// and the full list keep every report, including consecutive bids.
    static func overview(_ ordered: [Entry]) -> [Entry] {
        guard let first = ordered.first else { return [] }
        guard let key = MarketLotKey(first.lot) else { return Array(ordered.prefix(2)) }
        guard let other = ordered.dropFirst().first(where: { MarketLotKey($0.lot) != key }) else { return [first] }
        return [first, other]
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

    /// Keep a selected period in absolute time. A bar number alone would
    /// start selecting different reports at every 15-second refresh.
    struct Period: Hashable {
        let lane: Lane?
        let range: DateInterval

        var times: String {
            range.start.formatted(date: .omitted, time: .standard) + " – " +
                range.end.formatted(date: .omitted, time: .standard)
        }

        var label: String {
            switch lane {
            case .closing: "Scheduled closes"
            case .bids: "Bids"
            case .highs: "Recorded highs"
            case nil: "Activity"
            }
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
            entries(during: interval(for: bin))
        }

        func entries(during range: DateInterval?) -> [Entry] {
            guard let range else { return rows }
            return rows.filter { lane.contains($0.time, in: range) }
        }

        /// Only for the chart cursor. Row membership always uses the precise
        /// selected interval, even when it overlaps two moving columns.
        func cursor(for range: DateInterval?) -> Int? {
            guard let range else { return nil }
            return lane.index(range.start.addingTimeInterval(range.duration / 2), now: anchor)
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

    struct Recorded: Identifiable {
        let entry: Entry
        let date: Date
        var id: String { entry.id }
    }

    /// The exact rows in the source-time charts, in the order Nuke recorded
    /// them. No raw backlog, older highs, or scheduled closes enter this list.
    let recorded: [Recorded]
    let bids: Track
    let highs: Track
    let recentHighs: [MarketTape.Receipt]
    let closing: Track
    let now: Date
    let open: [LiveAuction]
    let overlappingRows: Int
    let updates: [MarketTape.Receipt]
    let names: [String: String]

    /// If a fresh bid still gives the lot time but the next catalog omits
    /// the car entirely, check once more. Never copy a removed row forward.
    func missingClose(on board: LiveBoard, at now: Date) -> Bool {
        bids.rows.contains { row in
            guard row.house == "bringatrailer", (0...120).contains(now.timeIntervalSince(row.time)),
                  let bid = row.receipt, let end = ProfileClock.date(bid.end_at ?? bid.listing_end_at),
                  end == row.lot.endsAtDate, end > now, end.timeIntervalSince(now) <= 180,
                  bid.amount == row.lot.currentBid, bid.matches(row.lot) else { return false }
            return !board.auctions.contains { $0.id.caseInsensitiveCompare(row.lot.id) == .orderedSame }
        }
    }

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
        // The previous *reported* bid on this particular listing. A snapshot of
        // the high is not a bid. Conflicting amounts at the same second cannot
        // establish an order, so neither that pair nor its neighbor gets a delta.
        events.sort { $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time }
        var previous = [String: MarketTape.Receipt]()
        var latest = [String: Entry]()
        for group in Dictionary(grouping: events.indices, by: { events[$0].lot.id }).values {
            let at = Dictionary(grouping: group, by: { events[$0].time })
            for i in group {
                let key = events[i].lot.id
                guard at[events[i].time]?.count == 1 else {
                    previous[key] = nil
                    latest[key] = nil
                    continue
                }
                events[i].priorBid = previous[key]
                previous[key] = events[i].receipt
                latest[key] = events[i]
            }
        }
        for i in scheduled.indices {
            guard let last = latest[scheduled[i].lot.id], last.amount == scheduled[i].amount,
                  scheduled[i].standing == nil || scheduled[i].standing?.id == last.id else { continue }
            scheduled[i].priorBid = last.priorBid
        }
        closing = Track(.closing, scheduled.sorted { $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time }, now: now)
        bids = Track(.bids, Array(events.reversed()), now: now)
        let observations = Self.observedHighs(tape: tape, prior: priorReadings, lots: lots, now: now)
        highs = Track(.highs, observations.entries, now: now)
        recentHighs = observations.recent
        recorded = (events + observations.entries).compactMap { row -> Recorded? in
            guard let date = ProfileClock.date(row.receipt?.ingested_at) else { return nil }
            return Recorded(entry: row, date: date)
        }.sorted { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date > rhs.date }
            if lhs.entry.time != rhs.entry.time { return lhs.entry.time > rhs.entry.time }
            return lhs.id < rhs.id
        }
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
