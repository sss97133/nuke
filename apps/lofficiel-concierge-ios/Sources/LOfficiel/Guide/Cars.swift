// Cars.swift — the rental cars free for a week, and what the week costs.
//
// v_island_car has one row per car of the agencies that publish their weeks. Their booking pages are read every day, and a
// car nobody read for three days leaves the view, so an old answer is never shown as today's.
//
// A week runs from Saturday to Saturday. The list opens on the week of the guest's own dates when it has any, else on the
// first week with a car to rent, because the agencies close online sales over New Year.

import SwiftUI

struct IslandCar: Codable, Hashable, Identifiable {
    struct Week: Codable, Hashable {
        let from, to: String
        /// free, ask (on request), taken, or closed: the agency has stopped selling that week online.
        let state: String
        /// For the whole week.
        let price: Double?
    }
    let unit_id: String
    let org_id: String?
    let renter, name: String
    /// The agency rents a group and names this model as an example.
    let or_similar, electric, manual: Bool
    let currency: String?
    let weeks: [Week]
    let read_at, booking_url: String?
    var id: String { unit_id }

    func week(_ from:String) -> Week? { weeks.first { $0.from == from } }
    func price(_ from:String) -> String? { week(from).flatMap { Money.text($0.price,currency) } }
    /// "Turbé · or similar · electric"
    var line: String {
        [renter,or_similar ? "or similar" : nil,electric ? "electric" : nil,manual ? "manual gearbox" : nil].compactMap { $0 }.joined(separator:" · ")
    }
    func matches(_ term:String) -> Bool {
        let text = [name,renter,"rental cars hire",electric ? "electric" : ""].joined(separator:" ")
        return term.split(separator:" ").allSatisfy { text.localizedStandardContains(String($0)) }
    }
}

/// The weeks the agencies publish, and which cars each one has.
struct CarBoard {
    let cars: [IslandCar]
    /// The first day of each week, in order.
    let weeks: [String]
    init?(_ cars:[IslandCar],today:String) {
        // The server shows no car that nobody has read for three days, and a copy saved on the phone follows the same rule.
        let cars = cars.filter { LooseDate.parse($0.read_at).map { Date.now.timeIntervalSince($0) < 3 * 86_400 } ?? false }
        // The car is picked up on the first day, so a week that has begun is no longer for hire.
        let weeks = Set(cars.flatMap { $0.weeks.filter { $0.from >= today }.map(\.from) }).sorted()
        guard !weeks.isEmpty else { return nil }
        self.cars = cars; self.weeks = weeks
    }
    /// The lowest price first.
    func cars(_ state:String,_ from:String) -> [IslandCar] {
        cars.compactMap { car in car.week(from).flatMap { $0.state == state ? (car,$0.price ?? .infinity) : nil } }
            .sorted { ($0.1,$0.0.name,$0.0.id) < ($1.1,$1.0.name,$1.0.id) }.map(\.0)
    }
    func free(_ from:String) -> Int { cars.count { $0.week(from)?.state == "free" } }
    /// The week that holds the guest's first night, else the first with a car.
    func opens(for night:String?) -> String {
        night.flatMap { night in weeks.last { $0 <= night }.flatMap { from in IslandDay.shift(from,7) > night ? from : nil } }
            ?? firstFree ?? weeks[0]
    }
    var firstFree: String? { weeks.first { free($0) > 0 } }
    /// The cars a search finds, each with its first free week from the one the list opens on. One that is never free comes last.
    func find(_ term:String,for night:String?) -> [(car:IslandCar,week:IslandCar.Week)] {
        let start = opens(for:night)
        func rank(_ week:IslandCar.Week) -> (Int,String,Double) { (week.state == "free" ? 0 : 1,week.from,week.price ?? .infinity) }
        return cars.filter { $0.matches(term) }.compactMap { car in
            let ahead = car.weeks.filter { $0.from >= start }
            return (ahead.first { $0.state == "free" } ?? ahead.first).map { (car,$0) }
        }.sorted { rank($0.week) == rank($1.week) ? $0.car.id < $1.car.id : rank($0.week) < rank($1.week) }
    }
    static func span(_ from:String) -> String { IslandDay.label(from,"EEE d MMM") + " – " + IslandDay.label(IslandDay.shift(from,7),"EEE d MMM") }
    /// Several cars are as fresh as the one read longest ago.
    static func note(_ cars:[IslandCar]) -> String {
        let read = cars.compactMap { LooseDate.parse($0.read_at) }.min().map { ", read " + IslandVessel.signalTime($0) } ?? ""
        return "From " + (Set(cars.map(\.renter)).count == 1 ? "the agency’s own booking page" : "the agencies’ own booking pages") + read
            + ". A price is for the whole week. The agency confirms both."
    }
}

