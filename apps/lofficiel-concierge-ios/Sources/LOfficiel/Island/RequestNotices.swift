// RequestNotices.swift — the guest is told on this phone that the house answered.
//
// apps/shared-ios/PhoneNotices.swift does the work for both apps. This is what belongs to this one: the guest is the phone itself
// (there is no account), the question stands once under a request the house has, and a tapped notice opens that conversation.

import SwiftUI

/// UIKit's door for Apple's push token. SwiftUI has none.
final class LOfficielDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PhoneNotices.shared.got(token: deviceToken)
    }
}

extension PhoneNotices {
    static func startForGuest() {
        #if DEBUG
        if GuideStore.testing {
            return rehearse(RequestStore.noticeTest, owner: "guest", notice: RequestStore.shared.requests.first.map {
                PhoneNotice(id: UUID(), request_id: $0.id, notification_id: nil, title: "The house answered", body: $0.subject)
            })
        }
        #endif
        shared.start(server: .guest, refreshTask: "ag.nuke.lofficiel.notices")
        shared.belongs(to: "guest")
    }
}

extension NoticeServer {
    private struct Phone: Encodable { let p_phone: UUID }
    private struct Registration: Encodable {
        let p_app = "ag.nuke.lofficiel"
        let p_phone, p_client_id: UUID
        let p_token, p_environment: String?
    }
    private struct Answer: Decodable {}

    static let guest = NoticeServer(
        register: { phone, token in
            let guest = await RequestStore.shared.clientId
            _ = try await IslandREST.rpc("device_notice_register", Registration(
                p_phone: phone, p_client_id: guest, p_token: token?.hex, p_environment: token?.environment), as: Answer.self)
        },
        withdraw: { phone in _ = try await IslandREST.rpc("device_notice_withdraw", Phone(p_phone: phone), as: Answer.self) },
        fetch: { phone in
            do { return try await IslandREST.rpc("device_notice_fetch", Phone(p_phone: phone), as: PhoneNotice.self) }
            catch let error as NSError where error.domain == IslandREST.domain && error.code == 404 { throw Unknown() }
        })
}

/// Whether to tell the guest when the house answers. It stands under the first request the house has. Left alone, it doesn't come back.
struct NoticeAsk: View {
    let request: IslandRequest
    @State private var question = NoticeQuestion()

    private var waits: Bool { !["sending", "unsent"].contains(request.status) && !RequestLadder.isFinished(request.status) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch question.stage {
            case nil:
                EmptyView()
            case .asked, .waiting:
                Text("Would you like a notice on this phone when the house answers?")
                HouseButton(title: "Tell me", busy: question.stage == .waiting) { Task { await question.yes() } }
                    .accessibilityIdentifier("notice.yes")
            case .on:
                Text("A notice will show on this phone. It can come later than the answer itself.").accessibilityIdentifier("notice.on")
            case .refused:
                Text("Notices are off for this app in iPhone Settings.").accessibilityIdentifier("notice.refused")
            }
        }
        .font(.avenir(15)).fixedSize(horizontal: false, vertical: true)
        .task(id: waits) { if waits { await question.appear() } }
    }
}

/// The standing switch, in Guide preferences.
struct NoticeChoice: View {
    @Bindable private var notices = PhoneNotices.shared

    var body: some View {
        Eyebrow("From the house")
        Toggle("Notices on this phone", isOn: $notices.isOn)
            .accessibilityIdentifier("choices.notices").font(.headline)
        Text("Show a notice when the house answers a request or moves it along. It can come later than the answer itself, which is always in Plans, under Requests. While this is on we keep an address for this phone. Switch off to remove it.")
            .font(.subheadline).foregroundStyle(Color.roomInkSoft)
        if notices.blocked, let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
            Text("Notices are off for this app in iPhone Settings.").font(.subheadline).accessibilityIdentifier("choices.notices.blocked")
            Button("Open iPhone Settings") { UIApplication.shared.open(settings) }.buttonStyle(.glass)
        }
    }
}

/// What a tapped notice opens: the conversation, or every request when this phone no longer keeps that one.
struct NoticeArrival: View {
    let request: UUID?

    var body: some View {
        NavigationStack {
            if let kept = RequestStore.shared.requests.first(where: { $0.id == request }) {
                GuideConversation(request: kept).toolbar { ToolbarItem(placement: .cancellationAction) { GuideClose() } }
            } else { RequestsTray() }
        }
        .tint(Color.roomRed)
    }
}
