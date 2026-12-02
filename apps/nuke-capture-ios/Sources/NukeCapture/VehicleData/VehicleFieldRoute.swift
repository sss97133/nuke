// VehicleFieldRoute.swift — where a tapped vehicle field goes (iPhone Duo phase 2).
//
// A field on the vehicle card no longer opens a pull-up sheet. It routes:
//   • regular width (iPhone Duo fully open, iPad, landscape): the data pane beside the card shows it,
//     card | data, each half of the hinge;
//   • compact width (folded Duo, iPhone): it is pushed as a full page; the edge swipe returns.
// The selected route lives in NukeNavigationModel, so a fold or unfold keeps the car and the field.

import SwiftUI

struct VehicleFieldRoute: Hashable, Identifiable {
    enum Kind {
        /// No field chosen: the population behind this car (year, make, model).
        case overview
        /// A strip token's line items (year, make, engine, paint…), with the population behind them.
        case token(TokenDrill)
        /// One recorded claim's source (the headline price, a header value).
        case claim(ClaimDrill)
        /// A spec value's full source trace (get_field_provenance).
        case provenance(SpecDrill)
        /// A vetted factory emblem or fender badge.
        case identity(VehicleIdentityMark)
        /// A graph node's fold: the records behind one edge group, or a deeper aggregate of them.
        case graph(GraphFold)
        /// An organization or identity the graph reached: its measures (actor_profile_read).
        case actor(ActorRoute)
    }

    let vehicleId: String
    let kind: Kind

    var id: String {
        let key: String
        switch kind {
        case .overview: key = "overview"
        case .token(let d): key = d.id
        case .claim(let d): key = "claim:" + d.id
        case .provenance(let s): key = "provenance:" + s.id
        case .identity(let m): key = "mark:" + m.id
        case .graph(let f): key = "graph:" + f.key
        case .actor(let a): key = "actor:\(a.kind):\(a.id)"
        }
        return vehicleId + "|" + key
    }

    var title: String {
        switch kind {
        case .overview: return "Behind this car"
        case .token(let d): return d.title
        case .claim(let d): return d.title
        case .provenance(let s): return s.label
        case .identity(let m): return m.displayLabel
        case .graph(let f): return f.title
        case .actor(let a): return a.name ?? "Profile"
        }
    }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// The card's (and a page's) way to open a field: the vehicle decides split pane or push.
struct OpenVehicleFieldAction {
    let run: (VehicleFieldRoute.Kind) -> Void
    func callAsFunction(_ kind: VehicleFieldRoute.Kind) { run(kind) }
}

/// The open pages for one car, root first: the card's tapped field, then anything opened from it.
/// It lives in NukeNavigationModel, so a fold, unfold or rotation keeps every level.
struct VehicleFieldTrail {
    let routes: [VehicleFieldRoute]
    /// true = compact: each level is a pushed page; false = the split's data pane.
    let compact: Bool
    let set: ([VehicleFieldRoute]) -> Void

