import SwiftUI
import Supabase

/// Personal browsing is a measure of recorded attention. The provider profile owns
/// self-described expertise and the separate capability fold from witnessed work.
struct ResearchActivityView: View {
    let accountID: String
    private let topic: ResearchTopicKey?
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var state: StateOfRead = .loading
    @State private var requests = ReadRequestGuard()

    private enum StateOfRead {
        case loading
        case topics(ResearchTopics)
        case vehicles(ResearchVehicles)
        case failed(String)
    }

    private var ownAccount: Bool {
        session.viewerId == accountID.lowercased() && session.viewerId == SupabaseService.currentUserId
    }

    init(accountID: String) {
        self.accountID = accountID
        self.topic = nil
    }

    private init(accountID: String, topic: ResearchTopicKey) {
        self.accountID = accountID
        self.topic = topic
    }

    var body: some View {
        Group {
            if !ownAccount {
                ContentUnavailableView("Sign in to see your research", systemImage: "person.crop.circle")
            } else {
                switch state {
                case .loading: ProgressView("Loading research activity…")
                case .failed(let reason):
                    ContentUnavailableView {
                        Label("Couldn’t load research activity", systemImage: "exclamationmark.triangle")
                    } description: { Text(reason) } actions: {
                        Button("Try again") { Task { await load() } }
                            .buttonStyle(NukePrimaryButtonStyle())
                    }
                case .topics(let result): topicsList(result)
                case .vehicles(let result): vehiclesList(result)
                }
            }
        }
        .navigationTitle(ownAccount ? (topic?.label ?? "Research activity") : "Research activity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if ownAccount, topic == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink("Skills & work") { ResearchWorkRecord(accountID: accountID) }
                        .accessibilityHint("Opens your self-described expertise and work evidence")
                        .accessibilityIdentifier("research.work")
                }
            }
        }
        .task(id: ownAccount) { await load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
        }
    }

    @MainActor private func load() async {
        let request = requests.begin()
        state = .loading
        guard ownAccount else { return }
        do {
            let next: StateOfRead
            if let topic {
                let rows: ResearchVehicles = try await SupabaseService.client.rpc(
                    "get_my_research_activity_detail", params: ["p_make": topic.make, "p_model": topic.model]
                ).execute().value
                next = rows.account_id.uuidString.lowercased() == accountID.lowercased()
                    ? .vehicles(rows) : .failed("The research record belongs to a different session. Refresh to try again.")
            } else {
                let rows: ResearchTopics = try await SupabaseService.client.rpc("get_my_research_activity").execute().value
                next = rows.account_id.uuidString.lowercased() == accountID.lowercased()
                    ? .topics(rows) : .failed("The research record belongs to a different session. Refresh to try again.")
            }
            guard ownAccount, requests.isCurrent(request), !Task.isCancelled else { return }
            state = next
        } catch {
            guard ownAccount, requests.isCurrent(request), !Task.isCancelled else { return }
            state = .failed(ReadFailure.text(error, fallback: "Try again to load your research record."))
        }
    }

    @ViewBuilder private func topicsList(_ result: ResearchTopics) -> some View {
        if result.topics.isEmpty {
            ContentUnavailableView("No research recorded", systemImage: "chart.bar.xaxis",
                description: Text("Shared interactions with public vehicle records appear here. This view covers the last 30 days."))
        } else {
            List {
                Section {
                    ForEach(result.topics) { row in
                        NavigationLink {
                            ResearchActivityView(accountID: accountID, topic: row.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                topicIdentity(row.id)
                                Text("\(ResearchCount.format(row.event_count, "event")) · \(ResearchCount.format(row.vehicle_count, "vehicle")) · \(ResearchCount.format(row.active_days, "active day"))")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("research.topic.\(row.make).\(row.model)")
                    }
                } header: {
                    Text("Makes and models · Last 30 days")
                } footer: {
                    Text("Your shared activity on public vehicle records, ordered by last interaction. Active days use UTC. \(result.period).")
                    if result.total_topics > result.topics.count {
                        Text("Showing the latest \(result.topics.count) of \(result.total_topics) topics.")
                    }
                }
            }
            .refreshable { await load() }
        }
    }

    private func topicIdentity(_ topic: ResearchTopicKey) -> some View {
        let make = Group {
            if let name = NukeDisplay.text(topic.make) {
                MakeIdentityView(make: name).markGroundFollowsScheme()
            } else {
                Text("Unknown make")
            }
        }
        let model = Text(topic.modelName)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                make
                model
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) {
                make
                model.fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.headline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(topic.label)
    }

    @ViewBuilder private func vehiclesList(_ result: ResearchVehicles) -> some View {
        if result.vehicles.isEmpty {
            ContentUnavailableView("No vehicle activity available", systemImage: "car",
                description: Text("No accessible vehicle records match this topic in the last 30 days."))
        } else {
            List {
                ForEach(result.vehicles) { row in
                    Section {
                        NavigationLink {
                            VehicleDetailView(vehicleId: row.vehicle_id.uuidString.lowercased(), embedInNavigationStack: false)
                        } label: {
                            Label(row.title, systemImage: "car")
                        }
                        .accessibilityIdentifier("research.vehicle.\(row.vehicle_id.uuidString.lowercased())")
                        RootedValueView(label: "Recorded events", value: ResearchCount.format(row.event_count, "event"),
                                        status: .recorded, decay: "\(ResearchCount.format(row.active_days, "active day")) · last 30 days")
                        if row.impressions > 0 { metric("Card impressions", row.impressions) }
                        if row.opens > 0 { metric("Listing or profile actions", row.opens) }
                        if row.photo_views > 0 { metric("Photo activity events", row.photo_views) }
                        if row.dwell_events > 0 {
                            RootedValueView(label: "Recorded viewing time", value: Duration.milliseconds(row.dwell_ms).formatted(.time(pattern: .minuteSecond)),
                                            status: .recorded, decay: ResearchCount.format(row.dwell_events, "interval"))
                        }
                        if row.other_events > 0 { metric("Other interactions", row.other_events) }
                        if !row.recent_events.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Latest interactions").font(.caption).foregroundStyle(.secondary)
                                ForEach(Array(row.recent_events.enumerated()), id: \.offset) { _, event in
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(event.label)
                                            Text(event.client == "ios" ? "iOS" : event.client.capitalized)
                                                .font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if let date = ProfileClock.date(event.at) {
                                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                                .foregroundStyle(.secondary)
                                        }
                                    }.font(.footnote)
                                }
                            }
                        }
                    }
                }
                Section {
                    Text(result.period).font(.footnote).foregroundStyle(.secondary)
                    if result.total_vehicles > result.vehicles.count {
                        Text("Showing the latest \(result.vehicles.count) of \(result.total_vehicles) vehicles.").font(.footnote)
                    }
                }
            }
            .refreshable { await load() }
        }
    }

    private func metric(_ name: String, _ count: Int) -> some View {
        RootedValueView(label: name, value: count.formatted(), status: .recorded)
    }
}

