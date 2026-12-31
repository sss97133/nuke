// GuideVessels.swift — yachts heard by radio around the island.
//
// One row of v_island_vessel per hull: where it was last heard, since when, what
// it is (yard, year, size, charter rate, toys, photos, from a published profile
// page) and what publications say about it. The feed runs hours behind, so every position
// carries its time. A fix locates a hull at that instant. It cannot identify a passenger.

import SwiftUI
import MapKit

struct IslandVessel: Codable, Identifiable, Hashable {
    let vessel_id: LooseID
    let name: String?
    let rig: String?
    let length_m: Double?
    let beam_m: Double?
    let fix_at: String?
    let ais_reference_m: [Int]?
    let flag: String?
    /// Empty when the radio network that heard her doesn't let anyone pass her position on.
    let lat: Double?
    let lon: Double?
    let first_heard: String?
    let last_heard: String?
    let presence: String?
    let reported_owner: String?
    let owner_wording: String?
    let owner_source: String?
    let owner_source_url: String?
    let owner_source_date: String?
    let support_vessel_to: String?
    let position_credit: String?
    let builder: String?
    let built: Int?
    let refit: Int?
    let former_names: [String]?
    let exterior_designer: String?
    let interior_designer: String?
    let gross_tons: Int?
    let guests: Int?
    let cabins: Int?
    let crew: Int?
    let top_speed_kn: Double?
    let charter_status: String?
    let rate_low: Int?
    let rate_high: Int?
    let rate_currency: String?
    let rate_season: String?
    let toys: [String]?
    let tenders: [String]?
    let photos: [String]?
    let photo_credit: String?
    let profile_source: String?
    let profile_source_url: String?
    let profile_read_date: String?
    let charter_company: String?
    let charter_source_url: String?
    let stories: [VesselStory]?
    let previous_visit: String?
    let pin_url: String?
    let year_marks: String?
    let year_ends: String?
    let seasons_at_least: Int?
    let season_sources: [VesselSeason]?
    /// Degrees from north the bow points, as broadcast with the last position.
    let heading: Double?
    let model_url: String?
    let model_pin_url: String?
    /// Seen straight down, bow at the top, filling exactly the metres below.
    let model_plan_url: String?
    let model_plan_length_m: Double?
    let model_plan_beam_m: Double?

    static let columns = "vessel_id,name,rig,length_m,beam_m,flag,lat,lon,first_heard,last_heard,presence,reported_owner,owner_wording,owner_source,owner_source_url,owner_source_date,support_vessel_to,position_credit,builder,built,refit,former_names,exterior_designer,interior_designer,gross_tons,guests,cabins,crew,top_speed_kn,charter_status,rate_low,rate_high,rate_currency,rate_season,toys,tenders,photos,photo_credit,profile_source,profile_source_url,profile_read_date,charter_company,charter_source_url,stories,previous_visit,pin_url,year_marks,year_ends,seasons_at_least,season_sources,heading,model_url,model_pin_url,model_plan_url,model_plan_length_m,model_plan_beam_m"

