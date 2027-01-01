import SwiftUI
import CoreLocation

/// One row of `v_island_place`, `v_island_beach` or `v_island_service`: a restaurant,
/// shop, hotel, food shop, activity, beach or practical place. The kinds come from the
/// database's rule table. A list can lack a column, so all but the id and name are optional.
struct IslandPlace: Codable, Hashable, Identifiable {
    let place_id: String
    let org_id, kind, label: String?
    private let district: String?
    let name: String
    let lat, lon: Double?
    let website, instagram, image: String?
    let phone, address, about, contact_read_on: String?
    private let photos: [String]?
    private let photo_thumb, photo_credit: String?
    var id: String { place_id }
    private enum CodingKeys: String, CodingKey {
        case place_id, org_id, kind, label, name, lat, lon, website, instagram, image
        case phone, address, about, contact_read_on, photos, photo_thumb, photo_credit
        case district = "area"
    }
    var area: String? { Self.area(district) }
    /// The guide's spelling of an area, so one filter covers places, villas and events.
    static func area(_ district:String?) -> String? {
        switch district {
        case "Saint Jean": "Saint-Jean"
        case "Grand Cul de Sac","Grand Cul De Sac": "Grand Cul-de-Sac"
        case "Petit Cul De Sac": "Petit Cul-de-Sac"
        case "Anse Des Cayes": "Anse des Cayes"
        case "Anse Des Lezards": "Anse des Lézards"
        case "Saline": "Salines"
        case "Public": nil
        default: district
        }
    }

    /// In one of the island's lists. A guide venue they don't hold has an id made here.
    var listed: Bool { !place_id.hasPrefix("guide:") }
    /// The guide venues the lists lack have no kind, and those that take a table or show a menu are restaurants.
    var servesFood: Bool { kind == IslandKind.restaurant.rawValue || !listed }
    /// A beach or a practical place takes no request.
    var takesRequests: Bool { kind != IslandKind.beach.rawValue && kind != IslandKind.service.rawValue }

    /// +590 590 27 61 40, as the island writes it. A short number stays as it is dialled.
    var number: String? {
        guard let phone, !phone.isEmpty else { return nil }
        guard phone.hasPrefix("+590"), phone.count == 13 else { return phone }
        let n = Array(phone)
        return [n[0..<4],n[4..<7],n[7..<9],n[9..<11],n[11...]].map { String($0) }.joined(separator:" ")
    }
    var call: URL? {
        number.flatMap { URL(string:"tel:" + $0.filter { $0.isNumber || $0 == "+" }) }
    }
    /// Without a number the date belongs to the address, and nothing is said.
    var numberRead: String? {
        guard number != nil, let day = contact_read_on, IslandDay.date(day) != nil else { return nil }
        return "Number read in " + IslandDay.label(day,"MMMM yyyy")
    }

