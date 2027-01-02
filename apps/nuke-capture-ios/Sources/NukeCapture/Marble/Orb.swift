// Orb.swift: the one orb. It is kept in the header, pulled out to play with, and opened to use. What it may do for its person, and everything done
// through it, are rows (orb_abilities, orb_permissions, orb_acts); this file holds the phone's side and draws nothing.

import Observation
import Supabase
import SwiftUI

@MainActor @Observable
final class Orb {
    static let shared = Orb()
    enum Stage { case docked, loose, open }
    enum Face: CaseIterable { case ask, tools, may, done }
    struct Car: Hashable, Encodable { let id: String; var name: String? }

    /// UI tests leave the orb out unless they ask: it would lie over what they tap.
    static var isOn: Bool {
        #if DEBUG
        if FixtureBackend.isActive { return ProcessInfo.processInfo.environment["NUKE_DEBUG_MARBLE"] == "1" }
        #endif
        return true
    }

    private(set) var stage: Stage = UserDefaults.standard.object(forKey: "marble.docked") == nil || UserDefaults.standard.bool(forKey: "marble.docked") ? .docked : .loose
    var face: Face = .ask
    /// What is typed inside it, and whether its keys are out or what was said.
    var words = ""
    var typing = true
    /// The phone's own keyboard, for dictation and other languages.
    var phoneKeys = false
    /// The car it is about, and the one it is being held over.
    var car: Car?
    var over: Car?

    /// Sentences stand in it, not keys or marks: the glass is darker then, so they can be read over a page of text.
    var reads: Bool { face == .may || face == .done || face == .tools && car != nil || face == .ask && (!typing || !waiting.isEmpty) }

    // What it asks of the screen behind it. Each is taken by the screen it is for.
    var find: String?
    var visit: Car?
    var go: String?

    private(set) var mine: OrbMine?
    /// What is known of the car it is about, and of those before it while the app runs.
    private(set) var known: [String: OrbRead] = [:]
    private(set) var unread: String?
    private(set) var trouble: String?
    private(set) var computer: ChatComputer?
    /// A question for the app's own agent, for someone whose computer does not answer here.
    var handOver: String?
    var writing: OrbAct?
    let thread = ChatThreadModel(vehicleId: "", chatId: nil, wire: .marble)
    @ObservationIgnored var place = "market"
    @ObservationIgnored private var heard = Set<String>()
    @ObservationIgnored private var cameFromDock = false

    // MARK: Where it is

    func pullOut() { if stage == .docked { cameFromDock = true; stage = .loose } }
    func dock() { phoneKeys = false; stage = .docked; keep(true) }
    func float() { phoneKeys = false; stage = .loose; cameFromDock = false; keep(false) }
    /// Over a car, or with one car before it, it opens with that car; else with its keys.
    func open() {
        if stage == .docked { cameFromDock = true }
        if stage != .open { car = over ?? OrbCars.front(); face = car == nil ? .ask : .tools; if thread.messages.isEmpty { typing = true } }
        over = nil; stage = .open
    }
    /// Back to where it was opened from.
    var closesToDock: Bool { cameFromDock }
    private func keep(_ docked: Bool) { UserDefaults.standard.set(docked, forKey: "marble.docked") }

    // MARK: Doing

    /// What the person does with their own hand. It happens at once; the row is written beside it.
    func hand(_ ability: String, car: Car? = nil, args: OrbArgs = OrbArgs()) {
        show(ability, car: car, args: args)
        guard SupabaseService.currentUserId != nil else { return }
        let id = UUID().uuidString.lowercased()
        Task { await run { try await OrbWire.did(id, ability, car?.id, args) } }
    }

    /// What only the phone can do: move the screen behind the orb.
    func show(_ ability: String, car: Car?, args: OrbArgs) {
        switch ability {
        case "show_cars": find = args.words; go = "cars"; self.car = nil
        case "open_car": if let car { visit = car; go = "market" }
        case "go": go = args.place
        default: break
        }
    }

