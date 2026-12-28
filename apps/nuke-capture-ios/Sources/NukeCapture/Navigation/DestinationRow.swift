import SwiftUI

/// Parallel choices near the top of Garage and Photos. Large text gets full rows.
struct DestinationRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var type
    @ViewBuilder var content: () -> Content

    var body: some View {
        let layout = type <= .xxLarge ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(alignment: .leading))
        layout { content() }
            .listRowInsets(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
    }
}

struct DestinationButton: View {
    let title: String
    let icon: String
    let id: String
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    init(_ title: String, icon: String, id: String, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.id = id
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            if type <= .xxLarge {
                VStack(spacing: 6) {
                    Image(systemName: icon).font(.body)
                    Text(title).font(.caption.weight(.medium))
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(Rectangle())
            } else {
                Label(title, systemImage: icon)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}
