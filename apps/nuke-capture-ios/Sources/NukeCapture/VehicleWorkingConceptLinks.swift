import SwiftUI
import Supabase

/// The same public revision IDs the web profile displays. The summary omits the body.
struct WorkingConceptSummary: Decodable {
    struct Proposal: Decodable, Identifiable {
        let id: UUID
        let title: String
    }
    let can_publish: Bool
    let proposals: [Proposal]

    func destination(for vehicle: UUID, signedIn: Bool) -> (title: String, url: URL)? {
        let title: String
        let fragment: String
        if let only = proposals.first, proposals.count == 1 {
            title = only.title
            fragment = "working-concept-" + only.id.uuidString.lowercased()
        } else if !proposals.isEmpty {
            title = "Working concepts (\(proposals.count))"
            fragment = "working-concepts"
        } else if signedIn && can_publish {
            title = "Publish a working concept"
            fragment = "working-concepts"
        } else {
            return nil
        }
        guard let url = URL(string: "https://nuke.ag/vehicle/\(vehicle.uuidString.lowercased())#\(fragment)") else { return nil }
        return (title, url)
    }
}

struct WorkingConceptReadParams: Encodable {
    let p_vehicle_id: UUID
    let p_summary_only: Bool
}

struct VehicleWorkingConceptLinks: View {
    let vehicleId: String
    let accountID: String?
    @Environment(\.scenePhase) private var scenePhase
    private struct Request: Equatable {
        let vehicle: String
        let account: String?
        let active: Bool
    }
    @State private var result: WorkingConceptSummary?
    @State private var readFor: Request?

    var body: some View {
        let request = Request(vehicle: vehicleId, account: accountID, active: scenePhase == .active)
        // Attach the task to a stable container even when it has no visible content.
        VStack(spacing: 0) {
            if readFor == request, let id = UUID(uuidString: vehicleId),
               let link = result?.destination(for: id, signedIn: accountID != nil) {
                if let proposals = result?.proposals, !proposals.isEmpty {
                    NavigationLink {
                        VehicleWorkingConceptView(vehicle: id, revision: proposals.count == 1 ? proposals.first?.id : nil)
                    } label: {
                        Label(link.title, systemImage: "doc.text").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .nukeCard()
                    .accessibilityIdentifier("vehicleWorkingConceptLink")
                } else {
                    Link(destination: link.url) {
                        Label(link.title, systemImage: "doc.text").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .nukeCard()
                    .accessibilityIdentifier("vehicleWorkingConceptLink")
                }
            }
        }
        .task(id: request) {
            readFor = nil
            result = nil
            guard request.active, let id = UUID(uuidString: request.vehicle) else { return }
            do {
                let summary: WorkingConceptSummary = try await SupabaseService.client
                    .rpc("vehicle_working_concepts", params: WorkingConceptReadParams(p_vehicle_id: id, p_summary_only: true))
                    .execute().value
                guard !Task.isCancelled else { return }
                result = summary
                readFor = request
            } catch {
                guard !Task.isCancelled else { return }
                NSLog("Could not read working-concept links: %@", String(describing: error))
            }
        }
    }
}
