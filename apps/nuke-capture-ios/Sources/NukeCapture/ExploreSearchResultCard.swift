import SwiftUI

/// Search passes the vehicle record and, for an area match, the reason it appeared.
/// The enclosing navigation link opens that exact vehicle.
struct ExploreSearchResultCard: View {
    let vehicle: VehicleHeaderRow
    var evidence: String? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var markHeight: CGFloat = 15

    private var modelAndTrim: String? {
        NukeDisplay.joined([vehicle.model, vehicle.trim], separator: " ")
    }

    private var place: String? {
        NukeDisplay.joined([vehicle.city, vehicle.state], separator: ", ")
    }

    var body: some View {
        let layout = typeSize >= .xxxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: NukeSpace.sm))
            : AnyLayout(HStackLayout(alignment: .center, spacing: NukeSpace.md))

        layout {
            if let url = NukeImage.thumb(vehicle.primary_image_url, width: 300) {
                NukeFoilPhoto(url: url, maxPixel: 300, vehicleId: vehicle.id.uuidString, moves: false)
                    .frame(width: 76, height: 62)
                    .clipShape(RoundedRectangle(cornerRadius: NukeRadius.small))
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: NukeSpace.xs) {
                if vehicle.year != nil || NukeDisplay.text(vehicle.make) != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: NukeSpace.sm) { identity }
                        VStack(alignment: .leading, spacing: NukeSpace.xs) { identity }
                    }
                }
                if let modelAndTrim {
                    Text(modelAndTrim).font(.headline)
                } else if vehicle.year == nil && NukeDisplay.text(vehicle.make) == nil {
                    Text("Vehicle record").font(.headline)
                }
                if let place {
                    Text(place).font(.subheadline).foregroundStyle(.secondary)
                }
                if let evidence = NukeDisplay.text(evidence) {
                    Label(evidence, systemImage: "scope")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(NukeSpace.md)
        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: NukeRadius.card))
        .overlay {
            RoundedRectangle(cornerRadius: NukeRadius.card)
                .strokeBorder(.quaternary, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NukeDisplay.joined([
            NukeDisplay.joined([NukeDisplay.vehicleName(year: vehicle.year, make: vehicle.make, model: vehicle.model),
                                vehicle.trim], separator: " ") ?? "Vehicle record",
            place, evidence
        ], separator: ", ") ?? "Vehicle record")
    }

    @ViewBuilder private var identity: some View {
        if let year = vehicle.year {
            Text(String(year))
                .font(.caption.weight(.semibold).monospacedDigit())
                .fixedSize()
        }
        if let make = NukeDisplay.text(vehicle.make) {
            MakeIdentityView(make: make, height: markHeight, maxWidth: 112)
                .font(.subheadline.weight(.medium))
        }
    }
}
