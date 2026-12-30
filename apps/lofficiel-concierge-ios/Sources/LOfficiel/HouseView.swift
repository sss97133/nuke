// HouseView.swift — the house's hands, in the same app.
//
// The other end of the wire: the client's request thread finally ANSWERS
// because someone at the house can. Board of open requests → one call to
// the venue → Confirm & Propose (spoken price, minutes worked) → the quote
// flips to 'proposed', a trip event witnesses the labor, the milestone
// ladder stands up, and the client's tray shows "proposal ready." Plus the
// ear: a whisper becomes a live pulse on the island in one line.
//
// Door: the house key, held in this phone's Keychain (house devices only).
// Binding stays the bind gate's law — 'proposed' moves no money.

import Security
import SwiftUI

enum HouseKey {
    private static let service = "ag.nuke.lofficiel.house-key"

    static func save(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(key.utf8)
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
        var out: CFTypeRef?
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
}

struct HouseView: View {
    @State private var hasKey = HouseKey.load() != nil
    @State private var keyInput = ""
    @State private var board: [HouseQuote] = []
    @State private var loading = false
    @State private var error: String?
    // the whisper composer
    @State private var whisperHeadline = ""
    @State private var whisperHours = 12.0
    @State private var whispering = false
    @State private var whisperResult: String?

    var body: some View {
        Group {
            if hasKey { console } else { door }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("The house")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if hasKey {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { HouseKey.delete(); hasKey = false } label: { Image(systemName: "key.slash") }
                }
            }
        }
    }

    private var door: some View {
        Form {
            Section {
                Text("House staff only. The key never leaves this phone's keychain.")
                    .font(.footnote).foregroundStyle(.secondary)
                SecureField("House key", text: $keyInput)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Open") {
                    HouseKey.save(keyInput.trimmingCharacters(in: .whitespacesAndNewlines))
                    hasKey = true
                    Haptics.commit()
                }
                .disabled(keyInput.count < 12)
            }
            .listRowBackground(Color.white.opacity(0.07))
        }
    }

    private var console: some View {
        Form {
            Section("The ear") {
                TextField("Whisper — what's true on the island right now…", text: $whisperHeadline, axis: .vertical)
                    .lineLimit(1...3)
                HStack {
                    Text("Live for")
                    Slider(value: $whisperHours, in: 2...48, step: 2)
                    Text("\(Int(whisperHours))h").monospacedDigit()
                }
                Button {
                    whisper()
                } label: {
                    if whispering { ProgressView() }
                    else { Text(whisperResult ?? "Put it on the pulse").frame(maxWidth: .infinity) }
                }
                .disabled(whispering || whisperHeadline.trimmingCharacters(in: .whitespaces).count < 8)
            }
            .listRowBackground(Color.white.opacity(0.07))

            if board.isEmpty && !loading {
                Section {
                    Text("No open requests — the board is clear.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .listRowBackground(Color.white.opacity(0.07))
            }

            ForEach(board) { q in
                HouseQuoteSection(quote: q) { await refresh() }
                    .listRowBackground(Color.white.opacity(0.07))
            }

            if let error {
                Section { Text(error).font(.footnote).foregroundStyle(.red) }
            }
        }
        .overlay { if loading && board.isEmpty { ProgressView() } }
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private func refresh() async {
        loading = true
        do {
            board = try await ConciergeService.houseBoard()
            error = nil
        } catch { self.error = error.localizedDescription }
        loading = false
    }

    private func whisper() {
        whispering = true
        let headline = whisperHeadline
        Task {
            do {
                try await ConciergeService.houseWhisper(headline: headline, hours: Int(whisperHours))
                whisperResult = "On the pulse — live \(Int(whisperHours))h"
                whisperHeadline = ""
                Haptics.commit()
            } catch {
                self.error = error.localizedDescription
                Haptics.reject()
            }
            whispering = false
        }
    }
}

struct HouseQuote: Codable, Identifiable {
    let id: String
    let status: String
    let request_summary: String?
    let arrival_date: String?
    let departure_date: String?
    let guest_count: Int?
    let lines: Int
    let created_at: String
    var tasks: [HouseTask] = []
    var story: [HouseEvent] = []
    struct HouseTask: Codable { let id: String; let title: String; let status: String }
    struct HouseEvent: Codable, Hashable { let event_type: String; let title: String; let event_date: String; let actor: String }
}

private struct HouseQuoteSection: View {
    let quote: HouseQuote
    var onChange: () async -> Void
    @State private var price = ""
    @State private var note = ""
    @State private var minutes = ""
    @State private var proposing = false
    @State private var expanded = false

    var body: some View {
        Section {
            RootedValueView(
                label: quote.request_summary ?? "request",
                value: quote.status,
                status: quote.status == "proposed" ? .attributed : .pending,
                decay: String(quote.created_at.prefix(10))
            )
            ForEach(quote.tasks, id: \.id) { t in
                Text("\(t.status == "completed" ? "✓" : "◦") \(t.title)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(quote.story, id: \.self) { e in
                Text("\(String(e.event_date.prefix(10))) · \(e.title)")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            if quote.status != "proposed" {
                if expanded {
                    TextField("Spoken price (optional)", text: $price).keyboardType(.decimalPad)
                    TextField("Note — what the venue said", text: $note, axis: .vertical).lineLimit(1...3)
                    TextField("Minutes on the call", text: $minutes).keyboardType(.numberPad)
                    Button {
                        propose()
                    } label: {
                        if proposing { ProgressView() }
                        else {
                            Text("Confirm & Propose").font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.lofficielGold).frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(proposing)
                } else {
                    Button("Answer this request…") { expanded = true; Haptics.touch() }
                        .font(.subheadline)
                }
            }
        }
    }

    private func propose() {
        proposing = true
        Task {
            do {
                try await ConciergeService.housePropose(
                    quoteId: quote.id,
                    spokenPrice: Double(price),
                    note: note.isEmpty ? nil : note,
                    laborMinutes: Int(minutes)
                )
                Haptics.commit()
                await onChange()
            } catch { Haptics.reject() }
            proposing = false
        }
    }
}
