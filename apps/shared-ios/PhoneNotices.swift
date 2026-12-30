// PhoneNotices.swift — how this phone learns that something happened, compiled into the Nuke app and the St Barth app from this
// folder. Each app adds how it reaches the server and which screen a tapped notice opens.
//
// An event is one row of public.device_notices, and its id is the notice's name on the phone whichever way it comes:
//   Apple's push    the server sends it (edge function device-notices), once the house has an Apple key;
//   the app's look  iOS wakes the app when iOS likes, the app asks device_notice_fetch and posts what it gets itself.
// The server gives a row to one of the two and the phone keeps the ids it has shown, so one event is one notice.
//
// A person is asked once, by a screen, where it makes sense, never at launch. Shown and left alone is a no. After a no, only the
// person's own switch turns notices on.

import BackgroundTasks
import SwiftUI
import UserNotifications

/// One notice, as the server hands it over and as iOS carries it.
struct PhoneNotice: Decodable, Hashable, Identifiable {
    let id: UUID
    let request_id, notification_id: UUID?
    let title, body: String

    /// The request or the Inbox line it is about. Notices about one thing stack, and opening that thing clears them.
    var about: UUID { request_id ?? notification_id ?? id }
}

extension PhoneNotice {
    /// Read back from what iOS shows. Apple's push and the app's own notice carry the same three ids.
    init?(_ content: UNNotificationContent) {
        func uuid(_ value: Any?) -> UUID? { (value as? String).flatMap(UUID.init(uuidString:)) }
        guard let ids = content.userInfo["notice"] as? [String: Any], let id = uuid(ids["id"]) else { return nil }
        self.init(id: id, request_id: uuid(ids["request_id"]), notification_id: uuid(ids["notification_id"]),
                  title: content.title, body: content.body)
    }

    /// The same notice Apple would have shown. One that doesn't ring goes into the list without lighting the screen.
    func content(rings: Bool) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = about.uuidString.lowercased()
        content.userInfo = ["notice": ["id": id, "request_id": request_id, "notification_id": notification_id]
            .compactMapValues { $0?.uuidString.lowercased() }]
        content.interruptionLevel = rings ? .active : .passive
        content.sound = rings ? .default : nil
        return content
    }
}

/// Apple's address for this app on this phone.
struct AppleToken: Codable, Equatable {
    let hex: String
    /// "sandbox" for an app signed for development, "production" for TestFlight and the App Store.
    let environment: String

    init(_ data: Data, environment: String = AppleToken.environment) {
        hex = data.map { String(format: "%02x", $0) }.joined()
        self.environment = environment
    }

    static var environment: String {
        #if targetEnvironment(simulator)
        return "sandbox"
        #else
        let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        return environment(profile: profile.flatMap { try? Data(contentsOf: $0) })
        #endif
    }

    /// The signing profile decides, not the build configuration: a release build put on a phone from Xcode is still a development one.
    /// An app from TestFlight or the App Store carries no profile.
    static func environment(profile: Data?) -> String {
        guard let profile, let start = profile.range(of: Data("<plist".utf8)), let end = profile.range(of: Data("</plist>".utf8)),
              start.lowerBound < end.lowerBound,
              let plist = try? PropertyListSerialization.propertyList(from: Data(profile[start.lowerBound..<end.upperBound]), format: nil),
              let rights = (plist as? [String: Any])?["Entitlements"] as? [String: Any] else { return "production" }
        return rights["aps-environment"] as? String == "development" ? "sandbox" : "production"
    }
}

/// The server's three doors, as one app reaches them.
struct NoticeServer {
    /// `fetch` throws this when the server doesn't know the phone.
    struct Unknown: Error {}
    var register: (_ phone: UUID, _ token: AppleToken?) async throws -> Void
    var withdraw: (_ phone: UUID) async throws -> Void
    var fetch: (_ phone: UUID) async throws -> [PhoneNotice]
}

