// CarChats.swift: a person's chats with agents about one car, whichever door they came through (this app, Claude Code, Codex, a connector).
//
// The rows come from vehicle_chats and chat_read; what the person writes goes in through chat_say, and their own computer answers with their own
// Claude login (supabase/migrations/20261231083000_agent_chats_on_cars.sql, scripts/agent-chats/README.md). This file reads, sends and puts the
// lines in order. It draws nothing.

import Foundation
import Observation
import Supabase

/// The computer that answers for this person.
struct ChatComputer: Decodable, Equatable, Hashable, Sendable {
    let name: String
    let seen_at: String?
    let answers: Bool
    let plan_used: Double?
}

struct CarChat: Decodable, Identifiable, Equatable, Hashable, Sendable {
    /// The newest thing the agent answered or asked, so a finished piece of work shows without opening the chat.
    struct Last: Decodable, Equatable, Hashable, Sendable { let kind: String; let body: String; let said_at: String? }

    let id: String
    let agent_name: String
    let door: String
    let title: String?
    let state: String
    let doing: String?
    let goes_on: Bool
    let turns: Int
    let last_at: String?
    let last: Last?

    var works: Bool { state == "working" || state == "new" }
    /// Lives in this app: it can be written to as it is. Any other goes on in a new one.
    var isHere: Bool { state != "elsewhere" }
}

struct CarChats: Decodable, Equatable, Sendable {
    let computer: ChatComputer?
    /// How many more chats touched the car without being about it.
    let touched: Int
    let chats: [CarChat]

    /// Nothing is drawn for a person who has neither a chat about this car nor a computer that could answer one.
    var shows: Bool { computer != nil || !chats.isEmpty }
}

struct ChatMessage: Decodable, Identifiable, Equatable, Hashable, Sendable {
    /// Read leniently: a door may put something else into a field, and a message is worth showing without it.
    struct Detail: Decodable, Equatable, Hashable, Sendable {
        /// A photo of the person's that a question is about, by its row.
        struct Photo: Decodable, Equatable, Hashable, Sendable { let id: String }
        /// Something done or asked for the person through their orb (orb_acts); the turn has its id.
        struct Act: Decodable, Equatable, Hashable, Sendable { let id: String, ability: String, kind: String?, car: String?, args: OrbArgs?, state: String }
        var choices: [String]?, why: String?, answers: String?, path: String?, name: String?, type: String?, size: Int?, final: Bool?, photos: [Photo]?, car: String?, act: Act?

        private enum Key: String, CodingKey { case choices, why, answers, path, name, type, size, final, photos, car, act }
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: Key.self) else { return }
            choices = try? c.decode([String].self, forKey: .choices)
            why = try? c.decode(String.self, forKey: .why)
            answers = try? c.decode(String.self, forKey: .answers)
            path = try? c.decode(String.self, forKey: .path)
            name = try? c.decode(String.self, forKey: .name)
            type = try? c.decode(String.self, forKey: .type)
            size = try? c.decode(Int.self, forKey: .size)
            final = try? c.decode(Bool.self, forKey: .final)
            photos = try? c.decode([Photo].self, forKey: .photos)
            car = try? c.decode(String.self, forKey: .car)
            act = try? c.decode(Act.self, forKey: .act)
        }
    }

    let id: String
    let seq: Int
    let who: String
    let kind: String
    let body: String
    let detail: Detail?
    let said_at: String?
    /// The person's message has reached the agent.
    let taken: Bool

    var isPerson: Bool { who == "person" }
}

struct ChatRead: Decodable, Equatable, Sendable {
    struct Before: Decodable, Equatable, Hashable, Sendable { let id: String; let title: String?; let door: String }

    let id: String
    let title: String?
    let door: String
    let state: String
    let doing: String?
    let goes_on: Bool
    let turns: Int
    let last_at: String?
    /// false: the text is still on the person's computer and has been asked for.
    let text_here: Bool
    let continues: Before?
    let computer: ChatComputer?
    let messages: [ChatMessage]
}

