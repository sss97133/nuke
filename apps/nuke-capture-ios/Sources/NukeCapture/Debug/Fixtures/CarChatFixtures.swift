// CarChatFixtures.swift: a person's chats about a car, as the database and their computer answer them, for screens and UI tests. DEBUG only.
// NUKE_FIXTURE_CHATS: 1 (a computer answers), photos (it does, and one chat waits with photos to look at), away (it does not), read-only (chats, but
// no computer ever ran). Unset: no chats at all.
// Each read of a chat moves its agent one step on, so a test sees what a person sees: taken, working, asking, done.

#if DEBUG
import UIKit

enum CarChatFixtures {
    static let mode = ProcessInfo.processInfo.environment["NUKE_FIXTURE_CHATS"] ?? ""
    static let harness = "00000000-0000-4000-8000-0000000ca701"
    static let older = "00000000-0000-4000-8000-0000000ca702"
    static let codex = "00000000-0000-4000-8000-0000000ca703"
    static let hole = "00000000-0000-4000-8000-0000000ca704"
    private static let car = "00000000-0000-4000-8000-00000000c001"
    private static func photo(_ n: Int) -> String { "00000000-0000-4000-8000-0000000cab0\(n)" }

    private final class Chat {
        let id: String, door: String, title: String; var state: String, doing: String?, goesOn: Bool, turns: [[String: Any]] = [], at: Date, before: [String: Any]?, script: [() -> Void] = []
        init(_ id: String, door: String, title: String, state: String, goesOn: Bool = false, at: Date) { self.id = id; self.door = door; self.title = title; self.state = state; self.goesOn = goesOn; self.at = at }
        func add(_ who: String, _ kind: String, _ body: String, detail: [String: Any]? = nil, id: String = UUID().uuidString.lowercased(), taken: Bool = true, at: Date? = nil) {
            let at = at ?? Date(); self.at = at
            turns.append(["id": id, "seq": turns.count + 1, "who": who, "kind": kind, "body": body, "detail": detail ?? NSNull(), "said_at": CarChatFixtures.iso(at), "taken": taken])
        }
    }

    private static let lock = NSLock()
    private static let clock: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static func iso(_ date: Date) -> String { clock.string(from: date) }
    private static var computer: Any {
        switch mode {
        case "1", "photos": return ["name": "Workshop Mac", "agent": "claude", "seen_at": iso(Date()), "answers": true, "plan_used": 0.41]
        case "away": return ["name": "Workshop Mac", "agent": "claude", "seen_at": iso(Date().addingTimeInterval(-7200)), "answers": false, "plan_used": 0.41]
        default: return NSNull()
        }
    }

    private static var chats: [Chat] = {
        let ago = { (hours: Double) in Date().addingTimeInterval(-hours * 3600) }
        let h = Chat(harness, door: "nuke-app", title: "Sort out which load goes on which power box", state: "resting", at: ago(1))
        h.add("person", "text", "Sort out which load goes on which power box. The radio trips its output.", at: ago(3))
        h.add("agent", "step", "Read the box outputs", at: ago(2.9)); h.add("agent", "step", "Read the decided wires", at: ago(2.8))
        h.add("agent", "text", "The radio row leans on an amplifier that was dropped in October. Checking what else does.", at: ago(2.7))
        h.add("agent", "step", "Opened the maker's manual, page 38", at: ago(2.6)); h.add("agent", "step", "Drew the sheet", at: ago(1.2))
        h.add("agent", "file", "Loads and boxes", detail: ["path": "fixture/chats/\(harness)/loads.pdf", "name": "loads-and-boxes.pdf", "type": "application/pdf", "size": 48_200], at: ago(1.1))
        h.add("agent", "text", "Every load is inside its output's limit now. The radio moves to a 20 A output the blower gave up, and the door locks trade places with the third brake light.\n\nTwo figures are still missing: the blower on low and on high. They need a clamp meter at the car.", at: ago(1))
        let o = Chat(older, door: "claude-code", title: "lets go through the harness again and find what is wrong with it", state: "elsewhere", at: ago(24 * 60))
        for round in 0..<3 {
            o.add("person", "text", ["lets go through the harness again and find what is wrong with it", "which ones can seal", "ok write it down"][round], at: ago(24 * 60 + 3 - Double(round)))
            for n in 0..<4 { o.add("agent", "text", "Looking at the connector sheets, part \(n + 1).", at: ago(24 * 60 + 2.9 - Double(round))) }
            o.add("agent", "text", """
            ## What does not fit
            Twelve wire ends **cannot seal** in the plug they are drawn in:

            | plug | wire | the plug takes |
            |---|---|---|
            | DTP | 14 AWG | 12 to 10 AWG |
            | DT | 20 AWG | 18 to 14 AWG |

            - Move the 14 AWG ones to `DT` cavities
            - Keep the rest
              1. first the pump
              2. then the fans

            ```
            select plug, count(*) from ends where not seals;
            ```
            """, at: ago(24 * 60 + 2.8 - Double(round)))
        }
        let c = Chat(codex, door: "codex", title: "Check the battery cable lengths against the frame drawing", state: "elsewhere", at: ago(24 * 75))
        let p = Chat(hole, door: "nuke-app", title: "How big is the fuse box hole", state: "waiting", at: ago(0.2))
        p.add("person", "text", "How big is the fuse box hole", at: ago(0.4))
        p.add("agent", "question", "Are these the fuse box hole of this car?", detail: ["choices": [String](), "why": "The same red firewall, and a tape held to a square hole. They would settle the plate's size.",
                                                                                      "photos": (1...5).map { ["id": photo($0), "taken_at": "2026-10-15T13:4\($0):00+00:00"] }, "car": car], at: ago(0.2))
        return mode.isEmpty ? [] : mode == "photos" ? [p, h, o, c] : [h, o, c]
    }()

