// MyAgents.swift — what each AI agent used and made for the signed-in person. Own account only:
//   my_agent_usage(p_days, p_tz)                   one entry per agent, in the server's order
//   my_agent_outputs(p_agent, p_before, p_limit)   the reads it finished, newest first, and its cars
//   disconnect_assistant(p_connection_id)          ends one sign-in; called only after the confirmation
//   my_photo_reading(p_tz)                         the photo-reading switch, whose plan it uses, and today's use
//   set_photo_reading(p_on, p_tz)                  turns it on or off; answers with the same shape
//
// Two counts that look alike: `usage.reads` is reads in the chosen window (one photo can be read twice);
// `outputs.photos_read` is distinct photos, all time. `usage` null means no usage row in the window: the words say
// so, and no 0 is printed.

import Foundation
import Supabase

// MARK: The readers' shapes

struct MyAgents: Decodable {
    /// The window's first and last day ("yyyy-MM-dd") in the zone the app asked for.
    let from: String?
    let to: String?
    let days: Int?
    let serverURL: String?
    let agents: [MyAgent]

    private enum CodingKeys: String, CodingKey { case from, to, days, serverURL = "server_url", agents }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        from = try c.decodeIfPresent(String.self, forKey: .from)
        to = try c.decodeIfPresent(String.self, forKey: .to)
        days = try c.decodeIfPresent(Int.self, forKey: .days)
        serverURL = try c.decodeIfPresent(String.self, forKey: .serverURL)
        agents = try c.decode(LossyList<MyAgent>.self, forKey: .agents).items
    }

    /// Connected, or has something to show for itself. An ended sign-in that did nothing is neither.
    var rows: [MyAgent] { agents.filter { $0.isConnected || $0.hasWorked } }
    /// Never used and not connected: offered in one row.
    var connectable: [MyAgent] { agents.filter { !$0.isConnected && !$0.hasWorked && $0.connect != nil } }

    var window: AgentWindow? { AgentWindow(from: from, to: to) }
    /// One scale for every agent's squares.
    var steps: [Int] { DayHeat.steps(agents.flatMap { $0.usage?.by_day ?? [] }.map { $0.reads ?? 0 }) }

    func agent(_ key: String) -> MyAgent? { agents.first { $0.agent == key } }
}

/// Reading the person's photos, as a utility: on or off, whose plan it draws on, and what it used today.
struct PhotoReading: Decodable, Equatable {
    struct Source: Decodable, Equatable { let agent: String?; let paid_by: String? }
    struct Today: Decodable, Equatable { let reads: Int?; let metered: Int?; let tokens: Int?; let plan_limit: Bool? }
    /// False when no reader serves this account: no switch is offered.
    let available: Bool
    let on: Bool
    let changed_at: String?
    /// Who read last and who paid. Nil until something has been read.
    let source: Source?
    let today: Today?
    let waiting: Int?
}

struct MyAgent: Decodable, Identifiable {
    struct Usage: Decodable {
        struct Day: Decodable {
            let day: String
            let reads: Int?
            let reads_asked: Int?
            let calls: Int?
            let plan_limit: Bool?
        }
        struct Payer: Decodable {
            let paid_by: String?
            let reads: Int?
            let calls: Int?
            let list_cost_usd: Double?
        }
        /// What it was asked to do: a photo stage, or the connector tool it called. `failed` is photos or calls that did
        /// not finish, leaving out those its plan's limit stopped.
        struct Action: Decodable {
            let action: String?
            let reads: Int?
            let calls: Int?
            let failed: Int?
        }
        let reads: Int?
        let reads_asked: Int?
        let calls: Int?
        /// Photos tried, failed ones included, those its plan's limit stopped left out; `priced` of them carried a list price.
        let attempts: Int?
        let priced: Int?
        let input_tokens: Int?
        let output_tokens: Int?
        let list_cost_usd: Double?
        let plan_limit_days: Int?
        let plan_limit_last_at: String?
        let by_day: [Day]?
        let by_payer: [Payer]?
        /// Most reads first, then most calls.
        let by_action: [Action]?
    }
    struct Connect: Decodable {
        let url: String?
        let steps: [String]?
        let prefilled: Bool?
        /// The platform takes Nuke's name and address in its link: nothing to copy or read first.
        var oneTap: URL? { prefilled == true ? WebLink.url(url) : nil }
    }
    struct Connection: Decodable, Identifiable {
        let id: String
        let client: String?
        /// The host it signs in to: the one thing a client can't make up.
        let returns_to: String?
        let connected_at: String?
        let last_seen_at: String?
    }
    struct Outputs: Decodable {
        let photos_read: Int?
        let facts: Int?
        let cars: Int?
    }

