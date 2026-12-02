import SwiftUI

struct Opens: View {
    @State private var sheetId: String?
    @State private var coverId: String?
    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    VehicleDetailView(vehicleId: "a", embedInNavigationStack: false)
                } label: { Text("push") }
                NavigationLink {
                    VehicleDetailView(vehicleId: "b")
                } label: { Text("push, default stack") }
            }
            .navigationDestination(item: $sheetId) { id in
                VehicleDetailView(vehicleId: id, embedInNavigationStack: false)
            }
        }
        .sheet(item: $sheetId) { id in
            VehicleDetailView(vehicleId: id, embedInNavigationStack: true)
        }
        .fullScreenCover(item: $coverId) { id in
            VehicleDetailView(vehicleId: id)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Done") { } }
        }
    }
}
