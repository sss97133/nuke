import SwiftUI
import CoreMotion

// The card foil.
//
// Postgres picks it (vehicle_card_foil, migration 20261202150000_card_foil_rules.sql), from rule rows, for every car
// with a model year, the way a card maker builds a print run:
//   set      the era by model year (card_foil_sets): Brass, Deco, Atomic, Wave, Stripe, Prism, X-Fractor, Speckle,
//            each its own pattern in CardFoil.metal;
//   ink      the make's badge or racing colour, else its country's racing colour (card_foil_inks);
//   cut      a hash of make and model turns and shifts the set's pattern, so no two models wear the same cut;
//   parallel the cited scarcity tier (card_foil_parallels over vehicle_card_scarcity): Base, Refractor,
//            Ink refractor, Gold, Superfractor, 1 of 1. Price never enters it.
// A live lot adds starlight on top until the hammer. The foil is printed on each photo (`cardFoil`), so it moves
// with the photo when the pager swipes; it is light only, keyed to the photo's luminance, and fades out under the
// price and the clock. Every set, parallel and ink is on show in Account → Card finishes (FoilGalleryView).

/// One row of vehicle_card_foil: what foil a car's card wears and the rule rows that chose it.
struct CardFoilRecipe: Decodable, Equatable, Hashable {
    let vehicleId: UUID
    let setKey: String
    let setName: String
    let pattern: Int
    let setRule: String?
    let setUrl: String?
    let ink: String
    let inkName: String
    let inkBasis: String
    let inkRule: String?
    let inkUrl: String?
    let cutDeg: Double
    let cutX: Double
    let cutY: Double
    let parallelKey: String
    let parallelName: String
    let sat: Double
    let inkAmount: Double
    let gold: Double
    let strength: Double
    let produced: Int?
    let tier: String
    let basis: String?
    let productionUrl: String?

    enum CodingKeys: String, CodingKey {
        case vehicleId = "vehicle_id", setKey = "set_key", setName = "set_name", pattern
        case setRule = "set_rule", setUrl = "set_url", ink, inkName = "ink_name", inkBasis = "ink_basis"
        case inkRule = "ink_rule", inkUrl = "ink_url", cutDeg = "cut_deg", cutX = "cut_x", cutY = "cut_y"
        case parallelKey = "parallel_key", parallelName = "parallel_name", sat, inkAmount = "ink_amount", gold, strength
        case produced, tier, basis, productionUrl = "production_url"
    }

    /// The ink as 0...1 RGB; silver when the hex does not parse.
    var inkRGB: SIMD3<Float> { Self.rgb(ink) }

    static func rgb(_ hex: String) -> SIMD3<Float> {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return SIMD3(0.75, 0.78, 0.8) }
        return SIMD3(Float((v >> 16) & 0xFF) / 255, Float((v >> 8) & 0xFF) / 255, Float(v & 0xFF) / 255)
    }

    /// "4,475 built", the run of the trim or of the model year; nil when no cited count.
    var builtText: String? {
        guard let produced else { return nil }
        let n = produced.formatted(.number)
        return basis == "trim" ? "\(n) built (trim)" : "\(n) built"
    }

    var tierLabel: String {
        switch tier {
        case "one_off": return "One-off"
        case "grail": return "Grail"
        case "ultra": return "Ultra"
        case "rare": return "Rare"
        case "uncommon": return "Uncommon"
        case "common": return "Common"
        default: return "Unrated"
        }
    }

    /// The card's foil in its words: "Wave · Bowtie gold · Refractor".
    var label: String { "\(setName) · \(inkName) · \(parallelName)" }

    /// The same car's foil with another set, parallel or ink (the gallery).
    func with(pattern: Int? = nil, setName: String? = nil, parallel: CardFoilParallel? = nil,
              ink: String? = nil, inkName: String? = nil) -> CardFoilRecipe {
        CardFoilRecipe(vehicleId: vehicleId, setKey: setKey, setName: setName ?? self.setName,
                       pattern: parallel?.pattern ?? pattern ?? self.pattern, setRule: setRule, setUrl: setUrl,
                       ink: ink ?? self.ink, inkName: inkName ?? self.inkName, inkBasis: inkBasis, inkRule: inkRule,
                       inkUrl: inkUrl, cutDeg: cutDeg, cutX: cutX, cutY: cutY,
                       parallelKey: parallel?.key ?? parallelKey, parallelName: parallel?.name ?? parallelName,
                       sat: parallel?.sat ?? sat, inkAmount: parallel?.inkAmount ?? inkAmount,
                       gold: parallel?.gold ?? gold, strength: parallel?.strength ?? strength,
                       produced: produced, tier: tier, basis: basis, productionUrl: productionUrl)
    }
}

