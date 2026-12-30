// PhoneNoticesTests.swift — the rules of a notice on a phone, for both apps (apps/shared-ios/PhoneNotices.swift).
// iOS and the server are stand-ins: nobody is asked for permission and nothing is sent.

import UserNotifications
import XCTest
@testable import NukeCapture

@MainActor
final class PhoneNoticesTests: XCTestCase {
    /// The server, as one phone sees it.
    @MainActor private final class Desk {
        private(set) var registered: [(phone: UUID, token: AppleToken?)] = []
        private(set) var withdrawn: [UUID] = []
        private(set) var looks = 0
        var waiting: [PhoneNotice] = []
        var reachable = true, knowsThePhone = true
        /// Happens while a registration is on its way.
        var meanwhile: (() async -> Void)?

        var server: NoticeServer {
            NoticeServer(register: { @MainActor [self] phone, token in
                try reach()
                registered.append((phone, token))
                knowsThePhone = true
                if let step = meanwhile { meanwhile = nil; await step() }
            }, withdraw: { @MainActor [self] phone in
                try reach()
                withdrawn.append(phone)
            }, fetch: { @MainActor [self] _ in
                looks += 1
                try reach()
                guard knowsThePhone else { throw NoticeServer.Unknown() }
                return waiting
            })
        }

        private func reach() throws { if !reachable { throw URLError(.notConnectedToInternet) } }
    }

    private let suite = "PhoneNoticesTests." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let desk = Desk()
    private let centre = NoticeRehearsal()

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    /// The app starts on this phone and comes to the front.
    private func launch(_ owner: String? = "guest") async -> PhoneNotices {
        let notices = PhoneNotices(defaults: defaults, centre: centre, server: desk.server)
        await notices.belongs(to: owner)?.value
        await notices.keepUp()
        return notices
    }

    private func notice(_ about: UUID = UUID()) -> PhoneNotice {
        PhoneNotice(id: UUID(), request_id: about, notification_id: nil, title: "The house answered", body: "Table for two")
    }

    /// Lets the work a call started by itself run out.
    private func settle() async throws { try await Task.sleep(for: .milliseconds(60)) }

    // ─── The question ───────────────────────────────────────────────────────

    func testTheQuestionComesOnceAndSilenceIsANo() async {
        let app = await launch()
        XCTAssertNil(app.answer)
        let first = await app.takeQuestion()
        XCTAssertTrue(first)
        XCTAssertEqual(app.answer, false)
        let second = await app.takeQuestion()
        XCTAssertFalse(second)
        let afterRelaunch = await launch().takeQuestion()
        XCTAssertFalse(afterRelaunch)
        XCTAssertEqual(centre.asked, 0)
        XCTAssertTrue(desk.registered.isEmpty)
    }

    func testRefusingIOSIsFinal() async {
        centre.allows = false
        let app = await launch()
        _ = await app.takeQuestion()
        await app.turnOn()
        XCTAssertFalse(app.isOn)
        XCTAssertTrue(app.blocked)
        let asksAgain = await launch().takeQuestion()
        XCTAssertFalse(asksAgain)
        XCTAssertTrue(desk.registered.isEmpty)
        XCTAssertEqual(centre.tokensWanted, 0)
    }

    /// iOS's alert takes the app out of the front and brings it back, and the app checks itself each time.
    func testComingBackFromIOSsQuestionKeepsTheYes() async {
        let app = await launch()
        centre.meanwhile = { await app.keepUp() }
        await app.turnOn()
        XCTAssertTrue(app.isOn)
        XCTAssertEqual(desk.registered.count, 1)
        XCTAssertTrue(desk.withdrawn.isEmpty)
    }

    func testNobodyIsAskedWhereAnAnswerCouldNotCount() async {
        let signedOut = await launch(nil).takeQuestion()
        XCTAssertFalse(signedOut)
        centre.status = .denied
        let app = await launch()
        let refusedBefore = await app.takeQuestion()
        XCTAssertFalse(refusedBefore)
        XCTAssertNil(app.answer, "the question wasn't shown, so it isn't used up")
    }

