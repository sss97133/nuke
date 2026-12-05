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
    var featured = false

    var body: some View {
        let name = NukeDisplay.joined([NukeDisplay.vehicleName(year: vehicle.year, make: vehicle.make, model: vehicle.model),
                                       vehicle.trim], separator: " ") ?? "Vehicle record"
        let place = NukeDisplay.joined([vehicle.city, vehicle.state], separator: ", ")
        let model = NukeDisplay.vehicleName(year: vehicle.year, make: vehicle.make, model: vehicle.model)
        NukeVehicleCard(size: featured ? .searchRecord : .searchResult,
                        photoURL: featured ? nil : NukeImage.thumb(vehicle.primary_image_url, width: 300),
                        name: featured ? model ?? name : name, year: vehicle.year, make: vehicle.make, model: vehicle.model,
                        detail: featured ? vehicle.trim : place, vehicleId: vehicle.id.uuidString) {
            if featured {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: NukeSpace.sm) { location(place) }.fixedSize()
                    VStack(alignment: .leading, spacing: 2) { location(place) }
                }
                .padding(.top, NukeSpace.xs)
                Label("Open vehicle record", systemImage: "arrow.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, NukeSpace.xs)
            } else {
                location(nil)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NukeDisplay.joined([name, place, evidence], separator: ", ") ?? name)
        .accessibilityHint(featured ? "Opens the vehicle record" : "")
    }

    @ViewBuilder private func location(_ place: String?) -> some View {
        if let place {
            Label(place, systemImage: "mappin")
                .font(.subheadline)
        }
        if let evidence = NukeDisplay.text(evidence) {
            Label(evidence, systemImage: "scope")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }
}

struct NukeSearchRecordFrame<Content: View>: View {
    let vehicle: VehicleHeaderRow
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass

    var body: some View {
        let wide = heightClass == .compact && !typeSize.isAccessibilitySize
        if let photoURL = NukeImage.thumb(vehicle.primary_image_url, width: 1100) {
            if wide {
                let photoWidth: CGFloat = 272
                content()
                    .padding(.leading, photoWidth)
                    .overlay(alignment: .leading) {
                        photoLink(photoURL)
                            .frame(width: photoWidth)
                    }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Color(.secondarySystemFill)
                        .aspectRatio(1.5, contentMode: .fit)
                        .overlay { photoLink(photoURL) }
                        .clipped()
                    content()
                }
            }
        } else {
            content()
        }
    }

    private func photoLink(_ url: URL) -> some View {
        NavigationLink(value: vehicle) {
            NukePhoto(url: url, maxPixel: 1100).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true) // The identity link opens the same record.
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