    var id: String { vessel_id.value }
    var title: String { name.map { $0.isEmpty ? "Unnamed yacht" : $0.capitalized } ?? "Unnamed yacht" }
    // Evaluate the source expiry on every read, without converting every
    // radio position to calendar components on every camera frame.
    static let hubExpiry = IslandDay.date("2027-01-01") ?? .distantPast
    var coordinate: CLLocationCoordinate2D? {
        if Date() >= Self.hubExpiry, position_credit?.contains("AISHub") == true { return nil }
        guard let lat, let lon, lat.isFinite, lon.isFinite else { return nil }
        return .init(latitude: lat, longitude: lon)
    }
    var canMarkIsland: Bool {
        guard presence == "heard_here" || presence == "not_heard_lately",
              let at = coordinate, lastHeard != nil,
              let source = position_credit, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (17.84...17.98).contains(at.latitude), (-62.95...(-62.77)).contains(at.longitude) else { return false }
        return true
    }
    // A zoom can lay out every hull repeatedly. Parse each timestamp once,
    // while continuing to evaluate age and distribution against the current clock.
    private static let times: NSCache<NSString, NSDate> = {
        let cache = NSCache<NSString, NSDate>()
        cache.countLimit = 2048
        return cache
    }()
    private static func parsed(_ value: String?) -> Date? {
        guard let value else { return nil }
        if let prior = times.object(forKey: value as NSString) { return prior as Date }
        guard let time = LooseDate.parse(value) else { return nil }
        times.setObject(time as NSDate, forKey: value as NSString)
        return time
    }
    var lastHeard: Date? { Self.parsed(last_heard) }
    var positionTime: Date? {
        guard let at = Self.parsed(fix_at), let lastHeard, at <= lastHeard else { return nil }
        return at
    }
    var firstHeard: Date? { LooseDate.parse(first_heard) }
    var pastVisit: Bool { presence == "left" }
    var visitLabel: String {
        guard let lastHeard else { return "Past visit" }
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated).year()
        style.timeZone = TimeZone(identifier: "America/St_Barthelemy") ?? .gmt
        return "Past visit · " + lastHeard.formatted(style)
    }
    var hasRateProfile: Bool {
        weeklyRate != nil && photo_credit != nil && !photoURLs.isEmpty &&
        (charter_status == "offered" || charter_company != nil)
    }
    // The public "heard_here" state lasts 48 hours. It is not a live position.
    var heardLately: Bool {
        guard presence == "heard_here", let age = AsOf.ageHours(positionTime ?? lastHeard) else { return false }
        return age >= 0 && age < 24
    }
    private static let signalClock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = IslandDay.zone
        f.dateFormat = "d MMM, HH:mm"
        return f
    }()
    static func signalTime(_ date: Date?) -> String {
        guard let date else { return "time unknown" }
        return signalClock.string(from: date)
    }
    var signalLabel: String { "Last signal · " + Self.signalTime(lastHeard) }
    var positionLabel: String {
        guard canMarkIsland, let positionTime else { return signalLabel }
        return "Position · " + Self.signalTime(positionTime)
    }
    /// Project the centre from AIS A, B, C, D in metres. MapKit coordinates
    /// stay on the original radio point. An unverified offset is never used.
    func centreOffset(turn: Angle, scale: Double) -> CGSize {
        guard let d = ais_reference_m, d.count == 4,
              d[0] > 0 || d[2] > 0, (0..<511).contains(d[0]), (0..<511).contains(d[1]),
              (0..<63).contains(d[2]), (0..<63).contains(d[3]),
              let length_m, let beam_m, beam_m > 0, beam_m < length_m,
              Double(d[0]+d[1]) == length_m, Double(d[2]+d[3]) == beam_m else { return .zero }
        let along = Double(d[0]-d[1]) * 0.5, across = Double(d[3]-d[2]) * 0.5
        let c = cos(turn.radians), s = sin(turn.radians)
        return CGSize(width:(along*s+across*c)*scale, height:(across*s-along*c)*scale)
    }
    var metres: Double { length_m ?? 0 }

    /// Keep a position when one of the fields for a directional mark is missing.
    /// AIS heading is laid out relative to true north. Course is not a substitute.
    var trueHeading: Double? {
        guard let heading, (0..<360).contains(heading) else { return nil }
        return heading
    }
    var mapDimensions: (length: Double, beam: Double, plan: String?)? {
        if let plan = model_plan_url, let url = URL(string: plan), let hull = modelURL,
           url.lastPathComponent.range(of: #"^(imo|mmsi)[0-9]+-plan-[a-f0-9]{12}\.png$"#, options: .regularExpression) != nil,
           url.lastPathComponent.split(separator: "-").first == hull.lastPathComponent.split(separator: "-").first,
           hull.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent).absoluteString == plan,
           let length = model_plan_length_m, let beam = model_plan_beam_m,
           length.isFinite, length > beam, beam > 0 {
            return (length,beam,plan)
        }
        guard let length = length_m, let beam = beam_m, (24...200).contains(length), beam > 0, beam < length else { return nil }
        return (length,beam,nil)
    }
    var modelURL: URL? {
        guard let raw = model_url, let url = URL(string: raw) else { return nil }
        let file = url.lastPathComponent
        let folder = Config.supabaseURL.appendingPathComponent("storage/v1/object/public/concierge-media/yachts/models")
        guard file.range(of: #"^(imo|mmsi)[0-9]+-[a-f0-9]{12}\.usdz$"#, options: .regularExpression) != nil,
              folder.appendingPathComponent(file).absoluteString == raw else { return nil }
        return url
    }
    var shape: String {
        [length_m.map { "\(Int($0.rounded())) m" },
         rig == "sail" ? "sailing yacht" : "motor yacht",
         flag.flatMap { Locale.current.localizedString(forRegionCode: $0) }.map { "\($0) flag" }]
            .compactMap { $0 }.joined(separator: " · ")
    }
    /// Source names without their addresses, each once; the sheet carries the addresses.
    static func creditNames(_ rows: [IslandVessel]) -> String {
        var names: [String] = []
        for credit in Set(rows.compactMap(\.position_credit)).sorted() {
            let bare = credit.replacingOccurrences(of: #"\s*\(https?://[^)]*\)"#, with: "", options: .regularExpression)
            for part in bare.components(separatedBy: ". ") {
                let name = part.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                if !name.isEmpty && !names.contains(name) { names.append(name) }
            }
        }
        return names.joined(separator: ", ")
    }
    /// The words follow how strongly the source says it.
    var ownerLabel: String {
        switch owner_wording {
        case "linked": "Reportedly linked to"
        case "associated": "Associated in reports with"
        default: "Reported owner"
        }
    }
    var photoURLs: [URL] { (photos ?? []).compactMap(URL.init(string:)) }
    /// "Feadship, 2024" for the list and the first line of the facts.
    var yard: String? {
        let words = [builder, built.map(String.init)].compactMap { $0 }
        return words.isEmpty ? nil : words.joined(separator: ", ")
    }
    /// The weekly rate as printed: one figure, or low to high season.
    var weeklyRate: String? {
        guard let rate_currency, let low = rate_low ?? rate_high else { return nil }
        let style = IntegerFormatStyle<Int>.Currency(code: rate_currency).precision(.fractionLength(0))
        guard let high = rate_high, high > low else { return low.formatted(style) }
        return "\(low.formatted(style)) – \(high.formatted(style))"
    }
    var rateNote: String {
        rate_season == "summer" ? "a week in summer, before expenses" : "a week in winter, before expenses"
    }
    var sleeps: String? {
        guard let guests else { return nil }
        return cabins.map { "\(guests) in \($0) cabins" } ?? "\(guests)"
    }
    /// "At least 5 winters": a floor, and only worth saying from two up.
    var seasonsLine: String? {
        guard let n = seasons_at_least, n > 1 else { return nil }
        return "At least \(n) winters at St Barth"
    }
    var sourceDay: String? { Self.day(owner_source_date) }
    static func day(_ raw: String?) -> String? {
        guard let raw, let d = LooseDate.parse(raw) else { return nil }
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMM yyyy"
        return f.string(from: d)
    }
    /// "Open Waters AIS (https://…). AISHub (https://…)" with each name as the link to its own page.
    static func linked(_ credit: String) -> AttributedString {
        var out = AttributedString()
        for match in credit.matches(of: /([^.()]+?)\s*\((https?:\/\/[^)\s]+)\)/) {
            var name = AttributedString(match.1.trimmingCharacters(in: .whitespaces))
            name.link = URL(string: String(match.2))
            name.underlineStyle = .single
            if !out.characters.isEmpty { out += AttributedString(", ") }
            out += name
        }
        return out.characters.isEmpty ? AttributedString(credit) : out
    }
}