    /// What a screen shows under the question, up to a change of mind in the app's own settings.
    func testTheLineUnderTheQuestionSaysWhatIsTrueNow() async {
        PhoneNotices.rehearse("refuse", owner: "guest", notice: nil)
        let refused = NoticeQuestion()
        await refused.appear()
        await refused.yes()
        XCTAssertEqual(refused.stage, .refused)
        PhoneNotices.rehearse("allow", owner: "guest", notice: nil)
        let question = NoticeQuestion()
        XCTAssertNil(question.stage)
        await question.appear()
        XCTAssertEqual(question.stage, .asked)
        await question.yes()
        XCTAssertEqual(question.stage, .on)
        await PhoneNotices.shared.turnOff()
        XCTAssertNil(question.stage)
        PhoneNotices.rehearse(nil, owner: "guest", notice: nil)
        let late = NoticeQuestion()
        await late.appear()
        XCTAssertNil(late.stage)
    }

    // ─── The server ─────────────────────────────────────────────────────────

    func testAYesRegistersThePhoneAndAgainWithApplesToken() async throws {
        let app = await launch()
        await app.turnOn()
        XCTAssertTrue(app.isOn)
        XCTAssertEqual(centre.tokensWanted, 1)
        XCTAssertEqual(desk.registered.count, 1)
        XCTAssertNil(desk.registered.first?.token)
        for _ in 0..<2 {
            app.got(token: Data([0x0a, 0xff]))
            try await settle()
        }
        XCTAssertEqual(desk.registered.count, 2, "the same token is told once")
        XCTAssertEqual(desk.registered.last?.token?.hex, "0aff")
        XCTAssertEqual(desk.registered.last?.phone, desk.registered.first?.phone)
        _ = await launch()
        XCTAssertEqual(centre.tokensWanted, 2, "Apple can change it, so every launch asks")
        XCTAssertEqual(desk.registered.count, 2, "told today already")
    }

