// The market is a public destination. Comparing a cohort and finding a particular car
// can both stay open while someone switches between the two tabs.
import SwiftUI

/// The header's place for the orb: it is kept here and pulled out from here. Without the orb (UI tests) the mark opens the person's own page.
struct ProfileButton: ToolbarContent {
    let open: () -> Void
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if Orb.isOn { OrbSocket() } else {
                Button(action: open) { NukeMarble(size: 34) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Profile")
                    .accessibilityIdentifier("nuke.profile")
            }
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

/// The same place on a screen that had no mark in its header.
struct OrbSocketItem: ToolbarContent {
    var placement: ToolbarItemPlacement = .topBarLeading
    var body: some ToolbarContent {
        if Orb.isOn { ToolbarItem(placement: placement) { OrbSocket() }.sharedBackgroundVisibility(.hidden) }
    }
}

/// A car the orb opens, on the market's own stack.
struct OrbCarRoute: Hashable { let id: String }

struct MarketHomeView: View {
    let visible: Bool
    let profile: () -> Void
    private enum Page: Hashable { case auctions, asking, sales }
    @State private var reads = MarketReads()
    @State private var sales = MarketSales()
    @State private var path: NavigationPath
    @State private var readingSales: Bool

    init(visible: Bool, profile: @escaping () -> Void) {
        self.visible = visible
        self.profile = profile
        var route = NavigationPath()
        var sales = false
        #if DEBUG
        switch ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_MODE"] {
        case "live": route.append(Page.auctions)
        case "listings": route.append(Page.asking)
        case "pulse": sales = true; route.append(Page.sales)
        default: break
        }
        #endif
        _path = State(initialValue: route)
        _readingSales = State(initialValue: sales)
    }

    var body: some View {
        // Every push uses the same value-based stack, including the first one.
        // Mixing an item presentation with a lot link loses the board underneath.
        NavigationStack(path: $path) {
            MarketNowView(visible: visible && path.isEmpty, reads: reads, openAuctions: { path.append(Page.auctions) })
                .navigationTitle("Market")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ProfileButton(open: profile)
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("For sale") { path.append(Page.asking) }
                            .accessibilityLabel("Classified asking prices")
                            .accessibilityIdentifier("market.asks")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Sold") { readingSales = true; sales.start(); path.append(Page.sales) }
                            .accessibilityLabel("Confirmed sales")
                            .accessibilityIdentifier("market.sales")
                    }
                }
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .auctions: LiveBoardView().navigationTitle("Auctions").navigationBarTitleDisplayMode(.inline)
                    case .asking: CapturedListingsView().navigationTitle("Asking prices").navigationBarTitleDisplayMode(.inline)
                    case .sales: MarketSoldView(sales: sales)
                    }
                }
                .navigationDestination(for: MarketActivityRoute.self) { activity in
                    MarketNowView(visible: visible && path.count == 1, reads: reads, activity: activity,
                                  openAuctions: { path.append(Page.auctions) })
                        .navigationTitle("Activity")
                        .navigationBarTitleDisplayMode(.inline)
                }
                .navigationDestination(for: MarketWeekend.Request.self) { request in
                    MarketWeekendView(request: request)
                }
                .navigationDestination(for: MarketBoardScope.self) { scope in
                    LiveBoardView(marketScope: scope)
                        .navigationTitle(scope.label ?? "Open lots by make")
                        .navigationBarTitleDisplayMode(.inline)
                }
                .navigationDestination(for: MarketLotRoute.self) { lot in
                    VehicleDetailView(vehicleId: lot.id.uuidString.lowercased(), embedInNavigationStack: false,
                                      listing: lot)
                        .environment(\.vehicleListingContext, true)
                }
                .navigationDestination(for: VehicleHeaderRow.self) { row in
                    VehicleDetailView(vehicleId: row.id.uuidString.lowercased(), embedInNavigationStack: false)
                        .environment(\.vehicleListingContext, !readingSales)
                }
                .navigationDestination(for: OrbCarRoute.self) { VehicleDetailView(vehicleId: $0.id, embedInNavigationStack: false) }
                .hostsVehicleFieldPages()
        }
        .onChange(of: Orb.shared.visit, initial: true) { _, car in if let car { Orb.shared.visit = nil; path.append(OrbCarRoute(id: car.id)) } }
        .onChange(of: path.count) { _, depth in
            if depth == 0 { readingSales = false }
        }
    }
}
