// AgentPage.swift — one agent: what it used in the last 7, 30 or 90 days and who paid, the photos it read (a tap shows
// the photo with what the agent said), the cars it filed facts on, and each of its sign-ins with its own Disconnect.

import SwiftUI

struct AgentPage: View {
    /// As the profile had it when the page opened; every newer read replaces it.
    let agent: MyAgent
    let garage: [GarageVehicle]
    let onChange: () async -> Void

    @State private var days: Int
    @State private var reads: [Int: JobLoad<MyAgents>]
    /// The day tapped in the squares, as an epoch day.
    @State private var picked: Int?
    @State private var squaresWidth: CGFloat = 0
    @StateObject private var feed = AgentPhotoFeed()
    @State private var open: AgentPhoto?
    @State private var allCars = false
    @State private var allActions = false
    @State private var ending: MyAgent.Connection?
    @State private var ended: Set<String> = []
    @State private var endNote: String?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    private static let ranges = [7, 30, 90]
    private static let photosHere = 9
    private static let carsHere = 5
    private static let actionsHere = 4

    init(agent: MyAgent, read: MyAgents, garage: [GarageVehicle], onChange: @escaping () async -> Void) {
        self.agent = agent
        self.garage = garage
        self.onChange = onChange
        let days = read.days ?? 30
        _days = State(initialValue: days)
        _reads = State(initialValue: [days: .loaded(read)])
    }

    /// The range on screen, else any range that answered.
    private var read: MyAgents? {
        func value(_ load: JobLoad<MyAgents>?) -> MyAgents? { if case .loaded(let v)? = load { return v }; return nil }
        return value(reads[days]) ?? reads.values.lazy.compactMap(value).first
    }
    private var current: MyAgent { read?.agent(agent.agent) ?? agent }
    private var connections: [MyAgent.Connection] { (current.connections ?? []).filter { !ended.contains($0.id) } }

    var body: some View {
        List {
            if current.connect != nil, connections.isEmpty {
                Section {
                    HStack {
                        Text("Not connected").font(.subheadline).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        AgentConnectButton(agent: current, serverURL: read?.serverURL, title: "Connect")
                    }
                }
            }
            usageSection
            photosSection
            carsSection
            signInsSection
        }
        .navigationTitle(agent.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: days) { await loadUsage() }
        // Once: coming back from a car appears again, and must not page further.
        .task { if !feed.loaded { await feed.load(agent.agent) } }
        .onChange(of: scenePhase) { _, phase in
            // Back from the platform's page: a sign-in made there shows here.
            if phase == .active, connections.isEmpty { Task { await reload() } }
        }
        .fullScreenCover(item: $open) { photo in
            AnalyzedEvidenceView(photo: feed.analyzed(photo), agentReadings: photo.readings)
        }
    }

    // MARK: Usage

    private var usageSection: some View {
        Section {
            Picker("Range", selection: $days) {
                ForEach(Self.ranges, id: \.self) { Text("\($0) days").tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: days) { picked = nil }

            switch reads[days] {
            case .loaded(let read):
                if let usage = read.agent(agent.agent)?.usage { used(usage, read) } else {
                    let none = AgentWords.noReads(current, days: days)
                    Text(none == AgentWords.notRecorded ? "Usage not recorded: Nuke hasn't seen any of its calls." : none ?? AgentWords.notRecorded)
                        .font(.footnote).foregroundStyle(.secondary)
                }
            case .refused(let refusal):
                JobRefusalRow(refusal: refusal)
                Button("Try again") { Task { await reload() } }.font(.footnote)
            case .loading, nil:
                loading("Loading \(days) days…")
            }

            if let url = WebLink.url(current.plan_usage_url) {
                Button { openURL(url) } label: {
                    HStack {
                        Text("What's left on your plan").font(.footnote)
                        Spacer()
                        Image(systemName: "arrow.up.right.square").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityHint("Opens \(url.host ?? "the platform")")
            }
            if case .loaded(let read)? = reads[days], let asked = read.agent(agent.agent)?.usage?.by_action, !asked.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array((allActions ? asked : Array(asked.prefix(Self.actionsHere))).enumerated()), id: \.offset) { _, action in
                        RootedValueView(label: AgentWords.action(action.action), value: AgentWords.asked(action), status: .recorded)
                    }
                }
                if !allActions, asked.count > Self.actionsHere {
                    Button("All \(asked.count) actions") { allActions = true }.font(.footnote)
                }
            }
        } footer: {
            if case .loaded(let read)? = reads[days], let usage = read.agent(agent.agent)?.usage,
               let note = NukeDisplay.joined([AgentWords.unbilled(usage),
                                              (usage.plan_limit_days ?? 0) > 0 ? "Orange means its plan ran out that day." : nil], separator: " ") {
                Text(note)
            }
        }
    }

