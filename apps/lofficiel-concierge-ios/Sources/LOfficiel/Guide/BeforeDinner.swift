import Foundation

/// A small, time-bounded editorial selection. All times, including the guest’s
/// own adjustment, are wall times on St Barth. No profile or booking dependency.
struct ShoppingGuide: Decodable {
    let area, checked, reviewThrough: String
    let checkHours: [String]
    let shops: [Shop]

    struct Shop: Decodable {
        struct Schedule: Decodable {
            let days: [Int] // Sunday is zero.
            let hours: [[String]]
        }
        let id, intent, name, address, query, edit: String
        let cover: String?
        let source: URL
        let weekly: [Schedule]
        let exceptions: [String: [[String]]]

        func map(in area: String) -> URL? {
            // Search only for the public address. Never include an origin, guest or event.
            var link = URLComponents(string: "https://maps.apple.com/")
            link?.queryItems = [URLQueryItem(name: "q", value: query + ", " + area + ", Saint Barthélemy")]
            return link?.url
        }
    }

    struct Stop {
        let shop: Shop
        let visit, hours: String?
        let seasonal: Bool
    }

    struct Plan {
        let dinner, listed: String
        let times: [String]
        let stops: [Stop]
        var intents: [String] {
            stops.reduce(into: [String]()) { if !$0.contains($1.shop.intent) { $0.append($1.shop.intent) } }
        }
    }

