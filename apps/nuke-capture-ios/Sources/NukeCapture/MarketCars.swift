// MarketCars.swift — the cars behind the day's squares. Slide along the squares and the row of cars follows; slide the
// row and the squares show where in the day it is. market_day_cars() gives the lots and letters of market_day_read().
import SwiftUI
import Supabase

struct MarketCars: Decodable, Equatable {
    struct Car: Decodable, Identifiable, Equatable {
        let id: UUID
        let ends: Date
        let result: MarketDay.Lot.Result
        let vehicle: UUID
        let year: Int?
        let make, model, title, image: String?
        let price: Double?
        let currency: String

        private enum Key: String, CodingKey { case lot, ends, code, id, year, make, model, title, image, price, currency }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            guard let ends = ProfileClock.date(try c.decode(String.self, forKey: .ends)),
                  let result = MarketDay.Lot.Result(rawValue: try c.decode(String.self, forKey: .code)) else {
                throw URLError(.cannotParseResponse)
            }
            id = try c.decode(UUID.self, forKey: .lot)
            vehicle = try c.decode(UUID.self, forKey: .id)
            self.ends = ends
            self.result = result
            year = try c.decodeIfPresent(Int.self, forKey: .year)
            make = try c.decodeIfPresent(String.self, forKey: .make)
            model = try c.decodeIfPresent(String.self, forKey: .model)
            title = try c.decodeIfPresent(String.self, forKey: .title)
            image = try c.decodeIfPresent(String.self, forKey: .image)
            price = try c.decodeIfPresent(Double.self, forKey: .price).flatMap { $0.isFinite && $0 > 0 && $0 < 10_000_000_000 ? $0 : nil }
            currency = LiveMoney.verifiedCode(try c.decodeIfPresent(String.self, forKey: .currency))
        }

        var open: Bool { result == .open || result == .openNoReserve }
        var sold: Bool { result == .met || result == .noReserve }
        var name: String { NukeDisplay.vehicleName(year: year, make: make, model: model.flatMap { make == nil ? nil : $0 }) ?? title ?? "Auction lot" }
        var link: VehicleHeaderRow {
            VehicleHeaderRow(id: vehicle, year: year, make: make, model: model, trim: nil, primary_image_url: image, city: nil, state: nil)
        }
    }

    let day: String
    /// By closing time.
    let cars: [Car]

    private enum Key: String, CodingKey { case v, day, cars }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        guard try c.decode(Int.self, forKey: .v) == 1 else { throw URLError(.cannotParseResponse) }
        day = try c.decode(String.self, forKey: .day)
        cars = try c.decode(LossyArray<Car>.self, forKey: .cars).elements.sorted { $0.ends == $1.ends ? $0.id.uuidString < $1.id.uuidString : $0.ends < $1.ends }
    }

    static func fetch(_ day: String?) async throws -> Self {
        let res = try await SupabaseService.client.rpc("market_day_cars", params: day.map { ["p_day": $0] } ?? [:]).execute()
        return try JSONDecoder().decode(Self.self, from: res.data)
    }

    /// The highest prices first, sales before bids. Prices compare in the currency most of the day's cars are in.
    var byPrice: [Car] {
        let common = Dictionary(grouping: cars.filter { $0.price != nil }, by: \.currency).max { $0.value.count < $1.value.count }?.key
        func rank(_ car: Car) -> (Int, Int, Double) { (car.sold ? 1 : 0, car.currency == common ? 1 : 0, car.price ?? 0) }
        return cars.enumerated().sorted { a, b in
            let x = rank(a.element), y = rank(b.element)
            return x == y ? a.offset < b.offset : x > y
        }.map(\.element)
    }

    /// Where the row stands until somebody moves it: at the next car to close, and after the last close at the highest sale.
    func rest(_ now: Date) -> Car? { cars.first { $0.open && $0.ends > now } ?? byPrice.first }

    /// The first car of a stretch of the day, else the next one after it.
    func car(from time: Date) -> Car? { cars.first { $0.ends >= time } ?? cars.last }
}

