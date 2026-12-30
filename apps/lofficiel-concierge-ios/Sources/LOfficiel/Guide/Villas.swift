// Villas.swift — which villas are free for a stay, and until when.
//
// v_island_villa_nights gives each villa on the map a letter for each of the next 60 nights. Everything
// here is counted from those letters: a stay is free when every one of its nights is. The database calls a
// night free only when a calendar that is read daily and kept up says so; the rest are left out and counted.

import SwiftUI

/// f free, t taken, c closed or not on sale, u no calendar we can go by covers the night.
struct VillaNights: Decodable, Equatable {
    let unit_id: String
    let nights: String
    let nights_from: String
    let read_at: String?
}

/// What a list row shows of a villa beside its pin.
struct VillaFace: Decodable, Equatable {
    let unit_id: String
    let guests: Int?
    let photo_thumb: String?
}

/// The villas on the map with their nights lined up from today.
struct VillaCalendar: Equatable {
    struct Villa: Identifiable, Equatable {
        let pin: IslandPin
        let letters: [UInt8]
        /// How many nights in a row it is free, counted from each night.
        let runs: [Int]
        var id: String { pin.id }
        var known: Bool { letters.contains { $0 != UInt8(ascii:"u") } }
    }
    let start: String
    let villas: [Villa]
    let readAt: Date?

    init(pins: [IslandPin], rows: [VillaNights], today: String) {
        start = today
        let byID = Dictionary(pins.filter { $0.kind == .villa }.map { ($0.id,$0) },uniquingKeysWith:{ a,_ in a })
        villas = rows.compactMap { row in
            // A saved copy starts on the day it was read, so its first letters can be nights that have passed.
            guard let pin = byID[row.unit_id], let from = IslandDay.date(row.nights_from), let day = IslandDay.date(today),
                  let passed = IslandDay.calendar.dateComponents([.day],from:from,to:day).day, passed >= 0 else { return nil }
            let letters = Array(row.nights.utf8.dropFirst(passed))
            var runs = letters.map { _ in 0 }
            for i in letters.indices.reversed() where letters[i] == UInt8(ascii:"f") {
                runs[i] = 1 + (i + 1 < letters.count ? runs[i + 1] : 0)
            }
            return Villa(pin:pin,letters:letters,runs:runs)
        }
        readAt = rows.compactMap { LooseDate.parse($0.read_at) }.max()
    }

    var length: Int { villas.map(\.letters.count).max() ?? 0 }
    func day(_ night:Int) -> String { IslandDay.shift(start,night) }
    static func free(_ villa:Villa,from night:Int,for nights:Int) -> Bool {
        villa.runs.indices.contains(night) && villa.runs[night] >= nights
    }
}

extension IslandLive {
    /// Tonight's free villas, for the row on Explore the island.
    func villasFree(on today:String) -> Int {
        VillaCalendar(pins:pins,rows:villaNights,today:today).villas.count { VillaCalendar.free($0,from:0,for:1) }
    }
}

/// How many villas are free for the whole stay from each arrival day. Slide along it or tap to choose the day.
struct ArrivalBars: View {
    let counts: [Int]
    let nights: Int
    let day: (Int) -> String
    @Binding var arrival: Int

    private var most: Int { max(1,counts.max() ?? 1) }
    private func pick(_ x:CGFloat,_ width:CGFloat) {
        let i = min(max(0,Int(x / (width / CGFloat(max(1,counts.count + nights - 1))))),counts.count - 1)
        if i != arrival && i >= 0 { arrival = i; Haptics.detent() }
    }