    var title: String { Self.title(name) }
    /// The register writes most names in capitals. Mixed-case names are kept.
    static func title(_ name:String) -> String {
        guard name == name.uppercased() else { return name }
        return name.split(separator:" ").enumerated().map { i,word in
            let raw = String(word), low = raw.lowercased()
            if i > 0 && ["de","du","des","et","la","le","les","of","by","the","and","sur"].contains(low) { return low }
            if raw.count < 5 && !raw.contains(where:{ "AEIOUYÉÈÊÀÂÔÎÏÛ".contains($0) }) && low != "st" && low != "st." { return raw }
            return raw.capitalized
        }.joined(separator:" ")
    }
    var site: URL? {
        guard let website, !website.isEmpty else { return nil }
        let link = website.contains("://") ? website : "https://" + website
        guard let url = URL(string:link), ["http","https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url
    }
    var handle: String? {
        guard var h = instagram?.trimmingCharacters(in:.whitespaces), !h.isEmpty else { return nil }
        if let r = h.range(of:"instagram.com/") { h = String(h[r.upperBound...]) }
        h = String(h.drop { $0 == "@" }.prefix { $0 != "/" && $0 != "?" })
        return h.isEmpty ? nil : h
    }
    /// The one that stands for it first, then the rest.
    var pictures: [URL] {
        var seen = Set<URL>()
        return ([image].compactMap { $0 } + (photos ?? [])).compactMap(URL.init(string:)).filter { $0.scheme == "https" && seen.insert($0).inserted }
    }
    /// The small copy for a list, when its site makes one.
    var face: URL? { photo_thumb.flatMap(URL.init(string:)) ?? pictures.first }
    /// Who took the pictures and under which licence, as the list says it, else whose page they are on. A free photo
    /// may only be shown with its author's name, and the server it sits on is nobody's name.
    var credit: String? {
        if let photo_credit { return photo_credit.hasPrefix("Photo: ") ? String(photo_credit.dropFirst(7)) : photo_credit }
        return (pictures.first ?? site)?.host.map { $0.replacingOccurrences(of:"www.",with:"") }
    }
    /// Where to look down on it. Only a beach is worth seeing from the air.
    var above: (lat:Double,lon:Double)? {
        guard kind == IslandKind.beach.rawValue, let lat, let lon else { return nil }
        return (lat,lon)
    }
    func matches(_ term:String) -> Bool {
        let text = [title,label,area,handle].compactMap { $0 }.joined(separator:" ")
        return term.split(separator:" ").allSatisfy { text.localizedStandardContains(String($0)) }
    }
    static func plain(_ text:String) -> String {
        text.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:nil).filter { $0.isLetter || $0.isNumber }
    }
    /// The same room in the guide. A hotel and its restaurant can share an
    /// organisation, so a shared ID alone is never proof of identity.
    func isSame(as place:IslandEdition.Place) -> Bool {
        let mine = Self.plain(name), theirs = Self.plain(place.name)
        guard let org_id, let org = place.orgId else { return mine == theirs }
        guard org.caseInsensitiveCompare(org_id) == .orderedSame else { return false }
        if mine.contains(theirs) || theirs.contains(mine) { return true }
        // A gallery can publish under a different name from its shop. Verify
        // both public identifiers before opening the register's page.
        guard kind == "shop", let handle, let profile = place.instagram,
              let domain = site?.host?.lowercased(), let source = place.mapSource?.host?.lowercased()
        else { return false }
        return domain == source && handle.caseInsensitiveCompare(profile) == .orderedSame
    }
    /// A guide venue the register doesn't list still has a page.
    init(_ place:IslandEdition.Place) {
        place_id = "guide:" + place.id
        org_id = place.orgId; kind = nil; label = nil
        name = place.name; district = place.area
        lat = place.latitude; lon = place.longitude
        website = nil; instagram = place.instagram; image = nil
        phone = nil; address = place.address; about = nil; contact_read_on = nil; photos = nil; photo_thumb = nil; photo_credit = nil
    }
    /// The map draws guide venues and register places with the same marks.
    var mark: IslandEdition.Place {
        IslandEdition.Place(id:place_id,name:title,area:area ?? "St Barth",orgId:org_id,address:nil,
                            latitude:lat,longitude:lon,photo:nil,mapSource:nil,instagram:handle)
    }
}

/// The ways into the island. Special dates are the programme's one-off
/// events and villas have their calendars; the rest are places.
enum IslandKind: String, CaseIterable, Identifiable {
    case special, villa, restaurant, beach, activity, shop, hotel, grocery, service
    var id: String { rawValue }
    /// The kinds the island's lists hold a place for.
    @MainActor static var places: [IslandKind] {
        let held = Set(IslandLive.shared.places.compactMap(\.kind))
        return allCases.filter { held.contains($0.rawValue) }
    }
    var title: String {
        switch self {
        case .special: "Special events"
        case .villa: "Villas"
        case .restaurant: "Eat & drink"
        case .shop: "Shopping"
        case .hotel: "Hotels"
        case .activity: "Things to do"
        case .grocery: "Food shops"
        case .beach: "Beaches"
        case .service: "Practical"
        }
    }
    var glyph: String {
        switch self {
        case .special: "sparkles"
        case .villa: "house"
        case .restaurant: "fork.knife"
        case .shop: "bag"
        case .hotel: "bed.double"
        case .activity: "figure.sailing"
        case .grocery: "basket"
        case .beach: "mappin.and.ellipse"
        case .service: "phone"
        }
    }
}