/// Cars as cards in a row that slides sideways. Today's stand in closing order, as the squares above them do.
struct MarketCarRow: View {
    let cars: [MarketCars.Car]
    let finish: FinishBoard?
    @Binding var card: UUID?
    /// A hand moved the row to this car.
    var slid: (MarketCars.Car) -> Void = { _ in }
    @State private var byHand = false
    @ScaledMetric(relativeTo: .subheadline) private var scale: CGFloat = 1

    /// The page's own margin: the row runs to the screen's edges.
    static let margin: CGFloat = 16
    /// The row's place while its cars are read, so nothing moves under a tap.
    static var space: some View {
        HStack(spacing: 12) {
            ForEach(0..<3, id: \.self) { _ in MarketCarCard(car: nil).frame(width: 184) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        .padding(.trailing, -margin).clipped().accessibilityHidden(true)
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(cars) { car in
                    NavigationLink(value: car.link) { MarketCarCard(car: car, finish: finish).frame(width: 184 * min(scale, 1.6)) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("market.car." + car.id.uuidString.lowercased())
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, Self.margin, for: .scrollContent)
        .scrollPosition(id: $card, anchor: .leading)
        .onScrollPhaseChange { _, phase in byHand = phase == .interacting || phase == .decelerating }
        .onChange(of: card) { _, id in
            if byHand, let car = cars.first(where: { $0.id == id }) { slid(car) }
        }
        .padding(.horizontal, -Self.margin)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("market.cars")
    }
}

private struct MarketCarCard: View {
    /// Nil draws the card's place while the cars are read.
    let car: MarketCars.Car?
    var finish: FinishBoard?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var marks

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Color(uiColor: .secondarySystemFill)
                .aspectRatio(1.5, contentMode: .fit)
                .overlay {
                    CachedAsyncImage(url: NukeImage.thumb(car?.image, width: 600), maxPixel: 640) { photo in
                        photo.resizable().scaledToFill()
                    } placeholder: {
                        if let car, car.image == nil, let make = car.make {
                            MakeIdentityView(make: make, year: car.year, height: 22, maxWidth: 110).markGroundFollowsScheme()
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .padding(.bottom, 3)
            Text(car?.name ?? "").font(.subheadline.weight(.semibold)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            TimelineView(ExploreClockSchedule(ends: car?.ends)) { clock in
                let now = ServerClock.now(clock.date)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        if let car {
                            Canvas { context, size in MarketSquares.draw(car.result, in: CGRect(origin: .zero, size: size), context, marks: marks) }
                                .frame(width: 9, height: 9)
                        }
                        Text(car.map(Self.money) ?? " ").layoutPriority(1)
                        if let reach = car.flatMap({ estimate($0, now) }) {
                            Text("est. " + reach).foregroundStyle(.secondary).minimumScaleFactor(0.8)
                        }
                    }
                    .font(.subheadline.monospacedDigit()).lineLimit(1)
                    Text(car.map { $0.open ? LiveBoardView.countdown($0.ends, now: now) : $0.ends.formatted(date: .omitted, time: .shortened) } ?? " ")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private static func money(_ car: MarketCars.Car) -> String {
        guard let price = car.price else { return car.open ? "No bid yet" : car.sold ? "Sold" : "Not sold" }
        let text = LiveMoney.text(price, currency: car.currency)
        return car.open ? text : (car.sold ? "Sold " : "Bid to ") + text
    }

    /// What an open car should reach. Shown only while it was made at the bid beside it.
    private func estimate(_ car: MarketCars.Car, _ now: Date) -> String? {
        guard car.open, car.currency == "USD" else { return nil }
        return finish?.currentEstimate(for: car.vehicle.uuidString.lowercased(), bid: car.price, now: now)
            .map { LiveBoardView.bidNumber($0.estimate, compact: true) }
    }
}
