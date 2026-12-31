import SwiftUI

/// The yachts around the island, on a page of their own. The same list opens over the map.
struct YachtIndex: View {
    @Environment(GuideStore.self) private var store
    @State private var live = IslandLive.shared
    var body: some View {
        Group {
            if live.vessels.isEmpty && live.fetchedAt["vessels"] == nil && live.failures["vessels"] == nil {
                ProgressView("Reading the last signals…").frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.roomBackground)
                    .navigationTitle("Yachts").navigationBarTitleDisplayMode(.inline)
                    .toolbarVisibility(.visible,for:.navigationBar)
            } else {
                VesselList(vessels:live.vessels,paged:true) { store.showMap($0) }
            }
        }
        .task { live.loadSavedVessels(); await live.refreshVessels() }
    }
}