    func send() {
        let said = words.trimmingCharacters(in: .whitespacesAndNewlines); guard !said.isEmpty else { return }
        words = ""; phoneKeys = false; MarbleLight.shared.pluck(0.8)
        // Without an agent the words still do something: they find cars, or go to the app's own agent.
        guard SupabaseService.currentUserId != nil else { hand("show_cars", args: OrbArgs(words: said)); return }
        guard computer != nil else { handOver = said; return }
        typing = false
        Task { await thread.send(said) }
    }

    /// What is kept on this car, read from rows at once: no agent, signed in or not.
    func learn(_ car: Car) async {
        guard known[car.id] == nil else { return }
        unread = nil
        do { if let read = try await OrbWire.known(car.id) { known[car.id] = read } else { unread = car.id } } catch { if !Task.isCancelled { unread = car.id } }
    }

    func ask(_ question: String) { face = .ask; words = question; send() }

    /// New turns of the chat: what the agent did to the screen happens here, once; what it asks is fetched with its words.
    func hear(_ messages: [ChatMessage]) {
        var asked = false
        for m in messages where !m.isPerson && heard.insert(m.id).inserted {
            MarbleLight.shared.pluck(0.35)
            guard let act = m.detail?.act else { continue }
            if act.state == "done", act.kind == "show" { show(act.ability, car: act.car.map { Car(id: $0) }, args: act.args ?? OrbArgs()) } else { asked = true }
        }
        if asked { Task { await read() } }
    }

    // MARK: Permissions and the record

    /// Waits for the person, newest first.
    var waiting: [OrbAct] { mine?.acts.filter { $0.state == "asked" } ?? [] }

    func wake() async {
        guard SupabaseService.currentUserId != nil else { mine = nil; computer = nil; return }
        async let agent = ChatWire.marbleAgent(); async let rows: Void = read()
        computer = await agent; await rows
    }
    func read() async { do { mine = try await OrbWire.mine(); trouble = nil } catch { trouble = ChatWire.why(error) } }
    func allow(_ ability: String, _ rule: String) { Task { await run { try await OrbWire.allow(ability, rule) } } }
    func undo(_ act: OrbAct) { Task { await run { try await OrbWire.undo(act.id) } } }
    func settle(_ act: OrbAct, yes: Bool, always: Bool = false) {
        Task {
            if await run({ try await OrbWire.settle(act.id, yes, always) }), yes { show(act.ability, car: act.car.map { Car(id: $0) }, args: act.args ?? OrbArgs()) }
        }
    }
    @discardableResult private func run(_ work: () async throws -> Void) async -> Bool {
        do { try await work(); await read(); return true } catch { let why = ChatWire.why(error); await read(); trouble = why; return false }
    }

    /// The screen as the agent is told of it: where they are, which car, and what the phone can show.
    struct Screen: Encodable { let place: String; let car: Car?; let can: [String] }
    var screen: Screen { Screen(place: "the iPhone app, \(place)", car: car ?? OrbCars.front(), can: ["show_cars", "open_car", "go"]) }
}

// MARK: The rows

/// One car in the orb's words (`orb_car_read`), the most telling first.
struct OrbRead: Decodable, Equatable, Sendable {
    struct Say: Decodable, Equatable, Sendable { let key: String, says: String }
    let name: String?, says: [Say], url: String?, ask_seller: String?
}

struct OrbArgs: Codable, Equatable, Hashable, Sendable {
    var words: String?, place: String?, on: Bool?, to: String?, subject: String?, body: String?
    init(words: String? = nil, place: String? = nil, on: Bool? = nil) { self.words = words; self.place = place; self.on = on }
}

struct OrbMine: Decodable, Equatable, Sendable {
    struct Ability: Decodable, Equatable, Identifiable, Sendable {
        let key: String, kind: String, label: String, symbol: String, rule: String
        var id: String { key }
        /// What reaches another person is never done unasked; the database refuses it too.
        var rules: [String] { kind == "outward" ? ["ask", "never"] : ["do", "ask", "never"] }
    }
    let abilities: [Ability]
    let acts: [OrbAct]
}

struct OrbAct: Decodable, Equatable, Identifiable, Sendable {
    let id: String, ability: String, by: String, car: String?, car_name: String?, args: OrbArgs?, state: String, at: String?, undo: Bool

