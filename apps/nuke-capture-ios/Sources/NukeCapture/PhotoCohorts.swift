// PhotoCohorts.swift — every group one Library photo belongs to, as tappable chips.
//
// A photo of a Mustang belongs to its own vehicle profile, to the uploader's profile, to the
// organizations linked to that vehicle, to "Ford", to "Mustang", to the year-model cohort, to the
// place it was shot, and to its capture session. This screen shows the ones the record really
// has, each opening that group, and names the missing ones honestly ("Not filed to a vehicle",
// "No GPS") instead of guessing.
//
// One read through the caller's existing permissions. A relationship
// through the vehicle does not assign authorship or work to an organization.
import CoreLocation
import MapKit
import SwiftUI

/// What the record says about one photo, read from the phone.
struct PhotoCohortRead: Equatable {
    struct Vehicle: Equatable, Decodable { let id: String; let year: Int?; let make: String?; let model: String? }
    struct Org: Equatable { let id: String; let name: String; let role: String?; var onEvent = false }
    struct ImageSet: Equatable { let id: String; let name: String?; let sessionKind: String? }

    /// false = this photo has no row in the owner's Nuke record (never uploaded or not matched).
    var onRecord: Bool
    enum State: String, Decodable {
        case filed, unfiled, unavailable, absent, metadata, retired, ambiguous, unverified, withheld
        var hold: String? {
            switch self {
            case .unavailable: return "Vehicle unavailable"
            case .metadata: return "Metadata only"
            case .retired: return "This record was replaced"
            case .ambiguous: return "Multiple or unresolved records"
            case .unverified: return "Vehicle link unverified"
            case .withheld: return "Photo links withheld"
            case .filed, .unfiled, .absent: return nil
            }
        }
    }
    var state: State?
    var moreOrgs = false
    var moreSets = false
    var hasWorkSession = false
    var imageId: String?
    var uploaderId: String?
    var vehicle: Vehicle?
    var orgs: [Org] = []
    var privateOrgCount = 0
    var latitude: Double?
    var longitude: Double?
    var sets: [ImageSet] = []
}

/// One chip: a group the photo is in, or a named gap.
struct PhotoCohortEdge: Identifiable, Equatable {
    enum Kind: String { case vehicle, uploader, organization, make, model, cohort, place, session }
    enum Target: Equatable {
        case vehicle(String)
        case profile(String)
        case organization(id: String, name: String)
        case vehicles(filters: [String: String], title: String)
        case cohort(make: String, model: String, year: Int)
        case place(latitude: Double, longitude: Double)
    }
    let kind: Kind
    let title: String
    let target: Target?          // nil = nothing to open (a gap, or a group with no page yet)
    var missing: Bool = false
    var key: String?
    var connection: String?
    var id: String { kind.rawValue + "|" + (key ?? title) }

    var systemImage: String {
        switch kind {
        case .vehicle: return "car.fill"
        case .uploader: return "person.fill"
        case .organization: return "building.2"
        case .make: return "tag"
        case .model: return "square.stack.3d.up"
        case .cohort: return "chart.bar"
        case .place: return "mappin.and.ellipse"
        case .session: return "clock.arrow.circlepath"
        }
    }
}