enum ChatWords {
    /// The door a chat came through, as people call it.
    static func door(_ door: String, agent: String = "Claude") -> String {
        switch door {
        case "claude-code": return "Claude Code"
        case "codex": return "Codex"
        default: return agent
        }
    }

    /// The first words of a chat on one line; a chat without any is named by its door.
    static func title(_ raw: String?, door: String) -> String {
        let line = (raw ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? ChatWords.door(door) : line
    }

    /// "22:41" today, "Dec 28" this year, "Dec 28, 2025" before.
    static func when(_ iso: String?, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let date = ProfileClock.date(iso) else { return nil }
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) { return date.formatted(.dateTime.month(.abbreviated).day()) }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    /// The days photos were taken on: "Taken Oct 15, 2026", "Taken Oct 14 to Nov 2, 2026". Undated ones say nothing.
    static func taken(_ stamps: [String?], calendar: Calendar = .current) -> String? {
        let days = stamps.compactMap { ProfileClock.date($0) }
        guard let first = days.min(), let last = days.max() else { return nil }
        let day = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
        if calendar.isDate(first, inSameDayAs: last) { return "Taken \(first.formatted(day.year()))" }
        let sameYear = calendar.isDate(first, equalTo: last, toGranularity: .year)
        return "Taken \(first.formatted(sameYear ? day : day.year())) to \(last.formatted(day.year()))"
    }

    /// What the person says with a tap under photos: how many of those they were shown are this car's, and how many are on it now.
    static func placed(_ picked: Int, on: Int, of shown: Int) -> String {
        if picked == 0 { return shown == 1 ? "That is not this car's." : "None of the \(shown) are this car's." }
        let which = shown == 1 ? "That is this car's" : picked == shown ? "All \(shown) are this car's" : "\(picked) of the \(shown) \(picked == 1 ? "is" : "are") this car's"
        if on == picked { return "\(which), and on it now." }
        return on == 0 ? "\(which), but could not be put on it." : "\(which). \(on) \(on == 1 ? "is" : "are") on it now, \(picked - on) could not be put there."
    }
}

// MARK: The order on screen

/// What a chat shows, line by line. An agent writes many notes to itself while it works; they fold together with its steps, and what stands open
/// is what it answered, asked and made.
enum ChatLine: Identifiable, Equatable {
    case day(String, Date)
    case person(ChatMessage)
    case answer(ChatMessage)
    case work([ChatMessage])
    case question(ChatMessage, open: Bool)
    case file(ChatMessage)
    /// Waits for the person's yes before it happens.
    case ask(ChatMessage)

    var id: String {
        switch self {
        case .day(let before, _): return "day-" + before
        case .person(let m), .answer(let m), .file(let m), .ask(let m), .question(let m, _): return m.id
        case .work(let steps): return "work-" + (steps.first?.id ?? "")
        }
    }

    static func lines(_ messages: [ChatMessage], calendar: Calendar = .current) -> [ChatLine] {
        // The last words before the person speaks again, or before the end, are the answer. An agent that goes on by itself marks each round's
        // answer (detail.final), because nobody speaks between its rounds.
        var answers = Set<String>(); var searching = true
        for m in messages.reversed() {
            if m.isPerson { searching = true } else if m.kind == "text", searching || m.detail?.final == true { answers.insert(m.id); searching = false }
        }
        var out: [ChatLine] = []; var work: [ChatMessage] = []; var day: Date?
        func flush() { if !work.isEmpty { out.append(.work(work)); work = [] } }
        for (i, m) in messages.enumerated() {
            if let said = ProfileClock.date(m.said_at), day.map({ !calendar.isDate($0, inSameDayAs: said) }) ?? true {
                flush(); day = said; out.append(.day(m.id, said))
            }
            if m.isPerson { flush(); out.append(.person(m)); continue }
            switch m.kind {
            case "question": flush(); out.append(.question(m, open: isOpen(m, in: messages[(i + 1)...])))
            case "file": flush(); out.append(.file(m))
            case "text" where answers.contains(m.id): flush(); out.append(.answer(m))
            case _ where m.detail?.act?.state == "asked": flush(); out.append(.ask(m))
            default: work.append(m)
            }
        }
        flush()
        return out
    }

