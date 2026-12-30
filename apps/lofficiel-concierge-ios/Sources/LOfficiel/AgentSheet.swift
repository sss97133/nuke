// AgentSheet.swift — the long-press door: onboard the client's subscription
// (Keychain, validated live), then the sandbox concierge chat.
//
// First haptic interaction = the easiest possible key onboarding (operator's
// spec): hold L'O → firm click → paste key → one real validation ping →
// the agent is alive on their own compute. The compute ladder's other rungs
// (house-fronted trial, credits) arrive as server organs; nothing dead is
// shown here (C4).

import SwiftUI

struct AgentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var agent = ConciergeAgent()
    @State private var hasKey = AgentKey.load() != nil
    @State private var keyInput = ""
    @State private var validating = false
    @State private var keyError: String?
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            Group {
                if hasKey { chat } else { onboarding }
            }
            .navigationTitle("L'O")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
                if hasKey {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            AgentKey.delete()
                            hasKey = false
                        } label: { Image(systemName: "key.slash") }
                    }
                }
            }
        }
    }

    // ── key onboarding ───────────────────────────────────────────────────────

    private var onboarding: some View {
        Form {
            Section {
                Text("The concierge thinks on your own AI subscription. Your key stays in this phone's keychain — it never touches the house's servers.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Anthropic API key") {
                SecureField("sk-ant-…", text: $keyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if let keyError {
                Section { Text(keyError).font(.footnote).foregroundStyle(.red) }
            }
            Section {
                Button {
                    connect()
                } label: {
                    if validating { ProgressView().frame(maxWidth: .infinity) }
                    else { Text("Connect").frame(maxWidth: .infinity) }
                }
                .disabled(validating || keyInput.count < 20)
            } footer: {
                Text("Facts always come from the house's records — your subscription only powers the thinking.")
            }
        }
    }

    private func connect() {
        validating = true
        keyError = nil
        let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            if await AgentKey.validate(key) {
                AgentKey.save(key)
                hasKey = true
                Haptics.commit()
            } else {
                keyError = "That key didn't validate against the API."
                Haptics.reject()
            }
            validating = false
        }
    }

    // ── the chat ─────────────────────────────────────────────────────────────

    private var chat: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(agent.turns) { turn in
                            turnView(turn)
                        }
                        if agent.working {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("composing…").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if let e = agent.error {
                            Text(e).font(.footnote).foregroundStyle(.red)
                        }
                        Color.clear.frame(height: 1).id("tail")
                    }
                    .padding()
                }
                .onChange(of: agent.turns.count) { _, _ in
                    withAnimation { proxy.scrollTo("tail", anchor: .bottom) }
                }
            }
            HStack(spacing: 8) {
                TextField("Ask the house…", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                Button {
                    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    Haptics.touch()
                    draft = ""
                    agent.send(text)
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .disabled(agent.working)
            }
            .padding()
        }
    }

    @ViewBuilder
    private func turnView(_ turn: ConciergeAgent.Turn) -> some View {
        switch turn.role {
        case "user":
            Text(turn.text)
                .padding(10)
                .background(Color.lofficielGold.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case "grounding":
            Label(turn.text, systemImage: "doc.text.magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
        default:
            Text(turn.text)
                .padding(10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
