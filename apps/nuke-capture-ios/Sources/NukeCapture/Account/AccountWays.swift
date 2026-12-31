// AccountWays.swift: what is connected to the account, as settings rows on the account sheet: one row per way, with where it
// stands. A row opens that way: what came in by it, how to take it back, and the control that adds to it.

import SwiftUI

struct AccountWaysSection: View {
    let userId: String
    @ObservedObject private var setup = AccountSetup.shared

    var body: some View {
        if let paths = setup.paths(for: userId), !paths.ways.isEmpty {
            Section("Connected") {
                ForEach(paths.ways) { way in
                    NavigationLink { AccountWayPage(path: way.path, userId: userId) } label: {
                        LabeledContent(way.title) { Text(way.status).monospacedDigit().lineLimit(1) }
                    }
                    .accessibilityIdentifier("account.way.\(way.path)")
                }
            }
        } else if let refusal = setup.refusal {
            Section("Connected") { AgentReadFailed(refusal: refusal) { await setup.load() } }
        }
    }
}

struct AccountWayPage: View {
    let path: String
    let userId: String
    @ObservedObject private var setup = AccountSetup.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var agents: MyAgents?
    @State private var photosFor: StartCarView.Car?
    @State private var openCar: String?
    @State private var asking: AccountWay.Held?
    @State private var takingBack: String?
    @State private var refused: JobRefusal?

    private var paths: AccountPaths? { setup.paths(for: userId) }
    private var way: AccountWay? { paths?.way(path) }

    var body: some View {
        List {
            if let way {
                if !way.held.isEmpty || way.amount != nil {
                    Section {
                        ForEach(way.held) { held(way, $0) }
                    } header: {
                        if let amount = way.amount { Text(amount).monospacedDigit() }
                    }
                }
                if let refused { Section { JobRefusalRow(refusal: refused) } }
                if way.takesAnswers {
                    Section {
                        AccountControl(way: way, cars: paths?.cars ?? [], agents: agents,
                                       steps: AccountSteps(addPhotos: { photosFor = $0 }, openCar: { openCar = $0 }))
                    } header: {
                        if let asks = way.asks { Text(asks) }
                    } footer: {
                        if let gives = way.gives { Text(gives) }
                    }
                }
            }
        }
        .navigationTitle(way?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openCar) { VehicleDetailView(vehicleId: $0, embedInNavigationStack: false) }
        .sheet(item: $photosFor, onDismiss: { Task { await setup.load() } }) { car in
            NavigationStack { StartCarView(userId: userId, car: car) { _ in photosFor = nil } }
        }
        .refreshable { await load() }
        // Again on the way back from an assistant's own page.
        .task(id: scenePhase == .active) { if scenePhase == .active { await load() } }
    }

    private func load() async {
        await setup.load()
        guard path == AccountWay.Kind.assistant.rawValue, case .loaded(let read) = await MyAgentReaders.usage(days: 30) else { return }
        agents = read
    }

    @ViewBuilder private func held(_ way: AccountWay, _ one: AccountWay.Held) -> some View {
        let words = VStack(alignment: .leading, spacing: 2) {
            Text(one.name ?? way.title)
            if let detail = NukeDisplay.text(one.detail) { Text(detail).font(.footnote).foregroundStyle(.secondary) }
        }
        switch way.kind {
        case .car:
            Button { openCar = one.id } label: { words.foregroundStyle(Color.primary) }
                .accessibilityIdentifier("account.held.\(one.id)")
        case .auctionName:
            HStack(spacing: NukeSpace.md) {
                NavigationLink { ActorProfileView(route: ActorRoute(kind: "identity", id: one.id, name: one.name)) } label: { words }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .accessibilityIdentifier("account.held.\(one.id)")
                Spacer(minLength: 0)
                if one.state == "waiting" {
                    Text("Waiting").font(.footnote).foregroundStyle(.secondary)
                    Button("Take back") { asking = one }
                        .buttonStyle(NukeQuietButtonStyle(inset: NukeSpace.md))
                        .disabled(takingBack != nil)
                        .accessibilityIdentifier("account.takeBack.\(one.id)")
                        .confirmationDialog("Take back \(one.name ?? "this name")?",
                                            isPresented: Binding(get: { asking?.id == one.id }, set: { if !$0 { asking = nil } }),
                                            titleVisibility: .visible) {
                            Button("Take back", role: .destructive) { Task { await takeBack(one) } }
                        } message: {
                            Text("The name leaves your account. You can enter it again.")
                        }
                } else if let word = one.word {
                    Text(word).font(.footnote).foregroundStyle(.secondary)
                }
            }
        case .assistant:
            // Its page says what it did, and disconnects it.
            if let agents, let agent = agents.agents.first(where: { ($0.connections ?? []).contains { $0.id == one.id } }) {
                NavigationLink { AgentPage(agent: agent, read: agents, garage: [], onChange: { await load() }) } label: { plain(one, words) }
                    .accessibilityIdentifier("account.held.\(one.id)")
            } else { plain(one, words) }
        case .photos, nil:
            plain(one, words)
        }
    }

    private func plain(_ one: AccountWay.Held, _ words: some View) -> some View {
        HStack {
            words
            Spacer(minLength: NukeSpace.md)
            if let word = one.word { Text(word).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func takeBack(_ one: AccountWay.Held) async {
        guard takingBack == nil else { return }
        takingBack = one.id; refused = nil
        defer { takingBack = nil }
        if case .refused(let why) = await AccountPathReaders.withdraw(one.id) { refused = why }
        await setup.load()
    }
}
