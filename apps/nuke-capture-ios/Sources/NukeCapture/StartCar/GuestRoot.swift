// GuestRoot.swift: the app for a signed-in person whose library stays on their phone. The first visit is the one page
// that starts their car; after that, the same tabs as everyone.

import SwiftUI

struct GuestRoot: View {
    @ObservedObject var sharing: PhotoSharing
    @State private var settled = false
    @State private var openCar: WelcomeVehicle?

    private var userId: String { SupabaseService.currentUserId ?? "" }
    private var seen: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["NUKE_FIXTURE_GUEST"] == "1" { return false }  // every test run is a first visit
        #endif
        return UserDefaults.standard.bool(forKey: StartCar.seenKey(userId))
    }
    @State private var leftStart = false

    private func leave() {
        UserDefaults.standard.set(true, forKey: StartCar.seenKey(userId))
        leftStart = true
        openCar = nil
    }

    enum Page: Equatable { case waiting, startCar, tabs }

    /// `library` waits: the app root is about to replace this view with its own tabs, and tabs drawn here would load
    /// everything once more for nothing. No answer (offline) opens the tabs, never the start page.
    nonisolated static func page(_ state: PhotoSharing.State, settled: Bool, startDone: Bool) -> Page {
        switch state {
        case .library: return .waiting
        case .unknown: return settled ? .tabs : .waiting
        case .byHand: return startDone ? .tabs : .startCar
        }
    }

    var body: some View {
        Group {
            switch Self.page(sharing.state, settled: settled, startDone: leftStart || seen) {
            case .waiting:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .startCar:
                NavigationStack {
                    StartCarView(userId: userId) { id in
                        if let id { openCar = WelcomeVehicle(id: id) } else { leave() }
                    }
                    .navigationDestination(item: $openCar) { car in
                        VehicleDetailView(vehicleId: car.id, embedInNavigationStack: false)
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { leave() } } }
                    }
                }
            case .tabs:
                MainTabView()
            }
        }
        .task(id: userId) {
            settled = false; leftStart = false
            await sharing.refresh()
            settled = true
        }
    }
}
