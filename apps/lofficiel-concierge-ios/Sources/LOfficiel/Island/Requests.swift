// Requests.swift — the instant commit and its ladder.
//
// One short form writes one concierge_inquiries row through the concierge_request
// RPC (client-made id, so a retry never doubles). The id is remembered on the phone
// before the network call. An uncertain receipt remains available for a
// same-ID retry. The ladder is read back
// through concierge_request_status (only this device's rows).
//
// Every kind passes one gate first: if the house says it can't take requests, the
// request stays on the phone. Nothing leaves later unless the guest taps again.
//
// Nothing is sent to any supplier and no payment is taken. The house is told by
// concierge-notify, which sweeps new rows every five minutes. The guest who asked for it is told
// on this phone when the house answers (RequestNotices.swift).

import Combine
import SwiftUI

/// The ladder, in plain words. Server states only (concierge_inquiries_status_chk).
enum RequestLadder {
    static let steps: [(key: String, label: String)] = [
        ("requested", "Received"),
        ("connecting", "Being arranged"),
        ("connected", "House in touch"),
        ("confirming", "Confirming"),
        ("order_confirmed", "Confirmed"),
        ("delivery_in_process", "Under way"),
        ("delivered", "Done"),
    ]
    static func label(_ status: String) -> String {
        switch status {
        case "sending": return "Sending…"
        case "unsent": return "Not sent yet"
        case "claimed": return "House in touch"
        case "closed": return "Closed"
        case "closed_no_stock": return "Closed — not available"
        default: return steps.first { $0.key == status }?.label ?? "With the house"
        }
    }
    /// Index on the ladder (claimed sits with connected).
    static func index(_ status: String) -> Int? {
        if status == "claimed" { return 2 }
        return steps.firstIndex { $0.key == status }
    }
    static func isClosed(_ status: String) -> Bool { status == "closed" || status == "closed_no_stock" }
    /// Nothing more will happen, so the guest can ask again.
    static func isFinished(_ status: String) -> Bool { isClosed(status) || status == "delivered" }

    /// What was asked about, in a guest's word.
    static func kind(_ r: IslandRequest) -> String {
        switch r.kind {
        case "island_consult": return "Advice"
        case "island_event": return "Event"
        case "ad", "brand", "piece": return "Magazine"
        case "product": return "Shop"
        default: return r.kind.capitalizedFirst
        }
    }

    /// "Sun 27 Dec 2026, 5 nights, 2 guests", when the guest gave a date and a party.
    static func when(_ context: [String: String]) -> String? {
        guard let from = context["from"], IslandDay.date(from) != nil,
              let guests = (context["guests"] ?? context["party"]).flatMap({ Int($0) }) else { return nil }
        var day = IslandDay.label(from, "EEE d MMM yyyy")
        if let through = context["through"], through != from { day += " to " + IslandDay.label(through, "EEE d MMM yyyy") }
        if let time = context["time"] { day += " at " + time }
        var words = [day]
        if let nights = context["nights"].flatMap({ Int($0) }) { words.append("\(nights) " + (nights == 1 ? "night" : "nights")) }
        words.append("\(guests) " + (guests == 1 ? "guest" : "guests"))
        return words.joined(separator: ", ")
    }
}

@MainActor
@Observable
final class RequestStore {
    static let shared = RequestStore()

    private(set) var requests: [IslandRequest] = []
    private(set) var lastRefresh: Date?
    private(set) var refreshError: String?
    /// What the house last said about taking requests in the app. Every control and form reads this one.
    private(set) var house: GuideDeskStatus.Answer?
    private var houseAsked = Date.distantPast
    /// What to tell the guest about a request that left without a clear receipt.
    private var unclear: [UUID: String] = [:]
    private let key = "island.requests.v1"

    /// The device identity the house already keys requests on.
    var clientId: UUID { UUID(uuidString: DeviceID.value) ?? UUID() }

