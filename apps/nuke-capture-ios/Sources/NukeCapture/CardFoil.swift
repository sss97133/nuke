import SwiftUI
import CoreMotion

// The card foils.
//
// Each finish answers one fact. Starlight: this lot is open right now; it gets stronger as the close nears and is
// gone at the hammer. The scarcity ladder: how many of this car were built, from a cited production row
// (vehicle_card_scarcity): refractor under 100,000, cracked ice under 10,000, etched gold under 1,000, Superfractor
// under 100. No cited row, no foil. Price never picks a foil. A foil is light only, drawn under the price, the
// clock and every other mark, so it never moves, hides or recolours information. Every finish is on show in
// Account → Card finishes (FoilGalleryView), so the ladder can be judged on the phone and trimmed.

/// What finish a card wears.
enum CardFinish: Equatable, CaseIterable {
    case starlight(strength: Double)
    case refractor, crackedIce, etchedGold, superfractor

    static var allCases: [CardFinish] { [.starlight(strength: 0.9), .refractor, .crackedIce, .etchedGold, .superfractor] }

    /// Starlight for an open lot: 0.4 three days or more out, rising to 1 at the close. Nil once it has ended
    /// or when the close is unknown.
    static func live(endsAt: Date?, now: Date = ServerClock.now()) -> CardFinish? {
        guard let endsAt else { return nil }
        let left = endsAt.timeIntervalSince(now)
        guard left > 0 else { return nil }
        let window: TimeInterval = 72 * 3600
        let toward = 1 - min(left, window) / window
        return .starlight(strength: 0.4 + 0.6 * toward)
    }

    /// The ladder rung for a cited production count; nil for common cars (100,000 or more) and unrated ones.
    static func scarcity(_ s: CardScarcity?) -> CardFinish? {
        switch s?.tier {
        case "uncommon": return .refractor
        case "rare": return .crackedIce
        case "ultra": return .etchedGold
        case "grail", "one_off": return .superfractor
        default: return nil
        }
    }

    /// Live lots wear starlight until the hammer; otherwise the car's scarcity rung.
    static func card(isLive: Bool, endsAt: Date?, scarcity: CardScarcity?, now: Date = ServerClock.now()) -> CardFinish? {
        (isLive ? live(endsAt: endsAt, now: now) : nil) ?? Self.scarcity(scarcity)
    }

    var strength: Double {
        switch self {
        case .starlight(let s): return s
        case .refractor: return 0.75
        case .crackedIce: return 0.85
        case .etchedGold: return 0.95
        case .superfractor: return 1
        }
    }

    /// The shader's pattern index (CardFoil.metal `pattern`).
    var kind: Float {
        switch self {
        case .starlight: return 0
        case .refractor: return 1
        case .crackedIce: return 2
        case .etchedGold: return 3
        case .superfractor: return 4
        }
    }

    var name: String {
        switch self {
        case .starlight: return "Starlight"
        case .refractor: return "Refractor"
        case .crackedIce: return "Cracked ice"
        case .etchedGold: return "Etched gold"
        case .superfractor: return "Superfractor"
        }
    }

    /// What earns it, in the card's words.
    var rule: String {
        switch self {
        case .starlight: return "Live lot: grows over the last 72 hours, gone at the hammer"
        case .refractor: return "Uncommon: 10,000 to 99,999 built"
        case .crackedIce: return "Rare: 1,000 to 9,999 built"
        case .etchedGold: return "Ultra: 100 to 999 built"
        case .superfractor: return "Grail: under 100 built"
        }
    }
}

/// One row of vehicle_card_scarcity: how many were built, the tier, and the cited production row behind it.
struct CardScarcity: Decodable, Equatable {
    let vehicleId: UUID
    let produced: Int
    let tier: String
    let basis: String
    let sourceUrl: String?

    enum CodingKeys: String, CodingKey {
        case vehicleId = "vehicle_id", produced, tier, basis, sourceUrl = "source_url"
    }

    /// "4,475 built", the run of the trim or of the model year.
    var builtText: String {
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
        default: return "Common"
        }
    }
}

@MainActor
enum CardScarcityReads {
    private static let cache = CoalescingCache<[CardScarcity]>(ttl: 3600, limit: 400)

    /// The car's cited scarcity, nil when no cited production row matches or the read fails.
    static func scarcity(_ vehicleId: UUID) async -> CardScarcity? {
        let id = vehicleId.uuidString.lowercased()
        do {
            let rows = try await cache.value(id) {
                try await SupabaseService.client
                    .rpc("vehicle_card_scarcity", params: ["p_vehicle_ids": [id]])
                    .execute().value as [CardScarcity]
            }
            return rows.first
        } catch { return nil }
    }
}

