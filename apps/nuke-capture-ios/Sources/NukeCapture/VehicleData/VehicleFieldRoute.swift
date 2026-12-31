// VehicleFieldRoute.swift — where a tapped vehicle field goes (Duo phase 2, #4159, rebuilt on main).
//
// A field on the vehicle (a spec value, a header token, a claim, an identity mark, a card zone's source)
// no longer opens a pull-up sheet. It routes:
//   • regular width (iPhone Duo unfolded, a wide window): the data pane beside the card shows it,
//     card | data, one each side of the hinge;
//   • compact width (folded, iPhone): it is pushed as a full page; the edge swipe returns.
// The vehicle's trail lives in NukeNavigationModel, so a fold or unfold keeps the car and the field.
// Pages are the same evidence views the sheets drew (#4533), in their page form.

import SwiftUI

struct VehicleFieldRoute: Hashable, Identifiable {
    enum Kind {
        /// No field chosen: the population behind this car (year, make, model).
        case overview
        /// A header token's line items (year, make, engine, paint…).
        case token(TokenDrill)
        /// One recorded claim's source (the headline price, a header value).
        case claim(ClaimDrill)
        /// A spec value's full source trace (get_field_provenance).
        case provenance(SpecDrill)
        /// A vetted factory emblem or fender badge.
        case identity(VehicleIdentityMark)
        /// One Postgres group behind this car, opened out (its keys, an edge, the cohort's sellers).
        case group(VehicleDataGroup)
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
        case .group(let g): key = "group:" + g.rawValue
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
        case .group(let g): return g.title
        }
    }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// The way any view opens a field page: the vehicle decides split pane or push; elsewhere the nearest
/// navigation stack pushes it (`hostsVehicleFieldPages`).
struct OpenVehicleFieldAction {
    let run: (VehicleFieldRoute) -> Void
    func callAsFunction(_ route: VehicleFieldRoute) { run(route) }
}

/// The open pages for one car, root first: the card's tapped field, then anything opened from it.
struct VehicleFieldTrail {
    let routes: [VehicleFieldRoute]
    /// true = compact: each level is a pushed page; false = the split's data pane.
    let compact: Bool
    let set: ([VehicleFieldRoute]) -> Void

    /// Open a page from level `depth` (−1 = the card): drop what was above it, then add the page.
    func open(_ route: VehicleFieldRoute, from depth: Int) {
        set(Self.opening(route, from: depth, in: routes))
    }

    static func opening(_ route: VehicleFieldRoute, from depth: Int, in routes: [VehicleFieldRoute]) -> [VehicleFieldRoute] {
        Array(routes.prefix(max(depth + 1, 0))) + [route]
    }
}

/// What the pages need from the card, so the card's facts are read once (pages never repeat the photos,
/// title or price; they use them only to place this car in its population).
struct VehicleFieldContext {
    let vehicleId: String
    let year: Int?
    let make: String?
    let model: String?
    /// The headline price (vehicle_profile_read masthead), the "this car" mark on the price shape.
    let price: Double?
    /// The header's line items, carried by vehicle_profile_read (masthead.tokenItems).
    let tokenItems: TokenItems?
    let identity: VehicleIdentityArtwork.Subject
    let recordedModel: String?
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

    /// Makes this navigation stack root able to push field pages for anything inside it that has no
    /// vehicle router above it (a trading card's zone panel in Explore, an evidence sheet's own stack).
    func hostsVehicleFieldPages() -> some View { modifier(VehicleFieldPageHost()) }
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

private struct VehicleFieldPageHost: ViewModifier {
    @State private var route: VehicleFieldRoute?
    func body(content: Content) -> some View {
        content
            .environment(\.openVehicleField, OpenVehicleFieldAction { route = $0 })
            .navigationDestination(item: $route) { r in
                VehicleFieldPage(route: r).hostsVehicleFieldPages()
            }
    }
}

/// One field page, by route. Every page is the evidence view the old sheet drew, in its page form.
struct VehicleFieldPage: View {
    let route: VehicleFieldRoute
    @Environment(\.vehicleFieldContext) private var context