/// Starlight for an open lot: 0.4 three days or more out, rising to 1 at the close; nil once it has ended or when
/// the close is unknown.
enum CardFoilLive {
    static func strength(endsAt: Date?, now: Date = ServerClock.now()) -> Double? {
        guard let endsAt else { return nil }
        let left = endsAt.timeIntervalSince(now)
        guard left > 0 else { return nil }
        let window: TimeInterval = 72 * 3600
        return 0.4 + 0.6 * (1 - min(left, window) / window)
    }
}

extension CardFoilRecipe {
    /// Starlight over an open lot is dress too: a card whose earned parallel is "none" (card_dress_tiers, plain) wears
    /// none of it, however close the clock.
    var earnsStarlight: Bool { parallelKey != "none" && strength > 0 }
}

/// Reads vehicle_card_foil. Calls made within 40 ms are sent as one read of up to 200 cars, so a grid of tiles is
/// one round trip. A car the reader has no row for (no model year) wears no foil.
@MainActor
enum CardFoilReads {
    private static var cache: [String: (recipe: CardFoilRecipe?, at: Date)] = [:]
    private static var waiting: [String: [CheckedContinuation<CardFoilRecipe?, Never>]] = [:]
    private static var flushing = false

    static func recipe(_ vehicleId: String?) async -> CardFoilRecipe? {
        guard let vehicleId, let uuid = UUID(uuidString: vehicleId) else { return nil }
        let id = uuid.uuidString.lowercased()
        if let hit = cache[id], hit.at.timeIntervalSinceNow > -3600 { return hit.recipe }
        return await withCheckedContinuation { k in
            waiting[id, default: []].append(k)
            guard !flushing else { return }
            flushing = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(40))
                await flush()
            }
        }
    }

    static func recipe(_ vehicleId: UUID?) async -> CardFoilRecipe? { await recipe(vehicleId?.uuidString) }

    /// The recipe already read for this car, with no wait (see VehicleBatchRead.cached).
    static func cached(_ vehicleId: UUID?) -> CardFoilRecipe? {
        guard let id = vehicleId?.uuidString.lowercased(), let hit = cache[id],
              hit.at.timeIntervalSinceNow > -3600 else { return nil }
        return hit.recipe
    }

    /// Reads ids before their cards ask (the feed's next page) in the same batched read; never waits and never
    /// re-reads an id that is cached or already in flight.
    static func prefetch(_ vehicleIds: [UUID]) {
        var added = false
        for uuid in vehicleIds {
            let id = uuid.uuidString.lowercased()
            if let hit = cache[id], hit.at.timeIntervalSinceNow > -3600 { continue }
            if waiting[id] != nil { continue }
            waiting[id] = []
            added = true
        }
        guard added, !flushing else { return }
        flushing = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            await flush()
        }
    }

    private static func flush() async {
        let batch = waiting
        waiting = [:]
        flushing = false
        let ids = Array(batch.keys)
        var found: [String: CardFoilRecipe] = [:]
        var read = Set<String>()
        for start in stride(from: 0, to: ids.count, by: 200) {
            let chunk = Array(ids[start..<min(start + 200, ids.count)])
            do {
                let rows: [CardFoilRecipe] = try await SupabaseService.client
                    .rpc("vehicle_card_foil", params: ["p_vehicle_ids": chunk])
                    .execute().value
                for r in rows { found[r.vehicleId.uuidString.lowercased()] = r }
                read.formUnion(chunk)
            } catch { continue }
        }
        if cache.count > 2000 { cache.removeAll() }
        for (id, ks) in batch {
            let r = found[id]
            if read.contains(id) { cache[id] = (r, .now) }   // a failed read is not cached: the next card asks again
            for k in ks { k.resume(returning: r) }
        }
    }
}