extension GuideStore {
    var directory: [IslandPlace] { IslandLive.shared.places }
    func places(_ kind:IslandKind) -> [IslandPlace] {
        directory.filter { $0.kind == kind.rawValue }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    /// Dates that happen once. Each is listed on its own day.
    var specialEvents: [GuideEvent] {
        events.filter { $0.programme.days.count == 1 && $0.programme.basis != "hours" && !$0.finished(now) }
    }
    func place(for venue:IslandEdition.Place) -> IslandPlace {
        directory.first { $0.isSame(as:venue) } ?? IslandPlace(venue)
    }
    /// Restaurants a hotel holds have the hotel's own point, by a database rule.
    func inside(_ place:IslandPlace) -> [IslandPlace] {
        guard place.kind == "hotel", let lat = place.lat, let lon = place.lon else { return [] }
        return directory.filter { $0.id != place.id && $0.kind == "restaurant" && $0.lat == lat && $0.lon == lon }
    }
    func upcoming(at place:IslandPlace) -> [GuideEvent] {
        let family = [place] + inside(place)
        let venues = Set((edition?.places ?? []).filter { venue in
            if place.id == "guide:" + venue.id { return true }
            return family.contains { member in
                member.listed && (member.isSame(as:venue) ||
                    (place.kind == "hotel" && venue.orgId != nil && venue.orgId?.lowercased() == member.org_id?.lowercased()))
            }
        }.map(\.id))
        return events.filter { venues.contains($0.place.id) && !$0.finished(now) }
    }
    /// Register places first, then guide venues the register doesn't list.
    func search(_ term:String) -> [IslandPlace] {
        let hits = directory.filter { $0.matches(term) }
        let rest = (edition?.places ?? []).filter { venue in
            venue.name.localizedStandardContains(term) && !directory.contains { $0.isSame(as:venue) }
        }.map { IslandPlace($0) }
        let named = { (p:IslandPlace) in p.title.localizedStandardContains(term) ? 0:1 }
        return (hits + rest).sorted { (named($0),$0.title) < (named($1),$1.title) }
    }
    func showMap(_ kind:IslandKind) {
        directoryPin = nil
        mapFocus = nil
        mapKind = kind == .special ? nil : kind
        returnTo(.map)
    }
    func showMap(_ yacht:IslandVessel) {
        guard !yacht.pastVisit else { return }
        mapFocus = nil; mapKind = nil; directoryPin = nil
        yachtFocus = yacht
        returnTo(.map)
    }
    func showMap(_ place:IslandPlace) {
        guard let lat = place.lat, let lon = place.lon else { return }
        mapFocus = nil
        directoryPin = IslandPin(id:place.id,kind:.restaurant,name:place.title,area:place.area,lat:lat,lon:lon,
                                 bedrooms:nil,state:.unknown,metric:nil,asOf:nil,orgId:place.org_id)
        directoryPlace = place
        returnTo(.map)
    }
}

struct PlaceRow: View {
    let place: IslandPlace
    var next: GuideEvent?
    /// The heading the row stands under, which it doesn't repeat.
    var under: String?
    /// A row for a table says these in place of what and where the place is.
    var title: String?
    var detail: String?
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:3) {
                Text(title ?? place.title).font(.body.weight(.semibold)).fixedSize(horizontal:false,vertical:true)
                let detail = self.detail ?? [place.label,place.area].compactMap { $0 }
                    .filter { $0 != under && !place.title.localizedStandardContains($0) }.joined(separator:" · ")
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                if self.detail == nil, let about = place.about {
                    // One beach's line says that swimming is advised against, and the doctor on call's ends on when to call 15:
                    // neither kind is ever cut short.
                    let whole = place.kind == IslandKind.beach.rawValue || place.kind == IslandKind.service.rawValue
                    Text(about).font(.footnote).foregroundStyle(.secondary).lineLimit(whole ? nil : 2)
                        .fixedSize(horizontal:false,vertical:true)
                }
                if let next {
                    Text(IslandDay.label(next.day) + " · " + next.title)
                        .font(.footnote.weight(.medium)).foregroundStyle(Color.roomRed).lineLimit(2)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            // With very large type the words need the width.
            Face(photo:type.isAccessibilitySize ? nil : place.shown.first,above:type.isAccessibilitySize ? nil : place.above)
        }.multilineTextAlignment(.leading).padding(.vertical,11).frame(minHeight:52).contentShape(Rectangle())
    }
}