    static func reply(_ name: String, _ args: [String: Any]) -> (Int, Data)? {
        guard ["vehicle_chats", "chat_read", "chat_say", "chat_keep_working"].contains(name) else { return nil }
        lock.lock(); defer { lock.unlock() }
        switch name {
        case "vehicle_chats":
            let rows = chats.sorted { ($0.state == "elsewhere" ? 1 : 0, $1.at) < ($1.state == "elsewhere" ? 1 : 0, $0.at) }.map { c -> [String: Any] in
                let last = c.turns.last { $0["who"] as? String == "agent" && ["text", "question"].contains($0["kind"] as? String) }
                return ["id": c.id, "agent": "claude", "agent_name": c.door == "codex" ? "ChatGPT" : "Claude", "door": c.door, "title": c.title, "state": c.state, "doing": c.doing ?? NSNull(), "goes_on": c.goesOn,
                        "turns": c.turns.count, "last_at": iso(c.at), "last": last.map { ["kind": $0["kind"]!, "body": $0["body"]!, "said_at": $0["said_at"]!] } ?? NSNull()]
            }
            return json(["computer": computer, "touched": mode.isEmpty ? 0 : 36, "chats": rows])
        case "chat_read":
            guard let c = chats.first(where: { $0.id == args["p_chat"] as? String }) else { return refuse("This chat is not yours") }
            if ["1", "photos"].contains(mode), !c.script.isEmpty { c.script.removeFirst()() }
            let after = args["p_after"] as? Int ?? 0
            return json(["id": c.id, "title": c.title, "agent": "claude", "door": c.door, "state": c.state, "doing": c.doing ?? NSNull(), "goes_on": c.goesOn, "turns": c.turns.count, "last_at": iso(c.at),
                         "text_here": c.id != codex, "continues": c.before ?? NSNull(), "computer": computer, "messages": c.turns.filter { ($0["seq"] as? Int ?? 0) > after }])
        case "chat_say":
            if mode == "read-only" { return refuse("No computer of yours runs an agent for Nuke yet") }
            var chat = chats.first { $0.id == args["p_chat"] as? String }; let words = args["p_words"] as? String ?? ""
            if chat == nil || chat?.state == "elsewhere" {
                let new = Chat(UUID().uuidString.lowercased(), door: "nuke-app", title: words, state: "new", at: Date())
                new.before = chat.map { ["id": $0.id, "title": $0.title, "door": $0.door] }; chats.append(new); chat = new
            }
            guard let c = chat else { return refuse("This chat is not yours") }
            c.add("person", "text", words, detail: (args["p_answers"] as? String).map { ["answers": $0] }, id: args["p_turn"] as? String ?? "", taken: false); c.state = "new"
            answer(c, first: c.turns.filter { $0["who"] as? String == "person" }.count == 1)
            return json(["chat": c.id, "again": false])
        default:
            guard let c = chats.first(where: { $0.id == args["p_chat"] as? String }) else { return refuse("This chat is not running for you") }
            c.goesOn = args["p_on"] as? Bool ?? false; if !c.goesOn { c.script = []; c.state = "resting"; c.doing = nil }
            return json(["chat": c.id, "goes_on": c.goesOn, "state": c.state])
        }
    }