    #if DEBUG
    /// A screen test of the notices (`PhoneNotices.rehearse`). The house receives every request, in memory only, and a tapped
    /// notice is about one it has answered.
    static let noticeTest = GuideStore.testing ? ProcessInfo.processInfo.environment["LOFFICIEL_TEST_NOTICES"] : nil
    #endif

    private init() {
        #if DEBUG
        if let test = Self.noticeTest {
            if test.hasPrefix("tap") {
                var asked = IslandRequest(id: UUID(), kind: "restaurant", subject: "Table for two", context: [:], createdAt: .now, status: "requested")
                asked.houseReply = "Eight o’clock is yours."; asked.houseReplyAt = .now
                requests = [asked]
            }
            return
        }
        #endif
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder.iso.decode([IslandRequest].self, from: data) {
            requests = saved.map { original in
                var restored = original
                if restored.status == "sending" { restored.status = "unsent" }
                return restored
            }
        }
    }

    private func persist() {
        #if DEBUG
        if Self.noticeTest != nil { return }
        #endif
        if let data = try? JSONEncoder.iso.encode(requests) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func request(for unitKey: String) -> IslandRequest? {
        requests.first { ($0.context["guide_key"] ?? $0.context["unit"]) == unitKey && !RequestLadder.isClosed($0.status) }
    }

    /// The one still open, or the last one when all are finished.
    func latest(for unitKey: String) -> IslandRequest? {
        let asked = requests.filter { ($0.context["guide_key"] ?? $0.context["unit"]) == unitKey }
        return asked.first { !RequestLadder.isFinished($0.status) } ?? asked.first
    }

    // ─── The gate ────────────────────────────────────────────────────────────

    /// Why nothing can leave the phone now.
    var gateLine: String? {
        switch house {
        case .closed: return "The house isn’t taking requests in the app right now."
        case .offline: return "You’re offline."
        case .unknown: return "We couldn’t verify the house is receiving requests."
        case .open, .none: return nil
        }
    }
    /// With the gate shut a form only saves, and its button says so.
    var saves: Bool { gateLine != nil }
    var sendLabel: String { saves ? "Save on this phone" : "Send to the house" }
    /// What every form says before the guest asks.
    var promise: String {
        gateLine.map { $0 + " You can save your request here and send it later from Plans, under Requests." }
            ?? "Tell the house what you’re after. The answer appears in Plans, under Requests, on this phone. No checkout, no obligation."
    }

    /// A yes or a no is kept for three minutes. Anything less clear is asked again.
    @discardableResult
    func askHouse(fresh: Bool = false) async -> GuideDeskStatus.Answer {
        if !fresh, let house, house == .open || house == .closed,
           Date.now.timeIntervalSince(houseAsked) < 180 { return house }
        let answer = await GuideDeskStatus.ask()
        house = answer
        houseAsked = .now
        return answer
    }

    /// While a page that takes requests is open, a check that failed is made again, so its line goes when the answer comes.
    func watchHouse() async {
        while !Task.isCancelled {
            let answer = await askHouse()
            guard answer == .unknown || answer == .offline else { return }
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
        }
    }

    /// Why a request is still on the phone.
    func unsentLine(_ r: IslandRequest) -> String {
        if let line = unclear[r.id] { return line }
        guard let gateLine else { return "Saved on this phone. Tap Try again to send it." }
        return "Saved on this phone. " + gateLine + (house == .offline ? " Try again when you have a connection." : "")
    }

    /// The instant commit. Remembered first, then sent, unless the guest was offered only to save it.
    @discardableResult
    func commit(kind: String, subject: String, context: [String: String], message: String? = nil, saving: Bool = false) async -> IslandRequest {
        var subject = subject
        #if DEBUG
        if ProcessInfo.processInfo.environment["LOFFICIEL_UITEST"] == "1" { subject = "TEST (app proof, ignore) — " + subject }
        #endif
        var r = IslandRequest(id: UUID(), kind: kind, subject: subject, context: context,
                              createdAt: .now, status: saving ? "unsent" : "sending")
        r.pendingMessage = message
        r.submissionAttempted = false
        if r.isGuide { r.guideMessage = message }
        requests.insert(r, at: 0)
        persist()
        return saving ? r : await send(r, message: message)
    }

    func retry(_ r: IslandRequest) async {
        guard let current = requests.first(where:{ $0.id == r.id }), current.status == "unsent" else { return }
        _ = await send(current, message: current.pendingMessage, fresh: true)
    }

    /// A draft needs no network. Older requests and interrupted submissions
    /// need a status read first, since a lost receipt can hide an actual reply.
    func remove(_ r: IslandRequest) async {
        guard let current = requests.first(where: { $0.id == r.id }), current.status == "unsent" else { return }
        if !current.localDraft {
            await refresh()
            guard refreshError == nil else { unclear[r.id] = refreshError; return }
            guard requests.first(where: { $0.id == r.id })?.status == "unsent" else { return }
        }
        requests.removeAll { $0.id == r.id }
        unclear[r.id] = nil
        persist()
    }

    private struct Row: Decodable { let id: UUID; let status: String }

    private func send(_ r: IslandRequest, message: String?, fresh: Bool = false) async -> IslandRequest {
        var r = r
        r.status = "sending"; replace(r)
        unclear[r.id] = nil
        await askHouse(fresh: fresh)
        guard !saves else { return keep(r) }
        #if DEBUG
        if Self.noticeTest != nil { r.acknowledge("requested"); replace(r); return r }
        if GuideStore.testing { return keep(r) }
        #endif
        struct Params: Encodable {
            let p_id: UUID; let p_client_id: UUID; let p_subject_kind: String
            let p_subject: String; let p_context: [String: String]; let p_message: String?
        }
        // Persist before handing the ID to the network. A process killed
        // after this point must reconcile the receipt before discarding it.
        r.submissionAttempted = true
        replace(r)
        do {
            let rows = try await IslandREST.rpc("concierge_request", Params(
                p_id: r.id, p_client_id: clientId, p_subject_kind: r.kind,
                p_subject: r.subject, p_context: r.context.merging(["surface": "ios_island"]) { a, _ in a },
                p_message: message), as: Row.self)
            guard let receipt = rows.first(where: { $0.id == r.id }) else { throw URLError(.badServerResponse) }
            r.acknowledge(receipt.status)
            Haptics.commit()
        } catch {
            if GuideDeskStatus.noConnection(error) {
                house = .offline
            } else if (error as NSError).domain == IslandREST.domain, (error as NSError).code == 429 {
                unclear[r.id] = "Saved on this phone. Too many requests in the last hour. Try again later."
            } else {
                unclear[r.id] = "Saved on this phone. The house didn’t confirm it. Try again."
                let kept = keep(r)
                // The house can have it although the answer was lost on the way.
                await refresh()
                guard let known = requests.first(where: { $0.id == r.id }), known.status != "unsent" else { return kept }
                unclear[r.id] = nil
                return known
            }
            return keep(r)
        }
        replace(r)
        if r.status != "requested" {
            await refresh()
            return requests.first { $0.id == r.id } ?? r
        }
        return r
    }

    private func keep(_ r: IslandRequest) -> IslandRequest {
        var r = r
        r.status = "unsent"; replace(r)
        Haptics.reject()
        return r
    }

    private func replace(_ r: IslandRequest) {
        if let i = requests.firstIndex(where: { $0.id == r.id }) { requests[i] = r } else { requests.insert(r, at: 0) }
        persist()
    }

    func refresh() async {
        // An interrupted response may have reached the desk. A status
        // read can recover it without resending the guest's message.
        let ids = requests.filter(\.needsStatus).map(\.id)
        guard !ids.isEmpty else { refreshError = nil; lastRefresh = .now; return }
        struct Params: Encodable { let p_client_id: UUID; let p_ids: [UUID] }
        do {
            #if DEBUG
            if GuideStore.testing && ProcessInfo.processInfo.environment["LOFFICIEL_TEST_DESK"] == "disconnected" {
                throw URLError(.notConnectedToInternet)
            }
            #endif
            // The status function caps its answer at 200 rows per read.
            for start in stride(from:0, to:ids.count, by:200) {
                let batch = Array(ids[start..<min(start + 200, ids.count)])
                let rows = try await IslandREST.rpc("concierge_request_status", Params(p_client_id:clientId,p_ids:batch), as: IslandStatus.self)
                for row in rows {
                    guard var r = requests.first(where: { $0.id == row.id }) else { continue }
                    guard r.apply(row) else { continue }
                    replace(r)
                }
            }
            refreshError = nil
            lastRefresh = .now
        } catch {
            refreshError = "Couldn’t reach the house. Your requests are kept on this phone."
        }
    }
}

extension JSONDecoder {
    static let iso: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
extension JSONEncoder {
    static let iso: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

// ─── The control ────────────────────────────────────────────────────────────

/// What the house has to know first, by what is asked for.
private enum RequestFacts {
    case stay, table, day, line
    init(_ kind: String) {
        switch kind {
        case "villa", "hotel": self = .stay
        case "restaurant": self = .table
        case "activity", "event": self = .day
        default: self = .line
        }
    }
}

/// One "Request" control. Shows the live ladder state once committed.
struct RequestControl: View {
    let kind: String
    let subject: String
    let unitKey: String
    var context: [String: String] = [:]
    @State private var store = RequestStore.shared
    @State private var asking = false
    @State private var openTray = false