/// Where the light sits over the cards, from how the phone is held. One motion manager for the whole app,
/// running only while a foiled card is on screen, never under Reduce Motion or Low Power Mode.
@MainActor @Observable
final class FoilLight {
    static let shared = FoilLight()
    /// -1...1 on each axis; the rest position puts the hotspot upper left.
    private(set) var vector = CGPoint(x: -0.35, y: -0.5)

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var reference: CMAttitude?
    @ObservationIgnored private var users = 0

    func attach() {
        users += 1
        guard users == 1, motion.isDeviceMotionAvailable,
              !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 60.0
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] m, _ in
            guard let self, let a = m?.attitude else { return }
            MainActor.assumeIsolated {
                // How the phone is held when the first foiled card appears becomes level.
                if self.reference == nil { self.reference = a.copy() as? CMAttitude }
                if let r = self.reference { a.multiply(byInverseOf: r) }
                // About 8 degrees of tilt walks the light across the card.
                let tx = max(-1.4, min(1.4, -0.35 + a.roll * 4.0))
                let ty = max(-1.4, min(1.4, -0.5 + a.pitch * 4.0))
                self.vector = CGPoint(x: self.vector.x + (tx - self.vector.x) * 0.22,
                                      y: self.vector.y + (ty - self.vector.y) * 0.22)
            }
        }
    }

    func detach() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        motion.stopDeviceMotionUpdates()
        reference = nil
    }
}

/// The foil layer itself. Put it over a photo and under anything drawn on the photo.
struct CardFoilLayer: View {
    let finish: CardFinish
    /// Where the light sits when a finger holds it (the gallery); nil follows the phone's tilt.
    var light: CGPoint? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tilt = FoilLight.shared
    @State private var attached = false

    var body: some View {
        let v = light ?? (reduceMotion ? CGPoint(x: -0.35, y: -0.5) : tilt.vector)
        let strength = Float(finish.strength)
        let kind = finish.kind
        Rectangle()
            .fill(.white)
            .visualEffect { content, proxy in
                content.colorEffect(ShaderLibrary.nukeFoil(
                    .float2(proxy.size), .float2(Float(v.x), Float(v.y)), .float(strength), .float(kind)))
            }
            .blendMode(.plusLighter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { if !reduceMotion && !attached { attached = true; tilt.attach() } }
            .onDisappear { if attached { attached = false; tilt.detach() } }
    }
}

extension View {
    /// The finish over this view when it is set; nothing otherwise.
    @ViewBuilder func cardFoil(_ finish: CardFinish?) -> some View {
        if let finish {
            overlay { CardFoilLayer(finish: finish) }
        } else {
            self
        }
    }
}

/// Every finish on one real car, side by side, so the ladder is judged on the phone. Drag on a card to move the
/// light; let go and the phone's tilt takes it back.
struct FoilGalleryView: View {
    /// Cited 1970 Plymouth Barracudas (vehicle_production_data: 1970 Barracuda rows are cited) for the sample photo,
    /// tried in turn so one failed read never leaves the gallery blank.
    static let sampleVehicles = ["907b8ac9-b2d4-45a3-91c6-449d98f107ce", "05ff0ddd-9486-4c73-808c-accf065862db",
                                 "dfcf579a-01b0-43c1-b295-9a0906ba7e41"]
    @State private var photo: URL?
    @State private var held: CGPoint?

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
                Text("Each finish answers one fact about the car. Live lots wear starlight until the hammer. Other cars wear the rung their cited production count earns. Common and unrated cars stay plain.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: NukeSpace.md), GridItem(.flexible(), spacing: NukeSpace.md)],
                          alignment: .leading, spacing: NukeSpace.lg) {
                    ForEach(CardFinish.allCases, id: \.kind) { finish in
                        VStack(alignment: .leading, spacing: NukeSpace.xs) {
                            Color(.secondarySystemFill)
                                .aspectRatio(NukeSize.heroPhotoAspect, contentMode: .fit)
                                .overlay { NukePhoto(url: photo, maxPixel: 720) }
                                .overlay { CardFoilLayer(finish: finish, light: held ?? Self.debugLight) }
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
                                .accessibilityIdentifier("foil-\(finish.name)")
                            Text(finish.name).font(.subheadline.weight(.semibold))
                            Text(finish.rule).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Card finishes")
        .task {
            for attempt in 0..<3 where photo == nil {
                for id in Self.sampleVehicles where photo == nil {
                    if let first = await ExploreCardReads.photos(id)?.first(where: { $0.image_url != nil }) {
                        photo = NukeImage.thumb(first.image_url, width: 1080)
                    }
                }
                if photo == nil { try? await Task.sleep(for: .seconds(1 + attempt)) }
            }
        }
    }
}

#Preview("Card finishes") {
    NavigationStack { FoilGalleryView() }
}