    var body: some View {
        switch route.kind {
        case .overview:
            VehicleDataPage(vehicleId: route.vehicleId)
        case .token(let d):
            TokenItemsSheet(vehicleId: route.vehicleId, drill: d,
                            carried: context?.tokenItems?[d.dimension] ?? [],
                            identity: context?.identity ?? .init(vehicleID: route.vehicleId, year: nil, make: nil, model: nil),
                            recordedModel: context?.recordedModel, asPage: true)
        case .claim(let d):
            ClaimSourceSheet(vehicleId: route.vehicleId, drill: d, asPage: true)
        case .provenance(let s):
            FieldProvenanceSheet(vehicleId: route.vehicleId, drill: s, asPage: true)
        case .identity(let m):
            IdentityMarkSheet(mark: m, vehicleId: route.vehicleId, asPage: true)
        case .group(let g):
            VehicleDataGroupPage(vehicleId: route.vehicleId, group: g)
        }
    }
}

/// One level of the vehicle's trail. On compact it pushes the next level itself, so the edge swipe pops
/// exactly one page and writes the shorter trail back.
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
        VehicleFieldPage(route: route)
            .environment(\.vehicleFieldContext, context)
            .environment(\.vehicleFieldInPane, inPane)
            .environment(\.openVehicleField, OpenVehicleFieldAction { r in trail.open(r, from: depth) })
            .navigationDestination(item: next) { r in
                VehicleFieldDestination(route: r, depth: depth + 1, trail: trail, context: context)
            }
    }
}

/// The split's right half: the trail's last page, a breadcrumb of the levels above it (tap one to go back
/// to it) and the edge swipe back. No arrow buttons, no sheet.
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
            VehicleFieldDestination(route: current, depth: routes.count - 1, trail: trail,
                                    context: context, inPane: true)
                .id(current.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle-data-pane")
    }

    private var header: some View {
        HStack(spacing: 6) {
            if !routes.isEmpty {
                crumb("Behind this car", level: 0)
                ForEach(Array(routes.dropLast().enumerated()), id: \.offset) { i, r in
                    Text("/").font(.footnote).foregroundStyle(.tertiary)
                    crumb(r.title, level: i + 1)
                }
                Text("/").font(.footnote).foregroundStyle(.tertiary)
            }
            Text(current.title).font(.headline).lineLimit(1)
                .accessibilityIdentifier("vehicle-data-pane.title")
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
            .frame(minHeight: 44)
            .accessibilityHint("Goes back to \(title)")
    }
}

/// Evidence chrome. As a sheet (where a host still presents one) it carries its own stack, Done and
/// detents, and pushes deeper evidence inside that stack; as a page (the data pane or a push) it is bare
/// and the host owns navigation. Either way the content is the same view.
struct EvidenceShell<Content: View>: View {
    let asPage: Bool
    let title: String
    var donePlacement: ToolbarItemPlacement = .topBarTrailing
    @Binding var detent: PresentationDetent
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if asPage {
            content().vehiclePageTitle(title)
        } else {
            NavigationStack {
                content()
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: donePlacement) { Button("Done") { dismiss() } } }
                    .hostsVehicleFieldPages()
            }
            .presentationDetents([.medium, .large], selection: $detent)
            .presentationDragIndicator(.visible)
        }
    }
}

/// A button that opens a field page through whatever router is above it at its own position (the
/// vehicle's split or push, or the nearest stack's host), so it works inside a sheet's own stack too.
struct VehicleFieldButton<Label: View>: View {
    let route: VehicleFieldRoute
    @ViewBuilder let label: () -> Label
    @Environment(\.openVehicleField) private var openField

    var body: some View {
        Button { openField?(route) } label: { label() }
            .disabled(openField == nil)
    }
}
