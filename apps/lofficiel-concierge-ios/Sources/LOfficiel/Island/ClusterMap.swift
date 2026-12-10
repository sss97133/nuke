// ClusterMap.swift — the island map engine.
//
// SwiftUI `Map` re-diffs every Annotation view on camera change; at ~2,000 pins
// that is the clunk the old map fought with throttles. MKMapView does the work
// natively: marker views are reused, clusters are computed by MapKit, and only
// the pins inside the visible rect (plus a margin) are attached at all. A pan
// diffs the attached set; nothing else re-renders.

import MapKit
import SwiftUI

final class PinAnnotation: NSObject, MKAnnotation {
    let pin: IslandPin
    dynamic var coordinate: CLLocationCoordinate2D
    var title: String? { pin.name }
    init(_ pin: IslandPin) {
        self.pin = pin
        self.coordinate = CLLocationCoordinate2D(latitude: pin.lat, longitude: pin.lon)
    }
}

/// Frames the island once, the first time the map has a size: the land fills the band between
/// the glass header (top) and the drawer (bottom), not the whole screen with its outer islets.
final class IslandFramedMap: MKMapView {
    private var framed = false
    override func layoutSubviews() {
        super.layoutSubviews()
        guard !framed, bounds.width > 0, bounds.height > 0 else { return }
        framed = true
        // Fit the land's width to the screen (10% air), then move the camera so the land sits
        // in the band between the glass header and the drawer rather than at screen centre.
        let land = ClusterMap.landRegion
        let lonSpan = land.span.longitudeDelta * 1.10
        let degPerPt = lonSpan / Double(bounds.width)
        let top = min(320, bounds.height * 0.36), bottom = min(270, bounds.height * 0.3)
        let bandMid = (Double(top) + Double(bounds.height - bottom)) / 2
        let shiftPt = bandMid - Double(bounds.height) / 2          // + = land sits below screen centre
        let center = CLLocationCoordinate2D(latitude: land.center.latitude + shiftPt * degPerPt,
                                            longitude: land.center.longitude)
        setRegion(MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: 0.001, longitudeDelta: lonSpan)),
                  animated: false)
    }
}

struct ClusterMap: UIViewRepresentable {
    let pins: [IslandPin]
    var imagery: Bool = false
    var focus: IslandPin? = nil
    let onSelect: (IslandPin) -> Void

    static let island = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 17.9005, longitude: -62.8330),
        span: MKCoordinateSpan(latitudeDelta: 0.085, longitudeDelta: 0.11))

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect) }

    /// St Barth's land, coast to coast (Colombier to Toiny, Flamands to Grand Cul-de-Sac).
    static let landRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 17.9015, longitude: -62.834),
        span: MKCoordinateSpan(latitudeDelta: 0.067, longitudeDelta: 0.088))

    func makeUIView(context: Context) -> MKMapView {
        let map = IslandFramedMap(frame: .zero)
        map.delegate = context.coordinator
        map.pointOfInterestFilter = .excludingAll
        map.showsCompass = false
        map.showsScale = false
        map.isRotateEnabled = false
        map.setRegion(Self.island, animated: false)
        map.setCameraBoundary(MKMapView.CameraBoundary(coordinateRegion: MKCoordinateRegion(
            center: Self.island.center, span: MKCoordinateSpan(latitudeDelta: 0.6, longitudeDelta: 0.6))), animated: false)
        map.setCameraZoomRange(MKMapView.CameraZoomRange(maxCenterCoordinateDistance: 150_000), animated: false)
        map.register(PinMarkerView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier)
        map.register(ClusterMarkerView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier)
        map.accessibilityIdentifier = "island.map"
        context.coordinator.map = map
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        c.onSelect = onSelect
        if c.imagery != imagery {
            if imagery {
                let hyb = MKHybridMapConfiguration(elevationStyle: .flat)
                hyb.pointOfInterestFilter = .excludingAll
                map.preferredConfiguration = hyb
            } else {
                let std = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
                std.pointOfInterestFilter = .excludingAll
                map.preferredConfiguration = std
            }
            c.imagery = imagery
        }
        c.setPins(pins)
        if let focus, c.focusedId != focus.id {
            c.focusedId = focus.id
            let coord = CLLocationCoordinate2D(latitude: focus.lat, longitude: focus.lon)
            map.setRegion(MKCoordinateRegion(center: coord, latitudinalMeters: 900, longitudinalMeters: 900), animated: true)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        weak var map: MKMapView?
        var onSelect: (IslandPin) -> Void
        var imagery: Bool? = nil
        var focusedId: String?
        private var all: [IslandPin] = []
        private var signature = 0
        private var attached: [String: PinAnnotation] = [:]

        init(onSelect: @escaping (IslandPin) -> Void) { self.onSelect = onSelect }

        func setPins(_ pins: [IslandPin]) {
            var h = Hasher()
            h.combine(pins.count)
            for p in pins { h.combine(p.id); h.combine(p.state); h.combine(p.metric) }
            let sig = h.finalize()
            guard sig != signature else { return }
            signature = sig
            all = pins
            // A changed pin (state flipped) must be re-attached to repaint.
            let byId = Dictionary(pins.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var stale: [PinAnnotation] = []
            for (id, ann) in attached where byId[id] != ann.pin { stale.append(ann) }
            if !stale.isEmpty {
                map?.removeAnnotations(stale)
                for a in stale { attached[a.pin.id] = nil }
            }
            syncViewport()
        }

        /// Attach only what is inside the visible rect, widened by half a screen.
        func syncViewport() {
            guard let map else { return }
            var rect = map.visibleMapRect
            if rect.size.width <= 0 || rect.size.width > MKMapRect.world.size.width / 2 {
                let r = ClusterMap.island
                let a = MKMapPoint(CLLocationCoordinate2D(latitude: r.center.latitude + r.span.latitudeDelta / 2,
                                                          longitude: r.center.longitude - r.span.longitudeDelta / 2))
                let b = MKMapPoint(CLLocationCoordinate2D(latitude: r.center.latitude - r.span.latitudeDelta / 2,
                                                          longitude: r.center.longitude + r.span.longitudeDelta / 2))
                rect = MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            }
            let wide = rect.insetBy(dx: -rect.size.width * 0.5, dy: -rect.size.height * 0.5)
            var want: [String: IslandPin] = [:]
            for p in all {
                let pt = MKMapPoint(CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon))
                if wide.contains(pt) { want[p.id] = p }
            }
            let remove = attached.filter { want[$0.key] == nil }.map(\.value)
            let add = want.filter { attached[$0.key] == nil }.map { PinAnnotation($0.value) }
            if !remove.isEmpty {
                map.removeAnnotations(remove)
                for r in remove { attached[r.pin.id] = nil }
            }
            if !add.isEmpty {
                for a in add { attached[a.pin.id] = a }
                map.addAnnotations(add)
            }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) { syncViewport() }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            if let cluster = annotation as? MKClusterAnnotation {
                mapView.deselectAnnotation(cluster, animated: false)
                let members = cluster.memberAnnotations
                let rect = members.reduce(MKMapRect.null) { r, a in
                    r.union(MKMapRect(origin: MKMapPoint(a.coordinate), size: MKMapSize(width: 1, height: 1)))
                }
                // Same point (stacked addresses): zooming can never split them; open the first.
                if rect.size.width < 30 && rect.size.height < 30, let first = members.first as? PinAnnotation {
                    Haptics.touch(); onSelect(first.pin); return
                }
                Haptics.touch()
                mapView.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 160, left: 60, bottom: 260, right: 60), animated: true)
                return
            }
            if let a = annotation as? PinAnnotation {
                mapView.deselectAnnotation(a, animated: false)
                Haptics.touch()
                onSelect(a.pin)
            }
        }
    }
}