/// What the app needs from iOS. A test puts its own in place.
@MainActor protocol NoticeCentre {
    func standing() async -> UNAuthorizationStatus
    /// iOS's own question, the first time. Afterwards it answers at once.
    func ask() async -> Bool
    func delivered() async -> Set<UUID>
    func post(_ notice: PhoneNotice, rings: Bool) async throws
    /// Takes delivered notices away: the ones about these things, or all of them.
    func clear(about things: Set<UUID>?) async
    func wantToken()
    func dropToken()
    /// The app is on screen. A conversation left open on a locked phone isn't being read.
    var inFront: Bool { get }
}

private struct AppleCentre: NoticeCentre {
    private var centre: UNUserNotificationCenter { .current() }
    func standing() async -> UNAuthorizationStatus { await centre.notificationSettings().authorizationStatus }
    func ask() async -> Bool { (try? await centre.requestAuthorization(options: [.alert, .sound])) ?? false }
    func delivered() async -> Set<UUID> { Set(await centre.deliveredNotifications().compactMap { PhoneNotice($0.request.content)?.id }) }
    func post(_ notice: PhoneNotice, rings: Bool) async throws {
        try await centre.add(UNNotificationRequest(identifier: notice.id.uuidString.lowercased(), content: notice.content(rings: rings), trigger: nil))
    }
    func clear(about things: Set<UUID>?) async {
        let gone = await centre.deliveredNotifications().filter { shown in
            guard let notice = PhoneNotice(shown.request.content) else { return false }
            return things?.contains(notice.about) ?? true
        }
        centre.removeDeliveredNotifications(withIdentifiers: gone.map(\.request.identifier))
    }
    func wantToken() { UIApplication.shared.registerForRemoteNotifications() }
    func dropToken() { UIApplication.shared.unregisterForRemoteNotifications() }
    var inFront: Bool { UIApplication.shared.applicationState == .active }
}

@MainActor @Observable
final class PhoneNotices {
    /// Replaced only by a rehearsal, before the first screen is drawn.
    private(set) static var shared = PhoneNotices()

    /// The person's yes or no. Nil: not asked yet on this phone.
    private(set) var answer: Bool?
    /// iPhone Settings has notices off for this app, which no answer in here can change.
    private(set) var blocked = false
    /// A tapped notice, until a screen has opened what it is about.
    var tapped: PhoneNotice?
    /// Goes up when a notice comes in with the app open, so the screen underneath can read again.
    private(set) var arrivals = 0
    /// iOS's own question is up.
    private(set) var asking = false

    /// The standing switch of an app's settings.
    var isOn: Bool {
        get { answer == true && !blocked }
        set { Task { if newValue { await turnOn() } else { await turnOff() } } }
    }

    private struct Told: Codable { let phone: UUID; let token: AppleToken?; let at: Date }
    private struct Saved: Codable {
        /// Whose phone this is: the signed-in account, or the guest.
        var owner: String?
        var answers: [String: Bool] = [:]
        /// This phone's name at the server, made here, and all it takes to collect the notices. A new owner gets a new one.
        var phone: UUID?
        /// What the server was last told about it.
        var told: Told?
        /// Names the server may still hold though nobody here wants them.
        var leaving: [UUID] = []
        /// Kept longer than the day the server hands a notice out.
        var shown: [UUID: Date] = [:]
    }
    @ObservationIgnored private var saved: Saved
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let centre: NoticeCentre
    @ObservationIgnored private var server: NoticeServer?
    @ObservationIgnored private var token: AppleToken?
    @ObservationIgnored private var tokenWanted = false
    @ObservationIgnored private var registering = false
    @ObservationIgnored private var looking = false
    @ObservationIgnored private var lastLook = Date.distantPast
    @ObservationIgnored private var reading: UUID?
    @ObservationIgnored private var refreshTask: String?
    @ObservationIgnored private let delegate = NoticeDelegate()
    private static let key = "phone.notices.v1"