enum PhotoCohorts {
    /// The chips for one photo. Pure: the order is fixed (vehicle → you → organizations → make →
    /// model → cohort → place → session) and every kind appears either as a link or as a gap.
    /// - deviceLocation: the photo's own GPS from PhotoKit, used when the record has none.
    static func edges(_ read: PhotoCohortRead?, viewerId: String?,
                      deviceLocation: CLLocationCoordinate2D? = nil) -> [PhotoCohortEdge] {
        if let message = read?.state?.hold {
            return [.init(kind: .vehicle, title: message, target: nil)]
        }
        var out: [PhotoCohortEdge] = []
        let onRecord = read?.onRecord == true
        if !onRecord {
            out.append(.init(kind: .vehicle, title: "Not on your Nuke record yet", target: nil, missing: true))
        } else if let v = read?.vehicle {
            let name = [v.year.map(String.init), v.make, v.model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            out.append(.init(kind: .vehicle, title: name.isEmpty ? "Vehicle profile" : name, target: .vehicle(v.id)))
        } else {
            out.append(.init(kind: .vehicle, title: "Not filed to a vehicle", target: nil, missing: true))
        }

        if onRecord, let uploader = read?.uploaderId {
            let you = viewerId.map { $0.lowercased() == uploader.lowercased() } ?? false
            out.append(.init(kind: .uploader, title: you ? "Uploaded by you" : "Uploader", target: .profile(uploader)))
        }

        if onRecord, read?.vehicle != nil {
            for org in read?.orgs ?? [] {
                let event = org.onEvent ? " · Also on event" : ""
                let role = org.role.flatMap { $0.isEmpty ? nil : " · \($0)" } ?? ""
                let basis = "On vehicle\(role)\(event)"
                out.append(.init(kind: .organization, title: "\(org.name) · \(basis)",
                                 target: .organization(id: org.id, name: org.name), key: org.id, connection: basis))
            }
            let hidden = read?.privateOrgCount ?? 0
            if hidden > 0 {
                out.append(.init(kind: .organization, title: hidden == 1 ? "1 organization unavailable" : "\(hidden) organizations unavailable",
                                 target: nil))
            }
            if read?.moreOrgs == true {
                out.append(.init(kind: .organization, title: "More vehicle organizations", target: nil))
            }
            if (read?.orgs ?? []).isEmpty && hidden == 0 {
                out.append(.init(kind: .organization, title: "No organization linked", target: nil, missing: true))
            }
        }

        if let v = read?.vehicle {
            let make = v.make?.trimmingCharacters(in: .whitespaces) ?? ""
            let model = v.model?.trimmingCharacters(in: .whitespaces) ?? ""
            if make.isEmpty {
                out.append(.init(kind: .make, title: "Make unknown", target: nil, missing: true))
            } else {
                out.append(.init(kind: .make, title: make, target: .vehicles(filters: ["make": make], title: make)))
            }
            if !make.isEmpty && !model.isEmpty {
                out.append(.init(kind: .model, title: model,
                                 target: .vehicles(filters: ["make": make, "model": model], title: "\(make) \(model)")))
                if let year = v.year {
                    out.append(.init(kind: .cohort, title: "\(year) \(model) market", target: .cohort(make: make, model: model, year: year)))
                }
            } else if !make.isEmpty {
                out.append(.init(kind: .model, title: "Model unknown", target: nil, missing: true))
            }
        }

        let point: CLLocationCoordinate2D?
        if let lat = read?.latitude, let lng = read?.longitude {
            point = .init(latitude: lat, longitude: lng)
        } else {
            point = deviceLocation
        }
        if let point, CLLocationCoordinate2DIsValid(point) {
            let lat = point.latitude, lng = point.longitude
            out.append(.init(kind: .place, title: String(format: "%.3f, %.3f", lat, lng), target: .place(latitude: lat, longitude: lng)))
        } else {
            out.append(.init(kind: .place, title: "No GPS", target: nil, missing: true))
        }

        if onRecord {
            let sets = read?.sets ?? []
            if read?.hasWorkSession == true {
                out.append(.init(kind: .session, title: "Linked to your work session", target: nil))
            }
            for set in sets {
                let name = set.name?.isEmpty == false ? set.name! : (set.sessionKind.map { $0.replacingOccurrences(of: "_", with: " ").capitalized } ?? "Capture session")
                out.append(.init(kind: .session, title: name, target: nil, key: set.id))
            }
            if read?.moreSets == true {
                out.append(.init(kind: .session, title: "More photo groups", target: nil))
            }
            if sets.isEmpty && read?.hasWorkSession != true {
                out.append(.init(kind: .session, title: "No capture session", target: nil, missing: true))
            }
        }
        return out
    }

    // MARK: - One caller-scoped database snapshot

    private struct Reply: Decodable {
        let account: UUID
        let state: PhotoCohortRead.State
        let imageId: UUID?
        let vehicle: PhotoCohortRead.Vehicle?
        let latitude, longitude: Double?
        let workSessionId: UUID?
        let orgs: [Company]
        let unavailableOrgs: Int
        let moreOrgs: Bool
        let sets: [Membership]
        let moreSets: Bool

        struct Company: Decodable {
            let id: UUID
            let name: String
            let on_event: Bool
            let roles: [String]
        }
        struct Membership: Decodable {
            let id: UUID
            let name, kind: String?
        }
    }

    /// Keep a failed request distinct from a missing record. Never display a
    /// previous vehicle, an unverified destination, or another account's reply.
    static func decode(_ data: Data, viewer: UUID) throws -> PhotoCohortRead? {
        let r = try JSONDecoder().decode(Reply.self, from: data)
        guard r.account == viewer else { return nil }
        var result = PhotoCohortRead(onRecord: r.state != .absent, state: r.state)
        guard r.state == .filed || r.state == .unfiled else { return result }
        guard let image = r.imageId else { return nil }
        result.imageId = image.uuidString.lowercased()
        result.uploaderId = viewer.uuidString.lowercased()
        if r.state == .filed {
            guard let car = r.vehicle, UUID(uuidString: car.id) != nil else { return nil }
            result.vehicle = car
            result.orgs = r.orgs.map { company in
                let titles = company.roles.map { $0.replacingOccurrences(of: "_", with: " ") }
                return .init(id: company.id.uuidString.lowercased(), name: company.name,
                             role: titles.joined(separator: ", "), onEvent: company.on_event)
            }
            result.privateOrgCount = r.unavailableOrgs
            result.moreOrgs = r.moreOrgs
            result.hasWorkSession = r.workSessionId != nil
        }
        result.latitude = r.latitude
        result.longitude = r.longitude
        result.sets = r.sets.map { .init(id: $0.id.uuidString.lowercased(), name: $0.name, sessionKind: $0.kind) }
        result.moreSets = r.moreSets
        return result
    }

    static func read(localIdentifier: String, userId: String) async -> PhotoCohortRead? {
        struct Params: Encodable { let p_account: UUID; let p_asset: String }
        guard !Task.isCancelled, let account = UUID(uuidString: userId),
              SupabaseService.currentUserId == userId, !localIdentifier.isEmpty,
              await PhotoSharing.shared.allowsLibrary() else { return nil }
        do {
            let data = try await SupabaseService.client.rpc("library_photo_context",
                params: Params(p_account: account, p_asset: localIdentifier)).execute().data
            guard !Task.isCancelled, SupabaseService.currentUserId == userId else { return nil }
            return try decode(data, viewer: account)
        } catch {
            return nil
        }
    }
}


// MARK: - UI

/// The chip strip under a fullscreen Library photo.
struct PhotoCohortStrip: View {
    let localIdentifier: String
    let deviceLocation: CLLocationCoordinate2D?
    var onRead: (PhotoCohortRead?) -> Void = { _ in }
    @State private var read: PhotoCohortRead?
    @State private var failed = false
    @State private var loaded = false
    @State private var open: PhotoCohortEdge.Target?

