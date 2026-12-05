import Supabase
import SwiftUI

/// This is the same account/vehicle preference the web Favorites control edits.
enum VehicleSaves {
    private struct Preference: Codable {
        let user_id: String
        let vehicle_id: UUID
        let is_favorite: Bool
    }

    /// Read the caller's bookmarks for the cards being displayed, independently of their public map data.
    @MainActor
    static func savedIDs(_ ids: [UUID], accountID: String) async throws -> Set<UUID> {
        struct Saved: Decodable { let vehicle_id: UUID }
        let account = accountID.lowercased()
        var saved = Set<UUID>()
        for start in stride(from: 0, to: ids.count, by: 50) {
            try Task.checkCancellation()
            guard SupabaseService.currentUserId == account else { throw CancellationError() }
            let batch = Array(ids[start..<min(start + 50, ids.count)])
            let rows: [Saved] = try await SupabaseService.client.from("user_vehicle_preferences")
                .select("vehicle_id").eq("user_id", value: account).eq("is_favorite", value: true)
                .in("vehicle_id", values: batch).execute().value
            saved.formUnion(rows.map(\.vehicle_id))
        }
        guard SupabaseService.currentUserId == account else { throw CancellationError() }
        return saved
    }

    @MainActor
    static func set(_ saved: Bool, vehicleID: UUID, accountID: String) async throws {
        let account = accountID.lowercased()
        guard SupabaseService.currentUserId == account else { throw CancellationError() }
        let preference = Preference(user_id: account, vehicle_id: vehicleID, is_favorite: saved)
        let receipt: Preference = try await SupabaseService.client.from("user_vehicle_preferences")
            .upsert(preference, onConflict: "user_id,vehicle_id")
            .select("user_id,vehicle_id,is_favorite").single().execute().value
        guard SupabaseService.currentUserId == account else { throw CancellationError() }
        guard receipt.user_id == account, receipt.vehicle_id == vehicleID, receipt.is_favorite == saved else {
            throw URLError(.cannotParseResponse)
        }
    }
}

fileprivate struct SaveVehicleRequest: Identifiable {
    let id: UUID
    let title: String
    let initiatingAccount: String?
    var host: UUID?
}

@MainActor
final class VehicleSaveSelection: ObservableObject {
    @Published fileprivate var request: SaveVehicleRequest?

    func select(_ vehicleID: UUID, title: String, viewer: String?, host: UUID? = nil) {
        request = SaveVehicleRequest(id: vehicleID, title: title, initiatingAccount: viewer, host: host)
    }
}

extension EnvironmentValues {
    @Entry var savedVehicleBeingViewed: UUID?
}

/// Each profile presents from its own place in the navigation hierarchy, including
/// when pushed inside a sheet. The root retains a guest’s selection through sign-in.
struct VehicleSaveHost: ViewModifier {
    let id: UUID?
    @EnvironmentObject private var selection: VehicleSaveSelection

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(
                get: { selection.request?.host == id ? selection.request : nil },
                set: { value in
                    if selection.request?.host == id { selection.request = value }
                }
            )) { request in VehicleSaveSheet(request: request) }
    }
}

struct VehicleSavePresenter: ViewModifier {
    @StateObject private var selection = VehicleSaveSelection()
    @EnvironmentObject private var session: SessionStore

    func body(content: Content) -> some View {
        content
            .modifier(VehicleSaveHost(id: nil))
            .environmentObject(selection)
            .onChange(of: session.viewerId) { previous, account in
                if previous == nil, account != nil, selection.request?.initiatingAccount == nil {
                    selection.request?.host = nil
                }
            }
    }
}

private struct VehicleSaveSheet: View {
    let request: SaveVehicleRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var session: SessionStore
    @State private var showCollection = false
    @State private var signingIn = false
    @State private var autoSaveAttempted = false
    @State private var writing = false
    @State private var savedFor: String?
    @State private var failure: String?
    @State private var writeID = UUID()

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: NukeSpace.md) {
                Text(request.title).font(.headline)
                if let account = session.viewerId {
                    if savedFor == account {
                        Label("Saved to your collection", systemImage: "bookmark.fill")
                        Button("View saved vehicles") { showCollection = true }
                    } else if writing {
                        ProgressView("Saving vehicle…")
                    } else {
                        if let failure { Text(failure).font(.footnote).foregroundStyle(.secondary) }
                        Button(failure == nil ? "Save to collection" : "Retry save") {
                            Task { await save(account) }
                        }.buttonStyle(.borderedProminent)
                    }
                } else {
                    Button("Sign in to save") { signingIn = true }.buttonStyle(.borderedProminent)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .navigationDestination(isPresented: $showCollection) {
                if let account = session.viewerId {
                    SavedVehiclesView(accountID: account) { removed in
                        if removed == request.id { savedFor = nil }
                    }
                }
            }
            .navigationTitle("Your collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        // Vehicles reached inside this sheet can save independently while its collection stays open.
        .modifier(VehicleSavePresenter())
        .sheet(isPresented: $signingIn) { SignInView(onBrowse: { signingIn = false }) }
        .task(id: session.viewerId) {
            showCollection = false
            writeID = UUID()
            writing = false
            savedFor = nil
            failure = nil
            guard let account = session.viewerId else { return }
            signingIn = false
            guard account == request.initiatingAccount, !autoSaveAttempted else { return }
            autoSaveAttempted = true
            await save(account)
        }
        .presentationDetents(showCollection || typeSize.isAccessibilitySize
            ? [.large] : [.height(failure == nil ? 185 : 235), .large])
    }

    @MainActor
    private func save(_ account: String) async {
        guard !writing, session.viewerId == account else { return }
        let token = UUID()
        writeID = token
        writing = true
        failure = nil
        defer { if writeID == token { writing = false } }
        do {
            try await VehicleSaves.set(true, vehicleID: request.id, accountID: account)
            if writeID == token, session.viewerId == account { savedFor = account }
        } catch {
            if writeID == token, session.viewerId == account {
                failure = "Couldn’t confirm this save. You can retry."
            }
        }
    }
}