    init(defaults: UserDefaults = .standard, centre: NoticeCentre? = nil, server: NoticeServer? = nil) {
        self.defaults = defaults
        self.centre = centre ?? AppleCentre()
        self.server = server
        saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        answer = saved.owner.flatMap { [saved] in saved.answers[$0] }
    }

    private func save() { defaults.set(try? JSONEncoder().encode(saved), forKey: Self.key) }

    // ─── Launch ─────────────────────────────────────────────────────────────

    /// Called while the app launches: iOS hands over the notice that opened the app, and a background wake, only to who is ready by then.
    /// `refreshTask` is for an app without a background refresh of its own; iOS keeps one refresh booked per app.
    func start(server: NoticeServer, refreshTask: String? = nil) {
        self.server = server
        UNUserNotificationCenter.current().delegate = delegate
        if let refreshTask { take(refreshTask) }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = Task { await self?.keepUp() } }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.book() }
        }
    }

    /// Whose phone this is from now on; nil is signed out. The last person's notices stop here, and the next one is asked in turn.
    @discardableResult
    func belongs(to owner: String?) -> Task<Void, Never>? {
        guard server != nil, saved.owner != owner else { return nil }
        let changedHands = saved.owner != nil
        letGo()
        saved.owner = owner
        answer = owner.flatMap { saved.answers[$0] }
        tapped = nil
        save()
        return Task {
            if changedHands { await centre.clear(about: nil) }
            await keepUp()
        }
    }

    /// The app is in front. What the server doesn't know yet is told, and what it still holds for this phone is collected.
    func keepUp() async {
        let standing = await centre.standing()
        blocked = standing == .denied
        if answer == true, !asking {
            if standing == .notDetermined {
                // Nobody was asked on this phone: the yes came over in another phone's backup.
                letGo()
                if let owner = saved.owner { saved.answers[owner] = nil }
                answer = nil
                save()
            } else if blocked {
                letGo()
            } else {
                if !tokenWanted { tokenWanted = true; centre.wantToken() }
                await register()
                if Date.now.timeIntervalSince(lastLook) > 60 { await look() }
            }
        }
        await takeLeave()
    }

    // ─── The question ───────────────────────────────────────────────────────

    /// True once for each person on this phone, and only while an answer can count. Taking the question uses it up.
    func takeQuestion() async -> Bool {
        let standing = await centre.standing()
        guard server != nil, let owner = saved.owner, saved.answers[owner] == nil, standing != .denied else { return false }
        settle(false)
        return true
    }

    private func settle(_ yes: Bool) {
        guard let owner = saved.owner else { return }
        saved.answers[owner] = yes
        answer = yes
        save()
    }

    /// The person said yes. If iOS says no, now or from before, notices start when iPhone Settings allows them.
    func turnOn() async {
        guard server != nil, let owner = saved.owner else { return }
        asking = true
        blocked = false
        settle(true)
        blocked = !(await centre.ask())
        asking = false
        guard saved.owner == owner, answer == true else { return }
        await keepUp()
    }

    func turnOff() async {
        settle(false)
        letGo()
        await takeLeave()
    }

    // ─── The server ─────────────────────────────────────────────────────────

    /// Apple's token, from the app delegate. It can change, so every launch asks for it again.
    func got(token data: Data) {
        guard answer == true else { return }
        token = AppleToken(data)
        Task { await register() }
    }

    private func register() async {
        guard let server, !registering, answer == true, !blocked, saved.owner != nil else { return }
        registering = true
        defer { registering = false }
        // Again when the token came in meanwhile, and once a day so the server knows the phone is in use.
        while answer == true, !blocked {
            let phone = saved.phone ?? UUID()
            saved.phone = phone
            if let told = saved.told, told.phone == phone, token == nil || token == told.token,
               told.at > .now.addingTimeInterval(-86_400) { return }
            let sent = token
            do { try await server.register(phone, sent) } catch { return save() }
            guard saved.phone == phone else {
                // Turned off, or signed out, while this was on its way.
                saved.leaving.append(phone)
                save()
                return await takeLeave()
            }
            saved.told = Told(phone: phone, token: sent ?? saved.told?.token, at: .now)
            save()
        }
    }

    /// Stops here and now. The server hears of it as soon as it can be reached.
    private func letGo() {
        token = nil
        guard let phone = saved.phone else { return }
        tokenWanted = false
        centre.dropToken()
        saved.leaving.append(phone)
        saved.phone = nil
        saved.told = nil
        save()
    }

    private func takeLeave() async {
        guard let server else { return }
        for phone in saved.leaving {
            do { try await server.withdraw(phone) } catch { return }
            saved.leaving.removeAll { $0 == phone }
            save()
        }
    }

    // ─── The app's own look ─────────────────────────────────────────────────

    /// Asks what this phone hasn't been told and posts it. The newest one rings; older ones that waited with it go into the list.
    func look() async {
        guard let server, !looking, answer == true else { return }
        looking = true
        defer { looking = false }
        blocked = await centre.standing() == .denied
        await register()
        guard answer == true, !blocked, let phone = saved.phone, saved.told?.phone == phone else { return }
        lastLook = .now
        let waiting: [PhoneNotice]
        do { waiting = try await server.fetch(phone) } catch is NoticeServer.Unknown {
            // Forgotten there, after months unseen or for a newer phone. It starts again with nothing waiting.
            saved.told = nil
            return await register()
        } catch { return }
        let there = await centre.delivered()
        guard saved.phone == phone else { return }
        saved.shown = saved.shown.filter { $0.value > .now.addingTimeInterval(-3 * 86_400) }
        let new = waiting.filter { saved.shown[$0.id] == nil && !there.contains($0.id) }
        // Written down first. Cut short here, a notice is missed; the other way round it could come twice.
        for notice in waiting { saved.shown[notice.id] = .now }
        save()
        let told = new.filter { !isRead($0) }
        for notice in told {
            do { try await centre.post(notice, rings: notice == told.last) } catch { saved.shown[notice.id] = nil; save() }
        }
        if !new.isEmpty { arrivals += 1 }
    }

    private func take(_ id: String) {
        // An id that isn't in Info.plist can't be taken.
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        guard permitted.contains(id) else { return }
        let taken = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                self?.book()   // the next one first: this one can be cut short
                let work = Task { await self?.look(); task.setTaskCompleted(success: !Task.isCancelled) }
                task.expirationHandler = { work.cancel() }
            }
        }
        if taken { refreshTask = id }
    }

    private func book() {
        guard let refreshTask, isOn else { return }
        let request = BGAppRefreshTaskRequest(identifier: refreshTask)
        request.earliestBeginDate = .now.addingTimeInterval(15 * 60)
        // Refused on a simulator and while the person has background refresh off. Opening the app still looks.
        try? BGTaskScheduler.shared.submit(request)
    }

    // ─── On screen ──────────────────────────────────────────────────────────

    /// A screen shows this now. Its notices leave the Notification Center, and one still waiting at the server isn't told.
    func opened(_ thing: UUID) {
        reading = thing
        Task { await centre.clear(about: [thing]); await look() }
    }

    func closed(_ thing: UUID) { if reading == thing { reading = nil } }

    private func isRead(_ notice: PhoneNotice) -> Bool { centre.inFront && notice.about == reading }

    /// These have been seen some other way.
    func clear(_ things: Set<UUID>) {
        guard answer == true, !things.isEmpty else { return }
        Task { await centre.clear(about: things) }
    }

    /// A notice comes in while the app is in front.
    func presents(_ content: UNNotificationContent, pushed: Bool) -> UNNotificationPresentationOptions {
        guard let notice = PhoneNotice(content) else { return [.banner, .list, .sound] }
        let again = pushed && saved.shown[notice.id] != nil
        saved.shown[notice.id] = .now
        save()
        arrivals += 1
        if again || isRead(notice) { return [] }
        return content.interruptionLevel == .passive ? [.list] : [.banner, .list, .sound]
    }

    func taps(_ content: UNNotificationContent) {
        guard let notice = PhoneNotice(content) else { return }
        saved.shown[notice.id] = .now
        save()
        arrivals += 1
        if notice.about != reading { tapped = notice }
    }

    /// Opens a page over a sheet that is already up, so what was tapped isn't hidden and nobody loses their place.
    /// False when nothing is up: the app then shows its own screen for it.
    static func opensOver(_ page: some View) -> Bool {
        let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        var top = root
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        guard let top, top !== root else { return false }
        top.present(UIHostingController(rootView: page), animated: true)
        return true
    }
}