    let agent: String
    let name: String
    let connected: Bool?
    let usage: Usage?
    let outputs: Outputs?
    let connect: Connect?
    let connections: [Connection]?
    let last_active_at: String?
    let plan_usage_url: String?

    var id: String { agent }
    var isConnected: Bool { connected == true }
    /// An agent there is no way to connect (the person's own code) is in the answer only because it was used.
    var hasWorked: Bool {
        connect == nil || usage != nil || [outputs?.photos_read, outputs?.facts, outputs?.cars].contains { ($0 ?? 0) > 0 }
    }
}

struct AgentOutputs: Decodable {
    struct Car: Decodable, Identifiable {
        let vehicle_id: String
        let vehicle: String?
        let facts: Int?
        let newest_at: String?
        var id: String { vehicle_id }
    }
    let photos: LossyList<AgentReading>
    /// On the first page only.
    let cars: LossyList<Car>?
    let next_before: Int?
}

/// One read an agent finished on one photo.
struct AgentReading: Decodable, Identifiable, Equatable {
    let id: Int
    let at: String?
    let model: String?
    let image_id: UUID
    /// Nil until the photo is filed on a car.
    let vehicle_id: UUID?
    let vehicle: String?
    /// The first read's own sentence.
    let said: String?
    /// What its closed questions were answered with; one it couldn't answer is left out by the server.
    let answers: [String: String]?

    private static let fields: [(key: String, field: PhotoReadingField)] = [
        ("scene_type", .scene), ("build_phase", .phase), ("intent", .intent),
        ("paint_state", .paint), ("rust_severity", .rust), ("completeness", .assembly),
    ]

    /// The answers in the photo viewer's words; a key or code it doesn't know reads as plain words, never dropped.
    var values: [(label: String, value: String)] {
        let answers = (answers ?? [:]).compactMapValues(NukeDisplay.text)
        let known = Self.fields.compactMap { f in
            answers[f.key].map { (f.field.rawValue, f.field.words(for: $0) ?? AgentWords.plain($0)) }
        }
        let other = answers.filter { a in !Self.fields.contains { $0.key == a.key } }
            .sorted { $0.key < $1.key }.map { (AgentWords.plain($0.key), AgentWords.plain($0.value)) }
        return known + other
    }
    var sentence: String? { NukeDisplay.text(said) }
    var hasWords: Bool { sentence != nil || !values.isEmpty }
}

/// One photo and every read the agent finished on it, newest first: two reads of a photo are one tile.
struct AgentPhoto: Identifiable {
    let id: UUID
    var readings: [AgentReading]
    /// The read that names its car, when it is on one.
    private var onCar: AgentReading? { readings.first { $0.vehicle_id != nil } }
    var vehicleId: UUID? { onCar?.vehicle_id }
    var car: String? { onCar.map { NukeDisplay.text($0.vehicle) ?? "Vehicle record" } }

    /// A tile's name: what the read said or first answered, the car, and when.
    func name(now: Date = Date()) -> String {
        let said = readings.lazy.compactMap { $0.sentence ?? $0.values.first?.value }.first ?? "Photo"
        return NukeDisplay.joined([said.hasSuffix(".") ? String(said.dropLast()) : said, car ?? "not on a car yet",
                                   VehicleFirstScreen.age(readings.first?.at, now: now)], separator: ", ") ?? "Photo"
    }