    /// A question stands open until the person answers it, or writes anything else that is not the answer to another one.
    private static func isOpen(_ question: ChatMessage, in later: ArraySlice<ChatMessage>) -> Bool {
        !later.contains { $0.isPerson && ($0.detail?.answers == nil || $0.detail?.answers == question.id) }
    }

    /// "14 steps", "3 notes, 14 steps".
    static func count(_ work: [ChatMessage]) -> String {
        let notes = work.filter { $0.kind == "text" }.count; let steps = work.count - notes
        return [notes > 0 ? NukeDisplay.count(notes, "note") : nil, steps > 0 ? NukeDisplay.count(steps, "step") : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// The line under the last message: what is going on now.
enum ChatFoot: Equatable {
    case rest
    case working(String)
    /// Something waits for the computer, and it does not answer.
    case away(name: String, since: String?)
    /// It would go on by itself and says why it does not.
    case paused(String)
    case bringing(name: String)
    case gone

    static func of(_ chat: ChatRead?, unread: Bool, messages: Int) -> ChatFoot {
        guard let chat else { return .rest }
        let computer = chat.computer; let away = ChatFoot.away(name: computer?.name ?? "Your computer", since: computer?.seen_at)
        if chat.state == "elsewhere" {
            if chat.text_here { return messages == 0 ? .gone : .rest }
            return computer?.answers == true ? .bringing(name: computer?.name ?? "") : away
        }
        if chat.state == "new" || chat.state == "working" || unread {
            return computer?.answers == true ? .working(chat.doing ?? (chat.state == "working" ? "Working" : "Starting")) : away
        }
        if let doing = NukeDisplay.text(chat.doing) { return .paused(doing) }
        return .rest
    }
}

// MARK: The wire

struct ChatWire: Sendable {
    var list: @Sendable (_ vehicleId: String, _ all: Bool) async throws -> CarChats
    var read: @Sendable (_ chat: String, _ after: Int?, _ before: Int?) async throws -> ChatRead
    /// Gives back the chat the words are in: a new one when there was none, or when the one written to lives elsewhere.
    var say: @Sendable (_ vehicleId: String, _ chat: String?, _ turn: String, _ words: String, _ answers: String?) async throws -> String
    var keepWorking: @Sendable (_ chat: String, _ on: Bool) async throws -> Void
    var file: @Sendable (_ path: String) async throws -> Data
    /// The person's own photos by id, those that can be shown.
    var photos: @Sendable (_ ids: [String]) async throws -> [VehicleGalleryImage] = { _ in [] }
    /// Puts photos of theirs on their car as their own pick, and gives back those that are on it now.
    var filePhotos: @Sendable (_ ids: [String], _ vehicleId: String) async throws -> Set<String> = { _, _ in [] }

    static let live = ChatWire(
        list: { vehicle, all in
            struct P: Encodable { let p_vehicle_id: String; let p_all: Bool }
            return try await SupabaseService.client.rpc("vehicle_chats", params: P(p_vehicle_id: vehicle, p_all: all)).execute().value
        },
        read: { chat, after, before in
            struct P: Encodable { let p_chat: String; let p_after: Int?; let p_before: Int? }
            return try await SupabaseService.client.rpc("chat_read", params: P(p_chat: chat, p_after: after, p_before: before)).execute().value
        },
        say: { vehicle, chat, turn, words, answers in
            struct Said: Decodable { let chat: String }
            let said: Said = try await SupabaseService.client
                .rpc("chat_say", params: Say(p_vehicle_id: vehicle, p_chat: chat, p_turn: turn, p_words: words, p_answers: answers)).execute().value
            return said.chat
        },
        keepWorking: { chat, on in
            struct P: Encodable { let p_chat: String; let p_on: Bool }
            try await SupabaseService.client.rpc("chat_keep_working", params: P(p_chat: chat, p_on: on)).execute()
        },
        file: { path in try await SupabaseService.client.storage.from("user-documents").download(path: path) },
        photos: { ids in
            try await SupabaseService.client.from("vehicle_images").select("id,image_url,thumbnail_url,taken_at").in("id", values: ids)
                .not("image_url", operator: .is, value: "null").not("is_sensitive", operator: .is, value: "true").execute().value
        },
        filePhotos: { ids, vehicle in try await StartCar.file(ids, on: vehicle).onCar })

    /// A question to the orb: a chat that hangs on no car (marble_say), with what is on the screen behind it.
    static let marble: ChatWire = {
        var wire = live
        wire.say = { _, chat, turn, words, _ in
            struct Said: Decodable { let chat: String }
            let ask = Ask(p_chat: chat, p_turn: turn, p_words: words, p_screen: await Orb.shared.screen)
            let said: Said = try await SupabaseService.client.rpc("marble_say", params: ask).execute().value
            return said.chat
        }
        return wire
    }()

    /// Like Say: without p_chat, even as null, the server finds no such function, and the first question of a chat has none.
    struct Ask: Encodable {
        let p_chat: String?; let p_turn: String; let p_words: String; let p_screen: Orb.Screen
        private enum Key: String, CodingKey { case p_chat, p_turn, p_words, p_screen }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Key.self)
            try c.encode(p_chat, forKey: .p_chat); try c.encode(p_turn, forKey: .p_turn); try c.encode(p_words, forKey: .p_words); try c.encode(p_screen, forKey: .p_screen)
        }
    }

    /// The person's computer that answers the marble, or nil when they have none.
    static func marbleAgent() async -> ChatComputer? {
        try? await SupabaseService.client.rpc("marble_agent").execute().value
    }

    /// chat_say finds its function by the names it is given, so an absent chat is sent as null and not left out.
    struct Say: Encodable {
        let p_vehicle_id: String; let p_chat: String?; let p_turn: String; let p_words: String; let p_answers: String?
        private enum Key: String, CodingKey { case p_vehicle_id, p_chat, p_turn, p_words, p_answers }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Key.self)
            try c.encode(p_vehicle_id, forKey: .p_vehicle_id); try c.encode(p_chat, forKey: .p_chat); try c.encode(p_turn, forKey: .p_turn)
            try c.encode(p_words, forKey: .p_words); try c.encode(p_answers, forKey: .p_answers)
        }
    }

