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
    @State private var fieldsExpanded = false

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
                let rows = try await ResearchVehicles.fetch(topic)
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
                if let panels = result.panel_focus, !panels.isEmpty {
                    Section {
                        Button {
                            fieldsExpanded.toggle()
                        } label: {
                            HStack {
                                Text("Card fields across all vehicles")
                                Spacer()
                                Image(systemName: fieldsExpanded ? "chevron.up" : "chevron.down")
                                    .accessibilityHidden(true)
                            }
                        }
                        .accessibilityValue(fieldsExpanded ? "Expanded" : "Collapsed")
                        .accessibilityIdentifier("research.fields.overview")
                        if fieldsExpanded { panelRows(panels, overview: true) }
                    }
                }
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
                if let panels = result.panel_focus, !panels.isEmpty {
                    Section("Card panels you opened") { panelRows(panels, overview: false) }
                }
                if let evidence = result.work_evidence?.value, let topic {
                    ResearchWorkEvidenceSection(records: result.workRecords, total: evidence.total_witnesses, accountID: accountID) { id in
                        let fresh = try await ResearchVehicles.fetch(topic)
                        guard fresh.account_id.uuidString.lowercased() == accountID.lowercased() else { return nil }
                        return fresh.workRecords.first { $0.id == id }
                    }
                }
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
                        photoRows(row)
                        if row.dwell_events > 0 {
                            RootedValueView(label: "Recorded viewing time", value: Duration.milliseconds(row.dwell_ms).formatted(.time(pattern: .minuteSecond)),
                                            status: .recorded, decay: ResearchCount.format(row.dwell_events, "interval"))
                        }
                        let panels = row.zone_panels ?? 0
                        if panels > 0 { metric("Card panels opened", panels) }
                        if row.other_events > panels { metric("Other interactions", row.other_events - panels) }
                        if !row.recent_events.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Latest interactions").font(.caption).foregroundStyle(.secondary)
                                ForEach(Array(row.recent_events.enumerated()), id: \.offset) { _, event in
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(event.label)
                                            if event.kind == "zone_panel_open", let datum = event.datum_key {
                                                Text(datum.replacingOccurrences(of: "_", with: " ").capitalized)
                                                    .font(.caption).foregroundStyle(.secondary)
                                            }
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

    @ViewBuilder private func photoRows(_ row: ResearchVehicles.Vehicle) -> some View {
        if row.photoBrowsingEvents > 0 { metric("Photo browsing events", row.photoBrowsingEvents) }
        if let opens = row.photo_opens, opens > 0 {
            metric("Photo opens", opens)
            if let topic {
                ForEach(row.openedPhotos) { photo in
                    NavigationLink {
                        ResearchPhotoView(accountID: accountID, vehicleID: row.vehicle_id, imageID: photo.id) {
                            let fresh = try await ResearchVehicles.fetch(topic)
                            return fresh.account_id.uuidString.lowercased() == accountID.lowercased()
                                && fresh.vehicles.first(where: { $0.id == row.id })?.openedPhotos.contains(where: { $0.id == photo.id }) == true
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text("Open photograph")
                            Text([ProfileClock.date(photo.last_at)?.formatted(date: .abbreviated, time: .shortened),
                                  ResearchCount.format(photo.opens, "open")].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("research.photo.\(photo.id.uuidString.lowercased())")
                }
                if let distinct = row.distinct_photos, distinct > row.openedPhotos.count {
                    Text("Showing the most recent \(row.openedPhotos.count) of \(distinct) photographs.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func panelRows(_ panels: [ResearchVehicles.Panel], overview: Bool) -> some View {
        let maximum = max(1, panels.map(\.event_count).max() ?? 0)
        ForEach(panels) { panel in
            NavigationLink {
                VehicleDetailView(vehicleId: panel.latest_vehicle_id.uuidString.lowercased(), embedInNavigationStack: false)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(panel.title).font(.headline)
                        Spacer()
                        Text(ResearchCount.format(panel.event_count, "open")).monospacedDigit()
                    }
                    ProgressView(value: Double(panel.event_count), total: Double(maximum))
                        .accessibilityHidden(true)
                    Text("\(ResearchCount.format(panel.vehicle_count, "vehicle")) · \(ResearchCount.format(panel.active_days, "active day"))")
                        .font(.caption).foregroundStyle(.secondary)
                    if overview, let topics = panel.topic_count {
                        Text(ResearchCount.format(topics, "topic")).font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Last opened on \(panel.latest_vehicle_title)").font(.footnote)
                }
            }
            .accessibilityIdentifier("research.panel.\(panel.zone_key)")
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
    let panel_focus: [ResearchVehicles.Panel]?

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
    let panel_focus: [Panel]?

    struct Panel: Decodable, Identifiable {
        let zone_key, latest_vehicle_title: String
        let event_count, vehicle_count, active_days: Int
        let topic_count: Int?
        let latest_vehicle_id: UUID
        var id: String { zone_key }
        var title: String {
            switch zone_key {
            case "set": "Catalogue & production"
            case "imprint": "Publisher & edition"
            case "title": "Title status"
            case "cylinders": "Engine cylinders"
            default: zone_key.capitalized
            }
        }
    }

    let work_evidence: Lossy<ResearchWorkEvidence>?

    var workRecords: [ResearchWorkEvidence.Selection] {
        let titles = Dictionary(vehicles.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        return work_evidence?.value?.selections(titles: titles) ?? []
    }

    static func fetch(_ topic: ResearchTopicKey) async throws -> Self {
        try await SupabaseService.client.rpc("get_my_research_activity_detail", params: ["p_make": topic.make, "p_model": topic.model]).execute().value
    }

    struct Vehicle: Decodable, Identifiable {
        let vehicle_id: UUID
        let title: String
        let event_count, active_days, impressions, opens, photo_views, dwell_events, dwell_ms, other_events: Int
        let zone_panels, photo_opens, distinct_photos: Int?
        let photos: [Lossy<ResearchPhotoOpen>]?
        var openedPhotos: [ResearchPhotoOpen] { photos?.compactMap(\.value).filter { $0.opens > 0 } ?? [] }
        var photoBrowsingEvents: Int { max(0, photo_views - (photo_opens ?? 0)) }
        let recent_events: [Event]
        var id: UUID { vehicle_id }
    }

    struct Event: Decodable {
        let kind, at, client: String
        let page_kind: String?
        let frame_key: String?
        let zone_key: String?
        let datum_key: String?
        let image_id: Lossy<UUID>?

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
            if kind == "zone_panel_open" {
                guard let frame_key, let zone_key else { return "Opened card panel" }
                return "Opened \(zone_key) panel · \(frame_key.capitalized)"
            }
            return switch kind {
            case "open_profile": client == "web" ? "Opened vehicle profile" : "Selected vehicle profile"
            case "open_listing": "Selected listing"
            case "photo": "Browsed photos"
            case "photo_open": image_id?.value != nil ? "Opened photograph" : "Photo activity"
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