    static func fold(_ readings: [AgentReading], into photos: [AgentPhoto] = []) -> [AgentPhoto] {
        var out = photos
        var at = Dictionary(uniqueKeysWithValues: photos.enumerated().map { ($1.id, $0) })
        for r in readings {
            if let i = at[r.image_id] {
                if !out[i].readings.contains(where: { $0.id == r.id }) { out[i].readings.append(r) }
            } else {
                at[r.image_id] = out.count
                out.append(AgentPhoto(id: r.image_id, readings: [r]))
            }
        }
        return out
    }
}

// MARK: The window in day squares

/// The reader's days, oldest first: one row up to a month, else Monday-first week columns as on the garage card.
struct AgentWindow: Equatable {
    private static let grid = 30
    let start: Int
    let end: Int

    init?(from: String?, to: String?) {
        guard let from, let to, let a = BuildBarcode.epochDay(from), let b = BuildBarcode.epochDay(to),
              a <= b, b - a < 366 else { return nil }
        (start, end) = (a, b)
    }

    var count: Int { end - start + 1 }
    var rows: Int { count > Self.grid ? 7 : 1 }
    var columns: Int { Self.grid }
    /// The first day's square: its weekday in week columns, else 0.
    var first: Int { rows == 1 ? 0 : GarageAxis.weekday(start) }

    func square(_ day: String) -> Int? {
        guard let at = BuildBarcode.epochDay(day), at >= start, at <= end else { return nil }
        return at - start + first
    }

    /// The day under a tap, as an epoch day; nil outside the window.
    func day(at point: CGPoint, width: CGFloat) -> Int? {
        let unit = width / (CGFloat(columns) - 0.16)
        guard unit > 0, point.x >= 0 else { return nil }
        let row = rows == 1 ? 0 : Int((point.y / unit).rounded(.down))
        guard (0..<rows).contains(row) else { return nil }
        let at = start + Int(point.x / unit) * rows + row - first
        return at >= start && at <= end ? at : nil
    }
}

// MARK: Words

enum AgentWords {
    private static let english = Locale(identifier: "en_US")
    private static func some(_ n: Int?) -> Int? { n.flatMap { $0 > 0 ? $0 : nil } }
    /// "1,204", grouped as on the web whatever the phone's region.
    static func count(_ n: Int) -> String { n.formatted(.number.locale(english)) }
    static func count(_ n: Int, _ noun: String) -> String { count(n) + " " + noun + (n == 1 ? "" : "s") }

    /// "5 photos read · 3 facts on 1 car", all time. Nil when nothing is counted yet: no zero is printed.
    static func did(_ a: MyAgent) -> String? {
        let photos = some(a.outputs?.photos_read).map { count($0, "photo") + " read" }
        let cars = some(a.outputs?.cars).map { " on " + count($0, "car") } ?? ""
        return NukeDisplay.joined([photos, some(a.outputs?.facts).map { count($0, "fact") + cars }])
    }

    /// The row's second line, and what stands under it when there are no squares to draw. Nothing is said twice. An agent
    /// Nuke doesn't know by name is told apart by its client and where it signs in. One with no counts says what the window
    /// holds, never that it made nothing: the server counts facts a few cars at a time.
    static func lines(_ a: MyAgent, days: Int) -> (what: String, under: String?) {
        let none = noReads(a, days: days)
        if let did = did(a) { return (did, none) }
        if a.agent == "other", let all = a.connections, let first = all.first {
            return (client(first, of: a) + (all.count > 1 ? " and \(all.count - 1) more" : ""), none)
        }
        guard let none else { return (reads(a.usage?.reads, of: a.usage?.reads_asked) + " in \(days) days", nil) }
        // Its sign-in was used, so "nothing yet" would contradict the age beside it.
        return (a.last_active_at != nil || some(a.usage?.calls) != nil ? none : "Nothing recorded yet", nil)
    }

    static func client(_ c: MyAgent.Connection, of a: MyAgent) -> String {
        NukeDisplay.joined([c.client ?? a.name, a.agent == "other" ? c.returns_to : nil]) ?? a.name
    }