extension GuideStore {
    var carBoard: CarBoard? { CarBoard(IslandLive.shared.cars,today:today) }
    /// The first night of the stay the guest is planning or looking at. Nil before any is chosen.
    var firstNight: String? {
        if let from = currentStay?.from, from > today { return from }
        return villaStay.arrival > 0 ? villaStay.night : nil
    }
}

struct CarRow: View {
    let car: IslandCar
    var says: String?
    var detail: String?
    var body: some View {
        HStack(alignment:.firstTextBaseline,spacing:14) {
            VStack(alignment:.leading,spacing:3) {
                Text(car.name).font(.body.weight(.semibold)).fixedSize(horizontal:false,vertical:true)
                Text(detail ?? car.line).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading)
            if let says { Text(says).font(.body).monospacedDigit() }
        }.padding(.vertical,11).frame(minHeight:52).contentShape(Rectangle())
    }
}

struct CarList: View {
    @Environment(GuideStore.self) private var store
    @State private var live = IslandLive.shared
    @State private var chosen: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                if let board = store.carBoard {
                    page(board,chosen.flatMap { board.weeks.contains($0) ? $0 : nil } ?? board.opens(for:store.firstNight))
                } else if live.failures["cars"] != nil {
                    Text("The rental cars didn’t load. Check your connection.").padding(.top,18)
                    wayOn("Try again",id:"cars.retry") { Task { await live.refreshCars() } }
                } else if live.fetchedAt["cars"] == nil {
                    ProgressView("Reading the agencies’ weeks…").frame(maxWidth:.infinity).padding(.top,60)
                } else {
                    Text("No agency’s weeks have been read in the last three days.").padding(.top,18).accessibilityIdentifier("cars.none")
                }
            }.padding(.horizontal,Edition.margin).padding(.bottom,24)
        }
        .background(Color.roomBackground)
        .navigationTitle("Rental cars").navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible,for:.navigationBar)
        .task { live.loadSavedCars(); await live.refreshCars() }
    }

    @ViewBuilder private func page(_ board:CarBoard,_ week:String) -> some View {
        let free = board.cars("free",week), ask = board.cars("ask",week), taken = board.cars("taken",week)
        let closed = board.cars("closed",week), shut = Array(Set(closed.map(\.renter))).sorted()
        Text(free.isEmpty ? "No cars free" : free.count == 1 ? "1 car free" : "\(free.count) cars free")
            .font(.didot(34,relativeTo:.largeTitle)).contentTransition(.numericText())
            .padding(.top,18).padding(.bottom,4).accessibilityAddTraits(.isHeader).accessibilityIdentifier("cars.free")
        Text(CarBoard.span(week)).font(.subheadline).foregroundStyle(.secondary).accessibilityIdentifier("cars.week")
        ArrivalBars(counts:board.weeks.map(board.free),nights:1,day:{ board.weeks[$0] },
                    arrival:Binding(get:{ board.weeks.firstIndex(of:week) ?? 0 },set:{ chosen = board.weeks[$0] }),
                    height:84,dated:{ _ in true },said:"First day",noun:"cars",id:"cars.weeks")
            .padding(.vertical,14)
        rows(free,week) { $0.price(week) }
        if !shut.isEmpty {
            Text(shut.formatted(.list(type:.and)) + (shut.count == 1 ? " has" : " have") + " stopped selling this week online. The house can still ask.")
                .fixedSize(horizontal:false,vertical:true).padding(.vertical,14).accessibilityIdentifier("cars.shut")
            if let next = board.firstFree, next > week {
                wayOn("First free week: " + CarBoard.span(next),id:"cars.next") { chosen = next }
            }
        }
        part("On request",ask,week) { $0.price(week) }
        part("Taken that week",taken,week) { car in
            car.weeks.first { $0.from > week && $0.state == "free" }.map { "Free from " + IslandDay.label($0.from,"d MMM") }
        }
        // Each opens its own page, where the house can be asked for that week.
        part("Closed online",closed,week) { _ in nil }
        Text(CarBoard.note(board.cars)).font(.footnote).foregroundStyle(.secondary).padding(.top,18).accessibilityIdentifier("cars.note")
    }

    @ViewBuilder private func part(_ title:String,_ cars:[IslandCar],_ week:String,says:@escaping (IslandCar) -> String?) -> some View {
        if !cars.isEmpty {
            Eyebrow(title + " · \(cars.count)").padding(.top,26).padding(.bottom,8).accessibilityAddTraits(.isHeader)
            rows(cars,week,says:says)
        }
    }
    @ViewBuilder private func rows(_ cars:[IslandCar],_ week:String,says:@escaping (IslandCar) -> String?) -> some View {
        if !cars.isEmpty { Divider() }
        ForEach(cars) { car in
            Button { store.follow(.car(car,week)) } label: { CarRow(car:car,says:says(car)) }
                .buttonStyle(.plain).accessibilityIdentifier("cars.row." + car.id)
            Divider()
        }
    }
}

