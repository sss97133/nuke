import SwiftUI

/// Tonight's tables, from the newest reading of the restaurants' booking pages.
struct TablesTonight: View {
    var body: some View {
        ScrollView {}.background(Color.roomBackground)
            .navigationTitle("Tables tonight").navigationBarTitleDisplayMode(.inline)
    }
}

/// The island's villas by area.
struct VillaList: View {
    var body: some View {
        ScrollView {}.background(Color.roomBackground)
            .navigationTitle("Villas").navigationBarTitleDisplayMode(.inline)
    }
}
