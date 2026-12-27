// WorkConsoleView.swift — the Work tab: what needs you now.
//
// Sections (R4 §2 "Work"): Money to confirm (work_money_pending_read; MoneyConfirmations.swift, hidden until
// deployed or when nothing waits), Awaiting your signature (my_signature_queue: each work day opens an
// explicit confirm sheet over confirm_work_session), Jobs in motion (my_work_orders, paged by
// next_after, each row a seven-dot stage rail that opens JobView), Messages (Contact via Nuke),
// Notifications (user_notifications; NotificationsSection), Jobs looking for someone (open_requirements_read with the viewer's match), and Capture (the Engine's
// sections, unchanged, shown only with the photo grant). The tab itself is signed-in only
// because these are personal queues. Every list is what a server reader returned for this
// account; a reader that is missing or refuses renders "Not available yet" and why.

import SwiftUI

struct WorkConsoleView: View {
    let showCapture: Bool

    @StateObject private var reader = WorkConsoleReader()
    @State private var showAccount = false
    @State private var showPaperwork = false

    var body: some View {
        NavigationStack {
            WorkConsoleContent(signatures: reader.signatures, jobs: reader.jobs, identity: reader.identity, showCapture: showCapture,
                               inbox: reader.inbox, open: reader.open, notifications: reader.notifications, listings: reader.listings,
                               onInboxChanged: { Task { await reader.loadInbox() } },
                               onNotificationsChanged: { Task { await reader.loadNotifications() } },
                               loadingMore: reader.loadingMore || reader.loadingJobs,
                               jobsPageFailure: reader.jobsPageFailure,
                               onLoadMore: { Task { await reader.loadMoreJobs() } },
                               onSigned: { Task { await reader.loadSignatures() } },
                               onMoneyDecided: { Task { await reader.loadJobs() } })
                .navigationTitle("Work")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            showPaperwork = true
                        } label: {
                            Image(systemName: "doc.viewfinder")
                        }
                        .accessibilityLabel("Paperwork")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showAccount = true
                        } label: {
                            Image(systemName: "person.circle")
                        }
                        .accessibilityLabel("Account")
                    }
                }
                .sheet(isPresented: $showAccount) {
                    AccountView()
                }
                .fullScreenCover(isPresented: $showPaperwork) {
                    PaperworkScanView()
                }
                .task { PaperworkQueue.shared.kick(); await reader.load() }
                .refreshable {
                    await reader.load()
                    if showCapture { await CaptureSections.syncNow() }
                }
                .onReceive(reader.$signatures) { InboxBadgeStore.shared.toSign = InboxBadgeStore.toSign($0) }
                .onReceive(reader.$notifications) {
                    if case .loaded(let page) = $0 { InboxBadgeStore.shared.unreadNotifications = page.unread }
                }
        }
    }
}

/// Each console section publishes as soon as its own reader answers. A refresh
/// supersedes earlier responses, including pages requested before the refresh.
@MainActor
final class WorkConsoleReader: ObservableObject {
    struct Reads {
        var signatures: () async -> JobLoad<SignatureQueue> = { await JobReaders.signatures() }
        var jobs: (String?) async -> JobLoad<MyWorkOrders> = { await JobReaders.myWorkOrders(after: $0) }
        var identity: () async -> JobLoad<MyIdentity> = { await JobReaders.myIdentity() }
        var inbox: () async -> JobLoad<ContactInbox> = { await ContactReaders.inbox() }
        var open: () async -> JobLoad<OpenRequirements> = { await OfferReaders.openRequirements() }
        var notifications: () async -> JobLoad<NotificationPage> = { await NotificationReaders.page() }
        var listings: () async -> JobLoad<ListingSubmissionPage> = { await ListingSubmissionReaders.load() }
    }