/// Where the light sits over the cards, from how the phone is held. One motion manager for the whole app,
/// running only while a foiled card is on screen or the work Live Activity wants the phone's tilt. It stops when
/// the app is not active, under Low Power Mode and when the phone runs hot, and it publishes a new light only when
/// the light has moved far enough to be seen, so a phone held still redraws nothing (every observer is a Metal
/// foil or a mark's reflection: redrawing them is the cost, not reading the sensor).
@MainActor @Observable
final class FoilLight {
    static let shared = FoilLight()
    /// Where the light rests when the phone does not move it (Reduce Motion, tiles, rows): upper left.
    nonisolated static let rest = CGPoint(x: -0.35, y: -0.5)
    /// -1...1 on each axis; the rest position puts the hotspot upper left.
    private(set) var vector = CGPoint(x: -0.35, y: -0.5)

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var reference: CMAttitude?
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var running = false
    /// The smoothed light before it is published; `vector` follows it in steps of at least `deadband`.
    @ObservationIgnored private var smooth = CGPoint(x: -0.35, y: -0.5)
    /// True while the app is inactive or in the background: no sensor, no redraw.
    @ObservationIgnored private var appPaused = false
    /// The Live Activity's reader (WorkLiveActivityController): gravity across the screen, x to the right and
    /// y toward the bottom edge, each -1...1. Not observed state: no view redraws when it is called.
    @ObservationIgnored private var tiltSink: ((Double, Double) -> Void)?

    /// Cards follow the phone at 30 Hz (half that when the phone is warm); the activity alone needs a few
    /// readings a second.
    nonisolated static let cardInterval: TimeInterval = 1.0 / 30.0
    nonisolated static let warmCardInterval: TimeInterval = 1.0 / 15.0
    nonisolated static let tiltInterval: TimeInterval = 1.0 / 5.0
    /// The light must travel this far (of its -1.4...1.4 range, about a third of a degree of tilt) before the
    /// cards redraw.
    nonisolated static let deadband: CGFloat = 0.015
    /// Smoothing per sample; 0.39 at 30 Hz settles like the 0.22 it replaced at 60 Hz.
    nonisolated static let smoothing: CGFloat = 0.39