    private var again: String { RequestFacts(kind) == .line || kind == "event" ? "Ask again" : "Ask about another date" }

    var body: some View {
        let last = store.latest(for: context["guide_key"] ?? unitKey)
        VStack(alignment: .leading, spacing: 10) {
            if let last {
                Button { openTray = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: last.status == "unsent" ? "exclamationmark.arrow.circlepath"
                              : (last.status == "sending" ? "paperplane" : "checkmark.circle.fill"))
                        Text(RequestLadder.label(last.status))
                        Spacer(minLength: 0)
                        Text(AsOf.relative(last.createdAt)).font(.avenir(12)).foregroundStyle(Color.roomInkSoft)
                    }
                    .font(.avenir(16, .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12).padding(.horizontal, 16)
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier("request.status")
                if last.status == "unsent" { UnsentNote(request: last) }
            }
            if last.map({ RequestLadder.isFinished($0.status) }) ?? true {
                HouseButton(title: last == nil ? "Request" : again, symbol: "hand.tap") { Haptics.press(); asking = true }
                    .accessibilityIdentifier("request.commit")
                if let line = store.gateLine {
                    Text(line).font(.avenir(14)).foregroundStyle(Color.roomInkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("request.house")
                }
            }
        }
        .task { await store.watchHouse() }
        // On the stack, not on the button: the button goes once the request is sent.
        .sheet(isPresented: $asking) {
            NavigationStack { RequestForm(kind: kind, subject: subject, unitKey: unitKey, context: context) }
        }
        .sheet(isPresented: $openTray) {
            NavigationStack {
                // Straight to what was said about this one. A request still on the phone has nothing to read yet.
                if let last, !["unsent", "sending"].contains(last.status) {
                    GuideConversation(request: last).toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { openTray = false }.tint(.primary) }
                    }
                } else { RequestsTray() }
            }
        }
    }
}

/// The few facts the house needs and one line. No contact field: the answer comes back to this phone.
private struct RequestForm: View {
    let kind: String
    let subject: String
    let unitKey: String
    let context: [String: String]
    @State private var from: Date
    @State private var nights = 7
    @State private var guests = 2
    @State private var note = ""
    @State private var sending = false
    @State private var sent: UUID?
    @State private var store = RequestStore.shared
    @Environment(\.dismiss) private var dismiss

