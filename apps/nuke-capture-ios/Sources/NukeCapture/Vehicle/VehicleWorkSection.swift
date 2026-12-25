// VehicleWorkSection.swift — the Work card on a vehicle page.
//
// Jobs on this vehicle from vehicle_work_orders_read (open for public vehicles; a private vehicle
// shows only jobs where the viewer has a part), each a mini stage rail that opens JobView, and a
// Statement link (work_order_statement_read). Sits after the asset window in VehicleDetailView;
// a private vehicle with nothing visible renders no card.

import SwiftUI

struct VehicleWorkSection: View {
    let vehicleId: String
    /// The vehicle page knows the viewer owns it; uploaders and access holders post from their profile.
    var ownerContext = false
    var vehicleTitle: String? = nil
    /// A separately opened screen can outlive its parent account context; wait for the reader's own verdict.
    var requireAuthoritativeAccess = false
    /// On the vehicle screen the card is the owner's: anyone else sees it only when the car has a work order to
    /// show, and without the plan and inspection entries (the buyer's next step carries those).
    var followsMarketState = false

    @Environment(\.vehicleListingContext) private var listingContext
    @State private var jobs: JobLoad<MyWorkOrders> = .loading

    /// The reader's vehicle_access decides when it states it (owners and access holders alike); else the page's owner check.
    static func postEntry(signedIn: Bool, ownerContext: Bool, jobs: JobLoad<MyWorkOrders>,
                          requireAuthoritativeAccess: Bool = false) -> VehicleWorkCard.PostEntry {
        guard signedIn else { return .none }
        if case .loaded(let page) = jobs, let can = page.canPostWorkRequest { return can ? .post : .inspect }
        if requireAuthoritativeAccess { return .none }
        return ownerContext ? .post : .inspect
    }

    static func hasWork(_ jobs: JobLoad<MyWorkOrders>) -> Bool {
        if case .loaded(let page) = jobs { return !page.rows.isEmpty }
        return false
    }

    /// Whether the card draws at all, and with which entries. `ownerish` is the page's owner check or the
    /// reader's own verdict that the viewer may post work on this vehicle.
    static func plan(followsMarketState: Bool, ownerContext: Bool, post: VehicleWorkCard.PostEntry, listingContext: Bool,
                     jobs: JobLoad<MyWorkOrders>) -> (draws: Bool, planEntry: Bool, postEntry: VehicleWorkCard.PostEntry) {
        guard followsMarketState else { return (true, listingContext, post) }
        let ownerish = ownerContext || post == .post
        guard VehicleScreenRules.showsOwnerSection(isOwner: ownerish, hasContent: hasWork(jobs)) else { return (false, false, .none) }
        return (true, ownerish && listingContext, ownerish ? post : .none)
    }

    var body: some View {
        let plan = Self.plan(followsMarketState: followsMarketState, ownerContext: ownerContext,
                             post: Self.postEntry(signedIn: SupabaseService.currentUserId != nil, ownerContext: ownerContext, jobs: jobs,
                                                  requireAuthoritativeAccess: requireAuthoritativeAccess),
                             listingContext: listingContext, jobs: jobs)
        // Keep a concrete task host even when the loading card has no action to render.
        VStack(alignment: .leading, spacing: 0) {
            if plan.draws {
                VehicleWorkCard(vehicleId: vehicleId, jobs: jobs, planEntry: plan.planEntry, postEntry: plan.postEntry,
                                vehicleTitle: vehicleTitle)
            }
        }
        .task(id: vehicleId) { jobs = await JobReaders.vehicleWorkOrders(vehicleId: vehicleId) }
    }
}