    private init() {
        let center = NotificationCenter.default
        let reconcile: @Sendable (Notification) -> Void = { _ in
            Task { @MainActor in FoilLight.shared.refresh() }
        }
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            center.addObserver(forName: name, object: nil, queue: .main, using: reconcile)
        }
        for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in FoilLight.shared.setAppPaused(true) }
            }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in FoilLight.shared.setAppPaused(false) }
        }
    }

    /// Whether the sensor may run at all: the app is active, Low Power Mode is off and the phone is not hot.
    nonisolated static func mayRun(appPaused: Bool, lowPower: Bool, thermal: ProcessInfo.ThermalState) -> Bool {
        !appPaused && !lowPower && thermal.rawValue < ProcessInfo.ThermalState.serious.rawValue
    }

    /// How often the sensor reports for the most demanding reader.
    nonisolated static func interval(cards: Bool, thermal: ProcessInfo.ThermalState) -> TimeInterval {
        guard cards else { return tiltInterval }
        return thermal.rawValue >= ProcessInfo.ThermalState.fair.rawValue ? warmCardInterval : cardInterval
    }

    /// Whether the cards redraw for a light that has moved from `published` to `next`.
    nonisolated static func shouldPublish(from published: CGPoint, to next: CGPoint) -> Bool {
        hypot(next.x - published.x, next.y - published.y) >= deadband
    }

    private func setAppPaused(_ paused: Bool) {
        guard appPaused != paused else { return }
        appPaused = paused
        refresh()
    }

    func attach() {
        users += 1
        refresh()
    }

    func detach() {
        users = max(0, users - 1)
        if users == 0 { reference = nil }
        refresh()
    }

    /// Takes how the phone is held now as level: a page opened over other cards does not go by the level they took.
    func level() { reference = nil }

    /// Start handing the phone's tilt to `sink` (one reader at a time).
    func attachTilt(_ sink: @escaping (Double, Double) -> Void) {
        tiltSink = sink
        refresh()
    }

    func detachTilt() {
        tiltSink = nil
        refresh()
    }

    /// Runs the one motion manager while anything reads it and the phone can spare it, at the rate the most
    /// demanding reader needs; stops it otherwise.
    private func refresh() {
        let info = ProcessInfo.processInfo
        guard users > 0 || tiltSink != nil,
              Self.mayRun(appPaused: appPaused, lowPower: info.isLowPowerModeEnabled, thermal: info.thermalState) else {
            if running {
                motion.stopDeviceMotionUpdates()
                running = false
                reference = nil   // the next start measures level again
            }
            return
        }
        motion.deviceMotionUpdateInterval = Self.interval(cards: users > 0, thermal: info.thermalState)
        guard !running, motion.isDeviceMotionAvailable else { return }
        running = true
        smooth = vector
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] m, _ in
            guard let self, let m else { return }
            MainActor.assumeIsolated {
                // Gravity is in the phone's own frame (y toward the top edge); the screen's y runs down.
                self.tiltSink?(m.gravity.x, -m.gravity.y)
                guard self.users > 0 else { return }
                let a = m.attitude
                // How the phone is held when the first foiled card appears becomes level.
                if self.reference == nil { self.reference = a.copy() as? CMAttitude }
                if let r = self.reference { a.multiply(byInverseOf: r) }
                // About 8 degrees of tilt walks the light across the card.
                let tx = max(-1.4, min(1.4, -0.35 + a.roll * 4.0))
                let ty = max(-1.4, min(1.4, -0.5 + a.pitch * 4.0))
                self.smooth = CGPoint(x: self.smooth.x + (tx - self.smooth.x) * Self.smoothing,
                                      y: self.smooth.y + (ty - self.smooth.y) * Self.smoothing)
                // A phone held still jitters by far less than the deadband: nothing redraws.
                if Self.shouldPublish(from: self.vector, to: self.smooth) { self.vector = self.smooth }
            }
        }
    }
}

/// Prints the foil on a photo. Put it on the photo view itself (inside a pager page), never over the pager, so the
/// foil moves with its photo; the price and clock drawn above the photo stay clear of it.
struct CardFoilPrint: ViewModifier {
    let recipe: CardFoilRecipe?
    /// The starlight strength of an open lot (CardFoilLive), nil otherwise.
    var live: Double? = nil
    /// The photo's index in its pager: each photo is cut from another spot of the same sheet.
    var sheet: Int = 0
    /// A held light (the gallery's finger); nil follows the phone's tilt.
    var light: CGPoint? = nil
    /// False for tiles and rows: the light rests upper left, so a grid of cards never redraws as the phone moves.
    var moves = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tilt = FoilLight.shared
    @State private var attached = false

    func body(content: Content) -> some View {
        if let r = recipe, r.parallelKey != "base", r.parallelKey != "none" {
            let follows = moves && !reduceMotion && light == nil
            let v = light ?? (follows ? tilt.vector : FoilLight.rest)
            let ink = r.inkRGB
            let args: (Float, Float, Float, Float, Float, Float, Float, Float, Float) = (
                Float(r.pattern), Float(r.strength), Float(r.inkAmount), Float(r.sat), Float(r.gold),
                Float(r.cutDeg), Float(r.cutX), Float(r.cutY), Float(r.earnsStarlight ? live ?? 0 : 0))
            let sheet = Float(sheet)
            content
                .visualEffect { c, proxy in
                    c.colorEffect(ShaderLibrary.nukeFoilPhoto(
                        .float2(proxy.size), .float2(Float(v.x), Float(v.y)), .float(args.0), .float(args.1),
                        .float3(ink.x, ink.y, ink.z), .float(args.2), .float(args.3), .float(args.4),
                        .float3(args.5, args.6, args.7), .float(sheet), .float(args.8)))
                }
                .onAppear { if follows && !attached { attached = true; tilt.attach() } }
                .onDisappear { if attached { attached = false; tilt.detach() } }
        } else {
            content
        }
    }
}

