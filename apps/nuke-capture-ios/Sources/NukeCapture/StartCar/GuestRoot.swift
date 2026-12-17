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

    var body: some View {
        Group {
            if sharing.state == .unknown, !settled {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sharing.state == .byHand, !leftStart, !seen {  // no answer (offline) opens the tabs, never this page
                NavigationStack {
                    StartCarView(userId: userId) { id in
                        if let id { openCar = WelcomeVehicle(id: id) } else { leave() }
                    }
                    .navigationDestination(item: $openCar) { car in
                        VehicleDetailView(vehicleId: car.id, embedInNavigationStack: false)
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { leave() } } }
                    }
                }
            } else {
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