    /// Open a page from level `depth` (−1 = the card): drop what was above it, then add the page.
    func open(_ route: VehicleFieldRoute, from depth: Int) {
        set(Array(routes.prefix(depth + 1)) + [route])
    }
}

/// What the data pane needs from the card, so the card's facts are served once (the pane never
/// repeats the photos, title or price; it uses them only to place this car in its population).
struct VehicleFieldContext {
    let vehicleId: String
    let year: Int?
    let make: String?
    let model: String?
    /// The headline price (vehicle_profile_read masthead), the "this car" mark on spreads.
    let price: Double?
    /// The strip's line items, carried by vehicle_profile_read (masthead.tokenItems).
    let tokenItems: TokenItems?
}

extension EnvironmentValues {
    @Entry var openVehicleField: OpenVehicleFieldAction? = nil
    @Entry var vehicleFieldContext: VehicleFieldContext? = nil
    /// true inside the split's data pane: the pane draws the title, pages don't set the bar's.
    @Entry var vehicleFieldInPane: Bool = false
}

extension View {
    /// A vehicle page's title: the navigation bar's when pushed; the pane draws its own.
    func vehiclePageTitle(_ title: String) -> some View { modifier(VehiclePageTitle(title: title)) }
}

private struct VehiclePageTitle: ViewModifier {
    let title: String
    @Environment(\.vehicleFieldInPane) private var inPane
    func body(content: Content) -> some View {
        if inPane {
            content
        } else {
            content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// One destination for every route at one level of the trail. On compact it pushes the next level
/// itself, so the edge swipe pops exactly one page and writes the shorter trail back.
struct VehicleFieldDestination: View {
    let route: VehicleFieldRoute
    let depth: Int
    let trail: VehicleFieldTrail
    let context: VehicleFieldContext?
    var inPane = false

    private var next: Binding<VehicleFieldRoute?> {
        Binding(
            get: { trail.compact && trail.routes.count > depth + 1 ? trail.routes[depth + 1] : nil },
            set: { if $0 == nil, trail.compact { trail.set(Array(trail.routes.prefix(depth + 1))) } }
        )
    }

    var body: some View {
        page
            .environment(\.vehicleFieldContext, context)
            .environment(\.vehicleFieldInPane, inPane)
            .environment(\.openVehicleField, OpenVehicleFieldAction { kind in
                trail.open(VehicleFieldRoute(vehicleId: route.vehicleId, kind: kind), from: depth)
            })
            .navigationDestination(item: next) { r in
                VehicleFieldDestination(route: r, depth: depth + 1, trail: trail, context: context)
            }
    }

    @ViewBuilder private var page: some View {
        switch route.kind {
        case .overview: VehicleDataPage(vehicleId: route.vehicleId, drill: nil)
        case .token(let d): VehicleDataPage(vehicleId: route.vehicleId, drill: d)
        case .claim(let d): ClaimSourceSheet(vehicleId: route.vehicleId, drill: d, asPage: true)
        case .provenance(let s): FieldProvenanceSheet(vehicleId: route.vehicleId, drill: s, asPage: true)
        case .identity(let m): IdentityMarkSheet(mark: m, asPage: true)
        case .graph(let f): GraphFoldPage(vehicleId: route.vehicleId, fold: f)
        case .actor(let a): ActorProfileView(route: a)
        }
    }
}

/// The split's right half: the trail's last page, a breadcrumb of the levels above it (tap one to go
/// back to it) and the edge swipe back. No arrow buttons, no sheet.
struct VehicleDataPane: View {
    let vehicleId: String
    let trail: VehicleFieldTrail
    let context: VehicleFieldContext?

    private var routes: [VehicleFieldRoute] { trail.routes }
    private var current: VehicleFieldRoute { routes.last ?? VehicleFieldRoute(vehicleId: vehicleId, kind: .overview) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            VehicleFieldDestination(route: current, depth: max(routes.count - 1, 0), trail: trail,
                                    context: context, inPane: true)
                .id(current.id)
                .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .opacity))
        }
        .animation(.easeInOut(duration: 0.22), value: current.id)
        .background(Color(uiColor: .systemGroupedBackground))
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { g in
                    guard !routes.isEmpty, g.startLocation.x < 44, g.translation.width > 80,
                          abs(g.translation.height) < 60 else { return }
                    trail.set(Array(routes.dropLast()))
                }
        )
        .accessibilityIdentifier("vehicle-data-pane")
    }

    private var header: some View {
        HStack(spacing: 6) {
            if routes.count > 0 {
                crumb("Behind this car", level: 0)
            }
            ForEach(Array(routes.dropLast().enumerated()), id: \.offset) { i, r in
                Text("/").font(.footnote).foregroundStyle(.tertiary)
                crumb(r.title, level: i + 1)
            }
            if routes.count > 0 { Text("/").font(.footnote).foregroundStyle(.tertiary) }
            Text(current.title).font(.headline).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, NukeSpace.lg)
        .padding(.vertical, NukeSpace.md)
    }

    private func crumb(_ title: String, level: Int) -> some View {
        Button(title) { trail.set(Array(routes.prefix(level))) }
            .font(.footnote)
            .lineLimit(1)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityHint("Goes back to \(title)")
    }
}