    @EnvironmentObject private var session: SessionStore
    private struct ReadKey: Hashable { let photo: String; let viewer: String? }
    private var key: ReadKey { ReadKey(photo: localIdentifier, viewer: session.viewerId) }
    @State private var loadedKey: ReadKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Photo connections").font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                if !loaded || loadedKey != key || session.viewerId != SupabaseService.currentUserId {
                    ProgressView().padding(.horizontal, 16)
                } else if failed {
                    Label("Couldn’t read this photo’s groups", systemImage: "wifi.exclamationmark")
                        .font(.footnote).padding(.horizontal, 16)
                } else if let vehicle = read?.vehicle {
                    VehicleIdentityArtworkReader(subject: .init(vehicleID: vehicle.id, year: vehicle.year,
                                                                 make: vehicle.make, model: vehicle.model)) { artwork in
                        groups(artwork)
                    }
                } else {
                    groups(.textOnly)
                }
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        }
        .padding(.vertical, 10)
        .environment(\.colorScheme, .dark)
        .task(id: key) {
            let request = key
            onRead(nil)
            loaded = false; failed = false; read = nil; open = nil
            guard let viewer = request.viewer else {
                loadedKey = request; loaded = true; failed = true; return
            }
            let result = await PhotoCohorts.read(localIdentifier: request.photo, userId: viewer)
            guard !Task.isCancelled, request == key, viewer == SupabaseService.currentUserId else { return }
            read = result; failed = result == nil; loadedKey = request; loaded = true
            onRead(result)
        }
        .sheet(item: Binding(get: { open.map(CohortSheetItem.init) }, set: { open = $0?.target })) { item in
            if loadedKey == key, session.viewerId == SupabaseService.currentUserId {
                PhotoCohortDestination(target: item.target)
            }
        }
    }

    private func groups(_ artwork: VehicleIdentityArtwork) -> some View {
        HStack(spacing: 8) {
            ForEach(PhotoCohorts.edges(read, viewerId: session.viewerId, deviceLocation: deviceLocation)) { edge in
                if let target = edge.target {
                    Button { open = target } label: {
                        groupLabel(edge, artwork: artwork).frame(minHeight: 34)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel(edge.title)
                    .accessibilityHint("Opens this group")
                } else {
                    Label(edge.title, systemImage: edge.systemImage)
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .scrollTargetLayout()
        .padding(.horizontal, 16)
    }

    @ViewBuilder private func groupLabel(_ edge: PhotoCohortEdge, artwork: VehicleIdentityArtwork) -> some View {
        if let vehicle = read?.vehicle {
            switch edge.kind {
            case .make:
                MakeIdentityView(make: edge.title, year: vehicle.year, artwork: artwork.make,
                                 allowsBundledFallback: artwork.allowsBundledMake)
            case .model:
                VehicleModelIdentityView(model: edge.title, artwork: artwork.model, height: 18)
            case .vehicle, .cohort:
                HStack(spacing: 5) {
                    if let year = vehicle.year { Text(String(year)).monospacedDigit() }
                    if edge.kind == .vehicle, let make = NukeDisplay.text(vehicle.make) {
                        MakeIdentityView(make: make, year: vehicle.year, artwork: artwork.make,
                                         allowsBundledFallback: artwork.allowsBundledMake)
                    }
                    if let model = NukeDisplay.text(vehicle.model) {
                        VehicleModelIdentityView(model: model, artwork: artwork.model, height: 18)
                    }
                    if edge.kind == .cohort { Text("market") }
                    if edge.kind == .vehicle && vehicle.year == nil && NukeDisplay.text(vehicle.make) == nil && NukeDisplay.text(vehicle.model) == nil {
                        Text(edge.title)
                    }
                }
            case .organization:
                if case .organization(_, let name) = edge.target, let connection = edge.connection {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.subheadline.weight(.semibold))
                        Text(connection).font(.footnote).foregroundStyle(.primary)
                    }
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 216, alignment: .leading)
                } else {
                    Label(edge.title, systemImage: edge.systemImage)
                }
            default: Label(edge.title, systemImage: edge.systemImage)
            }
        } else {
            Label(edge.title, systemImage: edge.systemImage)
        }
    }
}