/// One sentence a publication supports, in our words, with its page.
struct VesselStory: Codable, Hashable {
    let text: String
    let source: String?
    let url: String?
}

/// How the map lies under the yachts, kept apart so a pinch redraws only them.
@Observable final class MapGround {
    var pointsPerMetre = 0.0
    var heading = 0.0
    /// Where the camera is now, step by step, and where it last came to rest.
    var frame: MapFrame?
    var rested: MapFrame?
    /// The prices drawn beside the villas, and whose each one is.
    @ObservationIgnored var prices: [(plate:CGRect,villa:IslandPin)] = []
}

/// At a flat pitch, MapKit's Mercator coordinates map linearly to screen
/// points. Use the completed camera's rect and heading together. Asking an
/// old MapProxy for a just-zoomed camera can return no projected addresses.
struct MapFrame: Equatable {
    let centre: MKMapPoint
    let box: MKMapRect
    let angle: Double

    init(_ value:MapCameraUpdateContext) {
        centre = MKMapPoint(x:value.rect.midX, y:value.rect.midY)
        box = value.rect
        angle = value.camera.heading * .pi / 180
    }
    static func == (a:Self,b:Self) -> Bool {
        a.angle == b.angle && MKMapRectEqualToRect(a.box,b.box)
    }
    private func scale(_ size:CGSize) -> Double {
        guard size.width > 0, size.height > 0, !box.isEmpty else { return 0 }
        return (size.width*abs(cos(angle)) + size.height*abs(sin(angle))) / box.width
    }
    func pointsPerMetre(in size:CGSize) -> Double {
        scale(size) * MKMapPointsPerMeterAtLatitude(centre.coordinate.latitude)
    }
    func point(_ at:CLLocationCoordinate2D,in size:CGSize) -> CGPoint? {
        let scale = scale(size)
        guard scale > 0 else { return nil }
        let c = cos(angle), s = sin(angle), point = MKMapPoint(at)
        let x = point.x-centre.x, y = point.y-centre.y
        return CGPoint(x:size.width/2 + scale*(x*c+y*s),y:size.height/2 + scale*(y*c-x*s))
    }
    func coordinate(_ at:CGPoint,in size:CGSize) -> CLLocationCoordinate2D? {
        let scale = scale(size)
        guard scale > 0 else { return nil }
        let c = cos(angle), s = sin(angle), x = (at.x-size.width/2)/scale, y = (at.y-size.height/2)/scale
        return MKMapPoint(x:centre.x + x*c-y*s,y:centre.y + x*s+y*c).coordinate
    }
    func project(_ spots:[(id:String,at:CLLocationCoordinate2D)],in size:CGSize) -> [String:CGPoint] {
        var projected: [String:CGPoint] = [:]
        for spot in spots { projected[spot.id] = point(spot.at,in:size) }
        return projected
    }
}

