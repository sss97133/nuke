// ConciergeAgent.swift — the sandbox agent on the client's own subscription.
//
// The compute ladder (Skylar, 2026-07-02): house-fronted trial → credits →
// bring-your-own subscription. This file is the BYOK rung — the one that
// works with zero server organs: the client's key lives in the KEYCHAIN
// (never our servers, never UserDefaults), calls Anthropic directly from the
// device, and the agent's ONLY tool is the house's grounding organ.
//
// THE SANDBOX LAW: the model may hallucinate IDEAS (how to compose a stay),
// never FACTS. Every price, villa, and contact in its answers comes from a
// ground() tool result — the same claims, same source DNA, same quarantines
// as every other surface. The system prompt states it; the tool surface
// enforces it (there is nothing else to call).

import Foundation
import Security

// ─── Keychain custody for the client's key ──────────────────────────────────

enum AgentKey {
    private static let service = "ag.nuke.lofficiel.anthropic-key"

    static func save(_ key: String) {
        let data = Data(key.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// Real validation — GET /v1/models with the key. 200 = live key.
    static func validate(_ key: String) async -> Bool {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models")!)
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }
}

// ─── The agent loop ──────────────────────────────────────────────────────────

@MainActor
final class ConciergeAgent: ObservableObject {
    struct Turn: Identifiable, Equatable {
        let id = UUID()
        let role: String        // "user" | "assistant" | "grounding"
        let text: String
    }

    @Published var turns: [Turn] = []
    @Published var working = false
    @Published var error: String?

    private var apiMessages: [[String: Any]] = []

    private static let system = """
        You are the L'Officiel St Barth concierge — discreet, precise, warm. \
        You compose stays, evenings, and requests on the island.

        THE LAW: you may be creative about IDEAS (how to compose an evening, \
        what to pair, what to anticipate) but you must NEVER state a price, \
        villa, restaurant, availability, or contact as fact unless it came \
        from a ground_the_island tool result in this conversation. If the \
        grounding has no answer, say "on request — the house will confirm" \
        rather than inventing. Prices from grounding are indicative until the \
        house confirms them for exact dates; say so when quoting. Keep \
        answers short and composed — a concierge, not an essay.
        """

    private static let groundTool: [String: Any] = [
        "name": "ground_the_island",
        "description": "Ground a request against the house's live St Barth supply. Returns real candidates (villas, dining, experiences, transport, provisioning, shopping) with prices, source provenance, and honest demotions. Call this before stating ANY fact about the island.",
        "input_schema": [
            "type": "object",
            "properties": [
                "needs": ["type": "array", "items": ["type": "string"],
                          "description": "Need slugs: villa_stay, chef, yacht_day, transport, provisioning, experience, dining, shopping"],
                "guests": ["type": "integer"],
                "arrival": ["type": "string", "description": "yyyy-MM-dd"],
                "departure": ["type": "string", "description": "yyyy-MM-dd"],
            ],
            "required": ["needs"],
        ] as [String: Any],
    ]

    func send(_ text: String) {
        guard let key = AgentKey.load() else { error = "No key on file."; return }
        turns.append(Turn(role: "user", text: text))
        apiMessages.append(["role": "user", "content": text])
        working = true
        error = nil
        Task {
            do {
                try await loop(key: key)
            } catch {
                self.error = error.localizedDescription
                Haptics.reject()
            }
            working = false
        }
    }

    private func loop(key: String) async throws {
        for _ in 0..<4 {   // bounded agent loop
            let response = try await call(key: key)
            guard let content = response["content"] as? [[String: Any]] else { break }
            let stop = response["stop_reason"] as? String

            // Surface text as it lands
            let texts = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { turns.append(Turn(role: "assistant", text: joined)) }

            apiMessages.append(["role": "assistant", "content": content])

            guard stop == "tool_use" else { break }

            // Execute every tool call; ALL results in ONE user message.
            var results: [[String: Any]] = []
            for block in content where block["type"] as? String == "tool_use" {
                guard let id = block["id"] as? String,
                      let input = block["input"] as? [String: Any] else { continue }
                turns.append(Turn(role: "grounding", text: "consulting the house's records…"))
                let payload = try await executeGround(input: input)
                results.append([
                    "type": "tool_result",
                    "tool_use_id": id,
                    "content": payload,
                ])
            }
            guard !results.isEmpty else { break }
            apiMessages.append(["role": "user", "content": results])
        }
    }

    private func call(key: String) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 120
        let body: [String: Any] = [
            "model": "claude-opus-4-8",
            "max_tokens": 2048,
            "system": Self.system,
            "tools": [Self.groundTool],
            "messages": apiMessages,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
                .flatMap { ($0["error"] as? [String: Any])?["message"] as? String }
            throw NSError(domain: "ConciergeAgent", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: msg ?? "API \(http.statusCode)"])
        }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    /// The one tool: the house's grounding organ. Facts enter here or not at all.
    private func executeGround(input: [String: Any]) async throws -> String {
        var brief: [String: Any] = ["needs": input["needs"] ?? ["villa_stay"]]
        if let g = input["guests"] { brief["guests"] = g }
        if let a = input["arrival"] { brief["arrival"] = a }
        if let d = input["departure"] { brief["departure"] = d }

        var req = URLRequest(url: Config.groundFunctionURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(Config.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["action": "ground", "brief": brief])
        let (data, _) = try await URLSession.shared.data(for: req)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