/// One way into the island: what it opens, how many there are, and a picture of something that is there today.
private struct WayIn: Identifiable {
    let id, title, glyph, says: String
    let page: GuidePage
    var photo: URL?
    var above: (lat:Double,lon:Double)?
}

extension GuideStore {
    /// Nothing without a count. The picture changes with the day and is always of something in the list it opens.
    fileprivate var waysIn: [WayIn] {
        let live = IslandLive.shared, today = IslandDay.key(now)
        let turn = IslandDay.date(today).map { IslandDay.calendar.ordinality(of:.day,in:.era,for:$0) ?? 0 } ?? 0
        func pick<T>(_ all:[T]) -> T? { all.isEmpty ? nil : all[turn % all.count] }
        var ways = [WayIn]()
        let tables = self.tables
        if !tables.isEmpty {
            let open = tables.filter { $0.night.table == .open }
            ways.append(WayIn(id:"tables",title:"Tables tonight",glyph:"calendar.badge.checkmark",
                              says:open.isEmpty ? "\(tables.count)" : "\(open.count) had a table",page:.tables,
                              photo:pick((open.isEmpty ? tables : open).compactMap(\.page.face))))
        }
        if let calendar = villaStay.calendar, let answer = villaStay.answer {
            // The list opens on this stay: the guest's own, else their plan's, else tonight.
            let when = !villaStay.area.isEmpty ? "in " + villaStay.area : answer.from == 0 ? "tonight" : IslandDay.label(calendar.day(answer.from),"d MMM")
            func pictured(_ villas:[VillaCalendar.Villa]) -> [URL] {
                villas.compactMap { live.villaFaces[$0.id]?.photo_thumb.flatMap(URL.init(string:)) }
            }
            ways.append(WayIn(id:"villas",title:"Villas",glyph:"house",says:(answer.free.isEmpty ? "None" : "\(answer.free.count)") + " free " + when,
                              page:.villas(villaStay),photo:pick(pictured(answer.free)) ?? pick(pictured(calendar.villas))))
        }
        if !live.vessels.isEmpty {
            let heard = live.vessels.filter(\.heardLately)
            let seen = (heard.isEmpty ? live.vessels : heard).filter { !$0.photoURLs.isEmpty }.sorted { $0.metres > $1.metres }
            ways.append(WayIn(id:"yachts",title:"Yachts",glyph:"ferry",says:heard.isEmpty ? "\(live.vessels.count)" : "\(heard.count) heard today",
                              page:.yachts,photo:pick(Array(seen.prefix(9)))?.photoURLs.first))
        }
        if let board = carBoard {
            let week = board.opens(for:firstNight), free = board.free(week)
            ways.append(WayIn(id:"cars",title:"Rental cars",glyph:"car",says:(free == 0 ? "None" : "\(free)") + " free " + IslandDay.label(week,"d MMM"),page:.cars))
        }
        for kind in IslandKind.allCases {
            if kind == .special {
                if !specialEvents.isEmpty {
                    ways.append(WayIn(id:kind.rawValue,title:kind.title,glyph:kind.glyph,says:"\(specialEvents.count)",page:.browse(kind)))
                }
                continue
            }
            let held = places(kind)
            guard !held.isEmpty else { continue }
            ways.append(WayIn(id:kind.rawValue,title:kind.title,glyph:kind.glyph,says:"\(held.count)",page:.browse(kind),
                              photo:pick(held.compactMap(\.face)),above:pick(held.compactMap(\.above))))
        }
        return ways
    }
}