/// One pin: a marker whose glyph is the kind's mark and whose colour is its state tonight.
final class PinMarkerView: MKMarkerAnnotationView {
    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        clusteringIdentifier = "island"
        collisionMode = .circle
        titleVisibility = .hidden
        subtitleVisibility = .hidden
    }
    required init?(coder: NSCoder) { fatalError() }

    override var annotation: MKAnnotation? {
        didSet { configure() }
    }
    override func prepareForDisplay() {
        super.prepareForDisplay()
        configure()
    }
    private func configure() {
        guard let a = annotation as? PinAnnotation else { return }
        let p = a.pin
        glyphImage = UIImage(systemName: p.kind.glyph)
        markerTintColor = UIColor(p.stateColor)
        displayPriority = p.kind == .villa && p.state == .unknown ? .defaultLow : .defaultHigh
        accessibilityLabel = "\(p.name), \(p.stateWords)"
        accessibilityIdentifier = "pin.\(p.kind.rawValue)"
    }
}

/// A cluster: a glass-like disc with the count.
final class ClusterMarkerView: MKAnnotationView {
    private let label = UILabel()
    private let disc = UIVisualEffectView(effect: UIGlassEffect())

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        collisionMode = .circle
        frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        centerOffset = .zero
        disc.frame = bounds
        disc.layer.cornerRadius = 20
        disc.clipsToBounds = true
        addSubview(disc)
        label.frame = bounds
        label.textAlignment = .center
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = .label
        addSubview(label)
        displayPriority = .defaultHigh
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForDisplay() {
        super.prepareForDisplay()
        guard let c = annotation as? MKClusterAnnotation else { return }
        let n = c.memberAnnotations.count
        let d: CGFloat = n > 100 ? 50 : n > 20 ? 44 : 38
        frame.size = CGSize(width: d, height: d)
        disc.frame = bounds; disc.layer.cornerRadius = d / 2
        label.frame = bounds
        label.text = n >= 1000 ? "\(n / 1000)k" : "\(n)"
        // The ring carries the share taken tonight among the cluster's villas.
        let villas = c.memberAnnotations.compactMap { ($0 as? PinAnnotation)?.pin }.filter { $0.kind == .villa }
        let taken = villas.filter { $0.state == .taken }.count
        disc.layer.borderWidth = villas.isEmpty ? 0 : 2.5
        disc.layer.borderColor = UIColor(Color.lofficielRed).withAlphaComponent(villas.isEmpty ? 0 : 0.25 + 0.75 * Double(taken) / Double(max(villas.count, 1))).cgColor
        accessibilityLabel = "\(n) places"
        accessibilityIdentifier = "cluster"
    }
}