/// This destination reuses the canonical work-record reader and sections. Account
/// changes remove the old subject even while the destination is still on screen.
private struct ResearchWorkRecord: View {
    let accountID: String
    @EnvironmentObject private var session: SessionStore

    var body: some View {
        Group {
            if session.viewerId == accountID.lowercased(), session.viewerId == SupabaseService.currentUserId {
                List { ProviderFaceSection(userId: accountID, isOwn: true) }
            } else {
                ContentUnavailableView("Sign in to see your work record", systemImage: "person.crop.circle")
            }
        }
        .navigationTitle("Skills & work")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private enum ResearchCount {
    static func format(_ n: Int, _ noun: String) -> String { "\(n.formatted()) \(noun)\(n == 1 ? "" : "s")" }
}

private struct ResearchTopicKey: Hashable {
    let make: String
    let model: String
    var modelName: String { NukeDisplay.text(model) ?? "Unknown model" }
    var label: String {
        "\(NukeDisplay.text(make) ?? "Unknown make") \(modelName)"
    }
}

private protocol ResearchWindow {
    var window_start: String { get }
    var window_end: String { get }
}

private extension ResearchWindow {
    var period: String {
        "\(ProfileClock.Absolute(window_start)) – \(ProfileClock.Absolute(window_end))"
    }
}

private struct ResearchTopics: Decodable, ResearchWindow {
    let window_start, window_end: String
    let account_id: UUID
    let total_topics: Int
    let topics: [Topic]

    struct Topic: Decodable, Identifiable {
        let make, model: String
        let event_count, vehicle_count, active_days: Int
        var id: ResearchTopicKey { ResearchTopicKey(make: make, model: model) }
    }
}

private struct ResearchVehicles: Decodable, ResearchWindow {
    let window_start, window_end: String
    let account_id: UUID
    let total_vehicles: Int
    let vehicles: [Vehicle]

    struct Vehicle: Decodable, Identifiable {
        let vehicle_id: UUID
        let title: String
        let event_count, active_days, impressions, opens, photo_views, dwell_events, dwell_ms, other_events: Int
        let recent_events: [Event]
        var id: UUID { vehicle_id }
    }

    struct Event: Decodable {
        let kind, at, client: String
        let page_kind: String?

        private var pageName: String? {
            switch page_kind.flatMap(ExplorePageKind.init(rawValue:)) {
            case .photos: return "Photos"
            case .location: return "Map"
            case .analytics: return "Listing clock"
            case .listing: return "Listing preview"
            case nil: return nil
            }
        }

        var label: String {
            switch kind {
            case "open_profile": client == "web" ? "Opened vehicle profile" : "Selected vehicle profile"
            case "open_listing": "Selected listing"
            case "photo": "Browsed photos"
            case "page": pageName.map { "Furthest page · \($0)" } ?? "Card page depth"
            case "impression": "Card appeared"
            case "dwell": "Viewing interval"
            case "press": "Pressed card"
            case "choice": "Changed preference"
            case "follow": "Followed vehicle"
            case "share": "Opened share sheet"
            case "comment_open": "Opened comments"
            default: "Recorded interaction"
            }
        }
    }
}