extension View {
    /// The car's foil printed on this photo; nothing when there is no recipe.
    func cardFoil(_ recipe: CardFoilRecipe?, live: Double? = nil, sheet: Int = 0, light: CGPoint? = nil,
                  moves: Bool = true) -> some View {
        modifier(CardFoilPrint(recipe: recipe, live: live, sheet: sheet, light: light, moves: moves))
    }
}

/// A set, parallel or ink rule row, read straight from its table so a new row shows here without an app change.
struct CardFoilSet: Decodable, Identifiable { let key: String; let name: String; let pattern: Int; let rule: String
    let year_min: Int?; let year_max: Int?; var id: String { key } }
struct CardFoilParallel: Decodable, Identifiable {
    let tier: String; let key: String; let name: String; let pattern: Int?; let sat: Double
    let inkAmount: Double; let gold: Double; let strength: Double; let rule: String
    var id: String { tier }
    enum CodingKeys: String, CodingKey { case tier, key, name, pattern, sat, inkAmount = "ink_amount", gold, strength, rule }
}
struct CardFoilInk: Decodable, Identifiable { let id: Int; let ink: String; let ink_name: String; let rule: String }

/// Every set, parallel and ink on one real car, side by side, so the foils are judged on the phone and trimmed.
/// Drag on a card to move the light; let go and the phone's tilt takes it back.
struct FoilGalleryView: View {
    /// Cited 1970 Plymouth Barracudas, tried in turn so one failed read never leaves the gallery blank.
    static let sampleVehicles = ["907b8ac9-b2d4-45a3-91c6-449d98f107ce", "05ff0ddd-9486-4c73-808c-accf065862db",
                                 "dfcf579a-01b0-43c1-b295-9a0906ba7e41"]
    @State private var photo: URL?
    @State private var recipe: CardFoilRecipe?
    @State private var sets: [CardFoilSet] = []
    @State private var parallels: [CardFoilParallel] = []
    @State private var inks: [CardFoilInk] = []
    @State private var held: CGPoint?
    @State private var failed = false