    @Published private(set) var signatures: JobLoad<SignatureQueue> = .loading
    @Published private(set) var jobs: JobLoad<MyWorkOrders> = .loading
    @Published private(set) var identity: JobLoad<MyIdentity> = .loading
    @Published private(set) var inbox: JobLoad<ContactInbox> = .loading
    @Published private(set) var open: JobLoad<OpenRequirements> = .loading
    @Published private(set) var notifications: JobLoad<NotificationPage> = .loading
    @Published private(set) var listings: JobLoad<ListingSubmissionPage> = .loading
    @Published private(set) var loadingMore = false
    @Published private(set) var loadingJobs = false
    @Published private(set) var jobsPageFailure: JobRefusal?

    private enum Part: Hashable { case signatures, jobs, identity, inbox, open, notifications, listings }
    private var requests: [Part: ReadRequestGuard] = [:]
    private var loadedJobPages = 1
    private let reads: Reads
    private let account: () -> String?

    init(reads: Reads = Reads(), account: @escaping () -> String? = { SupabaseService.currentUserId }) {
        self.reads = reads
        self.account = account
    }

    private func read<T>(_ part: Part, operation: () async -> JobLoad<T>, apply: (JobLoad<T>) -> Void) async {
        let request = requests[part, default: ReadRequestGuard()].begin()
        let owner = account()
        let result = await operation()
        guard !Task.isCancelled, requests[part]?.isCurrent(request) == true, account() == owner else { return }
        apply(result)
    }

    func load() async {
        async let s: Void = loadSignatures()
        async let j: Void = loadJobs()
        async let i: Void = loadIdentity()
        async let m: Void = loadInbox()
        async let r: Void = loadOpen()
        async let n: Void = loadNotifications()
        async let l: Void = loadListings()
        _ = await (s, j, i, m, r, n, l)
    }

    func loadListings() async {
        listings = .loading
        await read(.listings, operation: reads.listings) { self.listings = $0 }
    }

    func loadSignatures() async {
        await read(.signatures, operation: reads.signatures) { self.signatures = $0 }
    }

    func loadInbox() async {
        await read(.inbox, operation: reads.inbox) { self.inbox = $0 }
    }

    private func loadIdentity() async {
        await read(.identity, operation: reads.identity) { self.identity = $0 }
    }

    private func loadOpen() async {
        await read(.open, operation: reads.open) { self.open = $0 }
    }

    func loadNotifications() async {
        await read(.notifications, operation: reads.notifications) { self.notifications = $0 }
    }

    /// Returning from a job re-reads the pages already explored, then publishes
    /// the complete refreshed window. Pull-to-refresh uses the same bounded scope.
    /// This retains navigation depth without keeping stale job/completion states.
    func loadJobs() async {
        let depth = loadedJobPages
        let request = requests[.jobs, default: ReadRequestGuard()].begin()
        let owner = account()
        loadingJobs = true
        loadingMore = false
        jobsPageFailure = nil
        defer { if requests[.jobs]?.isCurrent(request) == true { loadingJobs = false } }
        var result = await reads.jobs(nil)
        var pages = 1
        guard !Task.isCancelled, requests[.jobs]?.isCurrent(request) == true, account() == owner else { return }
        while pages < depth, case .loaded(let accumulated) = result, let cursor = accumulated.nextAfter {
            let next = await reads.jobs(cursor)
            guard !Task.isCancelled, requests[.jobs]?.isCurrent(request) == true, account() == owner else { return }
            guard case .loaded(let page) = next else {
                jobs = next   // a failed page is not an empty or complete refreshed window
                return
            }
            result = .loaded(accumulated.appending(page))
            pages += 1
        }
        jobs = result
        if case .loaded = result { loadedJobPages = pages }
    }

    func loadMoreJobs() async {
        guard case .loaded(let page) = jobs, let after = page.nextAfter, !loadingMore, !loadingJobs else { return }
        let request = requests[.jobs, default: ReadRequestGuard()].begin()
        let owner = account()
        loadingMore = true
        jobsPageFailure = nil
        defer { if requests[.jobs]?.isCurrent(request) == true { loadingMore = false } }
        let result = await reads.jobs(after)
        guard !Task.isCancelled, requests[.jobs]?.isCurrent(request) == true, account() == owner else { return }
        if case .loaded(let next) = result {
            jobs = .loaded(page.appending(next))
            loadedJobPages += 1
        } else if case .refused(let failure) = result {
            jobsPageFailure = failure
        }
    }
}

