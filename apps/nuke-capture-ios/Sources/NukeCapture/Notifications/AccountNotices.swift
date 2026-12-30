// AccountNotices.swift — the signed-in account is told on this iPhone what arrives in its Inbox (user_notifications).
//
// apps/shared-ios/PhoneNotices.swift does the work for both apps. This is Nuke's part: the server as the signed-in account
// reaches it, the question at the foot of the Inbox, the switch in Account, and the page a tapped notice opens.

import Supabase
import SwiftUI

extension PhoneNotices {
    /// SessionStore says whose phone it is, once the session is restored and at every sign-in and sign-out.
    static func startForAccount() {
        #if DEBUG
        if FixtureBackend.isActive {
            return rehearse(ProcessInfo.processInfo.environment["NUKE_FIXTURE_NOTICES"], owner: FixtureBackend.userId,
                            notice: ContactFixtures.phoneNotice)
        }
        #endif
        shared.start(server: .account)
    }
}

extension NoticeServer {
    private struct Phone: Encodable { let p_phone: UUID }
    private struct Registration: Encodable {
        let p_app = "ag.nuke.capture"
        let p_phone: UUID
        let p_token, p_environment: String?
    }

    static let account = NoticeServer(
        register: { phone, token in
            try await SupabaseService.client.rpc("device_notice_register", params: Registration(
                p_phone: phone, p_token: token?.hex, p_environment: token?.environment)).execute()
        },
        withdraw: { phone in
            try await SupabaseService.client.rpc("device_notice_withdraw", params: Phone(p_phone: phone)).execute()
        },
        fetch: { phone in
            do {
                let data = try await SupabaseService.client.rpc("device_notice_fetch", params: Phone(p_phone: phone)).execute().data
                return try JSONDecoder().decode([PhoneNotice].self, from: data)
            } catch let error as PostgrestError where error.code == "PT404" { throw Unknown() }
        })
}

/// At the foot of the Inbox, once for each account on this iPhone. Left alone, it is gone the next time the app starts.
struct NoticeInboxRow: View {
    let question: NoticeQuestion

    var body: some View {
        switch question.stage {
        case nil:
            EmptyView()
        case .asked, .waiting:
            Section {
                Button("Turn On Notices") { Task { await question.yes() } }
                    .disabled(question.stage == .waiting)
                    .accessibilityIdentifier("inbox.notices.on")
            } footer: {
                Text("Get a notice on this iPhone when something new arrives.")
            }
        case .on:
            Section {} footer: {
                Text("Notices are on. One can arrive late; what came in is always here.").accessibilityIdentifier("inbox.notices.state")
            }
        case .refused:
            Section {} footer: {
                Text("Notices are off for Nuke in iPhone Settings.").accessibilityIdentifier("inbox.notices.state")
            }
        }
    }
}

/// The standing switch, in Account.
struct NoticeAccountSection: View {
    @Bindable private var notices = PhoneNotices.shared

    var body: some View {
        Section {
            Toggle("Notices on this iPhone", isOn: $notices.isOn)
                .accessibilityIdentifier("account.notices")
            if notices.blocked, let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                Button("Open iPhone Settings") { UIApplication.shared.open(settings) }
                    .accessibilityIdentifier("account.notices.settings")
            }
        } footer: {
            Text(notices.blocked ? "Notices are off for Nuke in iPhone Settings."
                 : "Shows the title of what arrives in your Inbox, never the message. A notice can arrive late.")
                .accessibilityIdentifier("account.notices.explanation")
        }
    }
}

/// What a tapped notice opens: the page its row in Updates opens. The row is read by its id, because it can be older than the
/// latest fifty.
struct NotificationArrival: View {
    let id: UUID
    @State private var row: JobLoad<UserNotification> = .loading

    var body: some View {
        Group {
            switch row {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .refused(let refusal):
                List { JobRefusalRow(refusal: refusal) }.navigationTitle("Update").refreshable { await load() }
            case .loaded(let n):
                switch n.route {
                // The web opens only from a tap on the row, and a row without a subject is its own page.
                case .web, .none: List { NotificationRowLink(notification: n) { await read(n) } }.navigationTitle("Update")
                default: NotificationRowLink.destination(n.route)
                }
            }
        }
        .task { await load() }
        .onAppear { PhoneNotices.shared.opened(id) }
        .onDisappear { PhoneNotices.shared.closed(id) }
    }

    private func load() async {
        row = await NotificationReaders.one(id.uuidString.lowercased())
        if case .loaded(let n) = row { await read(n) }
    }

    private func read(_ n: UserNotification) async {
        guard !n.isRead, await NotificationReaders.markRead(n.id) == nil else { return }
        await InboxBadgeStore.shared.refresh()
    }
}

/// The same page over a sheet that is already up.
struct NotificationArrivalSheet: View {
    let id: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            NotificationArrival(id: id).toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("arrival.done") }
            }
        }
    }
}
