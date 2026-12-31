// CarChatsSection.swift: the chats about a car, on its page. People work on a car by talking to an agent, and none of that showed here
// (owner, 2026-12-30: "i work on it invisibly"). The running one stands first; every other one opens as it was, whichever door it came through.

import SwiftUI

struct CarChatsSection: View {
    let vehicleId: String
    /// Another account must not see what the last one held.
    let accountId: String?
    var wire: ChatWire = .live

    @State private var held: CarChats?
    @Environment(\.scenePhase) private var scene

    /// The ones in this app first, as the reader orders them: at most three rows here, the rest behind "All".
    private var rows: [CarChat] { Array((held?.chats ?? []).prefix(3)) }

    var body: some View {
        VStack(spacing: 0) {
            if let held, held.shows, accountId != nil { card(held) }
        }
        .task(id: "\(vehicleId)|\(accountId ?? "")|\(scene == .active)") {
            guard accountId != nil else { held = nil; return }
            guard scene == .active else { return }
            while !Task.isCancelled {
                if let new = try? await wire.list(vehicleId, false), !Task.isCancelled { held = new }
                try? await Task.sleep(for: .seconds(held?.chats.contains(where: \.works) == true ? 5 : 30))
            }
        }
    }

    private func card(_ held: CarChats) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Chats").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if held.chats.count > rows.count || held.touched > 0 {
                    NavigationLink { CarChatsList(vehicleId: vehicleId, held: held, wire: wire) } label: {
                        HStack(spacing: NukeSpace.xs) { Text("All \(held.chats.count.formatted())"); Image(systemName: "chevron.right").font(.caption.weight(.semibold)) }
                            .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: NukeSize.minTap).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("vehicle.chats.all")
                }
            }
            .frame(minHeight: NukeSize.minTap)
            ForEach(rows) { chat in
                Divider()
                NavigationLink { ChatThreadView(vehicleId: vehicleId, chat: chat, computer: held.computer, wire: wire) } label: {
                    CarChatRow(chat: chat).padding(.vertical, NukeSpace.md).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("vehicle.chat.\(chat.id)")
            }
            if held.computer != nil {
                Divider()
                NavigationLink { ChatThreadView(vehicleId: vehicleId, chat: nil, computer: held.computer, wire: wire) } label: {
                    Label("New chat", systemImage: "square.and.pencil").frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
                }
                .accessibilityIdentifier("vehicle.chats.new")
            }
        }
        .padding(.horizontal, NukeSpace.lg).padding(.vertical, NukeSpace.xs)
        .nukeSurface()
        .padding(.horizontal, NukeSpace.lg)
        .padding(.bottom, NukeSpace.md)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle.chats")
    }
}

/// One chat on one row: its first words, when, and the one thing worth knowing about it now.
struct CarChatRow: View {
    let chat: CarChat

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: NukeSpace.sm) {
                Text(ChatWords.title(chat.title, door: chat.door)).lineLimit(1)
                Spacer(minLength: 0)
                if let when = ChatWords.when(chat.last_at) { Text(when).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
            }
            now.font(.subheadline).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var now: some View {
        if chat.works {
            HStack(spacing: NukeSpace.sm) { ProgressView().controlSize(.mini); Text(chat.doing ?? "Working") }
        } else if chat.state == "waiting" {
            Label(chat.last.map { Self.line($0.body) } ?? "Waits for your answer", systemImage: "questionmark.bubble").foregroundStyle(.tint)
        } else if chat.isHere, let last = chat.last {
            Text(Self.line(last.body))
        } else {
            Text(NukeDisplay.joined([ChatWords.door(chat.door, agent: chat.agent_name), chat.turns > 0 ? NukeDisplay.count(chat.turns, "message") : nil]) ?? "")
        }
    }

    /// An answer on one line, without its Markdown.
    static func line(_ body: String) -> String {
        String(ChatBlock.inline(body.split(whereSeparator: \.isWhitespace).joined(separator: " ")).characters)
    }
}

/// "Ask this car's agent" in the garage: the car's chats when a computer answers for the person, else the older screen that answers one question at a time.
struct CarChatsSheet: View {
    let vehicleId: String
    let title: String
    var wire: ChatWire = .live
    @State private var held: CarChats?
    @State private var looked = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let held, held.computer != nil {
            NavigationStack {
                CarChatsList(vehicleId: vehicleId, held: held, wire: wire)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            }
        } else if looked {
            AgentChatView(vehicleId: vehicleId, backend: .vehicleAgent, prompt: "Ask about \(title.isEmpty ? "this vehicle" : title)")
        } else {
            ProgressView().task { held = try? await wire.list(vehicleId, false); looked = true }
        }
    }
}

/// Every chat about the car: those in this app, then the others by month.
struct CarChatsList: View {
    let vehicleId: String
    @State var held: CarChats?
    var wire: ChatWire = .live

    @State private var all = false
    @State private var words = ""
    @State private var trouble: String?

    private struct Group: Identifiable { let id: String; let chats: [CarChat] }
    private var groups: [Group] {
        let found = (held?.chats ?? []).filter { words.isEmpty || ($0.title ?? "").localizedCaseInsensitiveContains(words) }
        var out: [Group] = []
        for c in found {
            let name = c.isHere ? "" : ProfileClock.date(c.last_at)?.formatted(.dateTime.month(.wide).year()) ?? "Undated"
            if out.last?.id == name { out[out.count - 1] = Group(id: name, chats: out[out.count - 1].chats + [c]) } else { out.append(Group(id: name, chats: [c])) }
        }
        return out
    }

    var body: some View {
        List {
            if let trouble { Label(trouble, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            ForEach(groups) { group in
                Section(group.id) {
                    ForEach(group.chats) { chat in
                        NavigationLink { ChatThreadView(vehicleId: vehicleId, chat: chat, computer: held?.computer, wire: wire) } label: { CarChatRow(chat: chat) }
                            .accessibilityIdentifier("chats.\(chat.id)")
                    }
                }
            }
            if let held, held.touched > 0, words.isEmpty {
                Button(all ? "Only the chats about this car" : "\(held.touched.formatted()) more only touched it") { all.toggle() }
                    .accessibilityIdentifier("chats.touched")
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $words, prompt: "First words of a chat")
        .navigationTitle("Chats")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let computer = held?.computer {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { ChatThreadView(vehicleId: vehicleId, chat: nil, computer: computer, wire: wire) } label: { Label("New chat", systemImage: "square.and.pencil") }
                }
            }
        }
        .task(id: all) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do { held = try await wire.list(vehicleId, all); trouble = nil } catch { if !Task.isCancelled { trouble = ChatWire.why(error) } }
    }
}
