// GuestRoot.swift: the app for a signed-in person whose library stays on their phone. The first visit is the one page
// that starts their car; after that, the same tabs as everyone.

import SwiftUI

struct GuestRoot: View {
    @ObservedObject var sharing: PhotoSharing
    @State private var settled = false
    @State private var openCar: WelcomeVehicle?

    private var userId: String { SupabaseService.currentUserId ?? "" }
    private var seen: Bool { UserDefaults.standard.bool(forKey: StartCar.seenKey(userId)) }
    @State private var leftStart = false

    var body: some View {
        Group {
            if sharing.state == .unknown, !settled {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sharing.state == .byHand, !leftStart, !seen {  // no answer (offline) opens the tabs, never this page
                NavigationStack {
                    StartCarView(userId: userId) { id in
                        UserDefaults.standard.set(true, forKey: StartCar.seenKey(userId))
                        leftStart = true
                        openCar = id.map(WelcomeVehicle.init)
                    }
                }
            } else {
                MainTabView()
                    .sheet(item: $openCar) { VehicleDetailView(vehicleId: $0.id) }
            }
        }
        .task(id: userId) {
            settled = false; leftStart = false
            await sharing.refresh()
            settled = true
        }
    }
}