    /// What the agent does with a message, one step for each read: takes it, works, then asks (a new chat) or answers.
    private static func answer(_ c: Chat, first: Bool) {
        c.script += [
            { for i in c.turns.indices { c.turns[i]["taken"] = true }; c.state = "working"; c.doing = "Reading the decided wires" },
            { c.add("agent", "step", "Read 417 wires"); c.doing = "Checking each output against its limit" },
            {
                if first {
                    c.add("agent", "question", "Do the door speakers stay where they are?", detail: ["choices": ["They stay", "They move to the dash"], "why": "Eight wires depend on it."]); c.state = "waiting"
                } else {
                    c.add("agent", "text", c.id == hole ? "The hole is 2 13/16 by 2 5/8 inches, read off your tape." : "Noted. The eight speaker wires stay as drawn."); c.state = "resting"
                }
                c.doing = nil
            }]
    }

    static var hasPhotos: Bool { mode == "photos" }
    /// The photos of the waiting question. The fifth is withheld, and the fourth has a row but its picture does not load.
    static func photoRows(_ url: URL?) -> (Int, Data)? {
        guard mode == "photos", url?.path == "/rest/v1/vehicle_images", let asked = url?.query(percentEncoded: false), asked.contains(photo(1)) else { return nil }
        let rows = (1...4).filter { asked.contains(photo($0)) }.map { ["id": photo($0), "image_url": "https://fixture.nuke.invalid/chat-photo-\($0).png", "thumbnail_url": NSNull(), "taken_at": "2026-10-15T13:4\($0):00+00:00"] as [String: Any] }
        return (200, (try? JSONSerialization.data(withJSONObject: rows)) ?? Data())
    }
    static func picture(_ url: URL?) -> Data? {
        guard let name = url?.lastPathComponent, name.hasPrefix("chat-photo-"), let n = Int(name.dropFirst(11).prefix(1)), n != 4 else { return nil }
        let size = CGSize(width: 360, height: n % 2 == 0 ? 480 : 300)
        return UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor(red: 0.62, green: 0.1, blue: 0.1, alpha: 1).setFill(); context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.1, alpha: 1).setFill(); context.fill(CGRect(x: 110, y: size.height / 2 - 65, width: 140, height: 130))
            UIColor.systemYellow.setFill(); context.fill(CGRect(x: 40, y: size.height / 2 + 72, width: 280, height: 18))
            ("\(n)" as NSString).draw(at: CGPoint(x: 16, y: 12), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 40), .foregroundColor: UIColor.white])
        }
    }

    /// The one file these chats hold: a sheet with a few lines, drawn here.
    static func file(_ url: URL?) -> Data? {
        guard url?.path.hasSuffix("/loads.pdf") == true else { return nil }
        let page = CGRect(x: 0, y: 0, width: 612, height: 396)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            ("LOADS AND BOXES" as NSString).draw(at: CGPoint(x: 40, y: 32), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 20)])
            for (i, row) in ["OUT 1   fuel pump        5.1 A   8 A", "OUT 2   radio            15 A    20 A", "OUT 3   third brake light 0.5 A  8 A", "OUT 4   blower, low      open    20 A"].enumerated() {
                (row as NSString).draw(at: CGPoint(x: 40, y: 84 + CGFloat(i) * 34), withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 16, weight: .regular)])
                context.cgContext.stroke(CGRect(x: 36, y: 78 + CGFloat(i) * 34, width: 540, height: 34))
            }
        }
    }

    private static func json(_ value: [String: Any]) -> (Int, Data) { (200, (try? JSONSerialization.data(withJSONObject: value)) ?? Data()) }
    private static func refuse(_ words: String) -> (Int, Data) { (400, (try? JSONSerialization.data(withJSONObject: ["code": "42501", "message": words, "details": NSNull(), "hint": NSNull()])) ?? Data()) }
}
#endif