/// Entry rows for an empty search, and for the guide in very large type.
struct IslandKinds: View {
    @Environment(GuideStore.self) private var store
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            Eyebrow("Explore the island").padding(.vertical,13).accessibilityIdentifier("kinds.title")
            Divider()
            ForEach(store.waysIn) { way in
                Button { store.follow(way.page) } label: {
                    HStack(spacing:14) {
                        Image(systemName:way.glyph).font(.body).frame(width:26)
                        Text(way.title).font(.body.weight(.medium))
                        Spacer()
                        Text(way.says).monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.frame(minHeight:52).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("kind." + way.id)
                Divider()
            }
        }.task { await IslandLive.shared.refreshCounts() }.followsVillas()
    }
}

/// The same ways in as a strip of pictures under the cover. The programme below it holds the special events.
struct KindStrip: View {
    @Environment(GuideStore.self) private var store
    /// Nothing in these lists has a photograph, so they are rows on the search page and not a grey box among pictures.
    private static let unpictured: Set<String> = [IslandKind.special.rawValue,IslandKind.service.rawValue,"cars"]
    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment:.top,spacing:10) {
                ForEach(store.waysIn.filter { !Self.unpictured.contains($0.id) }) { way in
                    Button { store.follow(way.page) } label: { tile(way) }
                        .buttonStyle(.plain).accessibilityElement(children:.ignore).accessibilityAddTraits(.isButton)
                        .accessibilityLabel(way.title + ", " + way.says).accessibilityIdentifier("kind." + way.id)
                }
            }.scrollTargetLayout().padding(.horizontal,Edition.margin)
        }
        .scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned).accessibilityIdentifier("kinds.strip")
        .padding(.top,14).padding(.bottom,10)
        .task { await IslandLive.shared.refreshCounts() }.followsVillas()
    }

    private func tile(_ way:WayIn) -> some View {
        VStack(alignment:.leading,spacing:1) {
            TilePicture(way:way).frame(width:138,height:92).clipShape(RoundedRectangle(cornerRadius:6)).padding(.bottom,6)
            Text(way.title).font(.subheadline.weight(.semibold))
            Text(way.says).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }.lineLimit(1).frame(width:138,alignment:.leading).contentShape(Rectangle())
    }
}

private struct TilePicture: View {
    let way: WayIn
    @State private var gone = false
    var body: some View {
        if let photo = way.photo, !gone {
            Color.secondary.opacity(0.12).overlay {
                CachedAsyncImage(url:photo.shown(138),onFailure:{ gone = true }) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
            }.id(photo)
        } else if let above = way.above {
            FromAbove(lat:above.lat,lon:above.lon)
        } else {
            Color.secondary.opacity(0.12).overlay { Image(systemName:way.glyph).font(.title2).foregroundStyle(.secondary) }
        }
    }
}

struct IslandBrowse: View {
    let kind: IslandKind
    @Environment(GuideStore.self) private var store
    @State private var live = IslandLive.shared
    @State private var area = ""
    @State private var search = ""
    /// The pieces the words found in the shops.
    @State private var pieces = PieceSearch()
    @State private var next: [String:GuideEvent] = [:]

    private struct Shelf: Identifiable { let id: String; let places: [IslandPlace] }