/// A chart symbol, distinct from a photographic cutout or a model. Centre
/// it on the report. The transmitted point is never shifted towards shore.
private struct HeadingMark: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x:r.midX, y:r.minY))
        p.addLine(to: CGPoint(x:r.maxX, y:r.height * 0.225))
        p.addLine(to: CGPoint(x:r.maxX, y:r.maxY))
        p.addLine(to: CGPoint(x:r.minX, y:r.maxY))
        p.addLine(to: CGPoint(x:r.minX, y:r.height * 0.225))
        p.closeSubpath()
        return p
    }
}

/// A real plan where available, a scaled directional symbol otherwise.
/// If a report cannot support rotation, keep the mark neutral.
struct VesselMark: View {
    let vessel: IslandVessel
    var named = false
    var ground: MapGround?
    private var side: CGFloat { vessel.metres >= 60 ? 26 : vessel.metres >= 40 ? 21 : 16 }
    var body: some View {
        mark.overlay(alignment: .bottom) {
            if named {
                Text(vessel.title).font(.caption2.weight(.semibold)).foregroundStyle(.black).fixedSize()
                    .padding(.horizontal, 6).padding(.vertical, 2).background(.white, in: Capsule())
                    .offset(y: 16).accessibilityHidden(true)
            }
        }
    }
    private var arrow: some View {
        HeadingMark()
            .fill(named ? Color(red:0.03,green:0.23,blue:0.39) : Color(red:0.04,green:0.39,blue:0.49))
            .overlay(HeadingMark().stroke(.white,style:.init(lineWidth:1,lineJoin:.round)))
    }
    @ViewBuilder private var mark: some View {
        if let ground, let heading = vessel.trueHeading, let size = vessel.mapDimensions,
           size.length * ground.pointsPerMetre >= 18, size.beam * ground.pointsPerMetre >= 4 {
            let long = size.length * ground.pointsPerMetre, wide = size.beam * ground.pointsPerMetre
            let turn = Angle.degrees(heading - ground.heading)
            let c = abs(cos(turn.radians)), s = abs(sin(turn.radians))
            let delta = vessel.centreOffset(turn:turn,scale:ground.pointsPerMetre)
            Group {
                if let plan = size.plan, long >= 36 {
                    CachedAsyncImage(url: NukeImage.thumb(plan, width: 260, quality: 90)) {
                        $0.resizable()
                    } placeholder: { arrow }
                } else {
                    arrow
                }
            }
            .frame(width: wide, height: long)
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            .rotationEffect(turn)
            .offset(delta)
            .frame(width: max(28, long * s + wide * c + 2 * abs(delta.width)),
                   height: max(28, long * c + wide * s + 2 * abs(delta.height)))
            .overlay {
                if named {
                    Circle().fill(.black).stroke(.white, lineWidth:1).frame(width:5,height:5)
                }
            }
            .opacity(vessel.heardLately ? 1 : 0.55)
            .contentShape(Rectangle())
        } else { symbol }
    }
    private var symbol: some View {
        Image(systemName: vessel.rig == "sail" ? "sailboat.fill" : "ferry.fill")
            .font(.system(size: side * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(Color(red: 0.07, green: 0.24, blue: 0.42), in: Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
            .opacity(vessel.heardLately ? 1 : 0.55)
            .frame(minWidth: 28, minHeight: 28)
            .contentShape(Circle())
    }
}

/// The same hull from far out: a dot, still sized by length.
struct VesselDot: View {
    let vessel: IslandVessel
    private var side: CGFloat { vessel.metres >= 60 ? 10 : vessel.metres >= 40 ? 8 : 6 }
    var body: some View {
        Circle().fill(.white).frame(width: side, height: side)
            .overlay(Circle().strokeBorder(Color(red: 0.07, green: 0.24, blue: 0.42), lineWidth: 1.5))
            .opacity(vessel.heardLately ? 1 : 0.55)
            .frame(width: 22, height: 22).contentShape(Circle())
    }
}

/// Photos of one yacht or villa, one per swipe, with whose page they are on.
struct PhotoPages: View {
    let urls: [URL]
    let title: String
    let credit: String?
    let id: String
    @State private var page: URL?
    /// Pictures that can't be had any more. The page closes up over them.
    @State private var gone = Set<URL>()
    var body: some View {
        let shown = urls.filter { !gone.contains($0) }
        if !shown.isEmpty {
            let at = page.flatMap(shown.firstIndex(of:)) ?? 0
            VStack(alignment: .leading, spacing: 6) {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(shown, id: \.self) { url in
                            Color.secondary.opacity(0.12)
                                .overlay {
                                    CachedAsyncImage(url: url.shown(440), onFailure: { gone.insert(url) }) { $0.resizable().scaledToFill() }
                                        placeholder: { ProgressView() }
                                }
                                .clipped()
                                .containerRelativeFrame(.horizontal)
                        }
                    }.scrollTargetLayout()
                }
                .scrollIndicators(.hidden).scrollTargetBehavior(.paging).scrollPosition(id: $page)
                .aspectRatio(1200.0 / 779.0, contentMode: .fit)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Photo \(at + 1) of \(shown.count), \(title)")
                .accessibilityAdjustableAction { move in
                    page = shown[min(max(at + (move == .increment ? 1 : -1), 0), shown.count - 1)]
                }
                .accessibilityIdentifier(id)
                HStack {
                    if let credit { Text((shown.count == 1 ? "Photo: " : "Photos: ") + credit) }
                    Spacer()
                    if shown.count > 1 { Text("\(at + 1) of \(shown.count)").monospacedDigit() }
                }.font(.caption2).foregroundStyle(.secondary).padding(.horizontal, Edition.margin)
            }
        }
    }
}

/// The end of a list row: the picture of what it opens, or a chevron when there is none or it can't be had.
/// The words of every row then start on the same edge.
struct Face: View {
    let photo: URL?
    /// Where it stands, for a beach: seen from above it needs no photograph.
    var above: (lat: Double, lon: Double)?
    @State private var gone = false
    static let width: CGFloat = 104, height: CGFloat = 70
    var body: some View {
        if let photo, !gone {
            framed { CachedAsyncImage(url: photo.shown(Self.width), onFailure: { gone = true }) { $0.resizable().scaledToFill() }
                placeholder: { Color.clear } }
        } else if let above {
            framed { FromAbove(lat: above.lat, lon: above.lon) }
        } else {
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }
    private func framed(@ViewBuilder _ picture: () -> some View) -> some View {
        Color.secondary.opacity(0.12).frame(width: Self.width, height: Self.height).overlay(content: picture)
            .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
    }
}

/// A yacht's page: her model or her photographs, her name, the last signal, the charter if there is one, her year here,
/// then what is published about her, each with its source.
struct VesselSheet: View {
    let vessel: IslandVessel
    let show: (IslandVessel) -> Void
    @State private var asks = false
    @State private var named = false
    private var offered: Bool { vessel.charter_status == "offered" || vessel.charter_company != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let model = vessel.modelURL { ExteriorModelView(vessel: vessel, url: model).id(model) } else { photos }
                VStack(alignment: .leading, spacing: 0) {
                    PageHead(title: vessel.title, line: vessel.shape, id: "vessel.title", passed: $named)
                    signal.padding(.top, 12)
                    if offered { charter }
                }.padding(.horizontal, Edition.margin).padding(.top, 18)
                if vessel.modelURL != nil { photos.padding(.top, 26) }
                VStack(alignment: .leading, spacing: 0) {
                    year
                    stories
                    details
                    if let owner = vessel.reported_owner {
                        PagePart(label: "Ownership", note: "As published. This doesn’t say who is aboard.") {
                            LabeledContent(vessel.ownerLabel, value: owner).accessibilityIdentifier("vessel.owner")
                            if let source = vessel.owner_source {
                                page([source, vessel.sourceDay].compactMap { $0 }.joined(separator: ", "), vessel.owner_source_url).padding(.top, 8)
                            }
                        }
                    }
                    if vessel.toys != nil || vessel.tenders != nil {
                        PagePart(label: "Toys and tenders", gap: 10) {
                            if let toys = vessel.toys, !toys.isEmpty { Text(toys.joined(separator: " · ")) }
                            ForEach(vessel.tenders ?? [], id: \.self) { Text($0) }
                        }
                    }
                    if vessel.charter_status == "not_offered" && !offered { notOffered }
                    heard
                }.padding(.horizontal, Edition.margin).padding(.bottom, 32)
            }
            .labeledContentStyle(PageFacts())
        }
        .background(Color.roomBackground)
        .pageBar(vessel.title, named: named, shares: SharedPage(vessel))
        .accessibilityIdentifier("vessel.sheet")
        .toolbar {
            if vessel.canMarkIsland {
                ToolbarItem(placement: .primaryAction) {
                    Button { show(vessel) } label: { Image(systemName: "map") }
                        .accessibilityLabel("Show last reported position").accessibilityIdentifier("vessel.map")
                }
            }
        }
        .sheet(isPresented: $asks) { NavigationStack { VesselRequest(vessel: vessel) } }
    }

