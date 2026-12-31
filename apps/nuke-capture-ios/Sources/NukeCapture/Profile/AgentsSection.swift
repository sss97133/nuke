// AgentsSection.swift — "Agents" on the account's own profile: one row per AI agent that is connected or has done
// something (connected or not, what it did, its last 30 days of photo reads as day squares), then the agents never
// used, each connected from one control. A row opens AgentPage. ProfileView reads my_agent_usage and shows nothing
// at all until it answers, so a server without the reader has no empty section.

import SwiftUI

struct AgentsSection: View {
    let read: MyAgents
    /// The photo-reading switch; nil until the server answers, or when no reader serves this account.
    var reading: PhotoReading? = nil
    /// The profile's own garage read: it names and pictures the cars an agent worked on.
    var garage: [GarageVehicle] = []
    /// False while the profile's question offers them.
    var offersConnect = true
    let reload: () async -> Void

    var body: some View {
        let rows = read.rows
        let others = offersConnect ? read.connectable : []
        if !rows.isEmpty || !others.isEmpty || reading != nil {
            Section {
                if let reading {
                    PhotoReadingRow(reading: reading, agent: reading.source?.agent.flatMap { read.agent($0)?.name }, reload: reload)
                }
                ForEach(rows) { agent in
                    NavigationLink {
                        AgentPage(agent: agent, read: read, garage: garage, onChange: reload)
                    } label: {
                        AgentRow(agent: agent, read: read, offersConnect: offersConnect)
                    }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .accessibilityIdentifier("profile.agent.\(agent.agent)")
                }
                if !others.isEmpty { AgentConnectRow(agents: others, serverURL: read.serverURL) }
            } header: {
                let coverage = Text(Self.coverage(read)).font(.caption).monospacedDigit()
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Agents")
                        Spacer(minLength: NukeSpace.sm)
                        coverage
                    }
                    VStack(alignment: .leading) {
                        Text("Agents")
                        coverage
                    }
                }
            } footer: {
                Text(Self.footer(read))
            }
        }
    }

    /// "2 of 5 agents connected", of those there is a way to connect.
    static func coverage(_ read: MyAgents) -> String {
        let on = read.agents.filter(\.isConnected).count
        return "\(on) of \(AgentWords.count(read.agents.filter { $0.connect != nil || $0.isConnected }.count, "agent")) connected"
    }

    /// What the rows count and what a square is, once for the whole section. With neither on screen, what connecting does.
    static func footer(_ read: MyAgents) -> String {
        let counts = read.rows.contains { AgentWords.did($0) != nil }
        let drawn = read.window == nil ? [] : read.rows.filter { ($0.usage?.reads_asked ?? 0) > 0 }
        let parts = [counts ? "counts are all time" : nil, !drawn.isEmpty ? "squares are photo reads a day for \(read.days ?? 30) days" : nil]
        guard let words = NukeDisplay.joined(parts, separator: "; ") else {
            return "A connected agent files what it finds about your cars, on your own plan."
        }
        let limit = drawn.contains { ($0.usage?.plan_limit_days ?? 0) > 0 } ? " Orange means its plan ran out." : ""
        return AgentWords.plain(words) + "." + limit
    }
}

/// Reading photos, on or off, and what it draws on. The control follows the server: a change that fails goes back.
private struct PhotoReadingRow: View {
    let reading: PhotoReading
    let agent: String?
    let reload: () async -> Void
    /// What the person just asked for, until the server answers; then the server's own answer, until the profile reloads.
    @State private var asked: Bool?
    @State private var answer: PhotoReading?
    @State private var failed = false

    private var shown: PhotoReading { answer ?? reading }

