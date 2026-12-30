import SwiftUI

/// The first screen is an index. Opening a mailbox is separate from signing,
/// marking a notification read, accepting a request or attaching a receipt.
struct InboxView: View {
    /// A tapped notice: the Inbox opens on what it is about.
    var arrived: PhoneNotice? = nil
    @StateObject private var reader = WorkConsoleReader()
    @State private var question = NoticeQuestion()
    @State private var opened: PhoneNotice?
    @State private var began = false

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    List {
                        ContactInboxSection(inbox: reader.inbox, onChanged: refreshRequests)
                    }
                    .navigationTitle("Messages")
                    .navigationBarTitleDisplayMode(.inline)
                    .refreshable { await reader.loadRequests() }
                } label: {
                    messagePreview
                }
                .accessibilityIdentifier("inbox.messages")

                NavigationLink {
                    ReviewList(signatures: reader.signatures, inbox: reader.inbox, onSigned: refreshRequests)
                    .navigationTitle("Review")
                    .navigationBarTitleDisplayMode(.inline)
                    .refreshable { await reader.loadRequests() }
                } label: {
                    reviewPreview
                }
                .accessibilityIdentifier("inbox.review")

                NavigationLink {
                    List {
                        NotificationsSection(page: reader.notifications, onChanged: {
                            Task { await reader.loadNotifications() }
                        })
                    }
                    .navigationTitle("Updates")
                    .navigationBarTitleDisplayMode(.inline)
                    .refreshable { await reader.loadNotifications() }
                } label: {
                    InboxRow(title: "Updates", icon: "bell", detail: updates,
                             status: unread)
                }
                .accessibilityIdentifier("inbox.updates")
                NoticeInboxRow(question: question)
            }
            .navigationTitle("Inbox")
            .navigationDestination(item: $opened) { NotificationArrival(id: $0.about) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink("Jobs") { WorkOrdersView() }
                        .accessibilityIdentifier("inbox.jobs")
                }
            }
            .task {
                if !began { began = true; opened = arrived }
                await question.appear()
            }
            .task { await reader.loadInboxSections() }
            .refreshable { await reader.loadInboxSections() }
            .onChange(of: PhoneNotices.shared.arrivals) { Task { await reader.loadInboxSections() } }
            .onReceive(reader.$notifications) {
                guard case .loaded(let page) = $0 else { return }
                InboxBadgeStore.shared.update(unread: page.unread, owner: SupabaseService.currentUserId)
                // Read here, on the web or on another phone: its notice has nothing left to say.
                PhoneNotices.shared.clear(Set(page.rows.filter(\.isRead).compactMap { UUID(uuidString: $0.id) }))
            }
        }
    }

    private func refreshRequests() {
        Task { await reader.loadRequests() }
    }

    private var reviewPreview: InboxRow {
        func row(_ detail: String, _ subject: String? = nil, status: String? = nil) -> InboxRow {
            InboxRow(title: "Review", icon: "signature", detail: detail, status: status, subject: subject)
        }
        switch reader.signatures {
        case .loading: return row("Checking signatures…")
        case .refused: return row("Signatures unavailable")
        case .loaded(let queue):
            let review = ReviewContents(queue, inbox: reader.inbox,
                                        skipping: WorkDaySkips.shared.ids(for: SupabaseService.currentUserId))
            guard let item = review.first else {
                if queue.unreadableItems > 0 { return row(JobCopy.newerVersion(queue.unreadableItems)) }
                if review.total == 0, !review.skipped.isEmpty { return row("Skipped work days · \(review.skipped.count)") }
                return row(review.total > 0 ? "Open for details" : "Signatures and receipts")
            }
            let subject = item.displayTitle ?? item.vehicle?.text ?? item.summary
            let action = item.kind == "work_session" ? "Work day" : item.reviewTitle
            let detail = [action, item.reviewDate].compactMap { $0 }.joined(separator: " · ")
            return row(detail, subject == action ? nil : subject, status: review.countLabel)
        }
    }

    private var messagePreview: InboxRow {
        func row(_ detail: String, _ subject: String? = nil, status: String? = nil) -> InboxRow {
            InboxRow(title: "Messages", icon: "bubble.left.and.bubble.right",
                     detail: detail, status: status, subject: subject)
        }
        switch reader.inbox {
        case .loading: return row("Checking messages…")
        case .refused: return row("Messages unavailable")
        case .loaded(let box):
            let requests = box.incoming.filter { $0.allowsReply(to: $0.requestId) }
            guard let item = requests.first ?? box.incoming.first ?? box.outgoing.first else { return row("No messages yet") }
            let count = requests.count
            let status = count == 0 ? nil : count == 1 ? "1 request" : "\(count.formatted()) requests"
            // Only a pending request can be previewed as an incoming message. An
            // accepted thread's opening request need not be its latest message.
            let detail = requests.first?.message ?? item.contextLabel ?? "Open conversation"
            return row(detail, item.counterpart?.text, status: status)
        }
    }

    private var unread: String? {
        guard case .loaded(let page) = reader.notifications else { return nil }
        guard let n = page.unread, n > 0 else { return nil }
        return "\(n.formatted()) unread"
    }

    private var updates: String {
        switch reader.notifications {
        case .loading: return "Checking notifications…"
        case .refused: return "Updates unavailable"
        case .loaded(let page):
            guard let item = page.rows.first(where: { !$0.isRead }) ?? page.rows.first else {
                return page.unreadableRows > 0 ? JobCopy.newerVersion(page.unreadableRows) : "No updates yet"
            }
            return item.title ?? item.message ?? "Open notification"
        }
    }
}

