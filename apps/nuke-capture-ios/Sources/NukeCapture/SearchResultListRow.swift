import SwiftUI

/// One search hit as the app's own vehicle row (`NukeVehicleCard` .row): a 4:3 thumbnail, the year and make's
/// wordmark over the model, trim or body and miles, a labelled price, then where it is and the platform's logo.
/// What the search door returned for the hit and nothing else; a field it did not return is left out.
struct SearchResultListRow: View {
    let vehicle: VehicleHeaderRow
    let hit: UniversalSearchHit?

    private var meta: UniversalSearchHit.Metadata? { hit?.metadata }
    private var model: String? { SearchRowText.model(vehicle.model, make: vehicle.make) }

    private var name: String {
        NukeDisplay.vehicleName(year: vehicle.year, make: vehicle.make, model: model) ?? hit?.title ?? "Vehicle"
    }

    /// Trim, else body style, plus mileage when recorded.
    private var detail: String? {
        let miles = meta?.mileage.flatMap { $0 > 0 ? Int($0.rounded()).formatted() + " mi" : nil }
        return NukeDisplay.joined([vehicle.trim ?? meta?.body_style, miles])
    }

    /// The price that fits the listing state: a sale price once sold, else the ask, else an estimate.
    private var price: NukeCardPrice? {
        let status = meta?.sale_status
        if status == "sold", let p = NukeCardPrice("Sold", meta?.sale_price) { return p }
        if status != "sold", status != "ended", let p = NukeCardPrice("Asking", meta?.asking_price) { return p }
        if status == nil, let p = NukeCardPrice("Price", meta?.sale_price) { return p }
        if status != "sold", let p = NukeCardPrice("Est.", meta?.current_value) { return p }
        return nil
    }

    private var place: String? {
        NukeDisplay.text(meta?.location) ?? NukeDisplay.joined([meta?.city, meta?.state], separator: ", ")
    }

    private var isLive: Bool { meta?.auction_status == "live" || meta?.auction_status == "active" }

    var body: some View {
        NukeVehicleCard(size: .row, photoURL: NukeImage.thumb(vehicle.primary_image_url, width: 300), maxPixel: 300,
                        name: name, year: vehicle.year, make: vehicle.make, model: model,
                        detail: detail, price: price, vehicleId: vehicle.id.uuidString) {
            HStack(spacing: NukeSpace.sm) {
                if isLive { Text("Live auction").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor) }
                if let place { Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
                sourceMark
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var sourceMark: some View {
        if let label = SearchRowText.sourceName(meta?.source) {
            if let url = VehicleFirstScreen.sourceMarkURL(label: label) {
                NukeSourceLogo(url: url, name: label, height: 14, plainFallback: true)
                    .frame(maxWidth: 84, alignment: .trailing)
            } else {
                Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}
