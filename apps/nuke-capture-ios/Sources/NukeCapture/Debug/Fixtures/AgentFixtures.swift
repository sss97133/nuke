// AgentFixtures.swift — the profile's Agents section without a server. The two samples are the contract's own: what
// my_agent_usage and my_agent_outputs returned for its fixture person (throwaway Postgres, 2026-12-15), verbatim.
// Unit tests decode them. UI runs (NUKE_FIXTURE_AGENTS) move the first to now and give one agent enough invented days
// and photos to fill the squares and page the grid; every photo is drawn here and says "fixture" on it.

#if DEBUG
import UIKit

enum AgentFixtures {
    static let usageSample = #"""
{
    "to": "2026-12-15",
    "tz": "America/Halifax",
    "days": 30,
    "from": "2026-11-16",
    "as_of": "2026-12-15T10:10:32.270692-04:00",
    "agents": [
        {
            "name": "Claude",
            "agent": "claude",
            "usage": {
                "calls": 3,
                "reads": 5,
                "by_day": [
                    {
                        "day": "2026-12-12",
                        "calls": 0,
                        "reads": 1,
                        "plan_limit": true,
                        "reads_asked": 2
                    },
                    {
                        "day": "2026-12-15",
                        "calls": 3,
                        "reads": 4,
                        "plan_limit": true,
                        "reads_asked": 9
                    }
                ],
                "priced": 1,
                "attempts": 9,
                "by_payer": [
                    {
                        "calls": 3,
                        "reads": 4,
                        "paid_by": "own_plan",
                        "list_cost_usd": 0.110000
                    },
                    {
                        "calls": 0,
                        "reads": 1,
                        "paid_by": null,
                        "list_cost_usd": null
                    }
                ],
                "by_action": [
                    {
                        "calls": 0,
                        "reads": 3,
                        "action": "classifier",
                        "failed": 2,
                        "last_at": "2026-12-15T10:10:32.249317-04:00"
                    },
                    {
                        "calls": 0,
                        "reads": 2,
                        "action": "deep_reading",
                        "failed": 2,
                        "last_at": "2026-12-15T10:10:32.24414-04:00"
                    },
                    {
                        "calls": 2,
                        "reads": 0,
                        "action": "submit_observation",
                        "failed": 1,
                        "last_at": "2026-12-15T10:10:32.264243-04:00"
                    },
                    {
                        "calls": 1,
                        "reads": 0,
                        "action": "query_library",
                        "failed": 0,
                        "last_at": "2026-12-15T10:10:32.264243-04:00"
                    }
                ],
                "reads_asked": 11,
                "input_tokens": 2108,
                "list_cost_usd": 0.110000,
                "output_tokens": 114,
                "plan_limit_days": 2,
                "plan_limit_last_at": "2026-12-15T10:10:32.24414-04:00"
            },
            "connect": {
                "url": "https://claude.ai/customize/connectors?modal=add-custom-connector&connectorName=Nuke&connectorUrl=https%3A%2F%2Fnuke.ag%2Fmcp",
                "steps": [
                    "Claude opens with Nuke's name and address filled in. Check them and confirm.",
                    "Sign in to Nuke."
                ],
                "prefilled": true
            },
            "outputs": {
                "cars": 1,
                "facts": 3,
                "newest_at": "2026-12-15T10:10:32.260492-04:00",
                "photos_read": 5
            },
            "connected": true,
            "connections": [
                {
                    "id": "5451b342a5526871196bace4e2f17d4a08458ac5683b43096fc71c6616568ee2",
                    "client": "Claude",
                    "expires_at": "2027-03-05T10:10:32.263814-04:00",
                    "returns_to": "claude.ai",
                    "connected_at": "2026-11-25T10:10:32.263814-04:00",
                    "last_seen_at": "2026-12-15T10:05:32.263225-04:00"
                },
                {
                    "id": "d8c0963ac0c98b4d1e6d6fc2a91ac809a7002acd7f5576ff7d80b532c25d194c",
                    "client": "Claude",
                    "expires_at": "2027-02-23T10:10:32.263814-04:00",
                    "returns_to": "claude.ai",
                    "connected_at": "2026-11-15T10:10:32.263814-04:00",
                    "last_seen_at": "2026-12-03T10:10:32.263814-04:00"
                }
            ],
            "last_active_at": "2026-12-15T10:10:32.264243-04:00",
            "plan_usage_url": "https://claude.ai/settings/usage"
        },
        {
            "name": "Other agents",
            "agent": "other",
            "usage": null,
            "connect": null,
            "outputs": {
                "cars": 0,
                "facts": 0,
                "newest_at": null,
                "photos_read": 0
            },
            "connected": true,
            "connections": [
                {
                    "id": "19e5739286b5d0c3cc0cfcc19a02ef91b42af5ecf0a33a72a5db9a9901c598ed",
                    "client": "MCP CLI Proxy",
                    "expires_at": "2027-03-05T10:10:32.263814-04:00",
                    "returns_to": "localhost",
                    "connected_at": "2026-12-06T10:10:32.263814-04:00",
                    "last_seen_at": "2026-12-06T10:10:32.263814-04:00"
                }
            ],
            "last_active_at": "2026-12-06T10:10:32.263814-04:00",
            "plan_usage_url": null
        },
        {
            "name": "ChatGPT",
            "agent": "chatgpt",
            "usage": null,
            "connect": {
                "url": "https://chatgpt.com/plugins",
                "steps": [
                    "Press the plus, then Add custom MCP server.",
                    "Name it Nuke and paste the Nuke address.",
                    "Set authentication (Nuke uses OAuth), accept the warning, then Create as a plugin.",
                    "Sign in to Nuke."
                ],
                "prefilled": false
            },
            "outputs": {
                "cars": 1,
                "facts": 1,
                "newest_at": "2026-12-15T10:10:32.255986-04:00",
                "photos_read": 0
            },
            "connected": false,
            "connections": [
            ],
            "last_active_at": "2026-12-15T10:10:32.255986-04:00",
            "plan_usage_url": "https://chatgpt.com/codex/settings/usage"
        },
        {
            "name": "Your code",
            "agent": "api",
            "usage": {
                "calls": 0,
                "reads": 18,
                "by_day": [
                    {
                        "day": "2026-12-14",
                        "calls": 0,
                        "reads": 18,
                        "plan_limit": false,
                        "reads_asked": 20
                    }
                ],
                "priced": 0,
                "attempts": 20,
                "by_payer": [
                    {
                        "calls": 0,
                        "reads": 18,
                        "paid_by": "api",
                        "list_cost_usd": null
                    }
                ],
                "by_action": [
                    {
                        "calls": 0,
                        "reads": 18,
                        "action": "batch",
                        "failed": 2,
                        "last_at": "2026-12-14T10:10:32.264603-04:00"
                    }
                ],
                "reads_asked": 20,
                "input_tokens": null,
                "list_cost_usd": null,
                "output_tokens": null,
                "plan_limit_days": 0,
                "plan_limit_last_at": null
            },
            "connect": null,
            "outputs": {
                "cars": 0,
                "facts": 0,
                "newest_at": null,
                "photos_read": 0
            },
            "connected": false,
            "connections": [
            ],
            "last_active_at": "2026-12-14T10:10:32.264603-04:00",
            "plan_usage_url": null
        },
        {
            "name": "Cursor",
            "agent": "cursor",
            "usage": null,
            "connect": {
                "url": null,
                "steps": [
                    "Add Nuke to ~/.cursor/mcp.json: {\"mcpServers\":{\"nuke\":{\"url\":\"https://nuke.ag/mcp\"}}}",
                    "Sign in to Nuke when Cursor asks."
                ],
                "prefilled": false
            },
            "outputs": {
                "cars": 0,
                "facts": 0,
                "newest_at": null,
                "photos_read": 0
            },
            "connected": false,
            "connections": [
            ],
            "last_active_at": "2026-09-07T10:10:32.263814-04:00",
            "plan_usage_url": null
        },
        {
            "name": "Grok",
            "agent": "grok",
            "usage": null,
            "connect": {
                "url": "https://grok.com/connectors",
                "steps": [
                    "Press New Connector, then Custom.",
                    "Paste the Nuke address.",
                    "Sign in to Nuke."
                ],
                "prefilled": false
            },
            "outputs": {
                "cars": 0,
                "facts": 0,
                "newest_at": null,
                "photos_read": 0
            },
            "connected": false,
            "connections": [
            ],
            "last_active_at": null,
            "plan_usage_url": null
        }
    ],
    "server_url": "https://nuke.ag/mcp"
}
"""#

    static let outputsSample = #"""
{
    "cars": [
        {
            "facts": 3,
            "models": [
                "claude-opus-4-8"
            ],
            "vehicle": "1966 Ford F-100",
            "newest_at": "2026-12-15T10:05:52.096174-04:00",
            "vehicle_id": "20000000-0000-4000-8000-000000000101"
        }
    ],
    "name": "Claude",
    "agent": "claude",
    "photos": [
        {
            "at": "2026-12-15T10:05:52.087745-04:00",
            "id": 24,
            "said": "Front of a red truck.",
            "model": "claude-broken-1",
            "stage": "classifier",
            "answers": null,
            "vehicle": "1966 Ford F-100",
            "image_id": "20000000-0000-4000-8000-000000001012",
            "vehicle_id": "20000000-0000-4000-8000-000000000101"
        },
        {
            "at": "2026-12-15T10:05:52.084065-04:00",
            "id": 13,
            "said": null,
            "model": "claude-sonnet-5-5",
            "stage": "deep_reading",
            "answers": null,
            "vehicle": "1966 Ford F-100",
            "image_id": "20000000-0000-4000-8000-000000001004",
            "vehicle_id": "20000000-0000-4000-8000-000000000101"
        },
        {
            "at": "2026-12-15T10:05:52.084065-04:00",
            "id": 5,
            "said": null,
            "model": "claude-sonnet-5-5",
            "stage": "deep_reading",
            "answers": {
                "scene_type": "undercarriage",
                "rust_severity": "surface"
            },
            "vehicle": "1966 Ford F-100",
            "image_id": "20000000-0000-4000-8000-000000001005",
            "vehicle_id": "20000000-0000-4000-8000-000000000101"
        },
        {
            "at": "2026-12-15T10:05:52.084065-04:00",
            "id": 4,
            "said": "Front of a red truck.",
            "model": "claude-sonnet-5-5",
            "stage": "classifier",
            "answers": null,
            "vehicle": "1966 Ford F-100",
            "image_id": "20000000-0000-4000-8000-000000001004",
            "vehicle_id": "20000000-0000-4000-8000-000000000101"
        }
    ],
    "next_before": 4
}
"""#

    // MARK: UI runs

    /// "1" the working account · "new" an account no agent has touched · "down" the reader fails · "denied" it refuses ·
    /// "lapsed" it answers once and then refuses, as when the session can't be renewed · "stuck" a sign-in can't be ended.
    private static let mode = ProcessInfo.processInfo.environment["NUKE_FIXTURE_AGENTS"]
    static var isOn: Bool { mode != nil }
    private static let lock = NSLock()
    private static var ended: Set<String> = []
    private static var answered = false
    private static let refusal = (401, Data(#"{"code":"42501","message":"permission denied for function","details":null,"hint":null}"#.utf8))

    static func reply(_ name: String, _ args: [String: Any]) -> (Int, Data)? {
        guard isOn else { return nil }
        switch name {
        case "my_agent_usage" where mode == "down": return (500, Data(#"{"message":"fixture: the reader is down"}"#.utf8))
        case "my_agent_usage" where mode == "denied", "my_agent_outputs" where mode == "lapsed": return refusal
        case "my_agent_usage":
            let again = lock.withLock { defer { answered = true }; return answered }
            return mode == "lapsed" && again ? refusal : (200, usage(days: args["p_days"] as? Int ?? 30))
        case "my_agent_outputs": return (200, outputs(args))
        case "my_photo_reading": return (200, photoReading())
        // The photo's merged read: an agent's page shows that agent's own, so these words never appear there.
        case "get_image_deep_analysis": return (200, Data(#"[{"narrative":"Another reader's verdict."}]"#.utf8))
        // The rest of the profile's first screen, so the section sits where it would on a phone.
        case "get_user_contribution_calendar": return (200, calendar())
        case "get_user_profile_photos": return (200, recentPhotos())
        default: return nil
        }
    }

    private static var readsPhotos = true
    private static func photoReading() -> Data {
        let on = lock.withLock { readsPhotos }
        return Data(#"{"available":\#(mode != "new"),"on":\#(on),"changed_at":\#(on ? "null" : "\"2026-12-16T20:00:00Z\""),"source":{"agent":"claude","paid_by":"own_plan","last_read_at":"2026-12-16T19:00:00Z"},"today":{"reads":43,"metered":43,"tokens":1240000,"plan_limit":false},"waiting":28}"#.utf8)
    }

    static func setPhotoReading(_ args: [String: Any]) -> (Int, Data) {
        if mode == "stuck" { return (500, Data(#"{"message":"fixture: the writer is down"}"#.utf8)) }
        lock.withLock { readsPhotos = args["p_on"] as? Bool ?? readsPhotos }
        return (200, photoReading())
    }

    static func disconnect(_ args: [String: Any]) -> (Int, Data) {
        if mode == "stuck" { return (500, Data(#"{"message":"fixture: the writer is down"}"#.utf8)) }
        let id = args["p_connection_id"] as? String ?? ""
        return (200, Data(lock.withLock { ended.insert(id).inserted } ? "true".utf8 : "false".utf8))
    }

    /// Reads a day, by how many days ago; the pattern repeats past its end.
    private static let pattern = [4, 12, 0, 1, 31, 0, 0, 7, 18, 3, 0, 0, 22, 9, 0, 5, 0]
    private static let limitDays: Set<Int> = [0, 3, 12]

    private static func usage(days: Int) -> Data {
        var read = object(usageSample)
        let today = Calendar(identifier: .gregorian).startOfDay(for: Date())
        let out = DateFormatter()
        out.locale = Locale(identifier: "en_US_POSIX"); out.dateFormat = "yyyy-MM-dd"
        func day(_ ago: Int) -> String { out.string(from: Calendar(identifier: .gregorian).date(byAdding: .day, value: -ago, to: today)!) }
        read["days"] = days; read["to"] = day(0); read["from"] = day(days - 1)
        let gone = lock.withLock { ended }
        var agents = read["agents"] as? [[String: Any]] ?? []
        for i in agents.indices {
            if mode == "new" {
                agents[i]["usage"] = NSNull(); agents[i]["last_active_at"] = NSNull()
                agents[i]["connected"] = false; agents[i]["connections"] = [Any]()
                agents[i]["outputs"] = ["photos_read": 0, "facts": 0, "cars": 0]
                continue
            }
            let live = (agents[i]["connections"] as? [[String: Any]] ?? []).filter { !gone.contains($0["id"] as? String ?? "") }
            agents[i]["connections"] = live; agents[i]["connected"] = !live.isEmpty
            if agents[i]["agent"] as? String == "api", var used = agents[i]["usage"] as? [String: Any] {
                used["by_day"] = [["day": day(1), "reads": 18, "reads_asked": 20, "calls": 0, "plan_limit": false]]
                used["by_action"] = [["action": "vision batch", "reads": 18, "calls": 0, "failed": 2, "last_at": NSNull()]]
                agents[i]["usage"] = used
            }
            guard agents[i]["agent"] as? String == "claude", var used = agents[i]["usage"] as? [String: Any] else { continue }
            let byDay: [[String: Any]] = (0..<days).reversed().compactMap { ago in
                let reads = pattern[ago % pattern.count], limited = limitDays.contains(ago)
                return reads == 0 && !limited ? nil
                    : ["day": day(ago), "reads": reads, "reads_asked": reads + (limited ? 6 : 0) + (ago == 1 ? 2 : 0),
                       "calls": ago == 0 ? 12 : 0, "plan_limit": limited]
            }
            func sum(_ key: String) -> Int { byDay.reduce(0) { $0 + ($1[key] as? Int ?? 0) } }
            let reads = sum("reads"), onDemand = reads / 5, deep = reads / 6
            func asked(_ action: String, reads: Int = 0, calls: Int = 0, failed: Int = 0) -> [String: Any] {
                ["action": action, "reads": reads, "calls": calls, "failed": failed, "last_at": NSNull()]
            }
            let limited = limitDays.filter { $0 < days }.count
            used.merge(["by_day": byDay, "reads": reads, "reads_asked": sum("reads_asked"), "calls": 12, "attempts": reads + 2, "priced": reads - 3,
                        "input_tokens": reads * 2_104, "output_tokens": reads * 117, "list_cost_usd": Double(reads) * 0.013,
                        "plan_limit_days": limited,
                        "by_action": [asked("classifier", reads: reads - deep, failed: 2), asked("deep_reading", reads: deep),
                                      asked("submit_observation", calls: 9, failed: 1), asked("query_library", calls: 3)],
                        "by_payer": [["paid_by": "own_plan", "reads": reads - onDemand - 1, "calls": 12, "list_cost_usd": Double(reads - onDemand) * 0.013],
                                     ["paid_by": "on_demand", "reads": onDemand, "calls": 0, "list_cost_usd": Double(onDemand) * 0.013],
                                     ["paid_by": NSNull(), "reads": 1, "calls": 0, "list_cost_usd": NSNull()]]]) { $1 }
            agents[i]["usage"] = used
            agents[i]["outputs"] = ["photos_read": photoCount, "facts": 3, "cars": 1]
        }
        if mode == "new" { agents.removeAll { $0["connect"] is NSNull } }
        read["agents"] = agents
        return data(moved(read, by: Date().timeIntervalSince(ProfileClock.date(read["as_of"] as? String)!)))
    }

    private static func calendar() -> Data {
        let out = DateFormatter()
        out.locale = Locale(identifier: "en_US_POSIX"); out.dateFormat = "yyyy-MM-dd"
        return data((0..<900).filter { pattern[$0 % pattern.count] > 0 }.map { ago -> [String: Any] in
            ["day": out.string(from: Date().addingTimeInterval(Double(-ago) * 86_400)), "photos": pattern[ago % pattern.count], "events": 0,
             "work": 0, "work_minutes": 0, "work_cost": NSNull(), "money_masked": true]
        })
    }

    private static func recentPhotos() -> Data {
        data((1...12).map { ["id": image($0), "url": tile($0), "thumb": tile($0), "taken_at": stamp(minutesAgo: $0 * 90), "file_name": "fixture-\($0).png"] })
    }

    private static let photoCount = 48
    /// Read, but on no car yet · read, with nothing recorded of what it answered · read, then superseded, so its row stays back.
    private static let carless = 2, wordless = 3, withheld = 4
    private static func image(_ n: Int) -> String { String(format: "20000000-0000-4000-8000-%012d", 1000 + n) }
    private static func tile(_ n: Int) -> String { "https://fixture.nuke.invalid/agent-photo-\(n).png" }

    /// Reads 49 … 1, newest first, over 48 photos: the two newest reads are of one photo.
    private static func outputs(_ args: [String: Any]) -> Data {
        let car: [String: Any] = ["vehicle_id": FixtureBackend.navigationVehicleId, "vehicle": "1973 Fixture Coupe", "facts": 3,
                                  "models": ["claude-opus-4-8"], "newest_at": stamp(minutesAgo: 5)]
        guard args["p_agent"] as? String == "claude" else {
            let cars = args["p_agent"] as? String == "chatgpt" ? [car.merging(["facts": 1, "models": [String]()]) { $1 }] : []
            return data(["agent": args["p_agent"] ?? "", "photos": [Any](), "next_before": NSNull(), "cars": cars])
        }
        let before = args["p_before"] as? Int ?? .max, limit = args["p_limit"] as? Int ?? 40
        let views = [("front three-quarter", "body_exterior"), ("engine bay", "engine_bay"), ("underside", "undercarriage"), ("cabin", "body_interior")]
        let page: [[String: Any]] = stride(from: 49, through: 1, by: -1).filter { $0 < before }.prefix(limit).map { id in
            let n = max(1, 49 - id), view = views[n % views.count]
            let deep = id == 49 || n % 5 == 2 || n == wordless
            return ["id": id, "at": stamp(minutesAgo: (49 - id) * 47 + 5), "stage": deep ? "deep_reading" : "classifier",
                    "model": "claude-sonnet-5-5", "image_id": image(n), "vehicle_id": n == carless ? NSNull() : FixtureBackend.navigationVehicleId,
                    "vehicle": n == carless ? NSNull() : "1973 Fixture Coupe", "said": deep ? NSNull() : "The \(view.0) of a fixture car.",
                    "answers": deep && n != wordless ? ["scene_type": view.1, "rust_severity": "surface"] : NSNull()]
        }
        var read: [String: Any] = ["agent": "claude", "name": "Claude", "photos": page,
                                   "next_before": page.count == limit ? page.last?["id"] ?? NSNull() : NSNull(), "cars": NSNull()]
        if args["p_before"] == nil { read["cars"] = [car] }
        return data(read)
    }

    /// The profile's own row, and photo rows by id, only as the person's own: theirs, not sensitive, not superseded. The
    /// gallery's gate is refused, because live it would hold back every photo not on a car yet.
    static func rows(_ url: URL) -> (Int, Data)? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard isOn, let ids = items.first(where: { $0.name == "id" })?.value else { return nil }
        if url.path == "/rest/v1/profiles" {
            return (200, data([["id": FixtureBackend.clientId, "username": "fixture_client", "full_name": "Fixture Person"]]))
        }
        guard url.path == "/rest/v1/vehicle_images", ids.hasPrefix("in.(") else { return nil }
        let asked = Dictionary(items.map { ($0.name, $0.value ?? "") }) { $1 }
        guard asked["user_id"] == "eq.\(FixtureBackend.clientId)", asked["is_sensitive"] == "not.is.true",
              asked["is_superseded"] == "not.is.true", asked["vehicle_image_gallery_eligible"] == nil else {
            return (400, Data(#"{"message":"agent photos are read as the person's own"}"#.utf8))
        }
        let rows = (1...photoCount).filter { $0 != withheld && ids.lowercased().contains(image($0)) }
            .map { ["id": image($0), "image_url": tile($0)] }
        return (200, data(rows))
    }

    /// A drawn tile, never a photograph.
    static func png(_ url: URL?) -> Data? {
        guard isOn, let name = url?.lastPathComponent, name.hasPrefix("agent-photo-"),
              let n = Int(name.dropFirst("agent-photo-".count).prefix { $0.isNumber }) else { return nil }
        let size = CGSize(width: 480, height: 360)
        return UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor(hue: CGFloat((n * 37) % 100) / 100, saturation: 0.28, brightness: 0.62, alpha: 1).setFill()  // native-first-allow: pixels of a drawn fixture photo, not UI
            context.fill(CGRect(origin: .zero, size: size))
            let symbol = ["car.side.fill", "engine.combustion.fill", "wrench.adjustable.fill", "steeringwheel"][n % 4]
            let mark = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 120))?
                .withTintColor(.white.withAlphaComponent(0.85), renderingMode: .alwaysOriginal)
            mark?.draw(at: CGPoint(x: (size.width - (mark?.size.width ?? 0)) / 2, y: (size.height - (mark?.size.height ?? 0)) / 2 - 20))
            ("fixture \(n)" as NSString).draw(at: CGPoint(x: 180, y: 290), withAttributes: [.font: UIFont.systemFont(ofSize: 30), .foregroundColor: UIColor.white])
        }
    }

    // MARK: JSON

    private static func object(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }
    private static func data(_ value: Any) -> Data { (try? JSONSerialization.data(withJSONObject: value)) ?? Data() }
    private static func stamp(minutesAgo: Int) -> String { ISO8601DateFormatter().string(from: Date().addingTimeInterval(Double(-minutesAgo) * 60)) }

    /// Every clock in the answer, moved together so "5m ago" in the sample is 5 minutes ago now.
    private static func moved(_ value: Any, by seconds: TimeInterval) -> Any {
        if let o = value as? [String: Any] { return o.mapValues { moved($0, by: seconds) } }
        if let a = value as? [Any] { return a.map { moved($0, by: seconds) } }
        if let s = value as? String, s.contains("T"), let at = ProfileClock.date(s) {
            return ISO8601DateFormatter().string(from: at.addingTimeInterval(seconds))
        }
        return value
    }
}
#endif