private struct InboxRow: View {
    let title: String
    let icon: String
    let detail: String
    let status: String?
    var subject: String? = nil
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 5) {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    if let status {
                        if !type.isAccessibilitySize { Spacer(minLength: 0) }
                        Text(status).font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                if let subject {
                    Text(subject).font(.headline).lineLimit(type.isAccessibilitySize ? nil : 2)
                }
                Text(detail).font(.subheadline)
                    .foregroundStyle(subject == nil ? Color.secondary : Color.primary)
                    .lineLimit(type.isAccessibilitySize ? nil : 3)
            }
            .padding(.vertical, 9)
        } icon: {
            Image(systemName: icon)
        }
    }
}

/// The signature queue may include contact requests already delivered
/// to Messages. Move only exact, actionable matches. If either read fails,
/// the surviving route is still usable.
struct ReviewContents {
    let decisions: [SignatureItem]
    let days: [SignatureItem]
    let skipped: [SignatureItem]
    let total: Int
    let available: Int
    let moved: Int

    init(_ queue: SignatureQueue, inbox: JobLoad<ContactInbox>, skipping: Set<String> = []) {
        let messages: Set<String>
        if case .loaded(let loaded) = inbox {
            messages = Set(loaded.incoming.filter { $0.allowsReply(to: $0.requestId) }.map(\.requestId))
        } else {
            messages = []
        }
        let items = queue.items.filter { $0.kind != "contact_request" || !messages.contains($0.refId) }
        moved = queue.items.count - items.count
        decisions = items.filter { $0.kind != "work_session" }
        let sessions = items.filter { $0.kind == "work_session" }
        days = sessions.filter { !skipping.contains($0.refId.lowercased()) }
        skipped = sessions.filter { skipping.contains($0.refId.lowercased()) }
        total = max(queue.coverage?.total ?? 0, queue.items.count) - moved - skipped.count
        available = decisions.filter { SignatureKinds.isKnown($0.kind) }.count + days.count
    }

    var first: SignatureItem? {
        decisions.first(where: { SignatureKinds.isKnown($0.kind) }) ?? days.first
    }

    var countLabel: String? {
        guard total > 0, available == total else { return nil }
        return total == 1 ? "1 item" : "\(total.formatted()) items"
    }
}

struct ReviewList: View {
    let signatures: JobLoad<SignatureQueue>
    var inbox: JobLoad<ContactInbox> = .loading
    var onSigned: (() -> Void)? = nil

    @State private var owner = SupabaseService.currentUserId
    @State private var signing: SignatureItem?
    @State private var opening: SignatureItem?
    @State private var expanded = false
    @State private var pageLimit = 12

