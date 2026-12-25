// VesselModel.swift — a yacht's 3D model, turned by hand at the top of its page.
//
// The models are ours, measured from published photos, and hosted: nothing ships in
// the app. A model downloads when its page opens, never for the map or the list. With no
// network, or a file that won't open, the page keeps the still picture and everything below.

import SwiftUI
import RealityKit

/// Downloaded models, one file per version: the name carries the content's hash.
enum VesselModelFiles {
    private static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("vessel-models", isDirectory: true)
    }
    static func file(for url: URL) async throws -> URL {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_NO_MODELS"] != nil { throw URLError(.notConnectedToInternet) }
        #endif
        let kept = folder.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: kept.path) { return kept }
        let (temporary, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Two pages can ask for the same boat; the first file in place is as good as the second.
        do { try FileManager.default.moveItem(at: temporary, to: kept) }
        catch where FileManager.default.fileExists(atPath: kept.path) {}
        return kept
    }
    static func forget(_ url: URL) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(url.lastPathComponent)) }
}

/// Where the boat is turned to. It drifts round slowly until someone takes hold of it.
@MainActor final class VesselTurn {
    var angle: Float = -0.62
    var speed: Float = 0
    var drifts = false
    var held = false
    let pivot = Entity()

    func step(_ seconds: Float) {
        if !held {
            if drifts { speed = 0.16 } else { speed *= exp(-3 * seconds) }
            angle += speed * seconds
        }
        pivot.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
    }
}

struct VesselModel: View {
    let vessel: IslandVessel
    let url: URL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var boat: Entity?
    @State private var failed = false
    @State private var attempt = 0
    @State private var turn = VesselTurn()
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var updates: EventSubscription?
    private static let view: Float = 14 * .pi / 180
    private static let tilt: Float = 0.2
    /// Width over height: a motor yacht is long and low, a mast needs the room.
    private var shape: CGFloat { vessel.rig == "sail" ? 1.2 : 1.9 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.aspectRatio(shape, contentMode: .fit)
                .overlay { if let boat { scene(boat) } else { still } }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(boat == nil ? "Picture of the 3D model, \(vessel.title)" : "3D model, \(vessel.title)")
                .accessibilityAdjustableAction { move in
                    turn.drifts = false
                    turn.angle += move == .increment ? .pi / 4 : -.pi / 4
                }
                .accessibilityIdentifier(boat == nil ? "vessel.model.still" : "vessel.model")
            HStack {
                Text("3D model made from photos. Small details may differ.")
                Spacer()
                if failed { Button("Try again") { failed = false; attempt += 1 }.buttonStyle(.borderless) }
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 8)
        }
        .task(id: attempt) { await load() }
    }

    private func load() async {
        guard boat == nil else { return }
        do {
            let file = try await VesselModelFiles.file(for: url)
            do { boat = Self.bothSides(try await Entity(contentsOf: file)) }
            catch { VesselModelFiles.forget(url); throw error }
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
            CachedAsyncImage(url: NukeImage.thumb(vessel.model_pin_url, width: 900)) { $0.resizable().scaledToFit().padding(20) } placeholder: { Color.clear }
            if !failed { ProgressView().frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 10) }
        }
    }

    private func scene(_ boat: Entity) -> some View {
        RealityView { content in
            content.camera = .virtual
            // RealityKit stands the file upright by itself: bow along +x, starboard toward the camera.
            let box = boat.visualBounds(relativeTo: nil)
            boat.position -= box.center
            turn.pivot.addChild(boat)
            turn.drifts = !reduceMotion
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
            if let eye = content.entities.first(where: { $0.name == "eye" }) { aim(eye, boat.visualBounds(relativeTo: turn.pivot).extents) }
        }
        .gesture(SidewaysPan(turn: turn))
        .simultaneousGesture(MagnifyGesture()
            .updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { zoom = min(3, max(1, zoom * $0.magnification)) })
        .transition(.opacity)
    }

    /// Far enough back that the whole boat stays in frame at every angle: her length side on,
    /// and end on both the near bow, which hangs lowest, and the masthead.
    private func aim(_ eye: Entity, _ size: SIMD3<Float>) {
        let half = tan(Self.view / 2), room: Float = 1.06
        let reach = hypot(size.x, size.z) / 2, up = size.y / 2 * cos(Self.tilt)
        let wide = half * Float(shape) / room
        var fit = reach * (1 / (wide * wide) + 1).squareRoot()
        func below(_ d: Float) -> Float { (up + reach * sin(Self.tilt)) / (d - reach * cos(Self.tilt)) }
        // Masts stand within the middle third or so of the length.
        func above(_ d: Float) -> Float { (up + 0.3 * reach * sin(Self.tilt)) / (d + 0.3 * reach * cos(Self.tilt)) }
        while below(fit) + above(fit) > 2 * half / room, fit < 4000 { fit *= 1.01 }
        let drop = (below(fit) - above(fit)) / 2 * fit
        let away = fit / Float(min(3, max(1, zoom * pinch)))
        eye.look(at: [0, -drop, 0], from: [0, sin(Self.tilt) * away - drop, cos(Self.tilt) * away], relativeTo: nil)
    }
}

/// Turns the boat with a sideways drag and leaves up and down to the page's own scroll.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let turn: VesselTurn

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