    @ViewBuilder private func used(_ usage: MyAgent.Usage, _ read: MyAgents) -> some View {
        if let window = read.window, (usage.reads_asked ?? 0) > 0 {
            VStack(alignment: .leading, spacing: 8) {
                AgentDaySquares(usage: usage, window: window, steps: read.steps, picked: picked)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { squaresWidth = $0 }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap in
                        picked = window.day(at: CGPoint(x: tap.location.x, y: tap.location.y - 8), width: squaresWidth)
                    })
                    .accessibilityAdjustableAction { direction in
                        let next = (picked ?? window.end) + (direction == .increment ? 1 : -1)
                        picked = min(max(picked == nil ? window.end : next, window.start), window.end)
                    }
                Text(picked.map { AgentWords.day($0, of: usage) }
                     ?? "\(AgentWords.reads(usage.reads, of: usage.reads_asked)), \(AgentWords.dayName(window.start)) to \(AgentWords.dayName(window.end))")
                    .font(.footnote).monospacedDigit()
                    .accessibilityIdentifier("agent.reads")
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            let payers = usage.by_payer ?? []
            ForEach(Array(payers.enumerated()), id: \.offset) { _, payer in
                RootedValueView(label: AgentWords.payer(payer.paid_by), value: AgentWords.paid(payer, among: payers.count), status: .recorded)
            }
            if let hit = usage.plan_limit_days, hit > 0 {
                RootedValueView(label: "Plan limit hit", value: NukeDisplay.count(hit, "day"), status: .recorded,
                                decay: AgentWords.last(usage.plan_limit_last_at))
            }
            if let tokens = AgentWords.tokens(usage) { RootedValueView(label: "Tokens", value: tokens, status: .recorded) }
            if let priced = AgentWords.priced(usage), let price = AgentWords.price(usage.list_cost_usd) {
                RootedValueView(label: "At list price", value: price, status: .recorded, decay: priced)
            }
        }
    }

    // MARK: What it made

    @ViewBuilder private var photosSection: some View {
        if let refusal = feed.refusal, feed.photos.isEmpty {
            Section("Photos and cars") {
                JobRefusalRow(refusal: refusal)
                Button("Try again") { Task { await feed.load(agent.agent) } }.font(.footnote)
            }
        } else if !feed.loaded, AgentWords.did(current) != nil {
            Section("Photos and cars") { loading("Loading what it did…") }
        } else if !feed.photos.isEmpty {
            Section {
                AgentPhotoGrid(photos: Array(feed.photos.prefix(Self.photosHere)), feed: feed, open: $open)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                if feed.photos.count > Self.photosHere || feed.hasMore {
                    NavigationLink { AgentPhotosView(agent: agent, feed: feed) } label: {
                        Text("All photos").font(.footnote).foregroundStyle(Color.accentColor)
                    }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .accessibilityIdentifier("agent.photos.all")
                }
            } header: {
                Text("Photos it read · \((current.outputs?.photos_read ?? feed.photos.count).formatted())")
            }
        }
    }

    @ViewBuilder private var carsSection: some View {
        if !feed.cars.isEmpty {
            Section {
                ForEach(allCars ? feed.cars : Array(feed.cars.prefix(Self.carsHere))) { car in
                    NavigationLink {
                        VehicleDetailView(vehicleId: car.vehicle_id, embedInNavigationStack: false)
                    } label: {
                        card(car)
                    }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .accessibilityIdentifier("agent.car.\(car.vehicle_id)")
                }
                if !allCars, feed.cars.count > Self.carsHere {
                    Button("All \(feed.cars.count) cars") { allCars = true }.font(.footnote)
                }
            } header: {
                Text("Facts it filed")
            }
        }
    }

    private func card(_ car: AgentOutputs.Car) -> some View {
        let own = garage.first { $0.vehicle_id.lowercased() == car.vehicle_id.lowercased() }
        return NukeVehicleCard(
            size: .row, photoURL: NukeImage.thumb(own?.image_url, width: 300), maxPixel: 300,
            name: NukeDisplay.text(car.vehicle) ?? NukeDisplay.text(own?.title) ?? "Vehicle record",
            year: own?.year, make: own?.make, model: own?.model,
            detail: NukeDisplay.joined([car.facts.map { NukeDisplay.count($0, "fact") }, VehicleFirstScreen.age(car.newest_at, now: Date())]),
            vehicleId: car.vehicle_id)
    }

    // MARK: Sign-ins

    @ViewBuilder private var signInsSection: some View {
        if !connections.isEmpty || endNote != nil {
            Section(connections.count > 1 ? "Sign-ins · \(connections.count)" : "Sign-in") {
                ForEach(connections) { connection in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AgentWords.client(connection, of: current)).font(.subheadline.weight(.medium))
                            Text(lastUsed(connection)).font(.caption).foregroundStyle(.secondary)
                            if let day = ProfileClock.day(connection.connected_at) {
                                Text("Connected \(day)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        Button(role: .destructive) { ending = connection } label: {
                            Text("Disconnect").font(.footnote).frame(minHeight: NukeSize.minTap).contentShape(Rectangle())
                        }
                            .buttonStyle(.borderless)
                            .confirmationDialog("Disconnect \(AgentWords.client(connection, of: current))?",
                                                isPresented: Binding(get: { ending?.id == connection.id }, set: { if !$0 { ending = nil } }),
                                                titleVisibility: .visible) {
                                Button("Disconnect", role: .destructive) { Task { await end(connection) } }
                            } message: {
                                Text("This ends the sign-in \(lastUsed(connection).lowercased()). What it filed stays.")
                            }
                    }
                }
                if let endNote { Text(endNote).font(.footnote).foregroundStyle(.secondary) }
            }
        }
    }

    private func lastUsed(_ c: MyAgent.Connection) -> String {
        VehicleFirstScreen.age(c.last_seen_at, now: Date()).map { "Last used \($0)" } ?? "Last use not recorded"
    }

    private func end(_ connection: MyAgent.Connection) async {
        switch await MyAgentReaders.disconnect(connection.id) {
        case .loading: return
        case .refused(let refusal): endNote = refusal.text; return
        case .loaded(let done): endNote = done ? nil : "That sign-in had already ended."
        }
        ended.insert(connection.id)
        await reload()
        await onChange()
    }

    // MARK: Reads

    private func loadUsage() async {
        let asked = days
        if case .loaded? = reads[asked] { return }
        reads[asked] = .loading
        let answer = await MyAgentReaders.usage(days: asked)
        guard !Task.isCancelled else { reads[asked] = nil; return }
        reads[asked] = answer
    }

    /// Ask again for the range on screen. A failed refresh keeps the answer already there.
    private func reload() async {
        let asked = days
        let answer = await MyAgentReaders.usage(days: asked)
        if case .loaded = answer { reads = [asked: answer] } else if case .loaded? = reads[asked] {} else { reads[asked] = answer }
    }

    private func loading(_ words: String) -> some View {
        HStack(spacing: 8) { ProgressView(); Text(words).font(.footnote).foregroundStyle(.secondary) }
    }
}