    var body: some View {
        Toggle(isOn: Binding(get: { asked ?? shown.on }, set: { on in Task { await set(on) } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Read my photos").font(.subheadline.weight(.medium))
                Text(failed ? "Not changed: the request failed." : AgentWords.reading(shown, agent: agent))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(asked != nil)
        .accessibilityIdentifier("profile.photoReading")
        .onChange(of: reading) { answer = nil }
    }

    private func set(_ on: Bool) async {
        guard asked == nil, on != shown.on else { return }
        asked = on
        failed = false
        if case .loaded(let now) = await MyAgentReaders.setPhotoReading(on) { answer = now } else { failed = true }
        asked = nil
        if !failed { await reload() }
    }
}

/// Two lines and the squares. The right side of the name says connected, or connects it.
private struct AgentRow: View {
    let agent: MyAgent
    let read: MyAgents
    let offersConnect: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var limitToday: Bool { AgentWords.hitLimit(agent, on: read.to) }

    var body: some View {
        let words = AgentWords.lines(agent, days: read.days ?? 30)
        // Two columns of the largest text break inside words, so each pair stacks there.
        let stacked = typeSize.isAccessibilitySize
        let pair = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        let whole = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        VStack(alignment: .leading, spacing: 8) {
            whole {
                VStack(alignment: .leading, spacing: 2) {
                    pair {
                        Text(agent.name).font(.subheadline.weight(.medium))
                        if !stacked { Spacer(minLength: 8) }
                        if agent.isConnected {
                            HStack(spacing: 4) {
                                Circle().fill(limitToday ? Color.orange : .green).frame(width: 6, height: 6)
                                Text(limitToday ? "Plan limit hit today" : "Connected").font(.caption.weight(.semibold))
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(limitToday ? "Connected. Plan limit hit today." : "Connected")
                        }
                    }
                    pair {
                        Text(words.what).font(.caption)
                        if !stacked { Spacer(minLength: 8) }
                        if let age = VehicleFirstScreen.age(agent.last_active_at, now: Date()) {
                            Text(age).font(.caption2.monospacedDigit()).fixedSize()
                        }
                    }
                    .foregroundStyle(.secondary)
                }
                if offersConnect, !agent.isConnected, agent.connect != nil {
                    AgentConnectButton(agent: agent, serverURL: read.serverURL, title: "Connect")
                }
            }
            if let under = words.under {
                Text(under).font(.caption2).foregroundStyle(.secondary)
            } else if let usage = agent.usage, (usage.reads_asked ?? 0) > 0, let window = read.window {
                AgentDaySquares(usage: usage, window: window, steps: read.steps)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

/// An agent read that failed: the app's words for why, and the one way to ask again.
struct AgentReadFailed: View {
    let refusal: JobRefusal
    let retry: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            JobRefusalRow(refusal: refusal)
            Button("Try again") { Task { await retry() } }.buttonStyle(NukePrimaryButtonStyle())
        }
        .padding(.vertical, NukeSpace.xs)
    }
}

/// One agent's reads per day in the garage card's squares; a day its plan ran out is outlined.
struct AgentDaySquares: View {
    let usage: MyAgent.Usage
    let window: AgentWindow
    let steps: [Int]
    /// The day whose numbers are printed beside the squares, on the agent's page.
    var picked: Int? = nil

    var body: some View {
        var heat: [Int: Int] = [:]
        var outlines: [(square: Int, color: Color)] = []
        for d in usage.by_day ?? [] {
            guard let square = window.square(d.day) else { continue }
            if let reads = d.reads, reads > 0 { heat[square] = DayHeat.heat(reads, steps: steps) }
            if d.plan_limit == true { outlines.append((square, .orange)) }
        }
        if let picked { outlines.append((picked - window.start + window.first, .primary)) }
        return DaySquares(columns: window.columns, rows: window.rows, first: window.first, count: window.count,
                          heat: heat, outlines: outlines)
            .accessibilityElement()
            .accessibilityLabel(AgentWords.reads(usage.reads, of: usage.reads_asked)
                                + " on \(AgentWords.count(heat.count, "day")) of the last \(window.count)"
                                + ((usage.plan_limit_days ?? 0) > 0 ? ". Plan limit hit on \(AgentWords.count(usage.plan_limit_days ?? 0, "day"))" : ""))
    }
}

/// The agents never used, by name: one tap starts each.
private struct AgentConnectRow: View {
    let agents: [MyAgent]
    let serverURL: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: NukeSpace.sm) {
                label
                Spacer(minLength: 0)
                buttons(agents)
            }
            VStack(alignment: .leading, spacing: NukeSpace.sm) {
                label
                HStack(spacing: NukeSpace.sm) { buttons(agents) }
            }
            VStack(alignment: .leading, spacing: NukeSpace.sm) {
                label
                ForEach(Array(stride(from: 0, to: agents.count, by: 2)), id: \.self) { i in
                    HStack(spacing: NukeSpace.sm) { buttons(Array(agents[i..<min(i + 2, agents.count)])) }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var label: some View { Text("Connect").font(.subheadline.weight(.medium)) }

    private func buttons(_ agents: [MyAgent]) -> some View {
        ForEach(agents) { AgentConnectButton(agent: $0, serverURL: serverURL, title: $0.name).fixedSize() }
    }
}

/// Connects an agent the shortest way its platform allows: straight to the filled-in page when the platform takes
/// Nuke's address in the link, else the steps. The sheet hangs on the button, so it closes when a reload finds the
/// agent connected and the button goes away.
struct AgentConnectButton: View {
    let agent: MyAgent
    let serverURL: String?
    let title: String
    @State private var showSteps = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button(title) {
            if let url = agent.connect?.oneTap { openURL(url) } else { showSteps = true }
        }
        .buttonStyle(NukeQuietButtonStyle(inset: NukeSpace.md))
        .accessibilityLabel("Connect \(agent.name)")
        .accessibilityIdentifier("agent.connect.\(agent.agent)")
        .sheet(isPresented: $showSteps) { AgentConnectSheet(agent: agent, serverURL: serverURL) }
    }
}

struct AgentConnectSheet: View {
    let agent: MyAgent
    let serverURL: String?
    @State private var copied = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                if let serverURL = NukeDisplay.text(serverURL) {
                    Section {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Nuke address").font(.caption).foregroundStyle(.secondary)
                                Text(serverURL).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
                            }
                            Spacer(minLength: NukeSpace.sm)
                            Button(copied ? "Copied" : "Copy") {
                                UIPasteboard.general.string = serverURL
                                copied = true
                                Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                            }
                            .buttonStyle(NukeQuietButtonStyle())
                            .accessibilityLabel(copied ? "Copied" : "Copy the Nuke address")
                            .accessibilityIdentifier("agent.copy")
                        }
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: NukeSpace.md) {
                        ForEach(Array((agent.connect?.steps ?? []).enumerated()), id: \.offset) { i, step in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(i + 1)").font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(.secondary)
                                Text(step).font(.subheadline).textSelection(.enabled)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if let url = WebLink.url(agent.connect?.url) {
                            Button("Open \(agent.name)") { openURL(url) }
                                .buttonStyle(NukePrimaryButtonStyle())
                                .frame(maxWidth: .infinity)
                                .accessibilityIdentifier("agent.open")
                        }
                    }
                    .padding(.vertical, NukeSpace.xs)
                }
            }
            .listSectionSpacing(.compact)
            .contentMargins(.top, 0, for: .scrollContent)
            .navigationTitle("Connect \(agent.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