    @ViewBuilder private var photos: some View {
        if !vessel.photoURLs.isEmpty {
            PhotoPages(urls: vessel.photoURLs, title: vessel.title, credit: vessel.photo_credit, id: "vessel.photos")
        }
    }

    @ViewBuilder private var signal: some View {
        if vessel.pastVisit {
            Text(vessel.visitLabel).font(.subheadline.weight(.medium)).accessibilityIdentifier("vessel.pastVisit")
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(vessel.positionLabel + " island time").font(.subheadline.weight(.medium))
                if vessel.positionTime != nil, vessel.positionTime != vessel.lastHeard {
                    Text(vessel.signalLabel).font(.caption).foregroundStyle(.secondary)
                }
                if vessel.canMarkIsland, let fix = vessel.coordinate {
                    Text(String(format: "%.5f° N   %.5f° W", fix.latitude, -fix.longitude)
                         + (vessel.trueHeading.map { String(format: "   ·   %.0f° true", $0) } ?? ""))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text("The yacht may have moved.").font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("vessel.signal")
        }
    }

    @ViewBuilder private var year: some View {
        if let marks = vessel.year_marks, let ends = vessel.year_ends.flatMap({ LooseDate.parse($0) }) {
            PagePart(label: "Last 365 days", note: "Days its own radio was heard. Not heard doesn’t mean away.", gap: 14) {
                VesselYear(marks: Array(marks), ends: ends)
                if let line = vessel.seasonsLine {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(vessel.season_sources ?? [], id: \.self) { season in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(season.line).font(.subheadline)
                                    if let source = season.source { page(source, season.url) }
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                    } label: { Text(line).font(.subheadline.weight(.semibold)).foregroundStyle(Color.roomInk) }
                    .accessibilityIdentifier("vessel.seasons")
                }
            }
        }
    }

    private var charter: some View {
        PagePart(label: "Charter", gap: 12) {
            if let rate = vessel.weeklyRate {
                VStack(alignment: .leading, spacing: 2) {
                    Text(rate).font(.avenir(20, .semibold)).monospacedDigit()
                    Text(vessel.rateNote).font(.caption).foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine).accessibilityIdentifier("vessel.rate")
            } else if vessel.charter_status == "offered" {
                Text("Offered for charter, rate on request").font(.subheadline)
            }
            HouseButton(title: "Ask about a charter") { Haptics.press(); asks = true }.accessibilityIdentifier("vessel.ask")
            if let company = vessel.charter_company {
                LabeledContent("Broker") { page(company, vessel.charter_source_url) }
            }
        }
    }

    private var notOffered: some View {
        PagePart(label: "Charter", gap: 10) {
            Text("Not offered for charter").font(.subheadline)
            if let source = vessel.profile_source { page(source, vessel.profile_source_url) }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("vessel.private")
    }

    @ViewBuilder private var stories: some View {
        if let stories = vessel.stories, !stories.isEmpty {
            PagePart(label: "As reported", gap: 14) {
                ForEach(stories, id: \.self) { story in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(story.text).fixedSize(horizontal: false, vertical: true)
                        if let source = story.source { page(source, story.url) }
                    }
                }
            }.accessibilityElement(children: .contain).accessibilityIdentifier("vessel.stories")
        }
    }

    @ViewBuilder private var details: some View {
        let names = vessel.former_names?.filter { $0.caseInsensitiveCompare(vessel.title) != .orderedSame } ?? []
        let known = vessel.yard != nil || vessel.refit != nil || !names.isEmpty || vessel.exterior_designer != nil || vessel.interior_designer != nil
            || vessel.sleeps != nil || vessel.crew != nil || vessel.gross_tons != nil || vessel.top_speed_kn != nil || vessel.support_vessel_to != nil
        if known {
            PagePart(label: "The yacht") {
                if let yard = vessel.yard { LabeledContent("Built", value: yard) }
                if let refit = vessel.refit { LabeledContent("Refit", value: String(refit)) }
                if !names.isEmpty { LabeledContent("Formerly", value: names.joined(separator: ", ")) }
                if let who = vessel.exterior_designer { LabeledContent("Exterior", value: who) }
                if let who = vessel.interior_designer { LabeledContent("Interior", value: who) }
                if let sleeps = vessel.sleeps { LabeledContent("Guests", value: sleeps) }
                if let crew = vessel.crew { LabeledContent("Crew", value: "\(crew)") }
                if let tons = vessel.gross_tons { LabeledContent("Volume", value: "\(tons.formatted()) GT") }
                if let speed = vessel.top_speed_kn { LabeledContent("Top speed", value: "\(speed.formatted()) knots") }
                if let main = vessel.support_vessel_to { LabeledContent("Reported support vessel to", value: main) }
                if let source = vessel.profile_source {
                    page([source, IslandVessel.day(vessel.profile_read_date).map { "read \($0)" }].compactMap { $0 }.joined(separator: ", "),
                         vessel.profile_source_url).padding(.top, 8)
                }
            }
        }
    }

    private var heard: some View {
        PagePart(label: "Heard here") {
            if let first = vessel.firstHeard {
                LabeledContent(vessel.pastVisit ? "First heard on that visit" : "First heard this visit",
                               value: IslandDay.label(IslandDay.key(first), "d MMM yyyy"))
            }
            if let before = LooseDate.parse(vessel.previous_visit) {
                LabeledContent("Visit before that", value: IslandDay.label(IslandDay.key(before), "d MMM yyyy"))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(vessel.coordinate == nil ? "Heard by the yacht’s own radio signal." : "Position from the yacht’s own radio signal.")
                if let credit = vessel.position_credit { Text(IslandVessel.linked(credit)).tint(Color.roomInkSoft) }
            }.font(.caption).foregroundStyle(.secondary).padding(.top, 10)
        }
    }

    /// Where a line comes from: the publication, underlined when its page can be opened.
    @ViewBuilder private func page(_ label: String, _ address: String?) -> some View {
        if let url = address.flatMap(URL.init(string:)) {
            Link(destination: url) { Text(label).font(.footnote).underline().foregroundStyle(Color.roomInkSoft) }
        } else { Text(label).font(.footnote).foregroundStyle(.secondary) }
    }
}

/// One yacht in a line: her photograph, size, yard, winters and reported owner.
/// One yacht or villa in a list: its picture, its name, whether it turns in 3D, and what is known, a line each.
struct FaceRow: View {
    let photo: URL?
    let title: String
    var turns = false
    let lines: [String]
    /// What a night costs, under the first line and darker than the rest.
    var price: String?
    var body: some View {
        let said = lines.filter { !$0.isEmpty }
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(title).font(.headline)
                    if turns {
                        Text("3D").font(.caption2.weight(.bold)).foregroundStyle(Color.roomRed)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.roomRed.opacity(0.08), in: Capsule())
                    }
                }
                ForEach(said.prefix(1), id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                if let price { Text(price).font(.caption.weight(.semibold)).monospacedDigit() }
                ForEach(said.dropFirst(), id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            Face(photo: photo)
        }.contentShape(Rectangle())
    }
}