    init(kind: String, subject: String, unitKey: String, context: [String: String]) {
        self.kind = kind
        self.subject = subject
        self.unitKey = unitKey
        self.context = context
        let day = context["from"] ?? IslandDay.shift(IslandDay.key(.now), RequestFacts(kind) == .stay ? 7 : 1)
        _from = State(initialValue: IslandDay.clock(day, "20:00") ?? .now)
    }

    private var facts: RequestFacts { RequestFacts(kind) }
    private var line: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            if let asked = store.requests.first(where: { $0.id == sent }) {
                Section { RequestSummary(request: asked) }
            } else {
                Section {
                    Text(subject).font(.didot(22, relativeTo: .title2))
                    fields
                } footer: {
                    Text(store.promise).font(.avenir(13)).accessibilityIdentifier("request.promise")
                }
                Section {
                    HouseButton(title: store.sendLabel, busy: sending) { send() }
                        .disabled(sending || (facts == .line && line.isEmpty))
                        .accessibilityIdentifier("request.send")
                }.houseRow()
            }
        }
        .houseForm()
        .font(.avenir(16)).tint(.roomRed)
        .environment(\.timeZone, IslandDay.zone)
        .navigationTitle("Ask the house").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.accessibilityIdentifier("request.close") } }
        .task { await store.watchHouse() }
    }

    @ViewBuilder private var fields: some View {
        if facts == .table {
            DatePicker("Day", selection: $from, in: Date.now..., displayedComponents: .date)
                .accessibilityIdentifier("request.from")
            DatePicker("Time", selection: $from, in: Date.now..., displayedComponents: .hourAndMinute)
                .accessibilityIdentifier("request.time")
        } else if facts != .line {
            DatePicker(facts == .stay ? "Arrival" : "Day", selection: $from,
                       in: IslandDay.calendar.startOfDay(for: .now)..., displayedComponents: .date)
                .accessibilityIdentifier("request.from")
        }
        if facts == .stay {
            Stepper("Nights   \(nights)", value: $nights, in: 1...60).accessibilityIdentifier("request.nights")
        }
        if facts != .line {
            Stepper("Guests   \(guests)", value: $guests, in: 1...40).accessibilityIdentifier("request.guests")
        }
        TextField(facts == .line ? "What are you after, and for when?" : "Anything we should know?", text: $note, axis: .vertical)
            .lineLimit(2...5)
            .onChange(of: note) { note = String(note.prefix(600)) }
            .accessibilityIdentifier("request.note")
    }

    private func send() {
        guard !sending else { return }
        sending = true
        var asked = ["unit": unitKey]
        if facts != .line {
            asked["from"] = IslandDay.key(from)
            asked["guests"] = String(guests)
        }
        if facts == .stay { asked["nights"] = String(nights) }
        if facts == .table {
            let time = IslandDay.calendar.dateComponents([.hour, .minute], from: from)
            asked["time"] = String(format: "%02d:%02d", time.hour ?? 20, time.minute ?? 0)
        }
        if !line.isEmpty { asked["note"] = line }
        // The day goes first: the email to the house shows only the start of the message.
        let message = [RequestLadder.when(asked).map { $0 + "." }, asked["note"]].compactMap { $0 }.joined(separator: "\n")
        let saving = store.saves
        Task {
            sent = await store.commit(kind: kind, subject: subject, context: context.merging(asked) { _, new in new },
                                      message: message, saving: saving).id
            sending = false
        }
    }
}