    func testThePhoneIsRegisteredAgainAfterADay() async throws {
        await launch().turnOn()
        let key = try XCTUnwrap(defaults.persistentDomain(forName: suite)?.keys.first)
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(defaults.data(forKey: key))) as? [String: Any])
        var told = try XCTUnwrap(saved["told"] as? [String: Any])
        told["at"] = try XCTUnwrap(told["at"] as? Double) - 90_000
        saved["told"] = told
        defaults.set(try JSONSerialization.data(withJSONObject: saved), forKey: key)
        _ = await launch()
        XCTAssertEqual(desk.registered.count, 2, "or the server takes it for a phone nobody uses")
    }

    func testTurningOffRemovesThePhoneOnceTheServerCanBeReached() async {
        let app = await launch()
        await app.turnOn()
        let phone = desk.registered[0].phone
        desk.reachable = false
        await app.turnOff()
        XCTAssertFalse(app.isOn)
        XCTAssertEqual(centre.tokensDropped, 1)
        XCTAssertTrue(desk.withdrawn.isEmpty)
        desk.reachable = true
        let later = await launch()
        XCTAssertEqual(desk.withdrawn, [phone])
        await later.turnOn()
        XCTAssertEqual(desk.registered.count, 2)
        XCTAssertNotEqual(desk.registered.last?.phone, phone)
    }

    func testTurnedOffWhileRegisteringLeavesNothingBehind() async {
        let app = await launch()
        desk.meanwhile = { await app.turnOff() }
        await app.turnOn()
        XCTAssertFalse(app.isOn)
        XCTAssertEqual(desk.registered.count, 1)
        // Once for the switch, and once more because the registration may have landed after that.
        XCTAssertEqual(desk.withdrawn, [desk.registered[0].phone, desk.registered[0].phone])
    }

    func testAPhoneTheServerForgotRegistersAgain() async {
        let app = await launch()
        await app.turnOn()
        desk.knowsThePhone = false
        desk.waiting = [notice()]
        await app.look()
        XCTAssertEqual(desk.registered.count, 2)
        XCTAssertEqual(desk.registered.last?.phone, desk.registered.first?.phone)
        XCTAssertTrue(centre.posted.isEmpty)
    }

    func testAnotherAccountStartsAgain() async {
        let app = await launch("one")
        await app.turnOn()
        let phone = desk.registered[0].phone
        app.tapped = notice()
        await app.belongs(to: nil)?.value
        XCTAssertEqual(desk.withdrawn, [phone])
        XCTAssertEqual(centre.cleared, [nil], "what was told to the last person goes")
        XCTAssertNil(app.tapped)
        XCTAssertFalse(app.isOn)
        await app.belongs(to: "two")?.value
        XCTAssertNil(app.answer)
        XCTAssertEqual(desk.registered.count, 1)
        let asked = await app.takeQuestion()
        XCTAssertTrue(asked)
        await app.belongs(to: "one")?.value
        XCTAssertTrue(app.isOn, "the first person's yes still stands")
        XCTAssertEqual(desk.registered.count, 2)
        XCTAssertNotEqual(desk.registered.last?.phone, phone)
    }

    // ─── iPhone Settings and backups ────────────────────────────────────────

    func testIPhoneSettingsStopTheNoticesAndBringThemBack() async {
        let app = await launch()
        await app.turnOn()
        centre.status = .denied
        await app.keepUp()
        XCTAssertFalse(app.isOn)
        XCTAssertEqual(desk.withdrawn, [desk.registered[0].phone])
        centre.status = .authorized
        await app.keepUp()
        XCTAssertTrue(app.isOn)
        XCTAssertEqual(desk.registered.count, 2)
    }

    func testAYesFromAnotherPhonesBackupIsAskedAgain() async {
        await launch().turnOn()
        centre.status = .notDetermined   // the backup, on a phone where iOS never asked
        let restored = await launch()
        XCTAssertNil(restored.answer)
        XCTAssertEqual(desk.withdrawn, [desk.registered[0].phone])
        let asked = await restored.takeQuestion()
        XCTAssertTrue(asked)
    }

    // ─── One event, one notice ──────────────────────────────────────────────

    func testOneEventIsOneNoticeAndOnlyTheNewestRings() async {
        let app = await launch()
        await app.turnOn()
        let older = notice(), newer = notice()
        desk.waiting = [older, newer]
        await app.look()
        XCTAssertEqual(centre.posted.map(\.notice), [older, newer])
        XCTAssertEqual(centre.posted.map(\.rings), [false, true])
        XCTAssertEqual(app.arrivals, 1)
        await app.look()
        await launch().look()
        XCTAssertEqual(centre.posted.count, 2, "the server hands a row out until it is a day old")
    }

    /// Every glance at Control Center counts for iOS as coming back to the app.
    func testComingBackWithinAMinuteDoesNotAskTheServerAgain() async {
        let app = await launch()
        await app.turnOn()
        XCTAssertEqual(desk.looks, 1)
        await app.keepUp()
        XCTAssertEqual(desk.looks, 1)
        await app.look()
        XCTAssertEqual(desk.looks, 2, "a wake by iOS always asks")
    }

    func testWhatAppleShowedIsNotToldAgain() async {
        let app = await launch()
        await app.turnOn()
        let onTheLockScreen = notice(), withTheAppOpen = notice(), tapped = notice()
        desk.waiting = [onTheLockScreen]
        centre.there = [onTheLockScreen.id]
        await app.look()
        centre.there = []   // swiped away
        XCTAssertEqual(app.presents(withTheAppOpen.content(rings: true), pushed: true), [.banner, .list, .sound])
        app.taps(tapped.content(rings: true))
        XCTAssertEqual(app.tapped, tapped)
        desk.waiting = [onTheLockScreen, withTheAppOpen, tapped]
        await app.look()
        XCTAssertTrue(centre.posted.isEmpty)
    }

    func testAPushThatComesAfterTheAppsOwnNoticeStaysSilent() async {
        let app = await launch()
        await app.turnOn()
        let event = notice()
        desk.waiting = [event]
        await app.look()
        XCTAssertEqual(app.presents(event.content(rings: true), pushed: false), [.banner, .list, .sound])
        XCTAssertEqual(app.presents(event.content(rings: true), pushed: true), [])
        XCTAssertEqual(app.presents(notice().content(rings: false), pushed: false), [.list])
    }

    func testANoticeIOSDidNotTakeIsTriedAgain() async {
        let app = await launch()
        await app.turnOn()
        desk.waiting = [notice()]
        centre.accepts = false
        await app.look()
        centre.accepts = true
        await app.look()
        XCTAssertEqual(centre.posted.count, 1)
    }

    /// A conversation left open on a locked phone isn't being read, so its answer is told.
    func testAnOpenConversationIsSilentOnlyWhileItIsOnScreen() async throws {
        let app = await launch()
        await app.turnOn()
        let conversation = UUID()
        app.opened(conversation)
        try await settle()
        XCTAssertEqual(centre.cleared, [[conversation]])
        desk.waiting = [notice(conversation)]
        await app.look()
        XCTAssertTrue(centre.posted.isEmpty)
        XCTAssertEqual(app.presents(notice(conversation).content(rings: true), pushed: true), [])
        app.taps(notice(conversation).content(rings: true))
        XCTAssertNil(app.tapped, "it is open already")
        centre.inFront = false
        desk.waiting = [notice(conversation)]
        await app.look()
        XCTAssertEqual(centre.posted.count, 1)
        centre.inFront = true
        app.closed(conversation)
        desk.waiting = [notice(conversation)]
        await app.look()
        XCTAssertEqual(centre.posted.count, 2)
    }

    // ─── What travels ───────────────────────────────────────────────────────

    func testBothLayersCarryTheSameIds() throws {
        let request = UUID(), line = UUID(), id = UUID()
        let own = PhoneNotice(id: id, request_id: request, notification_id: nil, title: "The house answered", body: "Table for two")
        XCTAssertEqual(PhoneNotice(own.content(rings: true)), own)
        XCTAssertEqual(own.content(rings: true).threadIdentifier, request.uuidString.lowercased())
        XCTAssertNil(own.content(rings: false).sound)
        // As the edge function device-notices writes it.
        let push = UNMutableNotificationContent()
        push.userInfo = ["aps": ["sound": "default"],
                         "notice": ["id": id.uuidString.lowercased(), "request_id": NSNull(), "notification_id": line.uuidString.lowercased()]]
        XCTAssertEqual(PhoneNotice(push)?.id, id)
        XCTAssertEqual(PhoneNotice(push)?.about, line)
        XCTAssertNil(PhoneNotice(UNMutableNotificationContent()), "somebody else's notice")
        // As device_notice_fetch answers.
        let row = try JSONDecoder().decode([PhoneNotice].self, from: Data(#"""
        [{"id":"\#(id.uuidString.lowercased())","request_id":"\#(request.uuidString.lowercased())","notification_id":null,
          "title":"The house answered","body":"Table for two","created_at":"2026-12-30T14:05:00+00:00"}]
        """#.utf8))
        XCTAssertEqual(row, [own])
    }

    func testApplesTokenIsHexWithTheEnvironmentTheAppIsSignedFor() {
        XCTAssertEqual(AppleToken(Data([0x00, 0x0f, 0xa0]), environment: "sandbox").hex, "000fa0")
        func signed(_ rights: String) -> Data {
            Data([0x30, 0x82, 0xff]) + Data("""
            <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Entitlements</key><dict>\(rights)</dict></dict></plist>
            """.utf8) + Data([0xff, 0x00])
        }
        XCTAssertEqual(AppleToken.environment(profile: signed("<key>aps-environment</key><string>development</string>")), "sandbox")
        XCTAssertEqual(AppleToken.environment(profile: signed("<key>aps-environment</key><string>production</string>")), "production")
        XCTAssertEqual(AppleToken.environment(profile: signed("")), "production")
        XCTAssertEqual(AppleToken.environment(profile: nil), "production", "TestFlight and the App Store carry no profile")
    }
}