    /// Screenshot loop: NUKE_DEBUG_FOIL_LIGHT="x,y" pins the light (the simulator has no tilt). DEBUG only.
    static var debugLight: CGPoint? {
        #if DEBUG
        let parts = (ProcessInfo.processInfo.environment["NUKE_DEBUG_FOIL_LIGHT"] ?? "").split(separator: ",").compactMap { Double($0) }
        if parts.count == 2 { return CGPoint(x: parts[0], y: parts[1]) }
        #endif
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.xl) {
                Text("Every car's card wears a foil cut for it in the database: the era picks the set, the make picks the ink, the model picks the cut, and the cited production count picks the parallel. Live lots add starlight until the hammer.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let recipe {
                    Text("This car: \(recipe.label)").font(.subheadline.weight(.semibold))
                    section("Sets, by era") {
                        ForEach(sets) { s in
                            tile(recipe.with(pattern: s.pattern, setName: s.name,
                                             parallel: parallels.first { $0.tier == "uncommon" }),
                                 title: s.name, rule: s.rule)
                        }
                    }
                    section("Parallels, by cited production") {
                        ForEach(parallels.filter { $0.tier != "unrated" }) { p in
                            tile(recipe.with(parallel: p), title: p.name, rule: p.rule)
                        }
                        tile(recipe, live: 0.9, title: "Starlight", rule: "Live lot: grows over the last 72 hours, gone at the hammer")
                    }
                    section("Inks, by make or country") {
                        ForEach(inks) { i in
                            tile(recipe.with(parallel: parallels.first { $0.tier == "rare" }, ink: i.ink, inkName: i.ink_name),
                                 title: i.ink_name, rule: i.rule)
                        }
                    }
                } else if failed {
                    Text("The foil rules couldn't be read. Pull to try again.").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .padding()
        }
        .navigationTitle("Card finishes")
        .refreshable { await load() }
        .task { await load() }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            Text(title).font(.headline)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: NukeSpace.md), GridItem(.flexible(), spacing: NukeSpace.md)],
                      alignment: .leading, spacing: NukeSpace.lg) { content() }
        }
    }

    private func tile(_ r: CardFoilRecipe?, live: Double? = nil, title: String, rule: String) -> some View {
        VStack(alignment: .leading, spacing: NukeSpace.xs) {
            Color(.secondarySystemFill)
                .aspectRatio(NukeSize.heroPhotoAspect, contentMode: .fit)
                .overlay { NukePhoto(url: photo, maxPixel: 720).cardFoil(r, live: live, light: held ?? Self.debugLight) }
                .clipShape(RoundedRectangle(cornerRadius: NukeRadius.hero, style: .continuous))
                .overlay {
                    GeometryReader { g in
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { d in
                                    held = CGPoint(x: d.location.x / max(g.size.width, 1) * 2 - 1,
                                                   y: d.location.y / max(g.size.height, 1) * 2 - 1)
                                }
                                .onEnded { _ in held = nil })
                    }
                }
                .accessibilityIdentifier("foil-\(title)")
            Text(title).font(.subheadline.weight(.semibold))
            Text(rule).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func load() async {
        failed = false
        async let s: [CardFoilSet]? = try? SupabaseService.client.from("card_foil_sets")
            .select("key,name,pattern,rule,year_min,year_max").is("retired_at", value: nil)
            .order("year_min", ascending: true, nullsFirst: true).execute().value
        async let p: [CardFoilParallel]? = try? SupabaseService.client.from("card_foil_parallels")
            .select("tier,key,name,pattern,sat,ink_amount,gold,strength,rule").order("strength").execute().value
        async let i: [CardFoilInk]? = try? SupabaseService.client.from("card_foil_inks")
            .select("id,ink,ink_name,rule").is("retired_at", value: nil).not("country", operator: .is, value: "null")
            .order("id").execute().value
        sets = await s ?? []; parallels = await p ?? []; inks = await i ?? []
        for attempt in 0..<3 where photo == nil || recipe == nil {
            for id in Self.sampleVehicles where photo == nil || recipe == nil {
                if recipe == nil { recipe = await CardFoilReads.recipe(id) }
                if photo == nil, let first = await ExploreCardReads.photos(id)?.first(where: { $0.image_url != nil }) {
                    photo = NukeImage.thumb(first.image_url, width: 1080)
                }
            }
            if photo == nil || recipe == nil { try? await Task.sleep(for: .seconds(1 + attempt)) }
        }
        failed = recipe == nil || sets.isEmpty
    }
}

#Preview("Card finishes") {
    NavigationStack { FoilGalleryView() }
}

/// A card's photo with the car's foil printed on it. The recipe is read in batches (CardFoilReads); a car the
/// reader has no row for, or a nil id, draws the photo plain.
struct NukeFoilPhoto: View {
    let url: URL?
    var maxPixel: CGFloat = RemoteImageCache.defaultMaxPixel
    let vehicleId: String?
    var live: Double? = nil
    var sheet = 0
    var moves = true
    @State private var recipe: CardFoilRecipe?

    var body: some View {
        NukePhoto(url: url, maxPixel: maxPixel)
            .cardFoil(recipe, live: live, sheet: sheet, moves: moves)
            .task(id: vehicleId) { recipe = await CardFoilReads.recipe(vehicleId) }
    }
}