    /// One line of the record.
    var line: String {
        let it = car_name ?? "a car"
        switch ability {
        case "show_cars": return "Showed “\(args?.words ?? "cars")”"
        case "open_car": return "Opened \(it)"
        case "go": return "Went to \((args?.place ?? "").capitalized)"
        case "save_car": return args?.on == false ? "Took \(it) off your saved cars" : "Saved \(it)"
        case "email": return "Email\(NukeDisplay.text(args?.to).map { " to \($0)" } ?? ""): \(args?.subject ?? "")"
        default: return ability
        }
    }
    var note: String {
        let how = ["asked": "waits for you", "refused": "not done", "undone": "taken back"][state]
        return [by == "agent" ? "Agent" : "You", how, ChatWords.when(at)].compactMap { $0 }.joined(separator: " · ")
    }
}

enum OrbWire {
    private struct Did: Encodable { let p_id: String, p_ability: String, p_vehicle: String?, p_args: OrbArgs }
    private struct Settle: Encodable { let p_id: String, p_yes: Bool, p_always: Bool }
    static func mine() async throws -> OrbMine { try await SupabaseService.client.rpc("orb_mine").execute().value }
    static func did(_ id: String, _ ability: String, _ car: String?, _ args: OrbArgs) async throws {
        try await SupabaseService.client.rpc("orb_did", params: Did(p_id: id, p_ability: ability, p_vehicle: car, p_args: args)).execute()
    }
    static func known(_ car: String) async throws -> OrbRead? { try await SupabaseService.client.rpc("orb_car_read", params: ["p_car": car]).execute().value }
    static func allow(_ ability: String, _ rule: String) async throws {
        try await SupabaseService.client.rpc("orb_allow", params: ["p_ability": ability, "p_rule": rule]).execute()
    }
    static func settle(_ id: String, _ yes: Bool, _ always: Bool) async throws {
        try await SupabaseService.client.rpc("orb_settle", params: Settle(p_id: id, p_yes: yes, p_always: always)).execute()
    }
    static func undo(_ id: String) async throws { try await SupabaseService.client.rpc("orb_undo", params: ["p_id": id]).execute() }
}

// MARK: The cars on the screen

/// Which car lies where. A row, card or page marks itself; nothing is measured until the orb asks.
@MainActor
enum OrbCars {
    fileprivate static let marks = NSHashTable<OrbCarMark.Mark>.weakObjects()

    /// The car under a point of the window, the smallest mark winning over the page it stands on.
    static func at(_ point: CGPoint) -> Orb.Car? {
        seen { $0.contains(point) }.min { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0
    }
    /// The car whose own page is open.
    static func page() -> Orb.Car? { seen(pages: true) { _ in true }.max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0 }

    /// The one car before the person: the page that is open, or a card that fills the screen.
    static func front() -> Orb.Car? {
        page() ?? seen { _ in true }.filter { c in marks.allObjects.first { $0.window != nil }?.window.map { c.1.intersection($0.bounds).width * c.1.intersection($0.bounds).height > $0.bounds.width * $0.bounds.height * 0.3 } ?? false }
            .max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0
    }

    private static func seen(pages: Bool = false, _ fits: (CGRect) -> Bool) -> [(Orb.Car, CGRect)] {
        marks.allObjects.compactMap { mark in
            guard let car = mark.car, let window = mark.window, !pages || mark.page else { return nil }
            let frame = mark.convert(mark.bounds, to: window)
            return frame.intersects(window.bounds) && fits(frame) ? (car, frame) : nil
        }
    }
}

private struct OrbCarMark: UIViewRepresentable {
    let car: Orb.Car?
    let page: Bool
    final class Mark: UIView { var car: Orb.Car?; var page = false }
    func makeUIView(context: Context) -> Mark { let v = Mark(); v.isUserInteractionEnabled = false; v.isAccessibilityElement = false; OrbCars.marks.add(v); return v }
    func updateUIView(_ v: Mark, context: Context) { v.car = car; v.page = page }
}

extension View {
    /// This is a car the orb can be held over. page: it is the car's own page.
    func orbCar(_ id: String?, _ name: [String?], page: Bool = false) -> some View {
        background(OrbCarMark(car: id.map { Orb.Car(id: $0.lowercased(), name: NukeDisplay.joined(name, separator: " ")) }, page: page))
    }
}