    /// What stands where the squares would, when there are none to draw. It speaks for the reads Nuke recorded and nothing
    /// else: an agent can file facts, or use its sign-in, without one.
    static func noReads(_ a: MyAgent, days: Int) -> String? {
        guard some(a.usage?.reads_asked) == nil else { return nil }
        return (some(a.usage?.calls).map { count($0, "call") } ?? "No photo reads recorded") + " in \(days) days"
    }

    /// Under the photo-reading switch: whose plan and today's use, or since when it is off and what waits. `agent` is the
    /// source's name. Reads, not photos: one photo can be read twice. A read that came without a token count makes the total "at least".
    static func reading(_ r: PhotoReading, agent: String?) -> String {
        guard r.on else {
            let since = r.changed_at.flatMap(ISO8601DateFormatter.flexible).map { "Off since " + $0.formatted(.dateTime.month(.abbreviated).day().locale(english)) }
            return NukeDisplay.joined([since ?? "Off", some(r.waiting).map { count($0, "photo") + " waiting" }]) ?? "Off"
        }
        if r.today?.plan_limit == true, r.source?.paid_by == "own_plan" {
            return NukeDisplay.joined(["Your \(agent ?? "AI") plan hit its limit today", used(r.today)]) ?? ""
        }
        let from: String? = r.source.flatMap { s in
            s.paid_by == "own_plan" ? "Uses your \(agent ?? "AI") plan" : NukeDisplay.text(s.paid_by).map(payer)
        }
        return NukeDisplay.joined([from, used(r.today) ?? (r.source == nil ? "No photos read yet" : "nothing read today")]) ?? ""
    }

