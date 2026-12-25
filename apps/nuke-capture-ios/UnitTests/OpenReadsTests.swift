// OpenReadsTests.swift: the app opening sends each read once; coming back to it reads again.

import SwiftUI
import XCTest
@testable import NukeCapture

@MainActor
final class OpenReadsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func store() -> UserDefaults {
        let name = "OpenReadsTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        addTeardownBlock { d.removePersistentDomain(forName: name) }
        return d
    }

    private func reads(app: UIApplication.State = .inactive, _ phases: [(ScenePhase, TimeInterval)]) -> Int {
        var open = OpenReads()
        open.started(now: t0, app: app)
        return 1 + phases.filter { open.shouldRead(on: $0.0, now: t0.addingTimeInterval($0.1)) }.count
    }

    func testAColdOpenReadsOnce() {
        XCTAssertEqual(reads([(.inactive, 0.1), (.active, 0.4)]), 1)
    }

    func testEveryReturnReadsAgain() {
        XCTAssertEqual(reads([(.active, 0.4), (.inactive, 1), (.background, 1.2), (.inactive, 2), (.active, 2.1)]), 2)
        XCTAssertEqual(reads([(.background, 1), (.active, 2)]), 2, "away and back inside the window")
        XCTAssertEqual(reads([(.active, 0.4), (.inactive, 1), (.active, 2)]), 2, "only the first activation is the open")
    }

    func testABackgroundLaunchReadsWhenThePersonArrives() {
        XCTAssertEqual(reads(app: .background, [(.active, 600)]), 2)
        XCTAssertEqual(reads(app: .background, [(.inactive, 0.2), (.active, 0.4)]), 2, "however soon they arrive")
    }

    /// The activation reaches the screen first when the main thread is busy between drawing it and starting its reads.
    func testAnActivationBeforeTheReadsHaveStartedAddsNone() {
        var open = OpenReads()
        XCTAssertFalse(open.shouldRead(on: .active, now: t0), "the screen's own reads are still to come")
        open.started(now: t0.addingTimeInterval(2), app: .active)
        XCTAssertFalse(open.shouldRead(on: .background, now: t0.addingTimeInterval(60)))
        XCTAssertTrue(open.shouldRead(on: .active, now: t0.addingTimeInterval(90)), "the next return reads")
    }

    /// The app starts its sync on its own activation; the screen can hear of it seconds after its reads have started.
    func testASlowOpenStillReadsOnce() {
        XCTAssertEqual(reads([(.inactive, 7), (.active, 7.3)]), 1)
        XCTAssertEqual(reads([(.active, 7.3), (.background, 60), (.active, 90)]), 2, "the next return reads")
    }

    func testAScreenStartedInAnOpenAppIsOwedNoLateActivation() {
        XCTAssertEqual(reads(app: .active, [(.active, 0.4)]), 1)
        XCTAssertEqual(reads(app: .active, [(.inactive, 599), (.active, 600)]), 2)
    }

    /// The cause of the double open: a stored answer read after the first screen was drawn swapped the root under it.
    func testTheStoredAnswerIsKnownBeforeTheFirstScreen() async {
        let d = store()
        await PhotoSharing(defaults: d, currentUser: { "a" }, fetch: { .init(way: "library", sends_unpicked: true) }).refresh()
        var asks = 0
        let next = PhotoSharing(defaults: d, currentUser: { "a" }, fetch: { asks += 1; return .init(way: "library", sends_unpicked: true) })
        XCTAssertEqual(next.state, .library)
        XCTAssertEqual(asks, 0)
        XCTAssertEqual(PhotoSharing(defaults: d, currentUser: { "b" }).state, .unknown, "never another account's answer")
    }

    func testTheGuestRootDrawsNoTabsThatAreAboutToBeReplaced() {
        XCTAssertEqual(GuestRoot.page(.library, settled: false, startDone: false), .waiting)
        XCTAssertEqual(GuestRoot.page(.library, settled: true, startDone: true), .waiting)
        XCTAssertEqual(GuestRoot.page(.unknown, settled: false, startDone: false), .waiting)
        XCTAssertEqual(GuestRoot.page(.unknown, settled: true, startDone: false), .tabs, "offline opens the tabs")
        XCTAssertEqual(GuestRoot.page(.byHand, settled: false, startDone: false), .startCar)
        XCTAssertEqual(GuestRoot.page(.byHand, settled: false, startDone: true), .tabs)
    }

    func testAsksAtTheSameTimeShareOneRequestAndALaterAskIsFresh() async {
        var asks = 0
        let sharing = PhotoSharing(defaults: store(), currentUser: { "a" }, fetch: {
            asks += 1
            let way = asks == 1 ? "library" : "by_hand"
            try await Task.sleep(for: .milliseconds(50))
            return .init(way: way, sends_unpicked: way == "library")
        })
        async let one: Void = sharing.refresh()
        async let two: Void = sharing.refresh()
        _ = await (one, two)
        XCTAssertEqual(asks, 1)
        XCTAssertEqual(sharing.state, .library)
        await sharing.refresh()
        XCTAssertEqual(asks, 2)
        XCTAssertEqual(sharing.state, .byHand)
    }

    func testAnAccountSwitchDoesNotWaitOnTheLastAccountsAsk() async {
        var user = "a", asked: [String] = []
        let sharing = PhotoSharing(defaults: store(), currentUser: { user }, fetch: {
            let me = user
            asked.append(me)
            try await Task.sleep(for: .milliseconds(50))
            return .init(way: me == "a" ? "library" : "by_hand", sends_unpicked: me == "a")
        })
        let first = Task { await sharing.refresh() }
        while asked.isEmpty { await Task.yield() }
        user = "b"
        await sharing.refresh()
        await first.value
        XCTAssertEqual(asked, ["a", "b"])
        XCTAssertEqual(sharing.state, .byHand)
    }

    private actor Meter {
        var sent = 0, now = 0, most = 0
        func start() { sent += 1; now += 1; most = max(most, now) }
        func end() { now -= 1 }
    }

    func testJobReadsAreSentOnceEachAndAFewAtATime() async {
        let meter = Meter()
        let got = await GarageActivityReader.readAll(Array(0..<10), atOnce: 3) { i -> Int? in
            await meter.start()
            try? await Task.sleep(for: .milliseconds(10))
            await meter.end()
            return i
        }
        XCTAssertEqual(got?.map(\.0).sorted(), Array(0..<10))
        let (sent, most) = await (meter.sent, meter.most)
        XCTAssertEqual(sent, 10)
        XCTAssertEqual(most, 3)
    }

    func testAFailedJobReadStopsTheRest() async {
        let meter = Meter()
        let got = await GarageActivityReader.readAll(Array(0..<10), atOnce: 3) { _ -> Int? in
            await meter.start()
            return nil
        }
        XCTAssertNil(got)
        let sent = await meter.sent
        XCTAssertLessThanOrEqual(sent, 3)
    }
}
