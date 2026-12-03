import SwiftUI

private enum SearchResultDensity: String {
    case standard, compact

    static let preferenceKey = "exploreSearchResultDensity"
    var title: String { self == .standard ? "Standard" : "Compact" }
}

private extension EnvironmentValues {
    @Entry var searchResultDensity: SearchResultDensity = .standard
}

/// Lives next to the result count, so density can be changed without a gesture.
struct ExploreSearchDensityControl: View {
    @AppStorage(SearchResultDensity.preferenceKey) private var density: SearchResultDensity = .standard

    var body: some View {
        Button {
            density = density == .standard ? .compact : .standard
        } label: {
            Label("Card density", systemImage: density == .compact ? "square.grid.3x3" : "square.grid.2x2")
                .labelStyle(.iconOnly)
                .frame(minWidth: NukeSize.minTap, minHeight: NukeSize.minTap)
        }
        .buttonStyle(.glass)
        .accessibilityIdentifier("explore.search.density")
        .accessibilityLabel("Card density")
        .accessibilityHint(density == .standard ? "Show compact cards" : "Show standard cards")
        .accessibilityValue(density.title)
    }
}

struct ExploreSearchResultGrid<Content: View>: View {
    @AppStorage(SearchResultDensity.preferenceKey) private var density: SearchResultDensity = .standard
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: () -> Content

    private var columns: [GridItem] {
        if typeSize.isAccessibilitySize { return [GridItem(.flexible())] }
        let minWidth: CGFloat = density == .compact ? (typeSize >= .xxLarge ? 230 : 168) : 280
        return [GridItem(.adaptive(minimum: minWidth), spacing: NukeSpace.sm, alignment: .topLeading)]
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading,
                  spacing: density == .compact ? NukeSpace.xs : NukeSpace.sm, content: content)
            .environment(\.searchResultDensity, density)
            .simultaneousGesture(MagnifyGesture().onEnded { value in
                if value.magnification <= 0.8 { density = .compact }
                if value.magnification >= 1.25 { density = .standard }
            })
    }
}

/// Adapts either a global vehicle hit or a recorded area match to the shared card.
struct ExploreSearchResultCard: View {
    let vehicle: VehicleHeaderRow
    var evidence: String? = nil

    var body: some View {
        let name = NukeDisplay.joined([NukeDisplay.vehicleName(year: vehicle.year, make: vehicle.make, model: vehicle.model),
                                       vehicle.trim], separator: " ") ?? "Vehicle record"
        let place = NukeDisplay.joined([vehicle.city, vehicle.state], separator: ", ")
        NukeVehicleCard(size: .searchResult, photoURL: NukeImage.thumb(vehicle.primary_image_url, width: 300),
                        name: name, year: vehicle.year, make: vehicle.make, detail: place) {
            if let evidence = NukeDisplay.text(evidence) {
                Label(evidence, systemImage: "scope")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NukeDisplay.joined([name, place, evidence], separator: ", ") ?? name)
    }
}

/// The title and lettering come from NukeVehicleCard. The search thumbnail only reads
/// the supplied photo, so scrolling results does not fetch motion or foil recipes.
struct NukeSearchResultFrame<Content: View>: View {
    let photoURL: URL?
    let maxPixel: CGFloat
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.searchResultDensity) private var density

    var body: some View {
        let compact = density == .compact
        let gap = compact ? NukeSpace.xs : NukeSpace.md
        let layout = typeSize >= .xxxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: compact ? NukeSpace.xs : NukeSpace.sm))
            : AnyLayout(HStackLayout(alignment: .center, spacing: gap))

        layout {
            if let photoURL {
                NukePhoto(url: photoURL, maxPixel: maxPixel)
                    .frame(width: compact ? 40 : 76, height: compact ? 34 : 62)
                    .clipShape(RoundedRectangle(cornerRadius: NukeRadius.small))
                    .accessibilityHidden(true)
            }
            content()
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(compact ? NukeSpace.sm : NukeSpace.md)
        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: NukeRadius.card))
        .overlay {
            RoundedRectangle(cornerRadius: NukeRadius.card)
                .strokeBorder(.quaternary, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
    }
}