    static let bundled: Self? = {
        guard let url = Bundle.main.url(forResource: "Boutiques", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }()

    func plan(_ event: GuideEvent, now: Date, requested: String? = nil) -> Plan? {
        let p = event.programme, day = event.day
        guard event.place.area == area, p.period == "evening", p.tags.contains("dinner"),
              p.nextDay != true, let listed = p.start, let start = event.start,
              day >= checked, day <= reviewThrough, day >= IslandDay.key(now) else { return nil }

        let calendar = IslandDay.calendar
        let weekday = calendar.component(.weekday, from: start) - 1
        let first = calendar.component(.hour, from: start) * 60 + calendar.component(.minute, from: start)
        let holiday = checkHours.contains(day)
        var times = [String](), selection = [Stop]()
        func clock(_ t: Int) -> String { String(format: "%02d:%02d", t / 60, t % 60) }

        // Half an hour to browse, plus a separate half hour before dinner.
        // Neither interval is a route estimate or a reservation.
        for t in stride(from: first, to: 1440, by: 30) {
            let dinner = clock(t)
            if let end = p.end, end > listed, dinner >= end { break }
            if let pause = p.breakStart, let resume = p.breakEnd, dinner >= pause, dinner < resume { continue }
            guard t >= 60, start.addingTimeInterval(Double(t - first - 60) * 60) >= now else { continue }
            let from = clock(t - 60), until = clock(t - 30)
            let stops: [Stop] = shops.compactMap { shop in
                let special = shop.exceptions[day]
                let hours = special ?? shop.weekly.first { $0.days.contains(weekday) }?.hours
                guard let span = hours?.first(where: { $0.count == 2 && $0[0] <= from && until <= $0[1] }) else { return nil }
                // A missing holiday schedule gives a source to check, never a slot.
                let check = holiday && special == nil
                return Stop(shop: shop, visit: check ? nil : from + "–" + until,
                            hours: check ? nil : span.joined(separator: "–"), seasonal: special != nil)
            }
            if !stops.isEmpty { times.append(dinner) }
            if dinner == (requested ?? listed) { selection = stops }
        }
        // Never assume a later dinner to make a suggestion fit.
        guard !selection.isEmpty else { return nil }
        return Plan(dinner: requested ?? listed, listed: listed, times: times, stops: selection)
    }
}

#if os(iOS)
import SwiftUI

struct BeforeDinner: View {
    let event: GuideEvent
    var body: some View {
        if let guide = ShoppingGuide.bundled {
            DinnerFold(event: event, guide: guide).id(event.id)
        }
    }
}

private struct DinnerFold: View {
    let event: GuideEvent
    let guide: ShoppingGuide
    @Environment(GuideStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expanded = false
    @State private var time: String?
    @State private var choice: ShoppingGuide.Shop?
    @State private var reading: MagazineService.Issue?

    var body: some View {
        if let plan = guide.plan(event, now: store.now, requested: time) {
            VStack(alignment: .leading, spacing: 0) {
                Divider()
                Button {
                    expanded.toggle()
                    if expanded { store.observe(.shop,event) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "bag")
                        Text("Before dinner").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("Boutiques").font(.footnote).foregroundStyle(.secondary)
                        Image(systemName: expanded ? "minus" : "plus")
                    }
                    .frame(minHeight: 54).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("beforeDinner.toggle")
                if expanded { panel(plan).padding(.bottom, 16) }
                Divider()
            }
            .padding(.top, 18)
            .fullScreenCover(item: $reading) { ReaderView(issue:$0,shelf:store.issues).closesOnMove() }
        }
    }

    private func panel(_ plan: ShoppingGuide.Plan) -> some View {
        let choices = plan.intents
        let stop = plan.stops.first { $0.shop.id == choice?.id }
            ?? plan.stops.first { $0.shop.intent == choice?.intent } ?? plan.stops[0]
        let shop = stop.shop
        let options = plan.stops.filter { $0.shop.intent == shop.intent }
        let index = options.firstIndex { $0.shop.id == shop.id } ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            if stop.visit != nil {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plan.dinner == plan.listed ? "Listed start · Island time" : "Your plan · Island time")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("Plan dinner for").font(.subheadline.weight(.semibold))
                    }
                    Spacer()
                    if plan.times.count > 1 {
                        Picker("Plan dinner for, island time", selection: Binding(
                            get: { plan.dinner }, set: { time = $0 })) {
                            ForEach(plan.times, id: \.self) { Text($0) }
                        }.labelsHidden().pickerStyle(.menu).tint(.primary).monospacedDigit()
                            .frame(minHeight: 44).accessibilityIdentifier("beforeDinner.time")
                    } else { Text(plan.dinner).monospacedDigit() }
                }
            }
            if choices.count > 1 {
                let picker = Picker("What to shop for", selection: Binding(
                    get: { shop.intent }, set: { item in choice = plan.stops.first { $0.shop.intent == item }?.shop })) {
                    ForEach(choices, id: \.self) { Text($0) }
                }.accessibilityIdentifier("beforeDinner.intent")
                if typeSize.isAccessibilitySize { picker.pickerStyle(.menu) }
                else { picker.pickerStyle(.segmented) }
            }
            VStack(alignment: .leading, spacing: 2) {
                if let choice, choice.id != shop.id {
                    Text("Your previous stop falls outside this time.").font(.footnote).foregroundStyle(.secondary)
                }
                HStack {
                    Text(shop.name).font(.didot(29, relativeTo: .title2))
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("beforeDinner.shop")
                    Spacer()
                    if options.count > 1 {
                        Button { choice = options[(index + 1) % options.count].shop } label: {
                            HStack(spacing: 4) {
                                Text("\(index + 1) of \(options.count)")
                                Image(systemName: "chevron.right")
                            }.font(.subheadline.weight(.medium)).frame(minWidth: 60, minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Next boutique")
                            .accessibilityValue("\(index + 1) of \(options.count)")
                            .accessibilityIdentifier("beforeDinner.next")
                    }
                }
                Text(shop.address).font(.footnote).foregroundStyle(.secondary)
            }
            Text(shop.edit).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Text(stop.visit.map { "Visit " + $0 + " · 30 min to spare" }
                 ?? "Holiday hours unconfirmed. Check with the boutique first.")
                .font(.footnote.weight(.semibold)).monospacedDigit().accessibilityIdentifier("beforeDinner.visit")
            if let slug = shop.cover,
               let issue = store.issues.first(where: { $0.slug == slug && $0.publisher == "lofficiel_stbarth" }),
               let credit = issue.printed, credit.label == shop.name {
                Button { store.observe(.story,event); reading = issue } label: {
                    Label("On our cover · " + credit.subject, systemImage: "book").frame(minHeight: 44)
                }.font(.subheadline).accessibilityIdentifier("beforeDinner.cover")
            }
            HStack(spacing: 20) {
                Link(stop.seasonal ? "Special hours" : stop.hours == nil ? "Check hours" : "Listed hours",
                     destination: shop.source).frame(minHeight: 44).accessibilityIdentifier("beforeDinner.source")
                if let url = shop.map(in: guide.area) {
                    Link("Map search", destination: url).frame(minHeight: 44).accessibilityIdentifier("beforeDinner.map")
                }
            }.font(.subheadline.weight(.medium)).tint(.primary)
            Text((stop.hours.map { $0 + " · " } ?? "") + "Checked " + IslandDay.label(guide.checked, "d MMM") + ". Stock unconfirmed.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
#endif