/// The console's render, separated from the reads so fixture snapshots drive it directly.
struct WorkConsoleContent: View {
    let signatures: JobLoad<SignatureQueue>
    let jobs: JobLoad<MyWorkOrders>
    let identity: JobLoad<MyIdentity>
    let showCapture: Bool
    var inbox: JobLoad<ContactInbox> = .loading
    var open: JobLoad<OpenRequirements> = .loading
    var notifications: JobLoad<NotificationPage> = .loading
    var listings: JobLoad<ListingSubmissionPage> = .loading
    var onInboxChanged: (() -> Void)? = nil
    var onNotificationsChanged: (() -> Void)? = nil
    var loadingMore = false
    var jobsPageFailure: JobRefusal?
    var onLoadMore: (() -> Void)? = nil
    var onSigned: (() -> Void)? = nil
    /// A money item was accepted or rejected; a signed completion moves its job to Finished.
    var onMoneyDecided: (() -> Void)? = nil

    @State private var signing: SignatureItem?
    @State private var opening: SignatureItem?

    private enum Focus: String { case review, jobs, inbox }
    @State private var focus: Focus?
    @State private var showAllReviews = false
    @Environment(\.dynamicTypeSize) private var type

    private var orderCount: Int? {
        guard case .loaded(let page) = jobs else { return nil }
        return page.coverage?.totalForViewer
    }

    private var inboxCount: String? {
        var requests: Int?
        var unread: Int?
        if case .loaded(let box) = inbox { requests = box.pendingIncoming }
        if case .loaded(let page) = notifications { unread = page.unread }
        let count = (requests ?? 0) + (unread ?? 0)
        if requests != nil && unread != nil { return count.formatted() }
        return count > 0 ? count.formatted() + "+" : nil
    }

    // One list. A count narrows it to just that reader group. Tap again to restore the full list.
    private func shortcut(_ target: Focus, _ title: String, _ count: String?, hint: String) -> some View {
        let active = focus == target
        return Button {
            focus = active ? nil : target
            showAllReviews = false
        } label: {
            HStack(spacing: 4) {
                Text(title)
                if let count { Text(count).monospacedDigit().bold() }
                if active { Image(systemName: "xmark.circle.fill").font(.caption) }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(active ? Color.white : Color.accentColor)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(active ? Color.accentColor : Color.clear, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("work.filter." + target.rawValue)
        .accessibilityHint(active ? "Show all work" : hint)
    }

    private var shortcuts: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 2))
        return layout {
            shortcut(.review, "Review", InboxBadgeStore.toSign(signatures)?.formatted(), hint: "Items awaiting your approval")
            shortcut(.jobs, "Jobs", orderCount?.formatted(), hint: "All work orders, including history")
            shortcut(.inbox, "Inbox", inboxCount, hint: "Pending requests and unread notifications")
        }
        .padding(.horizontal, 8)
        .background(.bar)
    }

