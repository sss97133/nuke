import SwiftUI
import Supabase

/// The saved page owns visibility. Only its public vehicle IDs can contribute to
/// a family. The outcome fold includes no-sales too. A missing row is unresolved.
enum SavedMarket {
    static let pageSize = 32

    struct Member: Decodable {
        let vehicle_id: UUID
        let brand: String?
        let family_id: UUID?
        let family: String?
    }

    struct Key: Hashable {
        let brand: String
        let family: UUID
        var token: String { family.uuidString.lowercased() }
    }

    struct Group: Identifiable {
        let id: Key
        let name: String
        var saved: Int
    }

    struct Brand: Identifiable {
        let id: String
        let groups: [Group]
    }

    struct Membership {
        private let byVehicle: [UUID: Member]

        init(_ rows: [Member]) {
            byVehicle = Dictionary(grouping: rows, by: \.vehicle_id).compactMapValues {
                $0.count == 1 ? $0.first : nil
            }
        }

        func groups(for ids: [UUID]) -> [Brand] {
            var grouped = [Key: Group]()
            for id in Set(ids) {
                guard let row = byVehicle[id], let family = row.family_id,
                      let brand = row.brand, !brand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let name = row.family, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let key = Key(brand: brand, family: family)
                grouped[key, default: Group(id: key, name: name, saved: 0)].saved += 1
            }
            return Dictionary(grouping: grouped.values, by: { $0.id.brand }).map { brand, groups in
                Brand(id: brand, groups: groups.sorted { ($0.name, $0.id.token) < ($1.name, $1.id.token) })
            }.sorted { $0.id < $1.id }
        }
    }

    /// The two 365-day comparisons include unpriced sales at the measured
    /// houses. Neither count is a denominator for the priced 30-day line.
    struct Quote: Decodable {
        let family_key: UUID
        let family: String
        let sold_12m, sold_prior_12m, raw_sold_12m, raw_sold_prior_12m: Int
        let coverage_changed, not_settled: Bool
        let as_of: String

        var valid: Bool {
            ProfileClock.date(as_of) != nil && !family.isEmpty &&
                sold_12m >= 0 && sold_12m <= raw_sold_12m &&
                sold_prior_12m >= 0 && sold_prior_12m <= raw_sold_prior_12m
        }

        var caution: String? {
            if not_settled { return "Results still arriving" }
            if coverage_changed { return "Coverage changed" }
            if min(sold_12m, sold_prior_12m) < LedgerMapScale.gateMin { return "Too few to tell" }
            return nil
        }
    }

    @MainActor
    static func members(_ ids: [UUID]) async throws -> [Member] {
        guard !ids.isEmpty, ids.count <= pageSize else { throw URLError(.badURL) }
        return try await SupabaseService.client.from("mv_family_outcomes")
            .select("vehicle_id,brand,family_id,family")
            .in("vehicle_id", values: ids).limit(ids.count).execute().value
    }

    @MainActor
    static func quotes(_ brand: Brand) async throws -> [Quote] {
        let keys = brand.groups.map { $0.id.token }
        guard !keys.isEmpty else { return [] }
        return try await SupabaseService.client.rpc("treemap_brand_families", params: ["p_brand": brand.id])
            .in("family_key", values: keys)
            .select("family_key,family,sold_12m,sold_prior_12m,raw_sold_12m,raw_sold_prior_12m,as_of,coverage_changed,not_settled")
            .limit(keys.count).execute().value
    }
}

struct SavedCohortMarkets: View {
    let accountID: String
    let ids: [UUID]
    @State private var membership: SavedMarket.Membership?
    @State private var failed = false
    @State private var retry = 0
    @State private var brandLimit = 3