    var body: some View {
        let all = store.places(kind)
        let areas = Array(Set(kind == .special ? store.specialEvents.map(\.place.area) : all.compactMap(\.area))).sorted()
        let term = search.trimmingCharacters(in:.whitespaces)
        PaperList {
            if kind == .special {
                let events = store.specialEvents.filter { (area.isEmpty || $0.place.area == area) && (term.isEmpty || $0.matches(term)) }
                let days = Array(Set(events.map(\.day))).sorted()
                ForEach(days,id:\.self) { day in
                    PartHead(IslandDay.label(day))
                    ForEach(events.filter { $0.day == day }) { event in
                        VStack(spacing:0) {
                            GuideRow(event:event,scope:"special.") { store.follow(.event(event.id,.search)) }
                            Divider()
                        }
                    }
                }
                if events.isEmpty { ContentUnavailableView.search(text:term) }
            } else {
                let places = all.filter { (area.isEmpty || $0.area == area) && (term.isEmpty || $0.matches(term)) }
                if kind == .restaurant && area.isEmpty && term.isEmpty { TablesOpen() }
                if kind == .shop && term.isEmpty { ShopWindows(shops:places) }
                ForEach(shelves(places)) { shelf in
                    if !shelf.id.isEmpty { PartHead(shelf.id + " · \(shelf.places.count)") }
                    ForEach(shelf.places) { place in
                        PaperRow(id:"place." + place.id) { store.follow(.place(place)) } label: { PlaceRow(place:place,next:next[place.id],under:shelf.id) }
                    }
                }
                // Under the shops: a piece that lands above one already shown would move it from under a finger.
                if kind == .shop && !term.isEmpty { PieceMatches(search:pieces) }
                if places.isEmpty && (kind != .shop || pieces.found == 0) { ContentUnavailableView.search(text:term) }
            }
        }
        .searchesPieces(pieces,term:kind == .shop ? term:"")
        .searchable(text:$search,placement:.navigationBarDrawer(displayMode:.always),prompt:kind == .shop ? "Shop or piece":"Search " + kind.title.lowercased())
        .navigationTitle(kind.title).navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible,for:.navigationBar)
        .toolbar {
            ToolbarItemGroup(placement:.topBarTrailing) {
                Menu {
                    Picker("Area",selection:$area) {
                        Text("All areas").tag("")
                        ForEach(areas,id:\.self) { Text($0).tag($0) }
                    }
                } label: { Image(systemName:area.isEmpty ? "line.3.horizontal.decrease":"line.3.horizontal.decrease.circle.fill") }
                    .accessibilityLabel("Area").accessibilityValue(area.isEmpty ? "All areas":area)
                if kind != .special {
                    Button { store.showMap(kind) } label: { Image(systemName:"map") }
                        .accessibilityLabel("Show on the map").accessibilityIdentifier("browse.map")
                }
            }
        }
        .task(id:"\(store.edition?.revision ?? 0)/\(live.places.count)") {
            guard kind != .special else { return }
            next = Dictionary(store.places(kind).compactMap { p in store.upcoming(at:p).first.map { (p.id,$0) } },uniquingKeysWith:{ a,_ in a })
        }
    }

    /// Shops divide by trade and hotels and restaurants by neighbourhood.
    /// By what a shop sells or a service does, else by where the place is. A beach is its own area, so beaches are one list.
    /// Those with a picture come first, each part in the order it came.
    private func shelves(_ places:[IslandPlace]) -> [Shelf] {
        func pictured(_ places:[IslandPlace]) -> [IslandPlace] { places.filter { !$0.shown.isEmpty } + places.filter { $0.shown.isEmpty } }
        guard kind != .beach else { return [Shelf(id:"",places:pictured(places))] }
        let grouped = Dictionary(grouping:places) { ([.shop,.activity,.service].contains(kind) ? $0.label : $0.area) ?? "Elsewhere" }
        // Practical places stand by how soon a guest needs them, the rest by name.
        func rank(_ label:String) -> Int { kind == .service ? Self.need.firstIndex(of:label) ?? Self.need.count : 0 }
        return grouped.map { Shelf(id:$0.key,places:pictured($0.value)) }.sorted { (rank($0.id),$0.id) < (rank($1.id),$1.id) }
    }
    private static let need = ["Emergency","Doctors","Pharmacies","Dentists","Lab & scans",
                               "Taxis","Private drivers","Car rental","Scooter rental","Fuel","Flights","Ferries & port",
                               "Private chefs","Babysitters","Massage","Laundry","Banks & cash","Post & parcels","Vets","Police","Tourist office"]
}

