// ContactThreadView.swift — one Contact via Nuke conversation.
//
// The request and its messages from contact_thread_read; a composer only when the server says
// can_post (after the recipient accepts). Refreshes on appear, on pull-to-refresh and when a notice comes in.

import SwiftUI

struct ContactThreadView: View {
    let requestId: String
    var loadOnAppear = true
    var onChanged: (() -> Void)?

    @State private var thread: JobLoad<ContactThread>
    @State private var draft = ""
    @State private var busy = false
    @State private var failure: String?

    init(requestId: String, thread: JobLoad<ContactThread> = .loading, loadOnAppear: Bool = true,
         onChanged: (() -> Void)? = nil) {
        self.onChanged = onChanged
        self.requestId = requestId
        self.loadOnAppear = loadOnAppear
        _thread = State(initialValue: thread)
    }

    var body: some View {
        List {
            switch thread {
            case .loading:
                Section { HStack(spacing: 8) { ProgressView(); Text("Loading…").font(.footnote).foregroundStyle(.secondary) } }
            case .refused(let refusal):
                Section { JobRefusalRow(refusal: refusal) }
            case .loaded(let t) where t.request?.requestId != requestId:
                Text("This conversation could not be matched to the request. Pull down to check again.")
                    .accessibilityIdentifier("thread.unmatched")
            case .loaded(let t):
                if let r = t.request {
                    Section {
                        RootedValueView(label: r.direction == "incoming" ? "From" : "To",
                                        value: r.counterpart?.text ?? "Unnamed party", status: .attributed)
                        RootedValueView(label: "About", value: ContactCopy.context(r.contextKind, r.contextLabel, incoming: r.direction == "incoming"),
                                        status: .recorded)
                        RootedValueView(label: "Status", value: ContactCopy.status(r.status), status: .recorded)
                        if let m = r.message {
                            Text(m).font(.footnote)
                        }
                        if r.allowsReply(to: requestId), !t.canPost {
                            HStack {
                                Button("Accept") { Task { await respond(r, accept: true) } }
                                    .buttonStyle(.borderedProminent)
                                    .accessibilityIdentifier("thread.accept")
                                Button("Decline") { Task { await respond(r, accept: false) } }
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("thread.decline")
                                if busy { ProgressView() }
                            }
                            .disabled(busy)
                            if let failure { Text(failure).font(.footnote).foregroundStyle(.secondary) }
                        }
                    } header: {
                        Text("Request")
                    }
                }
                Section {
                    if t.messages.isEmpty {
                        Text(t.canPost ? "No messages yet." : "Messages open once the request is accepted.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(t.messages) { m in
                        VStack(alignment: m.fromYou ? .trailing : .leading, spacing: 2) {
                            Text(m.fromYou ? "You" : (m.author?.text ?? "Unnamed party"))
                                .font(.caption2).foregroundStyle(.secondary)
                            Text(m.body).font(.callout)
                                .padding(8)
                                .background(m.fromYou ? Color.accentColor.opacity(0.15) : Color(.secondarySystemFill),
                                            in: RoundedRectangle(cornerRadius: 10))
                            if let when = JobClock.local(m.createdAt) {
                                Text(when).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: m.fromYou ? .trailing : .leading)
                        .listRowSeparator(.hidden)
                    }
                } header: {
                    Text("Messages")
                } footer: {
                    Text("\(ContactCopy.whoCanRead(t.request?.recipientKind, context: t.request?.contextKind)) \(ContactCopy.neverShared)")
                }
                if t.canPost {
                    Section {
                        TextField("Write a message", text: $draft, axis: .vertical)
                            .lineLimit(1...6)
                            .accessibilityIdentifier("thread.draft")
                        Button {
                            Task { await post() }
                        } label: {
                            if busy { ProgressView() } else { Text("Send").bold() }
                        }
                        .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("thread.send")
                        if let failure {
                            Text(failure).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .task { if loadOnAppear { await load() } }
        .refreshable { await load() }
        .onChange(of: PhoneNotices.shared.arrivals) { Task { await load() } }
    }

    @State private var reads = ReadRequestGuard()

    private func load() async {
        let request = reads.begin()
        let owner = SupabaseService.currentUserId
        let result = await ContactReaders.thread(requestId)
        guard !Task.isCancelled, owner == SupabaseService.currentUserId, reads.isCurrent(request) else { return }
        thread = result
    }

    private func respond(_ request: ContactItem, accept: Bool) async {
        guard !busy, request.allowsReply(to: requestId),
              case .loaded(let current) = thread, current.request == request, !current.canPost else { return }
        let owner = SupabaseService.currentUserId
        busy = true
        failure = nil
        defer { busy = false }
        let reason = await ContactReaders.respond(requestId, accept: accept)
        guard owner == SupabaseService.currentUserId else { return }
        if let reason {
            failure = reason
        } else {
            thread = .loading
            onChanged?()
            await load()
        }
    }

    private func post() async {
        busy = true
        failure = nil
        defer { busy = false }
        if let reason = await ContactReaders.post(requestId, body: draft) {
            failure = "Not sent. \(reason)"
        } else {
            draft = ""
            onChanged?()
            await load()
        }
    }
}