private final class NoticeDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        let request = notification.request
        Task { @MainActor in done(PhoneNotices.shared.presents(request.content, pushed: request.trigger is UNPushNotificationTrigger)) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let content = response.notification.request.content
        Task { @MainActor in PhoneNotices.shared.taps(content); done() }
    }
}

/// The one question, as a screen holds it. The app draws it; this says how far it has come.
@MainActor @Observable
final class NoticeQuestion {
    enum Stage { case asked, waiting, on, refused }
    private var shown = false
    private var answered = false

    /// What the screen says now. Nil: nothing, also once the person has turned notices off again.
    var stage: Stage? {
        guard shown else { return nil }
        let notices = PhoneNotices.shared
        return !answered ? .asked : notices.asking ? .waiting : notices.isOn ? .on : notices.blocked ? .refused : nil
    }

    func appear() async {
        if !shown, await PhoneNotices.shared.takeQuestion() { shown = true }
    }

    func yes() async {
        guard stage == .asked else { return }
        answered = true
        await PhoneNotices.shared.turnOn()
    }
}

#if DEBUG
/// Stands in for iOS and the server in tests: nothing leaves the phone and Apple's own question never comes up.
@MainActor final class NoticeRehearsal: NoticeCentre {
    var status: UNAuthorizationStatus
    var allows: Bool
    var there: Set<UUID> = []
    var inFront = true
    var accepts = true
    /// Happens while iOS's question is up.
    var meanwhile: (() async -> Void)?
    private(set) var posted: [(notice: PhoneNotice, rings: Bool)] = []
    private(set) var cleared: [Set<UUID>?] = []
    private(set) var asked = 0, tokensWanted = 0, tokensDropped = 0