struct VesselRow: View {
    let vessel: IslandVessel
    var body: some View {
        FaceRow(photo: vessel.photoURLs.first, title: vessel.title, turns: vessel.modelURL != nil,
                lines: [[vessel.length_m.map { "\(Int($0.rounded())) m" }, vessel.yard].compactMap { $0 }.joined(separator: " · "),
                        vessel.pastVisit ? vessel.visitLabel : vessel.seasonsLine ?? "",
                        vessel.pastVisit ? "" : vessel.positionLabel,
                        vessel.reported_owner.map { "\(vessel.ownerLabel) \($0)" } ?? ""])
    }
}

/// On a page of its own a list lies on the guide's paper, line by line, like the pages beside it.
private struct PagedList: ViewModifier {
    let paged: Bool
    func body(content: Content) -> some View {
        if paged { content.listStyle(.plain).scrollContentBackground(.hidden).background(Color.roomBackground) } else { content }
    }
}

/// Every yacht on the map, longest first or by winters here, all or only those for charter.
struct VesselList: View {
    let vessels: [IslandVessel]
    let show: (IslandVessel) -> Void
    /// On a page it uses that page's back button. Over the map it brings its own bar.
    let paged: Bool
    @State private var opened: IslandVessel?
    @State private var byWinters = false
    @State private var charterOnly = false
    private enum SectionChoice: Hashable { case recent, models, past }
    @State private var choice: SectionChoice
    init(vessels: [IslandVessel], paged: Bool = false, show: @escaping (IslandVessel) -> Void) {
        self.vessels = vessels
        self.paged = paged
        self.show = show
        _choice = State(initialValue: vessels.isEmpty ? .past : .recent)
    }
    @State private var query = ""
    @State private var past: [IslandVessel] = []
    @State private var pastError = false
    @State private var loadingPast = false

