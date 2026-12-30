// Native model viewer for yacht and villa pages. Map and list rows use small stills.
// USDZ downloads are keyed by file version. A failed transfer leaves the rest of the page usable.

import SwiftUI
import RealityKit
import CryptoKit

/// Downloaded models, one file per version: the name carries the content's hash.
enum ExteriorModelFiles {
    private static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("vessel-models", isDirectory: true)
    }
    static func file(for url: URL, villa: VillaExterior?) async throws -> URL {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_NO_MODELS"] != nil { throw URLError(.notConnectedToInternet) }
        #endif
        let kept = folder.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: kept.path) { return kept }
        try Task.checkCancellation()
        let (temporary, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        let data = try Data(contentsOf: temporary, options: .mappedIfSafe)
        if let villa, data.count != villa.model_bytes { throw URLError(.cannotDecodeContentData) }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        // Yacht filenames carry twelve hexadecimal digits. Villa records carry the full digest.
        let expected = villa?.model_sha256 ?? String(url.deletingPathExtension().lastPathComponent.suffix(12))
        guard digest.hasPrefix(expected) else { throw URLError(.cannotDecodeContentData) }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Two pages can ask for the same file; the first file in place is as good as the second.
        do { try FileManager.default.moveItem(at: temporary, to: kept) }
        catch where FileManager.default.fileExists(atPath: kept.path) {}
        return kept
    }
    static func forget(_ url: URL) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(url.lastPathComponent)) }
}

/// Keep continuous interaction outside SwiftUI layout.
@MainActor final class ModelTurn {
    var angle: Float = -0.62
    var speed: Float = 0
    var drifts = false
    var held = false
    let pivot = Entity()
    var extents = SIMD3<Float>.zero
    private var drawnAngle: Float?

    func step(_ seconds: Float) {
        if !held {
            if drifts { speed = 0.16 } else { speed *= exp(-3 * seconds) }
            if abs(speed) < 0.0001 { speed = 0 }
            angle += speed * min(seconds, 0.1)
        }
        guard drawnAngle != angle else { return }
        drawnAngle = angle
        pivot.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
    }
}

struct ExteriorModelView: View {
    private let title: String
    private let url: URL
    private let preview: URL?
    private let villa: VillaExterior?
    private let shape: CGFloat
    private var identifier: String { villa == nil ? "vessel.model" : "villa.model" }
    private var initialAngle: Float { villa?.yaw ?? -0.62 }
    @State private var overhead = false

    init(vessel: IslandVessel, url: URL) {
        title = vessel.title
        self.url = url
        preview = NukeImage.thumb(vessel.model_pin_url, width: 900)
        villa = nil
        shape = vessel.rig == "sail" ? 1.2 : 1.9
    }

    init(villa: VillaExterior) {
        self.villa = villa
        title = villa.name
        url = villa.modelURL
        preview = villa.previewURL
        shape = 1.32
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entity: Entity?
    @State private var failed = false
    @State private var attempt = 0
    @State private var turn = ModelTurn()
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var updates: EventSubscription?
    private static let view: Float = 14 * .pi / 180
    private var tilt: Float { overhead ? .pi / 2 - 0.001 : villa?.elevation ?? 0.2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.aspectRatio(shape, contentMode: .fit)
                .overlay { if let entity { scene(entity) } else { still } }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(entity == nil ? "Picture of the 3D model, \(title)" : "3D model, \(title)")
                .accessibilityAdjustableAction { move in
                    turn.drifts = false
                    turn.speed = 0
                    turn.angle += move == .increment ? .pi / 4 : -.pi / 4
                }
                .accessibilityIdentifier(entity == nil ? identifier + ".still" : identifier)
            if entity != nil {
                HStack(spacing: 12) {
                    Text("Drag to turn · Pinch to zoom").foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if villa != nil {
                        Button(overhead ? "Side view" : "From above") {
                            overhead.toggle()
                            turn.angle = overhead ? 0 : initialAngle
                            turn.speed = 0
                            zoom = 1
                        }
                        .accessibilityIdentifier("villa.model.above")
                    }
                    Button("Reset") {
                        overhead = false
                        zoom = 1
                        turn.angle = initialAngle
                        turn.speed = 0
                        turn.drifts = false
                    }
                    .accessibilityIdentifier(identifier + ".reset")
                }
                .font(.caption).buttonStyle(.borderless).padding(.horizontal, Edition.margin)
            }
            HStack {
                if let villa {
                    Text("Exterior estimated from \(villa.photos_used) photographs." + (villa.approximate ? " Map location is approximate." : ""))
                } else {
                    Text("3D model made from photos. Small details may differ.")
                }
                Spacer()
                if failed { Button("Try again") { failed = false; attempt += 1 }.buttonStyle(.borderless) }
            }.font(.caption2).foregroundStyle(.secondary).padding(.horizontal, Edition.margin)
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced { turn.drifts = false; turn.speed = 0 }
        }
        .task(id: attempt) { await load() }
    }