/// The app's contact sheet over an agent's photos: one tile a photo, however many times it was read.
private struct AgentPhotoGrid: View {
    let photos: [AgentPhoto]
    @ObservedObject var feed: AgentPhotoFeed
    @Binding var open: AgentPhoto?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
            ForEach(photos) { photo in
                let row = feed.rows[photo.id]
                Button { open = photo } label: {
                    AnalyzedGridCell(url: NukeImage.thumb(row?.thumbnail_url ?? row?.image_url, width: 200))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(photo.readings.lazy.compactMap(\.sentence).first ?? "Photo")
                .accessibilityHint("Shows what the agent read")
                .accessibilityIdentifier("agent.photo.\(photo.id.uuidString.lowercased())")
            }
        }
    }
}

/// Every photo it read, newest first, a page at a time.
private struct AgentPhotosView: View {
    let agent: MyAgent
    @ObservedObject var feed: AgentPhotoFeed
    @State private var open: AgentPhoto?

    var body: some View {
        ScrollView {
            AgentPhotoGrid(photos: feed.photos, feed: feed, open: $open)
            if let refusal = feed.refusal {
                VStack(alignment: .leading, spacing: 8) {
                    JobRefusalRow(refusal: refusal)
                    Button("Try again") { Task { await feed.load(agent.agent) } }.font(.footnote)
                }
                .padding()
            } else if feed.hasMore {
                // Keyed by what is shown, so each page that lands asks for the next when its end is reached.
                ProgressView().padding().id(feed.photos.count)
                    .onAppear { Task { await feed.load(agent.agent) } }
            }
        }
        .navigationTitle("Photos it read")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $open) { photo in
            AnalyzedEvidenceView(photo: feed.analyzed(photo), agentReadings: photo.readings)
        }
    }
}

private extension AgentPhotoFeed {
    /// The photo as the app's one analysis viewer takes it. No gallery row: no pixels, and the viewer says so.
    func analyzed(_ photo: AgentPhoto) -> AnalyzedPhoto {
        let row = rows[photo.id]
        return AnalyzedPhoto(id: photo.id, url: row?.image_url, thumb: row?.thumbnail_url, vehicle_id: photo.vehicleId,
                             taken_at: row?.isImported == true ? nil : row?.taken_at, file_name: nil, scene: nil, phase: nil,
                             intent: nil, components: nil, analyzed_at: nil, analyzed_by: nil)
    }
}