    /// Why something did not go through, in the server's own words when it said any.
    static func why(_ error: Error) -> String {
        if let e = error as? PostgrestError { return e.message }
        if (error as? URLError) != nil { return "No connection" }
        return "It did not go through"
    }
}

extension Notification.Name {
    /// The person put photos on a car from a chat. object: the car's id.
    static let photosPutOnCar = Notification.Name("NukePhotosPutOnCar")
}

// MARK: One chat, followed while it is open

@MainActor @Observable
final class ChatThreadModel {
    /// Words on their way. The id is made once on the phone, so trying again cannot say them twice.
    struct Outgoing: Identifiable, Equatable { let id: String; let words: String; let answers: String?; var sent = false; var failed: String? }

    let vehicleId: String
    private(set) var chatId: String?
    private(set) var head: ChatRead?
    private(set) var messages: [ChatMessage] = []
    private(set) var outgoing: [Outgoing] = []
    /// The last read or switch that did not go through; cleared by the next one that does.
    private(set) var trouble: String?
    private(set) var lines: [ChatLine] = []
    /// The person's photos that questions here are about, by id.
    private(set) var photos: [String: VehicleGalleryImage] = [:]
    @ObservationIgnored private let wire: ChatWire
    @ObservationIgnored private var delivering = false

    init(vehicleId: String, chatId: String?, wire: ChatWire = .live) {
        self.vehicleId = vehicleId; self.chatId = chatId?.lowercased(); self.wire = wire
    }

    var foot: ChatFoot { ChatFoot.of(head, unread: messages.contains { $0.isPerson && !$0.taken }, messages: messages.count) }
    var works: Bool { head.map { $0.state == "working" || $0.state == "new" } ?? false }
    var hasEarlier: Bool { (messages.first?.seq ?? 1) > 1 }

