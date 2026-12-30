// HouseVoice.swift — the house never repeats itself.
//
// The operator's law: no hardcoded statements — the house always has
// something else to say. Every line of house copy is COMPOSED: by the
// on-device model when present, from live substrate always. The fallback
// is never canned prose; it is the facts themselves, plainly arranged —
// counts, hours, pulses — so even without the model the words are today's,
// not the build's.

import Foundation
import FoundationModels

enum HouseVoice {
    /// Facts the voice may speak from. All live, all real.
    struct Context {
        var pinCount: Int = 0
        var pulses: [ConciergeService.Pulse] = []
        var guestName: String = ""
        var hour: Int = Calendar.current.component(.hour, from: .now)

        var facts: String {
            var f: [String] = []
            f.append("local hour: \(hour)")
            if pinCount > 0 { f.append("\(pinCount) places on the island map") }
            if !pulses.isEmpty {
                f.append("live now: " + pulses.prefix(4).map { $0.headline }.joined(separator: "; "))
            } else {
                f.append("no live events on the pulse")
            }
            if !guestName.isEmpty { f.append("client: \(guestName)") }
            return f.joined(separator: ". ")
        }
    }

    /// One composed line for a given surface. On-device model when available;
    /// otherwise the facts speak for themselves.
    static func line(for surface: String, context: Context) async -> String {
        let fallback = fallbackLine(for: surface, context: context)
        guard SystemLanguageModel.default.availability == .available else { return fallback }
        do {
            let session = LanguageModelSession(instructions: """
            You are the voice of a St Barth concierge house: brief, warm, \
            understated, never salesy, never exclamatory. Compose ONE line \
            (max 18 words) for the surface described. Speak only from the \
            facts given — never invent events, names, or numbers.
            """)
            let out = try await session.respond(to: "Surface: \(surface). Facts: \(context.facts)")
            let text = out.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? fallback : text
        } catch {
            return fallback
        }
    }

    /// Data-derived, not canned: the numbers and pulses are live.
    private static func fallbackLine(for surface: String, context: Context) -> String {
        let daypart = context.hour < 6 ? "night" : context.hour < 12 ? "morning" : context.hour < 18 ? "afternoon" : "evening"
        switch surface {
        case "greeting":
            if let p = context.pulses.first { return "This \(daypart): \(p.headline)." }
            return "A quiet \(daypart) on the island — \(context.pinCount) doors held open."
        case "requests_empty":
            return "Nothing with the house this \(daypart) — anything you choose on the island lands here."
        case "composer":
            if let p = context.pulses.first { return "Tonight: \(p.headline) — or tell the house what you need" }
            return "Tell the house what you need this \(daypart)…"
        default:
            return context.facts
        }
    }
}
