import SwiftUI

/// Tonight's tables, read from the restaurants' own booking pages today.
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

/// The yachts around the island today.
struct YachtIndex: View {
    var body: some View {
        ScrollView {}.background(Color.roomBackground)
            .navigationTitle("Yachts").navigationBarTitleDisplayMode(.inline)
    }
}
