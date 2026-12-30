// Villas.swift — which villas are free for a stay, and until when.
//
// v_island_villa_nights gives each villa on the map a letter for each of the next 60 nights. Everything
// here is counted from those letters: a stay is free when every one of its nights is. The database calls a
// night free only when a calendar that is read daily and kept up says so; the rest are left out and counted.
//
// The list and the map show the same stay (`VillaStay`), so going from one to the other keeps the night.

import SwiftUI
import MapKit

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
        /// Its place on the ring around a position it shares with other villas, in dot widths. Positions are on a
        /// grid of about a hundred metres, so up to eight villas have the same one.
        fileprivate(set) var aside = CGVector.zero
        var id: String { pin.id }
        var known: Bool { letters.contains { $0 != UInt8(ascii:"u") } }
    }
    let start: String
    let villas: [Villa]
    let readAt: Date?

    init(pins: [IslandPin], rows: [VillaNights], today: String) {
        start = today
        let byID = Dictionary(pins.filter { $0.kind == .villa }.map { ($0.id,$0) },uniquingKeysWith:{ a,_ in a })
        var found = rows.compactMap { row -> Villa? in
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
        for ring in Dictionary(grouping:found.indices,by:{ [found[$0].pin.lat,found[$0].pin.lon] }).values where ring.count > 1 {
            let radius = max(0.6,Double(ring.count) * 0.19)
            for (n,i) in ring.enumerated() {
                let turn = 2 * Double.pi * Double(n) / Double(ring.count)
                found[i].aside = CGVector(dx:radius * cos(turn),dy:radius * sin(turn))
            }
        }
        villas = found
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

/// The stay a guest is looking at, and the villas free for it.
@MainActor @Observable final class VillaStay {
    static let lengths = [1,3,7,10,14]
    private(set) var calendar: VillaCalendar?
    var arrival = 0
    var nights = 1
    var rooms = 0
    var area = ""
    @ObservationIgnored private var started = false

    struct Answer {
        /// How many villas are free from each arrival day.
        let counts: [Int]
        let from: Int
        let free: [VillaCalendar.Villa]
        /// Villas whose calendars say nothing for any night.
        let unknown: Int
        var title: String { free.isEmpty ? "No villas free" : free.count == 1 ? "1 villa free" : "\(free.count) villas free" }
    }

    private func fits(_ villa:VillaCalendar.Villa) -> Bool {
        (rooms == 0 || (villa.pin.bedrooms ?? 0) >= rooms) && (area.isEmpty || villa.pin.area == area)
    }
    /// Nothing until the calendars are read.
    var answer: Answer? {
        guard let calendar, calendar.length > nights else { return nil }
        let fitting = calendar.villas.filter(fits)
        let counts = (0...(calendar.length - nights)).map { i in fitting.count { VillaCalendar.free($0,from:i,for:nights) } }
        let from = min(arrival,counts.count - 1)
        return Answer(counts:counts,from:from,free:fitting.filter { VillaCalendar.free($0,from:from,for:nights) },unknown:fitting.count { !$0.known })
    }
    var night: String? { answer.flatMap { a in calendar?.day(a.from) } }
    var areas: [String] { Array(Set((calendar?.villas ?? []).compactMap(\.pin.area))).sorted() }

    /// Lines the letters up with the pins. The stay already in the guest's plan comes first, and a new day keeps the chosen night.
    func line(_ live:IslandLive,plan:GuideBrief?) {
        let next = VillaCalendar(pins:live.pins,rows:live.villaNights,today:IslandDay.key(.now))
        guard !next.villas.isEmpty, next != calendar else { return }
        if let was = calendar, let a = IslandDay.date(was.start), let b = IslandDay.date(next.start) {
            arrival = max(0,arrival - (IslandDay.calendar.dateComponents([.day],from:a,to:b).day ?? 0))
        }
        calendar = next
        guard !started else { return }
        started = true
        if let plan, let from = IslandDay.date(plan.from), let to = IslandDay.date(plan.through), let today = IslandDay.date(next.start) {
            let away = IslandDay.calendar.dateComponents([.day],from:today,to:from).day ?? 0
            let length = IslandDay.calendar.dateComponents([.day],from:from,to:to).day ?? 0
            nights = Self.lengths.last { $0 <= max(1,length) } ?? 1
            arrival = min(max(0,away),max(0,next.length - nights))
        }
    }

    /// "Tonight, Wed 30 Dec", or the first and last day of a longer stay, and what narrows it.
    func words(_ from:Int) -> String {
        guard let calendar else { return "" }
        let filters = [rooms == 0 ? nil : "\(rooms) bedrooms or more",area.isEmpty ? nil : area].compactMap { $0 }
        let first = IslandDay.label(calendar.day(from),"EEE d MMM")
        let when = nights > 1 ? first + " – " + IslandDay.label(calendar.day(from + nights),"EEE d MMM")
                              : from == 0 ? "Tonight, " + first : "The night of " + first
        return ([when] + filters).joined(separator:" · ")
    }
    func until(_ villa:VillaCalendar.Villa,_ from:Int) -> String {
        guard let calendar, villa.runs.indices.contains(from) else { return "" }
        let end = from + villa.runs[from]
        return end < villa.letters.count ? "Free to " + IslandDay.label(calendar.day(end),"d MMM")
                                         : "Free past " + IslandDay.label(calendar.day(end - 1),"d MMM")
    }
    func note(_ unknown:Int) -> String {
        let read = calendar?.readAt.map { "From the agencies’ calendars, read " + IslandVessel.signalTime($0) + ". " } ?? ""
        let rest = unknown == 0 ? "" : unknown == 1 ? " One more villa’s calendar doesn’t say." : " The calendars of \(unknown) more villas don’t say."
        return read + "The agency confirms a stay." + rest
    }
}

/// Which day and how many nights: the bars and the lengths under them.
struct StayPicker: View {
    @Bindable var stay: VillaStay
    let answer: VillaStay.Answer
    var height: CGFloat = 104
    var body: some View {
        if let calendar = stay.calendar {
            ArrivalBars(counts:answer.counts,nights:stay.nights,day:calendar.day,arrival:Binding(get:{ answer.from },set:{ stay.arrival = $0 }),height:height)
            Picker("Nights",selection:$stay.nights) {
                ForEach(VillaStay.lengths,id:\.self) { Text($0 == 1 ? "1 night" : "\($0)").tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("villas.nights")
        }
    }
}

struct StayFilter: View {
    @Bindable var stay: VillaStay
    private var narrowed: Bool { stay.rooms != 0 || !stay.area.isEmpty }
    var body: some View {
        Menu {
            Picker("Bedrooms",selection:$stay.rooms) {
                Text("Any size").tag(0)
                ForEach(2...7,id:\.self) { Text("\($0) bedrooms or more").tag($0) }
            }
            Picker("Area",selection:$stay.area) {
                Text("All areas").tag("")
                ForEach(stay.areas,id:\.self) { Text($0).tag($0) }
            }.pickerStyle(.menu)
        } label: { Image(systemName:narrowed ? "line.3.horizontal.decrease.circle.fill":"line.3.horizontal.decrease") }
            .accessibilityLabel("Bedrooms and area").accessibilityIdentifier("villas.filter")
    }
}

/// How many villas are free for the whole stay from each arrival day. Slide along it or tap to choose the day.
struct ArrivalBars: View {
    let counts: [Int]
    let nights: Int
    let day: (Int) -> String
    @Binding var arrival: Int
    var height: CGFloat = 104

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
        .frame(height:height)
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
    @State private var opened: IslandPin?

    private struct Shelf: Identifiable { let id: String; let villas: [VillaCalendar.Villa] }

    var body: some View {
        let stay = store.villaStay
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                if let answer = stay.answer {
                    page(stay,answer)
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
        .toolbar {
            ToolbarItemGroup(placement:.topBarTrailing) {
                StayFilter(stay:stay)
                Button { store.showMap(.villa) } label: { Image(systemName:"map") }
                    .accessibilityLabel("Show on the map").accessibilityIdentifier("browse.map")
            }
        }
        .sheet(item:$opened) { pin in
            UnitDossier(pin:pin,onShowOnMap:{ chosen in
                opened = nil; store.directoryPin = chosen; store.returnTo(.map)
            },night:stay.night)
        }
        .readsVillas()
    }

    @ViewBuilder private func page(_ stay:VillaStay,_ answer:VillaStay.Answer) -> some View {
        Text(answer.title).font(.didot(34,relativeTo:.largeTitle)).contentTransition(.numericText())
            .padding(.top,18).padding(.bottom,4).accessibilityAddTraits(.isHeader).accessibilityIdentifier("villas.free")
        Text(stay.words(answer.from)).font(.subheadline).foregroundStyle(.secondary).accessibilityIdentifier("villas.stay")
        VStack(spacing:14) { StayPicker(stay:stay,answer:answer) }.padding(.vertical,14)
        ForEach(shelves(answer.free)) { shelf in
            Eyebrow(shelf.id + " · \(shelf.villas.count)").padding(.top,22).padding(.bottom,8).accessibilityAddTraits(.isHeader)
            Divider()
            ForEach(shelf.villas) { villa in
                Button { opened = villa.pin } label: { VillaRow(pin:villa.pin,line:stay.until(villa,answer.from)) }
                    .buttonStyle(.plain).accessibilityIdentifier("villas.row." + villa.id)
                Divider()
            }
        }
        if answer.free.isEmpty {
            Text(stay.nights == 1 ? "Try another night." : "Try another arrival day or a shorter stay.")
                .foregroundStyle(.secondary).padding(.top,18)
        }
        Text(stay.note(answer.unknown)).font(.footnote).foregroundStyle(.secondary).padding(.top,18).accessibilityIdentifier("villas.note")
    }

    private func shelves(_ villas:[VillaCalendar.Villa]) -> [Shelf] {
        Dictionary(grouping:villas) { $0.pin.area ?? "Elsewhere" }
            .map { Shelf(id:$0.key,villas:live.pictured($0.value)) }
            .sorted { $0.id < $1.id }
    }
}

extension IslandLive {
    /// Those with a picture first, then by name.
    func pictured(_ villas:[VillaCalendar.Villa]) -> [VillaCalendar.Villa] {
        villas.sorted {
            let a = villaFaces[$0.id]?.photo_thumb == nil, b = villaFaces[$1.id]?.photo_thumb == nil
            return a == b ? $0.pin.name.localizedStandardCompare($1.pin.name) == .orderedAscending : b
        }
    }
}

/// Reads the pins and calendars while the page is up, and keeps the stay lined up with them.
private struct ReadsVillas: ViewModifier {
    @Environment(GuideStore.self) private var store
    @State private var live = IslandLive.shared
    private func line() { store.villaStay.line(live,plan:store.currentStay) }
    func body(content:Content) -> some View {
        content.task {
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
}
extension View { func readsVillas() -> some View { modifier(ReadsVillas()) } }

// ─── On the map ─────────────────────────────────────────────────────────────────────────────────────────

/// Every villa where it stands: green when it is free for the stay, a small pale dot when it isn't. The dots stay where
/// they are while the night changes, so the island fills and empties as the bars are slid along.
struct VillaDots: View {
    let ground: MapGround
    @Environment(GuideStore.self) private var store

    /// The screen point of each villa, and how wide its dot is.
    static func place(_ calendar:VillaCalendar,_ frame:MapFrame,in size:CGSize) -> (width:CGFloat,points:[CGPoint?]) {
        let width = min(20,max(5,7 * sqrt(frame.pointsPerMetre(in:size) / 0.043)))
        return (width,calendar.villas.map { villa in
            frame.point(.init(latitude:villa.pin.lat,longitude:villa.pin.lon),in:size).map {
                CGPoint(x:$0.x + villa.aside.dx * width,y:$0.y + villa.aside.dy * width)
            }
        })
    }

    private static func dot(_ at:CGPoint,_ wide:CGFloat) -> CGRect { CGRect(x:at.x - wide / 2,y:at.y - wide / 2,width:wide,height:wide) }
    private static func ring(_ at:CGPoint,_ wide:CGFloat) -> Path { Path(ellipseIn:dot(at,wide)) }

    var body: some View {
        let stay = store.villaStay, answer = stay.answer
        if let calendar = stay.calendar, let answer, let frame = ground.frame {
            let free = Set(answer.free.map(\.id))
            Canvas { context,size in
                let (width,points) = Self.place(calendar,frame,in:size)
                let bounds = CGRect(origin:.zero,size:size).insetBy(dx:-width,dy:-width)
                var pale = Path(), green = [CGPoint]()
                for (villa,point) in zip(calendar.villas,points) {
                    guard let point, bounds.contains(point) else { continue }
                    if free.contains(villa.id) { green.append(point) } else { pale.addEllipse(in:Self.dot(point,width * 0.45)) }
                }
                context.stroke(pale,with:.color(.black.opacity(0.35)),lineWidth:1)
                context.fill(pale,with:.color(.white.opacity(0.75)))
                // One outline each, so villas side by side still count as several.
                for point in green.sorted(by:{ $0.y < $1.y }) {
                    context.fill(Self.ring(point,width + max(1.6,width * 0.24)),with:.color(.white))
                    context.fill(Self.ring(point,width),with:.color(.green))
                }
            }
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("Villas on the map")
            .accessibilityValue("\(answer.free.count) free of \(calendar.villas.count)")
            .accessibilityIdentifier("map.villas")
            .allowsHitTesting(false)
        }
    }
}

/// The map's foot while it shows villas: the count, the stay, and the free villas in view.
struct VillaMapPanel<Handle:Gesture>: View {
    let ground: MapGround
    let size: CGSize
    let expanded: Bool
    let handle: Handle
    let toggle: () -> Void
    let open: (IslandPin) -> Void
    @Environment(GuideStore.self) private var store
    @State private var live = IslandLive.shared

    var body: some View {
        let stay = store.villaStay
        VStack(alignment:.leading,spacing:0) {
            if let answer = stay.answer {
                HStack(spacing:12) {
                    Button(action:toggle) {
                        HStack(spacing:10) {
                            VStack(alignment:.leading,spacing:2) {
                                Text(answer.title).font(.didot(24,relativeTo:.title2)).contentTransition(.numericText()).accessibilityIdentifier("villas.free")
                                Text(stay.words(answer.from)).font(.caption).monospacedDigit().foregroundStyle(Color.roomInkSoft).accessibilityIdentifier("villas.stay")
                            }
                            Spacer(minLength:0)
                            Image(systemName:"chevron.up").font(.caption.weight(.bold)).rotationEffect(.degrees(expanded ? 180:0))
                        }.frame(maxWidth:.infinity,minHeight:54,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).highPriorityGesture(handle).accessibilityIdentifier("map.scope")
                    StayFilter(stay:stay).frame(minWidth:44,minHeight:44)
                }
                .padding(.horizontal,Edition.margin).padding(.top,11)
                .overlay(alignment:.top) {
                    Capsule().fill(.tertiary).frame(width:36,height:4).padding(.top,7).accessibilityHidden(true)
                }
                VStack(spacing:8) { StayPicker(stay:stay,answer:answer,height:78) }.padding(.horizontal,Edition.margin).padding(.bottom,12)
                Divider()
                rows(stay,answer)
            } else if live.failures["villa_nights"] != nil {
                VStack(alignment:.leading,spacing:6) {
                    Text("The villas’ calendars didn’t load. Check your connection.")
                    Button("Try again") { Task { await live.refreshVillaNights() } }.font(.subheadline.weight(.medium)).frame(minHeight:44)
                }.padding(Edition.margin)
            } else {
                ProgressView("Reading the calendars…").frame(maxWidth:.infinity).padding(.top,40)
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .background(Color.roomBackground).clipped()
        .readsVillas()
    }

    private func rows(_ stay:VillaStay,_ answer:VillaStay.Answer) -> some View {
        let seen = inView(answer.free)
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                if seen.count < answer.free.count {
                    Text(seen.isEmpty ? "None of them in this view" : "\(seen.count) in this view").font(.caption).monospacedDigit()
                        .foregroundStyle(Color.roomInkSoft).padding(.top,12).accessibilityIdentifier("villas.seen")
                }
                ForEach(live.pictured(seen)) { villa in
                    Button { open(villa.pin) } label: { VillaRow(pin:villa.pin,line:[villa.pin.area,stay.until(villa,answer.from)].compactMap { $0 }.joined(separator:" · ")) }
                        .buttonStyle(.plain).accessibilityIdentifier("villas.row." + villa.id)
                    Divider()
                }
                Text(stay.note(answer.unknown)).font(.footnote).foregroundStyle(.secondary).padding(.top,14).accessibilityIdentifier("villas.note")
            }.padding(.horizontal,Edition.margin).padding(.bottom,12)
        }.accessibilityIdentifier("map.list")
    }

    /// Once the map has stopped, not at every step of a pan.
    private func inView(_ villas:[VillaCalendar.Villa]) -> [VillaCalendar.Villa] {
        guard let frame = ground.rested, size.width > 0 else { return villas }
        let bounds = CGRect(origin:.zero,size:size)
        return villas.filter { frame.point(.init(latitude:$0.pin.lat,longitude:$0.pin.lon),in:size).map(bounds.contains) ?? false }
    }
}