/// Everything known about one place: one request, how to reach it, what's coming up,
/// tonight's table state and the rooms it holds.
struct PlacePage: View {
    let place: IslandPlace
    @Environment(GuideStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var live = IslandLive.shared
    @State private var everything = false
    @State private var showsShelf = false
    @State private var named = false

    var body: some View {
        let events = store.upcoming(at:place)
        let inside = store.inside(place)
        let tables = store.tables(at:place)
        let pictures = place.pictures.isEmpty ? place.shown : place.pictures
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                if pictures.isEmpty, let above = place.above {
                    VStack(alignment:.leading,spacing:6) {
                        FromAbove(lat:above.lat,lon:above.lon,span:520,tilt:64,heading:IslandLive.inland(above.lat,above.lon))
                            .aspectRatio(1200.0 / 779.0,contentMode:.fit)
                        Text("From above: Apple Maps").font(.caption2).foregroundStyle(.secondary).padding(.horizontal,Edition.margin)
                    }.accessibilityElement(children:.ignore).accessibilityLabel(place.title + " from above").accessibilityIdentifier("place.above")
                }
                PhotoPages(urls:pictures,title:place.title,credit:place.credit,id:"place.photos")
                VStack(alignment:.leading,spacing:0) {
                    PageHead(title:place.title,line:[place.label,place.area].compactMap { $0 }.joined(separator:" · "),
                             id:"place.title",passed:$named)
                    if let about = place.about {
                        Text(about).fixedSize(horizontal:false,vertical:true).padding(.top,14).accessibilityIdentifier("place.about")
                    }
                    if place.takesRequests {
                        RequestControl(kind:place.kind ?? "place",subject:subject,unitKey:place.id,
                                       context:["unit_kind":place.kind ?? "place","name":place.title,"area":place.area ?? ""])
                            .padding(.top,18)
                    }
                    links.padding(.vertical,18)
                    if let address = place.address {
                        Text(address).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                            .fixedSize(horizontal:false,vertical:true).padding(.bottom,22).accessibilityIdentifier("place.address")
                    }

                    if !events.isEmpty {
                        Eyebrow("Coming up").padding(.bottom,10).accessibilityIdentifier("place.coming")
                        Divider()
                    }
                    ForEach(everything ? events:Array(events.prefix(8))) { event in
                        GuideRow(event:event,scope:"place.event.",dated:true) { store.follow(.event(event.id,.search)) }
                        Divider()
                    }
                    if events.count > 8 && !everything {
                        Button("All \(events.count) dates") { everything = true }
                            .font(.subheadline.weight(.medium)).frame(minHeight:48).accessibilityIdentifier("place.all")
                    }
                    if !tables.isEmpty {
                        Eyebrow("Tables tonight").padding(.top,26).padding(.bottom,10).accessibilityIdentifier("place.tables")
                        Divider()
                        ForEach(tables) { table in
                            let row = VenueRow(name:table.name,area:nil,night:table.night).padding(.vertical,8).frame(minHeight:52)
                            if table.page.id == place.id { row }
                            else { Button { store.follow(.place(table.page)) } label: { row }.buttonStyle(.plain) }
                            Divider()
                        }
                    }
                    if !inside.isEmpty {
                        Eyebrow("Restaurants and bars here").padding(.top,26).padding(.bottom,10)
                        Divider()
                        ForEach(inside) { room in
                            Button { store.follow(.place(room)) } label: { PlaceRow(place:room,under:place.area) }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                    if let lat = place.lat, let lon = place.lon {
                        let near = live.near(lat,lon,[.restaurant,.beach],except:place.id)
                        if !near.isEmpty {
                            PagePart(label:"Nearest restaurants and beaches",gap:4) {
                                VStack(spacing:0) {
                                    ForEach(near,id:\.place.id) { one in
                                        Button { store.follow(.place(one.place)) } label: { NearRow(place:one.place,metres:one.metres) }
                                            .buttonStyle(.plain).accessibilityIdentifier("place.near." + one.place.id)
                                    }
                                }
                            }
                        }
                    }
                }.padding(.horizontal,Edition.margin).padding(.vertical,18)
            }
        }
        .background(Color.roomBackground)
        .pageBar(place.title,named:named,shares:SharedPage(place))
        .toolbarVisibility(.visible,for:.navigationBar)
        .accessibilityIdentifier("place.page")
        .followsVillas()
        .sheet(isPresented:$showsShelf) {
            if let shelf { BoutiqueSheet(orgId:shelf.id,fallbackName:place.title) { showsShelf = false }.presentationDetents([.large]).closesOnMove() }
        }
    }

    /// A guide venue inside a hotel carries the hotel's organisation, and the hotel's catalogue isn't its own.
    private var shelf: Shelves.Catalogue? {
        let hotels = !place.listed && store.directory.contains { $0.org_id != nil && $0.org_id == place.org_id }
        return hotels ? nil : Shelves.shared.shelf(place.org_id)
    }

    private var subject: String {
        switch place.kind {
        case "restaurant": "A table at " + place.title
        case "hotel": "A stay at " + place.title
        case "shop","grocery": "An item or appointment at " + place.title
        default: place.title
        }
    }

    private var links: some View {
        VStack(spacing:0) {
            if let number = place.number, let call = place.call {
                link("Call","phone",detail:number,note:place.numberRead,id:"place.call") { openURL(call) }
            }
            if let lat = place.lat, let lon = place.lon {
                if let route = Directions.link(lat,lon) {
                    link("Directions","arrow.triangle.turn.up.right.circle",id:"place.directions") { openURL(route) }
                }
                link("Show on the map","mappin.and.ellipse",id:"place.map") { store.showMap(place) }
            }
            if let area = place.area, let next = store.villaStay.next(in:area) {
                link("Villas in " + area,"house",detail:"\(next.count) free",note:next.night,id:"place.villas") {
                    store.follow(.villas(store.villaStay.copy(in:area,at:next.at)))
                }
            }
            if let shelf {
                link(shelf.isMenu ? "Menu":"Shop",shelf.isMenu ? "fork.knife":"bag",
                     detail:shelf.isMenu ? nil:shelf.pieces.map { $0 == 1 ? "1 piece":"\($0.formatted()) pieces" },
                     note:shelf.asOf.map { "As of " + $0 },id:"place.shelf") { showsShelf = true }
            }
            if let handle = place.handle, let url = IslandEdition.instagram(handle) {
                link("Instagram","camera",detail:"@" + handle,id:"place.instagram") { openURL(url) }
            }
            if let site = place.site {
                link("Website","safari",detail:(site.host ?? "").replacingOccurrences(of:"www.",with:""),id:"place.site") { openURL(site) }
            }
        }
    }
    private func link(_ title:String,_ icon:String,detail:String? = nil,note:String? = nil,id:String,action:@escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:12) {
                Image(systemName:icon).frame(width:24).foregroundStyle(Color.roomRed)
                Text(title)
                Spacer(minLength:8)
                VStack(alignment:.trailing,spacing:2) {
                    if let detail { Text(detail) }
                    if let note { Text(note).font(.caption) }
                }.foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }.font(.subheadline.weight(.medium)).padding(.vertical,6).frame(minHeight:48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(id)
    }
}

struct VenueRow: View {
    let name: String
    let area: String?
    let night: VenueNight
    private var tint: Color { night.table == .request ? Color.orange : .secondary }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "fork.knife").foregroundStyle(tint).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.weight(.semibold))
                let detail = [area, night.meal].compactMap { $0 }.joined(separator: " · ")
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            VStack(alignment:.trailing,spacing:4) {
                Text(night.reading).font(.footnote.weight(.semibold))
                Text(night.readTime(.now)).font(.caption2).foregroundStyle(.secondary)
            }.multilineTextAlignment(.trailing)
        }
        .contentShape(Rectangle())
    }
}
