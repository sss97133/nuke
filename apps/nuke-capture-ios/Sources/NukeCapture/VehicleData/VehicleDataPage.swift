// VehicleDataPage.swift — the data side of a vehicle when no field is chosen: the population behind it.
//
// The pane beside the card (wide) and the "Behind this car" page (compact) show the Postgres groups behind
// the car: first this car's own keys and edges (vehicle_graph_edges, VehicleGraph.swift), then its cohort,
// with reads that already exist:
//   vehicle_cohort_field_coverage  how well the cohort is backed (VIN, VIN from a photo, year source, title
//                                  status, the source mix): row counts over public.vehicles
//   price_histogram                the cohort's price shape, this car's recorded price marked
//                                  (CohortDistributionCard, shared with the cohort terminal)
//   cohort_sellers                 who sells the cohort, by organization and role (CohortSellersCard)
// Every number is a row count or value one of those reads returned. Nothing is estimated; a read that
// fails or returns nothing says so in one quiet line.

import SwiftUI

struct VehicleDataPage: View {
    let vehicleId: String
    @Environment(\.vehicleFieldContext) private var context

    private var make: String? { context?.make.flatMap { $0.isEmpty ? nil : $0 } }
    private var model: String? { context?.model.flatMap { $0.isEmpty ? nil : $0 } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.lg) {
                sectionHeader("THIS CAR", "Keys and edges")
                VehicleEdgesLoader(vehicleId: vehicleId) { edges in
                    VehicleKeysCard(vehicleId: vehicleId, edges: edges)
                    VehicleEdgesCard(vehicleId: vehicleId, edges: edges)
                }
                if let make, let model {
                    sectionHeader("THE POPULATION",
                                  NukeDisplay.vehicleName(year: context?.year, make: make, model: model) ?? "\(make) \(model)")
                    CohortCoverageCard(make: make, model: model, year: context?.year)
                    CohortSellersCard(vehicleId: vehicleId, make: make, model: model, year: context?.year)
                    CohortDistributionCard(filters: filters(make: make, model: model), mark: context?.price)
                } else if context == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    NeedsDataLine(text: "This record has no make and model yet, so it can’t be placed in a population.")
                        .nukeCard()
                }
            }
            .padding(NukeSpace.lg)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .vehiclePageTitle("Behind this car")
        .accessibilityIdentifier("vehicle-data-overview")
    }

    private func sectionHeader(_ caption: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(caption).font(.system(.caption2, design: .monospaced).weight(.semibold))
                .foregroundStyle(.secondary)
            Text(title).font(.headline)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func filters(make: String, model: String) -> [String: String] {
        var f = ["make": make, "model": model]
        if let y = context?.year { f["year"] = String(y) }
        return f
    }
}

/// "Needs data": an honest empty state, one line, no drawing.
struct NeedsDataLine: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "square.dashed")
            .font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// public.vehicle_cohort_field_coverage(p_make, p_model, p_year) → jsonb.
struct CohortCoverage: Decodable, Equatable {
    struct Source: Decodable, Equatable {
        let source: String
        let n: Int
    }
    let population: Int
    let vin_recorded: Int
    let vin_from_photo: Int
    let year_sourced: Int
    let title_recorded: Int
    let source_mix: [Source]?
}

struct CohortCoverageCard: View {
    let make: String
    let model: String
    let year: Int?
    private enum Phase: Equatable { case loading, ready(CohortCoverage), failed }
    @State private var phase: Phase = .loading

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            Text("How well the cohort is backed").font(.subheadline.weight(.semibold))
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, minHeight: 40)
            case .failed:
                NeedsDataLine(text: "Coverage didn’t load.")
                Button("Try again") { Task { await load() } }.buttonStyle(.glass)
            case .ready(let c):
                if c.population == 0 {
                    NeedsDataLine(text: "No public records in this cohort.")
                } else {
                    coverageBar("VIN recorded", c.vin_recorded, of: c.population)
                    coverageBar("VIN read from a photo", c.vin_from_photo, of: c.population)
                    coverageBar("Year with a source", c.year_sourced, of: c.population)
                    coverageBar("Title status recorded", c.title_recorded, of: c.population)
                    if let mix = c.source_mix, !mix.isEmpty {
                        // The cohort's sources, one strip: the whole population, not this car's keys.
                        Text("Where the cohort’s records came from").font(.caption.weight(.semibold)).padding(.top, 4)
                        GroupStrip(segments: VehicleGraphGroups.segments(
                            mix.map { (id: $0.source, label: EvidenceWords.source(label: nil, slug: $0.source), n: $0.n) }))
                    }
                }
            }
            Text("vehicle_cohort_field_coverage · public.vehicles")
                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
        }
        .nukeCard()
        .accessibilityIdentifier("vehicle-data-coverage")
        .task(id: "\(make)|\(model)|\(year ?? 0)") { await load() }
    }

    private func coverageBar(_ label: String, _ n: Int, of total: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).font(.caption)
                Spacer()
                Text("\(n) of \(total)").font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(n), total: Double(max(total, 1))).tint(.accentColor)
        }
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        phase = .loading
        do {
            let c = try await VehicleGraphReads.shared.coverage(make: make, model: model, year: year)
            guard !Task.isCancelled else { return }
            phase = .ready(c)
        } catch {
            guard !Task.isCancelled else { return }
            // A large cohort can hit the statement timeout; say it didn't load, never draw a guess.
            NSLog("NukeCapture vehicle_cohort_field_coverage failed: %@", String(describing: error))
            phase = .failed
        }
    }
}