/// After the tap: what was asked, for when, and where the answer comes.
struct RequestSummary: View {
    let request: IslandRequest
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(RequestLadder.label(request.status)).font(.didot(22, relativeTo: .title2))
                .accessibilityIdentifier("request.result")
            Text(request.subject).font(.avenir(16, .semibold))
            RequestWords(request: request)
            if request.status == "unsent" {
                UnsentNote(request: request)
            } else {
                Text("The answer appears in Plans, under Requests, on this phone.").font(.avenir(14))
                NoticeAsk(request: request)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
    }
}

/// The date, the party, the guest's own line, and when the request was made.
struct RequestWords: View {
    let request: IslandRequest
    var body: some View {
        if let when = RequestLadder.when(request.context) { Text(when).font(.avenir(15)) }
        if let note = request.context["note"] { Text(note).font(.avenir(15)).foregroundStyle(Color.roomInkSoft) }
        Text((request.status == "unsent" ? "Saved " : "Asked ") + AsOf.absolute(request.createdAt))
            .font(.avenir(12)).foregroundStyle(Color.roomInkSoft)
    }
}

/// Why a request is still on the phone. Only a tap here sends it or takes it off.
struct UnsentNote: View {
    let request: IslandRequest
    @State private var store = RequestStore.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.unsentLine(request)).font(.avenir(14)).foregroundStyle(Color.roomInkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("request.unsent")
            HStack {
                Button("Try again") { Task { await store.retry(request) } }.tint(.primary)
                    .accessibilityIdentifier("request.retry")
                Spacer()
                Button("Remove", role: .destructive) { Task { await store.remove(request) } }
                    .accessibilityIdentifier("request.remove")
            }
            .font(.avenir(15, .semibold)).buttonStyle(.glass).controlSize(.large)
        }
    }
}