    private func load() async {
        guard entity == nil else { return }
        do {
            let file = try await ExteriorModelFiles.file(for: url, villa: villa)
            do {
                let root = try await Entity(contentsOf: file)
                try Task.checkCancellation()
                let bounds = root.visualBounds(relativeTo: nil)
                guard bounds.extents.x.isFinite, bounds.extents.y.isFinite, bounds.extents.z.isFinite,
                      bounds.extents.x > 0 else { throw URLError(.cannotDecodeContentData) }
                turn.angle = initialAngle
                entity = Self.bothSides(root)
            } catch {
                if !Task.isCancelled { ExteriorModelFiles.forget(url) }
                throw error
            }
        } catch { if !Task.isCancelled { failed = true } }
    }

    /// Sails, flags and awnings are single sheets: drawn from one side only, they vanish from the other.
    private static func bothSides(_ entity: Entity) -> Entity {
        if var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map { material in
                guard var sheet = material as? PhysicallyBasedMaterial else { return material }
                sheet.faceCulling = .none
                return sheet
            }
            entity.components.set(model)
        }
        for child in entity.children { _ = bothSides(child) }
        return entity
    }

    private var still: some View {
        ZStack {
            CachedAsyncImage(url: preview) { $0.resizable().scaledToFit().padding(20) } placeholder: { Color.clear }
            if !failed { ProgressView().frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 10) }
        }
    }

    private func scene(_ entity: Entity) -> some View {
        RealityView { content in
            content.camera = .virtual
            // RealityKit stands the file upright by itself: bow along +x, starboard toward the camera.
            let box = entity.visualBounds(relativeTo: nil)
            turn.extents = box.extents
            entity.position -= box.center
            turn.pivot.addChild(entity)
            turn.drifts = villa == nil && !reduceMotion
            if villa != nil, !reduceMotion, !overhead {
                // A short turn settles on the photographer's view, including on steep sites.
                turn.angle = initialAngle - 0.19
                turn.speed = 0.57
            }
            turn.step(0)
            content.add(turn.pivot)
            let sun = DirectionalLight()
            sun.light.intensity = 2600
            sun.look(at: .zero, from: [0.5, 1, 0.8], relativeTo: nil)
            content.add(sun)
            let eye = PerspectiveCamera()
            eye.name = "eye"
            eye.camera.fieldOfViewInDegrees = Self.view * 180 / .pi
            eye.camera.near = 1
            eye.camera.far = 5000
            content.add(eye)
            aim(eye, box.extents)
            updates = content.subscribe(to: SceneEvents.Update.self) { [turn] event in turn.step(Float(event.deltaTime)) }
        } update: { content in
            if let eye = content.entities.first(where: { $0.name == "eye" }) { aim(eye, turn.extents) }
        }
        .gesture(SidewaysPan(turn: turn))
        .simultaneousGesture(MagnifyGesture()
            .updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { zoom = min(3, max(1, zoom * $0.magnification)) })
        .transition(.opacity)
    }

    /// Far enough back that the whole entity stays in frame at every angle: her length side on,
    /// and end on both the near bow, which hangs lowest, and the masthead.
    private func aim(_ eye: Entity, _ size: SIMD3<Float>) {
        let half = tan(Self.view / 2), room: Float = 1.06
        if villa != nil {
            // The exterior includes the surrounding hill. Its extent is not the house footprint.
            let span = max(size.x, size.z)
            let reach = overhead ? span * 0.58 : max(span * 0.67 / Float(shape), span * 0.29 + size.y * 0.48)
            let distance = (reach / half + span * 0.38) / Float(min(3, max(1, zoom * pinch)))
            eye.look(at: .zero, from: [0, sin(tilt) * distance, cos(tilt) * distance], relativeTo: nil)
            return
        }
        let reach = hypot(size.x, size.z) / 2, up = size.y / 2 * cos(tilt)
        let wide = half * Float(shape) / room
        var fit = reach * (1 / (wide * wide) + 1).squareRoot()
        func below(_ d: Float) -> Float { (up + reach * sin(tilt)) / (d - reach * cos(tilt)) }
        // Masts stand within the middle third or so of the length.
        func above(_ d: Float) -> Float { (up + 0.3 * reach * sin(tilt)) / (d + 0.3 * reach * cos(tilt)) }
        while below(fit) + above(fit) > 2 * half / room, fit < 4000 { fit *= 1.01 }
        let drop = (below(fit) - above(fit)) / 2 * fit
        let away = fit / Float(min(3, max(1, zoom * pinch)))
        eye.look(at: [0, -drop, 0], from: [0, sin(tilt) * away - drop, cos(tilt) * away], relativeTo: nil)
    }
}

/// Turns the model with a sideways drag and leaves up and down to the page's own scroll.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let turn: ModelTurn

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let perPoint = Float.pi / Float(max(pan.view?.bounds.width ?? 390, 1))
        switch pan.state {
        case .began: turn.held = true; turn.drifts = false; turn.speed = 0
        case .changed:
            turn.angle += Float(pan.translation(in: pan.view).x) * perPoint
            pan.setTranslation(.zero, in: pan.view)
        default:
            turn.speed = Float(pan.velocity(in: pan.view).x) * perPoint
            turn.held = false
        }
    }
}