    var body: some View {
        // The nights of the last stay follow the last arrival, so the line under it runs to the end of the stay.
        let slots = counts.count + nights - 1
        Canvas { context,size in
            let unit = size.width / CGFloat(max(1,slots)), floor = size.height - 24
            for i in counts.indices {
                let height = max(1.5,(floor - 4) * CGFloat(counts[i]) / CGFloat(most))
                context.fill(Path(roundedRect:CGRect(x:CGFloat(i) * unit,y:floor - height,width:unit * 0.78,height:height),cornerRadius:min(1.5,unit * 0.2)),
                             with:.color(i == arrival ? .roomRed : .roomInk.opacity(0.22)))
            }
            context.fill(Path(CGRect(x:CGFloat(arrival) * unit,y:floor + 2,width:CGFloat(nights) * unit - unit * 0.22,height:2.5)),with:.color(.roomRed))
            var clear: CGFloat = 0
            for i in 0..<slots {
                let key = day(i), x = CGFloat(i) * unit
                guard key.hasSuffix("-01") || key.hasSuffix("-15"), x >= clear else { continue }
                let label = context.resolve(Text(IslandDay.label(key,"d MMM")).font(.caption2).foregroundStyle(.secondary))
                let width = label.measure(in:size).width
                context.draw(label,at:CGPoint(x:min(x,size.width - width),y:floor + 8),anchor:.topLeading)
                clear = x + width + 8
            }
        }
        .frame(height:104)
        .overlay {
            GeometryReader { box in
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { pick($0.x,box.size.width) }
                    .gesture(DragGesture(minimumDistance:12).onChanged { pick($0.location.x,box.size.width) })
            }
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Arrival day")
        .accessibilityValue(counts.indices.contains(arrival) ? IslandDay.label(day(arrival),"EEEE d MMMM") + ", \(counts[arrival]) villas free" : "")
        .accessibilityAdjustableAction { move in
            let next = arrival + (move == .increment ? 1 : -1)
            if counts.indices.contains(next) { arrival = next }
        }
        .accessibilityIdentifier("villas.arrival")
    }
}

/// A villa with its picture, its size and one line about it: the free list and a search draw the same row.
struct VillaRow: View {
    let pin: IslandPin
    let line: String
    @State private var live = IslandLive.shared
    var body: some View {
        let face = live.villaFaces[pin.id], model = live.villaModels.first { $0.id == pin.id }
        HStack(spacing:12) {
            FaceRow(photo:face?.photo_thumb.flatMap(URL.init(string:)) ?? model?.previewURL,glyph:"house",title:pin.name,turns:model != nil,
                    lines:[[pin.bedrooms.map { $0 == 1 ? "1 bedroom" : "\($0) bedrooms" },face?.guests.map { "sleeps \($0)" }]
                            .compactMap { $0 }.joined(separator:" · "),line])
            Spacer(minLength:0)
            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical,9).contentShape(Rectangle())
    }
}

/// The villas free for a stay, by area, each with its picture and the day it is next taken. Those with a picture come first.
struct VillaList: View {
    @Environment(GuideStore.self) private var store
    @State private var live = IslandLive.shared
    @State private var calendar: VillaCalendar?
    @State private var arrival = 0
    @State private var nights = 1
    @State private var rooms = 0
    @State private var area = ""
    @State private var opened: IslandPin?
    @State private var started = false
    private static let stays = [1,3,7,10,14]