    var body: some View {
        let brands = membership?.groups(for: ids) ?? []
        let matched = brands.flatMap(\.groups).reduce(0) { $0 + $1.saved }
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            if failed {
                Button("Retry family lookup") { retry += 1 }
                    .frame(minHeight: NukeSize.minTap)
            } else if membership == nil {
                ProgressView("Finding families…")
            } else {
                Text("\(matched) of \(ids.count) saves on this page matched to a family")
                    .font(.subheadline).foregroundStyle(.secondary)
                if matched < ids.count {
                    Text("\(ids.count - matched) without a confirmed family match")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !brands.isEmpty {
                Text("Comparable sales at measured houses").font(.headline)
                ForEach(brands.prefix(brandLimit)) { brand in
                    SavedMarketBrand(accountID: accountID, brand: brand)
                }
                if brandLimit < brands.count {
                    Button("Show more makes (\(brands.count - brandLimit) left)") { brandLimit += 3 }
                        .frame(minHeight: NukeSize.minTap)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: retry) {
            failed = false
            guard SupabaseService.currentUserId == accountID.lowercased() else { return }
            do {
                let rows = try await SavedMarket.members(ids)
                guard !Task.isCancelled, SupabaseService.currentUserId == accountID.lowercased() else { return }
                membership = SavedMarket.Membership(rows)
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct SavedMarketBrand: View {
    let accountID: String
    let brand: SavedMarket.Brand
    @State private var quotes: [SavedMarket.Quote]?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            Text(brand.id).font(.title3.bold())
            if failed {
                Button("Retry \(brand.id) sales") { retry += 1 }
                    .frame(minHeight: NukeSize.minTap)
            } else if let quotes {
                ForEach(brand.groups) { group in
                    let matches = quotes.filter { $0.family_key == group.id.family }
                    SavedMarketRow(group: group, quote: matches.count == 1 ? matches.first : nil)
                    Divider()
                }
            } else {
                ProgressView("Loading sales…")
            }
        }
        .task(id: retry) {
            failed = false
            guard SupabaseService.currentUserId == accountID.lowercased() else { return }
            do {
                let rows = try await SavedMarket.quotes(brand)
                guard !Task.isCancelled, SupabaseService.currentUserId == accountID.lowercased() else { return }
                quotes = rows
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct SavedMarketRow: View {
    let group: SavedMarket.Group
    let quote: SavedMarket.Quote?
    @State private var showPace = false
    @State private var range: MarketRange = .y1

    var body: some View {
        if let quote, quote.valid {
            Button { showPace = true } label: {
                VStack(alignment: .leading, spacing: NukeSpace.xs) {
                    HStack {
                        Text(quote.family).font(.headline)
                        Text("\(group.saved) saved").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "chart.xyaxis.line").foregroundStyle(.tint)
                    }
                    samples(quote)
                    if let caution = quote.caution {
                        Label(caution, systemImage: "info.circle").font(.caption)
                    }
                    Text("As of \(MarketLineText.day(quote.as_of, withYear: true))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: NukeSize.minTap, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Show the recorded sales sample and daily pace")
            .accessibilityIdentifier("saved.market.\(group.id.brand).\(group.id.token)")
            .sheet(isPresented: $showPace) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: NukeSpace.md) {
                            Text("Comparable sales").font(.headline)
                            samples(quote)
                            if let caution = quote.caution { Text(caution) }
                            Text("Each total includes unpriced sales at measured houses. The first number counts sales in series with comparable coverage across both periods. As of \(MarketLineText.day(quote.as_of, withYear: true)).")
                                .font(.footnote).foregroundStyle(.secondary)
                            Divider()
                            Text("Priced sales pace").font(.headline)
                            MarketLineView(brand: group.id.brand, familyKey: group.id.token,
                                           scopeLabel: quote.family, range: $range)
                                .id(group.id)
                        }
                        .padding(NukeSpace.lg)
                    }
                    .navigationTitle("\(group.id.brand) \(quote.family)")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { showPace = false } }
                }
            }
        } else {
            VStack(alignment: .leading) {
                Text(group.name).font(.headline)
                Text("Family comparison unavailable").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    private func samples(_ quote: SavedMarket.Quote) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout(alignment: .top, spacing: NukeSpace.sm))
        return layout {
            sample("Prior 365 days", quote.sold_prior_12m, quote.raw_sold_prior_12m)
            sample("Latest 365 days", quote.sold_12m, quote.raw_sold_12m)
        }
    }

    private func sample(_ period: String, _ included: Int, _ recorded: Int) -> some View {
        VStack(alignment: .leading, spacing: NukeSpace.xs) {
            Text(period).font(.caption).foregroundStyle(.secondary)
            Text("\(included) of \(recorded)").font(.body.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
