import SwiftUI

/// One search hit as a standard list row: thumbnail, year/make/model, trim or body, price and the
/// platform's logo. The row shows what the search door returned for the hit and adds nothing.
struct SearchResultListRow: View {
    let vehicle: VehicleHeaderRow
    let hit: UniversalSearchHit?

    private var meta: UniversalSearchHit.Metadata? { hit?.metadata }

    private var title: String {
        NukeDisplay.joined([vehicle.year.map(String.init), vehicle.make, vehicle.model], separator: " ")
            ?? hit?.title ?? "Vehicle"
    }

    /// Trim, else body style, plus mileage when recorded.
    private var subtitle: String? {
        let miles = meta?.mileage.flatMap { $0 > 0 ? Int($0.rounded()).formatted() + " mi" : nil }
        return NukeDisplay.joined([vehicle.trim ?? meta?.body_style, miles])
    }

    /// The price that fits the listing state: a sale price once sold, else the ask, else an estimate.
    private var price: (amount: String, label: String?)? {
        if meta?.sale_status == "sold", let s = NukeDisplay.money(meta?.sale_price) { return (s, "Sold") }
        if let a = NukeDisplay.money(meta?.asking_price) { return (a, meta?.sale_status == "available" ? "Asking" : nil) }
        if let s = NukeDisplay.money(meta?.sale_price) { return (s, nil) }
        if let v = NukeDisplay.money(meta?.current_value) { return (v, "Est.") }
        return nil
    }

    var body: some View {
        HStack(alignment: .center, spacing: NukeSpace.md) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: NukeSpace.sm) {
                    if let price {
                        if let label = price.label {
                            Text(label).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(price.amount)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    if let source = meta?.source, !source.isEmpty {
                        SourceLogo(source: source)
                            .frame(maxWidth: 72, maxHeight: 16, alignment: .trailing)
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var thumbnail: some View {
        CachedAsyncImage(url: vehicle.primary_image_url.flatMap(URL.init(string:)), maxPixel: 240) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            ZStack {
                Color(.secondarySystemFill)
                Image(systemName: "car.side").foregroundStyle(.tertiary)
            }
        }
        .frame(width: 88, height: 66)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }
}