// ─── The tray ───────────────────────────────────────────────────────────────

struct RequestsTray: View {
    @State private var store = RequestStore.shared
    @Environment(\.dismiss) private var dismiss
    private let ticker = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    var body: some View {
        List {
            if store.requests.isEmpty {
                ContentUnavailableView("Nothing requested yet", systemImage: "hand.tap",
                                       description: Text("Tap Request on a villa, restaurant, hotel or shop. Your request and its answer appear here."))
            }
            ForEach(store.requests) { r in
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(r.subject).font(.avenir(17, .semibold))
                            Spacer()
                            Text(RequestLadder.kind(r)).font(.avenir(12)).foregroundStyle(Color.roomInkSoft)
                        }
                        RequestWords(request: r)
                        LadderView(status: r.status)
                        if let placement = r.placement {
                            Label(placement, systemImage:"calendar.badge.checkmark").font(.avenir(15))
                            if r.status == "delivered" { Text("Arrival reported by the house.").font(.avenir(12)) }
                        }
                        if let reply = r.houseReply {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(reply).font(.avenir(15))
                                Text("The house · \(AsOf.relative(r.houseReplyAt))").font(.avenir(12)).foregroundStyle(Color.roomInkSoft)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassEffect(.regular, in: .rect(cornerRadius: 12))
                        }
                        if let u = r.serverUpdatedAt {
                            Text("Updated \(AsOf.relative(u))").font(.avenir(12)).foregroundStyle(Color.roomInkSoft)
                        }
                        if r.status == "unsent" {
                            UnsentNote(request: r)
                        } else if r.status != "sending" {
                            NavigationLink {
                                GuideConversation(request:r)
                            } label: { Label("Conversation",systemImage:"bubble.left.and.bubble.right").font(.avenir(16)) }
                                .accessibilityIdentifier("request.conversation")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            if let err = store.refreshError {
                Section { Text(err).font(.avenir(13)).foregroundStyle(Color.roomInkSoft) }
            }
        }
        .houseForm()
        .navigationTitle("Requests")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { dismiss() } label: { Image(systemName: "xmark") }.tint(.primary).accessibilityLabel("Close")
            }
        }
        .task { await store.watchHouse() }
        .task { await store.refresh() }
        .refreshable { await store.askHouse(fresh: true); await store.refresh() }
        .onReceive(ticker) { _ in Task { await store.refresh() } }
    }
}

/// The status ladder: seven steps, the current one lit.
struct LadderView: View {
    let status: String
    var body: some View {
        let idx = RequestLadder.index(status)
        let closed = RequestLadder.isClosed(status)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(Array(RequestLadder.steps.enumerated()), id: \.offset) { i, _ in
                    Capsule()
                        .fill(closed ? Color.secondary.opacity(0.4)
                              : (idx.map { i <= $0 } ?? false) ? Color.lofficielRed : Color.secondary.opacity(0.2))
                        .frame(height: 5)
                }
            }
            Text(RequestLadder.label(status)).font(.avenir(15, .semibold))
                .accessibilityIdentifier("ladder.label")
        }
    }
}
