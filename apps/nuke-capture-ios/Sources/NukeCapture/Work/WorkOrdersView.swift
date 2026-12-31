import SwiftUI

/// Jobs keep their paging depth on return. Adjacent tools read only when opened.
struct WorkOrdersView: View {
    @StateObject private var reader = WorkConsoleReader()

    var body: some View {
        WorkOrdersContent(jobs: reader.jobs, loadingMore: reader.loadingMore || reader.loadingJobs,
                          jobsPageFailure: reader.jobsPageFailure, onLoadMore: {
            Task { await reader.loadMoreJobs() }
        })
        .navigationTitle("Jobs")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reader.loadJobs() }
        .refreshable { await reader.loadJobs() }
    }
}

struct WorkOrdersContent: View {
    let jobs: JobLoad<MyWorkOrders>
    var loadingMore = false
    var jobsPageFailure: JobRefusal?
    var onLoadMore: (() -> Void)? = nil

    var body: some View {
        List {
            jobsSection
            Section {
                NavigationLink { List { PrioritiesSection() }.navigationTitle("Priorities") } label: {
                    Label("Priorities", systemImage: "list.bullet.indent")
                }
                NavigationLink { OpenJobsView() } label: {
                    Label("Open requests", systemImage: "person.badge.clock")
                }.accessibilityIdentifier("jobs.open")
            }
        }
    }

    // MARK: Jobs in motion

    @ViewBuilder private var jobsSection: some View {
        Section {
            switch jobs {
            case .loading:
                loadingRow
            case .refused(let refusal):
                JobRefusalRow(refusal: refusal)
            case .loaded(let page):
                let inMotion = page.rows.filter { !$0.inHistory }
                if inMotion.isEmpty {
                    Text(page.nextAfter == nil
                         ? "No current jobs among loaded records"
                         : "No current jobs among loaded records. More jobs are available.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("work.jobs.empty")
                }
                ForEach(inMotion) { row in
                    NavigationLink {
                        JobView(workOrderId: row.workOrderId, titleHint: row.headline, vehicleHint: row.vehicleLabel?.text)
                    } label: {
                        JobRowView(row: row)
                    }
                }
                if page.nextAfter != nil {
                    if let jobsPageFailure {
                        JobRefusalRow(refusal: jobsPageFailure)
                            .accessibilityIdentifier("work.jobs.page-error")
                    }
                    Button {
                        onLoadMore?()
                    } label: {
                        if loadingMore { ProgressView() } else { Text("Show more jobs") }
                    }
                    .frame(minHeight: NukeSize.minTap)
                    .disabled(loadingMore)
                    .accessibilityIdentifier("work.jobs.more")
                }
                if page.unreadableRows > 0 {
                    Text(JobCopy.newerVersion(page.unreadableRows)).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Work orders")
        } footer: {
            // Only a count the server actually sent; no "total not available" filler.
            if case .loaded(let page) = jobs, let coverage = page.coverage,
               (coverage.totalForViewer ?? coverage.totalForVehicle) != nil {
                Text(coverage.sentence)
            }
        }
        if case .loaded(let page) = jobs {
            let finished = page.rows.filter(\.inHistory)
            if !finished.isEmpty {
                Section {
                    DisclosureGroup("History · \(finished.count)") {
                        ForEach(finished) { row in
                            NavigationLink {
                                JobView(workOrderId: row.workOrderId, titleHint: row.headline, vehicleHint: row.vehicleLabel?.text)
                            } label: {
                                JobRowView(row: row)
                            }
                        }
                    }
                }
            }
        }
    }

    private var loadingRow: some View {
        VStack(spacing: NukeSpace.sm) {
            NukeRowSkeleton()
            NukeRowSkeleton()
        }
    }
}

/// One order and the evidence available to the viewer. The full job opens every stage and gap.
struct JobRowView: View {
    let row: JobRow
    var showVehicle = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.headline)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle((row.displayTitle ?? row.title) == nil ? .secondary : .primary)
                .lineLimit(2)
            if showVehicle, (row.displayTitle ?? row.title) != nil, let vehicle = row.vehicleLabel?.text {
                Text(vehicle).font(.subheadline).foregroundStyle(.secondary)
            }
            let role = row.slots.isEmpty ? nil : row.slots.map(JobCopy.slot).joined(separator: " · ")
            let context = [row.statusLabel, role].compactMap { $0 }.joined(separator: " · ")
            if !context.isEmpty { Text(context).font(.caption).foregroundStyle(.secondary) }
            // first_gap is ordered from intake. On a completed order a missing early inspection
            // could otherwise look like the next thing to do. Keep the actual evidence rail here.
            JobStageRail(states: row.stageStates, compact: false)
                .padding(.vertical, 3)
            if !row.inHistory, row.statusLabel == nil, let gap = row.firstGap {
                Text(JobCopy.gap(gap.gap)).font(.caption).foregroundStyle(.secondary)
            }
            if row.inconsistencyCount > 0 {
                Label("Records disagree (\(row.inconsistencyCount))", systemImage: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let clock = row.clockLabel {
                Text(clock).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, NukeSpace.xs)
        .frame(minHeight: NukeSize.minTap)
    }
}

private struct OpenJobsView: View {
    @StateObject private var reader = WorkConsoleReader()

    private var bridge: String? {
        if case .loaded(let me) = reader.identity { return me.bridge }
        return nil
    }

    var body: some View {
        List { JobsLookingSection(open: reader.open, bridge: bridge) }
            .navigationTitle("Open requests").navigationBarTitleDisplayMode(.inline)
            .task { await reader.loadOpportunities() }
            .refreshable { await reader.loadOpportunities() }
    }
}

struct MyListingsView: View {
    @StateObject private var reader = WorkConsoleReader()

    var body: some View {
        List { ListingSubmissionsSection(page: reader.listings) }
            .navigationTitle("My listings").navigationBarTitleDisplayMode(.inline)
            .task { await reader.loadListings() }
            .refreshable { await reader.loadListings() }
    }
}