private struct CohortSheetItem: Identifiable {
    let target: PhotoCohortEdge.Target
    var id: String { String(describing: target) }
}

/// Where a chip goes: the existing screen for that group.
struct PhotoCohortDestination: View {
    let target: PhotoCohortEdge.Target
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch target {
        case .vehicle(let id):
            VehicleDetailView(vehicleId: id)
        default:
            NavigationStack {
                content
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
                    }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch target {
        case .vehicle(let id):
            VehicleDetailView(vehicleId: id, embedInNavigationStack: false)
        case .profile(let uid):
            ProfileView(userId: uid, isOwn: uid.lowercased() == SupabaseService.currentUserId?.lowercased())
        case .organization(let id, let name):
            OrganizationView(orgId: id, fallbackName: name)
        case .vehicles(let filters, let title):
            FilteredVehicleGrid(filters: filters).navigationTitle(title)
        case .cohort(let make, let model, let year):
            CohortTerminalView(make: make, model: model, year: year)
        case .place(let lat, let lng):
            PhotoPlaceMap(latitude: lat, longitude: lng)
        }
    }
}

/// Where the photo was shot. No named place exists for these coordinates yet (garage sites are
/// drafted, not applied), so this shows the point itself and says so.
struct PhotoPlaceMap: View {
    let latitude: Double
    let longitude: Double

    private var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }

    var body: some View {
        VStack(spacing: 0) {
            Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 800, longitudinalMeters: 800))) {
                Marker("Photo", coordinate: coordinate)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(String(format: "%.5f, %.5f", latitude, longitude)).font(.body.monospacedDigit())
                Text("No named place or garage is linked to this point yet.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Place")
        .navigationBarTitleDisplayMode(.inline)
    }
}
