import Charts
import SwiftUI

/// The chart and the record list share the same bounded slice of the loaded family.
/// Hit test the plotted coordinates, including the log scale, not a linear dollar distance.
struct FamilySaleDots: View {
    typealias Sale = FamilySalesData.Sale
    let sales: [Sale]
    let color: (String?) -> Color
    let onSelectVehicle: ((UUID) -> Void)?
    @State private var selection: Selection?

    struct Selection: Identifiable {
        let id = UUID()
        let rows: [Sale]
        let nearby: Bool
    }

    static func nearby(_ rows: [Sale], tap: CGPoint, position: (Sale) -> CGPoint?) -> [Sale] {
        rows.compactMap { sale -> (Sale, CGFloat)? in
            guard let point = position(sale) else { return nil }
            let distance = hypot(point.x - tap.x, point.y - tap.y)
            return distance <= 22 ? (sale, distance) : nil
        }.sorted {
            if $0.1 == $1.1 { return $0.0.id < $1.0.id }
            return $0.1 < $1.1
        }.map(\.0)
    }

    @ViewBuilder private func saleRow(_ sale: Sale) -> some View {
        let label = VStack(alignment: .leading, spacing: 4) {
            Text(sale.usd, format: .currency(code: "USD").precision(.fractionLength(0)))
                .font(.headline.monospacedDigit())
            Text(sale.displayModel)
            Text([MarketLineText.day(sale.sale_date, withYear: true), sale.source.map { "Source · \($0)" }].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(.secondary).font(.footnote)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        if let onSelectVehicle, let id = UUID(uuidString: sale.vehicle_id) {
            Button {
                selection = nil
                onSelectVehicle(id)
            } label: { label }
        } else {
            NavigationLink {
                VehicleDetailView(vehicleId: sale.vehicle_id, embedInNavigationStack: false)
            } label: { label }
        }
    }

    private func plot(_ plotted: [Sale]) -> some View {
        Chart(plotted) { s in
            PointMark(x: .value("Date", s.day), y: .value("Price", s.usd))
                .symbolSize(18)
                .foregroundStyle(color(s.source).opacity(0.65))
        }
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
        .chartYScale(type: .log)
        .frame(height: 180)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let anchor = proxy.plotFrame else { return }
                        let frame = geo[anchor]
                        guard frame.insetBy(dx: -8, dy: -8).contains(location) else { return }
                        let local = CGPoint(x: location.x - frame.minX, y: location.y - frame.minY)
                        let matches = Self.nearby(plotted, tap: local) { sale in
                            guard let x = proxy.position(forX: sale.day), let y = proxy.position(forY: sale.usd)
                            else { return nil }
                            return CGPoint(x: x, y: y)
                        }
                        if !matches.isEmpty { selection = Selection(rows: matches, nearby: true) }
                    }
            }
        }
        .accessibilityLabel("Recorded family prices. Use the sale list to inspect individual vehicles.")
    }

    private func choices(_ pick: Selection) -> some View {
        NavigationStack {
            List(pick.rows) { sale in saleRow(sale) }
                .navigationTitle(pick.nearby ? "Closest points" : "Matching sales")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { selection = nil } }
        }
    }

    var body: some View {
        plot(Array(sales.prefix(600)))
        Button {
            selection = Selection(rows: sales, nearby: false)
        } label: {
            Label("Browse \(sales.count.formatted()) matching sales", systemImage: "list.bullet")
                .frame(minHeight: 44)
        }
        .accessibilityIdentifier("market.family.sales")
        .sheet(item: $selection) { choices($0) }
    }
}
