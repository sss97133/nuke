import SwiftUI

/// One print layer of a frame (card_frame_layers): where it sits on the 63 x 88 card, what it is made of, which zone
/// it belongs to and the fact or rule that sets it. Ordered bottom to top.
struct CardFrameLayer: Decodable, Equatable, Sendable, Identifiable {
    let frame_key: String
    let layer_key: String
    let ord: Int
    let zone_key: String?
    let material: String
    let x_mm: Double
    let y_mm: Double
    let w_mm: Double
    let h_mm: Double
    let driven_by: String
    let reasoning: String
    var id: String { frame_key + "." + layer_key }
}

/// The layer rows, read once per launch.
@MainActor
enum CardFrameLayers {
    private static var cached: [CardFrameLayer]?
    private static var loading: Task<[CardFrameLayer], Never>?

    static func all() async -> [CardFrameLayer] {
        if let cached { return cached }
        #if DEBUG
        // Screenshot loop: NUKE_DEBUG_CARD_LAYERS_FILE=<json> reads the rows from a file (a migration not yet deployed).
        if let path = ProcessInfo.processInfo.environment["NUKE_DEBUG_CARD_LAYERS_FILE"],
           let data = FileManager.default.contents(atPath: path),
           let rows = try? JSONDecoder().decode([CardFrameLayer].self, from: data) {
            cached = rows
            return rows
        }
        #endif
        if let loading { return await loading.value }
        let t = Task { () -> [CardFrameLayer] in
            (try? await SupabaseService.client.from("card_frame_layers")
                .select("frame_key,layer_key,ord,zone_key,material,x_mm,y_mm,w_mm,h_mm,driven_by,reasoning")
                .is("retired_at", value: nil)
                .order("ord")
                .execute().value) ?? []
        }
        loading = t
        let rows = await t.value
        loading = nil
        if !rows.isEmpty { cached = rows }
        return rows
    }

    /// A frame's layers: the frame's own rows and the ones every frame prints ('*'), bottom to top.
    nonisolated static func layers(_ frame: TradingCardFrame, in rows: [CardFrameLayer]) -> [CardFrameLayer] {
        rows.filter { $0.frame_key == frame.rawValue || $0.frame_key == "*" }.sorted { $0.ord < $1.ord }
    }
}

/// The zone map laid over a card: every layer row's box, outlined in its material's colour and labelled with its
/// zone (or its layer when it serves no zone). Read from card_frame_layers, so a box that misses the printed element
/// shows the rule row and the drawing disagree.
struct CardZoneMapOverlay: View {
    let frame: TradingCardFrame
    var materials: Set<String>? = nil
    @State private var rows: [CardFrameLayer] = []

    var body: some View {
        GeometryReader { g in
            let layout = CardImprintLayout(size: g.size)
            ZStack(alignment: .topLeading) {
                ForEach(CardFrameLayers.layers(frame, in: rows).filter { materials?.contains($0.material) ?? true }) { l in
                    let c = Self.color(l.material)
                    let box = layout.box(for: l)
                    Rectangle()
                        .strokeBorder(c, style: StrokeStyle(lineWidth: 1, dash: l.zone_key == nil ? [3, 2] : []))
                        .background(c.opacity(l.zone_key == nil ? 0 : 0.08))
                        .overlay(alignment: .topLeading) {
                            Text(l.zone_key ?? l.layer_key)
                                .font(.system(size: 7, weight: .bold).monospaced())  // native-first-allow: zone map labels on a 63x88 card
                                .foregroundStyle(.white)
                                .padding(.horizontal, 1)
                                .background(c)
                        }
                        .frame(width: max(1, box.width), height: max(1, box.height))
                        .offset(x: box.minX, y: box.minY)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task { rows = await CardFrameLayers.all() }
    }

    static func color(_ material: String) -> Color {
        switch material {
        case "board", "varnish": return .gray
        case "ink", "field": return .blue
        case "metal": return .orange
        case "plate": return .green
        case "window": return .purple
        case "type": return .red
        case "mark": return .pink
        case "foil": return .cyan
        default: return .yellow
        }
    }
}

/// The layer list for one frame: each layer bottom to top with its material, zone, the fact that sets it and why.
struct CardLayerList: View {
    let frame: TradingCardFrame
    @State private var rows: [CardFrameLayer] = []

    var body: some View {
        ForEach(CardFrameLayers.layers(frame, in: rows)) { l in
            VStack(alignment: .leading, spacing: NukeSpace.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Circle().fill(CardZoneMapOverlay.color(l.material)).frame(width: 8, height: 8)
                    Text(l.layer_key).font(.nukeDetail.weight(.semibold))
                    Spacer()
                    Text(l.material + (l.zone_key.map { " · " + $0 } ?? "")).font(.nukeDetail).foregroundStyle(.secondary)
                }
                Text(l.driven_by).font(.nukeDetail.monospaced()).foregroundStyle(.tertiary)
                Text(l.reasoning).font(.nukeDetail).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
        .task { rows = await CardFrameLayers.all() }
    }
}