/// One car: its price for the week, the request, its other weeks, the agency, and the same model elsewhere.
struct CarPage: View {
    let car: IslandCar
    @State var week: String
    @Environment(GuideStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var named = false

    init(car:IslandCar,week:String) { self.car = car; _week = State(initialValue:week) }

    static func says(_ week:IslandCar.Week,_ car:IslandCar) -> String {
        switch week.state {
        case "free": Money.text(week.price,car.currency) ?? "Free"
        case "ask": "On request"
        case "closed": "Closed online"
        default: "Taken"
        }
    }

    var body: some View {
        // A newer answer replaces the copy the page was opened with.
        let car = IslandLive.shared.cars.first { $0.id == self.car.id } ?? self.car
        let weeks = car.weeks.filter { $0.from >= store.today }
        let now = car.week(week)
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                PageHead(title:car.name,line:car.line,id:"car.title",passed:$named).padding(.top,18)
                if let now {
                    Text(now.state == "free" ? (Self.says(now,car) + " for the week") : Self.says(now,car))
                        .font(.title3.weight(.semibold)).monospacedDigit().contentTransition(.numericText()).padding(.top,14).accessibilityIdentifier("car.price")
                    Text(CarBoard.span(week)).font(.subheadline).foregroundStyle(.secondary).padding(.top,2).accessibilityIdentifier("car.week")
                }
                RequestControl(kind:"car",subject:car.name + ", " + car.renter,unitKey:car.id,
                               context:["unit_kind":"car","name":car.name,"renter":car.renter,"from":week,"days":"7",
                                        "guide_key":car.id + "/" + week])   // each week is a request of its own
                    .id(week).padding(.top,18)
                if let link = car.booking_url.flatMap(URL.init(string:)) {
                    wayOn("Book on " + car.renter + "’s own page",id:"car.book") { openURL(link) }.padding(.top,6)
                }
                if let agency = store.directory.first(where:{ $0.org_id != nil && $0.org_id == car.org_id }) {
                    wayOn(agency.title,id:"car.agency") { store.follow(.place(agency)) }
                }
                Eyebrow("Week by week").padding(.top,22).padding(.bottom,8).accessibilityAddTraits(.isHeader)
                Divider()
                ForEach(weeks,id:\.from) { one in
                    Button { week = one.from; Haptics.detent() } label: {
                        HStack {
                            Text(CarBoard.span(one.from))
                            Spacer()
                            Text(Self.says(one,car)).monospacedDigit().foregroundStyle(one.state == "free" ? Color.roomInk : .secondary)
                        }.font(one.from == week ? .body.weight(.semibold) : .body).frame(minHeight:46).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(one.from == week ? .isSelected : []).accessibilityIdentifier("car.week." + one.from)
                    Divider()
                }
                let same = IslandLive.shared.cars.filter { $0.name == car.name && $0.id != car.id && $0.week(week) != nil }
                if !same.isEmpty {
                    Eyebrow("The same model elsewhere").padding(.top,26).padding(.bottom,8).accessibilityAddTraits(.isHeader)
                    Divider()
                    ForEach(same) { other in
                        Button { store.follow(.car(other,week)) } label: { CarRow(car:other,says:other.week(week).map { Self.says($0,other) }) }
                            .buttonStyle(.plain).accessibilityIdentifier("car.same." + other.id)
                        Divider()
                    }
                }
                Text(CarBoard.note([car])).font(.footnote).foregroundStyle(.secondary).padding(.top,18)
            }.padding(.horizontal,Edition.margin).padding(.bottom,24)
        }
        .background(Color.roomBackground)
        .pageBar(car.name,named:named)
        .toolbarVisibility(.visible,for:.navigationBar)
    }
}