    var body: some View {
        List {
            if focus == nil || focus == .review {
                signatureSection
                MoneyConfirmationsSection(onDecided: onMoneyDecided)
            }
            if focus == nil || focus == .jobs {
                jobsSection
            }
            if focus == nil || focus == .inbox {
                NotificationsSection(page: notifications, onChanged: onNotificationsChanged)
                ContactInboxSection(inbox: inbox, onChanged: onInboxChanged)
            }
            if focus == nil || focus == .jobs {
                PrioritiesSection()
                JobsLookingSection(open: open, bridge: { if case .loaded(let me) = identity { return me.bridge } else { return nil } }())
                ListingSubmissionsSection(page: listings)
            }
            if showCapture && (focus == nil || focus == .jobs) {
                // The sync, reading and tool controls are engineering detail: one row that opens them,
                // not a screenful under the jobs (owner, 2026-10-20: "too much noise").
                Section {
                    NavigationLink {
                        List { CaptureSections() }
                            .navigationTitle("Capture")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Capture")
                            Text("Sync, on-device reads and tools for photos at your work sites.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { shortcuts }
        .sheet(item: $signing) { item in
            WorkSessionSignSheet(item: item) { onSigned?() }
        }
        .sheet(item: $opening) { item in
            SignatureItemSheet(item: item)
        }
    }

    // MARK: Awaiting your signature

    @ViewBuilder private var signatureSection: some View {
        Section {
            switch signatures {
            case .loading:
                loadingRow
            case .refused(let refusal):
                JobRefusalRow(refusal: refusal)
                NavigationLink {
                    WorkDaySignView()
                } label: {
                    Label("Confirm your days", systemImage: "checkmark.seal")
                }
                NavigationLink {
                    SessionConfirmView()
                } label: {
                    Label("Confirm sessions", systemImage: "checklist")
                }
            case .loaded(let q):
                if q.items.isEmpty, q.unreadableItems == 0, (q.coverage?.total ?? 0) == 0 {
                    Label("No approvals waiting", systemImage: "checkmark.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .frame(minHeight: NukeSize.minTap, alignment: .leading)
                }
                let expanded = showAllReviews || focus == .review
                ForEach(q.items.prefix(expanded ? q.items.count : Self.signaturePreview)) { item in
                    signatureRow(item)
                }
                if focus == nil && q.items.count > Self.signaturePreview {
                    Button(expanded ? "Show fewer" : "Show all \(q.items.count) loaded reviews") {
                        showAllReviews.toggle()
                    }
                    .accessibilityIdentifier("work.review.more")
                }
                if q.items.contains(where: { $0.kind == "work_session" }) {
                    NavigationLink {
                        WorkDaySignView()
                    } label: {
                        Label("Review work days", systemImage: "rectangle.stack")
                    }
                }
            }
        } header: {
            if case .loaded(let q) = signatures {
                Text("Needs your OK · \(q.coverage?.total ?? q.items.count)")
            } else {
                Text("Needs your OK")
            }
        } footer: {
            switch signatures {
            case .refused:
                Text("For now, confirm your work days and photo sessions here.")
            case .loaded(let q):
                VStack(alignment: .leading, spacing: 3) {
                    if let total = q.coverage?.total, total > q.items.count {
                        Text("\(q.items.count) of \(total) available to review here.")
                    }
                    if q.unreadableItems > 0 { Text(JobCopy.newerVersion(q.unreadableItems)) }
                    if focus == .review, let coming = JobCopy.comingKinds(q.coverage?.kindsNotYetAvailable ?? []) { Text(coming) }
                }
            case .loading:
                EmptyView()
            }
        }
    }

    static let signaturePreview = 5

    @ViewBuilder private func signatureRow(_ item: SignatureItem) -> some View {
        if !SignatureKinds.isKnown(item.kind) {
            RootedValueView(label: JobCopy.state(.unknown(item.kind)), value: item.displayTitle ?? item.vehicle?.text ?? "",
                            status: .recorded)
        } else {
            let title = item.displayTitle ?? item.vehicle?.text ?? item.summary ?? JobCopy.action(item.kind)
            let context = [item.displayTitle != nil ? item.vehicle?.text : nil,
                           JobCopy.day(item.clock?.sessionDate), JobCopy.span(item.captureSpanMinutes)]
                .compactMap { $0 }.joined(separator: " · ")
            Button {
                if item.kind == "work_session" { signing = item } else { opening = item }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: item.kind == "work_session" ? "calendar" : "signature")
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.subheadline.weight(.semibold))
                        if title != JobCopy.action(item.kind) {
                            Text(JobCopy.action(item.kind)).font(.subheadline)
                        }
                        if !context.isEmpty { Text(context).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("work.review." + item.id)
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