/// The card's render, separated from the read so fixture snapshots drive it directly.
struct VehicleWorkCard: View {
    let vehicleId: String
    let jobs: JobLoad<MyWorkOrders>
    /// Opened from a listing: offer "Plan the work" (listing_work_plan_read) whatever the job list holds.
    var planEntry = false
    enum PostEntry { case none, post, inspect }
    /// Signed in: "Post a job" for your own vehicle, else "Order an inspection instead" once an inspector takes orders.
    var postEntry: PostEntry = .none
    var vehicleTitle: String? = nil
    /// The car's work now (vehicle_work_now_read). Fixtures pass it; on a live screen the card reads it itself so
    /// the section's own read and plan stay as they are.
    var now: VehicleWorkNow? = nil
    @State private var loadedNow: VehicleWorkNow?

    private var shownNow: VehicleWorkNow? { now ?? loadedNow }
    private var entry: PostEntry { postEntry == .inspect && !VehicleScreenRules.inspectorsTakeOrders ? .none : postEntry }

    var body: some View {
        content.task(id: vehicleId) {
            guard now == nil else { return }
            loadedNow = await VehicleWorkNow.load(vehicleId: vehicleId)
        }
    }

    /// Open jobs before finished ones (completion recorded), newest clock first within each.
    static func ordered(_ rows: [JobRow]) -> [JobRow] {
        rows.enumerated().sorted { a, b in
            let da = a.element.stageStates[.completion] == .recorded, db = b.element.stageStates[.completion] == .recorded
            if da != db { return !da }
            let ta = ProfileClock.date(a.element.asOf), tb = ProfileClock.date(b.element.asOf)
            if ta != tb { return EventTime.newestFirst(ta, tb, tie: (a.element.workOrderId, b.element.workOrderId)) }
            return a.offset < b.offset
        }.map(\.element)
    }

    @ViewBuilder private var content: some View {
        switch jobs {
        case .loading:
            if planEntry || entry != .none || shownNow != nil { card { nowBlock; entries } } else { EmptyView() }
        case .refused(let refusal) where refusal.kind == .unavailable:
            if planEntry || entry != .none || shownNow != nil { card { nowBlock; entries } } else { EmptyView() }
        case .refused(let refusal):
            card { nowBlock; JobRefusalRow(refusal: refusal) }
        case .loaded(let page):
            card {
                nowBlock
                if planEntry || entry != .none { entries.padding(.bottom, 6) }
                if page.rows.isEmpty {
                    Text("No work orders shown for this vehicle.").font(.footnote).foregroundStyle(.secondary)
                        .padding(.vertical, 5)
                }
                ForEach(Self.ordered(page.rows)) { row in
                    NavigationLink {
                        JobView(workOrderId: row.workOrderId, titleHint: row.headline,
                                vehicleHint: row.vehicleLabel?.text ?? page.vehicleLabel?.text)
                    } label: {
                        HStack {
                            JobRowView(row: row, showVehicle: false)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
                if !page.rows.isEmpty {
                    Text(page.coverage?.sentence ?? "Total not available")
                        .font(.caption2).foregroundStyle(.secondary)
                        .padding(.top, 6)
                    NavigationLink {
                        VehicleStatementView(vehicleId: vehicleId)
                    } label: {
                        Label("Statement", systemImage: "doc.plaintext")
                            .font(.footnote.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.top, 10)
                }
            }
        }
    }

    @ViewBuilder private var nowBlock: some View {
        if let shownNow { VehicleWorkNowBlock(now: shownNow, vehicleId: vehicleId) }
    }

    @ViewBuilder private var entries: some View {
        if entry == .post {
            NavigationLink { PostJobView(vehicleId: vehicleId, vehicleTitle: vehicleTitle) } label: {
                Label("Post a job", systemImage: "square.and.pencil")
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 6)
        }
        if planEntry || entry == .inspect {
            if entry == .inspect && !planEntry {
                NavigationLink { WorkPlanEstimateView(vehicleId: vehicleId) } label: {
                    Label("Not yours? Order an inspection instead", systemImage: "magnifyingglass")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                planLink
            }
        }
    }

    private var planLink: some View {
        NavigationLink {
            WorkPlanEstimateView(vehicleId: vehicleId)
        } label: {
            Label("Plan the work", systemImage: "list.bullet.clipboard")
                .font(.footnote.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("WORK")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
            content()
        }
        .nukeCard()
    }
}
