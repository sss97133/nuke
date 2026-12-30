import CoreLocation
import MapKit
import SwiftUI

/// Pictures of the ground, taken from Apple's map imagery and kept while the app runs.
@MainActor final class Aerial {
    static let shared = Aerial()
    private let kept = NSCache<NSString, UIImage>()
    private var taking: [String: Task<UIImage?, Never>] = [:]

    struct Shot: Hashable {
        let lat, lon: Double
        /// Metres of ground from the top of the picture to the bottom, seen straight down.
        let span: Double
        let width, height, scale: CGFloat
        /// Degrees away from straight down, and the way the camera looks.
        var tilt = 0.0, heading = 0.0
    }

    func take(_ shot: Shot) async -> UIImage? {
        let key = "\(shot)"
        if let have = kept.object(forKey: key as NSString) { return have }
        if let running = taking[key] { return await running.value }
        let job = Task { () -> UIImage? in
            let options = MKMapSnapshotter.Options()
            // The camera's lens opens 30 degrees, so a height of 1.87 spans fills the picture.
            options.camera = MKMapCamera(lookingAtCenter: CLLocationCoordinate2D(latitude: shot.lat, longitude: shot.lon),
                                         fromDistance: shot.span * 1.87, pitch: shot.tilt, heading: shot.heading)
            options.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: shot.tilt > 0 ? .realistic : .flat)
            options.size = CGSize(width: shot.width, height: shot.height)
            options.traitCollection = UITraitCollection(displayScale: shot.scale)
            return try? await MKMapSnapshotter(options: options).start().image
        }
        taking[key] = job
        let picture = await job.value
        taking[key] = nil
        if let picture { kept.setObject(picture, forKey: key as NSString) }
        return picture
    }
}

/// A place from above. A beach has no published photograph in the lists, so its row, its page and its tile show this.
struct FromAbove: View {
    let lat, lon: Double
    var span = 420.0
    var tilt = 0.0, heading = 0.0
    @Environment(\.displayScale) private var scale
    @State private var picture: UIImage?
    var body: some View {
        GeometryReader { frame in
            let size = frame.size
            Color.secondary.opacity(0.12)
                .overlay { if let picture { Image(uiImage: picture).resizable().scaledToFill().transition(.opacity) } }
                .clipped()
                .task(id: size) {
                    guard size.width > 1, size.height > 1 else { return }
                    let taken = await Aerial.shared.take(.init(lat: lat, lon: lon, span: span, width: size.width.rounded(), height: size.height.rounded(),
                                                               scale: scale, tilt: tilt, heading: heading))
                    if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { picture = taken } }
                }
        }.accessibilityHidden(true)
    }
}

extension IslandLive {
    /// The compass direction from a point on the shore to the middle of the island, for a camera that stands over the sea.
    static func inland(_ lat: Double, _ lon: Double) -> Double {
        let north = 17.9030 - lat, east = (-62.8290 - lon) * cos(17.9 * .pi / 180)
        return (atan2(east, north) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    /// The places of these kinds, nearest first. Those on the very same point are the place itself or rooms inside it.
    func near(_ lat: Double, _ lon: Double, _ kinds: [IslandKind], except id: String? = nil, limit: Int = 6) -> [(place: IslandPlace, metres: Double)] {
        let here = CLLocation(latitude: lat, longitude: lon), wanted = Set(kinds.map(\.rawValue))
        return Array(places.compactMap { place -> (place: IslandPlace, metres: Double)? in
            guard place.id != id, let kind = place.kind, wanted.contains(kind), let y = place.lat, let x = place.lon, id == nil || y != lat || x != lon
            else { return nil }
            return (place, CLLocation(latitude: y, longitude: x).distance(from: here))
        }.sorted { $0.metres < $1.metres }.prefix(limit))
    }
}

/// One place in a list of what is near: what it is, its name and how far, in a straight line.
struct NearRow: View {
    let place: IslandPlace
    let metres: Double
    var body: some View {
        HStack {
            Image(systemName: place.kind.flatMap(IslandKind.init(rawValue:))?.glyph ?? "mappin").foregroundStyle(.secondary).frame(width: 22)
            Text(place.title).font(.subheadline).lineLimit(1)
            Spacer()
            Text(metres < 1000 ? "\(max(10, Int(metres / 10) * 10)) m" : String(format: "%.1f km", metres / 1000))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
