import SwiftUI

/// Each section publishes as soon as its own reader answers. A refresh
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

    func loadInboxSections() async {
        async let signatures: Void = loadSignatures()
        async let messages: Void = loadInbox()
        async let updates: Void = loadNotifications()
        _ = await (signatures, messages, updates)
    }

    func loadRequests() async {
        async let signatures: Void = loadSignatures()
        async let messages: Void = loadInbox()
        _ = await (signatures, messages)
    }

    func loadOpportunities() async {
        async let identity: Void = loadIdentity()
        async let open: Void = loadOpen()
        _ = await (identity, open)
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