    var body: some View {
        List {
            MoneyConfirmationsSection()
            signatureSection
        }
        .sheet(item: $signing) { item in
            WorkSessionSignSheet(item: item) { onSigned?() }
        }
        .sheet(item: $opening, onDismiss: { onSigned?() }) { item in
            SignatureItemSheet(item: item)
        }
    }

    @ViewBuilder private var signatureSection: some View {
        switch signatures {
        case .loading:
            NukeRowSkeleton()
        case .refused(let refusal):
            Section("Signatures") {
                JobRefusalRow(refusal: refusal)
                daysLink
                NavigationLink {
                    SessionConfirmView()
                } label: {
                    Label("Confirm sessions", systemImage: "checklist")
                }
            }
        case .loaded(let queue):
            let review = ReviewContents(queue, inbox: inbox, skipping: WorkDaySkips.shared.ids(for: owner))
            if review.total == 0 && queue.unreadableItems == 0 {
                Label("No signatures waiting", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(minHeight: NukeSize.minTap, alignment: .leading)
            }
            if !review.decisions.isEmpty {
                Section("Decisions") {
                    ForEach(review.decisions.prefix(pageLimit)) { item in signatureRow(item) }
                    if pageLimit < review.decisions.count {
                        Button("Show more decisions") { pageLimit += 12 }
                    }
                }
            }
            if !review.days.isEmpty {
                Section {
                    ForEach(review.days.prefix(expanded ? review.days.count : 3)) { item in signatureRow(item) }
                    if review.days.count > 3 {
                        Button(expanded ? "Show fewer" : "Show all \(review.days.count.formatted()) requests") { expanded.toggle() }
                    }
                    daysLink
                } header: {
                    Text("Work days · \(review.days.count.formatted())")
                } footer: {
                    Text("Requested from your photos. You can also review days across your vehicles.")
                }
            } else {
                // Pending job signatures and days across the garage come from
                // different readers. The latter also contains deferred days.
                Section { daysLink }
            }
            if !review.skipped.isEmpty {
                Section {
                    DisclosureGroup("Skipped on this device · \(review.skipped.count.formatted())") {
                        ForEach(review.skipped) { item in
                            Button {
                                guard let owner, owner == SupabaseService.currentUserId else { return }
                                WorkDaySkips.shared.set(false, id: item.refId, for: owner)
                            } label: {
                                Label(["Restore", item.vehicle?.text, item.reviewDate].compactMap { $0 }
                                    .joined(separator: " · "), systemImage: "arrow.uturn.backward")
                            }
                            .accessibilityIdentifier("review.restore." + item.refId)
                        }
                    }
                }
            }
            if review.available < review.total || queue.unreadableItems > 0 || review.moved > 0 {
                Section {
                    if review.available < review.total {
                        Text("\(review.available.formatted()) of \(review.total.formatted()) available to review here.")
                    }
                    if queue.unreadableItems > 0 { Text(JobCopy.newerVersion(queue.unreadableItems)) }
                    if review.moved > 0 { Text("Contact requests are in Messages.") }
                }
                .font(.footnote).foregroundStyle(.secondary)
                .listRowBackground(Color.clear)
            }
        }
    }

    private var daysLink: some View {
        NavigationLink {
            WorkDaySignView()
                .onDisappear { onSigned?() }
        } label: {
            Label("Review work days", systemImage: "rectangle.stack")
        }
        .accessibilityIdentifier("review.days")
    }

    @ViewBuilder private func signatureRow(_ item: SignatureItem) -> some View {
        if !SignatureKinds.isKnown(item.kind) {
            RootedValueView(label: JobCopy.state(.unknown(item.kind)), value: item.displayTitle ?? item.vehicle?.text ?? "",
                            status: .recorded)
        } else {
            let title = item.displayTitle ?? item.vehicle?.text ?? item.summary ?? item.reviewTitle
            let context = [item.displayTitle != nil ? item.vehicle?.text : nil,
                           item.reviewDate, item.contextSummary, JobCopy.span(item.captureSpanMinutes)]
                .compactMap { $0 }.joined(separator: " · ")
            Button {
                if item.kind == "work_session" { signing = item } else { opening = item }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: item.kind == "work_session" ? "calendar" : "signature")
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.subheadline.weight(.semibold))
                        if title != item.reviewTitle {
                            Text(item.reviewTitle).font(.subheadline)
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
}