    /// "43 reads, 1.2M tokens today"
    private static func used(_ t: PhotoReading.Today?) -> String? {
        guard let reads = some(t?.reads) else { return nil }
        guard let tokens = some(t?.tokens) else { return count(reads, "read") + " today" }
        let total = tokens.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)).locale(english))
        return count(reads, "read") + ", " + ((t?.metered ?? 0) < reads ? "at least " : "") + total + " tokens today"
    }

    static func hitLimit(_ a: MyAgent, on day: String?) -> Bool {
        day != nil && (a.usage?.by_day ?? []).contains { $0.day == day && $0.plan_limit == true }
    }

    /// "1,284 photo reads", or "5 of 11 photo reads finished" when some were asked for and not finished.
    static func reads(_ reads: Int?, of asked: Int?) -> String {
        let done = reads ?? 0
        if let asked, asked > done { return "\(count(done)) of \(count(asked, "photo read")) finished" }
        return count(done, "photo read")
    }

    /// One tapped day: "Dec 12: 1 of 2 photo reads finished, plan limit hit". A call can hit the limit on a day without reads.
    static func day(_ epochDay: Int, of u: MyAgent.Usage) -> String {
        let name = dayName(epochDay)
        guard let d = u.by_day?.first(where: { BuildBarcode.epochDay($0.day) == epochDay }) else { return "\(name): no photo reads" }
        return "\(name): " + (some(d.reads_asked) == nil ? "no photo reads" : reads(d.reads, of: d.reads_asked)) + (d.plan_limit == true ? ", plan limit hit" : "")
    }

    /// "Dec 12". A calendar day has no clock, so it is never moved into the phone's zone.
    static func dayName(_ epochDay: Int) -> String {
        Date(timeIntervalSince1970: Double(epochDay) * 86_400)
            .formatted(Date.FormatStyle(locale: english, timeZone: .gmt).month(.abbreviated).day())
    }

    static func payer(_ code: String) -> String {
        switch code {
        case "own_plan": return "On your plan"
        case "nuke_plan": return "In your Nuke plan"
        case "on_demand": return "On demand"
        case "api": return "API"
        case "nuke": return "Paid by Nuke"
        default: return plain(code)
        }
    }

    /// Who paid for what. Use with no known payer comes last and names none. Alone, its reads are already the line under
    /// the squares, so only its calls are left to say.
    static func payers(_ u: MyAgent.Usage) -> [(label: String, value: String)] {
        let all = u.by_payer ?? []
        let named = all.compactMap { p in NukeDisplay.text(p.paid_by).map { (payer($0), paid(p, among: all.count)) } }
        let rest = all.filter { NukeDisplay.text($0.paid_by) == nil && (some($0.reads) ?? some($0.calls)) != nil }
        if named.isEmpty { return rest.compactMap { some($0.calls).map { ("Calls", count($0)) } } }
        return named + rest.map { ("The rest", paid($0, among: all.count)) }
    }

    /// "4 reads · 12 calls · $1.84 list". No price beside the person's own plan, which is never billed for a read, nor
    /// for a lone payer, whose price is the total below.
    static func paid(_ p: MyAgent.Usage.Payer, among payers: Int) -> String {
        let shown = payers > 1 && p.paid_by != "own_plan" ? price(p.list_cost_usd).map { $0 + " list" } : nil
        return NukeDisplay.joined([some(p.reads).map { count($0, "read") }, some(p.calls).map { count($0, "call") },
                                   shown]) ?? "No finished reads"
    }

    /// "First reads", "Deep reads", or its own name in words: "Submit observation", "Vision batch".
    static func action(_ code: String?) -> String {
        switch NukeDisplay.text(code) {
        case nil: return "Action not recorded"
        case "classifier": return "First reads"
        case "deep_reading": return "Deep reads"
        case "receipt_ocr": return "Receipt reads"
        case let code?: return plain(code)
        }
    }

    /// "3 · 2 failed" beside the name of a read; "2 calls · 1 failed" beside a tool's.
    static func asked(_ a: MyAgent.Usage.Action) -> String {
        NukeDisplay.joined([some(a.reads).map { count($0) }, some(a.calls).map { count($0, "call") },
                            some(a.failed).map { "\(count($0)) failed" }]) ?? "None finished"
    }

    /// "2,108 in · 114 out". Shown with the price: an unpriced read reports no tokens, so alone it reads as a total.
    static func tokens(_ u: MyAgent.Usage) -> String? {
        guard some(u.priced) != nil else { return nil }
        return NukeDisplay.joined([some(u.input_tokens).map { count($0) + " in" }, some(u.output_tokens).map { count($0) + " out" }])
    }

    static func price(_ usd: Double?) -> String? {
        guard let usd, usd > 0, usd.isFinite else { return nil }
        return usd < 0.01 ? "under $0.01" : "$" + usd.formatted(.number.precision(.fractionLength(2)).rounded(rule: .toNearestOrAwayFromZero).locale(english))
    }

    /// How much of the work the list price covers: "207 of 212 attempts priced".
    static func priced(_ u: MyAgent.Usage) -> String? {
        guard let priced = some(u.priced), price(u.list_cost_usd) != nil else { return nil }
        return (u.attempts.flatMap { $0 >= priced ? "\(count(priced)) of \(count($0, "attempt"))" : nil }
            ?? count(priced, "attempt")) + " priced"
    }

    /// A list price is not a bill: the person's own plan covers its reads.
    static func unbilled(_ u: MyAgent.Usage) -> String? {
        let payers = u.by_payer ?? []
        guard priced(u) != nil, payers.contains(where: { $0.paid_by == "own_plan" }) else { return nil }
        return payers.count == 1 ? "Nothing was billed." : "Nothing was billed for reads on your plan."
    }

    /// "last 3d ago", or "just now".
    static func last(_ iso: String?, now: Date = Date()) -> String? {
        VehicleFirstScreen.age(iso, now: now).map { $0.hasSuffix("ago") ? "last \($0)" : $0 }
    }

    /// "rust_severity" → "Rust severity".
    static func plain(_ code: String) -> String {
        let words = code.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

// MARK: Reads and the one write

enum MyAgentReaders {
    /// Every signed-in account may call these three, so a 42501 is never about permission: the session couldn't be renewed
    /// and the request went out signed out.
    static func refused(_ refusal: JobRefusal) -> JobRefusal {
        refusal.kind == .notPermitted ? JobReaders.sessionEnded(refusal.reader) : refusal
    }

    private static func call<T: Decodable>(_ reader: String, _ fetch: () async throws -> Data) async -> JobLoad<T> {
        let answer: JobLoad<T> = await JobReaders.call(reader, fetch)
        if case .refused(let refusal) = answer { return .refused(refused(refusal)) }
        return answer
    }

    static func usage(days: Int) async -> JobLoad<MyAgents> {
        struct P: Encodable { let p_days: Int; let p_tz: String }
        return await call("my_agent_usage") {
            try await SupabaseService.client
                .rpc("my_agent_usage", params: P(p_days: days, p_tz: TimeZone.current.identifier)).execute().data
        }
    }

    static func outputs(agent: String, before: Int?) async -> JobLoad<AgentOutputs> {
        struct P: Encodable { let p_agent: String; let p_before: Int? }
        return await call("my_agent_outputs") {
            try await SupabaseService.client.rpc("my_agent_outputs", params: P(p_agent: agent, p_before: before)).execute().data
        }
    }

    static func photoReading() async -> JobLoad<PhotoReading> {
        await call("my_photo_reading") {
            try await SupabaseService.client.rpc("my_photo_reading", params: ["p_tz": TimeZone.current.identifier]).execute().data
        }
    }

    static func setPhotoReading(_ on: Bool) async -> JobLoad<PhotoReading> {
        struct P: Encodable { let p_on: Bool; let p_tz: String }
        return await call("set_photo_reading") {
            try await SupabaseService.client.rpc("set_photo_reading", params: P(p_on: on, p_tz: TimeZone.current.identifier)).execute().data
        }
    }

    /// True when this ended it; false when it had already ended (or isn't this account's).
    static func disconnect(_ connectionId: String) async -> JobLoad<Bool> {
        await call("disconnect_assistant") {
            try await SupabaseService.client.rpc("disconnect_assistant", params: ["p_connection_id": connectionId]).execute().data
        }
    }
}

/// The photos one agent read. Each page of ids is joined to the person's own photo rows first, and only an id that comes
/// back is a tile: no picture is made from anything else.
@MainActor
final class AgentPhotoFeed: ObservableObject {
    @Published private(set) var photos: [AgentPhoto] = []
    @Published private(set) var rows: [UUID: VehicleGalleryImage] = [:]
    @Published private(set) var cars: [AgentOutputs.Car] = []
    @Published private(set) var loaded = false
    @Published private(set) var refusal: JobRefusal?
    /// Where the next page starts; nil after the last one.
    @Published private(set) var next: Int?
    private var busy = false

    var hasMore: Bool { next != nil }

    /// The first page, then each next one. The server drops private photos after cutting a page, so one can come back
    /// short or empty: follow the cursor until something new shows, never the count.
    func load(_ agent: String) async {
        guard !busy, !loaded || hasMore else { return }
        busy = true
        defer { busy = false }
        refusal = nil
        let shown = photos.count
        for _ in 0..<5 where photos.count == shown {
            let page: AgentOutputs
            switch await MyAgentReaders.outputs(agent: agent, before: next) {
            case .loading: return
            case .refused(let r): if !Task.isCancelled { refusal = r }; return
            case .loaded(let p): page = p
            }
            let ids = Set(page.photos.items.map(\.image_id)).subtracting(rows.keys)
            do {
                let found = try await VehicleImageLoader.own(ids: Array(ids))
                guard !Task.isCancelled else { return }
                for row in found { rows[row.id] = row }
            } catch {
                if !Task.isCancelled { refusal = MyAgentReaders.refused(JobReaders.refusal("vehicle_images", error)) }
                return
            }
            if !loaded { cars = page.cars?.items ?? [] }
            photos = AgentPhoto.fold(page.photos.items.filter { rows[$0.image_id] != nil }, into: photos)
            next = page.next_before
            loaded = true
            if next == nil { return }
        }
    }
}
