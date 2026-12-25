import SwiftUI

/// One reading for tonight and the page it opens.
struct TableTonight: Identifiable {
    let night: VenueNight
    let page: IslandPlace
    var id: String { night.id }
    /// The page can be the hotel's, and then the reading names its own restaurant.
    var name: String { page.servesFood ? page.title : night.venue }
}

extension GuideStore {
    /// Tonight's readings by restaurant. Readings are made on the real clock, so that is what
    /// they are held against. `now` ticks every minute and keeps an open page right.
    var tables: [TableTonight] {
        _ = now
        return IslandLive.shared.tables(.now)
            .compactMap { night in page(for:night).map { TableTonight(night:night,page:$0) } }
            .sorted { ($0.name,$0.night.meal ?? "") < ($1.name,$1.night.meal ?? "") }
    }

    /// The restaurant's own page. A hotel and its restaurants can share an organisation, so the
    /// guide's venue of that name comes before the hotel. No page, no row.
    private func page(for night:VenueNight) -> IslandPlace? {
        guard let org = night.orgId?.lowercased() else { return nil }
        let own = directory.filter { $0.org_id?.lowercased() == org }
        if let restaurant = own.first(where:{ $0.servesFood }) { return restaurant }
        let name = IslandPlace.plain(night.venue)
        let venue = edition?.places.first { $0.orgId?.lowercased() == org && name.contains(IslandPlace.plain($0.name)) }
        return venue.map { place(for:$0) } ?? own.first
    }

    /// A restaurant's own readings, or those of every restaurant a hotel holds.
    func tables(at place:IslandPlace) -> [TableTonight] {
        let rooms = Set(inside(place).map(\.id)), org = place.org_id?.lowercased()
        return tables.filter {
            $0.page.id == place.id || rooms.contains($0.page.id) ||
                (place.kind == "hotel" && org != nil && $0.night.orgId?.lowercased() == org)
        }
    }
}

/// Rows that open the restaurant. A reading older than the rest carries its own time.
private struct TableRows: View {
    let tables: [TableTonight]
    let checked: String
    @Environment(GuideStore.self) private var store
    var body: some View {
        ForEach(tables) { table in
            let time = table.night.readTime(.now)
            Button { store.follow(.place(table.page)) } label: {
                PlaceRow(place:table.page,title:table.name,
                         detail:[table.page.area,table.night.meal,time == checked ? nil:time].compactMap { $0 }.joined(separator:" · "))
            }.buttonStyle(.plain).accessibilityIdentifier("tables.row." + table.id)
            Divider()
        }
    }
}

/// Tonight's tables, from the newest reading of the restaurants' booking pages.
struct TablesTonight: View {
    @Environment(GuideStore.self) private var store
    @State private var live = IslandLive.shared

    var body: some View {
        let tables = store.tables
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                if let checked = tables.checked {
                    Text(checked).font(.subheadline).foregroundStyle(.secondary).padding(.top,18)
                        .accessibilityIdentifier("tables.checked")
                    ForEach(VenueNight.Table.allCases,id:\.self) { state in
                        let group = tables.filter { $0.night.table == state }
                        if !group.isEmpty {
                            Eyebrow(state.rawValue).padding(.top,22).padding(.bottom,8).accessibilityAddTraits(.isHeader)
                            Divider()
                            TableRows(tables:group,checked:checked)
                        }
                    }
                    Text(VenueNight.caution).font(.footnote).foregroundStyle(.secondary).padding(.top,18)
                } else {
                    nothing.padding(.top,18)
                }
            }.padding(.horizontal,Edition.margin).padding(.bottom,24)
        }
        .background(Color.roomBackground)
        .navigationTitle("Tables tonight").navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible,for:.navigationBar)
        .task { await live.refreshVenues() }
    }

    @ViewBuilder private var nothing: some View {
        if live.failures["venues"] != nil {
            Text("Tonight’s tables didn’t load. Check your connection.")
            wayOn("Try again",id:"tables.retry") { Task { await live.refreshVenues() } }
        } else if live.fetchedAt["venues"] == nil {
            ProgressView().frame(minHeight:44)
        } else {
            Text("No tables were checked for tonight.").accessibilityIdentifier("tables.none")
        }
        wayOn("Browse Eat & drink",id:"tables.browse") { store.follow(.browse(.restaurant)) }
    }
}

/// Tonight's openings above the list of restaurants.
struct TablesOpen: View {
    @Environment(GuideStore.self) private var store
    var body: some View {
        let open = store.tables.filter { $0.night.table == .open }
        if let checked = open.checked {
            Eyebrow(VenueNight.Table.open.rawValue).padding(.top,22)
            Text(checked).font(.footnote).foregroundStyle(.secondary).padding(.top,4).padding(.bottom,8)
            Divider()
            TableRows(tables:Array(open.prefix(5)),checked:checked)
            wayOn("All tables tonight",id:"browse.tables") { store.follow(.tables) }
        }
    }
}

private extension [TableTonight] {
    /// When the newest of them was read.
    var checked: String? {
        map(\.night).max { ($0.observedAt ?? .distantPast) < ($1.observedAt ?? .distantPast) }?.readTime(.now)
    }
}

private func wayOn(_ title:String,id:String,action:@escaping () -> Void) -> some View {
    Button(action:action) {
        Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.roomRed)
            .frame(minHeight:48).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityIdentifier(id)
}

/// The island's villas by area.
struct VillaList: View {
    var body: some View {
        ScrollView {}.background(Color.roomBackground)
            .navigationTitle("Villas").navigationBarTitleDisplayMode(.inline)
    }
}