    /// Quick while it works, slow while nothing is expected.
    var pace: Double {
        guard let head else { return 3 }
        if works || head.state == "elsewhere" && !head.text_here { return 2 }
        return head.state == "elsewhere" ? 20 : 5
    }

    func follow() async {
        while !Task.isCancelled {
            await read()
            try? await Task.sleep(for: .seconds(pace))
        }
    }

    func read() async {
        guard let chat = chatId else { return }
        // From before the first message the agent has not taken yet: that it was taken is news too.
        let waiting = messages.first { $0.isPerson && !$0.taken }.map { $0.seq - 1 }
        let after = messages.last.map { min($0.seq, waiting ?? $0.seq) }
        do {
            let page = try await wire.read(chat, after, nil)
            guard chat == chatId, !Task.isCancelled else { return }
            take(page); trouble = nil
        } catch {
            guard chat == chatId, !Task.isCancelled else { return }
            trouble = ChatWire.why(error)
        }
    }

    func readEarlier() async {
        guard let chat = chatId, let first = messages.first, first.seq > 1 else { return }
        guard let page = try? await wire.read(chat, nil, first.seq), chat == chatId else { return }
        put(page.messages)
    }

    func send(_ words: String, answers: String? = nil) async {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines); guard !words.isEmpty else { return }
        outgoing.append(Outgoing(id: UUID().uuidString.lowercased(), words: words, answers: answers))
        await deliver()
    }

    func sendAgain(_ id: String) async {
        guard let i = outgoing.firstIndex(where: { $0.id == id }) else { return }
        outgoing[i].failed = nil
        await deliver()
    }

    /// Off also ends what it is doing now.
    func keepWorking(_ on: Bool) async {
        guard let chat = chatId else { return }
        do { try await wire.keepWorking(chat, on); await read() } catch { trouble = ChatWire.why(error) }
    }

    func file(_ path: String) async throws -> Data { try await wire.file(path) }

    func show(_ ids: [String]) async {
        let missing = ids.filter { photos[$0] == nil }
        guard !missing.isEmpty, let rows = try? await wire.photos(missing) else { return }
        for row in rows { photos[row.id.uuidString.lowercased()] = row }
    }

    /// The answer to a question with photos. The picked ones go on the car first, so that what the agent hears is already so; when that fails
    /// nothing is said and the question stays open.
    func answer(_ question: ChatMessage, picked: [String], of shown: Int) async throws {
        var on = 0
        if !picked.isEmpty {
            on = try await wire.filePhotos(picked, vehicleId).intersection(picked).count
            if on > 0 { NotificationCenter.default.post(name: .photosPutOnCar, object: vehicleId) }
        }
        await send(ChatWords.placed(picked.count, on: on, of: shown), answers: question.id)
    }

    /// One after the other: the first message of a new chat opens it, and the second belongs into the same one.
    private func deliver() async {
        guard !delivering else { return }
        delivering = true; defer { delivering = false }
        while let next = outgoing.first(where: { !$0.sent && $0.failed == nil }) {
            do {
                let chat = try await wire.say(vehicleId, chatId, next.id, next.words, next.answers).lowercased()
                mark(next.id) { $0.sent = true }
                if chat != chatId { chatId = chat; head = nil; messages = []; lines = [] }
                await read()
            } catch { mark(next.id) { $0.failed = ChatWire.why(error) } }
        }
    }

    private func mark(_ id: String, _ change: (inout Outgoing) -> Void) {
        guard let i = outgoing.firstIndex(where: { $0.id == id }) else { return }
        change(&outgoing[i])
    }

    private func take(_ page: ChatRead) { head = page; put(page.messages) }

    private func put(_ new: [ChatMessage]) {
        guard !new.isEmpty else { return }
        var held = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        for m in new { held[m.id] = m }
        let sorted = held.values.sorted { $0.seq < $1.seq }
        outgoing.removeAll { held[$0.id] != nil }
        guard sorted != messages else { return }
        messages = sorted; lines = ChatLine.lines(sorted)
    }
}