    init(status: UNAuthorizationStatus = .notDetermined, allows: Bool = true) { self.status = status; self.allows = allows }

    func standing() async -> UNAuthorizationStatus { status }
    func ask() async -> Bool {
        asked += 1
        if let step = meanwhile { meanwhile = nil; await step() }
        if status == .notDetermined { status = allows ? .authorized : .denied }
        return status == .authorized
    }
    func delivered() async -> Set<UUID> { there }
    func post(_ notice: PhoneNotice, rings: Bool) async throws {
        guard accepts else { throw CancellationError() }
        posted.append((notice, rings))
    }
    func clear(about things: Set<UUID>?) async { cleared.append(things) }
    func wantToken() { tokensWanted += 1 }
    func dropToken() { tokensDropped += 1 }
}

extension PhoneNotices {
    /// A screen test's phone. The script says what iOS's own question gets, "allow" or "refuse"; or that `notice` is tapped, which
    /// opens the app ("tap") or brings it back to the front ("tap-later"). Otherwise the question was asked long ago and left alone.
    static func rehearse(_ script: String?, owner: String?, notice: PhoneNotice?) {
        let name = "phone.notices.rehearsal"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        shared = PhoneNotices(defaults: defaults, centre: NoticeRehearsal(allows: script != "refuse"),
                              server: NoticeServer(register: { _, _ in }, withdraw: { _ in }, fetch: { _ in [] }))
        shared.belongs(to: owner)
        if script != "allow", script != "refuse" { shared.settle(false) }
        if script == "tap" { shared.tapped = notice }
        guard script == "tap-later" else { return }
        // Only once the app has been left: a launch counts as coming to the front too.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { shared.tapped = notice }
            }
        }
    }
}
#endif