    // Fetch only published exteriors. These positions never enter the map or
    // its saved position cache, even when the signal feed is offline.
    private func loadPast() async {
        guard !loadingPast else { return }
        loadingPast = true
        pastError = false
        defer { loadingPast = false }
        do {
            let bytes = try await IslandREST.get(IslandEndpoint.vessels, query: [
                .init(name: "select", value: IslandVessel.columns),
                .init(name: "presence", value: "eq.left"),
                .init(name: "model_url", value: "not.is.null"),
                .init(name: "order", value: "last_heard.desc"),
                .init(name: "limit", value: "500")
            ])
            let rows = try JSONDecoder().decode([IslandVessel].self, from: bytes)
            if !Task.isCancelled { past = rows.filter { $0.pastVisit && $0.modelURL != nil } }
        } catch {
            if !Task.isCancelled {
                pastError = true
                Diagnostics.degraded("past yacht models", subject: IslandEndpoint.vessels, error)
            }
        }
    }

    private var modelCount: Int { vessels.filter { $0.modelURL != nil }.count }
    private var rows: [IslandVessel] {
        let source = choice == .past ? past : vessels
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return source.filter { v in
            (choice != .models || v.modelURL != nil) &&
            (!charterOnly || v.charter_status == "offered" || v.charter_company != nil) &&
            (needle.isEmpty || ([v.title, v.yard ?? ""] + (v.former_names ?? [])).contains {
                $0.localizedStandardContains(needle)
            })
        }
            .sorted { a, b in
                let x = a.seasons_at_least ?? 0, y = b.seasons_at_least ?? 0
                return byWinters && x != y ? x > y : a.metres > b.metres
            }
    }
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        if paged { list.toolbarVisibility(.visible, for: .navigationBar) }
        else {
            NavigationStack {
                list.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            }
            .accessibilityIdentifier("vessel.list")
        }
    }

    private var list: some View {
            List(rows) { v in
                Button { opened = v } label: {
                    VesselRow(vessel: v)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(v.hasRateProfile ? "yachts.profile" : "yachts.row")
            }
            .modifier(PagedList(paged: paged))
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Yacht, former name or yard")
            .safeAreaInset(edge: .top, spacing: 0) {
                if !vessels.isEmpty && (modelCount > 0 || !past.isEmpty || pastError || choice == .past) {
                    Picker("Yacht models", selection: $choice) {
                        Text("Reports · \(vessels.count)").tag(SectionChoice.recent)
                        Text("3D only · \(modelCount)").tag(SectionChoice.models)
                        Text(past.isEmpty ? "Past visits" : "Past · \(past.count)").tag(SectionChoice.past)
                    }
                    .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 6)
                    .background(.bar)
                    .accessibilityIdentifier("yachts.models")
                }
            }
            .overlay {
                if choice == .past && loadingPast {
                    ProgressView("Opening past visits…")
                } else if choice == .past && pastError {
                    Button("Try past visits again") { Task { await loadPast() } }
                } else if choice == .past && past.isEmpty {
                    ContentUnavailableView("No past visits in 3D", systemImage: "ferry",
                        description: Text("No earlier yacht models are available right now."))
                } else if rows.isEmpty {
                    ContentUnavailableView("No yachts match", systemImage: "ferry",
                        description: Text("Change the search or filters to see more yachts."))
                }
            }
            .task { await loadPast() }
            .onChange(of: vessels.isEmpty) { _, empty in
                if empty { choice = .past }
            }
            .navigationTitle(paged ? "Yachts" : choice == .past ? "Past visits in 3D" : "Last reported positions")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $opened) { VesselSheet(vessel: $0, show: show) }
            .toolbar {
                ToolbarItem(placement: paged ? .topBarTrailing : .topBarLeading) {
                    Menu {
                        Picker("Order", selection: $byWinters) {
                            Text("Longest first").tag(false)
                            Text("Most winters here").tag(true)
                        }
                        Toggle("For charter only", isOn: $charterOnly)
                    } label: { Image(systemName: "line.3.horizontal.decrease") }
                    .accessibilityLabel("Sort and filter").accessibilityIdentifier("yachts.sort")
                }
            }
    }
}
