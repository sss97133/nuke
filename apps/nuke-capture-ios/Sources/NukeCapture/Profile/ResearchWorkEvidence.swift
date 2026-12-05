import SwiftUI

struct ResearchWorkEvidence: Decodable {
    let total_witnesses: Int
    let witnesses: [Lossy<Witness>]

    struct Compared: Decodable, Identifiable {
        let specification_id: UUID
        let process_key, material_key, process_relation, material_relation: String?
        var id: UUID { specification_id }
    }

    struct Witness: Decodable, Identifiable {
        let vehicle_id, work_order_id, operation_id, specification_id: UUID
        let kind, direction, strength: String
        let demonstrated_on, process_key, material_key: String?
        let line_number: Int?
        let capabilities: [String]
        let viewer_is_performer, public_job: Bool
        let compared_performed: [Lossy<Compared>]
        var id: UUID { specification_id }
        var against: Bool { kind == "requested_spec_conflict" && direction == "against" }
        var counterparts: [Compared] { compared_performed.compactMap(\.value) }
        var eligible: Bool {
            guard viewer_is_performer || public_job, ["direct", "corroborating"].contains(strength) else { return false }
            return kind == "reported_performed_spec" && direction == "for" || against && !counterparts.isEmpty
        }
        var label: String { against ? "Requested work differs from performed work" : "Reported performed" }
        var operation: String { line_number.map { "Operation \($0)" } ?? "Job operation" }
        func jobField(_ id: UUID) -> URL? {
            var url = URLComponents()
            url.scheme = "https"
            url.host = "nuke.ag"
            url.path = "/jobs/" + work_order_id.uuidString.lowercased()
            url.fragment = "job-specification-" + id.uuidString.lowercased()
            return url.url
        }
    }

    struct Selection: Identifiable {
        let witness: Witness
        let title: String
        var id: UUID { witness.id }
    }

    func selections(titles: [UUID: String]) -> [Selection] {
        witnesses.compactMap { entry in
            guard let w = entry.value, w.eligible, let title = titles[w.vehicle_id] else { return nil }
            return Selection(witness: w, title: title)
        }
    }

    static func words(_ key: String?) -> String? {
        guard let key = NukeDisplay.text(key) else { return nil }
        let words = key.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ")
        switch words.lowercased() {
        case "welding mig": return "MIG welding"
        case "welding tig": return "TIG welding"
        default: return words
        }
    }
}

struct ResearchWorkEvidenceSection: View {
    let records: [ResearchWorkEvidence.Selection]
    let total: Int
    let accountID: String
    let resolve: (UUID) async throws -> ResearchWorkEvidence.Selection?

    var body: some View {
        if !records.isEmpty {
            Section {
                DisclosureGroup {
                    workRows
                } label: {
                    LabeledContent("Work on these vehicles", value: "\(total)")
                }
            }
        }
    }

    @ViewBuilder private var workRows: some View {
        ForEach(records) { row in
            NavigationLink {
                ResearchWorkSourceView(specificationID: row.id, accountID: accountID, resolve: resolve)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.witness.label).font(.headline)
                    Text([row.title, ResearchWorkEvidence.words(row.witness.process_key)].compactMap { $0 }.joined(separator: " · "))
                    Text(row.witness.operation).font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("research.work.source.\(row.id.uuidString.lowercased())")
        }
        if total > 50 {
            Text("Showing \(records.count) of \(total) work records, most recent first.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct ResearchWorkSourceView: View {
    let specificationID: UUID
    let accountID: String
    let resolve: (UUID) async throws -> ResearchWorkEvidence.Selection?
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var phase
    @State private var read: Status = .loading
    @State private var requests = ReadRequestGuard()

    private enum Status { case loading, found(ResearchWorkEvidence.Selection), missing, failed }
    private var ownAccount: Bool { session.viewerId == accountID.lowercased() && session.viewerId == SupabaseService.currentUserId }

    var body: some View {
        Group {
            if !ownAccount {
                ContentUnavailableView("Sign in to see your work evidence", systemImage: "person.crop.circle")
            } else {
                switch read {
                case .loading: ProgressView("Loading work record…")
                case .missing: ContentUnavailableView("Work record unavailable", systemImage: "doc.text")
                case .failed:
                    ContentUnavailableView {
                        Label("Couldn’t load this work record", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("Pull the current job evidence again.")
                    } actions: { Button("Try again") { Task { await load() } } }
                case .found(let selection): details(selection)
                }
            }
        }
        .navigationTitle("Work evidence").navigationBarTitleDisplayMode(.inline)
        .task(id: ownAccount) { await load() }
        .onChange(of: phase) { _, next in if next == .active { Task { await load() } } }
    }

    @MainActor private func load() async {
        let request = requests.begin()
        read = .loading
        guard ownAccount else { return }
        do {
            let source = try await resolve(specificationID)
            guard !Task.isCancelled, requests.isCurrent(request), ownAccount else { return }
            read = source.map(Status.found) ?? .missing
        } catch {
            guard !Task.isCancelled, requests.isCurrent(request), ownAccount else { return }
            read = .failed
        }
    }

    private func details(_ selection: ResearchWorkEvidence.Selection) -> some View {
        let w = selection.witness
        let grade = w.strength == "direct" ? "Direct" : "Corroborating"
        return List {
            Section(selection.title) {
                Text(w.label).font(.headline)
                Text(w.operation)
                if let date = w.demonstrated_on { LabeledContent("Work date", value: date) }
                Text(grade + (w.against ? " evidence against the requested specification" : " evidence for the reported work"))
                let skills = w.capabilities.compactMap(ResearchWorkEvidence.words)
                if !skills.isEmpty { LabeledContent("Related skills", value: skills.joined(separator: ", ")) }
            }
            Section(w.against ? "Requested specification" : "Reported performed") {
                if let process = ResearchWorkEvidence.words(w.process_key) { LabeledContent("Process", value: process) }
                if let material = ResearchWorkEvidence.words(w.material_key) { LabeledContent("Material", value: material) }
                if let url = w.jobField(w.id) {
                    Link("Open this specification on nuke.ag", destination: url)
                        .accessibilityIdentifier("research.work.web.requestedOrPerformed")
                }
            }
            if w.against {
                ForEach(w.counterparts) { counterpart in
                    Section("Reported performed") {
                        if let process = ResearchWorkEvidence.words(counterpart.process_key) { LabeledContent("Process", value: process) }
                        if let material = ResearchWorkEvidence.words(counterpart.material_key) { LabeledContent("Material", value: material) }
                        if counterpart.process_relation == "different" { Text("Different process") }
                        if counterpart.material_relation == "different" { Text("Different material") }
                        if let url = w.jobField(counterpart.id) {
                            Link("Open the performed specification on nuke.ag", destination: url)
                                .accessibilityIdentifier("research.work.web.counterpart")
                        }
                    }
                }
            }
            Section("Job access") {
                if w.viewer_is_performer { Text("You are listed as a performer") }
                if w.public_job { Text("Public job record") }
                else { Text("Sign in with this account on nuke.ag to open the job.") }
            }
        }
        .refreshable { await load() }
    }
}