    private struct Shelf: Identifiable { let id: String; let villas: [VillaCalendar.Villa] }
    private func fits(_ villa:VillaCalendar.Villa) -> Bool {
        (rooms == 0 || (villa.pin.bedrooms ?? 0) >= rooms) && (area.isEmpty || villa.pin.area == area)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                if let calendar, calendar.length > nights {
                    page(calendar)
                } else if live.failures["villa_nights"] != nil {
                    Text("The villas’ calendars didn’t load. Check your connection.").padding(.top,18)
                    Button("Try again") { Task { await live.refreshVillaNights() } }
                        .font(.subheadline.weight(.medium)).frame(minHeight:48).accessibilityIdentifier("villas.retry")
                } else {
                    ProgressView("Reading the calendars…").frame(maxWidth:.infinity).padding(.top,60)
                }
            }.padding(.horizontal,Edition.margin).padding(.bottom,24)
        }
        .background(Color.roomBackground)
        .navigationTitle("Villas").navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible,for:.navigationBar)
        .toolbar { ToolbarItem(placement:.topBarTrailing) { filter } }
        .sheet(item:$opened) { pin in
            UnitDossier(pin:pin,onShowOnMap:{ chosen in
                opened = nil; store.directoryPin = chosen; store.returnTo(.map)
            },night:calendar?.day(arrival))
        }
        .task {
            if live.pins.isEmpty { live.loadCached() }
            line()
            async let pins: Void = live.refreshPins()
            async let calendars: Void = live.refreshVillaNights()
            async let models: Void = live.refreshVillaModels()
            _ = await (pins,calendars,models)
        }
        .onChange(of:live.villaNights,line)
        .onChange(of:live.pins,line)
        .onChange(of:store.today,line)
    }

    /// Lines the letters up with the pins. The stay already in the guest's plan comes first.
    private func line() {
        let next = VillaCalendar(pins:live.pins,rows:live.villaNights,today:IslandDay.key(.now))
        guard !next.villas.isEmpty else { return }
        calendar = next
        guard !started else { return }
        started = true
        if let stay = store.currentStay, let from = IslandDay.date(stay.from), let to = IslandDay.date(stay.through),
           let today = IslandDay.date(next.start) {
            let away = IslandDay.calendar.dateComponents([.day],from:today,to:from).day ?? 0
            let length = IslandDay.calendar.dateComponents([.day],from:from,to:to).day ?? 0
            nights = Self.stays.last { $0 <= max(1,length) } ?? 1
            arrival = min(max(0,away),max(0,next.length - nights))
        }
    }

    @ViewBuilder private func page(_ calendar:VillaCalendar) -> some View {
        let fitting = calendar.villas.filter(fits)
        let counts = (0...(calendar.length - nights)).map { i in fitting.count { VillaCalendar.free($0,from:i,for:nights) } }
        let from = min(arrival,counts.count - 1)
        let free = fitting.filter { VillaCalendar.free($0,from:from,for:nights) }
        let unknown = fitting.count { !$0.known }

        Text(free.isEmpty ? "No villas free" : free.count == 1 ? "1 villa free" : "\(free.count) villas free").font(.didot(34,relativeTo:.largeTitle)).contentTransition(.numericText())
            .padding(.top,18).padding(.bottom,4).accessibilityAddTraits(.isHeader).accessibilityIdentifier("villas.free")
        Text(stay(calendar,from)).font(.subheadline).foregroundStyle(.secondary).accessibilityIdentifier("villas.stay")
        ArrivalBars(counts:counts,nights:nights,day:calendar.day,arrival:Binding(get:{ from },set:{ arrival = $0 })).padding(.top,14)
        Picker("Nights",selection:$nights) {
            ForEach(Self.stays,id:\.self) { Text($0 == 1 ? "1 night" : "\($0)").tag($0) }
        }.pickerStyle(.segmented).padding(.vertical,14).accessibilityIdentifier("villas.nights")
        ForEach(shelves(free)) { shelf in
            Eyebrow(shelf.id + " · \(shelf.villas.count)").padding(.top,22).padding(.bottom,8).accessibilityAddTraits(.isHeader)
            Divider()
            ForEach(shelf.villas) { villa in
                Button { opened = villa.pin } label: { row(villa,calendar,from) }
                    .buttonStyle(.plain).accessibilityIdentifier("villas.row." + villa.id)
                Divider()
            }
        }
        if free.isEmpty {
            Text(nights == 1 ? "Try another night." : "Try another arrival day or a shorter stay.")
                .foregroundStyle(.secondary).padding(.top,18)
        }
        Text(note(calendar,unknown)).font(.footnote).foregroundStyle(.secondary).padding(.top,18).accessibilityIdentifier("villas.note")
    }

    private func stay(_ calendar:VillaCalendar,_ from:Int) -> String {
        let out = calendar.day(from + nights)
        let filters = [rooms == 0 ? nil : "\(rooms) bedrooms or more",area.isEmpty ? nil : area].compactMap { $0 }
        let first = IslandDay.label(calendar.day(from),"EEE d MMM")
        let when = nights > 1 ? first + " – " + IslandDay.label(out,"EEE d MMM") : from == 0 ? "Tonight, " + first : "The night of " + first
        return ([when] + filters).joined(separator:" · ")
    }

    private func note(_ calendar:VillaCalendar,_ unknown:Int) -> String {
        let read = calendar.readAt.map { "From the agencies’ calendars, read " + IslandVessel.signalTime($0) + ". " } ?? ""
        let rest = unknown == 0 ? "" : unknown == 1 ? " One more villa’s calendar doesn’t say." : " The calendars of \(unknown) more villas don’t say."
        return read + "The agency confirms a stay." + rest
    }

    private func row(_ villa:VillaCalendar.Villa,_ calendar:VillaCalendar,_ from:Int) -> some View {
        let end = from + villa.runs[from]
        return VillaRow(pin:villa.pin,line:end < villa.letters.count ? "Free to " + IslandDay.label(calendar.day(end),"d MMM")
                                                                     : "Free past " + IslandDay.label(calendar.day(end - 1),"d MMM"))
    }

    private func shelves(_ villas:[VillaCalendar.Villa]) -> [Shelf] {
        Dictionary(grouping:villas) { $0.pin.area ?? "Elsewhere" }
            .map { Shelf(id:$0.key,villas:$0.value.sorted {
                let a = live.villaFaces[$0.id]?.photo_thumb == nil, b = live.villaFaces[$1.id]?.photo_thumb == nil
                return a == b ? $0.pin.name.localizedStandardCompare($1.pin.name) == .orderedAscending : b
            }) }
            .sorted { $0.id < $1.id }
    }

    private var filter: some View {
        let areas = Array(Set((calendar?.villas ?? []).compactMap(\.pin.area))).sorted()
        return Menu {
            Picker("Bedrooms",selection:$rooms) {
                Text("Any size").tag(0)
                ForEach(2...7,id:\.self) { Text("\($0) bedrooms or more").tag($0) }
            }
            Picker("Area",selection:$area) {
                Text("All areas").tag("")
                ForEach(areas,id:\.self) { Text($0).tag($0) }
            }.pickerStyle(.menu)
        } label: { Image(systemName:rooms == 0 && area.isEmpty ? "line.3.horizontal.decrease":"line.3.horizontal.decrease.circle.fill") }
            .accessibilityLabel("Bedrooms and area").accessibilityIdentifier("villas.filter")
    }
}
