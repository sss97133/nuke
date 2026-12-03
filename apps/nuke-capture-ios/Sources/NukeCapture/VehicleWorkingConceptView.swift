import Supabase
import SwiftUI

struct WorkingConceptRoute: Hashable {
    let vehicle: UUID
    let revision: UUID?

    var destination: some View { VehicleWorkingConceptView(vehicle: vehicle, revision: revision) }
}

struct WorkingConceptCardLink: View {
    let hit: RecordedZIPSearch.Hit

    var body: some View {
        if let first = hit.workingConcepts.first {
            let single = hit.workingConcepts.count == 1
            NavigationLink(value: WorkingConceptRoute(vehicle: hit.id, revision: single ? first.id : nil)) {
                Label(single ? "Build concept" : "Build concepts (\(hit.workingConcepts.count))", systemImage: "doc.text")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.tint)
            .accessibilityValue(single ? first.title : "")
            .accessibilityIdentifier("workingConcept.card.\(hit.id.uuidString.lowercased())")
        }
    }
}

/// The document is fetched for this vehicle on entry. A card can refer to a
/// revision that has since been superseded or withdrawn.
struct VehicleWorkingConceptView: View {
    let vehicle: UUID
    let revision: UUID?
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var retry = 0
    @State private var completed: Request?
    @State private var result: Document?
    @State private var readingPosition = WorkingConceptReadingPosition()

    private struct Request: Equatable {
        let vehicle: UUID
        let revision: UUID?
        let account: String?
        let active: Bool
        let attempt: Int
    }

    struct Document: Decodable {
        struct Proposal: Decodable, Identifiable {
            let id: UUID
            let title: String
            let brief: String
            let published_at: String
            let public_author_name: String?

            var displayDate: Date? {
                (try? Date(published_at, strategy: .iso8601)) ??
                    (try? Date(published_at, strategy: .iso8601.time(includingFractionalSeconds: true)))
            }
        }
        let proposals: [Proposal]
        let can_publish: Bool

        func matching(_ revision: UUID?) -> [Proposal] {
            guard let revision else { return proposals }
            return proposals.filter { $0.id == revision }
        }
    }

    var body: some View {
        let request = Request(vehicle: vehicle, revision: revision, account: session.viewerId,
                              active: scenePhase == .active, attempt: retry)
        Group {
            if !request.active || completed != request {
                ProgressView("Loading build concept…")
            } else if let result {
                let proposals = result.matching(revision)
                let manage = result.can_publish && request.account != nil
                    ? URL(string: "https://nuke.ag/vehicle/\(vehicle.uuidString.lowercased())#working-concepts") : nil
                if proposals.count == 1, let proposal = proposals.first {
                    WorkingConceptPresentation(vehicle: vehicle, proposal: proposal, manage: manage, position: $readingPosition)
                        .id(proposal.id)
                } else {
                    List {
                        if proposals.isEmpty {
                            Text(revision == nil ? "No build concept is published for this vehicle." : "This revision is no longer public.")
                        }
                        ForEach(proposals) { proposal in
                            NavigationLink(proposal.title) {
                                VehicleWorkingConceptView(vehicle: vehicle, revision: proposal.id)
                            }
                        }
                        if let manage { Link("Manage working concept", destination: manage) }
                    }
                }
            } else {
                ContentUnavailableView {
                    Label("Couldn’t load the build concept.", systemImage: "exclamationmark.circle")
                } actions: {
                    Button("Try again") { retry += 1 }.buttonStyle(NukePrimaryButtonStyle())
                }
            }
        }
        .navigationTitle("Build concept")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: request) {
            result = nil
            completed = nil
            guard request.active else { return }
            do {
                let response: Document = try await SupabaseService.client.rpc("vehicle_working_concepts",
                    params: WorkingConceptReadParams(p_vehicle_id: vehicle, p_summary_only: false)).execute().value
                try Task.checkCancellation()
                result = response
            } catch {
                guard !Task.isCancelled else { return }
            }
            completed = request
        }
    }
}

struct WorkingConceptBrief: View {
    struct Block {
        let text: AttributedString
        var heading = false
        var marker: String?
    }
    let blocks: [Block]

    init(text: String, title: String) {
        guard let parsed = try? AttributedString(markdown: text) else {
            blocks = [Block(text: AttributedString(text))]
            return
        }
        var content: [Block] = []
        for (intent, range) in parsed.runs[\.presentationIntent] {
            let body = AttributedString(parsed[range])
            let kinds = intent?.components.map(\.kind) ?? []
            var block = Block(text: body)
            var duplicateTitle = false
            for kind in kinds {
                switch kind {
                case .header(let level):
                    block.heading = true
                    duplicateTitle = content.isEmpty && level == 1 && String(body.characters) == title
                case .listItem(let ordinal):
                    block.marker = kinds.contains(.orderedList) ? "\(ordinal)." : "•"
                default: break
                }
            }
            if !duplicateTitle { content.append(block) }
        }
        blocks = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            ForEach(blocks.indices, id: \.self) { index in
                let block = blocks[index]
                if block.heading {
                    Text(block.text).font(.headline).accessibilityAddTraits(.isHeader)
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        if let marker = block.marker { Text(marker).accessibilityHidden(true) }
                        Text(block.text)
                    }
                }
            }
        }
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return .discarded }
            return .systemAction
        })
    }
}
